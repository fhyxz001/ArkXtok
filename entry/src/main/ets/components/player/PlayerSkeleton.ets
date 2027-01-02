import { SkeletonBlock } from '../motion/Skeleton';
import { VIDEO_BG } from '../Theme';

const RAIL_ITEMS: number[] = [0, 1, 2, 3, 4];

/** 信息流首次加载时的骨架，位置与真实的标题、操作栏一致，加载完成后不会跳动 */
@ComponentV2
export struct PlayerSkeleton {
  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Column({ space: 10 }) {
        Stack() {
          SkeletonBlock({ radius: 4, onVideo: true })
        }
        .width(104)
        .height(18)
        Stack() {
          SkeletonBlock({ radius: 4, onVideo: true })
        }
        .width('92%')
        .height(14)
        Stack() {
          SkeletonBlock({ radius: 4, onVideo: true })
        }
        .width('64%')
        .height(14)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 14, right: 84, bottom: 34 })

      Row() {
        Column({ space: 20 }) {
          ForEach(RAIL_ITEMS, (place: number) => {
            Stack() {
              SkeletonBlock({ radius: 21, onVideo: true })
            }
            .width(42)
            .height(42)
          }, (place: number) => `${place}`)
        }
        .padding({ right: 12, bottom: 34 })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(VIDEO_BG)
    .accessibilityText('正在加载视频')
  }
}
