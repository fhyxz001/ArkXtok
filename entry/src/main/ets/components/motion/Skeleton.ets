import { COLOR_SKELETON, COLOR_SKELETON_LIGHT, RADIUS_TAG } from '../Theme';
import { EASE_IN_OUT } from './Motion';

/** 视频画面上的骨架固定用深色，不随主题变化 */
const VIDEO_SKELETON: string = '#1D1D22';
const VIDEO_SKELETON_LIGHT: string = '#2C2C33';

/**
 * 骨架块，带一道从左到右的扫光。尺寸必须由外层给出，例如：
 * SkeletonBlock({ radius: RADIUS_COVER }).width('100%').aspectRatio(0.75)
 */
@ComponentV2
export struct SkeletonBlock {
  @Param radius: number = RADIUS_TAG;
  @Param onVideo: boolean = false;
  @Local private swept: boolean = false;

  private base(): ResourceColor {
    return this.onVideo ? VIDEO_SKELETON : COLOR_SKELETON;
  }

  private light(): ResourceColor {
    return this.onVideo ? VIDEO_SKELETON_LIGHT : COLOR_SKELETON_LIGHT;
  }

  build() {
    Stack() {
      Row()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: GradientDirection.Right,
          colors: [[this.base(), 0], [this.light(), 0.5], [this.base(), 1]]
        })
        .translate({ x: this.swept ? '100%' : '-100%' })
        .animation({ duration: 1250, curve: EASE_IN_OUT, iterations: -1, playMode: PlayMode.Normal })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.base())
    .borderRadius(this.radius)
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
    .onAppear(() => {
      this.swept = true;
    })
  }
}
