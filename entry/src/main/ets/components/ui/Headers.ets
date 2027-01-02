import { appNav } from '../../common/AppNav';
import {
  COLOR_FAINT,
  COLOR_INK,
  FONT_HEADLINE,
  FONT_LABEL,
  FONT_TITLE,
  HEADER_HEIGHT,
  PAGE_GUTTER,
  TOUCH_SIZE
} from '../Theme';
import { ToolButton } from './Buttons';

/** 页签页的大标题。尾随闭包里放右侧图标按钮 */
@ComponentV2
export struct TabHeader {
  @Param @Require title: string;
  @Param detail: string = '';
  @BuilderParam actions: () => void = this.noActions;

  @Builder
  noActions() {
  }

  build() {
    Row() {
      Row({ space: 10 }) {
        Text(this.title)
          .fontSize(FONT_HEADLINE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.detail.length > 0) {
          Text(this.detail)
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_FAINT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
      }
      .layoutWeight(1)

      this.actions()
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: PAGE_GUTTER, right: 6 })
  }
}

/** 二级页面标题栏：左返回、中标题、右操作 */
@ComponentV2
export struct SubHeader {
  @Param @Require title: string;
  @BuilderParam actions: () => void = this.noActions;
  @Event onBack: () => void = () => {
    appNav.back();
  };

  @Builder
  noActions() {
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.title)
        .fontSize(FONT_TITLE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: TOUCH_SIZE * 2, right: TOUCH_SIZE * 2 })
      Row() {
        ToolButton({
          icon: $r('app.media.ic_back'),
          label: '返回',
          onTap: () => {
            this.onBack();
          }
        })
        Blank()
        this.actions()
      }
      .width('100%')
    }
    .width('100%')
    .constraintSize({ minHeight: HEADER_HEIGHT })
    .padding({ left: 4, right: 4 })
  }
}