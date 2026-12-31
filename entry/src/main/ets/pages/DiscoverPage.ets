import { formatCount, formatDuration, MediaItem } from '../model/MediaItem';

/** 发现：双列瀑布流封面墙，点击跳首页对应位置播放 */
@Component
export struct DiscoverPage {
  @Prop items: MediaItem[] = [];
  @Link refreshing: boolean;
  onSelect: (index: number) => void = (_index: number) => {
  };
  onLoadMore: () => void = () => {
  };
  onRefresh: () => void = () => {
  };

  @Builder
  coverCard(item: MediaItem, index: number) {
    Column() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        if (item.thumbnail.length > 0) {
          Image(item.thumbnail)
            .width('100%')
            .aspectRatio(0.72)
            .objectFit(ImageFit.Cover)
            .borderRadius({ topLeft: 8, topRight: 8 })
            .backgroundColor('#222222')
        } else {
          Column()
            .width('100%')
            .aspectRatio(0.72)
            .backgroundColor('#222222')
            .borderRadius({ topLeft: 8, topRight: 8 })
        }
        if (item.duration > 0) {
          Text(formatDuration(item.duration))
            .fontSize(11)
            .fontColor('#FFFFFF')
            .backgroundColor('#88000000')
            .borderRadius(6)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .margin(6)
        }
      }
      .width('100%')

      Column({ space: 4 }) {
        if (item.title.length > 0) {
          Text(item.title)
            .fontSize(13)
            .fontColor('#EEEEEE')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: 10 }) {
          if (item.author.length > 0) {
            Text(item.author.startsWith('@') ? item.author : `@${item.author}`)
              .fontSize(12)
              .fontColor('#999999')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          if (item.playCount >= 0) {
            Text(`▶ ${formatCount(item.playCount)}`)
              .fontSize(12)
              .fontColor('#999999')
          }
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(8)
    }
    .width('100%')
    .backgroundColor('#1A1A1A')
    .borderRadius(8)
    .onClick(() => {
      this.onSelect(index);
    })
  }

  build() {
    Refresh({ refreshing: $$this.refreshing }) {
      WaterFlow() {
        ForEach(this.items, (item: MediaItem, index: number) => {
          FlowItem() {
            this.coverCard(item, index)
          }
        }, (item: MediaItem) => item.id)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(8)
      .rowsGap(8)
      .padding(8)
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
      .onReachEnd(() => {
        this.onLoadMore();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .onRefreshing(() => {
      this.onRefresh();
    })
  }
}
