/**
 * 插件导入校验：把不可信的 JSON 文本解析成 PluginSpec，任何问题都给出中文原因。
 * 纯逻辑，不依赖系统 Kit。
 */
import { isPublicHost, parseUrl, UrlParts } from '../common/Url';
import {
  FIELD_NAMES, FieldRule, HtmlField, isRecord, JsonRecord, LinkSpec, LinkType, PaginationSpec, PaginationType,
  ParseResult, PluginChannel, PluginMapping, PluginOption, PluginRequest, PluginRoute, PluginSpec, QueryParam,
  ResponseSpec, ResponseType
} from './PluginSpec';
import { SafeRegex } from './SafeRegex';

export const MAX_PLUGIN_CHARS: number = 256 * 1024;

const BUILT_IN_VARS: string[] = ['page', 'perPage', 'offset', 'cursor', 'seed', 'sort', 'category'];
const FORBIDDEN_HEADERS: string[] = ['authorization', 'cookie', 'proxy-authorization', 'host', 'content-length',
  'range', 'connection', 'transfer-encoding'];

/** 校验时用它中断，message 直接显示给用户 */
class SpecError extends Error {
}

/** 校验并解析插件文本，不抛错 */
export function parsePlugin(raw: string): ParseResult {
  if (raw.length > MAX_PLUGIN_CHARS) {
    return { ok: false, plugin: null, error: '插件文件过大' };
  }
  let root: Object | null = null;
  try {
    root = JSON.parse(raw) as Object | null;
  } catch (e) {
    return { ok: false, plugin: null, error: '不是合法的 JSON' };
  }
  if (root === null || !isRecord(root)) {
    return { ok: false, plugin: null, error: '插件必须是一个 JSON 对象' };
  }
  try {
    const reader: PluginReader = new PluginReader(root as JsonRecord);
    return { ok: true, plugin: reader.read(), error: '' };
  } catch (e) {
    return { ok: false, plugin: null, error: e instanceof SpecError ? e.message : '插件内容无法解析' };
  }
}

class PluginReader {
  private readonly root: JsonRecord;

  constructor(root: JsonRecord) {
    this.root = root;
  }

  read(): PluginSpec {
    const version: Object | undefined = this.root['schemaVersion'];
    if (version === 1) {
      return this.readV1();
    }
    if (version === 2) {
      return this.readV2();
    }
    throw new SpecError(`不支持 schemaVersion ${typeof version === 'number' ? version : '（缺失）'}，当前支持 1 和 2`);
  }

  // ── v1：单个 JSON 接口 ──

  private readV1(): PluginSpec {
    if (this.text(this.root, 'type', 'type', 40) !== 'http-json') {
      throw new SpecError('type 只支持 http-json');
    }
    const source: JsonRecord = this.record(this.root, 'request', 'request');
    const method: string = this.text(source, 'method', 'request.method', 10);
    if (method.length > 0 && method.toUpperCase() !== 'GET') {
      throw new SpecError('request.method 只支持 GET');
    }
    const url: string = this.text(source, 'url', 'request.url', 2048);
    const parts: UrlParts | null = parseUrl(url);
    if (parts === null || parts.hasUser || parts.hasFragment) {
      throw new SpecError('request.url 必须是 http(s) 地址');
    }
    if (!isPublicHost(parts.host)) {
      throw new SpecError('request.url 不能指向本机、局域网或 IP 地址');
    }
    const paging: JsonRecord = this.optionalRecord(this.root, 'pagination', 'pagination');
    const pagination: PaginationSpec = this.emptyPagination();
    pagination.start = this.integer(paging, 'pageStart', 'pagination.pageStart', 0, 1000000, 1);
    pagination.perPage = this.integer(paging, 'perPage', 'pagination.perPage', 1, 200, 30);
    pagination.minItems = pagination.perPage;
    pagination.currentPagePath = this.text(paging, 'currentPagePath', 'pagination.currentPagePath', 200);
    pagination.totalPagesPath = this.text(paging, 'totalPagesPath', 'pagination.totalPagesPath', 200);
    const response: ResponseSpec = this.emptyResponse();
    response.itemsPath = this.text(paging, 'itemsPath', 'pagination.itemsPath', 200);
    if (response.itemsPath.length === 0) {
      response.itemsPath = 'items';
    }
    const request: PluginRequest = {
      name: 'main',
      url: url,
      firstUrl: '',
      query: this.query(source, 'request.query'),
      headers: this.headers(source, 'request.headers'),
      defaultSort: '',
      response: response,
      pagination: pagination
    };
    const options: PluginOption[] = this.options('channels');
    const channels: PluginChannel[] = (options.length > 0 ? options : [this.option('default', '推荐', '')])
      .map((option: PluginOption): PluginChannel => {
        const vars: Record<string, string> = {};
        vars['channel'] = option.value;
        return {
          id: option.id,
          label: option.label,
          sortable: true,
          perPage: 0,
          route: { request: 'main', vars: vars, defaultSort: '' },
          withCategory: null,
          fallback: null
        };
      });
    return this.finish(1, [parts.host], [], [], [request], channels, this.mapping(true), null);
  }

