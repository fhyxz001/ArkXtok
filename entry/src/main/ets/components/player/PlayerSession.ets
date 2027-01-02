import { AppError, ErrorKind } from '../../common/AppError';
import { CancelToken } from '../../common/Async';
import { formatPosition } from '../../common/Format';
import { notices } from '../../common/Notices';
import { PlayerPrefs, PlayMode } from '../../model/Prefs';
import { isOnline, VideoItem } from '../../model/Video';
import { cast } from '../../service/Cast';
import { feeds, HomeRestorePoint } from '../../service/Feeds';
import { pip } from '../../service/Pip';
import { PlayableKind, PlayableSource, playback, ResolveOptions } from '../../service/Playback';
import { PlayQueue, QueueItem } from '../../service/PlayQueue';
import { recommender } from '../../service/Recommender';
import { settings } from '../../service/Settings';
import { WatchClock, watchHistory } from '../../service/WatchHistory';
import { isZoomed, noZoom, ZoomState } from './logic/GestureLogic';
import { describeFailure, PlayFailure } from './logic/PlayFailure';
import { keepsPreload, nextWaitCheck, slotDuty, SlotDuty, waitHint, WaitHint } from './logic/PlayerLayout';
import { playerWindow } from './PlayerWindow';
import { Scrubber } from './Scrubber';
import { EngineListener, enginePool, SurfaceController, VideoEngine } from './VideoEngine';

/** 网络抖动时自动重试前的等待 */
const AUTO_RETRY_MS: number = 1800;
/** 失效视频的说明停留多久后跳到下一条 */
const SKIP_MISSING_MS: number = 1600;
/** 观看进度的上报间隔 */
const REPORT_MS: number = 5000;
/** 剩余不足这么多条时续页 */
const LOAD_MORE_AHEAD: number = 5;

/**
 * 信息流里的一条。负责取播放地址、持有播放器、出错换源与记录观看进度。
 * 只有当前条和它的前后条持有播放器，由 PlayerSession 分配。
 */
@ObservedV2
export class PlayerSlot implements EngineListener {
  readonly key: string;
  @Trace item: QueueItem;
  @Trace engine: VideoEngine | null = null;
  /** 非空时显示错误面板 */
  @Trace failure: string = '';
  /** 稍后会自动重试或跳过，面板里给出提示 */
  @Trace failureNote: string = '';
  /** 用户希望播放。切走再回来会重新变为 true */
  @Trace wanted: boolean = true;
  /** 顺序播放到最后一条并停下 */
  @Trace finished: boolean = false;
  @Trace wait: WaitHint = WaitHint.NONE;
  /** 顶部提示，例如「已续播至 01:20」 */
  @Trace hint: string = '';
  @Trace canRestart: boolean = false;
  /** 正在播放手机里的下载文件 */
  @Trace fromDownload: boolean = false;
  readonly scrubber: Scrubber = new Scrubber();
  /** 画面控制器，画中画需要它 */
  controller: SurfaceController | null = null;
  private readonly session: PlayerSession;
  /** 界面通过 isCurrent() 读取，必须可观察，否则成为当前条后缩放与浮层不会刷新 */
  @Trace private duty: SlotDuty = SlotDuty.RELEASE;
  private surfaceId: string = '';
  /** 每次重新取地址加一，用来丢弃过期的异步结果 */
  private serial: number = 0;
  /** 正在进行的取地址请求；划走或换源时取消，不再占用流量 */
  private token: CancelToken = new CancelToken();
  private opening: boolean = false;
  private kind: PlayableKind | null = null;
  private failedKinds: PlayableKind[] = [];
  private onlineOnly: boolean = false;
  private retried: boolean = false;
  private interruptedAt: number = 0;
  private clock: WatchClock = new WatchClock();
  private waitSince: number = 0;
  private waitTimer: number = -1;
  private retryTimer: number = -1;
  private hintTimer: number = -1;
  private pendingHint: string = '';
  /** 指定的起播位置，只用一次；-1 表示按续播策略 */
  private startAt: number = -1;

