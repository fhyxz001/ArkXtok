import { PluginOption } from '../plugin/PluginSpec';
import { COLOR_FILL, COLOR_WHITE_82, COLOR_WHITE } from './Theme';

/**
 * 插件声明的频道 / 排序 / 分类横向选择条；选项为空时不渲染。
 * variant='tab'：文字页签 + 选中下划线（频道用）；
 * variant='chip'：胶囊筛选片，选中白底黑字（排序 / 分类用）。
 */
@Component
export struct ChannelBar {
  @Prop options: PluginOption[] = [];
  @Prop selectedId: string = '';
  @Prop variant: string = 'chip';
  onSelect: (option: PluginOption) => void = (_option: PluginOption) => {
  };

  @Builder
  tabItem(option: PluginOption) {
    Column() {
      Text(option.label)
        .fontSize(option.id === this.selectedId ? 18 : 16)
        .fontColor(option.id === this.selectedId ? COLOR_WHITE : COLOR_WHITE_82)
        .fontWeight(option.id === this.selectedId ? FontWeight.Bold : FontWeight.Normal)
        .maxLines(1)
      Column()
        .width(option.id === this.selectedId ? 20 : 0)
        .height(3)
        .borderRadius(2)
        .backgroundColor(COLOR_WHITE)
        .margin({ top: 6 })
    }
    .height(46)
    .padding({ left: 11, right: 11 })
    .justifyContent(FlexAlign.Center)
    .focusable(true)
    .onClick(() => {
      this.onSelect(option);
    })
  }

  @Builder
  chipItem(option: PluginOption) {
    Text(option.label)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(option.id === this.selectedId ? '#000000' : COLOR_WHITE_82)
      .backgroundColor(option.id === this.selectedId ? COLOR_WHITE : COLOR_FILL)
      .borderRadius(18)
      .padding({ left: 16, right: 16, top: 10, bottom: 10 })
      .maxLines(1)
      .focusable(true)
      .onClick(() => {
        this.onSelect(option);
      })
  }

  build() {
    if (this.options.length > 0) {
      Scroll() {
        Row({ space: this.variant === 'tab' ? 0 : 8 }) {
          ForEach(this.options, (option: PluginOption) => {
            if (this.variant === 'tab') {
              this.tabItem(option)
            } else {
              this.chipItem(option)
            }
          }, (option: PluginOption) => option.id)
        }
        .padding({
          left: this.variant === 'tab' ? 5 : 16,
          right: this.variant === 'tab' ? 5 : 16,
          top: this.variant === 'tab' ? 0 : 6,
          bottom: this.variant === 'tab' ? 0 : 6
        })
      }
      .align(Alignment.Center)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
  }
}
