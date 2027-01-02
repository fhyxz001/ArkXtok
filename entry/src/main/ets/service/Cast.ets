/**
 * 系统播控与投屏。播放器打开投屏面板时 attach，关闭且未投屏时 detach。
 * 投屏按钮使用 @kit.AVSessionKit 的 AVCastPicker 组件；设备连接后 active 变为 true，播放器应暂停本机播放。
 * 接收设备自行访问视频地址，所以只有原站、NAS 媒体库与中转可以投屏，手机本地文件和 WebDAV 不支持。
 */
import { avSession } from '@kit.AVSessionKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { VideoItem, VideoOrigin, videoTitle } from '../model/Video';
import { nasServer } from './NasServer';
import { playback } from './Playback';
import { proxy } from './Proxy';
import { settings } from './Settings';

/** 播控中心与投屏设备的指令 */
export interface CastTarget {
  play(): void;
  pause(): void;
  next(): void;
  previous(): void;
  seek(positionMs: number): void;
  /** 电视播完当前视频；没有提供时播放下一条 */
  ended?: () => void;
}

@ObservedV2
export class Cast {
  /** 正在投屏 */
  @Trace active: boolean = false;
  @Trace deviceName: string = '';
  @Trace playing: boolean = false;
  @Trace positionMs: number = 0;
  @Trace durationMs: number = 0;
  @Trace error: string = '';
  private session: avSession.AVSession | null = null;
  /** 正在创建的会话；系统只允许应用同时有一个 */
  private opening: Promise<void> | null = null;
  private remote: avSession.AVCastController | null = null;
  private target: CastTarget | null = null;
  private video: VideoItem | null = null;
  private itemId: number = 0;
  /** 换片后丢弃上一个视频的加载结果 */
  private serial: number = 0;

  /** 隐私窗口开启、手机本地文件与需要账号的连接不能投屏 */
  supports(video: VideoItem): boolean {
    if (settings.privacyWindow) {
      return false;
    }
    return video.origin === VideoOrigin.NAS_MEDIA ||
      (video.origin === VideoOrigin.ONLINE && (!proxy.enabled || nasServer.online));
  }

  async attach(target: CastTarget): Promise<void> {
    this.target = target;
    if (this.session !== null) {
      return;
    }
    if (this.opening === null) {
      this.opening = this.open().finally((): void => {
        this.opening = null;
      });
    }
    await this.opening;
  }

  private async open(): Promise<void> {
    try {
      const session: avSession.AVSession = await avSession.createAVSession(appContext(), 'ArkXtok', 'video');
      if (this.target === null) {
        // 创建期间面板已经关闭。
        await session.destroy();
        return;
      }
      this.session = session;
      session.on('play', (): void => this.target?.play());
      session.on('pause', (): void => this.target?.pause());
      session.on('playNext', (): void => this.target?.next());
      session.on('playPrevious', (): void => this.target?.previous());
      session.on('seek', (time: number): void => this.target?.seek(time));
      session.on('outputDeviceChange', (state: avSession.ConnectionState, device: avSession.OutputDeviceInfo): void => {
        this.deviceChanged(session, state, device);
      });
      await session.activate();
    } catch (e) {
      await this.detach();
      throw new AppError(ErrorKind.UNSUPPORTED, '投屏暂时不可用，请稍后重试');
    }
  }

  async detach(): Promise<void> {
    const session: avSession.AVSession | null = this.session;
    this.session = null;
    this.target = null;
    this.video = null;
    this.disconnected();
    if (session !== null) {
      try {
        await session.destroy();
      } catch (e) {
        // 会话已被系统回收。
      }
    }
  }

  /** 切换视频时更新播控中心；正在投屏时同时换片。不能投屏的视频会抛 AppError */
  async setVideo(video: VideoItem, positionMs: number, durationMs: number): Promise<void> {
    const session: avSession.AVSession | null = this.session;
    this.video = video;
    if (session === null) {
      return;
    }
    const poster: string = video.originPoster.length > 0 ? video.originPoster : video.poster;
    const metadata: avSession.AVMetadata = {
      assetId: video.id,
      title: videoTitle(video),
      artist: video.author,
      duration: durationMs,
      filter: avSession.ProtocolType.TYPE_CAST_PLUS_STREAM | avSession.ProtocolType.TYPE_DLNA
    };
    if (poster.startsWith('http')) {
      metadata.mediaImage = poster;
    }
    try {
      await session.setAVMetadata(metadata);
    } catch (e) {
      // 播控中心显示不完整，不影响投屏。
    }
    if (this.remote !== null) {
      await this.load(video, positionMs, durationMs);
    }
  }

  /** 本机播放状态变化时同步到播控中心。不会抛错 */
  setState(playing: boolean, positionMs: number, speed: number): void {
    this.positionMs = positionMs;
    this.session?.setAVPlaybackState({
      state: playing ? avSession.PlaybackState.PLAYBACK_STATE_PLAY : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      position: { elapsedTime: Math.max(0, Math.floor(positionMs)), updateTime: Date.now() },
      speed: speed
    }).catch((): void => {
    });
  }

