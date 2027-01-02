/**
 * 下载到手机。文件由系统下载代理在后台传输，退出应用后已开始的任务仍会继续；
 * 保存在应用目录，可再导出到图库或其他文件夹。
 */
import { request } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { SerialQueue } from '../common/Async';
import { formatPercentLabel } from '../common/Format';
import { randomUuid } from '../common/Hash';
import { notices } from '../common/Notices';
import {
  dataDir, fileSize, listFiles, readTextOrNull, removeFile, requireSpace, toFileUri, writeTextAtomic
} from '../data/Files';
import { DESKTOP_UA } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import {
  downloadPercent, DownloadStage, DownloadState, DownloadStatus, DownloadTask
} from '../model/Download';
import { decodeJobs, downloadName, DownloadJob, encodeJobs } from '../model/DownloadJob';
import { baseName } from '../model/NasListing';
import { copyVideo, isOnline, RecordStatus, VideoItem, videoKey } from '../model/Video';
import { localVideos } from './LocalVideos';
import { nasFiles } from './NasFiles';
import { network } from './Network';
import { playback, TransferUrl } from './Playback';
import { recommender } from './Recommender';
import { records } from './Records';
import { settings } from './Settings';

/** 进度最多每 500 毫秒刷新一次界面 */
const PUBLISH_MS: number = 500;
const RETRY_MS: number[] = [2000, 8000, 30000];
/** 系统要求下载地址不超过 2048 个字符 */
const MAX_URL: number = 2048;
const LEARN_WEIGHT: number = 10;

@ObservedV2
export class Downloads {
  /** 未完成的任务；已完成的看 records.downloaded */
  @Trace tasks: DownloadTask[] = [];
  @Trace loaded: boolean = false;
  /** 同时下载数 1 ~ 4 */
  @Trace concurrency: number = 2;
  /** 自动重试次数 0 ~ 3 */
  @Trace retries: number = 2;
  /** 全部进行中任务的总速度，字节每秒 */
  @Trace speed: number = 0;
  /** 当前网络允许下载；false 时任务显示「等 Wi-Fi」或「等网络」 */
  @Trace online: boolean = true;
  private jobs: DownloadJob[] = [];
  /** 系统任务的句柄，只在本次运行有效 */
  private readonly handles: Map<string, request.agent.Task> = new Map<string, request.agent.Task>();
  private readonly starting: Set<string> = new Set<string>();
  /** 正在校验和移动文件的任务，防止系统重复通知完成 */
  private readonly finishing: Set<string> = new Set<string>();
  private readonly saves: SerialQueue = new SerialQueue();
  private publishTimer: number = -1;
  private wifiOnly: boolean = false;
  private readonly store: PrefStore = new PrefStore('arkxtok_downloads');

  /** 启动时调用一次，接回仍在系统里传输的任务 */
  async start(): Promise<void> {
    this.concurrency = Math.max(1, Math.min(4, this.store.number('concurrency', 2)));
    this.retries = Math.max(0, Math.min(3, this.store.number('retries', 2)));
    this.wifiOnly = settings.wifiOnly;
    this.online = this.allowed();
    try {
      const text: string | null = await readTextOrNull(this.path());
      this.jobs = text === null ? [] : decodeJobs(text);
    } catch (e) {
      notices.show('未完成的下载读取失败');
    }
    this.publish();
    this.loaded = true;
    for (const job of this.jobs.slice()) {
      await this.reattach(job);
    }
    await this.cleanup();
    network.onChange((): void => this.networkChanged());
    settings.onChange((): void => this.settingsChanged());
    this.schedule();
  }

