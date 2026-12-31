/**
 * 插件引擎的纯逻辑部分：URL 模板拼装、响应取值、字段映射。
 * 不依赖系统 Kit，可单独做单元验证。
 */
import { MediaItem } from '../model/MediaItem';
import { PluginSpec } from './PluginSpec';

export interface PageResult {
  items: MediaItem[];
  hasNext: boolean;
  page: number;
}

export interface PageQuery {
  page: number;
  channel: string;
  sort: string;
  category: string;
}

/** 按点分隔路径从 JSON 对象里取值；任一层缺失返回 undefined */
export function valueAtPath(root: Object, path: string): Object | undefined {
  if (path.length === 0) {
    return root;
  }
  const parts: string[] = path.split('.');
  let current: Object | undefined = root;
  for (let i = 0; i < parts.length; i++) {
    if (current === undefined || current === null || typeof current !== 'object' || Array.isArray(current)) {
      return undefined;
    }
    current = (current as Record<string, Object>)[parts[i]];
  }
  return current;
}

function firstValue(item: Object, paths: string[]): Object | undefined {
  for (let i = 0; i < paths.length; i++) {
    const value: Object | undefined = valueAtPath(item, paths[i]);
    if (value !== undefined && value !== null && value !== '') {
      return value;
    }
  }
  return undefined;
}

function toText(value: Object | undefined): string {
  if (typeof value === 'string') {
    return value;
  }
  if (typeof value === 'number') {
    return `${value}`;
  }
  return '';
}

function toCount(value: Object | undefined): number {
  if (typeof value === 'number' && !isNaN(value)) {
    return value;
  }
  if (typeof value === 'string' && value.length > 0) {
    const parsed: number = Number(value);
    return isNaN(parsed) ? -1 : parsed;
  }
  return -1;
}

function toDuration(value: Object | undefined, unit: string): number {
  const raw: number = toCount(value);
  if (raw <= 0) {
    return 0;
  }
  if (unit === 'ms' || (unit === 'auto' && raw > 10000)) {
    return Math.max(1, Math.round(raw / 1000));
  }
  return raw;
}

/** id 缺失时用 videoUrl 的简单哈希兜底，保证列表去重有稳定键 */
export function hashText(text: string): string {
  let hash: number = 5381;
  for (let i = 0; i < text.length; i++) {
    hash = ((hash << 5) + hash + text.charCodeAt(i)) | 0;
  }
  return `h${(hash >>> 0).toString(16)}`;
}

function isHttpUrl(text: string): boolean {
  return text.startsWith('https://') || text.startsWith('http://');
}

/** 把接口返回的单条对象映射成 MediaItem；拿不到合法 videoUrl 返回 null */
export function mapItem(plugin: PluginSpec, raw: Object): MediaItem | null {
  const mapping = plugin.mapping;
  const videoUrl: string = toText(firstValue(raw, mapping.videoUrl));
  if (!isHttpUrl(videoUrl)) {
    return null;
  }
  let id: string = toText(firstValue(raw, mapping.id));
  if (id.length === 0 || id === '0') {
    id = hashText(videoUrl);
  }
  const thumbnail: string = toText(firstValue(raw, mapping.thumbnail));
  const sourceUrl: string = toText(firstValue(raw, mapping.sourceUrl));
  const item: MediaItem = {
    id: id,
    videoUrl: videoUrl,
    thumbnail: isHttpUrl(thumbnail) ? thumbnail : '',
    title: toText(firstValue(raw, mapping.title)),
    duration: toDuration(firstValue(raw, mapping.duration), mapping.durationUnit),
    playCount: toCount(firstValue(raw, mapping.playCount)),
    favoriteCount: toCount(firstValue(raw, mapping.favoriteCount)),
    commentCount: toCount(firstValue(raw, mapping.commentCount)),
    author: toText(firstValue(raw, mapping.author)),
    sourceUrl: isHttpUrl(sourceUrl) ? sourceUrl : '',
    publishedAt: toText(firstValue(raw, mapping.publishedAt))
  };
  return item;
}

/** 解析一页响应 JSON 文本；结构不对抛 Error，由上层走失败 UI */
export function parsePage(plugin: PluginSpec, bodyText: string, page: number): PageResult {
  let root: Object;
  try {
    root = JSON.parse(bodyText) as Object;
  } catch (e) {
    throw new Error('接口返回的不是 JSON');
  }
  const rawItems: Object | undefined = valueAtPath(root, plugin.pagination.itemsPath);
  if (rawItems === undefined || !Array.isArray(rawItems)) {
    throw new Error(`响应里找不到列表字段 ${plugin.pagination.itemsPath}`);
  }
  const items: MediaItem[] = [];
  const seen: Set<string> = new Set<string>();
  for (let i = 0; i < rawItems.length; i++) {
    const raw: Object = rawItems[i] as Object;
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      continue;
    }
    const item: MediaItem | null = mapItem(plugin, raw);
    if (item === null || seen.has(item.id)) {
      continue;
    }
    seen.add(item.id);
    items.push(item);
  }

  let hasNext: boolean = rawItems.length >= plugin.pagination.perPage;
  const currentPath: string = plugin.pagination.currentPagePath;
  const totalPath: string = plugin.pagination.totalPagesPath;
  if (currentPath.length > 0 && totalPath.length > 0) {
    const current: number = toCount(valueAtPath(root, currentPath));
    const total: number = toCount(valueAtPath(root, totalPath));
    if (current >= 0 && total >= 0) {
      hasNext = current < total;
    }
  }
  return { items: items, hasNext: hasNext, page: page };
}

/** 拼装请求 URL：替换占位符并做 URL 编码，参数照常发送（哪怕为空） */
export function buildRequestUrl(plugin: PluginSpec, query: PageQuery): string {
  const values: Record<string, string> = {};
  values['page'] = `${query.page}`;
  values['perPage'] = `${plugin.pagination.perPage}`;
  values['channel'] = query.channel;
  values['sort'] = query.sort;
  values['category'] = query.category;
  const keys: string[] = Object.keys(plugin.request.query);
  const pairs: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    let value: string = plugin.request.query[keys[i]];
    const placeholders: string[] = Object.keys(values);
    for (let j = 0; j < placeholders.length; j++) {
      value = value.split(`{${placeholders[j]}}`).join(values[placeholders[j]]);
    }
    pairs.push(`${encodeURIComponent(keys[i])}=${encodeURIComponent(value)}`);
  }
  if (pairs.length === 0) {
    return plugin.request.url;
  }
  const separator: string = plugin.request.url.indexOf('?') >= 0 ? '&' : '?';
  return `${plugin.request.url}${separator}${pairs.join('&')}`;
}