  constructor(session: PlayerSession, item: QueueItem) {
    this.session = session;
    this.item = item;
    this.key = item.key;
    this.scrubber.reset(item.video.durationSec * 1000, 0);
  }

  isAlbum(): boolean {
    return this.item.images.length > 0;
  }

  isCurrent(): boolean {
    return this.duty === SlotDuty.PLAY;
  }

  /** 首帧已出且没有在缓冲，可以给前后条让出带宽 */
  isSteady(): boolean {
    return this.isAlbum() || (this.engine !== null && this.engine.framed && !this.engine.buffering);
  }

  /** 已经准备好，或者没有可准备的 */
  isSettled(): boolean {
    return this.isAlbum() || this.failure.length > 0 || (this.engine !== null && this.engine.isReady());
  }

  positionMs(): number {
    return this.engine === null ? 0 : this.engine.positionMs;
  }

  durationMs(): number {
    const known: number = this.engine === null ? 0 : this.engine.durationMs;
    return known > 0 ? known : this.item.video.durationSec * 1000;
  }

  // —— 画面 ——

  setSurface(surfaceId: string): void {
    this.surfaceId = surfaceId;
    this.engine?.setSurface(surfaceId);
  }

  clearSurface(surfaceId: string): void {
    if (this.surfaceId === surfaceId) {
      this.surfaceId = '';
    }
    this.engine?.clearSurface(surfaceId);
  }

  // —— 由 PlayerSession 调用 ——

  /** 在 enter() 之前指定从哪里开始播 */
  startFrom(positionMs: number): void {
    this.startAt = positionMs;
  }

  /** 成为当前条 */
  enter(): void {
    this.wanted = true;
    this.retried = false;
    this.interruptedAt = 0;
    this.clock = new WatchClock();
    this.waitSince = Date.now();
    if (this.failure.length > 0) {
      // 预加载时的失败可能已经过期，轮到播放时重新试一次。
      this.clearFailure();
      this.failedKinds = [];
      this.close();
    }
    if (this.finished) {
      this.finished = false;
      this.engine?.replay();
    }
    this.setDuty(SlotDuty.PLAY);
    if (this.engine !== null && this.engine.framed) {
      // API 17 起预加载时就会出首帧，不会再有首帧事件，这里补上后续安排。
      this.onFrame();
    }
  }

  /** 不再是当前条 */
  leave(): void {
    const played: number = this.clock.elapsed(Date.now());
    const duration: number = this.durationMs();
    if (played > 0 && played < 2000 && (duration <= 0 || this.positionMs() < duration * 0.1)) {
      recommender.skipped(this.item.video);
    }
    this.report();
    this.clock.setPlaying(false, Date.now());
    this.stopTimers();
    this.wait = WaitHint.NONE;
    this.hint = '';
    this.failureNote = '';
  }

  setDuty(duty: SlotDuty): void {
    this.duty = duty;
    if (this.isAlbum()) {
      return;
    }
    if (duty === SlotDuty.RELEASE) {
      this.close();
      return;
    }
    if (this.engine === null && !this.opening && this.failure.length === 0) {
      const startAt: number = this.startAt;
      this.startAt = -1;
      this.open(startAt);
    }
    this.apply();
  }

  /** 页面长时间不可见：交还解码器，回来时从原位置接着播 */
  park(): void {
    if (this.isAlbum() || !this.hasEngine()) {
      return;
    }
    if (this.finished) {
      this.finished = false;
      this.wanted = false;
      this.startAt = 0;
    } else if (this.positionMs() > 0) {
      this.startAt = this.positionMs();
    }
    this.close();
  }

  hasEngine(): boolean {
    return this.engine !== null || this.opening;
  }