  /** 可在 build() 中直接调用，状态变化时自动刷新 */
  stateOf(video: VideoItem): DownloadState {
    const key: string = videoKey(video);
    const task: DownloadTask | undefined =
      this.tasks.find((item: DownloadTask): boolean => videoKey(item.video) === key);
    if (task === undefined) {
      const saved: boolean = records.flags(video).downloaded || video.hasDownloadRecord;
      return saved ? { stage: DownloadStage.SAVED, label: '已下载', percent: 100 } :
        { stage: DownloadStage.NEW, label: '到手机', percent: 0 };
    }
    const percent: number = downloadPercent(task);
    if (task.status === DownloadStatus.RUNNING) {
      return { stage: DownloadStage.RUNNING, label: formatPercentLabel(percent, task.total), percent: percent };
    }
    if (task.status === DownloadStatus.PAUSED) {
      return { stage: DownloadStage.PAUSED, label: '已暂停', percent: percent };
    }
    if (task.status === DownloadStatus.FAILED) {
      return { stage: DownloadStage.FAILED, label: '重试', percent: percent };
    }
    const label: string = this.online ? '排队中' : network.online ? '等 Wi-Fi' : '等网络';
    return { stage: DownloadStage.WAITING, label: label, percent: percent };
  }

  /** 视频菜单里的下载按钮：按当前状态开始 / 暂停 / 继续 / 重试，并给出提示 */
  act(video: VideoItem): void {
    const key: string = videoKey(video);
    const job: DownloadJob | undefined = this.jobs.find((item: DownloadJob): boolean => videoKey(item.video) === key);
    if (job !== undefined) {
      if (job.status === DownloadStatus.PAUSED || job.status === DownloadStatus.FAILED) {
        this.resume(job.token);
        notices.show(job.status === DownloadStatus.FAILED ? '已重新开始下载' : '已继续下载');
      } else {
        this.pause(job.token);
        notices.show('已暂停下载');
      }
      return;
    }
    if (records.flags(video).downloaded) {
      notices.show('已下载到手机');
      return;
    }
    this.enqueue([video]).then((count: number): void => {
      if (count === 0) {
        notices.show('这条视频不需要下载');
      } else {
        notices.show(this.online ? '已加入下载' : network.online ? '已加入下载，连上 Wi-Fi 后开始' : '已加入下载，联网后开始');
      }
    }).catch((e: Object): void => notices.show(errorText(e, '无法加入下载，请重试')));
  }

  /** 批量加入；自动跳过已下载、已排队、本地与 NAS 视频。返回实际加入的数量 */
  async enqueue(videos: VideoItem[]): Promise<number> {
    const known: Set<string> = new Set<string>(this.jobs.map((job: DownloadJob): string => videoKey(job.video)));
    const learn: boolean = recommender.enabled && !settings.incognito;
    const added: DownloadJob[] = [];
    for (const video of videos) {
      const key: string = videoKey(video);
      if (!isOnline(video) || video.src.length === 0 || known.has(key) || records.flags(video).downloaded) {
        continue;
      }
      known.add(key);
      const copy: VideoItem = copyVideo(video);
      added.push({
        token: randomUuid(), video: copy, status: DownloadStatus.WAITING, error: '', received: 0, total: -1, speed: 0,
        learn: learn, createdAt: Date.now(), taskId: '', attempts: 0, readyAt: 0, sampledAt: 0, sampledBytes: 0
      });
    }
    if (added.length > 0) {
      this.jobs = this.jobs.concat(added);
      this.publish();
      await this.save();
      this.schedule();
    }
    return added.length;
  }

  pause(token: string): void {
    const job: DownloadJob | null = this.find(token);
    if (job !== null && (job.status === DownloadStatus.RUNNING || job.status === DownloadStatus.WAITING)) {
      job.status = DownloadStatus.PAUSED;
      job.speed = 0;
      this.changed();
      this.suspend(job);
      this.schedule();
    }
  }

  /** 继续暂停的任务，或重试失败的任务 */
  resume(token: string): void {
    const job: DownloadJob | null = this.find(token);
    if (job !== null && (job.status === DownloadStatus.PAUSED || job.status === DownloadStatus.FAILED)) {
      this.wake(job);
      this.changed();
      this.schedule();
    }
  }

  /** 取消并删除未完成的文件 */
  cancel(token: string): void {
    const job: DownloadJob | null = this.find(token);
    if (job !== null) {
      this.jobs = this.jobs.filter((item: DownloadJob): boolean => item !== job);
      this.changed();
      this.discard(job);
      this.schedule();
    }
  }

