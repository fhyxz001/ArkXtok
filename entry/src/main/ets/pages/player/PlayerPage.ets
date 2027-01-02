import { appNav, PlayerParam } from '../../common/AppNav';
import { AppUi, appUi } from '../../common/AppUi';
import { fitBox } from '../../components/player/logic/PlayerLayout';
import { PlayerSession } from '../../components/player/PlayerSession';
import { playerWindow } from '../../components/player/PlayerWindow';
import { VideoFeed } from '../../components/player/VideoFeed';
import { DUR_FAST, DUR_SHARED, EASE_OUT } from '../../components/motion/Motion';
import { COLOR_WHITE, COLOR_WHITE_82, FONT_LABEL, FONT_SMALL, VIDEO_BG, VIDEO_TEXT_SHADOW } from '../../components/Theme';
import { posterAddress } from '../../components/media/VideoPoster';
import { ToolButton } from '../../components/ui/Buttons';
import { VideoFit } from '../../model/Prefs';
import { pip } from '../../service/Pip';
import { posters } from '../../service/Posters';

/** 系统路由表里 Routes.PLAYER 的入口 */
@Builder
export function PlayerBuilder(_name: string, param: Object) {
  PlayerPage({ param: param as PlayerParam })
}

/** 播放页：从任意列表打开，只依赖 PlayQueue。首条可与列表封面做共享元素过渡 */
@ComponentV2
export struct PlayerPage {
  @Param @Require param: PlayerParam;
  @Local private session: PlayerSession | null = null;
  @Local private shown: boolean = true;
  /** 过渡用的封面盖在画面上，落位后撤掉 */
  @Local private covering: boolean = false;
  @Local private ui: AppUi = appUi;
  private openedKey: string = '';
  private coverUrl: string = '';
  private leaving: boolean = false;
  private coverTimer: number = -1;

  aboutToAppear(): void {
    const session: PlayerSession = new PlayerSession('player', this.param.queue, this.param.startMs);
    this.session = session;
    if (session.current !== null) {
      this.openedKey = session.current.key;
      // 列表里正在显示的那张图优先：本地与 NAS 文件的封面是现截的，视频信息里没有地址。
      const shown: string = posterAddress(session.current.item.video);
      const poster: string = session.current.item.video.poster;
      this.coverUrl = shown.length > 0 || posters.needsFetch(poster) ? shown : poster;
    }
    if (this.param.transitionId.length > 0 && this.coverUrl.length > 0) {
      this.covering = true;
      this.coverTimer = setTimeout(() => {
        this.covering = false;
      }, DUR_SHARED + 60);
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.coverTimer);
    this.session?.dispose();
    playerWindow.restoreBrightness();
    playerWindow.setLandscape(false);
    playerWindow.setBarsHidden(false);
  }

  /** 返回 true 表示已处理，页面留在原地或自行关闭 */
  private handleBack(): boolean {
    const session: PlayerSession | null = this.session;
    if (session !== null && session.stepBack()) {
      return true;
    }
    this.leave();
    return true;
  }

  private leave(): void {
    if (this.leaving) {
      return;
    }
    this.leaving = true;
    const session: PlayerSession | null = this.session;
    const shared: boolean = this.param.transitionId.length > 0 && this.coverUrl.length > 0 &&
      session !== null && session.current !== null && session.current.key === this.openedKey && !appUi.landscape;
    session?.setActive(false);
    if (!shared) {
      appNav.closePlayer(false);
      return;
    }
    // 先让封面盖回画面，下一帧再带动画出栈，封面才能收回到列表里的位置。
    this.covering = true;
    setTimeout(() => {
      appNav.closePlayer(true);
    }, 34);
  }

  private chromeVisible(): boolean {
    return this.session !== null && !appUi.landscape && !pip.active && !this.session.clean && !this.session.scrubbing &&
      !this.session.boosting;
  }

  private coverHeight(): number {
    // 竖屏视频按 9:16 落位，与播放画面的位置一致。
    const ratio: number = this.param.coverRatio > 0 ? this.param.coverRatio : 9 / 16;
    return fitBox(VideoFit.FIT, appUi.windowWidth, appUi.windowHeight, ratio * 1000, 1000).height;
  }

  private coverWidth(): number {
    const ratio: number = this.param.coverRatio > 0 ? this.param.coverRatio : 9 / 16;
    return fitBox(VideoFit.FIT, appUi.windowWidth, appUi.windowHeight, ratio * 1000, 1000).width;
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.session !== null) {
          VideoFeed({
            session: this.session,
            queue: this.param.queue,
            // 应用锁盖住画面时也要停下，不能在锁屏后面继续出声。
            active: this.shown && !this.ui.locked,
            bottomGap: this.ui.bottomInset,
            topGap: 60,
            exitLabel: '返回列表',
            onExit: () => {
              this.leave();
            },
            onEmpty: () => {
              this.leave();
            }
          })
          this.header()
        }
        if (this.covering) {
          Stack({ alignContent: Alignment.Center }) {
            Image(this.coverUrl)
              .width(this.coverWidth())
              .height(this.coverHeight())
              .objectFit(ImageFit.Cover)
              .draggable(false)
              .geometryTransition(this.param.transitionId, { follow: false })
              .transition(TransitionEffect.OPACITY)
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no-hide-descendants')
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .backgroundColor(VIDEO_BG)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onShown(() => {
      this.shown = true;
    })
    .onHidden(() => {
      this.shown = false;
    })
    .onBackPressed(() => this.handleBack())
  }

  @Builder
  header() {
    Row() {
      ToolButton({
        icon: $r('app.media.ic_back'),
        label: '返回',
        tint: COLOR_WHITE,
        onTap: () => {
          this.handleBack();
        }
      })
      Column({ space: 1 }) {
        Text(this.param.queue.title)
          .fontSize(FONT_LABEL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .textShadow(VIDEO_TEXT_SHADOW)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.param.queue.index + 1} / ${this.param.queue.items.length}${this.param.queue.hasMore ? '+' : ''}`)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_WHITE_82)
          .textShadow(VIDEO_TEXT_SHADOW)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    // 右侧留给信息流自己的播放列表按钮，遮罩也由它绘制。
    .padding({ left: 4, right: 60, top: appUi.topInset + 2 })
    .opacity(this.chromeVisible() ? 1 : 0)
    .animation({ duration: DUR_FAST, curve: EASE_OUT })
    .enabled(this.chromeVisible())
    .hitTestBehavior(this.chromeVisible() ? HitTestMode.Transparent : HitTestMode.None)
  }
}