  /** 把「是否应该播放」落到播放器，并更新计时与等待提示 */
  apply(): void {
    const play: boolean = this.shouldPlay();
    this.engine?.setPlaying(play);
    this.tickClock();
    this.updateWait();
    if (this.duty === SlotDuty.PLAY) {
      this.session.syncScreen(play && !this.finished);
    }
  }

  private shouldPlay(): boolean {
    return this.duty === SlotDuty.PLAY && this.session.active && this.wanted && this.failure.length === 0 &&
      !cast.active;
  }

  private tickClock(): void {
    const running: boolean = this.shouldPlay() && !this.finished && this.engine !== null && this.engine.framed &&
      !this.engine.buffering;
    this.clock.setPlaying(running, Date.now());
  }

  /** 作废之前的取地址请求，返回新的编号 */
  private renew(): number {
    this.token.cancel();
    this.token = new CancelToken();
    return ++this.serial;
  }

  /** startMs 为 -1 时按用户的续播策略决定起点 */
  private async open(startMs: number): Promise<void> {
    const serial: number = this.renew();
    this.opening = true;
    const options: ResolveOptions = {
      onlineOnly: this.onlineOnly,
      exclude: this.failedKinds.slice(),
      token: this.token
    };
    let source: PlayableSource;
    try {
      source = await playback.resolve(this.item.video, options);
    } catch (e) {
      if (serial === this.serial) {
        this.opening = false;
        this.resolveFailed(e as Error);
      }
      return;
    }
    if (serial !== this.serial) {
      source.release();
      return;
    }
    this.opening = false;
    this.start(source, startMs);
  }

  private start(source: PlayableSource, startMs: number): void {
    const video: VideoItem = this.item.video;
    const resume: number = startMs >= 0 ? startMs : watchHistory.resumePosition(video);
    const engine: VideoEngine = this.engine === null ? enginePool.acquire(this) : this.engine;
    this.kind = source.kind;
    this.fromDownload = source.fromDownload;
    engine.setSurface(this.surfaceId);
    this.session.tune(engine, this.duty === SlotDuty.PLAY);
    engine.load(source, resume);
    this.engine = engine;
    this.scrubber.reset(video.durationSec * 1000, resume);
    this.composeHint(source, startMs < 0 ? resume : 0);
    this.apply();
  }

  private composeHint(source: PlayableSource, resumedAt: number): void {
    const parts: string[] = [];
    if (source.fromDownload && isOnline(this.item.video)) {
      parts.push('本地播放');
    } else if (source.kind === PlayableKind.NAS && isOnline(this.item.video)) {
      parts.push('NAS 播放');
    } else if (settings.incognito) {
      parts.push('无痕播放');
    }
    if (resumedAt > 0) {
      parts.push(`已续播至 ${formatPosition(resumedAt)}`);
    }
    this.canRestart = resumedAt > 0;
    this.pendingHint = parts.join(' · ');
  }

  /** 首帧出来之后再显示，几秒后自动消失 */
  private showHint(): void {
    if (this.duty !== SlotDuty.PLAY || this.pendingHint.length === 0 || this.engine === null || !this.engine.framed) {
      return;
    }
    this.hint = this.pendingHint;
    this.pendingHint = '';
    clearTimeout(this.hintTimer);
    this.hintTimer = setTimeout(() => {
      this.hint = '';
    }, this.canRestart ? 4000 : 1800);
  }

  close(): void {
    this.renew();
    this.opening = false;
    this.stopTimers();
    if (this.engine !== null) {
      const engine: VideoEngine = this.engine;
      this.engine = null;
      enginePool.recycle(engine);
    }
    this.kind = null;
    this.fromDownload = false;
    this.hint = '';
    this.pendingHint = '';
    this.wait = WaitHint.NONE;
  }

  private stopTimers(): void {
    clearTimeout(this.waitTimer);
    clearTimeout(this.retryTimer);
    clearTimeout(this.hintTimer);
  }

  // —— 用户操作 ——

