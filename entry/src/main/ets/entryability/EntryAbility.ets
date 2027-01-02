import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { appUi } from '../common/AppUi';
import { AppTheme } from '../model/Prefs';
import { settings } from '../service/Settings';
import { openPairLink, servicesToBackground, servicesToForeground, startServices } from '../service/Startup';

export default class EntryAbility extends UIAbility {
  private systemDark: boolean = false;
  private main: window.Window | null = null;
  private privacy: boolean = false;
  private theme: AppTheme | null = null;

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.systemDark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    startServices(this.context);
    this.applyTheme();
    settings.onChange((): void => {
      this.applyTheme();
      this.applyPrivacy();
    });
    this.openLink(want);
  }

  /** 应用已经打开时，从浏览器或扫码再次进入 */
  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.openLink(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      const main: window.Window = windowStage.getMainWindowSync();
      this.main = main;
      this.watchWindow(main);
      this.applyPrivacy();
    } catch (e) {
      console.error('ArkXtok 无法取得主窗口');
    }
    windowStage.loadContent('pages/Index', (err): void => {
      if (err && err.code) {
        console.error(`ArkXtok loadContent failed: ${err.code}`);
      }
    });
  }

  onWindowStageDestroy(): void {
    this.main = null;
  }

  onConfigurationUpdate(config: Configuration): void {
    const dark: boolean = config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    // 固定深色或浅色时，这里收到的是应用自己的设置，不代表系统。
    if (settings.theme === AppTheme.SYSTEM) {
      this.systemDark = dark;
    }
    this.applyTheme();
  }

  onForeground(): void {
    servicesToForeground();
  }

  onBackground(): void {
    servicesToBackground();
  }

  private openLink(want: Want): void {
    if (want.uri !== undefined && want.uri.length > 0) {
      openPairLink(want.uri);
    }
  }

  private applyTheme(): void {
    const theme: AppTheme = settings.theme;
    appUi.dark = theme === AppTheme.NIGHT || (theme === AppTheme.SYSTEM && this.systemDark);
    if (theme === this.theme) {
      return;
    }
    this.theme = theme;
    const mode: ConfigurationConstant.ColorMode = theme === AppTheme.SYSTEM ?
      ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET : theme === AppTheme.NIGHT ?
      ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    try {
      this.context.getApplicationContext().setColorMode(mode);
    } catch (e) {
      console.error('ArkXtok 无法切换外观');
    }
  }

  /** 禁止截屏，并在最近任务里隐藏画面 */
  private applyPrivacy(): void {
    const wanted: boolean = settings.privacyWindow;
    if (this.main !== null && wanted !== this.privacy) {
      this.privacy = wanted;
      this.main.setWindowPrivacyMode(wanted).catch((): void => {
        this.privacy = !wanted;
      });
    }
  }

  private watchWindow(main: window.Window): void {
    main.setWindowLayoutFullScreen(true).catch((): void => {
    });
    this.measure(main);
    main.on('windowSizeChange', (_size: window.Size): void => this.measure(main));
    main.on('avoidAreaChange', (_options: window.AvoidAreaOptions): void => this.measure(main));
  }

  /** 长度从 px 换算成 vp，界面直接使用 */
  private measure(main: window.Window): void {
    try {
      const density: number = display.getDefaultDisplaySync().densityPixels;
      const rect: window.Rect = main.getWindowProperties().windowRect;
      const system: window.AvoidArea = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const cutout: window.AvoidArea = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const indicator: window.AvoidArea = main.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      appUi.windowWidth = rect.width / density;
      appUi.windowHeight = rect.height / density;
      appUi.landscape = rect.width > rect.height;
      appUi.topInset = Math.max(system.topRect.height, cutout.topRect.height) / density;
      appUi.bottomInset = Math.max(system.bottomRect.height, indicator.bottomRect.height, cutout.bottomRect.height) /
        density;
      appUi.leftInset = Math.max(system.leftRect.width, cutout.leftRect.width) / density;
      appUi.rightInset = Math.max(system.rightRect.width, cutout.rightRect.width) / density;
    } catch (e) {
      console.error('ArkXtok 无法读取窗口尺寸');
    }
  }
}
