import { accessibility } from '@kit.AccessibilityKit';
import { formatPosition } from '../../common/Format';
import { DUR_FAST, DUR_NORMAL, EASE_OUT, FADE_FAST, SPRING_POP } from '../motion/Motion';
import { COLOR_WHITE, COLOR_WHITE_30, COLOR_WHITE_68, VIDEO_TEXT_SHADOW } from '../Theme';
import { bufferedFraction, SeekPhase, shownFraction, shownMs, spokenProgress } from './logic/SeekBarModel';
import { WaitHint } from './logic/PlayerLayout';
import { PlayerSession, PlayerSlot } from './PlayerSession';

const LINE: number = 2;
const LINE_TOUCHED: number = 5;
const THUMB: number = 14;
/** 触摸区域比看到的细线高得多，拇指不用瞄准 */
const HOT_ZONE: number = 34;
/** 松手后圆点停留多久再收回 */
const COLLAPSE_MS: number = 700;

/**
 * 抖音式进度条：平时是贴底的细线，按住变粗并出现圆点，拖动时显示大号时间。
 * 相对拖动，手指按在哪里都从当前位置开始；缓冲时细线变成从中间向两侧扩散的光带。
 */
@ComponentV2
export struct SeekBar {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  /** 竖屏显示大号时间；横屏由两侧的时间文字代替 */
  @Param bigTime: boolean = true;
  @Param sideGap: number = 0;
  @Local private touched: boolean = false;
  /** 读屏开启时换成系统滑动条，支持标准的调节手势 */
  @Local private screenReader: boolean = false;
  private trackWidth: number = 0;
  private collapseTimer: number = -1;
  private readonly onGuide: (open: boolean) => void = (open: boolean) => {
    this.screenReader = open;
  };

  aboutToAppear(): void {
    try {
      this.screenReader = accessibility.isOpenTouchGuideSync();
      accessibility.on('touchGuideStateChange', this.onGuide);
    } catch (e) {
      this.screenReader = false;
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.collapseTimer);
    try {
      accessibility.off('touchGuideStateChange', this.onGuide);
    } catch (e) {
      // 没有注册成功就不需要注销。
    }
  }

  private dragging(): boolean {
    return this.slot.scrubber.state.phase === SeekPhase.DRAGGING;
  }

  private expanded(): boolean {
    return this.touched || this.dragging();
  }

  private waiting(): boolean {
    return !this.expanded() && (this.slot.wait === WaitHint.STARTING || this.slot.wait === WaitHint.BUFFERING ||
      this.slot.wait === WaitHint.STARTING_SLOW || this.slot.wait === WaitHint.BUFFERING_SLOW);
  }

  private fraction(): number {
    return shownFraction(this.slot.scrubber.state);
  }

  private press(): void {
    clearTimeout(this.collapseTimer);
    if (this.slot.scrubber.usable()) {
      this.touched = true;
    }
  }

  private collapse(): void {
    clearTimeout(this.collapseTimer);
    this.collapseTimer = setTimeout(() => {
      this.touched = false;
    }, COLLAPSE_MS);
  }

  /** 点按轨道直接跳到对应位置 */
  private tapAt(x: number): void {
    if (this.trackWidth > 0) {
      const ratio: number = Math.min(1, Math.max(0, (x - this.sideGap) / this.trackWidth));
      this.session.jump(ratio * this.slot.scrubber.state.durationMs);
    }
  }