  toggle(): void {
    if (this.failure.length > 0) {
      this.retry();
      return;
    }
    if (this.finished) {
      this.replay();
      return;
    }
    this.wanted = !this.wanted;
    this.interruptedAt = 0;
    this.apply();
    if (!this.wanted) {
      this.report();
    }
  }

  setWanted(wanted: boolean): void {
    if (this.wanted !== wanted || this.finished) {
      this.toggle();
    }
  }

  replay(): void {
    this.scrubber.reset(this.durationMs(), 0);
    this.finished = false;
    this.wanted = true;
    this.engine?.replay();
    this.apply();
  }

  /** 从续播提示里选择从头播放 */
  restart(): void {
    this.hint = '';
    this.canRestart = false;
    this.scrubber.reset(this.durationMs(), 0);
    this.seek(0);
    this.wanted = true;
    this.apply();
  }

  seek(positionMs: number): void {
    this.finished = false;
    this.engine?.seek(positionMs);
    this.apply();
  }

  retry(): void {
    const position: number = this.positionMs();
    this.retried = false;
    this.failedKinds = [];
    this.reopen(position > 0 ? position : -1);
  }

  /** 在手机副本与在线之间切换，保持当前位置 */
  switchSource(): void {
    this.onlineOnly = this.fromDownload;
    this.failedKinds = [];
    this.reopen(this.positionMs());
  }

  private reopen(startMs: number): void {
    this.clearFailure();
    clearTimeout(this.retryTimer);
    this.wanted = true;
    this.waitSince = Date.now();
    this.open(startMs);
    this.apply();
  }

  private clearFailure(): void {
    this.failure = '';
    this.failureNote = '';
  }

  // —— 记录 ——

  report(completed: boolean = false): void {
    const duration: number = this.durationMs();
    const played: number = this.clock.elapsed(Date.now());
    if (this.isAlbum() || duration <= 0 || played <= 0) {
      return;
    }
    watchHistory.report(this.item.video, completed ? duration : this.positionMs(), duration, played);
  }

  // —— 等待提示 ——

  private updateWait(): void {
    clearTimeout(this.waitTimer);
    if (!this.shouldPlay() || this.finished) {
      this.wait = WaitHint.NONE;
      return;
    }
    const framed: boolean = this.engine !== null && this.engine.framed;
    const buffering: boolean = this.engine !== null && this.engine.buffering;
    const elapsed: number = Date.now() - this.waitSince;
    this.wait = waitHint(framed, buffering, elapsed);
    const next: number = nextWaitCheck(framed, buffering, elapsed);
    if (next > 0) {
      this.waitTimer = setTimeout(() => {
        this.updateWait();
      }, next + 10);
    }
  }

  // —— EngineListener ——

  onReady(): void {
    this.session.plan();
  }

  onTime(positionMs: number): void {
    this.scrubber.progress(positionMs);
  }

  onDuration(durationMs: number): void {
    this.scrubber.duration(durationMs);
  }

  onBuffered(bufferedMs: number): void {
    this.scrubber.buffered(bufferedMs);
  }

  onSeeked(positionMs: number): void {
    this.scrubber.seekDone(positionMs);
  }

  onFrame(): void {
    this.failedKinds = [];
    this.tickClock();
    this.updateWait();
    this.showHint();
    if (this.duty === SlotDuty.PLAY) {
      feeds.videoReady(this.item.video, this.durationMs());
      this.session.onSteady();
    }
  }

  onBuffering(active: boolean): void {
    if (active) {
      this.waitSince = Date.now();
    }
    this.tickClock();
    this.updateWait();
    if (this.duty === SlotDuty.PLAY && !active) {
      this.session.onSteady();
    }
  }

  onLooped(): void {
    this.report(true);
  }

  onEnded(): void {
    this.report(true);
    this.finished = true;
    this.apply();
    this.session.advance(this);
  }

  onInterrupted(): void {
    this.interruptedAt = Date.now();
    this.wanted = false;
    this.apply();
    this.report();
  }

