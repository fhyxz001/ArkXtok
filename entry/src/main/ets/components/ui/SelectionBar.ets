import { appUi } from '../../common/AppUi';
import { PRESS_ICON, SLIDE_BOTTOM } from '../motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_BORDER,
  COLOR_INK,
  COLOR_TAB_BAR,
  FONT_BODY,
  FONT_TINY,
  TOUCH_SIZE
} from '../Theme';
import { TextAction, ToolButton } from './Buttons';

/** 操作栏高度，不含系统导航条；列表底部要留出这么多 */
export const SELECTION_BAR_HEIGHT: number = 104;

/** 操作栏里的一个动作：图标在上、短文字在下，几个动作平分宽度 */
@ComponentV2
export struct BarAction {
  @Param @Require icon: Resource;
  @Param @Require label: string;
  /** 主要动作用强调色 */
  @Param strong: boolean = false;
  @Param usable: boolean = true;
  @Param busy: boolean = false;
  @Event onTap: () => void = () => {
  };

  build() {
    Column({ space: 3 }) {
      if (this.busy) {
        LoadingProgress()
          .width(22)
          .height(22)
          .color(COLOR_ACCENT_INK)
      } else {
        Image(this.icon)
          .width(22)
          .height(22)
          .fillColor(this.strong ? COLOR_ACCENT_INK : COLOR_INK)
      }
      Text(this.label)
        .fontSize(FONT_TINY)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.strong ? COLOR_ACCENT_INK : COLOR_INK)
        .maxLines(1)
        .maxFontScale(1.5)
    }
    .width('100%')
    .constraintSize({ minHeight: TOUCH_SIZE })
    .justifyContent(FlexAlign.Center)
    .opacity(this.usable || this.busy ? 1 : 0.36)
    .enabled(this.usable)
    .clickEffect(PRESS_ICON)
    .accessibilityGroup(true)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * 多选操作栏，出现时替换底部导航。尾随闭包里放 BarAction，每个都要包一层
 * Column() {}.layoutWeight(1)，这样动作数量不同也能平分。
 */
@ComponentV2
export struct SelectionBar {
  @Param count: number = 0;
  @Param allChosen: boolean = false;
  @BuilderParam actions: () => void = this.noActions;
  @Event onClose: () => void = () => {
  };
  @Event onToggleAll: () => void = () => {
  };

  @Builder
  noActions() {
  }

  build() {
    Column() {
      Row() {
        ToolButton({
          icon: $r('app.media.ic_close'),
          label: '退出多选',
          iconSize: 18,
          onTap: () => {
            this.onClose();
          }
        })
        Text(this.count > 0 ? `已选 ${this.count}` : '点按选择')
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .layoutWeight(1)
        TextAction({
          label: this.allChosen ? '取消全选' : '全选',
          onTap: () => {
            this.onToggleAll();
          }
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      Row() {
        this.actions()
      }
      .width('100%')
      .padding({ left: 8, right: 8, bottom: 6 })
    }
    .width('100%')
    .padding({ bottom: appUi.bottomInset })
    .backgroundColor(COLOR_TAB_BAR)
    .border({ width: { top: 0.5 }, color: COLOR_BORDER })
    .transition(SLIDE_BOTTOM)
  }
}
