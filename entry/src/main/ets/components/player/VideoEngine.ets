import { audio } from '@kit.AudioKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { media } from '@kit.MediaKit';
import { PlayableSource } from '../../service/Playback';
import { EngineCore, EngineHost, EnginePhase, PlayerPort } from './logic/EngineCore';

/** 播放过程中的一次性事件。持续变化的状态直接读 VideoEngine 的字段 */
export interface EngineListener {
  /** 已准备好，随时可以播放 */
  onReady(): void;
  onFrame(): void;
  onTime(positionMs: number): void;
  onDuration(durationMs: number): void;
  onBuffered(bufferedMs: number): void;
  onSeeked(positionMs: number): void;
  onBuffering(active: boolean): void;
  /** 单个循环时播完一遍 */
  onLooped(): void;
  onEnded(): void;
  onFailed(code: number): void;
  /** 被来电、其他应用或拔出耳机暂停 */
  onInterrupted(): void;
  /** 打断结束，可以恢复播放 */
  onResumeAllowed(): void;
}

/** 系统支持的倍速。3 倍速从 API 13 开始提供，低版本退到 2 倍 */
function speedOf(rate: number): media.PlaybackSpeed {
  if (rate <= 0.5) {
    return media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
  }
  if (rate <= 0.75) {
    return media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
  }
  if (rate <= 1) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
  }
  if (rate <= 1.25) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
  }
  if (rate <= 1.5) {
    return media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
  }
  if (rate > 2) {
    if (deviceInfo.sdkApiVersion >= 13) {
      return media.PlaybackSpeed.SPEED_FORWARD_3_00_X;
    }
  }
  return media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
}

export function supportsSpeed(rate: number): boolean {
  return rate <= 2 || deviceInfo.sdkApiVersion >= 13;
}

/** 实际生效的倍速，用于界面显示 */
export function effectiveSpeed(rate: number): number {
  return supportsSpeed(rate) ? rate : 2;
}

/** 把 AVPlayer 接到 EngineCore。事件全部带上自己的身份，被替换后不再转发 */
class AvPort implements PlayerPort<PlayableSource> {
  private readonly player: media.AVPlayer;
  private readonly engine: VideoEngine;

  constructor(player: media.AVPlayer, engine: VideoEngine) {
    this.player = player;
    this.engine = engine;
    this.listen();
  }

  private listen(): void {
    const player: media.AVPlayer = this.player;
    player.on('stateChange', (state: string) => {
      this.engine.portState(this, state);
    });
    player.on('error', (error: BusinessError) => {
      this.engine.portError(this, error.code);
    });
    player.on('startRenderFrame', () => {
      this.engine.portFrame(this);
    });
    player.on('timeUpdate', (time: number) => {
      this.engine.portTime(this, time);
    });
    player.on('durationUpdate', (duration: number) => {
      this.engine.portDuration(this, duration);
    });
    player.on('seekDone', () => {
      this.engine.portSeekDone(this);
    });
    player.on('videoSizeChange', (width: number, height: number) => {
      this.engine.portSize(this, width, height);
    });
    player.on('bufferingUpdate', (type: media.BufferingInfoType, value: number) => {
      this.engine.portBuffering(this, type, value);
    });
    player.on('endOfStream', () => {
      this.engine.portLooped(this);
    });
    player.on('audioInterrupt', (event: audio.InterruptEvent) => {
      if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
        event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
        this.engine.portInterrupt(this, true);
      } else if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME) {
        this.engine.portInterrupt(this, false);
      }
    });
    player.on('audioOutputDeviceChangeWithInfo', (info: audio.AudioStreamDeviceChangeInfo) => {
      // 拔出耳机后不应突然外放。
      if (info.changeReason === audio.AudioStreamDeviceChangeReason.REASON_OLD_DEVICE_UNAVAILABLE) {
        this.engine.portInterrupt(this, true);
      }
    });
  }

  private unlisten(): void {
    const player: media.AVPlayer = this.player;
    player.off('stateChange');
    player.off('error');
    player.off('startRenderFrame');
    player.off('timeUpdate');
    player.off('durationUpdate');
    player.off('seekDone');
    player.off('videoSizeChange');
    player.off('bufferingUpdate');
    player.off('endOfStream');
    player.off('audioInterrupt');
    player.off('audioOutputDeviceChangeWithInfo');
  }

  state(): string {
    return this.player.state;
  }

  async open(source: PlayableSource): Promise<void> {
    await source.applyTo(this.player);
  }

  attach(surfaceId: string): void {
    this.player.surfaceId = surfaceId;
  }

  // 下面几个接口除了返回失败，也可能直接抛错。async 会把两种情况统一成失败的 Promise，由 EngineCore 处理。

  async prepare(): Promise<void> {
    // 两个调用在播放器内部按顺序执行。不等策略设置完成，避免中途换片后误把新来源拿去准备。
    // showFirstFrameOnPrepare 从 API 17 开始有效，准备好就有画面；低版本会忽略它。
    this.player.setPlaybackStrategy({
      preferredBufferDuration: 8,
      showFirstFrameOnPrepare: true
    }).catch(() => {
    });
    await this.player.prepare();
  }

  async play(): Promise<void> {
    await this.player.play();
  }

  async pause(): Promise<void> {
    await this.player.pause();
  }

  seek(positionMs: number): void {
    try {
      this.player.seek(positionMs, media.SeekMode.SEEK_CLOSEST);
    } catch (e) {
      // 收不到 seekDone 时 EngineCore 会超时放行。
    }
  }

  async reset(): Promise<void> {
    await this.player.reset();
  }

  async release(): Promise<void> {
    try {
      this.unlisten();
    } finally {
      await this.player.release();
    }
  }

  setRate(rate: number): void {
    try {
      this.player.setSpeed(speedOf(rate));
    } catch (e) {
      // 直播等不支持变速的片源保持原速。
    }
  }

  setMuted(muted: boolean): void {
    this.player.setMediaMuted(media.MediaType.MEDIA_TYPE_AUD, muted).catch(() => {
      // 个别片源不支持按轨道静音，退回音量。
      this.player.setVolume(muted ? 0 : 1);
    });
  }

  setLoop(loop: boolean): void {
    this.player.loop = loop;
  }
}