  onResumeAllowed(): void {
    if (this.interruptedAt > 0) {
      this.interruptedAt = 0;
      this.wanted = true;
      this.apply();
    }
  }

  /**
   * 退到后台时系统可能先于我们暂停播放。这不是用户的意愿，
   * 回到前台应继续播放，所以撤销刚刚记录的打断。
   */
  forgiveInterruption(): void {
    if (this.interruptedAt > 0 && Date.now() - this.interruptedAt < 1500) {
      this.interruptedAt = 0;
      this.wanted = true;
    }
  }

  onFailed(code: number): void {
    this.handleFailure(describeFailure(code, this.item.video.origin));
  }

  private resolveFailed(error: Error): void {
    this.kind = null;
    if (error instanceof AppError) {
      this.handleFailure({
        message: error.message,
        missing: error.kind === ErrorKind.MISSING,
        transient: error.retryable
      });
    } else {
      this.handleFailure({ message: '读取播放来源失败，请稍后重试', missing: false, transient: true });
    }
  }

  /** 依次尝试：换来源 → 自动重试一次 → 显示错误；确认失效的视频稍后自动跳过 */
  private async handleFailure(failure: PlayFailure): Promise<void> {
    this.clock.setPlaying(false, Date.now());
    const serial: number = this.renew();
    const position: number = this.positionMs();
    const wasDownload: boolean = this.fromDownload;
    if (this.kind !== null) {
      this.failedKinds.push(this.kind);
      let next: PlayableSource | null = null;
      try {
        next = await playback.fallback(this.item.video, this.failedKinds.slice(), this.token);
      } catch (e) {
        next = null;
      }
      if (serial !== this.serial) {
        next?.release();
        return;
      }
      if (next !== null) {
        this.start(next, position > 0 ? position : -1);
        if (this.duty === SlotDuty.PLAY) {
          notices.show(wasDownload ? '本地文件无法播放，已切换到在线' : '已自动切换播放来源');
        }
        return;
      }
    }
    if (failure.missing) {
      feeds.videoMissing(this.item.video);
    }
    this.failure = failure.message;
    this.apply();
    if (this.duty !== SlotDuty.PLAY) {
      return;
    }
    if (failure.transient && !this.retried) {
      this.retried = true;
      this.failureNote = '即将自动重试…';
      this.retryTimer = setTimeout(() => {
        this.failedKinds = [];
        this.reopen(position > 0 ? position : -1);
      }, AUTO_RETRY_MS);
    } else if (failure.missing && this.session.hasNext()) {
      this.failureNote = '即将播放下一条…';
      this.retryTimer = setTimeout(() => {
        this.session.skipMissing(this);
      }, SKIP_MISSING_MS);
    }
  }
}

/**
 * 一个信息流的播放会话，首页的每个频道和每次打开的播放页各有一个。
 * 决定谁在播放、谁在预加载，并保存画面上的交互状态。
 */
@ObservedV2
export class PlayerSession {
  readonly queue: PlayQueue;
  /** 用来区分首页频道与播放页，常亮等全局行为按它登记 */
  readonly owner: string;
  @Trace current: PlayerSlot | null = null;
  /** 页面可见且在前台 */
  @Trace active: boolean = false;
  @Trace viewWidth: number = 0;
  @Trace viewHeight: number = 0;
  /** 正在拖动进度条或左右滑动快进，其他浮层淡出 */
  @Trace scrubbing: boolean = false;
  /** 长按倍速中 */
  @Trace boosting: boolean = false;
  /** 倍速已锁定，松手后继续 */
  @Trace boostLocked: boolean = false;
  /** 清屏：只留画面 */
  @Trace clean: boolean = false;
  /** 横屏时锁定操作 */
  @Trace locked: boolean = false;
  /** 横屏控制栏是否显示 */
  @Trace controls: boolean = true;
  @Trace zoom: ZoomState = noZoom();
  /** 由 VideoFeed 提供的翻页方法 */
  navigate: (index: number, animated: boolean) => void = (_index: number, _animated: boolean) => {
  };
  private slots: Map<string, PlayerSlot> = new Map<string, PlayerSlot>();
  private reportTimer: number = -1;
  private disposed: boolean = false;

