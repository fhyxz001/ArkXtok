/**
 * 数据源目录：把用户导入的插件与 NAS 源合成一个列表，并负责抓取一页数据。
 * 手机端直接请求失败时不会偷偷换源，由用户选择。
 */
import { AppError, ErrorKind, errorText, isCanceled } from '../common/AppError';
import { delay } from '../common/Async';
import { asObject, JsonObject, objectList, parseObject, readFlag, readText } from '../common/Json';
import { cleanHandle, xPostHandle } from '../common/MediaRules';
import { isPublicHost, parseUrl, safeHttpUrl, UrlParts } from '../common/Url';
import { httpFetch, HttpOptions, httpOptions, HttpReply, replyText } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import { FeedPageResult, PageCursor, SourceInfo, SourceKind, SourceOption, SourceQuery } from '../model/Feed';
import { NasFeature } from '../model/Nas';
import { readFeedVideo, readSources } from '../model/NasCodec';
import { copyVideo, SourceLinks, VideoItem, VideoOrigin } from '../model/Video';
import {
  buildRequest, BuiltRequest, emptyPage, hasFallback, linkUrl, parseLinks, parsePage
} from '../plugin/PluginEngine';
import { LinkType, PluginChannel, PluginOption, PluginSpec, ResponseType } from '../plugin/PluginSpec';
import { SourceGate } from '../plugin/SourceGate';
import { nasApi, NasCall, nasGet, nasPost } from './NasApi';
import { nasServer } from './NasServer';
import { InstalledPlugin, plugins } from './Plugins';

const NAS_PAGE_SIZE: number = 30;
const MAX_BODY: number = 8 * 1024 * 1024;
/** 需要逐块用正则提取的网页 */
const MAX_HTML: number = 2 * 1024 * 1024;
const MAX_CACHED_PAGES: number = 40;

interface CachedPage {
  key: string;
  pluginId: string;
  at: number;
  page: FeedPageResult;
}

@ObservedV2
export class Sources {
  /** NAS 源在前，插件在后 */
  @Trace list: SourceInfo[] = [];
  /** 正在读取 NAS 源列表 */
  @Trace loading: boolean = false;
  /** 插件与 NAS 都已读取；在此之前 list 为空不代表没有数据源，界面应显示骨架屏 */
  @Trace loaded: boolean = false;
  /** NAS 源读取失败的原因；插件不受影响 */
  @Trace error: string = '';
  /** 正在查询原帖的视频 ID */
  @Trace resolvingIds: string[] = [];
  /** 最近一次查询成功、已补全原帖的视频；打开着的播放队列据此更新 */
  @Trace resolved: VideoItem | null = null;
  private nasList: SourceInfo[] = [];
  private nasBase: string = '';
  /** 插件与 NAS 都已读取。只有一半时不发布，否则会误把用户选的来源当成已删除 */
  private gathered: boolean = false;
  private cached: CachedPage[] = [];
  private readonly gates: Map<string, SourceGate> = new Map<string, SourceGate>();
  private readonly store: PrefStore = new PrefStore('arkxtok_sources');
  private readonly listeners: (() => void)[] = [];
  private readonly resolvedListeners: ((video: VideoItem) => void)[] = [];

  /** 启动时调用一次：先用上次的 NAS 源列表，连上后再更新 */
  start(): void {
    this.nasBase = this.store.text('nasBase', '');
    const saved: JsonObject | null = parseObject(this.store.text('nasSources', ''));
    this.nasList = saved === null ? [] : readSources(saved);
    plugins.onChange((): void => {
      this.cached = [];
      this.publish();
    });
    nasServer.onChange((): void => {
      if (!nasServer.paired) {
        this.dropNas();
      } else if (nasServer.online) {
        this.refresh().catch((): void => {
        });
      }
      this.publish();
    });
  }

  /** 由 Startup 在插件与 NAS 设置都读取后调用 */
  ready(): void {
    this.gathered = true;
    this.publish();
    this.loaded = true;
  }

  /** 列表变化时回调 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  /** 原帖查询成功后回调 */
  onResolved(listener: (video: VideoItem) => void): void {
    this.resolvedListeners.push(listener);
  }