/**
 * 一个可观察、可复用的视频播放器。
 * 所有方法随时可以调用，顺序与状态由 EngineCore 保证；界面只读字段。
 */
@ObservedV2
export class VideoEngine implements EngineHost<PlayableSource> {
  @Trace phase: EnginePhase = EnginePhase.EMPTY;
  /** 首帧已经显示，可以撤掉封面 */
  @Trace framed: boolean = false;
  @Trace buffering: boolean = false;
  @Trace positionMs: number = 0;
  @Trace durationMs: number = 0;
  @Trace bufferedMs: number = 0;
  @Trace videoWidth: number = 0;
  @Trace videoHeight: number = 0;
  listener: EngineListener | null = null;
  private readonly core: EngineCore<PlayableSource>;
  private port: AvPort | null = null;
  private loop: boolean = false;

  constructor() {
    this.core = new EngineCore<PlayableSource>(this);
  }

  // —— 控制 ——

  load(source: PlayableSource, startMs: number): void {
    this.clear();
    this.positionMs = Math.max(0, startMs);
    this.core.load(source, startMs);
  }

  unload(): void {
    this.core.unload();
    this.clear();
  }

  setSurface(surfaceId: string): void {
    this.core.setSurface(surfaceId);
  }

  clearSurface(surfaceId: string): void {
    this.core.clearSurface(surfaceId);
  }

  setPlaying(playing: boolean): void {
    this.core.setPlaying(playing);
  }

  seek(positionMs: number): void {
    this.positionMs = positionMs;
    this.core.seek(positionMs);
  }

  replay(): void {
    this.positionMs = 0;
    this.core.replay();
  }

  setRate(rate: number): void {
    this.core.setRate(rate);
  }

  setMuted(muted: boolean): void {
    this.core.setMuted(muted);
  }

  setLoop(loop: boolean): void {
    this.loop = loop;
    this.core.setLoop(loop);
  }

  release(): void {
    this.listener = null;
    this.core.release();
  }

  isPlaying(): boolean {
    return this.phase === EnginePhase.PLAYING;
  }

  /** 已准备好，滑过去可以立刻播放 */
  isReady(): boolean {
    return this.phase === EnginePhase.READY || this.phase === EnginePhase.PLAYING || this.phase === EnginePhase.PAUSED;
  }

  private clear(): void {
    this.framed = false;
    this.buffering = false;
    this.positionMs = 0;
    this.durationMs = 0;
    this.bufferedMs = 0;
    this.videoWidth = 0;
    this.videoHeight = 0;
  }

  // —— EngineHost ——

  async create(): Promise<PlayerPort<PlayableSource>> {
    const player: media.AVPlayer = await media.createAVPlayer();
    const port: AvPort = new AvPort(player, this);
    this.port = port;
    return port;
  }

