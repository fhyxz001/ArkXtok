/**
 * 播放器的调度核心：把「想要的状态」和 AVPlayer 的真实状态对齐。
 *
 * AVPlayer 的每个操作都是异步的，而且只在特定状态下允许调用。快速滑动时，上一条还在准备，
 * 下一条已经要播放；如果每处都直接调用播放器，很容易出现声音叠加、放错视频或卡死。
 * 这里只记录最新的意图（来源、是否播放、倍速……），由 pump() 根据当前状态决定唯一的下一步，
 * 过期的结果一律丢弃。
 *
 * 纯逻辑，不依赖系统 Kit：AVPlayer 通过 PlayerPort 注入，可以用假播放器在 Node 里测试。
 */

export enum EnginePhase {
  /** 没有来源 */
  EMPTY = 0,
  /** 正在打开与准备 */
  LOADING = 1,
  /** 已准备好，还没有播放过 */
  READY = 2,
  PLAYING = 3,
  PAUSED = 4,
  ENDED = 5,
  FAILED = 6
}

/** 对 AVPlayer 的最小封装。S 是播放来源的类型 */
export interface PlayerPort<S> {
  /** 与 AVPlayerState 相同的字符串 */
  state(): string;
  /** idle → initialized */
  open(source: S): Promise<void>;
  attach(surfaceId: string): void;
  prepare(): Promise<void>;
  play(): Promise<void>;
  pause(): Promise<void>;
  seek(positionMs: number): void;
  reset(): Promise<void>;
  release(): Promise<void>;
  setRate(rate: number): void;
  setMuted(muted: boolean): void;
  setLoop(loop: boolean): void;
}

export interface EngineHost<S> {
  /** 创建播放器，并把它的事件接到 EngineCore 的 onXxx 方法 */
  create(): Promise<PlayerPort<S>>;
  /** 播放器已不再使用这个来源，可以关闭文件句柄 */
  closeSource(source: S): void;
  onPhase(phase: EnginePhase): void;
  onFirstFrame(): void;
  onSeekDone(positionMs: number): void;
  /** code 为播放器错误码，0 表示未知 */
  onFailed(code: number): void;
  /** 被来电、其他应用或系统后台策略暂停 */
  onInterrupted(): void;
}

/** 播放服务异常退出，播放器实例已不可用 */
const CODE_SERVICE_DIED: number = 5400105;
const SEEK_TIMEOUT_MS: number = 2500;
const RETRY_DELAY_MS: number = 120;
const MAX_REJECTIONS: number = 5;

export class EngineCore<S> {
  private readonly host: EngineHost<S>;
  private port: PlayerPort<S> | null = null;
  private creating: boolean = false;
  private released: boolean = false;

  /** 想要播放的来源与播放器里实际的来源 */
  private source: S | null = null;
  private opened: S | null = null;
  private surfaceId: string = '';
  private attachedId: string = '';
  private wantPlay: boolean = false;
  private rate: number = 1;
  private muted: boolean = false;
  private loop: boolean = false;
  private tuned: boolean = false;

  private phase: EnginePhase = EnginePhase.EMPTY;
  private failed: boolean = false;
  private ended: boolean = false;
  private framed: boolean = false;
  private startMs: number = 0;
  private lastPosition: number = 0;
  private lastError: number = 0;

  /** reset / release 进行中，期间不能再下任何指令 */
  private closing: boolean = false;
  /** open / prepare / play / pause 进行中；reset 可以打断它们 */
  private working: boolean = false;
  /** 每次 reset 加一，让之前操作的回调失效 */
  private epoch: number = 0;
  private rejections: number = 0;
  private pausing: boolean = false;

  private seekingMs: number = -1;
  private queuedSeek: number = -1;
  private seekSerial: number = 0;

  constructor(host: EngineHost<S>) {
    this.host = host;
  }

  // —— 意图 ——

  /** 换成新的来源。旧来源会在播放器重置后自动关闭 */
  load(source: S, startMs: number): void {
    if (this.released) {
      this.host.closeSource(source);
      return;
    }
    this.discardWaitingSource();
    this.source = source;
    this.clearProgress();
    this.startMs = Math.max(0, Math.floor(startMs));
    this.lastPosition = this.startMs;
    this.setPhase(EnginePhase.LOADING);
    this.pump();
  }

