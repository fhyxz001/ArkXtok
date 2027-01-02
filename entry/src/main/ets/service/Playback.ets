/**
 * 把 VideoItem 解析成播放器能直接使用的来源，并负责预取与失败后的换源。
 * AVPlayer 本体、播放器池、手势与横屏由播放器组件管理。
 *
 * 系统播放器会自行跟随重定向，所以带账号的地址、需要跳转的地址都先在这里逐跳校验，再把最终地址交给它。
 */
import { batteryInfo } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { AppError, ErrorKind, isCanceled } from '../common/AppError';
import { canceledError, CancelToken } from '../common/Async';
import { parseUrl, trustedHttps, UrlParts } from '../common/Url';
import { fileSize, freeSpace, removeFile, toFileUri } from '../data/Files';
import { httpDownload, HttpOptions, httpOptions, HttpReply, httpResolve, replyTotal } from '../data/Http';
import { NasFeature } from '../model/Nas';
import { PreviewPolicy } from '../model/Prefs';
import { VideoItem, videoKey, VideoOrigin, VideoRecord } from '../model/Video';
import { localVideos } from './LocalVideos';
import { mediaCache } from './MediaCache';
import { nasFiles } from './NasFiles';
import { NasLocation } from './NasClients';
import { nasServer } from './NasServer';
import { network } from './Network';
import { proxy } from './Proxy';
import { records } from './Records';
import { settings } from './Settings';
import { sources } from './Sources';

const MB: number = 1024 * 1024;
/** 已解析的最终地址在这段时间内直接复用 */
const RESOLVED_MS: number = 5 * 60 * 1000;
/** 单个视频超过这个大小就不整段预取 */
const PREFETCH_BYTES: number = 40 * MB;
/** 走应用代理时先缓存再播放，允许更大的文件 */
const PROXIED_BYTES: number = 400 * MB;

export enum PlayableKind {
  /** 手机本地文件（下载、离线缓存、预取完成的缓存） */
  FILE = 'file',
  /** 直接访问原站 */
  ONLINE = 'online',
  /** WebDAV / OpenList / NAS 媒体库 */
  NAS = 'nas',
  /** NAS 代为拉流 */
  RELAY = 'relay'
}

/** 一次播放用的来源。用完必须调用 release()，否则文件句柄会泄漏 */
export class PlayableSource {
  readonly kind: PlayableKind;
  /** http(s) 地址；FILE 时为 file:// URI，也可直接给 Video 组件 */
  readonly url: string;
  /** 播放器请求时要带的请求头 */
  readonly headers: Record<string, string>;
  /** FILE 时有效的文件句柄；否则为 -1 */
  readonly fd: number;
  /** 正在播放用户下载到手机的文件（菜单里显示「切换到在线」） */
  readonly fromDownload: boolean;
  private readonly onRelease: () => void;
  private released: boolean = false;

  constructor(kind: PlayableKind, url: string, headers: Record<string, string>, fd: number,
    fromDownload: boolean, onRelease: () => void) {
    this.kind = kind;
    this.url = url;
    this.headers = headers;
    this.fd = fd;
    this.fromDownload = fromDownload;
    this.onRelease = onRelease;
  }

  /** player 必须处于 idle 状态。只设置来源，播放策略与后续状态由播放器处理 */
  async applyTo(player: media.AVPlayer): Promise<void> {
    if (this.fd >= 0) {
      player.fdSrc = { fd: this.fd };
    } else if (Object.keys(this.headers).length > 0) {
      await player.setMediaSource(media.createMediaSourceWithUrl(this.url, this.headers));
    } else {
      player.url = this.url;
    }
  }

  release(): void {
    if (!this.released) {
      this.released = true;
      this.onRelease();
    }
  }
}

export interface ResolveOptions {
  /** 忽略手机上的副本，强制在线播放 */
  onlineOnly: boolean;
  /** 已经失败过的来源，换下一个候选 */
  exclude: PlayableKind[];
  /** 用户划走时取消，避免继续占用流量；null 表示不取消 */
  token: CancelToken | null;
}

interface ResolvedUrl {
  url: string;
  at: number;
}

/** 下载用的地址。已经逐跳校验，不会再跳转 */
export interface TransferUrl {
  url: string;
  /** 字节；-1 未知 */
  size: number;
  /** 需要经过的代理；空字符串表示不用 */
  proxyUrl: string;
}