  // ── 投屏中的控制，都不会抛错 ──

  play(): void {
    this.send({ command: 'play' });
  }

  pause(): void {
    this.send({ command: 'pause' });
  }

  seek(positionMs: number): void {
    this.positionMs = positionMs;
    this.send({ command: 'seek', parameter: Math.max(0, Math.floor(positionMs)) });
  }

  /** 断开投屏，返回断开时的进度供本机续播 */
  async stop(): Promise<number> {
    const position: number = this.positionMs;
    try {
      await this.session?.stopCasting();
    } catch (e) {
      // 设备可能已经离线。
    }
    this.disconnected();
    return position;
  }

  // ── 内部实现 ──

  private send(command: avSession.AVCastControlCommand): void {
    this.remote?.sendControlCommand(command).catch((): void => {
      this.error = '电视没有响应，请检查连接';
    });
  }

  private async deviceChanged(session: avSession.AVSession, state: avSession.ConnectionState,
    output: avSession.OutputDeviceInfo): Promise<void> {
    if (this.session !== session) {
      return;
    }
    const device: avSession.DeviceInfo | undefined = output.devices.length > 0 ? output.devices[0] : undefined;
    const isRemote: boolean = device !== undefined &&
      device.castCategory === avSession.AVCastCategory.CATEGORY_REMOTE;
    if (state === avSession.ConnectionState.STATE_DISCONNECTED || (state === avSession.ConnectionState.STATE_CONNECTED &&
      !isRemote)) {
      this.disconnected();
      return;
    }
    if (state !== avSession.ConnectionState.STATE_CONNECTED || device === undefined) {
      return;
    }
    try {
      const remote: avSession.AVCastController = await session.getAVCastController();
      this.remote = remote;
      this.deviceName = device.deviceName;
      this.error = '';
      this.active = true;
      this.listen(remote);
      if (this.video !== null) {
        await this.load(this.video, this.positionMs, this.durationMs);
      }
    } catch (e) {
      this.error = errorText(e as Object, '无法在这台设备上播放');
    }
  }

  private listen(remote: avSession.AVCastController): void {
    remote.on('playbackStateChange', 'all', (state: avSession.AVPlaybackState): void => {
      if (this.remote !== remote) {
        return;
      }
      if (state.state !== undefined) {
        this.playing = state.state === avSession.PlaybackState.PLAYBACK_STATE_PLAY;
        if (this.playing) {
          this.error = '';
        }
      }
      if (state.position !== undefined && state.position.elapsedTime >= 0) {
        this.positionMs = state.position.elapsedTime;
      }
      if (state.extras !== undefined || state.duration !== undefined) {
        this.durationMs = state.duration !== undefined && state.duration > 0 ? state.duration : this.durationMs;
      }
    });
    remote.on('endOfStream', (): void => {
      const target: CastTarget | null = this.target;
      if (this.remote !== remote || target === null) {
        return;
      }
      if (target.ended !== undefined) {
        target.ended();
      } else {
        target.next();
      }
    });
    remote.on('playNext', (): void => this.target?.next());
    remote.on('playPrevious', (): void => this.target?.previous());
    remote.on('error', (): void => {
      if (this.remote === remote) {
        this.error = '电视无法播放这条视频';
      }
    });
  }

  private async load(video: VideoItem, positionMs: number, durationMs: number): Promise<void> {
    const remote: avSession.AVCastController | null = this.remote;
    const serial: number = ++this.serial;
    if (remote === null) {
      return;
    }
    if (!this.supports(video)) {
      this.error = '这条视频不能投屏';
      throw new AppError(ErrorKind.UNSUPPORTED, settings.privacyWindow ? '已开启禁止截屏，不能投屏' :
        '手机里的文件和需要账号的 NAS 文件不能投屏');
    }
    const url: string = await playback.castUrl(video);
    if (serial !== this.serial || this.remote !== remote) {
      return;
    }
    const item: avSession.AVQueueItem = {
      itemId: ++this.itemId,
      description: {
        assetId: video.id,
        title: videoTitle(video),
        artist: video.author,
        mediaType: 'VIDEO',
        mediaUri: url,
        startPosition: Math.max(0, Math.floor(positionMs)),
        duration: Math.max(0, Math.floor(durationMs)),
        appName: 'ArkXtok'
      }
    };
    try {
      await remote.prepare(item);
      await remote.start(item);
    } catch (e) {
      this.error = '电视无法播放这条视频';
      throw new AppError(ErrorKind.OTHER, this.error);
    }
    if (serial === this.serial) {
      this.positionMs = positionMs;
      this.durationMs = durationMs;
      this.error = '';
    }
  }

  private disconnected(): void {
    const remote: avSession.AVCastController | null = this.remote;
    this.remote = null;
    this.serial++;
    this.active = false;
    this.playing = false;
    this.deviceName = '';
    this.error = '';
    if (remote !== null) {
      remote.release().catch((): void => {
      });
    }
  }
}

export const cast: Cast = new Cast();