  /** startMs 大于等于 0 时，第一条从这里开始播，不走续播策略；playing 为 false 时停在暂停状态 */
  constructor(owner: string, queue: PlayQueue, startMs: number = -1, playing: boolean = true) {
    this.owner = owner;
    this.queue = queue;
    const item: QueueItem | null = queue.current();
    if (item !== null) {
      const slot: PlayerSlot = this.slotFor(item);
      slot.startFrom(startMs);
      this.current = slot;
      slot.enter();
      slot.wanted = playing;
    }
  }

  // —— 页面 ——

  slotFor(item: QueueItem): PlayerSlot {
    const known: PlayerSlot | undefined = this.slots.get(item.key);
    if (known !== undefined) {
      return known;
    }
    const slot: PlayerSlot = new PlayerSlot(this, item);
    this.slots.set(item.key, slot);
    return slot;
  }

  /** 页面离开预加载范围被销毁 */
  forget(slot: PlayerSlot): void {
    if (slot !== this.current && this.slots.get(slot.key) === slot) {
      slot.close();
      this.slots.delete(slot.key);
    }
  }

  /** 队列内容变化后，把新的条目信息同步给已有的页面 */
  syncItems(): void {
    for (const item of this.queue.items) {
      const slot: PlayerSlot | undefined = this.slots.get(item.key);
      if (slot !== undefined && slot.item !== item) {
        slot.item = item;
      }
    }
    const item: QueueItem | null = this.queue.current();
    if (item === null) {
      this.current?.leave();
      this.current?.close();
      this.current = null;
    } else if (this.current === null || this.current.key !== item.key) {
      this.focus(item);
    }
    this.plan();
  }

  // —— 翻页 ——

  /** 翻页一开始就切换，下一条已经准备好时，滑动过程中就有画面 */
  moveTo(index: number): void {
    if (index === this.queue.index || index < 0 || index >= this.queue.items.length) {
      return;
    }
    this.queue.index = index;
    this.focus(this.queue.items[index]);
    this.plan();
    this.loadMoreIfNeeded();
  }

  private focus(item: QueueItem): void {
    const before: PlayerSlot | null = this.current;
    before?.leave();
    this.endBoost();
    this.scrubbing = false;
    this.zoom = noZoom();
    const slot: PlayerSlot = this.slotFor(item);
    this.current = slot;
    before?.setDuty(SlotDuty.PRELOAD);
    slot.enter();
    this.applyPrefs();
  }

  /** 重新分配前后条的任务 */
  plan(): void {
    const current: PlayerSlot | null = this.current;
    if (this.disposed || current === null) {
      return;
    }
    const index: number = this.queue.index;
    const next: PlayerSlot | null = this.slotAt(index + 1);
    const steady: boolean = current.isSteady();
    const nextReady: boolean = next === null || next.isSettled();
    const network: boolean = playback.allowsPreload();
    this.slots.forEach((slot: PlayerSlot) => {
      if (slot === current) {
        return;
      }
      const at: number = this.indexNear(slot.key, index);
      // 省流与断网只限制联网的来源，手机里的文件照常提前准备。
      const preload: boolean = network || (at >= 0 && playback.hasLocalCopy(slot.item.video));
      let duty: SlotDuty = at < 0 ? SlotDuty.RELEASE
        : slotDuty(at, index, this.active, steady, nextReady, preload);
      if (duty === SlotDuty.RELEASE && this.active && at >= 0 && keepsPreload(at, index) && slot.hasEngine()) {
        duty = SlotDuty.PRELOAD;
      }
      slot.setDuty(duty);
    });
  }