  /** 更换网络出口后，站点之前的暂停不再适用 */
  resetGates(): void {
    this.gates.forEach((gate: SourceGate): void => gate.reset());
    this.cached = [];
  }

  find(key: string): SourceInfo | null {
    for (const source of this.list) {
      if (source.key === key) {
        return source;
      }
    }
    return null;
  }

  /** 重新读取 NAS 源并与插件合并。插件增删、配对变化时会自动调用。失败写进 error，不抛错 */
  async refresh(): Promise<void> {
    if (!nasServer.has(NasFeature.FEED)) {
      this.publish();
      return;
    }
    const generation: number = nasApi.generation;
    this.loading = true;
    this.error = '';
    try {
      const root: JsonObject = await nasApi.call(nasGet('/sources'));
      if (generation !== nasApi.generation) {
        return;
      }
      this.nasList = readSources(root);
      this.nasBase = nasApi.baseUrl;
      this.store.put('nasBase', this.nasBase);
      this.store.put('nasSources', JSON.stringify(root));
      this.store.save();
    } catch (e) {
      if (generation === nasApi.generation) {
        this.error = errorText(e as Object, '无法读取 NAS 的数据源');
      }
    } finally {
      this.loading = false;
      this.publish();
    }
  }

  /** 供 FeedPager 使用，失败抛 AppError。fresh 表示用户主动刷新，不使用缓存 */
  async fetchPage(source: SourceInfo, query: SourceQuery, cursor: PageCursor,
    fresh: boolean = false): Promise<FeedPageResult> {
    if (source.kind === SourceKind.NAS) {
      return this.nasPage(source, query, cursor, fresh);
    }
    const plugin: PluginSpec | null = plugins.find(source.id);
    if (plugin === null) {
      throw new AppError(ErrorKind.MISSING, '这个数据源已被删除');
    }
    try {
      return await this.pluginPage(plugin, buildRequest(plugin, query, cursor, false), cursor, fresh);
    } catch (e) {
      if (isCanceled(e as Object) || !hasFallback(plugin, query, cursor)) {
        throw e as Error;
      }
      return this.pluginPage(plugin, buildRequest(plugin, query, cursor, true), cursor, fresh);
    }
  }

  /** 播放、预取与下载时允许访问的视频域名；空数组表示任意公网域名 */
  mediaHosts(provider: string): string[] {
    const plugin: PluginSpec | null = plugins.find(provider);
    return plugin === null ? [] : plugin.mediaHosts;
  }

  /** 这条视频可以懒查询原帖链接 */
  canResolveLinks(video: VideoItem): boolean {
    if (video.origin !== VideoOrigin.ONLINE || video.sourceUrl.length > 0) {
      return false;
    }
    const plugin: PluginSpec | null = plugins.find(video.provider);
    return (plugin !== null && linkUrl(plugin, video).length > 0) || this.nasCanResolve(video);
  }

  /** 点「查询原帖」时调用；成功后信息流里的条目会自动更新。找不到时抛 AppError */
  async resolveLinks(video: VideoItem): Promise<SourceLinks> {
    if (this.resolvingIds.includes(video.id)) {
      throw new AppError(ErrorKind.CANCELED, '正在查询');
    }
    this.resolvingIds = this.resolvingIds.concat([video.id]);
    try {
      const plugin: PluginSpec | null = plugins.find(video.provider);
      const links: SourceLinks = plugin !== null && linkUrl(plugin, video).length > 0 ?
        await this.pluginLinks(plugin, video) : await this.nasLinks(video);
      if (links.sourceUrl.length === 0) {
        throw new AppError(ErrorKind.MISSING, '没有找到原帖');
      }
      const next: VideoItem = copyVideo(video);
      next.sourceUrl = links.sourceUrl;
      next.author = links.author.length > 0 ? links.author : video.author;
      next.authorUrl = links.authorUrl.length > 0 ? links.authorUrl : video.authorUrl;
      this.resolved = next;
      for (const listener of this.resolvedListeners) {
        listener(next);
      }
      return links;
    } finally {
      this.resolvingIds = this.resolvingIds.filter((id: string): boolean => id !== video.id);
    }
  }

  // ── NAS 源 ──

