/**
 * 数据源插件规范（schema v1）的类型定义与校验。
 * 纯逻辑，不依赖 UI 与系统 Kit。规范见 docs/PLUGIN.md。
 */

export interface PluginOption {
  id: string;
  label: string;
  value: string;
}

export interface PluginRequest {
  method: string;
  url: string;
  query: Record<string, string>;
  headers: Record<string, string>;
}

export interface PluginPagination {
  pageStart: number;
  perPage: number;
  itemsPath: string;
  currentPagePath: string;
  totalPagesPath: string;
}

export interface PluginMapping {
  id: string[];
  videoUrl: string[];
  thumbnail: string[];
  title: string[];
  duration: string[];
  durationUnit: string;
  playCount: string[];
  favoriteCount: string[];
  commentCount: string[];
  author: string[];
  sourceUrl: string[];
  publishedAt: string[];
}

export interface PluginSpec {
  schemaVersion: number;
  id: string;
  name: string;
  version: string;
  author: string;
  description: string;
  homepage: string;
  type: string;
  request: PluginRequest;
  channels: PluginOption[];
  sorts: PluginOption[];
  categories: PluginOption[];
  pagination: PluginPagination;
  mapping: PluginMapping;
}

export interface ParseResult {
  ok: boolean;
  plugin: PluginSpec | null;
  error: string;
}

type JsonRecord = Record<string, Object>;

function isRecord(value: Object | undefined): boolean {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value);
}

function asString(value: Object | undefined): string {
  return typeof value === 'string' ? value : '';
}

function asNumber(value: Object | undefined): number {
  return typeof value === 'number' ? value : NaN;
}

/** 把 string | string[] 统一成 string[]；非法返回 null */
function asPathList(value: Object | undefined): string[] | null {
  if (value === undefined) {
    return [];
  }
  if (typeof value === 'string') {
    return value.length > 0 ? [value] : [];
  }
  if (Array.isArray(value)) {
    const out: string[] = [];
    for (let i = 0; i < value.length; i++) {
      const item: Object = value[i] as Object;
      if (typeof item !== 'string' || item.length === 0) {
        return null;
      }
      out.push(item);
    }
    return out;
  }
  return null;
}

/** 解析 Record<string,string>；任一值不是字符串返回 null */
function asStringRecord(value: Object | undefined): Record<string, string> | null {
  const out: Record<string, string> = {};
  if (value === undefined) {
    return out;
  }
  if (!isRecord(value)) {
    return null;
  }
  const rec: JsonRecord = value as JsonRecord;
  const keys: string[] = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    const v: Object | undefined = rec[keys[i]];
    if (typeof v !== 'string') {
      return null;
    }
    out[keys[i]] = v;
  }
  return out;
}

function parseOptions(value: Object | undefined, field: string): PluginOption[] | string {
  const out: PluginOption[] = [];
  if (value === undefined) {
    return out;
  }
  if (!Array.isArray(value)) {
    return `${field} 必须是数组`;
  }
  for (let i = 0; i < value.length; i++) {
    const item: Object = value[i] as Object;
    if (!isRecord(item)) {
      return `${field}[${i}] 必须是对象`;
    }
    const rec: JsonRecord = item as JsonRecord;
    const id: string = asString(rec['id']);
    const label: string = asString(rec['label']);
    const optValue: Object | undefined = rec['value'];
    if (id.length === 0 || label.length === 0) {
      return `${field}[${i}] 缺少 id 或 label`;
    }
    if (typeof optValue !== 'string') {
      return `${field}[${i}].value 必须是字符串`;
    }
    out.push({ id: id, label: label, value: optValue });
  }
  return out;
}

function fail(error: string): ParseResult {
  return { ok: false, plugin: null, error: error };
}

/**
 * 解析并校验一份插件 JSON 文本。
 * 未知字段忽略，保证向前兼容。
 */