  // ── v2 ──

  private readV2(): PluginSpec {
    const hosts: string[] = this.hosts('hosts', true);
    const mediaHosts: string[] = this.hosts('mediaHosts', true);
    const imageHosts: string[] = this.hosts('imageHosts', false);
    const requests: PluginRequest[] = this.requests(hosts);
    const channels: PluginChannel[] = this.channels(requests);
    for (const request of requests) {
      const routes: PluginRoute[] = [];
      for (const channel of channels) {
        for (const route of [channel.route, channel.withCategory, channel.fallback]) {
          if (route !== null && route.request === request.name) {
            routes.push(route);
          }
        }
      }
      if (routes.length === 0) {
        throw new SpecError(`requests.${request.name} 没有被任何榜单使用`);
      }
      this.checkPlaceholders(request, routes);
    }
    return this.finish(2, hosts, mediaHosts, imageHosts, requests, channels, this.mapping(false), this.links(hosts));
  }

  private finish(version: number, hosts: string[], mediaHosts: string[], imageHosts: string[],
    requests: PluginRequest[], channels: PluginChannel[], mapping: PluginMapping, links: LinkSpec | null): PluginSpec {
    const id: string = this.text(this.root, 'id', 'id', 32);
    if (!new RegExp('^[a-z0-9][a-z0-9_-]{0,31}$').test(id)) {
      throw new SpecError('id 必填，只能包含小写字母、数字、- 和 _，且不超过 32 位');
    }
    const name: string = this.text(this.root, 'name', 'name', 40);
    const pluginVersion: string = this.text(this.root, 'version', 'version', 32);
    if (name.length === 0 || pluginVersion.length === 0) {
      throw new SpecError('name 和 version 必填');
    }
    const ids: string[] = channels.map((channel: PluginChannel): string => channel.id);
    const recommend: string[] = this.strings(this.root, 'recommend', 'recommend', 6);
    for (const item of recommend) {
      if (!ids.includes(item)) {
        throw new SpecError(`recommend 里的 ${item} 不是已声明的榜单`);
      }
    }
    return {
      schemaVersion: version,
      id: id,
      name: name,
      version: pluginVersion,
      author: this.text(this.root, 'author', 'author', 80),
      description: this.text(this.root, 'description', 'description', 300),
      homepage: this.link('homepage'),
      termsUrl: this.link('termsUrl'),
      hosts: hosts,
      mediaHosts: mediaHosts,
      imageHosts: imageHosts,
      minIntervalMs: this.integer(this.root, 'minIntervalMs', 'minIntervalMs', 0, 60000, 1000),
      cacheMinutes: this.integer(this.root, 'cacheMinutes', 'cacheMinutes', 0, 1440, version === 1 ? 0 : 15),
      requests: requests,
      channels: channels,
      sorts: this.options('sorts'),
      categories: this.options('categories'),
      recommend: recommend,
      mapping: mapping,
      links: links
    };
  }

  private requests(hosts: string[]): PluginRequest[] {
    const source: JsonRecord = this.record(this.root, 'requests', 'requests');
    const names: string[] = Object.keys(source);
    if (names.length === 0 || names.length > 8) {
      throw new SpecError('requests 需要 1-8 个请求');
    }
    return names.map((name: string): PluginRequest => {
      const where: string = `requests.${name}`;
      const item: JsonRecord = this.record(source, name, where);
      return {
        name: name,
        url: this.requestUrl(item, 'url', where, hosts, true),
        firstUrl: this.requestUrl(item, 'firstUrl', where, hosts, false),
        query: this.query(item, `${where}.query`),
        headers: this.headers(item, `${where}.headers`),
        defaultSort: this.text(item, 'defaultSort', `${where}.defaultSort`, 60),
        response: this.response(this.record(item, 'response', `${where}.response`), `${where}.response`),
        pagination: this.pagination(this.optionalRecord(item, 'pagination', `${where}.pagination`),
          `${where}.pagination`)
      };
    });
  }

