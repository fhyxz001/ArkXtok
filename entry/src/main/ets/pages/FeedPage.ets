import { formatCount, formatDuration, MediaItem } from '../model/MediaItem';
import {
  COLOR_BG,
  COLOR_CARD,
  COLOR_MUTED,
  COLOR_SCRIM,
  COLOR_WHITE,
  COLOR_WHITE_82
} from '../components/Theme';

/**
 * 首页：沉浸式竖屏视频流。
 * 只有当前页挂载 Video 组件，保证同一时间只有一个视频在播。
 * 浮层排版：左下作者/标题/播放数，右下竖排操作栏，底部细进度条，
 * 底部 260 高的黑渐变保证文字可读。
 */
@Component
export struct FeedPage {
  @Prop items: MediaItem[] = [];
  @Link currentIndex: number;
  @Link muted: boolean;
  @Prop active: boolean = true;
  @Prop appInForeground: boolean = true;
  onLoadMore: () => void = () => {
  };
  onOpenSource: (url: string) => void = (_url: string) => {
  };

  @State private playing: boolean = true;
  @State private progressPercent: number = 0;
  @State private currentTime: number = 0;
  @State private videoDuration: number = 0;
  private controller: VideoController = new VideoController();

  private onIndexChanged(): void {
    this.playing = true;
    this.progressPercent = 0;
    this.currentTime = 0;
    this.videoDuration = 0;
  }

  private togglePlay(): void {
    if (this.playing) {
      this.controller.pause();
      this.playing = false;
    } else {
      this.controller.start();
      this.playing = true;
    }
  }

  private authorLabel(item: MediaItem): string {
    return item.author.startsWith('@') ? item.author : `@${item.author}`;
  }

  @Builder
  infoOverlay(item: MediaItem) {
    Column({ space: 4 }) {
      if (item.author.length > 0) {
        Text(this.authorLabel(item))
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (item.title.length > 0) {
        Text(item.title)
          .fontSize(14)
          .lineHeight(20)
          .fontColor(COLOR_WHITE)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (item.playCount >= 0 || item.duration > 0) {
        Row({ space: 12 }) {
          if (item.playCount >= 0) {
            Text(`${formatCount(item.playCount)} 次播放`)
              .fontSize(12)
              .fontColor(COLOR_WHITE_82)
          }
          if (item.duration > 0) {
            Text(formatDuration(item.duration))
              .fontSize(12)
              .fontColor(COLOR_WHITE_82)
          }
        }
        .margin({ top: 2 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 14, right: 68, bottom: 14 })
  }

  @Builder
  railButton(glyph: string, label: string, glyphColor: string, action: () => void) {
    Column({ space: 2 }) {
      Text(glyph)
        .fontSize(30)
        .fontColor(glyphColor)
        .width(44)
        .height(38)
        .textAlign(TextAlign.Center)
      if (label.length > 0) {
        Text(label)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width(58)
    .alignItems(HorizontalAlign.Center)
    .onClick(action)
  }

  @Builder
  actionRail(item: MediaItem) {
    Column({ space: 14 }) {
      if (item.author.length > 0) {
        Text(item.author.replace('@', '').substring(0, 1).toUpperCase())
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .width(42)
          .height(42)
          .textAlign(TextAlign.Center)
          .backgroundColor(COLOR_BG)
          .border({ width: 1.5, color: COLOR_WHITE })
          .borderRadius(21)
          .lineHeight(42)
      }
      if (item.favoriteCount >= 0) {
        this.railButton('♥', formatCount(item.favoriteCount), COLOR_WHITE, () => {
        })
      }
      if (item.commentCount >= 0) {
        this.railButton('💬', formatCount(item.commentCount), COLOR_WHITE, () => {
          if (item.sourceUrl.length > 0) {
            this.onOpenSource(item.sourceUrl);
          }
        })
      }
      if (item.sourceUrl.length > 0) {
        this.railButton('↗', '原帖', COLOR_WHITE, () => {
          this.onOpenSource(item.sourceUrl);
        })
      }
      this.railButton(this.muted ? '🔇' : '🔊', this.muted ? '已静音' : '静音', COLOR_WHITE, () => {
        this.muted = !this.muted;
      })
    }
    .width(58)
    .alignItems(HorizontalAlign.Center)
    .margin({ right: 6, bottom: 30 })
    .align(Alignment.BottomEnd)
  }

  @Builder
  videoPage(item: MediaItem, index: number) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (index === this.currentIndex && this.active && this.appInForeground) {
        Video({
          src: item.videoUrl,
          previewUri: item.thumbnail,
          controller: this.controller
        })
          .width('100%')
          .height('100%')
          .controls(false)
          .autoPlay(true)
          .loop(true)
          .muted(this.muted)
          .objectFit(ImageFit.Contain)
          .backgroundColor(COLOR_BG)
          .onPrepared((event) => {
            this.videoDuration = event.duration;
          })
          .onUpdate((event) => {
            this.currentTime = event.time;
            if (this.videoDuration > 0) {
              this.progressPercent = Math.min(100, event.time / this.videoDuration * 100);
            }
          })
          .onError(() => {
            this.playing = false;
          })
      } else if (item.thumbnail.length > 0) {
        Image(item.thumbnail)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .backgroundColor(COLOR_BG)
      } else {
        Column() {
          Text('▶')
            .fontSize(36)
            .fontColor(COLOR_MUTED)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(COLOR_CARD)
      }

      // 底部渐变：透明 → 黑 65%，托住信息浮层
      Column()
        .width('100%')
        .height(260)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0.0], ['#1A000000', 0.45], ['#A6000000', 1.0]]
        })
        .align(Alignment.BottomStart)

      if (index === this.currentIndex && !this.playing) {
        Text('▶')
          .fontSize(34)
          .fontColor(COLOR_WHITE)
          .width(72)
          .height(72)
          .textAlign(TextAlign.Center)
          .backgroundColor(COLOR_SCRIM)
          .borderRadius(36)
          .lineHeight(72)
          .padding({ left: 4 })
          .align(Alignment.Center)
      }

      Column() {
        this.infoOverlay(item)
        Progress({ value: index === this.currentIndex ? this.progressPercent : 0, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(2)
          .color('#E0FFFFFF')
          .backgroundColor('#4DFFFFFF')
      }
      .width('100%')
      .align(Alignment.BottomStart)

      this.actionRail(item)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .onClick(() => {
      if (index === this.currentIndex) {
        this.togglePlay();
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Swiper() {
        ForEach(this.items, (item: MediaItem, index: number) => {
          this.videoPage(item, index)
        }, (item: MediaItem) => item.id)
      }
      .index(this.currentIndex)
      .vertical(true)
      .loop(false)
      .indicator(false)
      .width('100%')
      .height('100%')
      .backgroundColor(COLOR_BG)
      .onChange((index: number) => {
        this.currentIndex = index;
        this.onIndexChanged();
        if (index >= this.items.length - 3) {
          this.onLoadMore();
        }
      })

    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }
}
