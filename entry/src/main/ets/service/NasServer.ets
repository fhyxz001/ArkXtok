/**
 * Xtok 服务端（/api/xtok）客户端：代下载、媒体库、判重、中转与状态。
 * 服务端较旧、缺少某项能力时，对应方法自动降级或直接不可用，不会反复报错。
 */
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { CancelToken, Debouncer } from '../common/Async';
import { appUi } from '../common/AppUi';
import { appNav, MainTab, Routes } from '../common/AppNav';
import { randomUuid } from '../common/Hash';
import { asObject, JsonObject, objectList, readFlag, readText } from '../common/Json';
import { canSendToNas, isVideoId } from '../common/MediaRules';
import { notices } from '../common/Notices';
import { removeFile } from '../data/Files';
import { httpDownload, HttpOptions, httpOptions, HttpReply, replyTotal } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import {
  emptyCounts, NasBatchResult, NasFeature, NasMedia, NasStatus, NasTask, NasTaskCounts, NasTaskStatus
} from '../model/Nas';
import {
  NasCapabilities, readCapabilities, readMedia, readStatus, readTask, readTaskCounts, videoSnapshot
} from '../model/NasCodec';
import { newVideo, VideoItem, VideoOrigin } from '../model/Video';
import { nasApi, NasCall, nasDelete, nasGet, nasPost } from './NasApi';
import { QueueSource } from './PlayQueue';
import { settings } from './Settings';

const POLL_MS: number = 1500;
const POLL_ERROR_MS: number = 12000;
const MAX_IDS: number = 200;
const PAGE_SIZE: number = 30;

/** 媒体库分页。每个页面自己创建一个，也可以直接作为播放队列的来源 */
@ObservedV2
export class NasLibraryPager implements QueueSource {
  @Trace items: NasMedia[] = [];
  @Trace loading: boolean = false;
  @Trace loadingMore: boolean = false;
  @Trace hasNext: boolean = false;
  @Trace total: number = 0;
  @Trace error: string = '';
  @Trace moreError: string = '';
  @Trace query: string = '';
  @Trace sort: string = 'added_desc';
  @Trace source: string = '';
  @Trace author: string = '';
  private page: number = 0;
  private generation: number = 0;
  private active: Promise<void> | null = null;

  /** 修改 query / sort / source / author 后调用。不会抛错，失败写进 error */
  refresh(): Promise<void> {
    return this.start(true);
  }

  /** 失败写进 moreError */
  more(): Promise<void> {
    if (this.active !== null) {
      return this.active;
    }
    return this.hasNext ? this.start(false) : Promise.resolve();
  }

  /** 删除 NAS 上的文件，界面要先确认。返回成功数量 */
  async remove(keys: string[]): Promise<number> {
    const removed: string[] = [];
    let failure: AppError | null = null;
    for (const key of keys) {
      try {
        await nasApi.call(nasDelete(`/library/${encodeURIComponent(key)}`));
        removed.push(key);
      } catch (e) {
        // 已经不存在的文件视为删除成功。
        if (e instanceof AppError && e.kind === ErrorKind.MISSING) {
          removed.push(key);
        } else {
          failure = e as AppError;
        }
      }
    }
    this.items = this.items.filter((item: NasMedia): boolean => !removed.includes(item.key));
    this.total = Math.max(0, this.total - removed.length);
    nasServer.forgetMedia(removed);
    if (removed.length === 0 && failure !== null) {
      throw failure;
    }
    return removed.length;
  }

  videos(): VideoItem[] {
    return this.items.map((item: NasMedia): VideoItem => item.video);
  }

  hasMore(): boolean {
    return this.hasNext;
  }

  async loadMore(): Promise<void> {
    await this.more();
    if (this.moreError.length > 0) {
      throw new AppError(ErrorKind.NETWORK, this.moreError, true);
    }
  }

  private start(first: boolean): Promise<void> {
    const generation: number = ++this.generation;
    this.loading = first;
    this.loadingMore = !first;
    this.error = '';
    this.moreError = '';
    const task: Promise<void> = this.load(generation, first);
    this.active = task;
    return task;
  }