export class Playback {
  private readonly resolved: Map<string, ResolvedUrl> = new Map<string, ResolvedUrl>();
  private queue: VideoItem[] = [];
  private loading: string = '';
  private loadToken: CancelToken = new CancelToken();
  private running: boolean = false;
  /** 目标文件 → 正在进行的下载 */
  private readonly caching: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  /** 过大或失败的视频，本次启动内不再预取 */
  private readonly skipped: Set<string> = new Set<string>();

  /** 默认选项 */
  static options(): ResolveOptions {
    return { onlineOnly: false, exclude: [], token: null };
  }

  /**
   * 顺序：手机副本 → NAS 已有文件 → 原站（或 NAS 中转，取决于代理设置与来源）。
   * 签名链接过期后再调用一次即可得到新地址。失败抛 AppError：
   * kind 为 MISSING 表示文件不存在，retryable 表示可以原样重试。
   */
  async resolve(video: VideoItem, options: ResolveOptions): Promise<PlayableSource> {
    const found: PlayableSource | null = await this.pick(video, options);
    if (options.token !== null && options.token.canceled) {
      found?.release();
      throw canceledError();
    }
    if (found === null) {
      throw new AppError(ErrorKind.NETWORK, '没有可用的播放来源，请稍后重试', true);
    }
    return found;
  }

  /** 播放失败后取下一个候选来源；没有其他来源返回 null，由界面显示错误 */
  async fallback(video: VideoItem, failed: PlayableKind[],
    token: CancelToken | null = null): Promise<PlayableSource | null> {
    this.resolved.delete(videoKey(video));
    if (failed.includes(PlayableKind.FILE)) {
      // 预取的文件可能不完整，下次重新获取。
      await removeFile(mediaCache.target(video));
    }
    try {
      return await this.pick(video, { onlineOnly: failed.includes(PlayableKind.FILE), exclude: failed, token: token });
    } catch (e) {
      return null;
    }
  }

  /** 封面长按静音预览。按「动态预览」设置判断，不写历史、不触发预取 */
  async resolvePreview(video: VideoItem): Promise<PlayableSource> {
    const local: boolean = this.copyPath(video).length > 0;
    if (!local && settings.previews === PreviewPolicy.OFF) {
      throw new AppError(ErrorKind.UNSUPPORTED, '动态预览已关闭');
    }
    if (!local && settings.previews === PreviewPolicy.WIFI && !network.wifi) {
      throw new AppError(ErrorKind.UNSUPPORTED, '动态预览仅在 Wi-Fi 下启用');
    }
    return this.resolve(video, Playback.options());
  }

  /** 手机里有这条视频的副本（下载或离线缓存），菜单里可切换来源 */
  hasLocalCopy(video: VideoItem): boolean {
    return localVideos.pathOf(video).length > 0 || nasFiles.offlinePath(video).length > 0;
  }

  /** 当前网络与电量允许提前准备下一条；播放器池据此决定是否提前 prepare */
  allowsPreload(): boolean {
    if (!network.online || (settings.wifiOnly && !network.wifi)) {
      return false;
    }
    try {
      return batteryInfo.batterySOC > 15 || batteryInfo.chargingStatus === batteryInfo.BatteryChargeState.ENABLE;
    } catch (e) {
      return true;
    }
  }

  /** 翻页落定后调用，传入后面几条；数量与大小按网络、电量和空间自动决定。不会抛错 */
  prefetch(videos: VideoItem[]): void {
    const allowed: boolean = this.allowsPreload() && network.wifi && !settings.incognito;
    this.queue = allowed ? videos.slice(0, 3).filter((video: VideoItem): boolean => this.wantsPrefetch(video)) : [];
    if (this.loading.length > 0 &&
      !this.queue.some((video: VideoItem): boolean => videoKey(video) === this.loading)) {
      // 用户已经划走，不再为它花流量。
      this.loadToken.cancel();
    }
    if (!this.running && this.queue.length > 0) {
      this.drain();
    }
  }

  /** 离开播放页或进入后台时调用。不会抛错 */
  stopPrefetch(): void {
    this.queue = [];
    this.loadToken.cancel();
  }