  private requestUrl(item: JsonRecord, key: string, where: string, hosts: string[], required: boolean): string {
    const url: string = this.text(item, key, `${where}.${key}`, 2048);
    if (url.length === 0 && !required) {
      return '';
    }
    // 变量只能出现在路径里，先换成普通字符再校验，防止用变量拼出别的主机。
    const parts: UrlParts | null = parseUrl(url.replace(new RegExp('\\{[A-Za-z]+\\}', 'g'), 'x'));
    const slash: number = url.indexOf('/', 8);
    const authority: string = slash < 0 ? url : url.substring(0, slash);
    if (parts === null || parts.scheme !== 'https' || parts.port !== 443 || parts.hasUser || parts.hasFragment ||
      parts.query.length > 0 || authority.includes('{')) {
      throw new SpecError(`${where}.${key} 必须是 https 地址，变量只能用在路径里，参数写进 query`);
    }
    if (!hosts.includes(parts.host)) {
      throw new SpecError(`${where}.${key} 的域名 ${parts.host} 没有写进 hosts`);
    }
    return url;
  }

  private response(item: JsonRecord, where: string): ResponseSpec {
    const out: ResponseSpec = this.emptyResponse();
    const type: string = this.text(item, 'type', `${where}.type`, 20);
    out.emptyStatus = this.numbers(item, 'emptyStatus', `${where}.emptyStatus`);
    if (type === 'json') {
      out.itemsPath = this.text(item, 'itemsPath', `${where}.itemsPath`, 200);
    } else if (type === 'html') {
      out.type = ResponseType.HTML;
      out.flags = this.text(item, 'flags', `${where}.flags`, 2);
      out.itemStart = this.pattern(item, 'itemStart', `${where}.itemStart`, out.flags, true);
      out.itemEnd = this.pattern(item, 'itemEnd', `${where}.itemEnd`, out.flags, false);
      out.fields = this.htmlFields(item['fields'], `${where}.fields`);
    } else if (type === 'embedded-json') {
      out.type = ResponseType.EMBEDDED_JSON;
      out.marker = this.text(item, 'marker', `${where}.marker`, 60);
      out.arrayKeys = this.strings(item, 'arrayKeys', `${where}.arrayKeys`, 10);
      if (out.arrayKeys.length === 0) {
        throw new SpecError(`${where}.arrayKeys 必填`);
      }
      out.requireKeys = this.keyGroups(item['requireKeys'], `${where}.requireKeys`);
    } else {
      throw new SpecError(`${where}.type 只能是 json、html 或 embedded-json`);
    }
    return out;
  }

  private htmlFields(value: Object | undefined, where: string): HtmlField[] {
    if (!Array.isArray(value) || value.length === 0 || value.length > 20) {
      throw new SpecError(`${where} 需要 1-20 条提取规则`);
    }
    const out: HtmlField[] = [];
    for (let i = 0; i < value.length; i++) {
      const at: string = `${where}[${i}]`;
      const entry: Object = value[i] as Object;
      if (!isRecord(entry)) {
        throw new SpecError(`${at} 必须是对象`);
      }
      const field: JsonRecord = entry as JsonRecord;
      const flags: string = this.text(field, 'flags', `${at}.flags`, 2);
      const names: string[] = this.strings(field, 'names', `${at}.names`, 10);
      const pattern: string = this.pattern(field, 'pattern', `${at}.pattern`, flags, true);
      if (names.length === 0 || names.length > Math.max(1, SafeRegex.compile(pattern, flags).groupCount)) {
        throw new SpecError(`${at}.names 的数量必须与正则分组对应`);
      }
      out.push({ names: names, pattern: pattern, flags: flags });
    }
    return out;
  }

  private keyGroups(value: Object | undefined, where: string): string[][] {
    if (value === undefined) {
      return [];
    }
    if (!Array.isArray(value) || value.length > 6) {
      throw new SpecError(`${where} 必须是数组，且不超过 6 组`);
    }
    return value.map((group: Object): string[] => this.stringArray(group, where, 6));
  }

