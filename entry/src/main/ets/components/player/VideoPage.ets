import { appUi } from '../../common/AppUi';
import { VideoFit } from '../../model/Prefs';
import { VideoItem, VideoOrigin, videoTitle } from '../../model/Video';
import { localVideos } from '../../service/LocalVideos';
import { nasFiles } from '../../service/NasFiles';
import { pip } from '../../service/Pip';
import { posters } from '../../service/Posters';
import { settings } from '../../service/Settings';
import { posterAddress } from '../media/VideoPoster';
import { HeartBurstLayer, HeartBursts } from '../motion/HeartBurst';
import { DUR_FAST, EASE_OUT, FADE, PRESS_BUTTON } from '../motion/Motion';
import { COLOR_SCRIM, COLOR_WHITE, COLOR_WHITE_68, COLOR_WHITE_82, FONT_LABEL, FONT_SMALL, VIDEO_BG, VIDEO_PLACEHOLDER } from '../Theme';
import { ActionRail } from './ActionRail';
import { AlbumView } from './AlbumView';
import { CaptionBlock } from './CaptionBlock';
import { GestureLayer } from './GestureLayer';
import { isZoomed } from './logic/GestureLogic';
import { BoxSize, fitBox, showsFullscreenHint } from './logic/PlayerLayout';
import { PlayerPanel } from './PlayerPanel';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { CenterStatus } from './PlayerStatus';
import { SeekBar } from './SeekBar';
import { SurfaceController } from './VideoEngine';

/** 出现时立即盖住画面，首帧到来后淡出 */
const POSTER_LEAVE: TransitionEffect = TransitionEffect.asymmetric(
  TransitionEffect.IDENTITY,
  TransitionEffect.OPACITY.animation({ duration: 160, curve: EASE_OUT })
);

/** 信息流里的一页：画面、封面、手势、信息与操作栏，整页一起跟手滑动 */
@ComponentV2
export struct VideoPage {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  /** 首页的左右滑动用来切换频道 */
  @Param homeFeed: boolean = false;
  /** 内容离底边的距离；首页底部是导航栏，不需要留 */
  @Param bottomGap: number = 0;
  @Param exitLabel: string = '返回';
  @Event onPanel: (panel: PlayerPanel) => void = (_panel: PlayerPanel) => {
  };
  @Event onExit: () => void = () => {
  };
  @Event onFullscreen: () => void = () => {
  };
  @Event onLockProgress: (progress: number) => void = (_progress: number) => {
  };
  @Local private expanded: boolean = false;
  private bursts: HeartBursts = new HeartBursts();
  private controller: SurfaceController = new SurfaceController((surfaceId: string) => {
    this.slot.setSurface(surfaceId);
  }, (surfaceId: string) => {
    this.slot.clearSurface(surfaceId);
  });

  aboutToAppear(): void {
    this.slot.controller = this.controller;
    this.session.plan();
  }

  aboutToDisappear(): void {
    if (this.slot.controller === this.controller) {
      this.slot.controller = null;
    }
    this.session.forget(this.slot);
  }

  /** 划走后收起展开的标题，再回来时是干净的画面 */
  @Monitor('session.current')
  onCurrentChange(): void {
    if (this.session.current !== this.slot) {
      this.expanded = false;
    }
  }

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private fit(): VideoFit {
    return appUi.landscape ? settings.player.landscapeFit : settings.player.portraitFit;
  }

  private videoWidth(): number {
    return this.slot.engine === null ? 0 : this.slot.engine.videoWidth;
  }

  private videoHeight(): number {
    return this.slot.engine === null ? 0 : this.slot.engine.videoHeight;
  }

  private picture(): BoxSize {
    return fitBox(this.fit(), this.session.viewWidth, this.session.viewHeight, this.videoWidth(), this.videoHeight());
  }

  private framed(): boolean {
    return this.slot.engine !== null && this.slot.engine.framed;
  }

  /** 竖屏信息层是否存在；横屏由 LandscapeControls 代替 */
  private chrome(): boolean {
    return !appUi.landscape && !pip.active;
  }