  private slotAt(index: number): PlayerSlot | null {
    if (index < 0 || index >= this.queue.items.length) {
      return null;
    }
    const slot: PlayerSlot | undefined = this.slots.get(this.queue.items[index].key);
    return slot === undefined ? null : slot;
  }

  /** 只在当前条前后查找，长列表也不用整表扫描；找不到返回 -1 */
  private indexNear(key: string, index: number): number {
    for (let i = Math.max(0, index - 1); i <= Math.min(this.queue.items.length - 1, index + 1); i++) {
      if (this.queue.items[i].key === key) {
        return i;
      }
    }
    return -1;
  }

  /** 当前条画面稳定：开始准备前后条，并让后面几条进缓存 */
  onSteady(): void {
    this.plan();
    if (!this.active) {
      return;
    }
    const index: number = this.queue.index;
    const ahead: VideoItem[] = [];
    for (let i = index + 1; i <= index + 4 && i < this.queue.items.length; i++) {
      if (this.queue.items[i].images.length === 0) {
        ahead.push(this.queue.items[i].video);
      }
    }
    // 下一条通常由播放器直接准备，不重复下载。
    playback.prefetch(playback.allowsPreload() ? ahead.slice(1) : ahead);
  }

  loadMoreIfNeeded(): void {
    if (this.queue.hasMore && !this.queue.loadingMore && this.queue.moreError.length === 0 &&
      this.queue.items.length - this.queue.index <= LOAD_MORE_AHEAD) {
      this.queue.loadMore();
    }
  }

  hasNext(): boolean {
    return this.queue.index + 1 < this.queue.items.length;
  }

  hasPrevious(): boolean {
    return this.queue.index > 0;
  }

  next(): void {
    if (this.hasNext()) {
      this.navigate(this.queue.index + 1, true);
    } else {
      this.loadMoreIfNeeded();
    }
  }

  previous(): void {
    if (this.hasPrevious()) {
      this.navigate(this.queue.index - 1, true);
    }
  }

  /** 当前条播完，按播放方式决定去哪里 */
  advance(slot: PlayerSlot): void {
    // 投屏时手机可能在后台，电视播完仍要接着换片。
    if (slot !== this.current || (!this.active && !cast.active)) {
      return;
    }
    if (pip.active) {
      // 小窗绑定的是这一条的画面，换片会让它失去内容，所以在小窗里循环播放当前条。
      slot.replay();
      return;
    }
    const target: number = this.queue.next(settings.player.mode);
    if (target === this.queue.index) {
      if (cast.active) {
        cast.seek(0);
        cast.play();
      } else {
        slot.replay();
      }
    } else if (target >= 0) {
      if (!this.active) {
        // 后台没有翻页动画可等，先切换，界面随后跟上。
        this.moveTo(target);
      }
      this.navigate(target, target === this.queue.index + 1);
    } else {
      this.loadMoreIfNeeded();
    }
  }

  skipMissing(slot: PlayerSlot): void {
    if (slot === this.current && this.active) {
      this.next();
    }
  }

  // —— 前后台 ——

  setActive(active: boolean): void {
    if (this.active === active || this.disposed) {
      return;
    }
    this.active = active;
    clearInterval(this.reportTimer);
    if (active) {
      this.reportTimer = setInterval(() => {
        this.current?.report();
      }, REPORT_MS);
      this.applyPrefs();
      this.loadMoreIfNeeded();
    } else {
      this.current?.forgiveInterruption();
      this.current?.report();
      this.endBoost();
      playback.stopPrefetch();
    }
    // 停放过的当前条没有播放器，setDuty 会重新打开；已有播放器时只同步播放状态。
    if (active) {
      this.current?.setDuty(SlotDuty.PLAY);
    } else {
      this.current?.apply();
      this.syncScreen(false);
    }
    this.plan();
  }

  /** 页面不可见一段时间后调用。画中画和投屏期间页面仍算可见，不会走到这里 */
  park(): void {
    if (!this.active && !this.disposed) {
      this.current?.park();
    }
  }

