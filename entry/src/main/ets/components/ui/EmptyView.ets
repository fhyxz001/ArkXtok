import { RISE } from '../motion/Motion';
import { COLOR_FILL, COLOR_INK, COLOR_MUTED, FONT_LABEL, FONT_TITLE } from '../Theme';
import { PrimaryButton } from './Buttons';

/**
 * 空列表、加载失败、未设置等整页状态。
 * 尾随闭包里可以再放次要操作；内容过高时可以滚动，大字号下不会被截断。
 */
@ComponentV2
export struct EmptyView {
  @Param @Require icon: Resource;
  @Param @Require title: string;
  @Param message: string = '';
  @Param actionLabel: string = '';
  @Param busy: boolean = false;
  @BuilderParam extra: () => void = this.noExtra;
  @Event onAction: () => void = () => {
  };

  @Builder
  noExtra() {
  }

  build() {
    Scroll() {
      Column() {
        Column() {
          Image(this.icon)
            .width(34)
            .height(34)
            .fillColor(COLOR_MUTED)
        }
        .width(76)
        .height(76)
        .borderRadius(38)
        .backgroundColor(COLOR_FILL)
        .justifyContent(FlexAlign.Center)

        Text(this.title)
          .fontSize(FONT_TITLE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .textAlign(TextAlign.Center)
          .margin({ top: 18 })
        if (this.message.length > 0) {
          Text(this.message)
            .fontSize(FONT_LABEL)
            .lineHeight(21)
            .fontColor(COLOR_MUTED)
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
        }
        if (this.actionLabel.length > 0) {
          Column() {
            PrimaryButton({
              label: this.actionLabel,
              wide: false,
              busy: this.busy,
              onTap: () => {
                this.onAction();
              }
            })
          }
          .margin({ top: 20 })
        }
        this.extra()
      }
      .width('100%')
      .constraintSize({ minHeight: '100%' })
      .justifyContent(FlexAlign.Center)
      .padding(32)
      .transition(RISE)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
  }
}