  /** 排到最前；暂停或失败的任务同时恢复 */
  prioritize(token: string): void {
    const job: DownloadJob | null = this.find(token);
    if (job !== null) {
      this.jobs = [job].concat(this.jobs.filter((item: DownloadJob): boolean => item !== job));
      if (job.status === DownloadStatus.PAUSED || job.status === DownloadStatus.FAILED) {
        this.wake(job);
      }
      this.changed();
      this.schedule();
    }
  }

  pauseAll(): void {
    for (const job of this.jobs) {
      if (job.status === DownloadStatus.RUNNING || job.status === DownloadStatus.WAITING) {
        job.status = DownloadStatus.PAUSED;
        job.speed = 0;
        this.suspend(job);
      }
    }
    this.changed();
  }

  resumeAll(): void {
    this.wakeAll(DownloadStatus.PAUSED);
  }

  retryFailed(): void {
    this.wakeAll(DownloadStatus.FAILED);
  }

  clearFailed(): void {
    const failed: DownloadJob[] = this.jobs.filter((job: DownloadJob): boolean => job.status === DownloadStatus.FAILED);
    this.jobs = this.jobs.filter((job: DownloadJob): boolean => job.status !== DownloadStatus.FAILED);
    this.changed();
    for (const job of failed) {
      this.discard(job);
    }
  }

  configure(concurrency: number, retries: number): void {
    this.concurrency = Math.max(1, Math.min(4, Math.round(concurrency)));
    this.retries = Math.max(0, Math.min(3, Math.round(retries)));
    this.store.put('concurrency', this.concurrency);
    this.store.put('retries', this.retries);
    this.store.save();
    this.schedule();
  }

  // ── 导出 ──

  /** 保存到系统图库，会弹出系统确认框。返回成功数量；用户拒绝返回 0 */
  async saveToGallery(videos: VideoItem[]): Promise<number> {
    const paths: string[] = this.localPaths(videos).slice(0, 100);
    const configs: photoAccessHelper.PhotoCreationConfig[] = paths.map((path: string): photoAccessHelper.PhotoCreationConfig => {
      const name: string = baseName(path);
      const dot: number = name.lastIndexOf('.');
      return {
        title: name.substring(0, dot).replace(new RegExp('[\\\\/:*?"<>|.\\[\\]{}]', 'g'), '_').substring(0, 100),
        fileNameExtension: name.substring(dot + 1),
        photoType: photoAccessHelper.PhotoType.VIDEO,
        subtype: photoAccessHelper.PhotoSubtype.DEFAULT
      };
    });
    let targets: string[] = [];
    try {
      targets = await photoAccessHelper.getPhotoAccessHelper(appContext())
        .showAssetsCreationDialog(paths.map((path: string): string => toFileUri(path)), configs);
    } catch (e) {
      throw new AppError(ErrorKind.STORAGE, '系统图库没有接受这些视频，可能是格式不支持');
    }
    return this.copyAll(paths, targets);
  }

  /** 通过系统文件选择器另存到其他位置；用户取消返回 0 */
  async exportTo(videos: VideoItem[]): Promise<number> {
    const paths: string[] = this.localPaths(videos);
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = paths.map((path: string): string => baseName(path));
    const targets: string[] = await new picker.DocumentViewPicker(appContext()).save(options);
    return this.copyAll(paths, targets);
  }

  private localPaths(videos: VideoItem[]): string[] {
    const paths: string[] = videos.map((video: VideoItem): string => localVideos.pathOf(video))
      .filter((path: string): boolean => path.length > 0);
    if (paths.length === 0) {
      throw new AppError(ErrorKind.MISSING, '手机里没有这些视频的文件');
    }
    return paths;
  }