  private pagination(item: JsonRecord, where: string): PaginationSpec {
    const out: PaginationSpec = this.emptyPagination();
    const type: string = this.text(item, 'type', `${where}.type`, 20);
    if (type.length > 0) {
      const types: PaginationType[] = [PaginationType.PAGE, PaginationType.OFFSET, PaginationType.CURSOR,
        PaginationType.RANDOM, PaginationType.NONE];
      const found: number = types.map((value: PaginationType): string => value).indexOf(type);
      if (found < 0) {
        throw new SpecError(`${where}.type 只能是 page、offset、cursor、random 或 none`);
      }
      out.type = types[found];
    }
    out.start = this.integer(item, 'start', `${where}.start`, 0, 1000000, 1);
    out.perPage = this.integer(item, 'perPage', `${where}.perPage`, 1, 200, 30);
    out.minItems = this.integer(item, 'minItems', `${where}.minItems`, 1, 200, out.perPage);
    out.currentPagePath = this.text(item, 'currentPagePath', `${where}.currentPagePath`, 200);
    out.totalPagesPath = this.text(item, 'totalPagesPath', `${where}.totalPagesPath`, 200);
    out.totalPath = this.text(item, 'totalPath', `${where}.totalPath`, 200);
    out.nextCursorPath = this.text(item, 'nextCursorPath', `${where}.nextCursorPath`, 200);
    out.lastPagePattern = this.pattern(item, 'lastPagePattern', `${where}.lastPagePattern`, '', false);
    if (out.type === PaginationType.CURSOR && out.nextCursorPath.length === 0) {
      throw new SpecError(`${where}.nextCursorPath 必填`);
    }
    if (out.lastPagePattern.length > 0 && SafeRegex.compile(out.lastPagePattern).groupCount < 1) {
      throw new SpecError(`${where}.lastPagePattern 需要一个捕获页码的分组`);
    }
    return out;
  }

  private channels(requests: PluginRequest[]): PluginChannel[] {
    const list: Object | undefined = this.root['channels'];
    if (!Array.isArray(list) || list.length === 0 || list.length > 30) {
      throw new SpecError('channels 需要 1-30 个榜单');
    }
    const names: string[] = requests.map((request: PluginRequest): string => request.name);
    const seen: string[] = [];
    return list.map((value: Object, index: number): PluginChannel => {
      const where: string = `channels[${index}]`;
      if (!isRecord(value)) {
        throw new SpecError(`${where} 必须是对象`);
      }
      const item: JsonRecord = value as JsonRecord;
      const id: string = this.text(item, 'id', `${where}.id`, 40);
      const label: string = this.text(item, 'label', `${where}.label`, 20);
      if (id.length === 0 || label.length === 0 || seen.includes(id)) {
        throw new SpecError(`${where} 的 id 和 label 必填，且 id 不能重复`);
      }
      seen.push(id);
      return {
        id: id,
        label: label,
        sortable: this.flag(item, 'sortable', `${where}.sortable`, true),
        perPage: this.integer(item, 'perPage', `${where}.perPage`, 1, 200, 0),
        route: this.route(item, where, names),
        withCategory: this.optionalRoute(item, 'withCategory', where, names),
        fallback: this.optionalRoute(item, 'fallback', where, names)
      };
    });
  }

  private optionalRoute(item: JsonRecord, key: string, where: string, names: string[]): PluginRoute | null {
    return item[key] === undefined ? null : this.route(this.record(item, key, `${where}.${key}`), `${where}.${key}`,
      names);
  }

  private route(item: JsonRecord, where: string, names: string[]): PluginRoute {
    const request: string = this.text(item, 'request', `${where}.request`, 40);
    if (!names.includes(request)) {
      throw new SpecError(`${where}.request 必须是 requests 里的名称`);
    }
    const vars: Record<string, string> = this.stringMap(item, 'vars', `${where}.vars`, 300);
    for (const key of Object.keys(vars)) {
      if (!new RegExp('^[A-Za-z]{1,20}$').test(key) || BUILT_IN_VARS.includes(key)) {
        throw new SpecError(`${where}.vars.${key} 的名称不可用`);
      }
      if (vars[key].split('/').some((part: string): boolean => part === '.' || part === '..')) {
        throw new SpecError(`${where}.vars.${key} 不能包含 . 或 .. 路径`);
      }
    }
    return { request: request, vars: vars, defaultSort: this.text(item, 'defaultSort', `${where}.defaultSort`, 60) };
  }

