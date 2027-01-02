import { audio, AVVolumePanel } from '@kit.AudioKit';
import { appUi } from '../../common/AppUi';
import { copyPlayerPrefs, PlayerPrefs } from '../../model/Prefs';
import { likes } from '../../service/Likes';
import { settings } from '../../service/Settings';
import { Haptics } from '../motion/Haptics';
import { HeartBursts } from '../motion/HeartBurst';
import { FADE_FAST, SPRING_SETTLE } from '../motion/Motion';
import { COLOR_SCRIM_DEEP, COLOR_WHITE, COLOR_WHITE_30, RADIUS_PILL } from '../Theme';
import {
  boostLockProgress,
  DOUBLE_TAP_MS,
  isZoomed,
  levelAt,
  LevelKind,
  levelKind,
  longPressBoosts,
  noZoom,
  panTo,
  PINCH_CLEAN,
  pinchTo,
  settleZoom,
  swipeSeeks,
  swipeSeekTarget,
  TapCounter,
  ZoomState
} from './logic/GestureLogic';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { playerWindow } from './PlayerWindow';

const TAG_SWIPE: string = 'swipe';
const TAG_LEVEL: string = 'level';
const TAG_MOVE: string = 'move';
const TAG_PINCH: string = 'pinch';
const TAG_HOLD: string = 'hold';

/**
 * 铺在画面上的手势层：单击、双击点赞、长按倍速、左右快进、两侧亮度音量、双指缩放。
 * 不归自己处理的滑动会明确拒绝，交还给外层翻页或切换频道。
 */
@ComponentV2
export struct GestureLayer {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  @Param @Require bursts: HeartBursts;
  /** 首页的左右滑动用来切换频道，只留下方一段用来快进 */
  @Param sharesWithChannels: boolean = false;
  /** 长按画面中间 */
  @Event onMenu: () => void = () => {
  };
  /** 手指已向锁定位置滑了多少，0 ~ 1 */
  @Event onLockProgress: (progress: number) => void = (_progress: number) => {
  };
  @Local private level: LevelKind = LevelKind.NONE;
  @Local private levelValue: number = 0;
  @Local private volumeStep: number = 0;
  private boxWidth: number = 0;
  private boxHeight: number = 0;
  private taps: TapCounter = new TapCounter();
  private tapTimer: number = -1;
  private levelStart: number = 0;
  private volumeMax: number = 15;
  private volumeMin: number = 0;
  private swipeStartMs: number = 0;
  private swiping: boolean = false;
  private zoomBase: ZoomState = noZoom();
  private pinchX: number = 0;
  private pinchY: number = 0;
  private downY: number = 0;

  aboutToDisappear(): void {
    clearTimeout(this.tapTimer);
  }

  // —— 单击与双击 ——

  private tap(x: number, y: number): void {
    if (!this.slot.isCurrent()) {
      return;
    }
    clearTimeout(this.tapTimer);
    if (this.session.locked) {
      this.session.controls = !this.session.controls;
      return;
    }
    const ticket: number = this.taps.tap(x, y, Date.now());
    if (ticket === 0) {
      likes.like(this.slot.item.video);
      this.bursts.add(x, y);
      Haptics.pop();
      return;
    }
    this.tapTimer = setTimeout(() => {
      if (this.taps.isSingle(ticket)) {
        this.singleTap();
      }
    }, DOUBLE_TAP_MS);
  }

  private singleTap(): void {
    if (this.session.clean) {
      this.session.clean = false;
    } else if (appUi.landscape) {
      this.session.controls = !this.session.controls;
    } else {
      this.session.togglePlay();
    }
  }

  // —— 长按 ——

  private hold(x: number): void {
    if (!this.slot.isCurrent() || this.boxWidth <= 0) {
      return;
    }
    clearTimeout(this.tapTimer);
    this.taps.reset();
    if (this.slot.isAlbum() || !longPressBoosts(x / this.boxWidth, appUi.landscape)) {
      Haptics.heavy();
      this.onMenu();
    } else if (this.slot.wanted && this.slot.failure.length === 0) {
      Haptics.heavy();
      this.session.beginBoost();
    }
  }

  private endHold(): void {
    if (this.session.boosting) {
      this.session.releaseBoost();
    }
    this.onLockProgress(0);
  }

  private trackHold(y: number): void {
    if (!this.session.boosting || this.session.boostLocked) {
      return;
    }
    const progress: number = boostLockProgress(y - this.downY);
    this.onLockProgress(progress);
    if (progress >= 1) {
      this.session.lockBoost();
      Haptics.heavy();
    }
  }

