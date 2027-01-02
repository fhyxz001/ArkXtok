/**
 * 插件引擎：按声明拼出请求、解析响应。这里不发请求，网络由 service/Sources.ets 负责。
 * 响应一律视为不可信：结构不对整页报错，单条不合法只丢弃该条。
 * 纯逻辑，不依赖系统 Kit。
 */
import { AppError, ErrorKind } from '../common/AppError';
import { parseTimestampMs } from '../common/Format';
import { cleanHandle, idFromUrl, isClipId, xPostHandle, xProfile } from '../common/MediaRules';
import { isPublicHost, parseUrl, safeHttpUrl, trustedHttps, UrlParts } from '../common/Url';
import { FeedPageResult, PageCursor, SourceQuery } from '../model/Feed';
import { newVideo, SourceLinks, VideoItem, VideoOrigin } from '../model/Video';
import { pluginRegex, RuleContext, textOf, valueAtPath } from './FieldRules';
import {
  FieldRule, isRecord, JsonRecord, LinkSpec, PaginationSpec, PaginationType, PluginChannel, PluginOption,
  PluginRequest, PluginRoute, PluginSpec, ResponseSpec, ResponseType
} from './PluginSpec';
import { SafeMatch, StepBudget } from './SafeRegex';

const MAX_ROWS: number = 500;
const MAX_ID: number = 200;
/** 单个内嵌数组最多扫描的字符数，与服务端一致 */
const MAX_ARRAY_SCAN: number = 400000;
/** 解析一页时全部正则共用的步数。正常页面只用到其中很小一部分 */
const PAGE_STEPS: number = 6000000;

export interface BuiltRequest {
  url: string;
  headers: Record<string, string>;
  request: PluginRequest;
  perPage: number;
}

export function findChannel(plugin: PluginSpec, id: string): PluginChannel {
  for (const channel of plugin.channels) {
    if (channel.id === id) {
      return channel;
    }
  }
  return plugin.channels[0];
}

function optionValue(options: PluginOption[], id: string): string {
  for (const option of options) {
    if (option.id === id) {
      return option.value;
    }
  }
  return '';
}

/** 第一页失败时是否可以改用备用请求 */
export function hasFallback(plugin: PluginSpec, query: SourceQuery, cursor: PageCursor): boolean {
  return cursor.page === 1 && findChannel(plugin, query.range).fallback !== null &&
    optionValue(plugin.categories, query.category).length === 0;
}

export function buildRequest(plugin: PluginSpec, query: SourceQuery, cursor: PageCursor,
  useFallback: boolean): BuiltRequest {
  const channel: PluginChannel = findChannel(plugin, query.range);
  const category: string = optionValue(plugin.categories, query.category);
  let route: PluginRoute = channel.route;
  if (useFallback && channel.fallback !== null) {
    route = channel.fallback;
  } else if (category.length > 0 && channel.withCategory !== null) {
    route = channel.withCategory;
  }
  const request: PluginRequest = findRequest(plugin, route.request);
  const perPage: number = channel.perPage > 0 ? channel.perPage : request.pagination.perPage;
  const chosen: string = channel.sortable ? optionValue(plugin.sorts, query.sort) : '';
  const values: Record<string, string> = {};
  for (const name of Object.keys(route.vars)) {
    values[name] = route.vars[name];
  }
  values['page'] = `${request.pagination.start + cursor.page - 1}`;
  values['perPage'] = `${perPage}`;
  values['offset'] = `${cursor.offset}`;
  values['cursor'] = cursor.cursor;
  values['seed'] = pageSeed(cursor);
  values['category'] = category;
  values['sort'] = [chosen, route.defaultSort, request.defaultSort]
    .find((value: string): boolean => value.length > 0) ?? '';
  const pairs: string[] = [];
  for (const param of request.query) {
    const value: string = expand(param.value, values);
    if (!param.omit.includes(value)) {
      pairs.push(`${encodeURIComponent(param.name)}=${encodeURIComponent(value)}`);
    }
  }
  const template: string = cursor.page === 1 && request.firstUrl.length > 0 ? request.firstUrl : request.url;
  const base: string = expandPath(template, values);
  const url: string = pairs.length === 0 ? base : `${base}${base.includes('?') ? '&' : '?'}${pairs.join('&')}`;
  return { url: url, headers: request.headers, request: request, perPage: perPage };
}

