import { COLOR_CYAN, COLOR_HEART } from '../Theme';
import { EASE_IN_OUT } from './Motion';

/** 抖音式的双球加载：红青两球来回交错。ballSize 是单个球的直径 */
@ComponentV2
export struct DuoLoading {
  @Param ballSize: number = 11;
  @Param label: string = '正在加载';
  @Local private swapped: boolean = false;

  /** 1 表示在右侧，-1 表示在左侧 */
  private side(red: boolean): number {
    return red === this.swapped ? 1 : -1;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.ball(false)
      this.ball(true)
    }
    .width(this.ballSize * 3)
    .height(this.ballSize * 1.6)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityText(this.label)
    .onAppear(() => {
      this.swapped = true;
    })
  }

  @Builder
  ball(red: boolean) {
    Row()
      .width(this.ballSize)
      .height(this.ballSize)
      .borderRadius(this.ballSize / 2)
      .backgroundColor(red ? COLOR_HEART : COLOR_CYAN)
      .opacity(0.92)
      .translate({ x: this.side(red) * this.ballSize * 0.62 })
      .scale({ x: 1 + this.side(red) * 0.12, y: 1 + this.side(red) * 0.12 })
      .animation({ duration: 420, curve: EASE_IN_OUT, iterations: -1, playMode: PlayMode.Alternate })
  }
}
