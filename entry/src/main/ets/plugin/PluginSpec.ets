/**
 * 数据源插件的内存模型。支持 schemaVersion 1 与 2，两者解析成同一套结构。
 * 插件只是声明式 JSON，不执行任何代码；规范见 docs/PLUGIN.md，导入校验见 PluginReader.ets。
 * 纯逻辑，不依赖系统 Kit。
 */

export interface PluginOption {
  id: string;
  label: string;
  value: string;
}

export interface QueryParam {
  name: string;
  value: string;
  /** 展开后等于其中任一值时不发送该参数 */
  omit: string[];
}

export enum ResponseType {
  JSON = 'json',
  /** 按正则切块并提取字段 */
  HTML = 'html',
  /** 页面里内嵌的 JSON 数组（例如 Next.js 的流式数据） */
  EMBEDDED_JSON = 'embedded-json'
}

/** 一条正则提取的字段。names[i] 对应第 i+1 个分组；没有分组时 names[0] 是整段 */
export interface HtmlField {
  names: string[];
  pattern: string;
  flags: string;
}

export interface ResponseSpec {
  type: ResponseType;
  /** JSON：列表所在路径 */
  itemsPath: string;
  /** HTML：每个条目的开头与结尾正则 */
  itemStart: string;
  itemEnd: string;
  flags: string;
  fields: HtmlField[];
  /** EMBEDDED_JSON：流式片段的开头文字；为空则直接在页面里查找 */
  marker: string;
  /** EMBEDDED_JSON：数组的键名 */
  arrayKeys: string[];
  /** EMBEDDED_JSON：首个条目必须满足，每组至少有一个键存在 */
  requireKeys: string[][];
  /** 这些状态码视为空列表，例如翻过最后一页的 404 */
  emptyStatus: number[];
}

export enum PaginationType {
  PAGE = 'page',
  OFFSET = 'offset',
  CURSOR = 'cursor',
  /** 每次返回随机一批，没有页码 */
  RANDOM = 'random',
  NONE = 'none'
}

export interface PaginationSpec {
  type: PaginationType;
  start: number;
  perPage: number;
  currentPagePath: string;
  totalPagesPath: string;
  totalPath: string;
  nextCursorPath: string;
  /** 从页面文字里找最大页码，第 1 个分组是页码 */
  lastPagePattern: string;
  /** 没有页数信息时，条目数不少于它就认为还有下一页 */
  minItems: number;
}

export interface PluginRequest {
  name: string;
  url: string;
  /** 第一页使用的地址；为空则与 url 相同 */
  firstUrl: string;
  query: QueryParam[];
  headers: Record<string, string>;
  /** 没有选择排序时 {sort} 的值 */
  defaultSort: string;
  response: ResponseSpec;
  pagination: PaginationSpec;
}

/** 某个榜单使用哪个请求、带什么变量 */
export interface PluginRoute {
  request: string;
  vars: Record<string, string>;
  defaultSort: string;
}

export interface PluginChannel {
  id: string;
  label: string;
  sortable: boolean;
  /** 0 表示使用请求的 perPage */
  perPage: number;
  route: PluginRoute;
  /** 选择了分类时改用的请求；null 表示照常 */
  withCategory: PluginRoute | null;
  /** 第一页失败且没有选分类时的备用请求 */
  fallback: PluginRoute | null;
}

/** 取值规则，按顺序执行：取值 → 匹配 → 删除 → 解码 → 升级 → 替换字符 */
export interface FieldRule {
  /** 点分隔路径，或 @videoUrl / @id / @author / @index */
  from: string;
  /** 模板，{路径} 会被替换；任一为空则此规则不生效 */
  template: string;
  match: string;
  flags: string;
  /** 匹配后的输出，{1} 是第 1 个分组；为空时取第 1 个分组，没有分组取整段 */
  output: string;
  /** 删除第一处匹配 */
  remove: string;
  /** 该值非空时规则才生效 */
  requires: string;
  /** html 或 json */
  decode: string;
  /** 把 http:// 升级为 https:// */
  upgrade: boolean;
  /** 逐个把 [A-Za-z0-9_-] 以外的字符换成 _，截到 100 位 */
  safe: boolean;
}

export interface PluginMapping {
  fields: Record<string, FieldRule[]>;
  /** auto：大于 10000 视为毫秒 */
  durationUnit: string;
  /** 'x' 表示作者与原帖按 X 的规则校验并互相推导 */
  platform: string;
  /** 没有取到 ID 时从视频地址生成；为 false 则丢弃该条 */
  idFromUrl: boolean;
}

export enum LinkType {
  /** 请求后读取 Location，不访问跳转目标 */
  REDIRECT = 'redirect',
  /** 从页面里用正则提取 */
  HTML = 'html'
}

/** 懒查询原帖 */
export interface LinkSpec {
  type: LinkType;
  /** urlCd 或 clipId */
  key: string;
  url: string;
  headers: Record<string, string>;
  /** 与 ResponseSpec.marker 相同 */
  marker: string;
  /** HTML：依次尝试，from 固定为 @page（整页文字） */
  sourceUrl: FieldRule[];
  author: FieldRule[];
}

export interface PluginSpec {
  schemaVersion: number;
  id: string;
  name: string;
  version: string;
  author: string;
  description: string;
  homepage: string;
  termsUrl: string;
  /** 允许请求的域名 */
  hosts: string[];
  /** 允许播放与下载的域名，每次重定向都校验；空表示任意公网域名（仅 v1） */
  mediaHosts: string[];
  imageHosts: string[];
  minIntervalMs: number;
  cacheMinutes: number;
  requests: PluginRequest[];
  channels: PluginChannel[];
  sorts: PluginOption[];
  categories: PluginOption[];
  /** 首页推荐混合的榜单 ID */
  recommend: string[];
  mapping: PluginMapping;
  links: LinkSpec | null;
}

export interface ParseResult {
  ok: boolean;
  plugin: PluginSpec | null;
  error: string;
}

export type JsonRecord = Record<string, Object>;

export const FIELD_NAMES: string[] = ['videoUrl', 'id', 'urlCd', 'clipId', 'sourceUrl', 'author', 'authorUrl',
  'title', 'thumbnail', 'duration', 'playCount', 'favoriteCount', 'commentCount', 'likesEstimated', 'publishedAt'];

export function isRecord(value: Object | undefined | null): boolean {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value);
}

/** 插件会访问的全部域名，安装前必须展示给用户 */
export function pluginHosts(plugin: PluginSpec): string[] {
  const out: string[] = [];
  for (const host of plugin.hosts.concat(plugin.mediaHosts).concat(plugin.imageHosts)) {
    if (!out.includes(host)) {
      out.push(host);
    }
  }
  return out;
}

/** 安装前需要提醒用户的问题 */
export function pluginWarnings(plugin: PluginSpec): string[] {
  const out: string[] = [];
  if (plugin.requests.some((request: PluginRequest): boolean => request.url.toLowerCase().startsWith('http://'))) {
    out.push('使用明文 HTTP，内容可能被网络中的其他人看到或篡改');
  }
  if (plugin.mediaHosts.length === 0) {
    out.push('没有声明视频域名，视频可能来自任意网站');
  }
  return out;
}