  // —— 亮度与音量 ——

  private beginLevel(x: number): void {
    const prefs: PlayerPrefs = settings.player;
    this.level = levelKind(x / Math.max(1, this.boxWidth), appUi.landscape, prefs.brightnessGesture,
      prefs.volumeGesture);
    if (this.level === LevelKind.BRIGHTNESS) {
      this.levelStart = playerWindow.currentBrightness();
    } else if (this.level === LevelKind.VOLUME) {
      this.readVolume();
    }
    this.levelValue = this.levelStart;
  }

  private readVolume(): void {
    try {
      const group: audio.AudioVolumeGroupManager =
        audio.getAudioManager().getVolumeManager().getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
      this.volumeMin = group.getMinVolumeSync(audio.AudioVolumeType.MEDIA);
      this.volumeMax = Math.max(this.volumeMin + 1, group.getMaxVolumeSync(audio.AudioVolumeType.MEDIA));
      this.volumeStep = group.getVolumeSync(audio.AudioVolumeType.MEDIA);
      this.levelStart = (this.volumeStep - this.volumeMin) / (this.volumeMax - this.volumeMin);
    } catch (e) {
      this.level = LevelKind.NONE;
    }
  }

  private moveLevel(offsetY: number): void {
    if (this.level === LevelKind.NONE) {
      return;
    }
    const value: number = levelAt(this.levelStart, offsetY, this.boxHeight, settings.player.sensitivity);
    this.levelValue = value;
    if (this.level === LevelKind.BRIGHTNESS) {
      playerWindow.setBrightness(value);
      return;
    }
    const step: number = Math.round(this.volumeMin + value * (this.volumeMax - this.volumeMin));
    if (step !== this.volumeStep) {
      if (step > this.volumeStep && settings.player.muted) {
        // 静音时主动调大音量，说明想听声音。
        const next: PlayerPrefs = copyPlayerPrefs(settings.player);
        next.muted = false;
        settings.updatePlayer(next);
      }
      this.volumeStep = step;
    }
  }

  // —— 左右滑动快进 ——

  private beginSwipe(): void {
    this.swipeStartMs = this.slot.scrubber.state.positionMs;
    this.swiping = this.session.beginScrub(0);
  }

  private moveSwipe(offsetX: number): void {
    if (this.swiping) {
      this.slot.scrubber.dragToMs(swipeSeekTarget(this.swipeStartMs, this.slot.scrubber.state.durationMs, offsetX,
        this.boxWidth, settings.player.sensitivity));
    }
  }

  private endSwipe(commit: boolean): void {
    if (this.swiping) {
      this.swiping = false;
      if (commit) {
        this.session.endScrub();
      } else {
        this.session.cancelScrub();
      }
    }
  }

  // —— 缩放 ——

  private settlePinch(): void {
    const ended: ZoomState = this.session.zoom;
    const entersClean: boolean = ended.zoom < PINCH_CLEAN && !isZoomed(this.zoomBase);
    this.getUIContext().animateTo({ curve: SPRING_SETTLE }, () => {
      this.session.zoom = settleZoom(ended);
    });
    if (entersClean && !appUi.landscape) {
      Haptics.tick();
      this.session.clean = true;
    }
  }

  /** 手势开始前的裁决：返回 REJECT 就轮到外层处理 */
  private judge(tag: string, x: number, y: number): GestureJudgeResult {
    const prefs: PlayerPrefs = settings.player;
    const zoomed: boolean = isZoomed(this.session.zoom);
    let accept: boolean = this.slot.isCurrent() && !this.session.locked;
    if (tag === TAG_MOVE) {
      accept = accept && zoomed;
    } else if (tag === TAG_PINCH) {
      accept = accept && prefs.zoomGesture && !this.slot.isAlbum();
    } else if (tag === TAG_SWIPE) {
      accept = accept && !zoomed && !this.slot.isAlbum() && this.slot.scrubber.usable() &&
        swipeSeeks(y / Math.max(1, this.boxHeight), this.sharesWithChannels, prefs.seekGesture);
    } else if (tag === TAG_LEVEL) {
      accept = accept && !zoomed && levelKind(x / Math.max(1, this.boxWidth), appUi.landscape,
        prefs.brightnessGesture, prefs.volumeGesture) !== LevelKind.NONE;
    }
    return accept ? GestureJudgeResult.CONTINUE : GestureJudgeResult.REJECT;
  }