  /** 拖动进度、长按倍速和清屏时淡出 */
  private chromeVisible(): boolean {
    if (this.session.clean) {
      return false;
    }
    return !this.slot.isCurrent() || !(this.session.scrubbing || this.session.boosting ||
      isZoomed(this.session.zoom));
  }

  private zoomed(): boolean {
    return this.slot.isCurrent();
  }

  private fullscreenHint(): boolean {
    return this.chrome() && !this.session.clean && this.framed() && !this.expanded &&
      this.fit() === VideoFit.FIT && !isZoomed(this.session.zoom) &&
      showsFullscreenHint(this.session.viewWidth, this.session.viewHeight, this.videoWidth(), this.videoHeight());
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.slot.isAlbum()) {
        AlbumView({ session: this.session, slot: this.slot, bottomGap: this.bottomGap })
      } else {
        Stack({ alignContent: Alignment.Center }) {
          if (this.session.viewWidth > 0) {
            XComponent({ type: XComponentType.SURFACE, controller: this.controller })
              .width(this.picture().width)
              .height(this.picture().height)
              .backgroundColor(VIDEO_BG)
          }
        }
        .width('100%')
        .height('100%')
        .scale({
          x: this.zoomed() ? this.session.zoom.zoom : 1,
          y: this.zoomed() ? this.session.zoom.zoom : 1
        })
        .translate({
          x: this.zoomed() ? this.session.zoom.offsetX : 0,
          y: this.zoomed() ? this.session.zoom.offsetY : 0
        })
        .hitTestBehavior(HitTestMode.None)

        if (!this.framed()) {
          PosterLayer({ video: this.video(), fit: this.fit() })
            .transition(POSTER_LEAVE)
        }

        GestureLayer({
          session: this.session,
          slot: this.slot,
          bursts: this.bursts,
          sharesWithChannels: this.homeFeed,
          onMenu: () => {
            this.onPanel(PlayerPanel.MORE);
          },
          onLockProgress: (progress: number) => {
            this.onLockProgress(progress);
          }
        })

        if (this.fullscreenHint()) {
          Row() {
            Row({ space: 5 }) {
              Image($r('app.media.ic_fullscreen'))
                .width(14)
                .height(14)
                .fillColor(COLOR_WHITE)
              Text('全屏观看')
                .fontSize(FONT_SMALL)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_WHITE)
            }
            .height(32)
            .padding({ left: 12, right: 14 })
            .borderRadius(16)
            .border({ width: 0.5, color: '#66FFFFFF' })
            .backgroundColor(COLOR_SCRIM)
            .clickEffect(PRESS_BUTTON)
            .accessibilityGroup(true)
            .accessibilityText('横屏全屏观看')
            .onClick(() => {
              this.onFullscreen();
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .position({ x: 0, y: (this.session.viewHeight + this.picture().height) / 2 + 14 })
          .hitTestBehavior(HitTestMode.Transparent)
          .transition(FADE)
        }
      }
      CenterStatus({
        session: this.session,
        slot: this.slot,
        exitLabel: this.exitLabel,
        onExit: () => {
          this.onExit();
        }
      })

      if (this.chrome()) {
        this.portraitChrome()
      }

      HeartBurstLayer({ bursts: this.bursts })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(VIDEO_BG)
    .clip(true)
  }

  @Builder
  portraitChrome() {
    Stack({ alignContent: Alignment.BottomStart }) {
      // 渐变遮罩只在有文字的地方出现，标题展开后随之加高。
      Row()
        .width('100%')
        .height(this.expanded ? Math.min(460, this.session.viewHeight * 0.7) : 230)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0], [this.expanded ? '#8C000000' : '#40000000', 0.45],
            [this.expanded ? '#CC000000' : '#A6000000', 1]]
        })
        .animation({ duration: 220, curve: EASE_OUT })
        .hitTestBehavior(HitTestMode.None)

      Row() {
        CaptionBlock({
          slot: this.slot,
          expanded: this.expanded,
          maxTitleHeight: this.session.viewHeight * 0.42,
          onExpand: (expanded: boolean) => {
            this.expanded = expanded;
          }
        })
          .layoutWeight(1)
          .margin({ left: 14, right: 10, bottom: 26 })
          .hitTestBehavior(HitTestMode.Transparent)
        ActionRail({
          slot: this.slot,
          compact: this.session.viewHeight < 640,
          onPanel: (panel: PlayerPanel) => {
            this.onPanel(panel);
          }
        })
          .margin({ right: 4, bottom: 26 })
          .hitTestBehavior(HitTestMode.Transparent)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .margin({ bottom: this.bottomGap })
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .opacity(this.chromeVisible() ? 1 : 0)
    .animation({ duration: DUR_FAST, curve: EASE_OUT })
    .hitTestBehavior(this.chromeVisible() ? HitTestMode.Transparent : HitTestMode.None)
    .enabled(this.chromeVisible())

    if (!this.slot.isAlbum()) {
      Column() {
        SeekBar({ session: this.session, slot: this.slot })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .padding({ bottom: this.bottomGap })
      .opacity(this.session.clean && !this.session.scrubbing ? 0 : 1)
      .animation({ duration: DUR_FAST, curve: EASE_OUT })
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }
}

/** NAS 文件要读取一段内容才能截封面，晚一点再做，不和起播抢带宽；这段时间内出了首帧就不用截了 */
const NAS_THUMB_DELAY_MS: number = 700;

/** 首帧之前盖在画面上的封面。没有封面时截取一帧，再没有就显示标题 */
@ComponentV2
struct PosterLayer {
  @Param @Require video: VideoItem;
  @Param fit: VideoFit = VideoFit.FIT;
  @Local private thumb: string = '';
  @Local private shown: boolean = false;
  private gone: boolean = false;
  private timer: number = -1;

  aboutToAppear(): void {
    // 列表里已经截过的封面直接用，不再截第二次。
    this.thumb = posterAddress(this.video);
    if (this.thumb.length > 0) {
      return;
    }
    if (this.video.origin === VideoOrigin.NAS_FILE) {
      this.timer = setTimeout(() => {
        this.loadThumb();
      }, NAS_THUMB_DELAY_MS);
    } else {
      this.loadThumb();
    }
  }

  aboutToDisappear(): void {
    this.gone = true;
    clearTimeout(this.timer);
  }

  private address(): string {
    return this.video.poster.length > 0 && !posters.needsFetch(this.video.poster) ? this.video.poster : this.thumb;
  }

  private async loadThumb(): Promise<void> {
    if (this.video.poster.length > 0 && !posters.needsFetch(this.video.poster)) {
      return;
    }
    try {
      let uri: string = '';
      if (this.video.poster.length > 0) {
        // 开了应用代理时 Image 不走代理，由 posters 取到缓存。
        uri = await posters.load(this.video.poster);
      } else if (this.video.origin === VideoOrigin.LOCAL) {
        uri = await localVideos.thumbnail(this.video);
      } else if (this.video.origin === VideoOrigin.NAS_FILE) {
        uri = await nasFiles.thumbnail(this.video);
      }
      if (!this.gone) {
        this.thumb = uri;
      }
    } catch (e) {
      // 截不到帧时保留标题占位。
    }
  }

  private imageFit(): ImageFit {
    if (this.fit === VideoFit.CROP) {
      return ImageFit.Cover;
    }
    return this.fit === VideoFit.STRETCH ? ImageFit.Fill : ImageFit.Contain;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (!this.shown) {
        Column({ space: 10 }) {
          Image($r('app.media.ic_play_line'))
            .width(34)
            .height(34)
            .fillColor(COLOR_WHITE_68)
            .opacity(0.6)
          Text(videoTitle(this.video))
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontColor(COLOR_WHITE_82)
            .textAlign(TextAlign.Center)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '70%' })
        }
      }
      if (this.address().length > 0) {
        Image(this.address())
          .width('100%')
          .height('100%')
          .objectFit(this.imageFit())
          .draggable(false)
          .onComplete(() => {
            this.shown = true;
          })
          .onError(() => {
            this.shown = false;
          })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.shown ? VIDEO_BG : VIDEO_PLACEHOLDER)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
  }
}
