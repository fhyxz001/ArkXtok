import {
  COLOR_ACCENT,
  COLOR_ACCENT_INK,
  COLOR_FILL,
  COLOR_INK,
  COLOR_ON_ACCENT,
  FONT_BODY,
  FONT_LABEL,
  RADIUS_COVER,
  TOUCH_SIZE
} from '../Theme';
import { PRESS_BUTTON, PRESS_ICON } from '../motion/Motion';

/** 图标按钮，触控区域固定 48vp */
@ComponentV2
export struct ToolButton {
  @Param @Require icon: Resource;
  /** 读屏文字，必须写清楚动作 */
  @Param @Require label: string;
  @Param tint: ResourceColor = COLOR_INK;
  @Param iconSize: number = 24;
  @Param usable: boolean = true;
  /** 大于 0 时右上角显示数字角标 */
  @Param badge: number = 0;
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.icon)
          .width(this.iconSize)
          .height(this.iconSize)
          .fillColor(this.tint)
          .draggable(false)
        if (this.badge > 0) {
          Text(this.badge > 99 ? '99+' : `${this.badge}`)
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_ON_ACCENT)
            .backgroundColor(COLOR_ACCENT)
            .borderRadius(8)
            .padding({ left: 4, right: 4 })
            .constraintSize({ minWidth: 16, minHeight: 16 })
            .textAlign(TextAlign.Center)
            .maxFontScale(1.2)
            .offset({ x: 12, y: -10 })
        }
      }
      .width(TOUCH_SIZE)
      .height(TOUCH_SIZE)
    }
    .width(TOUCH_SIZE)
    .height(TOUCH_SIZE)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .opacity(this.usable ? 1 : 0.32)
    .enabled(this.usable)
    .clickEffect(PRESS_ICON)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 主按钮：品牌红底。busy 时显示转圈并禁止重复点击 */
@ComponentV2
export struct PrimaryButton {
  @Param @Require label: string;
  @Param busy: boolean = false;
  @Param usable: boolean = true;
  /** 危险操作之外不要改颜色 */
  @Param tone: ResourceColor = COLOR_ACCENT;
  /** 为 false 时宽度随文字 */
  @Param wide: boolean = true;
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        if (this.busy) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(COLOR_ON_ACCENT)
        }
        Text(this.label)
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_ON_ACCENT)
          .textAlign(TextAlign.Center)
          .maxLines(2)
      }
      .justifyContent(FlexAlign.Center)
      .padding({ left: 20, right: 20, top: 10, bottom: 10 })
    }
    .constraintSize({ minHeight: TOUCH_SIZE, minWidth: this.wide ? '100%' : 120 })
    .padding(0)
    .borderRadius(RADIUS_COVER)
    .backgroundColor(this.tone)
    .opacity(this.usable ? 1 : 0.4)
    .enabled(this.usable && !this.busy)
    .clickEffect(PRESS_BUTTON)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 次要按钮：灰底 */
@ComponentV2
export struct PlainButton {
  @Param @Require label: string;
  @Param ink: ResourceColor = COLOR_INK;
  @Param fill: ResourceColor = COLOR_FILL;
  @Param usable: boolean = true;
  @Param wide: boolean = true;
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Text(this.label)
        .fontSize(FONT_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.ink)
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .padding({ left: 20, right: 20, top: 10, bottom: 10 })
    }
    .constraintSize({ minHeight: TOUCH_SIZE, minWidth: this.wide ? '100%' : 96 })
    .padding(0)
    .borderRadius(RADIUS_COVER)
    .backgroundColor(this.fill)
    .opacity(this.usable ? 1 : 0.4)
    .enabled(this.usable)
    .clickEffect(PRESS_BUTTON)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 纯文字操作，例如「清空」「全选」 */
@ComponentV2
export struct TextAction {
  @Param @Require label: string;
  @Param ink: ResourceColor = COLOR_ACCENT_INK;
  @Param usable: boolean = true;
  /** 读屏补充说明，默认读 label */
  @Param hint: string = '';
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Text(this.label)
        .fontSize(FONT_LABEL)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.ink)
        .maxLines(1)
        .padding({ left: 12, right: 12 })
    }
    .constraintSize({ minHeight: TOUCH_SIZE, minWidth: TOUCH_SIZE })
    .padding(0)
    .backgroundColor(Color.Transparent)
    .opacity(this.usable ? 1 : 0.36)
    .enabled(this.usable)
    .clickEffect(PRESS_BUTTON)
    .accessibilityText(this.hint.length > 0 ? this.hint : this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}