  /** 供投屏使用：电视自行访问的地址，不能带账号，也不能是手机里的文件 */
  async castUrl(video: VideoItem): Promise<string> {
    const stored: string = await this.nasUrl(video);
    if (stored.length > 0) {
      return stored;
    }
    const relay: string = proxy.enabled || video.relayUrl.length > 0 ? await this.relayUrl(video) : '';
    if (relay.length > 0) {
      return relay;
    }
    if (proxy.enabled) {
      throw new AppError(ErrorKind.UNSUPPORTED, '使用代理时需要 NAS 中转才能投屏');
    }
    return this.onlineUrl(video, null);
  }

  /** 供下载使用：第 attempt 次尝试（从 0 开始）要访问的地址，失败后依次换用其他来源 */
  async transferUrl(video: VideoItem, attempt: number): Promise<TransferUrl> {
    const kinds: PlayableKind[] = this.order(video).filter((kind: PlayableKind): boolean =>
      kind === PlayableKind.ONLINE || (kind === PlayableKind.NAS ? nasServer.mediaKeyOf(video).length > 0 :
        nasServer.has(NasFeature.RELAY) && nasServer.online));
    const kind: PlayableKind = kinds[attempt % kinds.length];
    if (kind !== PlayableKind.ONLINE) {
      const url: string = kind === PlayableKind.NAS ? await this.nasUrl(video) : await this.relayUrl(video);
      if (url.length > 0) {
        return { url: url, size: kind === PlayableKind.NAS ? video.sizeBytes : -1, proxyUrl: '' };
      }
    }
    const reply: HttpReply = await httpResolve(video.src, this.mediaOptions(video, null));
    this.requireFound(reply);
    return { url: reply.url, size: replyTotal(reply), proxyUrl: proxy.activeUrl() };
  }

  // ── 选择来源 ──

  private async pick(video: VideoItem, options: ResolveOptions): Promise<PlayableSource | null> {
    if (!options.onlineOnly && !options.exclude.includes(PlayableKind.FILE)) {
      const downloaded: string = localVideos.pathOf(video);
      if (downloaded.length > 0) {
        return openFile(downloaded, true);
      }
      const offline: string = nasFiles.offlinePath(video);
      if (offline.length > 0) {
        return openFile(offline, false);
      }
      const cached: string = mediaCache.find(video);
      if (cached.length > 0) {
        return openFile(cached, false);
      }
    }
    if (video.origin === VideoOrigin.LOCAL) {
      // 下载的文件被删后，仍可按下载记录里的原站地址在线播放。
      const record: VideoRecord | null = video.hasDownloadRecord ? records.find(video) : null;
      if (record !== null && record.video.origin !== VideoOrigin.LOCAL) {
        return this.pickRemote(record.video, options);
      }
      if (options.exclude.length > 0) {
        return null;
      }
      throw new AppError(ErrorKind.MISSING, '文件已移动或删除，请重新扫描本地视频');
    }
    if (video.origin === VideoOrigin.NAS_FILE) {
      if (options.exclude.includes(PlayableKind.NAS)) {
        return null;
      }
      const location: NasLocation = await nasFiles.locate(video, options.token);
      return remote(PlayableKind.NAS, location.url, location.headers);
    }
    return this.pickRemote(video, options);
  }

  /** 依次尝试，单个来源失败时继续下一个；全部失败时抛出最能说明问题的原因 */
  private async pickRemote(video: VideoItem, options: ResolveOptions): Promise<PlayableSource | null> {
    let failure: Error | null = null;
    for (const kind of this.order(video)) {
      if (options.exclude.includes(kind)) {
        continue;
      }
      try {
        const source: PlayableSource | null = await this.open(video, kind, options.token);
        if (source !== null) {
          return source;
        }
      } catch (e) {
        if (isCanceled(e as Object)) {
          throw e as Error;
        }
        failure = failure === null || kind === PlayableKind.ONLINE ? e as Error : failure;
      }
    }
    if (failure !== null) {
      throw failure;
    }
    return null;
  }

  /** NAS 源的内容本来就由 NAS 代取，优先中转；自己抓到的优先直连 */
  private order(video: VideoItem): PlayableKind[] {
    const relayFirst: boolean = proxy.enabled || video.relayUrl.length > 0;
    return relayFirst ? [PlayableKind.NAS, PlayableKind.RELAY, PlayableKind.ONLINE] :
      [PlayableKind.NAS, PlayableKind.ONLINE, PlayableKind.RELAY];
  }