  /** 清空来源，播放器回到空闲，可以给下一条视频使用 */
  unload(): void {
    this.discardWaitingSource();
    this.source = null;
    this.wantPlay = false;
    this.clearProgress();
    this.setPhase(EnginePhase.EMPTY);
    this.pump();
  }

  setPlaying(playing: boolean): void {
    if (this.wantPlay !== playing) {
      this.wantPlay = playing;
      this.pump();
    }
  }

  isPlayWanted(): boolean {
    return this.wantPlay;
  }

  /** 播完之后从头再播 */
  replay(): void {
    this.wantPlay = true;
    this.seek(0);
    this.pump();
  }

  seek(positionMs: number): void {
    const target: number = Math.max(0, Math.floor(positionMs));
    this.ended = false;
    this.lastPosition = target;
    if (!this.operable()) {
      this.startMs = target;
      return;
    }
    if (this.seekingMs >= 0) {
      // 上一次跳转还没完成，只保留最后一个目标。
      this.queuedSeek = target;
      return;
    }
    this.issueSeek(target);
  }

  isSeeking(): boolean {
    return this.seekingMs >= 0;
  }

  setSurface(surfaceId: string): void {
    this.surfaceId = surfaceId;
    if (surfaceId.length > 0 && this.attachedId.length > 0 && surfaceId !== this.attachedId && this.operable()) {
      this.attachedId = surfaceId;
      this.port?.attach(surfaceId);
    }
    this.pump();
  }

  /** 画面组件销毁；只有仍是当前画面时才清除，避免误清新画面 */
  clearSurface(surfaceId: string): void {
    if (this.surfaceId === surfaceId) {
      this.surfaceId = '';
    }
  }

  setRate(rate: number): void {
    if (this.rate !== rate) {
      this.rate = rate;
      if (this.operable()) {
        this.port?.setRate(rate);
      }
    }
  }

  setMuted(muted: boolean): void {
    if (this.muted !== muted) {
      this.muted = muted;
      if (this.operable()) {
        this.port?.setMuted(muted);
      }
    }
  }

  setLoop(loop: boolean): void {
    if (this.loop !== loop) {
      this.loop = loop;
      if (this.operable()) {
        this.port?.setLoop(loop);
      }
    }
  }

  /** 彻底释放，之后不能再使用 */
  release(): void {
    if (this.released) {
      return;
    }
    this.discardWaitingSource();
    this.source = null;
    this.released = true;
    this.wantPlay = false;
    this.pump();
  }

  // —— 播放器事件 ——

  onState(state: string): void {
    if (this.closing || this.released) {
      return;
    }
    if (this.opened !== null && this.opened === this.source) {
      this.follow(state);
    }
    this.pump();
  }

  onError(code: number): void {
    if (this.closing || this.released) {
      return;
    }
    this.lastError = code;
    // 没有进入 error 状态的错误只是提示（例如在不允许的状态下调用），不影响播放。
    if (code === CODE_SERVICE_DIED) {
      this.dropPort();
      this.fail(code);
    } else if (this.port !== null && this.port.state() === 'error' && this.opened === this.source) {
      this.fail(code);
    }
  }

  onRenderedFirstFrame(): void {
    if (!this.framed && this.live()) {
      this.framed = true;
      this.host.onFirstFrame();
    }
  }

  onPlayerSeekDone(): void {
    if (this.seekingMs >= 0 && this.live()) {
      this.finishSeek();
    }
  }

  /** 返回 false 表示这个位置已经过期，界面应忽略 */
  acceptTime(positionMs: number): boolean {
    if (!this.live() || this.seekingMs >= 0 || this.startMs > 0) {
      return false;
    }
    this.lastPosition = positionMs;
    return true;
  }

  /** 时长、尺寸、缓冲等事件是否属于当前来源 */
  live(): boolean {
    return !this.closing && !this.released && this.opened !== null && this.opened === this.source;
  }

  /** 音频焦点被抢占 */
  interrupt(): void {
    if (this.wantPlay) {
      this.wantPlay = false;
      this.host.onInterrupted();
      this.pump();
    }
  }

  // —— 调度 ——

