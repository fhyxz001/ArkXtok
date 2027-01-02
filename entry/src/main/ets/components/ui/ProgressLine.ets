import { COLOR_FEEDBACK, COLOR_FILL_HI } from '../Theme';

/** 细进度条。value 取 0 ~ 1；小于 0 表示总量未知，只显示轨道 */
@ComponentV2
export struct ProgressLine {
  @Param value: number = 0;
  @Param ink: ResourceColor = COLOR_FEEDBACK;
  @Param thickness: number = 3;

  build() {
    Row() {
      Row()
        .width(`${Math.min(1, Math.max(0, this.value)) * 100}%`)
        .height('100%')
        .borderRadius(this.thickness / 2)
        .backgroundColor(this.ink)
        .animation({ duration: 420, curve: Curve.Linear })
    }
    .width('100%')
    .height(this.thickness)
    .borderRadius(this.thickness / 2)
    .backgroundColor(COLOR_FILL_HI)
    .accessibilityText(this.value >= 0 ? `进度 ${Math.floor(Math.min(1, this.value) * 100)}%` : '进度未知')
  }
}