  /** 该来源不适用时返回 null */
  private async open(video: VideoItem, kind: PlayableKind, token: CancelToken | null): Promise<PlayableSource | null> {
    if (kind === PlayableKind.NAS) {
      const url: string = await this.nasUrl(video);
      return url.length === 0 ? null : remote(kind, url, {});
    }
    if (video.src.length === 0) {
      return null;
    }
    if (kind === PlayableKind.RELAY) {
      const url: string = await this.relayUrl(video);
      return url.length === 0 ? null : remote(kind, url, {});
    }
    if (proxy.enabled) {
      // 系统播放器不支持应用内代理，只能先通过代理缓存下来。
      const path: string = await this.cache(video, PROXIED_BYTES, token ?? new CancelToken());
      return openFile(path, false);
    }
    return remote(kind, await this.onlineUrl(video, token), {});
  }

  /** NAS 上已有文件的地址，没有则为空字符串。文件已被删除时不再显示「NAS 已有」，能回原站的改用原站 */
  private async nasUrl(video: VideoItem): Promise<string> {
    const key: string = nasServer.mediaKeyOf(video);
    if (key.length === 0) {
      return '';
    }
    try {
      return await nasServer.streamUrl(key);
    } catch (e) {
      if (e instanceof AppError && e.kind === ErrorKind.MISSING) {
        nasServer.forgetMedia([key]);
        if (video.src.length > 0) {
          return '';
        }
      }
      throw e as Error;
    }
  }

  /** 每次都重新签名：中转地址几小时后过期，信息流里保存的可能是旧的 */
  private async relayUrl(video: VideoItem): Promise<string> {
    if (!nasServer.online && video.relayUrl.length === 0) {
      return '';
    }
    const signed: Map<string, string> = await nasServer.relayUrls([video.src]);
    return signed.get(video.src) ?? '';
  }

  /** 直接指向文件的地址原样使用；需要跳转的先逐跳校验 */
  private async onlineUrl(video: VideoItem, token: CancelToken | null): Promise<string> {
    const hosts: string[] = sources.mediaHosts(video.provider);
    const target: UrlParts | null = trustedHttps(video.src, hosts);
    if (target === null && !this.allowsPlainHttp(video.src, hosts)) {
      throw new AppError(ErrorKind.FORMAT, '视频地址不在允许范围内');
    }
    if (target !== null && target.path.toLowerCase().endsWith('.mp4')) {
      return video.src;
    }
    const key: string = videoKey(video);
    const known: ResolvedUrl | undefined = this.resolved.get(key);
    if (known !== undefined && Date.now() - known.at < RESOLVED_MS) {
      return known.url;
    }
    const reply: HttpReply = await httpResolve(video.src, this.mediaOptions(video, token));
    this.requireFound(reply);
    if (this.resolved.size > 200) {
      this.resolved.clear();
    }
    this.resolved.set(key, { url: reply.url, at: Date.now() });
    return reply.url;
  }

  private requireFound(reply: HttpReply): void {
    if (reply.status === 404 || reply.status === 410) {
      throw new AppError(ErrorKind.MISSING, '视频已下架或链接失效', false, reply.status);
    }
    if (reply.status !== 200 && reply.status !== 206) {
      throw new AppError(ErrorKind.NETWORK, `视频服务器返回 HTTP ${reply.status}`, true, reply.status);
    }
  }

  /** v1 插件没有声明视频域名，仍允许它们使用明文地址 */
  private allowsPlainHttp(url: string, hosts: string[]): boolean {
    const target: UrlParts | null = parseUrl(url);
    return hosts.length === 0 && target !== null && target.scheme === 'http' && !target.hasUser &&
      trustedHttps(url.replace(new RegExp('^http:', 'i'), 'https:').replace(`:${target.port}/`, '/'), []) !== null;
  }

  private mediaOptions(video: VideoItem, token: CancelToken | null): HttpOptions {
    const hosts: string[] = sources.mediaHosts(video.provider);
    const options: HttpOptions = httpOptions((url: string): boolean =>
      trustedHttps(url, hosts) !== null || this.allowsPlainHttp(url, hosts));
    options.maxRedirects = 5;
    options.token = token;
    return options;
  }

