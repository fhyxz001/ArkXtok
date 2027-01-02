import { AppNav, appNav, MainTab, NAVIGATION_ID, Routes } from '../common/AppNav';
import { AppUi, appUi } from '../common/AppUi';
import { notices } from '../common/Notices';
import { MainTabBar } from '../components/MainTabBar';
import { DUR_SHARED, EASE_OUT, FADE, SLIDE_BOTTOM } from '../components/motion/Motion';
import { NoticeHost } from '../components/motion/NoticeHost';
import { PairPrompt } from '../components/nas/PairPrompt';
import { playerWindow } from '../components/player/PlayerWindow';
import { COLOR_BG, COLOR_INK, COLOR_MUTED, FONT_LABEL, FONT_TITLE_LARGE, TAB_BAR_HEIGHT } from '../components/Theme';
import { backGuard } from '../components/ui/BackGuard';
import { PrimaryButton } from '../components/ui/Buttons';
import { appLock } from '../service/AppLock';
import { feeds } from '../service/Feeds';
import { pip } from '../service/Pip';
import { DiscoverTab } from './discover/DiscoverTab';
import { DownloadTab } from './download/DownloadTab';
import { FeedPage } from './FeedPage';
import { LocalTab } from './local/LocalTab';
import { MeTab } from './me/MeTab';

/** 切换页签时淡入，旧页签立即让位，不会出现两层内容叠在一起 */
const TAB_FADE: TransitionEffect = TransitionEffect.asymmetric(
  TransitionEffect.OPACITY.animation({ duration: 160, curve: EASE_OUT }),
  TransitionEffect.IDENTITY
);
const EXIT_CONFIRM_MS: number = 2000;

/** 应用唯一的入口页：五个页签、二级页面容器、底部导航，以及全局提示与应用锁遮罩 */
@Entry
@ComponentV2
struct Index {
  @Local private nav: AppNav = appNav;
  @Local private ui: AppUi = appUi;
  /** 打开过的页签才创建，之后一直保留滚动位置与播放状态 */
  @Local private visited: MainTab[] = [MainTab.HOME];
  /** 最上层的二级页面名称；空字符串表示在主页 */
  @Local private topPage: string = '';
  private exitAskedAt: number = 0;

  aboutToAppear(): void {
    appNav.animate = (action: () => void): void => {
      this.getUIContext().animateTo({ duration: DUR_SHARED, curve: EASE_OUT }, action);
    };
    appNav.stack.setInterception({
      // 转场一开始就切换：新页面出现时首页立即静音，不会有两个声音。
      willShow: (_from: NavDestinationContext | NavBar, to: NavDestinationContext | NavBar) => {
        this.followPage(to);
      },
      didShow: (_from: NavDestinationContext | NavBar, to: NavDestinationContext | NavBar) => {
        this.followPage(to);
      }
    });
    this.syncStatusBar();
  }

  private followPage(to: NavDestinationContext | NavBar): void {
    this.topPage = typeof to === 'string' ? '' : (to as NavDestinationContext).pathInfo.name;
  }

  onBackPress(): boolean {
    if (backGuard.handle()) {
      return true;
    }
    if (appNav.tab !== MainTab.HOME) {
      appNav.switchTab(MainTab.HOME);
      return true;
    }
    const now: number = Date.now();
    if (now - this.exitAskedAt > EXIT_CONFIRM_MS) {
      this.exitAskedAt = now;
      notices.show('再滑一次退出');
      return true;
    }
    return false;
  }

  @Monitor('nav.tab')
  onTabChange(): void {
    if (!this.visited.includes(appNav.tab)) {
      this.visited.push(appNav.tab);
    }
    this.syncStatusBar();
  }

  @Monitor('topPage', 'ui.dark')
  onPageChange(): void {
    this.syncStatusBar();
  }

  /** 视频画面与深色主题用白色状态栏文字，浅色页面用深色文字 */
  private syncStatusBar(): void {
    const onVideo: boolean = this.topPage === Routes.PLAYER || (this.topPage.length === 0 && appNav.tab === MainTab.HOME);
    playerWindow.setLightBar(onVideo || appUi.dark);
  }

  private isShown(tab: MainTab): boolean {
    return this.nav.tab === tab;
  }