/** 随机榜每页换一个派生种子，否则同一种子总是返回同一批 */
function pageSeed(cursor: PageCursor): string {
  const base: number = Number(cursor.seed);
  return cursor.page > 1 && Number.isSafeInteger(base) ? `${base + cursor.page - 1}` : cursor.seed;
}

function findRequest(plugin: PluginSpec, name: string): PluginRequest {
  for (const request of plugin.requests) {
    if (request.name === name) {
      return request;
    }
  }
  return plugin.requests[0];
}

function expand(template: string, values: Record<string, string>): string {
  return template.replace(new RegExp('\\{([A-Za-z]+)\\}', 'g'), (all: string, name: string): string => {
    const value: string | undefined = values[name];
    return value === undefined ? all : value;
  });
}

/** 路径变量逐段编码，只保留作为分隔的斜杠 */
function expandPath(template: string, values: Record<string, string>): string {
  const encoded: Record<string, string> = {};
  for (const name of Object.keys(values)) {
    encoded[name] = values[name].split('/').map((part: string): string => encodeURIComponent(part)).join('/');
  }
  return expand(template, encoded);
}

// ── 响应解析 ──

/** 解析一页；结构不符合声明时抛 AppError */
export function parsePage(plugin: PluginSpec, built: BuiltRequest, body: string, cursor: PageCursor): FeedPageResult {
  const response: ResponseSpec = built.request.response;
  const budget: StepBudget = new StepBudget(PAGE_STEPS);
  let root: Object = body;
  let rows: Object[];
  if (response.type === ResponseType.JSON) {
    root = parseJson(plugin, body);
    const list: Object | undefined = valueAtPath(root, response.itemsPath);
    if (list === undefined || !Array.isArray(list)) {
      throw formatError(plugin, '返回的列表格式已变更');
    }
    rows = list as Object[];
  } else if (response.type === ResponseType.HTML) {
    rows = htmlRows(response, body, budget);
  } else {
    rows = embeddedRows(response, body);
  }
  const items: VideoItem[] = [];
  const seen: Set<string> = new Set<string>();
  const count: number = Math.min(rows.length, MAX_ROWS);
  for (let i = 0; i < count; i++) {
    const item: VideoItem | null = isRecord(rows[i]) ?
      mapItem(plugin, rows[i], cursor.offset + i + 1, budget) : null;
    if (item !== null && !seen.has(item.id)) {
      seen.add(item.id);
      items.push(item);
    }
  }
  if (rows.length > 0 && items.length === 0) {
    throw formatError(plugin, '没有返回有效的视频');
  }
  return nextPage(built, root, body, rows.length, items, cursor, budget);
}

/** 服务器用状态码表示「没有更多」时的空页 */
export function emptyPage(cursor: PageCursor): FeedPageResult {
  return { items: [], hasNext: false, next: cursor };
}

function nextPage(built: BuiltRequest, root: Object, body: string, rawCount: number, items: VideoItem[],
  cursor: PageCursor, budget: StepBudget): FeedPageResult {
  const paging: PaginationSpec = built.request.pagination;
  const offset: number = cursor.offset + rawCount;
  const next: PageCursor = { page: cursor.page + 1, cursor: '', offset: offset, seed: cursor.seed };
  let hasNext: boolean = false;
  if (paging.type === PaginationType.RANDOM) {
    hasNext = items.length > 0;
  } else if (paging.type === PaginationType.CURSOR) {
    next.cursor = textOf(valueAtPath(root, paging.nextCursorPath));
    hasNext = next.cursor.length > 0 && next.cursor !== cursor.cursor && items.length > 0;
  } else if (paging.type === PaginationType.OFFSET) {
    const total: number = paging.totalPath.length > 0 ? countOf(textOf(valueAtPath(root, paging.totalPath))) : -1;
    hasNext = rawCount >= built.perPage && (total < 0 || offset < total);
  } else if (paging.type === PaginationType.PAGE) {
    hasNext = pageHasNext(paging, root, body, rawCount, items.length, cursor.page + paging.start - 1, budget);
  }
  return { items: items, hasNext: hasNext, next: next };
}