  private pump(): void {
    if (this.closing) {
      return;
    }
    const port: PlayerPort<S> | null = this.port;
    if (this.released) {
      if (port !== null) {
        this.dropPort();
      }
      return;
    }
    if (port === null) {
      if (this.source !== null && !this.failed) {
        this.createPort();
      }
      return;
    }
    const state: string = port.state();
    if (this.opened !== this.source) {
      this.swap(port, state);
      return;
    }
    if (this.source === null || this.failed || this.working) {
      return;
    }
    if (state === 'initialized') {
      if (this.surfaceId.length > 0) {
        this.attachedId = this.surfaceId;
        this.run(port, 'prepared', (): Promise<void> => {
          port.attach(this.surfaceId);
          return port.prepare();
        });
      }
    } else if (state === 'prepared' || state === 'paused' || state === 'completed') {
      this.tune(port);
      if (this.startMs > 0) {
        const target: number = this.startMs;
        this.startMs = 0;
        this.issueSeek(target);
      }
      // 续播时等跳转完成再开始，否则会先闪一下开头的画面。
      if (this.wantPlay && !this.ended && this.seekingMs < 0) {
        this.run(port, 'playing', (): Promise<void> => port.play());
      }
    } else if (state === 'playing') {
      if (!this.wantPlay) {
        this.pausing = true;
        this.run(port, 'paused', (): Promise<void> => port.pause());
      }
    } else if (state === 'stopped') {
      this.startMs = this.lastPosition;
      this.run(port, 'prepared', (): Promise<void> => port.prepare());
    } else if (state === 'error') {
      this.failSoon();
    }
  }

  /** 播放器里的来源不是想要的：先清空，再打开新的 */
  private swap(port: PlayerPort<S>, state: string): void {
    if (this.opened !== null) {
      // 刚交给播放器、还没进入 initialized 时不允许 reset，等状态变化后再来。
      if (state !== 'idle') {
        this.resetPort(port);
      }
      return;
    }
    if (state !== 'idle') {
      this.resetPort(port);
      return;
    }
    const source: S | null = this.source;
    if (source === null || this.surfaceId.length === 0) {
      return;
    }
    this.opened = source;
    this.tuned = false;
    this.run(port, 'initialized', (): Promise<void> => port.open(source));
  }

  private createPort(): void {
    if (this.creating) {
      return;
    }
    this.creating = true;
    this.host.create().then((port: PlayerPort<S>): void => {
      this.creating = false;
      this.port = port;
      this.pump();
    }, (): void => {
      this.creating = false;
      if (!this.released && this.source !== null) {
        this.fail(0);
      }
    });
  }

  private run(port: PlayerPort<S>, expected: string, action: () => Promise<void>): void {
    const epoch: number = this.epoch;
    this.working = true;
    let pending: Promise<void>;
    try {
      pending = action();
    } catch (e) {
      pending = Promise.reject(new Error('rejected'));
    }
    pending.then((): void => {
      if (epoch !== this.epoch || this.released) {
        return;
      }
      this.working = false;
      this.rejections = 0;
      if (port.state() === expected) {
        this.pump();
      } else {
        // 状态属性可能晚于 Promise 更新，正常由 onState 继续；这里只防事件丢失。
        this.later(epoch, 400);
      }
    }, (): void => {
      if (epoch !== this.epoch || this.released) {
        return;
      }
      this.working = false;
      this.rejected(expected);
    });
  }

  private rejected(expected: string): void {
    this.rejections++;
    if (expected === 'initialized') {
      // 来源打不开。播放器仍是空闲的，可以直接打开别的来源。
      const bad: S | null = this.opened;
      this.opened = null;
      if (bad !== null) {
        this.host.closeSource(bad);
      }
      if (bad === this.source) {
        this.source = null;
        this.fail(this.lastError);
      } else {
        this.pump();
      }
      return;
    }
    if (this.opened === this.source && (expected === 'prepared' || this.rejections >= MAX_REJECTIONS)) {
      this.failSoon();
      return;
    }
    this.later(this.epoch, RETRY_DELAY_MS);
  }

  private later(epoch: number, delayMs: number): void {
    setTimeout((): void => {
      if (epoch === this.epoch) {
        this.pump();
      }
    }, delayMs);
  }

