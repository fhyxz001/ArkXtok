import { appUi } from '../../common/AppUi';
import { formatPosition } from '../../common/Format';
import { copyPlayerPrefs, PlayerPrefs } from '../../model/Prefs';
import { VideoItem, videoTitle } from '../../model/Video';
import { likes } from '../../service/Likes';
import { settings } from '../../service/Settings';
import { Haptics } from '../motion/Haptics';
import { LikeIcon } from '../motion/LikeButton';
import { DUR_NORMAL, EASE_OUT, FADE_FAST, PRESS_BUTTON, PRESS_ICON } from '../motion/Motion';
import { COLOR_SCRIM_DEEP, COLOR_WHITE, FONT_LABEL, FONT_SMALL, FONT_TITLE, TOUCH_SIZE } from '../Theme';
import { ToolButton } from '../ui/Buttons';
import { SeekPhase, shownMs } from './logic/SeekBarModel';
import { PlayerPanel } from './PlayerPanel';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { rateLabel } from './PlayerStatus';
import { SeekBar } from './SeekBar';

const HIDE_AFTER_MS: number = 3600;

/** 横屏控制栏：单击画面显示或隐藏，播放中几秒后自动收起；锁定后只留一个解锁按钮 */
@ComponentV2
export struct LandscapeControls {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  @Event onPanel: (panel: PlayerPanel) => void = (_panel: PlayerPanel) => {
  };
  @Event onExit: () => void = () => {
  };
  private timer: number = -1;

  aboutToAppear(): void {
    this.session.controls = true;
    this.scheduleHide();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
    this.session.controls = true;
  }

  @Monitor('session.controls', 'session.scrubbing', 'session.locked', 'slot.wanted')
  onActivity(): void {
    this.scheduleHide();
  }

  private scheduleHide(): void {
    clearTimeout(this.timer);
    if (!this.session.controls || this.session.scrubbing || (!this.slot.wanted && !this.session.locked)) {
      return;
    }
    this.timer = setTimeout(() => {
      this.session.controls = false;
    }, HIDE_AFTER_MS);
  }

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private toggleMuted(): void {
    const next: PlayerPrefs = copyPlayerPrefs(settings.player);
    next.muted = !next.muted;
    settings.updatePlayer(next);
    Haptics.tick();
    this.scheduleHide();
  }

  private setLocked(locked: boolean): void {
    Haptics.heavy();
    this.session.endBoost();
    this.session.locked = locked;
    this.session.controls = true;
  }

