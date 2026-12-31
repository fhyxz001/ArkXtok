/** 加载中 / 失败 / 空 / 无插件等状态页 */
@Component
export struct StateView {
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop actionLabel: string = '';
  onAction: () => void = () => {
  };

  build() {
    Column({ space: 12 }) {
      Text(this.title)
        .fontSize(18)
        .fontColor('#FFFFFF')
        .fontWeight(FontWeight.Medium)
      if (this.message.length > 0) {
        Text(this.message)
          .fontSize(14)
          .fontColor('#AAAAAA')
          .textAlign(TextAlign.Center)
          .padding({ left: 32, right: 32 })
      }
      if (this.actionLabel.length > 0) {
        Button(this.actionLabel)
          .fontSize(15)
          .backgroundColor('#FE2C55')
          .fontColor('#FFFFFF')
          .borderRadius(20)
          .padding({ left: 24, right: 24, top: 8, bottom: 8 })
          .onClick(() => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#000000')
  }
}