function pageHasNext(paging: PaginationSpec, root: Object, body: string, rawCount: number, itemCount: number,
  page: number, budget: StepBudget): boolean {
  if (paging.totalPagesPath.length > 0) {
    const total: number = countOf(textOf(valueAtPath(root, paging.totalPagesPath)));
    const current: number = paging.currentPagePath.length > 0 ?
      countOf(textOf(valueAtPath(root, paging.currentPagePath))) : page;
    if (total >= 0 && current >= 0) {
      return current < total;
    }
  }
  if (paging.lastPagePattern.length > 0) {
    let last: number = -1;
    for (const match of pluginRegex(paging.lastPagePattern, '').findAll(body, 500, budget)) {
      last = Math.max(last, countOf(match.groups[1]));
    }
    if (last >= 0) {
      return page < last;
    }
  }
  return itemCount > 0 && rawCount >= paging.minItems;
}

function parseJson(plugin: PluginSpec, body: string): Object {
  let root: Object | null = null;
  try {
    root = JSON.parse(body) as Object | null;
  } catch (e) {
    throw formatError(plugin, '返回的不是 JSON');
  }
  if (root === null || typeof root !== 'object') {
    throw formatError(plugin, '返回的不是 JSON 对象');
  }
  return root;
}

function formatError(plugin: PluginSpec, message: string): AppError {
  return new AppError(ErrorKind.FORMAT, `${plugin.name} ${message}`);
}

/** 按开头正则切块，逐块提取字段 */
function htmlRows(response: ResponseSpec, body: string, budget: StepBudget): Object[] {
  const starts: SafeMatch[] = pluginRegex(response.itemStart, response.flags).findAll(body, MAX_ROWS, budget);
  const rows: Object[] = [];
  for (let i = 0; i < starts.length; i++) {
    let block: string = body.substring(starts[i].index, i + 1 < starts.length ? starts[i + 1].index : body.length);
    if (response.itemEnd.length > 0) {
      const end: SafeMatch | null = pluginRegex(response.itemEnd, response.flags).exec(block, 0, budget);
      block = end === null ? block : block.substring(0, end.index);
    }
    const row: JsonRecord = {};
    for (const field of response.fields) {
      const match: SafeMatch | null = pluginRegex(field.pattern, field.flags).exec(block, 0, budget);
      if (match !== null) {
        for (let n = 0; n < field.names.length; n++) {
          row[field.names[n]] = match.groups.length > 1 ? match.groups[n + 1] : match.groups[0];
        }
      }
    }
    // 没有任何字段的块是广告或占位，不计入条目。
    if (Object.keys(row).length > 0) {
      rows.push(row);
    }
  }
  return rows;
}

/**
 * 一轮查找里全部数组共用的扫描量。没有闭合的数组会一直扫到上限，
 * 页面里有很多个时耗时随长度的平方增长；用完就停止，保留已经找到的结果。
 */
class ScanBudget {
  left: number;

  constructor(text: string) {
    this.left = text.length * 2 + 500000;
  }
}

/** 在页面里找到声明的数组，取条目最多的一个 */
function embeddedRows(response: ResponseSpec, body: string): Object[] {
  const text: string = streamText(body, response.marker);
  const budget: ScanBudget = new ScanBudget(text);
  let best: Object[] = [];
  for (const key of response.arrayKeys) {
    const name: string = `"${key}"`;
    let from: number = text.indexOf(name);
    while (from >= 0 && budget.left > 0) {
      const start: number = arrayStart(text, from + name.length);
      if (start >= 0) {
        const rows: Object[] = jsonArray(text, start, budget);
        if (rows.length > best.length && matchesKeys(rows[0], response.requireKeys)) {
          best = rows;
        }
      }
      from = text.indexOf(name, from + name.length);
    }
  }
  return best;
}

function arrayStart(text: string, from: number): number {
  let index: number = skipSpaces(text, from);
  if (text.charAt(index) !== ':') {
    return -1;
  }
  index = skipSpaces(text, index + 1);
  return text.charAt(index) === '[' ? index : -1;
}

function skipSpaces(text: string, from: number): number {
  let index: number = from;
  while (index < text.length && ' \t\r\n'.includes(text.charAt(index))) {
    index++;
  }
  return index;
}

function matchesKeys(row: Object, groups: string[][]): boolean {
  if (!isRecord(row)) {
    return false;
  }
  const keys: string[] = Object.keys(row);
  return groups.every((group: string[]): boolean => group.some((key: string): boolean => keys.includes(key)));
}

