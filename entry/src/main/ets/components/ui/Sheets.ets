import { appUi } from '../../common/AppUi';
import { COLOR_INK, COLOR_MUTED, COLOR_RAISED, FONT_LABEL, FONT_TITLE } from '../Theme';
import { SheetHost } from './SheetHost';

export { SheetHost } from './SheetHost';

/** 统一的面板外观：贴底、跟手下拉关闭、高度随内容 */
export function sheetOptions(host: SheetHost): SheetOptions {
  return {
    height: SheetSize.FIT_CONTENT,
    preferType: SheetType.BOTTOM,
    dragBar: true,
    showClose: false,
    backgroundColor: COLOR_RAISED,
    maskColor: '#99000000',
    onDisappear: () => {
      host.closed();
    }
  };
}

/** 面板内容的外框：标题 + 可滚动内容，超过屏幕八成高度后内部滚动 */
@ComponentV2
export struct SheetBody {
  @Param title: string = '';
  @Param note: string = '';
  @BuilderParam content: () => void = this.noContent;

  @Builder
  noContent() {
  }

  build() {
    Scroll() {
      Column() {
        if (this.title.length > 0) {
          Text(this.title)
            .fontSize(FONT_TITLE)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_INK)
            .textAlign(TextAlign.Center)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .padding({ left: 24, right: 24, bottom: this.note.length > 0 ? 4 : 10 })
        }
        if (this.note.length > 0) {
          Text(this.note)
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontColor(COLOR_MUTED)
            .textAlign(TextAlign.Center)
            .width('100%')
            .padding({ left: 24, right: 24, bottom: 12 })
        }
        this.content()
      }
      .width('100%')
      .padding({ top: 26, bottom: appUi.bottomInset + 14 })
    }
    .width('100%')
    .constraintSize({ maxHeight: appUi.windowHeight * 0.82 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    // 内容在顶部时继续下拉，交给面板跟手关闭。
    .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }
}