  private async copyAll(paths: string[], targets: string[]): Promise<number> {
    let count: number = 0;
    for (let i = 0; i < Math.min(paths.length, targets.length); i++) {
      // 用户拒绝时返回的不是文件地址。
      if (!targets[i].startsWith('file://')) {
        continue;
      }
      let source: fileIo.File | null = null;
      let target: fileIo.File | null = null;
      try {
        source = await fileIo.open(paths[i], fileIo.OpenMode.READ_ONLY);
        target = await fileIo.open(targets[i], fileIo.OpenMode.READ_WRITE);
        await fileIo.copyFile(source.fd, target.fd);
        count++;
      } catch (e) {
        console.error('ArkXtok 导出失败');
      } finally {
        for (const file of [source, target]) {
          if (file !== null) {
            fileIo.closeSync(file);
          }
        }
      }
    }
    if (count === 0 && targets.some((uri: string): boolean => uri.startsWith('file://'))) {
      throw new AppError(ErrorKind.STORAGE, '保存失败，请检查存储空间');
    }
    return count;
  }

  // ── 调度 ──

  private allowed(): boolean {
    return network.online && (!settings.wifiOnly || network.wifi);
  }

  private networkChanged(): void {
    const allowed: boolean = this.allowed();
    if (allowed === this.online) {
      return;
    }
    this.online = allowed;
    if (!allowed) {
      for (const job of this.jobs) {
        if (job.status === DownloadStatus.RUNNING) {
          job.status = DownloadStatus.WAITING;
          job.speed = 0;
          this.suspend(job);
        }
      }
      this.changed();
    }
    this.schedule();
  }

  private settingsChanged(): void {
    const restricted: boolean = settings.wifiOnly && !this.wifiOnly;
    this.wifiOnly = settings.wifiOnly;
    this.networkChanged();
    if (restricted) {
      this.rebuild();
    }
  }

  /** 网络限制在创建系统任务时就固定了。打开「仅 Wi-Fi」后要重建，否则退出应用后仍会使用流量 */
  private async rebuild(): Promise<void> {
    for (const job of this.jobs.slice()) {
      if (job.taskId.length > 0 && !this.finishing.has(job.token)) {
        job.status = job.status === DownloadStatus.RUNNING ? DownloadStatus.WAITING : job.status;
        job.speed = 0;
        job.received = 0;
        await this.dropTask(job);
      }
    }
    this.changed();
    this.schedule();
  }

  private schedule(): void {
    if (!this.loaded || !this.online) {
      return;
    }
    let busy: number = this.jobs.filter((job: DownloadJob): boolean => job.status === DownloadStatus.RUNNING).length;
    const now: number = Date.now();
    for (const job of this.jobs) {
      if (busy >= this.concurrency) {
        return;
      }
      if (job.status === DownloadStatus.WAITING && job.readyAt <= now && !this.starting.has(job.token)) {
        busy++;
        job.status = DownloadStatus.RUNNING;
        job.error = '';
        this.changed();
        this.begin(job);
      }
    }
  }

  private async begin(job: DownloadJob): Promise<void> {
    this.starting.add(job.token);
    try {
      const handle: request.agent.Task | undefined = this.handles.get(job.token);
      if (handle !== undefined && job.taskId.length > 0) {
        try {
          // 暂停过的任务从断点继续。
          await handle.resume();
          return;
        } catch (e) {
          await this.dropTask(job);
        }
      }
      await this.create(job);
    } catch (e) {
      this.failed(job, errorText(e as Object, '无法开始下载'), e instanceof AppError && e.kind === ErrorKind.MISSING ||
        e instanceof AppError && e.kind === ErrorKind.STORAGE);
    } finally {
      this.starting.delete(job.token);
      if (job.status === DownloadStatus.PAUSED || job.status === DownloadStatus.WAITING) {
        // 启动期间用户点了暂停或继续，或网络变化；停稳后再决定是否继续。
        this.suspend(job).then((): void => this.schedule());
      }
    }
  }

