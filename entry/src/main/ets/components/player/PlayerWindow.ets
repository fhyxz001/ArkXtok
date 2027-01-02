import { window } from '@kit.ArkUI';
import { settings as systemSettings } from '@kit.BasicServicesKit';
import { appContext } from '../../common/AppContext';

/**
 * 播放相关的窗口行为：横屏、沉浸、常亮、亮度、状态栏文字颜色。
 * 每项都记录当前值，重复设置不会再调用系统接口；失败时忽略，不影响播放。
 */
class PlayerWindow {
  private landscape: boolean = false;
  private barsHidden: boolean = false;
  private lightBar: boolean | null = null;
  private keepers: Set<string> = new Set<string>();
  /** -1 表示跟随系统 */
  private brightness: number = -1;

  private main(): window.Window | null {
    try {
      return appContext().windowStage.getMainWindowSync();
    } catch (e) {
      return null;
    }
  }

  /** 横屏跟随重力感应在左右两个方向间翻转 */
  setLandscape(landscape: boolean): void {
    if (this.landscape === landscape) {
      return;
    }
    this.landscape = landscape;
    this.main()?.setPreferredOrientation(landscape ? window.Orientation.AUTO_ROTATION_LANDSCAPE
      : window.Orientation.PORTRAIT).catch(() => {
      this.landscape = !landscape;
    });
  }

  isLandscapeForced(): boolean {
    return this.landscape;
  }

  /** 隐藏状态栏与底部导航条；从屏幕边缘滑动可临时唤出 */
  setBarsHidden(hidden: boolean): void {
    if (this.barsHidden === hidden) {
      return;
    }
    this.barsHidden = hidden;
    const main: window.Window | null = this.main();
    main?.setSpecificSystemBarEnabled('status', !hidden, true).catch(() => {
    });
    main?.setSpecificSystemBarEnabled('navigationIndicator', !hidden, true).catch(() => {
    });
  }

  /** light 为 true 时状态栏用白字，用于视频画面与深色页面 */
  setLightBar(light: boolean): void {
    if (this.lightBar === light) {
      return;
    }
    this.lightBar = light;
    this.main()?.setWindowSystemBarProperties({
      statusBarContentColor: light ? '#FFFFFF' : '#161823',
      enableStatusBarAnimation: true
    }).catch(() => {
      this.lightBar = null;
    });
  }

  /** 首页与播放页可能同时存在，只要有一个正在播放就保持常亮 */
  keepScreenOn(owner: string, on: boolean): void {
    const before: boolean = this.keepers.size > 0;
    if (on) {
      this.keepers.add(owner);
    } else {
      this.keepers.delete(owner);
    }
    const after: boolean = this.keepers.size > 0;
    if (before !== after) {
      this.main()?.setWindowKeepScreenOn(after).catch(() => {
      });
    }
  }

  /** 当前亮度 0 ~ 1。没有调过时取系统亮度 */
  currentBrightness(): number {
    if (this.brightness >= 0) {
      return this.brightness;
    }
    try {
      const raw: string = systemSettings.getValueSync(appContext(), systemSettings.display.SCREEN_BRIGHTNESS_STATUS, '128');
      const value: number = Number(raw) / 255;
      return value >= 0 && value <= 1 ? value : 0.5;
    } catch (e) {
      return 0.5;
    }
  }

  setBrightness(value: number): void {
    this.brightness = Math.min(1, Math.max(0.02, value));
    this.main()?.setWindowBrightness(this.brightness).catch(() => {
    });
  }

  /** 离开播放器时恢复系统亮度 */
  restoreBrightness(): void {
    if (this.brightness >= 0) {
      this.brightness = -1;
      this.main()?.setWindowBrightness(-1).catch(() => {
      });
    }
  }
}

export const playerWindow: PlayerWindow = new PlayerWindow();