  private resetPort(port: PlayerPort<S>): void {
    this.beginClosing();
    const old: S | null = this.opened;
    port.reset().then((): void => {
      this.closing = false;
      this.finishClosing(old);
    }, (): void => {
      // 重置失败的播放器不再可信，丢弃后新建。
      this.closing = false;
      this.port = null;
      port.release().catch((): void => {
      });
      this.finishClosing(old);
    });
  }

  private dropPort(): void {
    const port: PlayerPort<S> | null = this.port;
    if (port === null) {
      return;
    }
    this.beginClosing();
    this.port = null;
    const old: S | null = this.opened;
    const done: () => void = (): void => {
      this.closing = false;
      this.finishClosing(old);
    };
    port.release().then(done, done);
  }

  private beginClosing(): void {
    this.closing = true;
    this.epoch++;
    this.working = false;
    this.rejections = 0;
    this.pausing = false;
    this.attachedId = '';
    this.clearSeek();
  }

  private finishClosing(old: S | null): void {
    this.opened = null;
    if (old !== null) {
      this.host.closeSource(old);
      if (this.source === old) {
        // 播放服务异常退出，来源已经关闭，由上层重新解析。
        this.source = null;
      }
    }
    this.pump();
  }

  /** 首次进入可操作状态时补上倍速等设置；重置后播放器会丢掉循环设置 */
  private tune(port: PlayerPort<S>): void {
    if (!this.tuned) {
      this.tuned = true;
      port.setLoop(this.loop);
      port.setMuted(this.muted);
      if (this.rate !== 1) {
        port.setRate(this.rate);
      }
    }
  }

  private follow(state: string): void {
    if (state === 'prepared') {
      this.setPhase(EnginePhase.READY);
    } else if (state === 'playing') {
      this.ended = false;
      this.setPhase(EnginePhase.PLAYING);
    } else if (state === 'paused') {
      const expected: boolean = this.pausing;
      this.pausing = false;
      this.setPhase(EnginePhase.PAUSED);
      if (!expected && this.wantPlay) {
        // 不是我们要求的暂停：系统行为，跟随它，不要抢着恢复。
        this.wantPlay = false;
        this.host.onInterrupted();
      }
    } else if (state === 'completed') {
      this.ended = true;
      this.setPhase(EnginePhase.ENDED);
    }
  }

  private operable(): boolean {
    if (this.port === null || !this.live() || this.failed) {
      return false;
    }
    const state: string = this.port.state();
    return state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed';
  }

  private issueSeek(target: number): void {
    this.seekingMs = target;
    const serial: number = ++this.seekSerial;
    this.port?.seek(target);
    setTimeout((): void => {
      if (serial === this.seekSerial && this.seekingMs >= 0) {
        this.finishSeek();
      }
    }, SEEK_TIMEOUT_MS);
  }

  private finishSeek(): void {
    const done: number = this.seekingMs;
    this.seekingMs = -1;
    this.seekSerial++;
    if (this.queuedSeek >= 0 && this.operable()) {
      const next: number = this.queuedSeek;
      this.queuedSeek = -1;
      this.issueSeek(next);
      return;
    }
    this.host.onSeekDone(done);
    this.pump();
  }

  private clearSeek(): void {
    this.seekingMs = -1;
    this.queuedSeek = -1;
    this.seekSerial++;
  }

  private clearProgress(): void {
    this.failed = false;
    this.ended = false;
    this.framed = false;
    this.startMs = 0;
    this.lastPosition = 0;
    this.lastError = 0;
    this.clearSeek();
  }

  /** 还没交给播放器就被替换的来源，直接关闭 */
  private discardWaitingSource(): void {
    if (this.source !== null && this.source !== this.opened) {
      this.host.closeSource(this.source);
    }
  }

  /** 错误码与 error 状态分两个事件到达，顺序不固定，稍等再报告 */
  private failSoon(): void {
    const epoch: number = this.epoch;
    const source: S | null = this.source;
    setTimeout((): void => {
      if (epoch === this.epoch && source === this.source && !this.released) {
        this.fail(this.lastError);
      }
    }, 30);
  }

  private fail(code: number): void {
    if (!this.failed) {
      this.failed = true;
      this.setPhase(EnginePhase.FAILED);
      this.host.onFailed(code);
    }
  }

  private setPhase(phase: EnginePhase): void {
    if (this.phase !== phase) {
      this.phase = phase;
      this.host.onPhase(phase);
    }
  }
}