  private async create(job: DownloadJob): Promise<void> {
    const source: TransferUrl = await playback.transferUrl(job.video, job.attempts);
    if (source.url.length > MAX_URL) {
      throw new AppError(ErrorKind.UNSUPPORTED, '视频地址过长，系统无法下载');
    }
    await requireSpace(source.size);
    await removeFile(this.tempPath(job));
    const headers: Record<string, string> = { 'User-Agent': DESKTOP_UA };
    const config: request.agent.Config = {
      action: request.agent.Action.DOWNLOAD,
      url: source.url,
      // 标题会出现在系统通知里，不写视频内容。
      title: '视频下载',
      mode: request.agent.Mode.BACKGROUND,
      method: 'GET',
      headers: headers,
      saveas: this.tempPath(job),
      overwrite: true,
      network: settings.wifiOnly ? request.agent.Network.WIFI : request.agent.Network.ANY,
      metered: !settings.wifiOnly,
      roaming: false,
      retry: true,
      // 地址已经逐跳校验过，不再允许跳转到别处。
      redirect: false,
      gauge: false
    };
    if (source.proxyUrl.length > 0) {
      config.proxy = source.proxyUrl;
    }
    const task: request.agent.Task = await request.agent.create(appContext(), config);
    if (!this.jobs.includes(job)) {
      await this.removeTask(task.tid);
      return;
    }
    job.taskId = task.tid;
    job.total = source.size;
    job.received = 0;
    this.attach(job, task);
    await this.save();
    await task.start();
  }

  private attach(job: DownloadJob, task: request.agent.Task): void {
    this.handles.set(job.token, task);
    const tid: string = task.tid;
    const current: () => boolean = (): boolean => this.jobs.includes(job) && job.taskId === tid;
    task.on('progress', (progress: request.agent.Progress): void => {
      if (current()) {
        this.progressed(job, progress);
      }
    });
    task.on('completed', (progress: request.agent.Progress): void => {
      if (current()) {
        this.progressed(job, progress);
        this.complete(job);
      }
    });
    task.on('failed', (_progress: request.agent.Progress): void => {
      if (current()) {
        this.diagnose(job);
      }
    });
  }

  private progressed(job: DownloadJob, progress: request.agent.Progress): void {
    const now: number = Date.now();
    job.received = Math.max(0, progress.processed);
    job.total = progress.sizes.length > 0 && progress.sizes[0] > 0 ? progress.sizes[0] : job.total;
    if (job.sampledAt === 0 || job.received < job.sampledBytes) {
      job.sampledAt = now;
      job.sampledBytes = job.received;
    } else if (now - job.sampledAt >= 1000) {
      const recent: number = (job.received - job.sampledBytes) * 1000 / (now - job.sampledAt);
      job.speed = Math.round(job.speed > 0 ? job.speed * 0.5 + recent * 0.5 : recent);
      job.sampledAt = now;
      job.sampledBytes = job.received;
    }
    if (this.publishTimer === -1) {
      this.publishTimer = setTimeout((): void => {
        this.publishTimer = -1;
        this.publish();
      }, PUBLISH_MS);
    }
  }

  /** 校验文件后移入视频目录，再写下载记录 */
  private async complete(job: DownloadJob): Promise<void> {
    if (this.finishing.has(job.token)) {
      return;
    }
    this.finishing.add(job.token);
    const temp: string = this.tempPath(job);
    try {
      const size: number = fileSize(temp);
      if (size <= 0 || (job.total > 0 && size !== job.total)) {
        throw new AppError(ErrorKind.NETWORK, '文件没有下载完整', true);
      }
      if (!await looksLikeVideo(temp)) {
        throw new AppError(ErrorKind.FORMAT, '下载到的不是视频，链接可能已失效');
      }
      const path: string = await localVideos.adopt(temp, downloadName(job.video));
      try {
        await records.mark(job.video, RecordStatus.DOWNLOADED, path);
      } catch (e) {
        await removeFile(path);
        throw e as Error;
      }
      if (job.learn) {
        recommender.signal(job.video, LEARN_WEIGHT, false);
      }
      nasFiles.archive(path);
      await this.dropTask(job);
      this.jobs = this.jobs.filter((item: DownloadJob): boolean => item !== job);
      this.changed();
      localVideos.scan();
      if (this.jobs.length === 0) {
        notices.show('下载已完成');
      }
    } catch (e) {
      this.failed(job, errorText(e as Object, '保存失败，请检查存储空间'), e instanceof AppError && !e.retryable);
    } finally {
      this.finishing.delete(job.token);
    }
    this.schedule();
  }