  private async load(generation: number, first: boolean): Promise<void> {
    const page: number = first ? 1 : this.page + 1;
    const params: string[] = [`page=${page}`, `page_size=${PAGE_SIZE}`, `q=${encodeURIComponent(this.query.trim())}`,
      `sort=${this.sort}`, `source=${encodeURIComponent(this.source)}`, `author=${encodeURIComponent(this.author)}`];
    try {
      const root: JsonObject = await nasApi.call(nasGet(`/library?${params.join('&')}`));
      if (generation !== this.generation) {
        return;
      }
      const known: string[] = first ? [] : this.items.map((item: NasMedia): string => item.key);
      const fresh: NasMedia[] = readMediaList(root)
        .filter((item: NasMedia): boolean => !known.includes(item.key));
      this.items = first ? fresh : this.items.concat(fresh);
      this.page = page;
      this.hasNext = readFlag(root, 'has_next', false);
      const total: Object | undefined = root['total'];
      this.total = typeof total === 'number' ? total : this.items.length;
      nasServer.rememberMedia(fresh);
    } catch (e) {
      if (generation === this.generation) {
        const message: string = errorText(e as Object, '媒体库加载失败');
        if (first) {
          this.error = message;
        } else {
          this.moreError = message;
        }
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
        this.loadingMore = false;
        this.active = null;
      }
    }
  }
}

function readMediaList(root: JsonObject): NasMedia[] {
  const out: NasMedia[] = [];
  for (const item of objectList(root['items'])) {
    const media: NasMedia | null = readMedia(item, (path: string): string => nasApi.absolute(path));
    if (media !== null) {
      out.push(media);
    }
  }
  return out;
}

@ObservedV2
export class NasServer {
  /** 已配对且最近一次请求成功 */
  @Trace online: boolean = false;
  /** 已配对 */
  @Trace paired: boolean = false;
  @Trace name: string = '';
  @Trace features: NasFeature[] = [];
  /** 服务端支持派单的数据源 */
  @Trace sources: string[] = [];
  @Trace tasks: NasTask[] = [];
  @Trace counts: NasTaskCounts = emptyCounts();
  @Trace tasksLoading: boolean = false;
  @Trace tasksError: string = '';
  @Trace status: NasStatus | null = null;
  @Trace statusError: string = '';
  /** 视频 ID → 媒体库 key；整体替换以触发刷新 */
  @Trace private existing: Map<string, string> = new Map<string, string>();
  /** 已确认不存在的文件；信息流自带的 key 可能是过时的 */
  @Trace private gone: Set<string> = new Set<string>();
  private maxBatch: number = 1;
  private readonly checked: Set<string> = new Set<string>();
  private readonly waiting: Set<string> = new Set<string>();
  private readonly existsTimer: Debouncer = new Debouncer(300);
  private pollTimer: number = -1;
  private tasksVisible: boolean = false;
  private readonly submitting: Set<string> = new Set<string>();
  /** 本次启动内派出的任务，完成时提示一次 */
  private readonly watched: Set<string> = new Set<string>();
  private readonly requestIds: PrefStore = new PrefStore('arkxtok_nas_requests');
  private readonly listeners: (() => void)[] = [];

  /** 连接状态或能力变化时回调 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  /** 由 nasHub 在读取或修改令牌后调用 */
  setPaired(value: boolean): void {
    if (this.paired !== value) {
      this.paired = value;
      this.online = this.online && value;
      this.changed();
    }
  }

  /** 探测不到服务端 */
  markOffline(): void {
    if (this.online) {
      this.online = false;
      this.changed();
    }
  }

  /** 由 nasHub 在配对、启动或网络变化后调用；失败抛 AppError */
  async connect(): Promise<NasCapabilities> {
    this.setPaired(nasApi.hasToken);
    const generation: number = nasApi.generation;
    try {
      const capabilities: NasCapabilities | null = readCapabilities(await nasApi.call(nasGet('/capabilities')));
      if (capabilities === null) {
        throw new AppError(ErrorKind.UNSUPPORTED, 'NAS 服务端版本不兼容，请更新');
      }
      if (generation === nasApi.generation) {
        this.name = capabilities.name;
        this.features = capabilities.features;
        this.sources = capabilities.sources;
        this.maxBatch = capabilities.maxBatch;
        this.online = true;
        this.changed();
        this.refreshTasks();
      }
      return capabilities;
    } catch (e) {
      if (generation === nasApi.generation) {
        this.online = false;
        this.changed();
      }
      throw e as Error;
    }
  }

