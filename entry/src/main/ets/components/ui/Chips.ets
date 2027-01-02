import { Haptics } from '../motion/Haptics';
import { DUR_FAST, EASE_OUT, PRESS_BUTTON } from '../motion/Motion';
import {
  COLOR_CARD,
  COLOR_FILL,
  COLOR_INK,
  COLOR_INK_INVERSE,
  COLOR_MUTED,
  FONT_LABEL,
  PAGE_GUTTER,
  RADIUS_COVER,
  TOUCH_SIZE
} from '../Theme';

/** 一个可选项。id 在同一组内唯一 */
export interface ChipOption {
  id: string;
  label: string;
}

/** 筛选片：视觉高度约 34vp，触控区域 48vp */
@ComponentV2
export struct Chip {
  @Param @Require label: string;
  @Param active: boolean = false;
  /** 放在卡片或面板上时用更深的底色 */
  @Param raised: boolean = false;
  /** 末尾显示 ×，表示点一下就移除 */
  @Param removable: boolean = false;
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 4 }) {
        Text(this.label)
          .fontSize(FONT_LABEL)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.active ? COLOR_INK_INVERSE : COLOR_MUTED)
          .maxLines(1)
          .maxFontScale(1.5)
          .animation({ duration: DUR_FAST, curve: EASE_OUT })
        if (this.removable) {
          Image($r('app.media.ic_close'))
            .width(10)
            .height(10)
            .fillColor(this.active ? COLOR_INK_INVERSE : COLOR_MUTED)
        }
      }
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(RADIUS_COVER)
      .backgroundColor(this.active ? COLOR_INK : (this.raised ? COLOR_FILL : COLOR_CARD))
      .animation({ duration: DUR_FAST, curve: EASE_OUT })
    }
    .constraintSize({ minHeight: TOUCH_SIZE })
    .padding(0)
    .backgroundColor(Color.Transparent)
    .clickEffect(PRESS_BUTTON)
    .accessibilityText(this.removable ? `移除筛选 ${this.label}` : `${this.label}${this.active ? '，已选中' : ''}`)
    .onClick(() => {
      if (!this.active || this.removable) {
        Haptics.tick();
      }
      this.onTap();
    })
  }
}

/** 横向滚动的单选筛选片，选中项自动滚到可见位置 */
@ComponentV2
export struct ChipStrip {
  @Param @Require options: ChipOption[];
  @Param activeId: string = '';
  @Event onPick: (id: string) => void = () => {
  };
  private scroller: ListScroller = new ListScroller();

  @Monitor('activeId')
  onActiveChange(): void {
    this.reveal(true);
  }

  private reveal(smooth: boolean): void {
    const index: number = this.options.findIndex((option: ChipOption): boolean => option.id === this.activeId);
    if (index >= 0) {
      this.scroller.scrollToIndex(index, smooth, ScrollAlign.CENTER);
    }
  }

  build() {
    List({ space: 6, scroller: this.scroller }) {
      ForEach(this.options, (option: ChipOption) => {
        ListItem() {
          Chip({
            label: option.label,
            active: option.id === this.activeId,
            onTap: () => {
              this.onPick(option.id);
            }
          })
        }
      }, (option: ChipOption) => `${option.id}:${option.label}`)
    }
    .listDirection(Axis.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    .contentStartOffset(PAGE_GUTTER)
    .contentEndOffset(PAGE_GUTTER)
    .width('100%')
    .height(TOUCH_SIZE)
    .onAppear(() => {
      this.reveal(false);
    })
  }
}

/** 自动换行的筛选片组，用在面板里 */
@ComponentV2
export struct ChipGroup {
  @Param title: string = '';
  @Param @Require options: ChipOption[];
  @Param activeIds: string[] = [];
  @Event onPick: (id: string) => void = () => {
  };

  build() {
    Column() {
      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_MUTED)
          .width('100%')
          .margin({ top: 12 })
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.options, (option: ChipOption) => {
          Row() {
            Chip({
              label: option.label,
              raised: true,
              active: this.activeIds.includes(option.id),
              onTap: () => {
                this.onPick(option.id);
              }
            })
          }
          .margin({ right: 8 })
        }, (option: ChipOption) => option.id)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}