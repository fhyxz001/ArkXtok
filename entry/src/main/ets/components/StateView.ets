import { COLOR_BG, COLOR_HEART, COLOR_MUTED, COLOR_WHITE } from './Theme';

/** 首页与发现共用的引导、空列表及重试入口。 */
@Component
export struct StateView {
  @Prop symbol: Resource = $r('app.media.ic_stack');
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop actionLabel: string = '';
  onAction: () => void = () => {
  };

  build() {
    Column() {
      Image(this.symbol)
        .width(96).height(96)
        .objectFit(ImageFit.Contain)
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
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
          .constraintSize({ maxWidth: 380 })
          .margin({ top: 10 })
      }
      if (this.actionLabel.length > 0) {
        Button(this.actionLabel, { type: ButtonType.Normal })
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .backgroundColor(COLOR_HEART)
          .fontColor(COLOR_WHITE)
          .borderRadius(9)
          .width(172).height(46)
          .margin({ top: 24 })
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
