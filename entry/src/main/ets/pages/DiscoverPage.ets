import { formatCount, formatDuration, MediaItem } from '../model/MediaItem';
import { COLOR_CYAN, COLOR_CARD, COLOR_MUTED, COLOR_WHITE } from '../components/Theme';

/**
 * 发现：双列瀑布流封面墙，点击跳首页对应位置播放。
 * 卡片无底色：封面圆角 8 + 底部渐变托播放数/时长，标题与作者在封面下方。
 */
@Component
export struct DiscoverPage {
  @Prop items: MediaItem[] = [];
  @Prop selectedIndex: number = -1;
  @Link refreshing: boolean;
  onSelect: (index: number) => void = (_index: number) => {
  };
  onLoadMore: () => void = () => {
  };
  onRefresh: () => void = () => {
  };

  private titleText(item: MediaItem): string {
    if (item.title.length > 0) {
      return item.title;
    }
    if (item.author.length > 0) {
      return item.author.startsWith('@') ? item.author : `@${item.author}`;
    }
    return '视频';
  }

  @Builder
  coverCard(item: MediaItem, index: number) {
    Column() {
      Stack({ alignContent: Alignment.BottomStart }) {
        if (item.thumbnail.length > 0) {
          Image(item.thumbnail)
            .width('100%')
            .aspectRatio(0.75)
            .objectFit(ImageFit.Cover)
            .borderRadius(8)
            .backgroundColor(COLOR_CARD)
        } else {
          Column() {
            Image($r('app.media.ic_play')).width(30).height(30).opacity(0.55)
          }
          .width('100%')
          .aspectRatio(0.75)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(COLOR_CARD)
          .borderRadius(8)
        }

        if (index === this.selectedIndex) {
          Text('当前视频').fontSize(11).fontColor(COLOR_CYAN)
            .backgroundColor('#D9000000').borderRadius(5)
            .padding({ left: 7, right: 7, top: 4, bottom: 4 })
            .margin(8).align(Alignment.TopStart)
        }
        // 封面底部渐变 + 播放数 / 时长
        Column()
          .width('100%')
          .height(62)
          .borderRadius({ bottomLeft: 8, bottomRight: 8 })
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: [['#00000000', 0.0], ['#C2000000', 1.0]]
          })
          .align(Alignment.BottomStart)
        Row() {
          if (item.playCount >= 0) {
            Image($r('app.media.ic_play')).width(13).height(13).margin({ right: 4 })
            Text(formatCount(item.playCount))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_WHITE)
          }
          Blank()
          if (item.duration > 0) {
            Text(formatDuration(item.duration))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_WHITE)
          }
        }
        .width('100%')
        .padding(8)
        .align(Alignment.BottomStart)
      }
      .width('100%')

      Column() {
        Text(this.titleText(item))
          .fontSize(14)
          .lineHeight(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.title.length > 0 && item.author.length > 0) {
          Text(item.author.startsWith('@') ? item.author : `@${item.author}`)
            .fontSize(12)
            .fontColor(COLOR_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 2 })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding({ left: 2, right: 2, top: 8, bottom: 3 })
    }
    .width('100%')
    .focusable(true)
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
        }, (item: MediaItem, index: number) => `${index}:${item.id}:${item.thumbnail}`)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(8)
      .rowsGap(16)
      .padding({ left: 10, right: 10, top: 6, bottom: 22 })
      .width('100%')
      .height('100%')
      .backgroundColor(COLOR_CARD)
      .onReachEnd(() => {
        this.onLoadMore();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_CARD)
    .onRefreshing(() => {
      this.onRefresh();
    })
  }
}