  private links(hosts: string[]): LinkSpec | null {
    if (this.root['links'] === undefined) {
      return null;
    }
    const item: JsonRecord = this.record(this.root, 'links', 'links');
    const type: string = this.text(item, 'type', 'links.type', 20);
    const key: string = this.text(item, 'key', 'links.key', 20);
    if (type !== 'redirect' && type !== 'html') {
      throw new SpecError('links.type 只能是 redirect 或 html');
    }
    if (key !== 'urlCd' && key !== 'clipId') {
      throw new SpecError('links.key 只能是 urlCd 或 clipId');
    }
    const url: string = this.requestUrl(item, 'url', 'links', hosts, true);
    const names: string[] = this.placeholders(url);
    if (names.length !== 1 || names[0] !== key) {
      throw new SpecError(`links.url 需要且只能包含 {${key}}`);
    }
    return {
      type: type === 'html' ? LinkType.HTML : LinkType.REDIRECT,
      key: key,
      url: url,
      headers: this.headers(item, 'links.headers'),
      marker: this.text(item, 'marker', 'links.marker', 60),
      sourceUrl: this.rules(item['sourceUrl'], 'links.sourceUrl', false),
      author: this.rules(item['author'], 'links.author', false)
    };
  }

  // ── 字段映射 ──

  private mapping(legacy: boolean): PluginMapping {
    const source: JsonRecord = this.record(this.root, 'mapping', 'mapping');
    const fields: Record<string, FieldRule[]> = {};
    for (const name of FIELD_NAMES) {
      fields[name] = this.rules(source[name], `mapping.${name}`, legacy);
    }
    if (fields['videoUrl'].length === 0) {
      throw new SpecError('mapping.videoUrl 必填');
    }
    const unit: string = this.text(source, 'durationUnit', 'mapping.durationUnit', 10);
    if (unit.length > 0 && unit !== 'auto' && unit !== 's' && unit !== 'ms') {
      throw new SpecError('mapping.durationUnit 只能是 auto、s 或 ms');
    }
    const platform: string = this.text(source, 'platform', 'mapping.platform', 10);
    if (platform.length > 0 && platform !== 'x') {
      throw new SpecError('mapping.platform 只能是 x');
    }
    return {
      fields: fields,
      durationUnit: unit.length > 0 ? unit : 'auto',
      platform: platform,
      idFromUrl: legacy || this.flag(source, 'idFromUrl', 'mapping.idFromUrl', fields['id'].length === 0)
    };
  }

  private rules(value: Object | undefined, where: string, legacy: boolean): FieldRule[] {
    if (value === undefined) {
      return [];
    }
    const list: Object[] = Array.isArray(value) ? value as Object[] : [value];
    if (list.length > 10) {
      throw new SpecError(`${where} 最多 10 条规则`);
    }
    return list.map((item: Object): FieldRule => {
      if (typeof item === 'string') {
        if (item.length === 0 || item.length > 200) {
          throw new SpecError(`${where} 的字段路径长度必须是 1-200`);
        }
        return this.pathRule(item);
      }
      if (legacy || !isRecord(item)) {
        throw new SpecError(`${where} 必须是字段路径${legacy ? '' : '或规则对象'}`);
      }
      return this.ruleObject(item as JsonRecord, where);
    });
  }

  private ruleObject(source: JsonRecord, where: string): FieldRule {
    const rule: FieldRule = this.pathRule(this.text(source, 'from', `${where}.from`, 200));
    rule.template = this.text(source, 'template', `${where}.template`, 500);
    rule.flags = this.text(source, 'flags', `${where}.flags`, 2);
    rule.match = this.pattern(source, 'match', `${where}.match`, rule.flags, false);
    rule.remove = this.pattern(source, 'remove', `${where}.remove`, rule.flags, false);
    rule.output = this.text(source, 'output', `${where}.output`, 300);
    rule.requires = this.text(source, 'requires', `${where}.requires`, 200);
    rule.decode = this.text(source, 'decode', `${where}.decode`, 10);
    rule.upgrade = this.flag(source, 'upgrade', `${where}.upgrade`, false);
    rule.safe = this.flag(source, 'safe', `${where}.safe`, false);
    if ((rule.from.length === 0) === (rule.template.length === 0)) {
      throw new SpecError(`${where} 的 from 和 template 需要且只能写一个`);
    }
    if (rule.output.length > 0 && rule.match.length === 0) {
      throw new SpecError(`${where}.output 需要配合 match 使用`);
    }
    if (rule.decode.length > 0 && rule.decode !== 'html' && rule.decode !== 'json') {
      throw new SpecError(`${where}.decode 只能是 html 或 json`);
    }
    return rule;
  }

