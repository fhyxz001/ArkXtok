import { formatCount, formatDuration, MediaItem } from '../model/MediaItem';

/**
 * 首页：沉浸式竖屏视频流。
 * 只有当前页挂载 Video 组件，保证同一时间只有一个视频在播。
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

  @Builder
  infoOverlay(item: MediaItem) {
    Column({ space: 6 }) {
      if (item.author.length > 0) {
        Text(item.author.startsWith('@') ? item.author : `@${item.author}`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
      }
      if (item.title.length > 0) {
        Text(item.title)
          .fontSize(14)
          .fontColor('#EEEEEE')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 14 }) {
        if (item.playCount >= 0) {
          Text(`▶ ${formatCount(item.playCount)}`)
            .fontSize(13)
            .fontColor('#CCCCCC')
        }
        if (item.favoriteCount >= 0) {
          Text(`♥ ${formatCount(item.favoriteCount)}`)
            .fontSize(13)
            .fontColor('#CCCCCC')
        }
        if (item.commentCount >= 0) {
          Text(`💬 ${formatCount(item.commentCount)}`)
            .fontSize(13)
            .fontColor('#CCCCCC')
        }
        if (item.duration > 0) {
          Text(formatDuration(item.duration))
            .fontSize(13)
            .fontColor('#CCCCCC')
        }
      }
      if (item.sourceUrl.length > 0) {
        Text('原帖 ↗')
          .fontSize(13)
          .fontColor('#FFFFFF')
          .backgroundColor('#444444')
          .borderRadius(12)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .onClick(() => {
            this.onOpenSource(item.sourceUrl);
          })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 70, bottom: 18 })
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
          .backgroundColor('#000000')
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
          .backgroundColor('#000000')
      } else {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#111111')
      }

      if (index === this.currentIndex && !this.playing) {
        Text('▶')
          .fontSize(56)
          .fontColor('#FFFFFF')
          .width('100%')
          .textAlign(TextAlign.Center)
          .position({ x: 0, y: '42%' })
      }

      Column() {
        this.infoOverlay(item)
        Progress({ value: this.progressPercent, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(3)
          .color('#FE2C55')
          .backgroundColor('#444444')
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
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
      .backgroundColor('#000000')
      .onChange((index: number) => {
        this.currentIndex = index;
        this.onIndexChanged();
        if (index >= this.items.length - 3) {
          this.onLoadMore();
        }
      })

      Text(this.muted ? '🔇' : '🔊')
        .fontSize(20)
        .backgroundColor('#66000000')
        .borderRadius(20)
        .padding(10)
        .margin({ top: 10, right: 12 })
        .onClick(() => {
          this.muted = !this.muted;
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
