import { COLOR_BG, COLOR_HEART, COLOR_MUTED, COLOR_WHITE } from './Theme';

/** 加载中 / 失败 / 空 / 无插件等状态页：圆形浅底符号 + 标题 + 说明 + 主按钮 */
@Component
export struct StateView {
  @Prop symbol: string = '◎';
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop actionLabel: string = '';
  onAction: () => void = () => {
  };

  build() {
    Column() {
      Text(this.symbol)
        .fontSize(32)
        .fontColor(COLOR_MUTED)
        .width(76)
        .height(76)
        .textAlign(TextAlign.Center)
        .backgroundColor('#17FFFFFF')
        .borderRadius(38)
        .lineHeight(76)
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_WHITE)
        .textAlign(TextAlign.Center)
        .margin({ top: 18 })
      if (this.message.length > 0) {
        Text(this.message)
          .fontSize(14)
          .lineHeight(21)
          .fontColor(COLOR_MUTED)
          .textAlign(TextAlign.Center)
          .padding({ left: 40, right: 40 })
          .margin({ top: 6 })
      }
      if (this.actionLabel.length > 0) {
        Button(this.actionLabel)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(COLOR_HEART)
          .fontColor('#000000')
          .borderRadius(20)
          .padding({ left: 26, right: 26, top: 10, bottom: 10 })
          .margin({ top: 16 })
          .onClick(() => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(COLOR_BG)
  }
}
