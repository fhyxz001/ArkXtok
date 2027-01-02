import { COLOR_WHITE } from '../Theme';

/**
 * 视频画面上的图标。下面垫一层略大的半透明黑色同形图标，浅色画面上也看得清。
 * 不用 shadow()：透明图标的阴影按组件外框绘制，会出现方形暗边。
 */
@ComponentV2
export struct ShadedIcon {
  @Param @Require icon: Resource;
  @Param extent: number = 34;
  @Param tint: string = COLOR_WHITE;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Image(this.icon)
        .width(this.extent)
        .height(this.extent)
        .fillColor('#47000000')
        .scale({ x: 1.06, y: 1.06 })
        .offset({ x: 0, y: 1 })
        .draggable(false)
      Image(this.icon)
        .width(this.extent)
        .height(this.extent)
        .fillColor(this.tint)
        .draggable(false)
    }
    .width(this.extent)
    .height(this.extent)
    .hitTestBehavior(HitTestMode.None)
  }
}