  private async diagnose(job: DownloadJob): Promise<void> {
    let fault: request.agent.Faults = request.agent.Faults.OTHERS;
    try {
      fault = (await request.agent.show(job.taskId)).faults;
    } catch (e) {
      // 任务可能已被系统清理。
    }
    if (fault === request.agent.Faults.DISCONNECTED && !this.allowed()) {
      job.status = DownloadStatus.WAITING;
      job.speed = 0;
      await this.dropTask(job);
      this.changed();
      return;
    }
    let message: string = '下载失败，请稍后重试';
    if (fault === request.agent.Faults.FSIO) {
      message = '无法写入手机存储，请检查剩余空间';
    } else if (fault === request.agent.Faults.TIMEOUT || fault === request.agent.Faults.DISCONNECTED ||
      fault === request.agent.Faults.TCP || fault === request.agent.Faults.DNS) {
      message = '网络连接失败，请检查网络或代理';
    } else if (fault === request.agent.Faults.SSL) {
      message = '无法建立安全连接';
    } else if (fault === request.agent.Faults.PROTOCOL || fault === request.agent.Faults.REDIRECT) {
      message = '服务器拒绝了下载，链接可能已失效';
    }
    this.failed(job, message, fault === request.agent.Faults.FSIO);
    this.schedule();
  }

  /** permanent 表示重试没有意义；否则按次数自动重试，并换用下一个可用来源 */
  private failed(job: DownloadJob, message: string, permanent: boolean): void {
    if (!this.jobs.includes(job)) {
      return;
    }
    job.speed = 0;
    this.dropTask(job);
    if (!permanent && job.attempts < this.retries) {
      const wait: number = RETRY_MS[Math.min(job.attempts, RETRY_MS.length - 1)];
      job.attempts++;
      job.status = DownloadStatus.WAITING;
      job.error = `${message}，即将重试`;
      job.readyAt = Date.now() + wait;
      setTimeout((): void => this.schedule(), wait + 50);
    } else {
      job.status = DownloadStatus.FAILED;
      job.error = message;
    }
    this.changed();
  }

  // ── 系统任务 ──

  /** 应用重启后接回系统里的任务；已经不存在的重新排队 */
  private async reattach(job: DownloadJob): Promise<void> {
    if (job.status === DownloadStatus.FAILED || job.taskId.length === 0) {
      job.status = job.status === DownloadStatus.RUNNING ? DownloadStatus.WAITING : job.status;
      this.changed();
      return;
    }
    try {
      const info: request.agent.TaskInfo = await request.agent.show(job.taskId);
      const task: request.agent.Task = await request.agent.getTask(appContext(), job.taskId);
      this.attach(job, task);
      this.progressed(job, info.progress);
      const state: request.agent.State = info.progress.state;
      if (state === request.agent.State.COMPLETED) {
        await this.complete(job);
      } else if (state === request.agent.State.FAILED || state === request.agent.State.REMOVED ||
        state === request.agent.State.STOPPED) {
        throw new Error('任务已结束');
      } else if (state === request.agent.State.PAUSED) {
        job.status = job.status === DownloadStatus.RUNNING ? DownloadStatus.WAITING : job.status;
      } else if (job.status !== DownloadStatus.RUNNING) {
        this.suspend(job);
      }
    } catch (e) {
      await this.dropTask(job);
      job.status = job.status === DownloadStatus.PAUSED ? DownloadStatus.PAUSED : DownloadStatus.WAITING;
      job.received = 0;
    }
    this.changed();
  }