  private isActive(tab: MainTab): boolean {
    return this.nav.tab === tab && this.topPage.length === 0 && !this.ui.locked;
  }

  private barVisible(): boolean {
    return !this.nav.tabBarHidden && !(this.nav.immersive && this.nav.tab === MainTab.HOME);
  }

  private reselect(tab: MainTab): void {
    if (tab === MainTab.HOME) {
      feeds.home.refresh().catch(() => {
      });
    }
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Navigation(this.nav.stack) {
        Stack({ alignContent: Alignment.BottomStart }) {
          Column() {
            FeedPage({ active: this.isActive(MainTab.HOME) })
          }
          .width('100%')
          .height('100%')
          .padding({ bottom: this.barVisible() ? TAB_BAR_HEIGHT + this.ui.bottomInset : 0 })
          .visibility(this.isShown(MainTab.HOME) ? Visibility.Visible : Visibility.Hidden)
          .transition(TAB_FADE)

          if (this.visited.includes(MainTab.DISCOVER)) {
            Column() {
              DiscoverTab({ active: this.isActive(MainTab.DISCOVER) })
            }
            .width('100%')
            .height('100%')
            .visibility(this.isShown(MainTab.DISCOVER) ? Visibility.Visible : Visibility.Hidden)
            .transition(TAB_FADE)
          }
          if (this.visited.includes(MainTab.DOWNLOADS)) {
            Column() {
              DownloadTab({ active: this.isActive(MainTab.DOWNLOADS) })
            }
            .width('100%')
            .height('100%')
            .visibility(this.isShown(MainTab.DOWNLOADS) ? Visibility.Visible : Visibility.Hidden)
            .transition(TAB_FADE)
          }
          if (this.visited.includes(MainTab.LOCAL)) {
            Column() {
              LocalTab({ active: this.isActive(MainTab.LOCAL) })
            }
            .width('100%')
            .height('100%')
            .visibility(this.isShown(MainTab.LOCAL) ? Visibility.Visible : Visibility.Hidden)
            .transition(TAB_FADE)
          }
          if (this.visited.includes(MainTab.ME)) {
            Column() {
              MeTab({ active: this.isActive(MainTab.ME) })
            }
            .width('100%')
            .height('100%')
            .visibility(this.isShown(MainTab.ME) ? Visibility.Visible : Visibility.Hidden)
            .transition(TAB_FADE)
          }

          if (this.barVisible()) {
            MainTabBar({
              onReselect: (tab: MainTab) => {
                this.reselect(tab);
              }
            })
              .transition(SLIDE_BOTTOM)
          }
        }
        .width('100%')
        .height('100%')
        .backgroundColor(COLOR_BG)
      }
      // 画中画从小窗恢复时，系统靠这个标识找回页面。
      .id(NAVIGATION_ID)
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .hideToolBar(true)
      .hideBackButton(true)
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      if (!pip.active) {
        PairPrompt()
        NoticeHost({ aboveTabBar: this.topPage.length === 0 && this.barVisible() })
      }
      if (this.ui.locked) {
        LockScreen()
          .transition(FADE)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }
}

/** 应用锁遮罩：完全盖住内容，出现时自动拉起系统验证 */
@ComponentV2
struct LockScreen {
  aboutToAppear(): void {
    this.unlock();
  }

  private unlock(): void {
    appLock.unlock().catch(() => {
      // 失败原因显示在 appLock.error。
    });
  }

  build() {
    Column({ space: 14 }) {
      Image($r('app.media.ic_lock'))
        .width(44)
        .height(44)
        .fillColor(COLOR_INK)
      Text('ArkXtok 已锁定')
        .fontSize(FONT_TITLE_LARGE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
      Text(appLock.error.length > 0 ? appLock.error : '验证身份后继续使用')
        .fontSize(FONT_LABEL)
        .lineHeight(20)
        .fontColor(COLOR_MUTED)
        .textAlign(TextAlign.Center)
      PrimaryButton({
        label: '解锁',
        wide: false,
        busy: appLock.authenticating,
        onTap: () => {
          this.unlock();
        }
      })
    }
    .width('100%')
    .height('100%')
    .padding(40)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(COLOR_BG)
    // 遮罩必须拦住所有触摸，不能点到下面的内容。
    .hitTestBehavior(HitTestMode.Block)
    .onClick(() => {
    })
  }
}