  private copyPath(video: VideoItem): string {
    for (const path of [localVideos.pathOf(video), nasFiles.offlinePath(video), mediaCache.find(video)]) {
      if (path.length > 0) {
        return path;
      }
    }
    return '';
  }

  // ── 预取 ──

  private wantsPrefetch(video: VideoItem): boolean {
    const remoteVideo: boolean = video.origin === VideoOrigin.ONLINE || video.origin === VideoOrigin.NAS_MEDIA;
    return remoteVideo && !this.skipped.has(videoKey(video)) && video.sizeBytes <= PREFETCH_BYTES &&
      this.copyPath(video).length === 0;
  }

  private async drain(): Promise<void> {
    this.running = true;
    try {
      while (this.queue.length > 0) {
        const video: VideoItem = this.queue[0];
        const key: string = videoKey(video);
        this.loading = key;
        this.loadToken = new CancelToken();
        try {
          if (await freeSpace() < 512 * MB) {
            this.queue = [];
            break;
          }
          await this.cache(video, PREFETCH_BYTES, this.loadToken);
        } catch (e) {
          if (!isCanceled(e as Object)) {
            this.skipped.add(key);
          }
        }
        this.queue = this.queue.filter((item: VideoItem): boolean => videoKey(item) !== key);
      }
      await mediaCache.trimVideos();
    } catch (e) {
      // 预取失败不影响播放。
    } finally {
      this.loading = '';
      this.running = false;
    }
  }

  /** 完整下载到缓存，返回路径。同一视频同时只下载一次，后来的请求等待同一个结果 */
  private async cache(video: VideoItem, limit: number, token: CancelToken): Promise<string> {
    const target: string = mediaCache.target(video);
    while (fileSize(target) <= 0) {
      token.check();
      const active: Promise<string> | undefined = this.caching.get(target);
      if (active === undefined) {
        const task: Promise<string> = this.download(video, target, limit, token);
        this.caching.set(target, task);
        try {
          return await task;
        } finally {
          this.caching.delete(target);
        }
      }
      try {
        await active;
      } catch (e) {
        // 前一个请求被取消或因大小限制放弃，由自己重新下载。
      }
    }
    return target;
  }

  private async download(video: VideoItem, target: string, limit: number, token: CancelToken): Promise<string> {
    const options: HttpOptions = this.mediaOptions(video, token);
    let url: string = await this.nasUrl(video);
    if (url.length === 0 && !proxy.enabled && video.relayUrl.length > 0) {
      url = await this.relayUrl(video);
    }
    if (url.length === 0) {
      url = video.src;
    } else {
      options.check = (address: string): boolean => address === url;
      options.maxRedirects = 0;
      options.direct = true;
    }
    options.maxBytes = limit;
    options.totalMs = 10 * 60 * 1000;
    const temp: string = `${target}.part`;
    try {
      const reply: HttpReply = await httpDownload(url, temp, options, (_received: number, total: number): void => {
        if (total > limit) {
          throw new AppError(ErrorKind.FORMAT, '视频过大');
        }
      });
      if (reply.status === 404 || reply.status === 410) {
        throw new AppError(ErrorKind.MISSING, '视频已下架或链接失效', false, reply.status);
      }
      const expected: number = replyTotal(reply);
      if (reply.status !== 200 || reply.bytes <= 0 || (expected >= 0 && expected !== reply.bytes)) {
        throw new AppError(ErrorKind.NETWORK, `视频服务器返回 HTTP ${reply.status}`, true, reply.status);
      }
      await fileIo.rename(temp, target);
      return target;
    } catch (e) {
      await removeFile(temp);
      throw e as Error;
    }
  }
}

function remote(kind: PlayableKind, url: string, headers: Record<string, string>): PlayableSource {
  return new PlayableSource(kind, url, headers, -1, false, (): void => {
  });
}

/** 播放器按文件句柄读取，直到 release() 才关闭 */
function openFile(path: string, fromDownload: boolean): PlayableSource {
  let file: fileIo.File;
  try {
    file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  } catch (e) {
    throw new AppError(ErrorKind.STORAGE, '无法读取手机里的文件');
  }
  mediaCache.hold(path);
  return new PlayableSource(PlayableKind.FILE, toFileUri(path), {}, file.fd, fromDownload, (): void => {
    mediaCache.unhold(path);
    fileIo.closeSync(file);
  });
}

export const playback: Playback = new Playback();