  closeSource(source: PlayableSource): void {
    source.release();
  }

  onPhase(phase: EnginePhase): void {
    this.phase = phase;
    if (phase === EnginePhase.READY) {
      this.listener?.onReady();
    } else if (phase === EnginePhase.ENDED) {
      this.positionMs = this.durationMs;
      this.listener?.onEnded();
    }
  }

  onFirstFrame(): void {
    this.framed = true;
    this.listener?.onFrame();
  }

  onSeekDone(positionMs: number): void {
    this.positionMs = positionMs;
    this.listener?.onSeeked(positionMs);
  }

  onFailed(code: number): void {
    this.buffering = false;
    this.listener?.onFailed(code);
  }

  onInterrupted(): void {
    this.listener?.onInterrupted();
  }

  // —— AVPlayer 事件，由 AvPort 转发 ——

  portState(port: AvPort, state: string): void {
    if (port === this.port) {
      this.core.onState(state);
    }
  }

  portError(port: AvPort, code: number): void {
    if (port === this.port) {
      this.core.onError(code);
    }
  }

  portFrame(port: AvPort): void {
    if (port === this.port) {
      this.core.onRenderedFirstFrame();
    }
  }

  portTime(port: AvPort, time: number): void {
    if (port === this.port && this.core.acceptTime(time)) {
      this.positionMs = time;
      this.listener?.onTime(time);
    }
  }

  portDuration(port: AvPort, duration: number): void {
    if (port === this.port && this.core.live() && duration > 0) {
      this.durationMs = duration;
      this.listener?.onDuration(duration);
    }
  }

  portSeekDone(port: AvPort): void {
    if (port === this.port) {
      this.core.onPlayerSeekDone();
    }
  }

  portSize(port: AvPort, width: number, height: number): void {
    if (port === this.port && this.core.live() && width > 0 && height > 0) {
      this.videoWidth = width;
      this.videoHeight = height;
    }
  }

  portBuffering(port: AvPort, type: media.BufferingInfoType, value: number): void {
    if (port !== this.port || !this.core.live()) {
      return;
    }
    if (type === media.BufferingInfoType.CACHED_DURATION) {
      this.bufferedMs = this.positionMs + Math.max(0, value);
      this.listener?.onBuffered(this.bufferedMs);
      return;
    }
    const active: boolean = type === media.BufferingInfoType.BUFFERING_START;
    if ((active || type === media.BufferingInfoType.BUFFERING_END) && active !== this.buffering) {
      this.buffering = active;
      this.listener?.onBuffering(active);
    }
  }

  portLooped(port: AvPort): void {
    if (port === this.port && this.core.live() && this.loop) {
      this.listener?.onLooped();
    }
  }

  portInterrupt(port: AvPort, paused: boolean): void {
    if (port !== this.port) {
      return;
    }
    if (paused) {
      this.core.interrupt();
    } else {
      this.listener?.onResumeAllowed();
    }
  }
}

/** 空闲播放器最多保留两个：上下滑动时反复使用，不必每条视频都重新创建 */
const MAX_IDLE: number = 2;

export class EnginePool {
  private idle: VideoEngine[] = [];

  acquire(listener: EngineListener): VideoEngine {
    const engine: VideoEngine | undefined = this.idle.pop();
    const ready: VideoEngine = engine === undefined ? new VideoEngine() : engine;
    ready.listener = listener;
    return ready;
  }

  /** 归还后调用方不能再使用这个播放器 */
  recycle(engine: VideoEngine): void {
    engine.listener = null;
    engine.setSurface('');
    engine.unload();
    this.idle.push(engine);
    while (this.idle.length > MAX_IDLE) {
      this.idle.shift()?.release();
    }
  }

  /** 离开播放页面后释放空闲的解码器 */
  drain(): void {
    for (const engine of this.idle) {
      engine.release();
    }
    this.idle = [];
  }
}

export const enginePool: EnginePool = new EnginePool();

/** 把 XComponent 画面的创建与销毁转成回调 */
export class SurfaceController extends XComponentController {
  private readonly ready: (surfaceId: string) => void;
  private readonly gone: (surfaceId: string) => void;

  constructor(ready: (surfaceId: string) => void, gone: (surfaceId: string) => void) {
    super();
    this.ready = ready;
    this.gone = gone;
  }

  onSurfaceCreated(surfaceId: string): void {
    this.ready(surfaceId);
  }

  onSurfaceDestroyed(surfaceId: string): void {
    this.gone(surfaceId);
  }
}
