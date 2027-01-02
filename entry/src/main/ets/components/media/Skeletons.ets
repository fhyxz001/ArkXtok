import { SkeletonBlock } from '../motion/Skeleton';
import { COLOR_CARD, PAGE_GUTTER, RADIUS_CARD, RADIUS_COVER } from '../Theme';

const LEFT_RATIOS: number[] = [0.75, 0.9, 0.7];
const RIGHT_RATIOS: number[] = [0.9, 0.72, 0.8];
const ROW_KEYS: number[] = [0, 1, 2, 3, 4, 5, 6];
const WALL_KEYS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];

/** 双列瀑布流首屏骨架，高低错落与真实卡片一致 */
@ComponentV2
export struct GridSkeleton {
  @Builder
  card(ratio: number) {
    Column({ space: 6 }) {
      Column() {
        SkeletonBlock({ radius: RADIUS_COVER })
      }
      .width('100%')
      .aspectRatio(ratio)

      Column() {
        SkeletonBlock({})
      }
      .width('92%')
      .height(15)

      Column() {
        SkeletonBlock({})
      }
      .width('56%')
      .height(12)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: 12 })
  }

  build() {
    Row({ space: 6 }) {
      Column() {
        ForEach(LEFT_RATIOS, (ratio: number) => {
          this.card(ratio)
        }, (ratio: number, index: number) => `${index}:${ratio}`)
      }
      .layoutWeight(1)

      Column() {
        ForEach(RIGHT_RATIOS, (ratio: number) => {
          this.card(ratio)
        }, (ratio: number, index: number) => `${index}:${ratio}`)
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 8, right: 8, top: 4 })
    .alignItems(VerticalAlign.Top)
    .clip(true)
    .accessibilityGroup(true)
    .accessibilityText('正在加载')
  }
}

/** 列表首屏骨架，尺寸与 VideoRow 一致 */
@ComponentV2
export struct ListSkeleton {
  build() {
    Column({ space: 8 }) {
      ForEach(ROW_KEYS, (_key: number) => {
        Row({ space: 12 }) {
          Column() {
            SkeletonBlock({ radius: RADIUS_COVER })
          }
          .width(66)
          .height(88)

          Column({ space: 9 }) {
            Column() {
              SkeletonBlock({})
            }
            .width('94%')
            .height(15)

            Column() {
              SkeletonBlock({})
            }
            .width('68%')
            .height(15)

            Column() {
              SkeletonBlock({})
            }
            .width('44%')
            .height(12)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(10)
        .backgroundColor(COLOR_CARD)
        .borderRadius(RADIUS_CARD)
      }, (key: number) => `${key}`)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8 })
    .clip(true)
    .accessibilityGroup(true)
    .accessibilityText('正在加载')
  }
}

/** 三列封面墙骨架 */
@ComponentV2
export struct WallSkeleton {
  build() {
    Grid() {
      ForEach(WALL_KEYS, (_key: number) => {
        GridItem() {
          Column() {
            SkeletonBlock({ radius: 0 })
          }
          .width('100%')
          .aspectRatio(0.75)
        }
      }, (key: number) => `${key}`)
    }
    .columnsTemplate('1fr 1fr 1fr')
    .columnsGap(2)
    .rowsGap(2)
    .width('100%')
    .height('100%')
    .enableScrollInteraction(false)
    .accessibilityGroup(true)
    .accessibilityText('正在加载')
  }
}
