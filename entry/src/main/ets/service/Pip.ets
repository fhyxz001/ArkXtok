/**
 * 画中画。只在用户点击时进入，不会在切到后台时自动开启。
 */
import { PiPWindow } from '@kit.ArkUI';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';
import { NAVIGATION_ID } from '../common/AppNav';

/** 播放器提供的控制能力 */
export interface PipTarget {
  play(): void;
  pause(): void;
}

@ObservedV2
export class Pip {
  @Trace active: boolean = false;
  private controller: PiPWindow.PiPController | null = null;

  available(): boolean {
    try {
      return PiPWindow.isPiPEnabled();
    } catch (e) {
      return false;
    }
  }

  /** controller 是承载视频的 XComponentController；宽高为视频尺寸。失败抛 AppError */
  async start(controller: XComponentController, width: number, height: number, target: PipTarget): Promise<void> {
    if (!this.available()) {
      throw new AppError(ErrorKind.UNSUPPORTED, '这台设备不支持画中画');
    }
    await this.stop();
    try {
      const config: PiPWindow.PiPConfiguration = {
        context: appContext(),
        componentController: controller,
        // 从小窗恢复时回到原来的页面。
        navigationId: NAVIGATION_ID,
        templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
        contentWidth: width > 0 ? width : 1080,
        contentHeight: height > 0 ? height : 1920
      };
      const pip: PiPWindow.PiPController = await PiPWindow.create(config);
      this.controller = pip;
      pip.on('stateChange', (state: PiPWindow.PiPState, _reason: string): void => this.changed(pip, state));
      pip.on('controlPanelActionEvent', (event: PiPWindow.PiPActionEventType, status?: number): void => {
        if (event === 'playbackStateChanged') {
          if (status === 0) {
            target.pause();
          } else {
            target.play();
          }
        }
      });
      await pip.startPiP();
      this.active = this.controller === pip;
    } catch (e) {
      this.release();
      throw new AppError(ErrorKind.OTHER, '无法打开画中画，请检查系统设置里的悬浮窗权限');
    }
  }

  /** 播放状态变化时同步给画中画窗口。不会抛错 */
  setPlaying(playing: boolean): void {
    try {
      this.controller?.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
        playing ? PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
    } catch (e) {
      // 窗口正在关闭。
    }
  }

  async stop(): Promise<void> {
    const pip: PiPWindow.PiPController | null = this.controller;
    if (pip === null) {
      return;
    }
    try {
      await pip.stopPiP();
    } catch (e) {
      // 已经关闭。
    }
    this.release();
  }

  private changed(pip: PiPWindow.PiPController, state: PiPWindow.PiPState): void {
    if (this.controller !== pip) {
      return;
    }
    if (state === PiPWindow.PiPState.STARTED) {
      this.active = true;
    } else if (state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
      this.release();
    }
  }

  private release(): void {
    const pip: PiPWindow.PiPController | null = this.controller;
    this.controller = null;
    this.active = false;
    try {
      pip?.off('stateChange');
      pip?.off('controlPanelActionEvent');
    } catch (e) {
      // 已经释放。
    }
  }
}

export const pip: Pip = new Pip();