  dispose(): void {
    if (this.disposed) {
      return;
    }
    this.setActive(false);
    this.disposed = true;
    this.current?.leave();
    this.slots.forEach((slot: PlayerSlot) => {
      slot.close();
    });
    this.slots.clear();
    this.current = null;
    enginePool.drain();
  }

  /** 频道切走后记住位置，回来时接着播 */
  restorePoint(): HomeRestorePoint | null {
    const slot: PlayerSlot | null = this.current;
    return slot === null ? null : { videoKey: slot.key, positionMs: slot.positionMs(), playing: slot.wanted };
  }

  syncScreen(playing: boolean): void {
    playerWindow.keepScreenOn(this.owner, playing && this.active);
  }

  // —— 播放设置 ——

  tune(engine: VideoEngine, current: boolean): void {
    const prefs: PlayerPrefs = settings.player;
    const boosted: boolean = current && (this.boosting || this.boostLocked);
    engine.setRate(boosted ? prefs.holdSpeed : prefs.playbackRate);
    engine.setMuted(prefs.muted);
    engine.setLoop(!this.queue.shuffled && prefs.mode === PlayMode.ONE);
  }

  applyPrefs(): void {
    this.slots.forEach((slot: PlayerSlot) => {
      if (slot.engine !== null) {
        this.tune(slot.engine, slot === this.current);
      }
    });
  }

  beginBoost(): void {
    this.boosting = true;
    this.applyPrefs();
  }

  /** 下滑锁定：松手后保持倍速 */
  lockBoost(): void {
    this.boostLocked = true;
  }

  /** 松手：没有锁定就恢复原速 */
  releaseBoost(): void {
    this.boosting = false;
    this.applyPrefs();
  }

  endBoost(): void {
    if (this.boosting || this.boostLocked) {
      this.boosting = false;
      this.boostLocked = false;
      this.applyPrefs();
    }
  }

  // —— 播放控制：投屏时转给投屏设备 ——

  togglePlay(): void {
    if (cast.active) {
      if (cast.playing) {
        cast.pause();
      } else {
        cast.play();
      }
      return;
    }
    this.current?.toggle();
  }

  seek(positionMs: number): void {
    if (cast.active) {
      cast.seek(positionMs);
      return;
    }
    this.current?.seek(positionMs);
  }

  /** 书签、读屏调节等直接跳转：进度条先到位，再等画面跟上 */
  jump(positionMs: number): void {
    const target: number = this.current === null ? -1 : this.current.scrubber.jump(positionMs);
    if (target >= 0) {
      this.seek(target);
    }
  }

  beginScrub(offset: number): boolean {
    if (this.current === null || !this.current.scrubber.usable()) {
      return false;
    }
    this.current.scrubber.begin(offset);
    this.scrubbing = true;
    return true;
  }

  endScrub(): void {
    const target: number = this.current === null ? -1 : this.current.scrubber.commit();
    this.scrubbing = false;
    if (target >= 0) {
      this.seek(target);
    }
  }

  cancelScrub(): void {
    this.current?.scrubber.cancel();
    this.scrubbing = false;
  }

  /** 返回键在播放器内部先退一层：解锁 → 退出清屏 → 还原缩放 → 退出横屏。返回 false 表示应离开页面 */
  stepBack(): boolean {
    if (this.locked) {
      this.locked = false;
      this.controls = true;
      return true;
    }
    if (this.clean) {
      this.clean = false;
      return true;
    }
    if (isZoomed(this.zoom)) {
      this.zoom = noZoom();
      return true;
    }
    if (playerWindow.isLandscapeForced()) {
      playerWindow.setLandscape(false);
      return true;
    }
    return false;
  }

  /** 移除不感兴趣、已屏蔽或已删除的条目；播放器自动停在下一条 */
  remove(videoKeys: string[]): void {
    if (videoKeys.length > 0) {
      this.queue.remove(videoKeys);
    }
  }
}