/** 拼接 marker([n, "片段"]) 形式的流式数据；页面里没有时返回原文 */
export function streamText(body: string, marker: string): string {
  if (marker.length === 0) {
    return body;
  }
  const chunks: string[] = [];
  const budget: ScanBudget = new ScanBudget(body);
  let from: number = body.indexOf(marker);
  while (from >= 0 && budget.left > 0) {
    const start: number = skipSpaces(body, from + marker.length);
    let next: number = start;
    if (body.charAt(start) === '[') {
      const end: number = arrayEnd(body, start, budget);
      if (end > 0) {
        next = end;
        try {
          const value: Object = JSON.parse(body.substring(start, end)) as Object;
          if (Array.isArray(value) && typeof value[1] === 'string') {
            chunks.push(value[1] as string);
          }
        } catch (e) {
          // 单个片段损坏不影响其余片段。
        }
      }
    }
    from = body.indexOf(marker, next);
  }
  return chunks.length > 0 ? chunks.join('\n') : body;
}

function jsonArray(text: string, start: number, budget: ScanBudget): Object[] {
  const end: number = arrayEnd(text, start, budget);
  if (end < 0) {
    return [];
  }
  try {
    const value: Object = JSON.parse(text.substring(start, end)) as Object;
    return Array.isArray(value) ? value as Object[] : [];
  } catch (e) {
    return [];
  }
}

/** 与 start 处的 [ 配对的 ] 之后的位置；找不到返回 -1 */
function arrayEnd(text: string, start: number, budget: ScanBudget): number {
  const limit: number = Math.min(text.length, start + Math.min(MAX_ARRAY_SCAN, budget.left));
  let depth: number = 0;
  let quoted: boolean = false;
  for (let i = start; i < limit; i++) {
    const code: number = text.charCodeAt(i);
    if (quoted) {
      if (code === 92) {
        i++;
      } else if (code === 34) {
        quoted = false;
      }
    } else if (code === 34) {
      quoted = true;
    } else if (code === 91) {
      depth++;
    } else if (code === 93 && --depth === 0) {
      budget.left -= i + 1 - start;
      return i + 1;
    }
  }
  budget.left -= limit - start;
  return -1;
}

// ── 字段映射 ──

const ANY: (value: string) => boolean = (value: string): boolean => value.length > 0;

/** 把一条原始数据映射成视频；没有合法视频地址或 ID 时返回 null */
function mapItem(plugin: PluginSpec, raw: Object, rank: number, budget: StepBudget): VideoItem | null {
  const rules: Record<string, FieldRule[]> = plugin.mapping.fields;
  const context: RuleContext = new RuleContext(raw, budget);
  context.set('index', `${rank}`);
  const src: string = context.first(rules['videoUrl'], (value: string): boolean => isMediaUrl(plugin, value));
  if (src.length === 0) {
    return null;
  }
  context.set('videoUrl', src);
  const urlCd: string = context.first(rules['urlCd'], ANY);
  let id: string = context.first(rules['id'], (value: string): boolean => value !== '0');
  if (id.length === 0 && plugin.mapping.idFromUrl) {
    id = idFromUrl(src);
  }
  if (id.length === 0 || id.length > MAX_ID) {
    return null;
  }
  context.set('id', id);
  const video: VideoItem = newVideo(id, src, VideoOrigin.ONLINE);
  video.provider = plugin.id;
  video.urlCd = urlCd.length <= 64 ? urlCd : '';
  video.clipId = context.first(rules['clipId'], isClipId);
  mapSource(plugin, context, video);
  context.set('author', video.author);
  video.title = context.first(rules['title'], ANY).substring(0, 500);
  if (video.title.length === 0) {
    video.title = video.author.length > 0 ? `@${video.author}` : id;
  }
  video.poster = context.first(rules['thumbnail'], (value: string): boolean => isImageUrl(plugin, value));
  video.durationSec = durationOf(context.first(rules['duration'], (value: string): boolean => Number(value) > 0),
    plugin.mapping.durationUnit);
  video.playCount = countOf(context.first(rules['playCount'], isCount));
  const likes: string = context.first(rules['favoriteCount'], isCount);
  video.favoriteCount = countOf(likes);
  video.commentCount = countOf(context.first(rules['commentCount'], isCount));
  video.likesEstimated = likes.startsWith('≈') || context.first(rules['likesEstimated'], isCount).length > 0;
  video.postedAt = postedAt(context.first(rules['publishedAt'], ANY));
  return video;
}