  private pathRule(path: string): FieldRule {
    return {
      from: path,
      template: '',
      match: '',
      flags: '',
      output: '',
      remove: '',
      requires: '',
      decode: '',
      upgrade: false,
      safe: false
    };
  }

  // ── 基础读取 ──

  private emptyResponse(): ResponseSpec {
    return {
      type: ResponseType.JSON,
      itemsPath: '',
      itemStart: '',
      itemEnd: '',
      flags: '',
      fields: [],
      marker: '',
      arrayKeys: [],
      requireKeys: [],
      emptyStatus: []
    };
  }

  private emptyPagination(): PaginationSpec {
    return {
      type: PaginationType.PAGE,
      start: 1,
      perPage: 30,
      currentPagePath: '',
      totalPagesPath: '',
      totalPath: '',
      nextCursorPath: '',
      lastPagePattern: '',
      minItems: 30
    };
  }

  private option(id: string, label: string, value: string): PluginOption {
    return { id: id, label: label, value: value };
  }

  private options(key: string): PluginOption[] {
    const list: Object | undefined = this.root[key];
    if (list === undefined) {
      return [];
    }
    if (!Array.isArray(list) || list.length > 60) {
      throw new SpecError(`${key} 必须是数组，且不超过 60 项`);
    }
    const seen: string[] = [];
    return list.map((value: Object, index: number): PluginOption => {
      const where: string = `${key}[${index}]`;
      if (!isRecord(value)) {
        throw new SpecError(`${where} 必须是对象`);
      }
      const item: JsonRecord = value as JsonRecord;
      const id: string = this.text(item, 'id', `${where}.id`, 60);
      const label: string = this.text(item, 'label', `${where}.label`, 20);
      if (id.length === 0 || label.length === 0 || seen.includes(id)) {
        throw new SpecError(`${where} 的 id 和 label 必填，且 id 不能重复`);
      }
      seen.push(id);
      return this.option(id, label, item['value'] === undefined ? id : this.text(item, 'value', `${where}.value`, 200));
    });
  }

  private hosts(key: string, required: boolean): string[] {
    const list: string[] = this.strings(this.root, key, key, 20).map((host: string): string => host.toLowerCase());
    if (required && list.length === 0) {
      throw new SpecError(`${key} 必填，需要列出允许访问的域名`);
    }
    for (const host of list) {
      const parts: UrlParts | null = parseUrl(`https://${host}/`);
      if (parts === null || parts.host !== host || !isPublicHost(host)) {
        throw new SpecError(`${key} 里的 ${host} 不是有效的公网域名`);
      }
    }
    return list;
  }

  private query(item: JsonRecord, where: string): QueryParam[] {
    const source: JsonRecord = this.optionalRecord(item, 'query', where);
    const names: string[] = Object.keys(source);
    if (names.length > 30) {
      throw new SpecError(`${where} 的参数过多`);
    }
    return names.map((name: string): QueryParam => {
      const value: Object = source[name];
      if (typeof value === 'string') {
        return { name: name, value: value, omit: [] };
      }
      if (!isRecord(value)) {
        throw new SpecError(`${where}.${name} 必须是字符串`);
      }
      const record: JsonRecord = value as JsonRecord;
      return {
        name: name,
        value: this.text(record, 'value', `${where}.${name}.value`, 300),
        omit: this.strings(record, 'omit', `${where}.${name}.omit`, 5)
      };
    });
  }

  private headers(item: JsonRecord, where: string): Record<string, string> {
    const headers: Record<string, string> = this.stringMap(item, 'headers', where, 500);
    for (const name of Object.keys(headers)) {
      if (!new RegExp('^[A-Za-z0-9-]{1,60}$').test(name) || new RegExp('[\\r\\n\\0]').test(headers[name])) {
        throw new SpecError(`${where}.${name} 不合法`);
      }
      if (FORBIDDEN_HEADERS.includes(name.toLowerCase())) {
        throw new SpecError(`${where} 不允许包含 ${name}`);
      }
    }
    return headers;
  }