  build() {
    Stack() {
      if (this.level === LevelKind.BRIGHTNESS) {
        this.brightnessHud()
      }
      if (this.level === LevelKind.VOLUME) {
        // 应用不能直接改系统音量，只能通过系统音量面板；音量提示由系统显示。
        AVVolumePanel({ volumeLevel: this.volumeStep })
          .width(1)
          .height(1)
      }
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Top)
    .accessibilityText(this.slot.wanted ? '暂停' : '播放')
    .onSizeChange((_before: SizeOptions, after: SizeOptions) => {
      this.boxWidth = Number(after.width);
      this.boxHeight = Number(after.height);
    })
    .onTouch((event: TouchEvent) => {
      if (event.touches.length === 0) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.downY = event.touches[0].y;
      } else if (event.type === TouchType.Move) {
        this.trackHold(event.touches[0].y);
      }
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        PinchGesture({ fingers: 2, distance: 4 })
          .tag(TAG_PINCH)
          .onActionStart((event: GestureEvent) => {
            this.zoomBase = this.session.zoom;
            this.pinchX = event.pinchCenterX;
            this.pinchY = event.pinchCenterY;
          })
          .onActionUpdate((event: GestureEvent) => {
            this.session.zoom = pinchTo(this.zoomBase, event.scale, this.pinchX, this.pinchY, event.pinchCenterX,
              event.pinchCenterY, this.boxWidth, this.boxHeight);
          })
          .onActionEnd(() => {
            this.settlePinch();
          })
          .onActionCancel(() => {
            this.settlePinch();
          }),
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
          .tag(TAG_MOVE)
          .onActionStart(() => {
            this.zoomBase = this.session.zoom;
          })
          .onActionUpdate((event: GestureEvent) => {
            this.session.zoom = panTo(this.zoomBase, event.offsetX, event.offsetY, this.boxWidth, this.boxHeight);
          }),
        PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 8 })
          .tag(TAG_SWIPE)
          .onActionStart(() => {
            this.beginSwipe();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.moveSwipe(event.offsetX);
          })
          .onActionEnd(() => {
            this.endSwipe(true);
          })
          .onActionCancel(() => {
            this.endSwipe(false);
          }),
        PanGesture({ fingers: 1, direction: PanDirection.Vertical, distance: 4 })
          .tag(TAG_LEVEL)
          .onActionStart((event: GestureEvent) => {
            if (event.fingerList.length > 0) {
              this.beginLevel(event.fingerList[0].localX);
            }
          })
          .onActionUpdate((event: GestureEvent) => {
            this.moveLevel(event.offsetY);
          })
          .onActionEnd(() => {
            this.level = LevelKind.NONE;
          })
          .onActionCancel(() => {
            this.level = LevelKind.NONE;
          }),
        LongPressGesture({ fingers: 1, repeat: false, duration: 380 })
          .tag(TAG_HOLD)
          .onAction((event: GestureEvent) => {
            if (event.fingerList.length > 0) {
              this.hold(event.fingerList[0].localX);
            }
          })
          .onActionEnd(() => {
            this.endHold();
          })
          .onActionCancel(() => {
            this.endHold();
          }),
        TapGesture({ count: 1 })
          .onAction((event: GestureEvent) => {
            if (event.fingerList.length > 0) {
              this.tap(event.fingerList[0].localX, event.fingerList[0].localY);
            }
          })
      )
    )
    .onGestureJudgeBegin((info: GestureInfo, event: BaseGestureEvent) => {
      const tag: string = info.tag === undefined ? '' : info.tag;
      if (tag.length === 0 || event.fingerList.length === 0) {
        return GestureJudgeResult.CONTINUE;
      }
      return this.judge(tag, event.fingerList[0].localX, event.fingerList[0].localY);
    })
  }

  @Builder
  brightnessHud() {
    Row({ space: 10 }) {
      Image($r('app.media.ic_sun'))
        .width(18)
        .height(18)
        .fillColor(COLOR_WHITE)
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height('100%')
          .backgroundColor(COLOR_WHITE)
          .translate({ x: `${(this.levelValue - 1) * 100}%` })
      }
      .width(110)
      .height(4)
      .borderRadius(2)
      .backgroundColor(COLOR_WHITE_30)
      .clip(true)
    }
    .padding({ left: 16, right: 18, top: 11, bottom: 11 })
    .borderRadius(RADIUS_PILL)
    .backgroundColor(COLOR_SCRIM_DEEP)
    .margin({ top: appUi.topInset + 64 })
    .transition(FADE_FAST)
    .hitTestBehavior(HitTestMode.None)
  }
}