  /** 暂停传输并保留断点；系统不允许暂停时删除任务，之后重新下载 */
  private async suspend(job: DownloadJob): Promise<void> {
    const task: request.agent.Task | undefined = this.handles.get(job.token);
    if (task === undefined || this.starting.has(job.token)) {
      return;
    }
    try {
      await task.pause();
    } catch (e) {
      let state: request.agent.State = request.agent.State.REMOVED;
      try {
        state = (await request.agent.show(job.taskId)).progress.state;
      } catch (ignored) {
        // 查不到就当作已经不存在。
      }
      if (state !== request.agent.State.PAUSED && job.status !== DownloadStatus.RUNNING) {
        await this.dropTask(job);
      }
    }
  }

  private async dropTask(job: DownloadJob): Promise<void> {
    const tid: string = job.taskId;
    const task: request.agent.Task | undefined = this.handles.get(job.token);
    this.handles.delete(job.token);
    job.taskId = '';
    job.sampledAt = 0;
    if (task !== undefined) {
      try {
        task.off('progress');
        task.off('completed');
        task.off('failed');
      } catch (e) {
        // 任务已释放。
      }
    }
    if (tid.length > 0) {
      await this.removeTask(tid);
    }
  }

  private async removeTask(tid: string): Promise<void> {
    try {
      await request.agent.remove(tid);
    } catch (e) {
      // 已经不存在。
    }
  }

  private async discard(job: DownloadJob): Promise<void> {
    await this.dropTask(job);
    await removeFile(this.tempPath(job));
  }

  /** 已取消的任务可能留下没删掉的文件 */
  private async cleanup(): Promise<void> {
    try {
      const kept: string[] = this.jobs.map((job: DownloadJob): string => this.tempPath(job));
      for (const path of await listFiles(dataDir('downloading'))) {
        if (!kept.includes(path)) {
          await removeFile(path);
        }
      }
    } catch (e) {
      // 清理失败不影响下载。
    }
  }

  // ── 状态 ──

  private wake(job: DownloadJob): void {
    if (job.status === DownloadStatus.FAILED) {
      job.attempts = 0;
    }
    job.status = DownloadStatus.WAITING;
    job.error = '';
    job.readyAt = 0;
  }

  private wakeAll(status: DownloadStatus): void {
    for (const job of this.jobs) {
      if (job.status === status) {
        this.wake(job);
      }
    }
    this.changed();
    this.schedule();
  }

  private find(token: string): DownloadJob | null {
    return this.jobs.find((job: DownloadJob): boolean => job.token === token) ?? null;
  }

  private changed(): void {
    this.publish();
    this.save().catch((): void => {
    });
  }

  private publish(): void {
    this.tasks = this.jobs.map((job: DownloadJob): DownloadTask => ({
      token: job.token, video: job.video, status: job.status, error: job.error, received: job.received,
      total: job.total, speed: job.speed, learn: job.learn, createdAt: job.createdAt
    }));
    this.speed = this.jobs.reduce((sum: number, job: DownloadJob): number =>
      sum + (job.status === DownloadStatus.RUNNING ? job.speed : 0), 0);
  }

  private save(): Promise<void> {
    return this.saves.run((): Promise<void> => writeTextAtomic(this.path(), encodeJobs(this.jobs)));
  }

  private path(): string {
    return `${dataDir('state')}/downloads.json`;
  }

  private tempPath(job: DownloadJob): string {
    return `${dataDir('downloading')}/${job.token}.part`;
  }
}

/** 错误页通常是 HTML 或 JSON，不能当成视频保存 */
async function looksLikeVideo(path: string): Promise<boolean> {
  const file: fileIo.File = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
  try {
    const head: ArrayBuffer = new ArrayBuffer(16);
    const count: number = await fileIo.read(file.fd, head, { offset: 0, length: 16 });
    const bytes: Uint8Array = new Uint8Array(head);
    let start: number = 0;
    while (start < count && (bytes[start] === 32 || (bytes[start] >= 9 && bytes[start] <= 13))) {
      start++;
    }
    return count >= 12 && start < count && bytes[start] !== 0x3c && bytes[start] !== 0x7b;
  } finally {
    fileIo.closeSync(file);
  }
}

export const downloads: Downloads = new Downloads();
