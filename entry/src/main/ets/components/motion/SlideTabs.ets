import { indicatorAt, tabEmphasis, TabFrame } from '../player/logic/PlayerLayout';
import { COLOR_INK, COLOR_MUTED, COLOR_WHITE, FONT_CHANNEL, FONT_TITLE, TOUCH_SIZE, VIDEO_TEXT_SHADOW } from '../Theme';
import { Haptics } from './Haptics';
import { PRESS_BUTTON, SPRING_SETTLE } from './Motion';

const NO_SHADOW: ShadowOptions = { radius: 0, color: '#00000000', offsetX: 0, offsetY: 0 };

/**
 * 与 Swiper 共享的实时页码，可以是小数。
 * 在 Swiper.onContentDidScroll 里更新 value，页签的指示条就会跟着手指走。
 */
@ObservedV2
export class SlidePosition {
  @Trace value: number = 0;

  constructor(value: number = 0) {
    this.value = value;
  }

  /** 直接转发 onContentDidScroll 的前三个参数 */
  follow(selectedIndex: number, index: number, position: number): void {
    // 每帧会对可见的每一页各回调一次，只取当前页，避免重复计算。
    if (index === selectedIndex) {
      this.value = selectedIndex - position;
    }
  }
}

/**
 * 文字页签。有 Swiper 时传入 slide，指示条与文字大小跟手变化；
 * 没有 Swiper 时只传 active，指示条用弹簧滑到新位置。
 */
@ComponentV2
export struct SlideTabs {
  @Param @Require labels: string[];
  @Param active: number = 0;
  @Param slide: SlidePosition | null = null;
  /** 放在视频画面上：白字加阴影，不随主题变化 */
  @Param onVideo: boolean = false;
  /** 页签较少时居中，较多时可横向滚动 */
  @Param centered: boolean = false;
  @Param barWidth: number = 22;
  @Event onPick: (index: number) => void = () => {
  };
  @Local private frames: TabFrame[] = [];
  private scroller: Scroller = new Scroller();
  private viewWidth: number = 0;
  private measuredLabels: string[] = [];

  aboutToAppear(): void {
    this.measuredLabels = this.labels.slice();
  }

  /** 文字没变的页签不会重新布局，也就不会再次回调尺寸，必须保留它们量好的位置 */
  @Monitor('labels')
  onLabelsChange(): void {
    const before: string[] = this.measuredLabels;
    if (before.length === this.labels.length &&
      before.every((label: string, index: number): boolean => label === this.labels[index])) {
      return;
    }
    this.frames = this.labels.map((label: string, index: number): TabFrame =>
      index < before.length && before[index] === label && index < this.frames.length ? this.frames[index]
        : { x: 0, width: 0 });
    this.measuredLabels = this.labels.slice();
  }

  @Monitor('active')
  onActiveChange(): void {
    this.reveal();
  }

  /** 让选中的页签滚到中间 */
  private reveal(): void {
    if (this.active < 0 || this.active >= this.frames.length || this.viewWidth <= 0) {
      return;
    }
    const frame: TabFrame = this.frames[this.active];
    const target: number = Math.max(0, frame.x + frame.width / 2 - this.viewWidth / 2);
    this.scroller.scrollTo({ xOffset: target, yOffset: 0, animation: { duration: 260, curve: Curve.EaseOut } });
  }

  private shown(): number {
    return this.slide === null ? this.active : this.slide.value;
  }

  private bar(): TabFrame {
    return indicatorAt(this.frames, this.shown(), this.barWidth);
  }

  /** 全部页签都量好宽度之后再显示指示条，避免从左上角飞过来 */
  private measured(): boolean {
    return this.frames.length === this.labels.length &&
      this.frames.every((frame: TabFrame): boolean => frame.width > 0);
  }

  private measure(index: number, area: Area): void {
    const x: number = area.position.x === undefined ? 0 : Number(area.position.x);
    const width: number = Number(area.width);
    const next: TabFrame[] = this.labels.map((_: string, i: number): TabFrame =>
      i < this.frames.length ? this.frames[i] : { x: 0, width: 0 });
    if (index < next.length) {
      next[index] = { x: x, width: width };
      this.frames = next;
    }
  }

  @Builder
  tab(label: string, index: number) {
    Row() {
      Text(label)
        .fontSize(this.onVideo ? FONT_CHANNEL - 1 : FONT_TITLE)
        .fontWeight(index === this.active ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(this.onVideo ? COLOR_WHITE : (index === this.active ? COLOR_INK : COLOR_MUTED))
        .opacity(this.onVideo ? 0.72 + 0.28 * tabEmphasis(index, this.shown()) : 1)
        .scale({
          x: 1 + 0.07 * tabEmphasis(index, this.shown()),
          y: 1 + 0.07 * tabEmphasis(index, this.shown())
        })
        .textShadow(this.onVideo ? VIDEO_TEXT_SHADOW : NO_SHADOW)
        .maxLines(1)
        .maxFontScale(1.3)
    }
    .height(TOUCH_SIZE)
    .padding({ left: 12, right: 12 })
    .justifyContent(FlexAlign.Center)
    .clickEffect(PRESS_BUTTON)
    .onAreaChange((_before: Area, after: Area) => {
      this.measure(index, after);
    })
    .accessibilityGroup(true)
    .accessibilityText(`${label}${index === this.active ? '，已选中' : ''}`)
    .onClick(() => {
      if (index !== this.active) {
        Haptics.tick();
      }
      this.onPick(index);
    })
  }

  build() {
    Scroll(this.scroller) {
      Stack({ alignContent: Alignment.BottomStart }) {
        Row() {
          ForEach(this.labels, (label: string, index: number) => {
            this.tab(label, index)
          }, (label: string, index: number) => `${index}:${label}`)
        }
        if (this.measured()) {
          Row()
            .width(this.bar().width)
            .height(3)
            .borderRadius(1.5)
            .backgroundColor(this.onVideo ? COLOR_WHITE : COLOR_INK)
            .translate({ x: this.bar().x })
            .margin({ bottom: 4 })
            .animation(this.slide === null ? { curve: SPRING_SETTLE } : { duration: 0 })
            .hitTestBehavior(HitTestMode.None)
        }
      }
    }
    .width('100%')
    .height(TOUCH_SIZE)
    .align(this.centered ? Alignment.Center : Alignment.Start)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    .onAreaChange((_before: Area, after: Area) => {
      this.viewWidth = Number(after.width);
    })
  }
}