  private async nasPage(source: SourceInfo, query: SourceQuery, cursor: PageCursor,
    fresh: boolean): Promise<FeedPageResult> {
    const params: string[] = [`source=${encodeURIComponent(source.id)}`, `range=${encodeURIComponent(query.range)}`,
      `page=${cursor.page}`, `per_page=${NAS_PAGE_SIZE}`, `seed=${encodeURIComponent(cursor.seed)}`];
    if (query.sort.length > 0 && !source.rangesWithoutSort.includes(query.range)) {
      params.push(`sort=${encodeURIComponent(query.sort)}`);
    }
    if (query.category.length > 0) {
      params.push(`category=${encodeURIComponent(query.category)}`);
    }
    if (fresh && cursor.page === 1) {
      params.push('refresh=true');
    }
    const call: NasCall = nasGet(`/feed?${params.join('&')}`);
    // NAS 要先访问站点，耗时比普通接口长。
    call.totalMs = 45000;
    const root: JsonObject = await nasApi.call(call);
    const rows: JsonObject[] = objectList(root['items']);
    const items: VideoItem[] = [];
    for (const row of rows) {
      const video: VideoItem | null = readFeedVideo(row, (path: string): string => nasApi.absolute(path));
      if (video !== null) {
        video.provider = source.id;
        items.push(video);
      }
    }
    return {
      items: items,
      hasNext: readFlag(root, 'has_next', false) && rows.length > 0,
      next: { page: cursor.page + 1, cursor: '', offset: cursor.offset + rows.length, seed: cursor.seed }
    };
  }

  private dropNas(): void {
    if (this.nasList.length > 0) {
      this.nasList = [];
      this.nasBase = '';
      this.store.remove('nasSources');
      this.store.remove('nasBase');
      this.store.save();
    }
    this.error = '';
  }

  private nasCanResolve(video: VideoItem): boolean {
    return nasServer.has(NasFeature.FEED) && nasServer.sources.includes(video.provider) &&
      (video.clipId.length > 0 || video.urlCd.length > 0);
  }

  private async nasLinks(video: VideoItem): Promise<SourceLinks> {
    const body: Record<string, Object> = {
      'source': video.provider, 'url_cd': video.urlCd, 'clip_id': video.clipId
    };
    const call: NasCall = nasPost('/source-links', body);
    call.totalMs = 30000;
    const root: JsonObject = await nasApi.call(call);
    const url: string = safeHttpUrl(readText(root, 'source_url'));
    const named: string = cleanHandle(readText(root, 'author', 80));
    return {
      sourceUrl: url,
      author: named.length > 0 ? named : xPostHandle(url) ?? '',
      authorUrl: safeHttpUrl(readText(root, 'author_url'))
    };
  }

  // ── 插件 ──

  private async pluginPage(plugin: PluginSpec, built: BuiltRequest, cursor: PageCursor,
    fresh: boolean): Promise<FeedPageResult> {
    const key: string = `${plugin.id} ${cursor.offset} ${built.url}`;
    const lifeMs: number = plugin.cacheMinutes * 60000;
    if (fresh && cursor.page === 1) {
      this.cached = this.cached.filter((item: CachedPage): boolean => item.pluginId !== plugin.id);
    }
    const known: CachedPage | undefined = this.cached.find((item: CachedPage): boolean => item.key === key);
    if (known !== undefined && Date.now() - known.at < lifeMs) {
      return known.page;
    }
    const page: FeedPageResult = await this.gate(plugin).run(async (): Promise<FeedPageResult> => {
      const reply: HttpReply = await this.request(plugin, built.url, built.headers, 2,
        built.request.response.type === ResponseType.HTML ? MAX_HTML : MAX_BODY);
      if (built.request.response.emptyStatus.includes(reply.status) && cursor.page > 1) {
        return emptyPage(cursor);
      }
      this.requireOk(plugin, reply);
      return parsePage(plugin, built, replyText(reply), cursor);
    });
    if (lifeMs > 0 && page.items.length > 0) {
      const entry: CachedPage = { key: key, pluginId: plugin.id, at: Date.now(), page: page };
      this.cached = [entry].concat(this.cached.filter((item: CachedPage): boolean => item.key !== key))
        .slice(0, MAX_CACHED_PAGES);
    }
    return page;
  }