  /** 解除配对、换 NAS 时清空与旧连接有关的状态 */
  reset(): void {
    this.stopPolling();
    this.online = false;
    this.paired = false;
    this.name = '';
    this.features = [];
    this.sources = [];
    this.tasks = [];
    this.counts = emptyCounts();
    this.tasksError = '';
    this.status = null;
    this.statusError = '';
    this.existing = new Map<string, string>();
    this.gone = new Set<string>();
    this.checked.clear();
    this.waiting.clear();
    this.watched.clear();
    this.changed();
  }

  /** 缺少能力时隐藏对应入口 */
  has(feature: NasFeature): boolean {
    return this.paired && this.features.includes(feature);
  }

  // ── 派单 ──

  /** 该视频可以派单到 NAS（来源受支持、地址合规且已配对） */
  canSend(video: VideoItem): boolean {
    return this.paired && canSendToNas(video, this.sources);
  }

  /** 默认下载到 NAS 且该视频可派单 */
  prefersNas(video: VideoItem): boolean {
    return settings.nasPreferred && this.canSend(video);
  }

  /** NAS 已有该视频时返回媒体库 key，否则为空字符串。可在 build() 中直接调用 */
  mediaKeyOf(video: VideoItem): string {
    if (video.origin !== VideoOrigin.ONLINE && video.origin !== VideoOrigin.NAS_MEDIA) {
      return '';
    }
    const known: string | undefined = this.existing.get(video.id);
    if (known !== undefined && known.length > 0) {
      return known;
    }
    // 媒体库条目本身就是这个文件，播放时再由服务端确认是否还在。
    const stale: boolean = known !== undefined || this.gone.has(video.mediaKey);
    return stale && video.origin === VideoOrigin.ONLINE ? '' : video.mediaKey;
  }

  /** 列表出现新条目时调用，合并查询并缓存「NAS 已有」 */
  checkExists(videos: VideoItem[]): void {
    if (!this.has(NasFeature.EXISTS)) {
      return;
    }
    for (const video of videos) {
      if (video.origin === VideoOrigin.ONLINE && video.mediaKey.length === 0 && isVideoId(video.id) &&
        !this.checked.has(video.id)) {
        this.waiting.add(video.id);
      }
    }
    if (this.waiting.size > 0) {
      this.existsTimer.schedule((): void => {
        this.flushExists();
      });
    }
  }

  /** 视频对应的 NAS 任务；没有则为 null。可在 build() 中直接调用 */
  taskOf(video: VideoItem): NasTask | null {
    return this.tasks.find((task: NasTask): boolean => task.id === video.id) ?? null;
  }

  /** 派单并自动提示结果；未设置 NAS 时提示去设置 */
  send(video: VideoItem): void {
    if (!this.paired) {
      notices.showAction('还没有连接 NAS', '去设置', (): void => appNav.open(Routes.NAS));
      return;
    }
    if (!this.canSend(video)) {
      notices.show('这条视频的来源暂不支持下载到 NAS');
      return;
    }
    if (this.submitting.has(video.id)) {
      return;
    }
    this.submitting.add(video.id);
    this.submit(video).then((task: NasTask): void => this.announce(task))
      .catch((e: Object): void => notices.show(errorText(e, '无法交给 NAS 下载，请检查连接')))
      .finally((): void => {
        this.submitting.delete(video.id);
      });
  }

  /** 批量派单，逐条返回结果；服务端较旧时自动改为逐条提交 */
  async sendAll(videos: VideoItem[]): Promise<NasBatchResult[]> {
    const results: NasBatchResult[] = [];
    const accepted: VideoItem[] = [];
    for (const video of videos) {
      if (this.canSend(video)) {
        accepted.push(video);
      } else {
        results.push({ videoId: video.id, ok: false, error: '来源不支持下载到 NAS' });
      }
    }
    if (this.has(NasFeature.BATCH)) {
      for (let i = 0; i < accepted.length; i += this.maxBatch) {
        await this.submitBatch(accepted.slice(i, i + this.maxBatch), results);
      }
    } else {
      for (const video of accepted) {
        try {
          await this.submit(video);
          results.push({ videoId: video.id, ok: true, error: '' });
        } catch (e) {
          results.push({ videoId: video.id, ok: false, error: errorText(e as Object, '提交失败') });
        }
      }
    }
    await this.refreshTasks();
    return results;
  }

