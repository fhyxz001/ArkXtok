import { appUi } from '../../common/AppUi';
import { Notice, notices, Notices } from '../../common/Notices';
import { COLOR_SCRIM_DEEP, COLOR_WHITE, FONT_LABEL, FONT_TINY, RADIUS_COVER, TAB_BAR_HEIGHT } from '../Theme';
import { EASE_OUT, PRESS_BUTTON, RISE } from './Motion';

/** 全局提示的唯一宿主，放在 Index 最上层。普通提示居中偏下，带按钮的贴近底部 */
@ComponentV2
export struct NoticeHost {
  /** 底部导航是否可见，决定提示离底边多远 */
  @Param aboveTabBar: boolean = false;
  @Local private source: Notices = notices;
  private timer: number = -1;

  @Monitor('source.current')
  onNotice(): void {
    clearTimeout(this.timer);
    const notice: Notice | null = this.source.current;
    if (notice !== null) {
      const id: number = notice.id;
      this.timer = setTimeout(() => {
        this.source.dismiss(id);
      }, notice.durationMs);
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  build() {
    Column() {
      if (this.source.current !== null) {
        Row({ space: 10 }) {
          Text(this.source.current.message)
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontColor(COLOR_WHITE)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(this.source.current.actionLabel.length > 0 ? 1 : 0)
          if (this.source.current.actionLabel.length > 0) {
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Text(this.source.current.actionLabel)
                .fontSize(FONT_LABEL)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FF617D')
            }
            .constraintSize({ minWidth: 48, minHeight: 40 })
            .padding({ left: 8, right: 8 })
            .backgroundColor(Color.Transparent)
            .clickEffect(PRESS_BUTTON)
            .onClick(() => {
              if (this.source.current !== null) {
                this.source.run(this.source.current.id);
              }
            })
          }
        }
        .constraintSize({ maxWidth: 420 })
        .padding({
          left: 16,
          right: this.source.current.actionLabel.length > 0 ? 6 : 16,
          top: this.source.current.actionLabel.length > 0 ? 4 : 11,
          bottom: this.source.current.actionLabel.length > 0 ? 4 : 11
        })
        .borderRadius(RADIUS_COVER)
        .backgroundColor(COLOR_SCRIM_DEEP)
        .transition(RISE)
        .id('notice')
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .padding({ left: 24, right: 24, bottom: this.bottomGap() })
    .hitTestBehavior(HitTestMode.Transparent)
    .animation({ duration: 200, curve: EASE_OUT })
  }

  private bottomGap(): number {
    const base: number = appUi.bottomInset + (this.aboveTabBar ? TAB_BAR_HEIGHT : 0);
    const action: boolean = this.source.current !== null && this.source.current.actionLabel.length > 0;
    return base + (action ? FONT_TINY : appUi.windowHeight * 0.16);
  }
}