  private async pluginLinks(plugin: PluginSpec, video: VideoItem): Promise<SourceLinks> {
    const redirect: boolean = plugin.links !== null && plugin.links.type === LinkType.REDIRECT;
    const headers: Record<string, string> = plugin.links === null ? {} : plugin.links.headers;
    return this.gate(plugin).run(async (): Promise<SourceLinks> => {
      const reply: HttpReply = await this.request(plugin, linkUrl(plugin, video), headers, redirect ? 0 : 2, MAX_HTML);
      if (redirect) {
        this.rejectBlocked(plugin, reply);
        return parseLinks(plugin, reply.headers['location'] ?? '', true);
      }
      this.requireOk(plugin, reply);
      return parseLinks(plugin, replyText(reply), false);
    });
  }

  private request(plugin: PluginSpec, url: string, headers: Record<string, string>,
    redirects: number, maxBytes: number): Promise<HttpReply> {
    const options: HttpOptions = httpOptions((target: string): boolean => {
      const parts: UrlParts | null = parseUrl(target);
      return parts !== null && !parts.hasUser && isPublicHost(parts.host) && plugin.hosts.includes(parts.host);
    });
    for (const name of Object.keys(headers)) {
      options.headers[name] = headers[name];
    }
    options.maxRedirects = redirects;
    options.maxBytes = maxBytes;
    return httpFetch(url, options);
  }

  /** 被站点限制时停止请求一段时间，继续重试只会让封锁更久 */
  private rejectBlocked(plugin: PluginSpec, reply: HttpReply): void {
    if (reply.status === 403 || reply.status === 429 || reply.headers['cf-mitigated'] === 'challenge') {
      throw new AppError(ErrorKind.BLOCKED, `${plugin.name} 限制了当前网络的访问，请 15 分钟后再试，或更换代理`,
        false, reply.status);
    }
  }

  private requireOk(plugin: PluginSpec, reply: HttpReply): void {
    this.rejectBlocked(plugin, reply);
    if (reply.status < 200 || reply.status >= 300) {
      throw new AppError(ErrorKind.NETWORK, `${plugin.name} 返回 HTTP ${reply.status}，请稍后重试`,
        reply.status >= 500, reply.status);
    }
  }

  private gate(plugin: PluginSpec): SourceGate {
    const known: SourceGate | undefined = this.gates.get(plugin.id);
    if (known !== undefined) {
      return known;
    }
    const created: SourceGate = new SourceGate(plugin.name, plugin.minIntervalMs, (): number => Date.now(), delay);
    this.gates.set(plugin.id, created);
    return created;
  }

  private publish(): void {
    if (!this.gathered) {
      return;
    }
    const fromNas: SourceInfo[] = nasServer.paired ? this.nasList : [];
    const next: SourceInfo[] = fromNas.concat(plugins.installed
      .filter((item: InstalledPlugin): boolean => item.enabled)
      .map((item: InstalledPlugin): SourceInfo => pluginSource(item.spec)));
    if (JSON.stringify(next) === JSON.stringify(this.list)) {
      return;
    }
    this.list = next;
    for (const listener of this.listeners) {
      listener();
    }
  }
}

/** 插件在界面上的样子，与 NAS 源完全一致 */
export function pluginSource(plugin: PluginSpec): SourceInfo {
  const option: (item: PluginOption) => SourceOption = (item: PluginOption): SourceOption =>
    ({ id: item.id, label: item.label });
  const ids: string[] = plugin.channels.map((channel: PluginChannel): string => channel.id);
  const recommend: string[] = plugin.recommend.filter((id: string): boolean => ids.includes(id));
  return {
    key: `plugin:${plugin.id}`,
    id: plugin.id,
    label: plugin.name,
    note: plugin.description,
    kind: SourceKind.PLUGIN,
    ranges: plugin.channels.map((channel: PluginChannel): SourceOption => ({ id: channel.id, label: channel.label })),
    sorts: plugin.sorts.map(option),
    categories: plugin.categories.map(option),
    rangesWithoutSort: plugin.channels.filter((channel: PluginChannel): boolean => !channel.sortable)
      .map((channel: PluginChannel): string => channel.id),
    recommend: recommend.length > 0 ? recommend : ids.slice(0, 1),
    termsUrl: plugin.termsUrl
  };
}

export const sources: Sources = new Sources();