  // ── 任务 ──

  async refreshTasks(): Promise<void> {
    if (!this.paired || this.tasksLoading) {
      return;
    }
    const generation: number = nasApi.generation;
    this.tasksLoading = true;
    try {
      const root: JsonObject = await nasApi.call(nasGet('/downloads'));
      if (generation !== nasApi.generation) {
        return;
      }
      const tasks: NasTask[] = [];
      for (const item of objectList(root['tasks'])) {
        const task: NasTask | null = readTask(item, (path: string): string => nasApi.absolute(path));
        if (task !== null) {
          tasks.push(task);
        }
      }
      this.publishTasks(tasks, readTaskCounts(asObject(root['counts']), tasks));
      this.tasksError = '';
      this.online = true;
    } catch (e) {
      if (generation === nasApi.generation) {
        this.tasksError = errorText(e as Object, '无法读取 NAS 任务');
        this.online = false;
      }
    } finally {
      this.tasksLoading = false;
      this.schedulePoll();
    }
  }

  /** 任务页出现 / 消失时调用；有进行中的任务时每 1.5 秒刷新 */
  watchTasks(visible: boolean): void {
    this.tasksVisible = visible;
    if (visible) {
      this.refreshTasks();
    } else {
      this.schedulePoll();
    }
  }

  /** 前后台切换时由 Startup 调用 */
  onForeground(foreground: boolean): void {
    if (foreground && this.paired) {
      this.refreshTasks();
    } else if (!foreground) {
      this.stopPolling();
    }
  }

  /** 已经传完、正在保存的任务不能取消，会抛出服务端给的原因；它很快会变成已完成 */
  async cancelTask(id: string): Promise<void> {
    try {
      await this.changeTask(nasPost(`/downloads/${encodeURIComponent(id)}/cancel`, {} as JsonObject));
    } catch (e) {
      if (e instanceof AppError && e.status === 409) {
        await this.refreshTasks();
      }
      throw e as Error;
    }
  }

  async retryTask(id: string): Promise<void> {
    await this.changeTask(nasPost(`/downloads/${encodeURIComponent(id)}/retry`, {} as JsonObject));
    this.watched.add(id);
  }

  /** 只删除记录，不删除视频文件 */
  async deleteTask(id: string): Promise<void> {
    await nasApi.call(nasDelete(`/downloads/${encodeURIComponent(id)}`));
    const rest: NasTask[] = this.tasks.filter((task: NasTask): boolean => task.id !== id);
    this.publishTasks(rest, readTaskCounts(null, rest));
  }

  /** 已完成任务对应的可播放视频；不可播放返回 null */
  taskVideo(task: NasTask): VideoItem | null {
    if (!task.playable || (task.mediaKey.length === 0 && !isVideoId(task.id))) {
      return null;
    }
    const video: VideoItem = newVideo(task.id, '', VideoOrigin.NAS_MEDIA);
    video.mediaKey = task.mediaKey;
    video.title = task.title;
    video.author = task.author;
    video.provider = task.source;
    video.poster = task.coverUrl;
    return video;
  }

  // ── 媒体库与中转 ──

  /** 换取新的签名播放地址。kind 为 MISSING 表示文件已不存在 */
  async streamUrl(mediaKey: string): Promise<string> {
    const media: NasMedia | null = readMedia(
      await nasApi.call(nasGet(`/library/${encodeURIComponent(mediaKey)}`)),
      (path: string): string => nasApi.absolute(path));
    if (media === null || media.video.src.length === 0) {
      throw new AppError(ErrorKind.FORMAT, 'NAS 没有返回可用的播放地址');
    }
    return media.video.src;
  }