  private open(panel: PlayerPanel): void {
    this.scheduleHide();
    this.onPanel(panel);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.session.controls && !this.session.clean && !this.session.locked) {
        Column() {
          this.topBar()
          Blank()
          this.bottomBar()
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(FADE_FAST)
      }
      if (this.session.controls && !this.session.clean) {
        Row() {
          Button({ type: ButtonType.Circle, stateEffect: false }) {
            Image(this.session.locked ? $r('app.media.ic_lock') : $r('app.media.ic_lock_open'))
              .width(22)
              .height(22)
              .fillColor(COLOR_WHITE)
          }
          .width(TOUCH_SIZE)
          .height(TOUCH_SIZE)
          .backgroundColor(COLOR_SCRIM_DEEP)
          .clickEffect(PRESS_ICON)
          .accessibilityText(this.session.locked ? '解除锁定' : '锁定播放操作')
          .onClick(() => {
            this.setLocked(!this.session.locked);
          })
        }
        .width('100%')
        .padding({ left: appUi.leftInset + 18 })
        .justifyContent(FlexAlign.Start)
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(FADE_FAST)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  topBar() {
    Row() {
      ToolButton({
        icon: $r('app.media.ic_back'),
        label: '退出横屏',
        tint: COLOR_WHITE,
        onTap: () => {
          this.onExit();
        }
      })
      Text(videoTitle(this.video()))
        .fontSize(FONT_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_WHITE)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .margin({ left: 2, right: 12 })
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Text(rateLabel(settings.player.playbackRate))
          .fontSize(FONT_LABEL)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
      }
      .constraintSize({ minWidth: TOUCH_SIZE, minHeight: TOUCH_SIZE })
      .backgroundColor(Color.Transparent)
      .padding({ left: 6, right: 6 })
      .clickEffect(PRESS_BUTTON)
      .accessibilityText(`播放速度，当前 ${rateLabel(settings.player.playbackRate)}`)
      .onClick(() => {
        this.open(PlayerPanel.SPEED);
      })
      ToolButton({
        icon: settings.player.muted ? $r('app.media.ic_muted') : $r('app.media.ic_sound'),
        label: settings.player.muted ? '取消静音' : '静音',
        tint: COLOR_WHITE,
        onTap: () => {
          this.toggleMuted();
        }
      })
      ToolButton({
        icon: $r('app.media.ic_playlist'),
        label: '播放列表',
        tint: COLOR_WHITE,
        onTap: () => {
          this.open(PlayerPanel.QUEUE);
        }
      })
      ToolButton({
        icon: $r('app.media.ic_more'),
        label: '更多操作',
        tint: COLOR_WHITE,
        onTap: () => {
          this.open(PlayerPanel.MORE);
        }
      })
    }
    .width('100%')
    .padding({ left: appUi.leftInset + 10, right: appUi.rightInset + 10, top: 6, bottom: 22 })
    .linearGradient({ direction: GradientDirection.Bottom, colors: [['#B3000000', 0], ['#00000000', 1]] })
    .opacity(this.session.scrubbing ? 0 : 1)
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
  }

  @Builder
  bottomBar() {
    Column() {
      Row({ space: 12 }) {
        Text(formatPosition(shownMs(this.slot.scrubber.state)))
          .fontSize(this.slot.scrubber.state.phase === SeekPhase.DRAGGING ? FONT_TITLE : FONT_SMALL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .textAlign(TextAlign.End)
          .constraintSize({ minWidth: 44 })
        Column() {
          SeekBar({ session: this.session, slot: this.slot, bigTime: false })
        }
        .layoutWeight(1)
        Text(formatPosition(this.slot.scrubber.state.durationMs))
          .fontSize(FONT_SMALL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .constraintSize({ minWidth: 44 })
      }
      .width('100%')
      .padding({ left: 10, right: 10 })

      Row({ space: 4 }) {
        ToolButton({
          icon: $r('app.media.ic_prev'),
          label: '上一个',
          tint: COLOR_WHITE,
          usable: this.session.hasPrevious(),
          onTap: () => {
            this.session.previous();
          }
        })
        ToolButton({
          icon: this.slot.wanted && !this.slot.finished ? $r('app.media.ic_pause_fill') : $r('app.media.ic_play_fill'),
          label: this.slot.wanted && !this.slot.finished ? '暂停' : '播放',
          tint: COLOR_WHITE,
          iconSize: 28,
          onTap: () => {
            this.session.togglePlay();
          }
        })
        ToolButton({
          icon: $r('app.media.ic_next'),
          label: '下一个',
          tint: COLOR_WHITE,
          usable: this.session.hasNext(),
          onTap: () => {
            this.session.next();
          }
        })
        Blank()
        Row() {
          LikeIcon({ liked: likes.isLiked(this.video()), iconSize: 24 })
        }
        .width(TOUCH_SIZE)
        .height(TOUCH_SIZE)
        .justifyContent(FlexAlign.Center)
        .clickEffect(PRESS_ICON)
        .accessibilityText(likes.isLiked(this.video()) ? '取消喜欢' : '喜欢')
        .onClick(() => {
          Haptics.pop();
          likes.toggle(this.video());
          this.scheduleHide();
        })
        ToolButton({
          icon: $r('app.media.ic_fullscreen_exit'),
          label: '退出横屏',
          tint: COLOR_WHITE,
          onTap: () => {
            this.onExit();
          }
        })
      }
      .width('100%')
      .opacity(this.session.scrubbing ? 0 : 1)
      .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    }
    .width('100%')
    .padding({
      left: appUi.leftInset + 14,
      right: appUi.rightInset + 14,
      top: 26,
      bottom: Math.max(6, appUi.bottomInset)
    })
    .linearGradient({ direction: GradientDirection.Bottom, colors: [['#00000000', 0], ['#CC000000', 1]] })
  }
}
