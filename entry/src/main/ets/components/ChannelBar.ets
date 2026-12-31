import { PluginOption } from '../plugin/PluginSpec';

/** 插件声明的频道 / 排序 / 分类横向选择条；选项为空时不渲染 */
@Component
export struct ChannelBar {
  @Prop options: PluginOption[] = [];
  @Prop selectedId: string = '';
  onSelect: (option: PluginOption) => void = (_option: PluginOption) => {
  };

  build() {
    if (this.options.length > 0) {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.options, (option: PluginOption) => {
            Text(option.label)
              .fontSize(14)
              .fontColor(option.id === this.selectedId ? '#FFFFFF' : '#CCCCCC')
              .fontWeight(option.id === this.selectedId ? FontWeight.Bold : FontWeight.Normal)
              .backgroundColor(option.id === this.selectedId ? '#FE2C55' : '#333333')
              .borderRadius(14)
              .padding({ left: 14, right: 14, top: 6, bottom: 6 })
              .onClick(() => {
                this.onSelect(option);
              })
          }, (option: PluginOption) => option.id)
        }
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
  }
}