  build() {
    Column() {
      if (this.bigTime && this.dragging()) {
        Row() {
          Text(formatPosition(shownMs(this.slot.scrubber.state)))
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_WHITE)
            .textShadow(VIDEO_TEXT_SHADOW)
          Text(' / ')
            .fontSize(24)
            .fontColor(COLOR_WHITE_68)
            .textShadow(VIDEO_TEXT_SHADOW)
          Text(formatPosition(this.slot.scrubber.state.durationMs))
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_WHITE_68)
            .textShadow(VIDEO_TEXT_SHADOW)
        }
        .margin({ bottom: 26 })
        .transition(FADE_FAST)
      }
      if (this.screenReader) {
        Slider({
          value: this.fraction() * 100,
          min: 0,
          max: 100,
          step: 5,
          style: SliderStyle.OutSet
        })
          .width('100%')
          .height(HOT_ZONE)
          .trackColor(COLOR_WHITE_30)
          .selectedColor(COLOR_WHITE)
          .blockColor(COLOR_WHITE)
          .enabled(this.slot.scrubber.usable())
          .accessibilityText(`播放进度，${spokenProgress(this.slot.scrubber.state)}`)
          .onChange((value: number, mode: SliderChangeMode) => {
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              this.session.jump(value / 100 * this.slot.scrubber.state.durationMs);
            }
          })
      } else {
        this.track()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  track() {
    Stack({ alignContent: this.bigTime ? Alignment.BottomStart : Alignment.Start }) {
      if (this.waiting()) {
        LoadingLine()
          .width('100%')
          .height(LINE)
      } else {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height('100%')
            .backgroundColor('#33FFFFFF')
            .translate({ x: `${(bufferedFraction(this.slot.scrubber.state) - 1) * 100}%` })
          Row()
            .width('100%')
            .height('100%')
            .backgroundColor(this.expanded() ? COLOR_WHITE : '#CCFFFFFF')
            .borderRadius(LINE_TOUCHED / 2)
            .translate({ x: `${(this.fraction() - 1) * 100}%` })
            .animation({ duration: this.slot.scrubber.glide, curve: Curve.Linear })
        }
        .width('100%')
        .height(this.expanded() ? LINE_TOUCHED : LINE)
        .borderRadius(LINE_TOUCHED / 2)
        .backgroundColor(this.expanded() ? COLOR_WHITE_30 : '#29FFFFFF')
        .clip(true)
        .animation({ duration: DUR_NORMAL, curve: EASE_OUT })

        Row()
          .width(THUMB)
          .height(THUMB)
          .borderRadius(THUMB / 2)
          .backgroundColor(COLOR_WHITE)
          .shadow({ radius: 16, color: '#66000000' })
          .translate({
            x: Math.max(0, this.fraction() * this.trackWidth - THUMB / 2),
            y: this.bigTime ? (THUMB - LINE_TOUCHED) / 2 : 0
          })
          .animation({ duration: this.slot.scrubber.glide, curve: Curve.Linear })
          .scale({ x: this.expanded() ? 1 : 0.2, y: this.expanded() ? 1 : 0.2 })
          .opacity(this.expanded() ? 1 : 0)
          .animation({ curve: SPRING_POP })
      }
    }
    .width('100%')
    .height(HOT_ZONE)
    .padding({ left: this.sideGap, right: this.sideGap, bottom: this.bigTime ? (THUMB - LINE_TOUCHED) / 2 : 0 })
    .clip(false)
    .enabled(this.slot.scrubber.usable())
    .accessibilityText(`播放进度，${spokenProgress(this.slot.scrubber.state)}`)
    .onAreaChange((_before: Area, after: Area) => {
      this.trackWidth = Math.max(0, Number(after.width) - this.sideGap * 2);
    })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.press();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.collapse();
      }
    })
    .gesture(
      GestureGroup(GestureMode.Exclusive,
        PanGesture({ direction: PanDirection.Horizontal, distance: 3 })
          .onActionStart((event: GestureEvent) => {
            this.session.beginScrub(event.offsetX);
          })
          .onActionUpdate((event: GestureEvent) => {
            this.slot.scrubber.drag(event.offsetX, this.trackWidth);
          })
          .onActionEnd(() => {
            this.session.endScrub();
            this.collapse();
          })
          .onActionCancel(() => {
            this.session.cancelScrub();
            this.collapse();
          }),
        TapGesture({ count: 1 })
          .onAction((event: GestureEvent) => {
            if (event.fingerList.length > 0) {
              this.tapAt(event.fingerList[0].localX);
            }
          })
      )
    )
  }
}

/** 缓冲光带：从中间向两侧扩散并淡出，循环往复 */
@ComponentV2
struct LoadingLine {
  @Local private spread: boolean = false;

  build() {
    Row()
      .width('100%')
      .height('100%')
      .borderRadius(1)
      .backgroundColor(COLOR_WHITE)
      .scale({ x: this.spread ? 1 : 0.06 })
      .opacity(this.spread ? 0.1 : 0.9)
      .animation({ duration: DUR_FAST * 5, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Normal })
      .onAppear(() => {
        this.spread = true;
      })
  }
}
