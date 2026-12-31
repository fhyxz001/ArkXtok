import { formatCount, formatDuration, MediaItem } from '../model/MediaItem';
import { COLOR_BG, COLOR_CARD, COLOR_SCRIM, COLOR_WHITE, COLOR_WHITE_82 } from '../components/Theme';

/** 仅在前台给当前项挂载 Video，其他页仅显示封面。 */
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
  @State private failedUrl: string = '';
  @State private compact: boolean = false;
  @State private currentTime: number = 0;
  @State private videoDuration: number = 0;
  private controller: VideoController = new VideoController();

  private resetPlayback(): void {
    this.failedUrl = '';
    this.playing = true;
    this.currentTime = 0;
    this.videoDuration = 0;
  }

  private togglePlay(): void {
    if (this.playing) {
      this.controller.pause();
    } else {
      this.controller.start();
    }
    this.playing = !this.playing;
  }

  @Builder
  infoOverlay(item: MediaItem, index: number) {
    Column({ space: 6 }) {
      if (item.author.length > 0) {
        Text(item.author.startsWith('@') ? item.author : `@${item.author}`)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (item.title.length > 0) {
        Text(item.title)
          .fontSize(15)
          .lineHeight(22)
          .fontColor(COLOR_WHITE)
          .maxLines(this.compact ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 5 }) {
        if (item.playCount >= 0) {
          Image($r('app.media.ic_feed_play')).width(13).height(13)
          Text(`${formatCount(item.playCount)} 次播放`)
            .fontSize(12)
            .fontColor(COLOR_WHITE_82)
            .maxLines(1)
        }
        if (index === this.currentIndex && this.videoDuration > 0) {
          Text(`${formatDuration(this.currentTime) || '0:00'} / ${formatDuration(this.videoDuration)}`)
            .fontSize(12)
            .fontColor(COLOR_WHITE_82)
            .margin({ left: item.playCount >= 0 ? 6 : 0 })
            .maxLines(1)
        } else if (item.duration > 0) {
          Text(formatDuration(item.duration)).fontSize(12).fontColor(COLOR_WHITE_82)
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 16, right: 74, bottom: 18 })
  }

  /** 插件只提供统计值，不模拟点赞、收藏或发表评论。 */
  @Builder
  metric(icon: Resource, label: string, count: number) {
    Column({ space: 3 }) {
      Image(icon)
        .width(32)
        .height(32)
        .shadow({ radius: 6, color: '#66000000', offsetY: 1 })
      Text(formatCount(count))
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_WHITE)
        .maxLines(1)
    }
    .width(56)
    .accessibilityGroup(true)
    .accessibilityText(`${label} ${count}`)
  }

  @Builder
  actionRail(item: MediaItem) {
    Column({ space: this.compact ? 6 : 16 }) {
      if (!this.compact && item.author.length > 0) {
        Text(item.author.replace('@', '').substring(0, 1).toUpperCase())
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .linearGradient({ angle: 145, colors: [['#59636F', 0], ['#1B1C23', 1]] })
          .border({ width: 1.5, color: COLOR_WHITE })
          .borderRadius(22)
          .accessibilityText(item.author)
      }
      if (item.commentCount >= 0 && item.sourceUrl.length > 0) {
        Column() {
          this.metric($r('app.media.ic_feed_comments'), '评论', item.commentCount)
        }
        .focusable(true)
        .accessibilityGroup(true)
        .accessibilityText(`${item.commentCount} 条评论，打开原帖查看`)
        .onClick(() => { this.onOpenSource(item.sourceUrl); })
      } else if (item.commentCount >= 0) {
        this.metric($r('app.media.ic_feed_comments'), '评论', item.commentCount)
      }
      if (item.favoriteCount >= 0) {
        this.metric($r('app.media.ic_feed_star'), '收藏', item.favoriteCount)
      }
      if (item.sourceUrl.length > 0) {
        Column({ space: 3 }) {
          Image($r('app.media.ic_feed_source'))
            .width(32)
            .height(32)
            .shadow({ radius: 6, color: '#66000000', offsetY: 1 })
          Text('原帖').fontColor(COLOR_WHITE).fontWeight(FontWeight.Medium).fontSize(12)
        }
        .width(56)
        .focusable(true)
        .accessibilityGroup(true)
        .accessibilityText('打开原帖')
        .onClick(() => {
          this.onOpenSource(item.sourceUrl);
        })
      }
      Button({ type: ButtonType.Circle }) {
        Image(this.muted ? $r('app.media.ic_feed_muted') : $r('app.media.ic_feed_volume'))
          .width(23)
          .height(23)
      }
      .width(46)
      .height(46)
      .backgroundColor('#DD19191D')
      .border({ width: 2, color: '#42FFFFFF' })
      .accessibilityText(this.muted ? '取消静音' : '静音')
      .onClick(() => {
        this.muted = !this.muted;
      })
    }
    .width(56)
    .alignItems(HorizontalAlign.Center)
    .margin({ right: 6, bottom: 20 })
    .align(Alignment.BottomEnd)
  }

  @Builder
  videoPage(item: MediaItem, index: number) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (index === this.currentIndex && this.active && this.appInForeground && this.failedUrl !== item.videoUrl) {
        Video({ src: item.videoUrl, previewUri: item.thumbnail, controller: this.controller })
          .width('100%')
          .height('100%')
          .controls(false)
          .autoPlay(true)
          .loop(true)
          .muted(this.muted)
          .objectFit(ImageFit.Contain)
          .backgroundColor(COLOR_BG)
          .onPrepared((event) => {
            if (index === this.currentIndex) {
              this.videoDuration = event.duration;
              this.currentTime = 0;
              this.playing = true;
            }
          })
          .onUpdate((event) => {
            if (index === this.currentIndex) {
              this.currentTime = event.time;
            }
          })
          .onError(() => {
            if (index === this.currentIndex && this.active && this.appInForeground) {
              this.failedUrl = item.videoUrl;
            }
          })
      } else if (item.thumbnail.length > 0) {
        Image(item.thumbnail)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .backgroundColor(COLOR_BG)
      }

      // 点击层在操作栏下方，避免调整音量或打开原帖时误暂停。
      Column() {
        if (index === this.currentIndex && !this.playing && this.failedUrl !== item.videoUrl) {
          Image($r('app.media.ic_feed_play')).width(64).height(64).opacity(0.8)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [['#00000000', 0.5], ['#30000000', 0.7], ['#C0000000', 1]]
      })
      .accessibilityText(this.playing ? '暂停' : '继续播放')
      .enabled(this.failedUrl !== item.videoUrl)
      .onClick(() => {
        if (index === this.currentIndex) {
          this.togglePlay();
        }
      })

      if (index === this.currentIndex && this.failedUrl === item.videoUrl) {
        Column({ space: 12 }) {
          Text('视频播放失败').fontSize(15).fontColor(COLOR_WHITE)
          Button('重新播放')
            .backgroundColor(COLOR_WHITE)
            .fontColor(COLOR_CARD)
            .height(44)
            .onClick(() => {
              this.resetPlayback();
            })
        }
        .padding(16)
        .borderRadius(14)
        .backgroundColor(COLOR_SCRIM)
        .align(Alignment.Center)
      }

      Column() {
        this.infoOverlay(item, index)
        Progress({ value: index === this.currentIndex ? this.currentTime : 0,
          total: Math.max(1, this.videoDuration), type: ProgressType.Linear })
          .width('100%')
          .height(2)
          .color('#E0FFFFFF')
          .backgroundColor('#4DFFFFFF')
      }
      .width('100%')
      .hitTestBehavior(HitTestMode.None)
      .align(Alignment.BottomStart)
      this.actionRail(item)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }

  build() {
    Swiper() {
      ForEach(this.items, (item: MediaItem, index: number) => {
        this.videoPage(item, index)
      }, (item: MediaItem, index: number) => `${index}:${item.id}:${item.videoUrl}`)
    }
    .index(this.currentIndex)
    .vertical(true)
    .loop(false)
    .indicator(false)
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .onAreaChange((_before: Area, after: Area) => {
      this.compact = Number(after.height) < 420;
    })
    .onChange((index: number) => {
      this.currentIndex = index;
      this.resetPlayback();
      if (index >= this.items.length - 3) {
        this.onLoadMore();
      }
    })
  }
}