  /** 确认每个变量都有值，避免把 {xxx} 原样发给站点 */
  private checkPlaceholders(request: PluginRequest, routes: PluginRoute[]): void {
    let names: string[] = this.placeholders(request.url).concat(this.placeholders(request.firstUrl));
    for (const param of request.query) {
      names = names.concat(this.placeholders(param.value));
    }
    for (const name of names) {
      if (!BUILT_IN_VARS.includes(name) &&
        routes.some((route: PluginRoute): boolean => route.vars[name] === undefined)) {
        throw new SpecError(`requests.${request.name} 里的 {${name}} 没有对应的变量`);
      }
    }
  }

  private placeholders(text: string): string[] {
    const out: string[] = [];
    const pattern: RegExp = new RegExp('\\{([A-Za-z]+)\\}', 'g');
    let match: RegExpExecArray | null = pattern.exec(text);
    while (match !== null) {
      out.push(match[1]);
      match = pattern.exec(text);
    }
    return out;
  }

  private pattern(item: JsonRecord, key: string, where: string, flags: string, required: boolean): string {
    const pattern: string = this.text(item, key, where, 600);
    if (pattern.length === 0) {
      if (required) {
        throw new SpecError(`${where} 必填`);
      }
      return '';
    }
    try {
      SafeRegex.compile(pattern, flags);
    } catch (e) {
      throw new SpecError(`${where}：${(e as Error).message}`);
    }
    return pattern;
  }

  private link(key: string): string {
    const url: string = this.text(this.root, key, key, 500);
    const parts: UrlParts | null = parseUrl(url);
    return parts !== null && !parts.hasUser ? url : '';
  }

  private record(item: JsonRecord, key: string, where: string): JsonRecord {
    if (!isRecord(item[key])) {
      throw new SpecError(`${where} 必填，且必须是对象`);
    }
    return item[key] as JsonRecord;
  }

  private optionalRecord(item: JsonRecord, key: string, where: string): JsonRecord {
    return item[key] === undefined ? {} : this.record(item, key, where);
  }

  private text(item: JsonRecord, key: string, where: string, max: number): string {
    const value: Object | undefined | null = item[key];
    if (value === undefined || value === null) {
      return '';
    }
    if (typeof value !== 'string') {
      throw new SpecError(`${where} 必须是字符串`);
    }
    if (value.length > max) {
      throw new SpecError(`${where} 不能超过 ${max} 个字符`);
    }
    return value;
  }

  private integer(item: JsonRecord, key: string, where: string, min: number, max: number, fallback: number): number {
    const value: Object | undefined | null = item[key];
    if (value === undefined || value === null) {
      return fallback;
    }
    if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
      throw new SpecError(`${where} 必须是 ${min}-${max} 的整数`);
    }
    return value;
  }

  private flag(item: JsonRecord, key: string, where: string, fallback: boolean): boolean {
    const value: Object | undefined = item[key];
    if (value === undefined) {
      return fallback;
    }
    if (typeof value !== 'boolean') {
      throw new SpecError(`${where} 必须是 true 或 false`);
    }
    return value;
  }

  private strings(item: JsonRecord, key: string, where: string, max: number): string[] {
    return item[key] === undefined ? [] : this.stringArray(item[key], where, max);
  }

  private stringArray(value: Object, where: string, max: number): string[] {
    if (!Array.isArray(value) || value.length > max) {
      throw new SpecError(`${where} 必须是数组，且不超过 ${max} 项`);
    }
    return value.map((entry: Object): string => {
      if (typeof entry !== 'string' || entry.length > 300) {
        throw new SpecError(`${where} 只能包含字符串`);
      }
      return entry;
    });
  }

  private numbers(item: JsonRecord, key: string, where: string): number[] {
    const value: Object | undefined = item[key];
    if (value === undefined) {
      return [];
    }
    if (!Array.isArray(value) || value.length > 10) {
      throw new SpecError(`${where} 必须是状态码数组`);
    }
    return value.map((entry: Object): number => {
      if (typeof entry !== 'number' || entry < 400 || entry > 599) {
        throw new SpecError(`${where} 只能包含 400-599 的状态码`);
      }
      return entry;
    });
  }

  private stringMap(item: JsonRecord, key: string, where: string, max: number): Record<string, string> {
    const source: JsonRecord = this.optionalRecord(item, key, where);
    const out: Record<string, string> = {};
    for (const name of Object.keys(source)) {
      out[name] = this.text(source, name, `${where}.${name}`, max);
    }
    return out;
  }
}