  /** 下载媒体库里的文件到手机；失败时删除未完成的文件 */
  async download(mediaKey: string, target: string, token: CancelToken,
    onProgress: (received: number, total: number) => void): Promise<void> {
    const url: string = await this.streamUrl(mediaKey);
    const options: HttpOptions = httpOptions((address: string): boolean => address === url);
    options.direct = true;
    options.token = token;
    options.maxBytes = 64 * 1024 * 1024 * 1024;
    options.totalMs = 6 * 60 * 60 * 1000;
    try {
      const reply: HttpReply = await httpDownload(url, target, options, onProgress);
      const expected: number = replyTotal(reply);
      if (reply.status !== 200 || reply.bytes <= 0 || (expected >= 0 && expected !== reply.bytes)) {
        throw new AppError(ErrorKind.NETWORK, '文件没有传输完整，请重试', true, reply.status);
      }
    } catch (e) {
      await removeFile(target);
      throw e as Error;
    }
  }

  /** 为原站地址换取中转地址；不在允许范围的不会出现在结果里 */
  async relayUrls(urls: string[]): Promise<Map<string, string>> {
    const out: Map<string, string> = new Map<string, string>();
    if (!this.has(NasFeature.RELAY) || urls.length === 0) {
      return out;
    }
    const body: Record<string, Object> = { 'urls': urls.slice(0, 60) };
    const signed: JsonObject = asObject((await nasApi.call(nasPost('/relay/sign', body)))['urls']) ?? {};
    for (const url of urls) {
      const path: string = nasApi.absolute(readText(signed, url));
      if (path.length > 0) {
        out.set(url, path);
      }
    }
    return out;
  }

  rememberMedia(items: NasMedia[]): void {
    const next: Map<string, string> = new Map<string, string>(this.existing);
    for (const item of items) {
      next.set(item.video.id, item.key);
    }
    this.existing = next;
  }

  /** 文件被删除后不再显示「NAS 已有」 */
  forgetMedia(keys: string[]): void {
    const next: Map<string, string> = new Map<string, string>();
    this.existing.forEach((key: string, id: string): void => {
      next.set(id, keys.includes(key) ? '' : key);
    });
    this.existing = next;
    this.gone = new Set<string>(Array.from(this.gone).concat(keys));
  }

  // ── 状态 ──

  async loadStatus(): Promise<void> {
    if (!this.has(NasFeature.STATUS)) {
      return;
    }
    try {
      this.status = readStatus(await nasApi.call(nasGet('/status')));
      this.statusError = '';
    } catch (e) {
      this.statusError = errorText(e as Object, '无法读取 NAS 状态');
    }
  }

  /** 立即执行一次定时下载 */
  async runNow(): Promise<void> {
    await nasApi.call(nasPost('/run-now', {} as JsonObject));
    await this.loadStatus();
  }

  // ── 内部实现 ──

  private async submit(video: VideoItem): Promise<NasTask> {
    const requestId: string = await this.requestId(video.id);
    const body: Record<string, Object | null> = videoSnapshot(video);
    body['request_id'] = requestId;
    const task: NasTask = this.mustReadTask(await nasApi.call(nasPost('/downloads', body)));
    this.requestIds.remove(video.id);
    this.requestIds.save();
    this.accept(task);
    return task;
  }

  private async submitBatch(videos: VideoItem[], results: NasBatchResult[]): Promise<void> {
    const items: Object[] = [];
    for (const video of videos) {
      const body: Record<string, Object | null> = videoSnapshot(video);
      body['request_id'] = await this.requestId(video.id);
      items.push(body);
    }
    const call: NasCall = nasPost('/downloads/batch', { 'items': items } as JsonObject);
    call.totalMs = 60000;
    const answered: string[] = [];
    try {
      for (const item of objectList((await nasApi.call(call))['results'])) {
        const id: string = readText(item, 'video_id', 200);
        const ok: boolean = readFlag(item, 'ok', false);
        answered.push(id);
        results.push({ videoId: id, ok: ok, error: ok ? '' : readText(item, 'error', 200) });
        this.requestIds.remove(id);
        const task: JsonObject | null = asObject(item['task']);
        if (ok && task !== null) {
          this.accept(this.mustReadTask(task));
        }
      }
    } catch (e) {
      const message: string = errorText(e as Object, '提交失败');
      for (const video of videos) {
        if (!answered.includes(video.id)) {
          results.push({ videoId: video.id, ok: false, error: message });
        }
      }
    }
    this.requestIds.save();
  }

  /** 先保存请求 ID 再提交：网络中断后重试不会重复下载 */
  private async requestId(videoId: string): Promise<string> {
    const saved: string = this.requestIds.text(videoId, '');
    if (saved.length > 0) {
      return saved;
    }
    const id: string = randomUuid();
    this.requestIds.put(videoId, id);
    await this.requestIds.commit();
    return id;
  }