export function parsePlugin(jsonText: string): ParseResult {
  let rootRaw: Object;
  try {
    rootRaw = JSON.parse(jsonText) as Object;
  } catch (e) {
    return fail('不是合法的 JSON 文本');
  }
  if (!isRecord(rootRaw)) {
    return fail('插件根节点必须是 JSON 对象');
  }
  const root: JsonRecord = rootRaw as JsonRecord;

  const schemaVersion: number = asNumber(root['schemaVersion']);
  if (schemaVersion !== 1) {
    return fail(`不支持的 schemaVersion：${schemaVersion}（当前只支持 1）`);
  }
  const id: string = asString(root['id']);
  if (!/^[a-z0-9][a-z0-9-]*$/.test(id)) {
    return fail('id 必填，且只能包含小写字母、数字和连字符');
  }
  const name: string = asString(root['name']);
  if (name.length === 0) {
    return fail('name 必填');
  }
  const version: string = asString(root['version']);
  if (version.length === 0) {
    return fail('version 必填');
  }
  const type: string = asString(root['type']);
  if (type !== 'http-json') {
    return fail(`不支持的插件类型：${type}（当前只支持 http-json）`);
  }

  const reqRaw: Object | undefined = root['request'];
  if (!isRecord(reqRaw)) {
    return fail('request 必填且必须是对象');
  }
  const req: JsonRecord = reqRaw as JsonRecord;
  const method: string = asString(req['method']) || 'GET';
  if (method.toUpperCase() !== 'GET') {
    return fail('request.method 当前只支持 GET');
  }
  const url: string = asString(req['url']);
  if (!url.startsWith('https://') && !url.startsWith('http://')) {
    return fail('request.url 必填，且必须是 http(s) 地址');
  }
  const query: Record<string, string> | null = asStringRecord(req['query']);
  if (query === null) {
    return fail('request.query 的值必须全部是字符串');
  }
  const headers: Record<string, string> | null = asStringRecord(req['headers']);
  if (headers === null) {
    return fail('request.headers 的值必须全部是字符串');
  }
  const headerKeys: string[] = Object.keys(headers);
  for (let i = 0; i < headerKeys.length; i++) {
    const lower: string = headerKeys[i].toLowerCase();
    if (lower === 'authorization' || lower === 'cookie') {
      return fail(`request.headers 不允许包含 ${headerKeys[i]}`);
    }
  }

  const channels: PluginOption[] | string = parseOptions(root['channels'], 'channels');
  if (typeof channels === 'string') {
    return fail(channels);
  }
  const sorts: PluginOption[] | string = parseOptions(root['sorts'], 'sorts');
  if (typeof sorts === 'string') {
    return fail(sorts);
  }
  const categories: PluginOption[] | string = parseOptions(root['categories'], 'categories');
  if (typeof categories === 'string') {
    return fail(categories);
  }

  const pagination: PluginPagination = {
    pageStart: 1,
    perPage: 30,
    itemsPath: 'items',
    currentPagePath: '',
    totalPagesPath: ''
  };
  const pagRaw: Object | undefined = root['pagination'];
  if (pagRaw !== undefined) {
    if (!isRecord(pagRaw)) {
      return fail('pagination 必须是对象');
    }
    const pag: JsonRecord = pagRaw as JsonRecord;
    const pageStart: number = asNumber(pag['pageStart']);
    if (!isNaN(pageStart)) {
      if (pageStart < 0 || Math.floor(pageStart) !== pageStart) {
        return fail('pagination.pageStart 必须是非负整数');
      }
      pagination.pageStart = pageStart;
    }
    const perPage: number = asNumber(pag['perPage']);
    if (!isNaN(perPage)) {
      if (perPage < 1 || perPage > 200 || Math.floor(perPage) !== perPage) {
        return fail('pagination.perPage 必须是 1-200 的整数');
      }
      pagination.perPage = perPage;
    }
    const itemsPath: string = asString(pag['itemsPath']);
    if (itemsPath.length > 0) {
      pagination.itemsPath = itemsPath;
    }
    pagination.currentPagePath = asString(pag['currentPagePath']);
    pagination.totalPagesPath = asString(pag['totalPagesPath']);
  }

  const mapRaw: Object | undefined = root['mapping'];
  if (!isRecord(mapRaw)) {
    return fail('mapping 必填且必须是对象');
  }
  const map: JsonRecord = mapRaw as JsonRecord;
  const fields: string[] = ['id', 'videoUrl', 'thumbnail', 'title', 'duration', 'playCount',
    'favoriteCount', 'commentCount', 'author', 'sourceUrl', 'publishedAt'];
  const lists: Record<string, string[]> = {};
  for (let i = 0; i < fields.length; i++) {
    const list: string[] | null = asPathList(map[fields[i]]);
    if (list === null) {
      return fail(`mapping.${fields[i]} 必须是字符串或字符串数组`);
    }
    lists[fields[i]] = list;
  }
  if (lists['videoUrl'].length === 0) {
    return fail('mapping.videoUrl 必填');
  }
  const durationUnit: string = asString(map['durationUnit']) || 'auto';
  if (durationUnit !== 'auto' && durationUnit !== 's' && durationUnit !== 'ms') {
    return fail('mapping.durationUnit 只能是 auto / s / ms');
  }

  const plugin: PluginSpec = {
    schemaVersion: schemaVersion,
    id: id,
    name: name,
    version: version,
    author: asString(root['author']),
    description: asString(root['description']),
    homepage: asString(root['homepage']),
    type: type,
    request: { method: 'GET', url: url, query: query, headers: headers },
    channels: channels,
    sorts: sorts,
    categories: categories,
    pagination: pagination,
    mapping: {
      id: lists['id'],
      videoUrl: lists['videoUrl'],
      thumbnail: lists['thumbnail'],
      title: lists['title'],
      duration: lists['duration'],
      durationUnit: durationUnit,
      playCount: lists['playCount'],
      favoriteCount: lists['favoriteCount'],
      commentCount: lists['commentCount'],
      author: lists['author'],
      sourceUrl: lists['sourceUrl'],
      publishedAt: lists['publishedAt']
    }
  };
  return { ok: true, plugin: plugin, error: '' };
}

/** 从 request.url 提取域名，预览时明示给用户 */
export function pluginHost(url: string): string {
  const schemeEnd: number = url.indexOf('://');
  if (schemeEnd < 0) {
    return url;
  }
  const rest: string = url.substring(schemeEnd + 3);
  const slash: number = rest.indexOf('/');
  const hostPort: string = slash < 0 ? rest : rest.substring(0, slash);
  const at: number = hostPort.lastIndexOf('@');
  return at < 0 ? hostPort : hostPort.substring(at + 1);
}

export function pluginIsHttps(plugin: PluginSpec): boolean {
  return plugin.request.url.startsWith('https://');
}