function mapSource(plugin: PluginSpec, context: RuleContext, video: VideoItem): void {
  const rules: Record<string, FieldRule[]> = plugin.mapping.fields;
  if (plugin.mapping.platform === 'x') {
    video.sourceUrl = context.first(rules['sourceUrl'], (value: string): boolean => xPostHandle(value) !== null);
    video.author = cleanHandle(context.first(rules['author'], (value: string): boolean => cleanHandle(value).length > 0));
    if (video.author.length === 0 && video.sourceUrl.length > 0) {
      video.author = xPostHandle(video.sourceUrl) ?? '';
    }
    video.authorUrl = xProfile(video.author);
    return;
  }
  video.sourceUrl = context.first(rules['sourceUrl'], (value: string): boolean => safeHttpUrl(value).length > 0);
  video.author = context.first(rules['author'], ANY).replace(new RegExp('^@+'), '').substring(0, 80);
  video.authorUrl = context.first(rules['authorUrl'], (value: string): boolean => safeHttpUrl(value).length > 0);
}

/** 视频地址及其每一跳重定向都要通过这里 */
export function isMediaUrl(plugin: PluginSpec, value: string): boolean {
  if (plugin.mediaHosts.length > 0) {
    return trustedHttps(value, plugin.mediaHosts) !== null;
  }
  return isPublicUrl(value);
}

function isImageUrl(plugin: PluginSpec, value: string): boolean {
  if (plugin.mediaHosts.length > 0) {
    return trustedHttps(value, plugin.mediaHosts.concat(plugin.imageHosts)) !== null;
  }
  return isPublicUrl(value);
}

/** v1 插件没有声明域名，只排除本机、局域网与 IP 地址 */
function isPublicUrl(value: string): boolean {
  const url: UrlParts | null = parseUrl(value);
  return url !== null && !url.hasUser && isPublicHost(url.host);
}

function isCount(value: string): boolean {
  return countOf(value) >= 0;
}

/** 「≈1,234」→ 1234；无法识别返回 -1 */
function countOf(value: string): number {
  const text: string = value.replace(new RegExp('^≈'), '').split(',').join('').trim();
  return new RegExp('^\\d{1,15}$').test(text) ? Number(text) : -1;
}

function durationOf(value: string, unit: string): number {
  const raw: number = Number(value);
  if (!Number.isFinite(raw) || raw <= 0) {
    return 0;
  }
  const seconds: number = unit === 'ms' || (unit === 'auto' && raw > 10000) ? raw / 1000 : raw;
  return Math.max(1, Math.floor(seconds + 0.5));
}

/** Unix 秒或毫秒转成 ISO 时间，其余原样保留；无法识别的丢弃 */
function postedAt(value: string): string {
  const ms: number = parseTimestampMs(value);
  if (ms <= 0) {
    return '';
  }
  return new RegExp('^\\d+$').test(value) ? new Date(ms).toISOString() : value;
}

// ── 懒查询原帖 ──

/** 该视频可用的查询地址；不支持返回空字符串 */
export function linkUrl(plugin: PluginSpec, video: VideoItem): string {
  const spec: LinkSpec | null = plugin.links;
  if (spec === null) {
    return '';
  }
  const key: string = spec.key === 'clipId' ? video.clipId : video.urlCd;
  if (!new RegExp('^[A-Za-z0-9_-]{4,128}$').test(key)) {
    return '';
  }
  return spec.url.split(`{${spec.key}}`).join(encodeURIComponent(key));
}

/** REDIRECT 类型传 Location，HTML 类型传页面全文 */
export function parseLinks(plugin: PluginSpec, text: string, isRedirect: boolean): SourceLinks {
  let url: string = isRedirect ? text.trim() : '';
  let author: string = '';
  const spec: LinkSpec | null = plugin.links;
  const usesX: boolean = plugin.mapping.platform === 'x';
  const valid: (value: string) => boolean = (value: string): boolean =>
    usesX ? xPostHandle(value) !== null : safeHttpUrl(value).length > 0;
  if (!isRedirect && spec !== null) {
    const stream: string = spec.marker.length > 0 ? streamText(text, spec.marker) : '';
    const context: RuleContext = new RuleContext({} as JsonRecord, new StepBudget(PAGE_STEPS));
    context.set('page', `${stream === text ? '' : stream}\n${text}`);
    url = context.first(spec.sourceUrl, valid);
    author = context.first(spec.author, ANY);
  }
  if (!valid(url)) {
    url = '';
  }
  if (usesX) {
    author = cleanHandle(author);
    if (author.length === 0 && url.length > 0) {
      author = xPostHandle(url) ?? '';
    }
  }
  return { sourceUrl: url, author: author, authorUrl: usesX ? xProfile(author) : '' };
}