  private mustReadTask(source: JsonObject): NasTask {
    const task: NasTask | null = readTask(source, (path: string): string => nasApi.absolute(path));
    if (task === null) {
      throw new AppError(ErrorKind.FORMAT, 'NAS 返回的任务数据不兼容，请更新服务端');
    }
    return task;
  }

  private async changeTask(call: NasCall): Promise<void> {
    this.accept(this.mustReadTask(await nasApi.call(call)));
  }

  private accept(task: NasTask): void {
    if (isActive(task)) {
      this.watched.add(task.id);
    }
    const rest: NasTask[] = this.tasks.filter((item: NasTask): boolean => item.id !== task.id);
    const tasks: NasTask[] = [task].concat(rest);
    this.publishTasks(tasks, readTaskCounts(null, tasks));
    this.schedulePoll();
  }

  private publishTasks(tasks: NasTask[], counts: NasTaskCounts): void {
    this.tasks = tasks;
    this.counts = counts;
    const finished: NasTask[] = tasks.filter((task: NasTask): boolean => this.watched.has(task.id) && !isActive(task));
    for (const task of finished) {
      this.watched.delete(task.id);
    }
    const media: Map<string, string> = new Map<string, string>(this.existing);
    for (const task of tasks) {
      if (task.status === NasTaskStatus.SUCCESS && task.mediaKey.length > 0) {
        media.set(task.id, task.mediaKey);
      }
    }
    this.existing = media;
    if (finished.length === 1) {
      this.announce(finished[0]);
    } else if (finished.length > 1) {
      notices.showAction(`${finished.length} 个 NAS 下载已结束`, '查看', (): void => this.openTasks(''));
    }
  }

  private announce(task: NasTask): void {
    let message: string = '已交给 NAS 下载';
    if (task.status === NasTaskStatus.SUCCESS) {
      message = '视频已保存到 NAS';
      this.watched.delete(task.id);
    } else if (task.status === NasTaskStatus.FAILED) {
      message = task.error.length > 0 ? `NAS 下载失败：${task.error}` : 'NAS 下载失败';
    } else if (task.status === NasTaskStatus.CANCELED) {
      return;
    }
    notices.showAction(message, '查看', (): void => this.openTasks(task.id));
  }

  private openTasks(id: string): void {
    appNav.switchTab(MainTab.DOWNLOADS, id.length > 0 ? `nas:${id}` : 'nas');
  }

  private async flushExists(): Promise<void> {
    const ids: string[] = Array.from(this.waiting).slice(0, MAX_IDS);
    for (const id of ids) {
      this.waiting.delete(id);
      this.checked.add(id);
    }
    try {
      const body: Record<string, Object> = { 'ids': ids };
      const found: JsonObject = asObject((await nasApi.call(nasPost('/exists', body)))['existing']) ?? {};
      const next: Map<string, string> = new Map<string, string>(this.existing);
      for (const id of Object.keys(found)) {
        next.set(id, readText(found, id, 80));
      }
      this.existing = next;
    } catch (e) {
      // 只影响角标；下次列表刷新会再查。
      for (const id of ids) {
        this.checked.delete(id);
      }
      return;
    }
    if (this.waiting.size > 0) {
      this.flushExists();
    }
  }

  private schedulePoll(): void {
    this.stopPolling();
    const active: boolean = this.tasks.some((task: NasTask): boolean => isActive(task));
    const wanted: boolean = this.tasksVisible || this.watched.size > 0;
    if (this.paired && appUi.foreground && active && wanted) {
      const failed: boolean = this.tasksError.length > 0;
      const wait: number = failed ? POLL_ERROR_MS : this.tasksVisible ? POLL_MS : POLL_MS * 2;
      this.pollTimer = setTimeout((): void => {
        this.pollTimer = -1;
        this.refreshTasks();
      }, wait);
    }
  }

  private stopPolling(): void {
    if (this.pollTimer !== -1) {
      clearTimeout(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private changed(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }
}

function isActive(task: NasTask): boolean {
  return task.status === NasTaskStatus.PENDING || task.status === NasTaskStatus.RUNNING;
}

export const nasServer: NasServer = new NasServer();
