import { formatCount, formatDuration } from '../../common/Format';
import { errorText } from '../../common/AppError';
import { notices } from '../../common/Notices';
import { PreviewPolicy } from '../../model/Prefs';
import { VideoItem, videoKey, videoTitle } from '../../model/Video';
import { likes } from '../../service/Likes';
import { PlayableSource, playback } from '../../service/Playback';
import { settings } from '../../service/Settings';
import { watchHistory } from '../../service/WatchHistory';
import { Haptics } from '../motion/Haptics';
import { LikeIcon } from '../motion/LikeButton';
import { DUR_NORMAL, EASE_OUT, FADE_FAST, POP, PRESS_CARD, PRESS_ICON } from '../motion/Motion';
import { SilentPlayer } from '../player/SilentPlayer';
import {
  COLOR_ACCENT,
  COLOR_CYAN,
  COLOR_INK,
  COLOR_MUTED,
  COLOR_SCRIM,
  COLOR_SCRIM_DEEP,
  COLOR_WHITE,
  COLOR_WHITE_30,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TINY,
  RADIUS_COVER,
  RADIUS_TAG,
  TOUCH_SIZE
} from '../Theme';
import { ToolButton } from '../ui/Buttons';
import { badgeOf, VideoBadge } from './VideoBadge';
import { posterRatio, VideoPoster } from './VideoPoster';

/** 预览最长 12 秒，与 Xtok 一致 */
const PREVIEW_LIMIT_MS: number = 12000;
const DEFAULT_RATIO: number = 0.75;

/** 封面共享元素的标识：同一视频出现在不同列表里也不会冲突 */
export function coverId(list: string, video: VideoItem): string {
  return `cover:${list}:${videoKey(video)}`;
}

/** 瀑布流里的视频卡片：封面 + 标题 + 说明 */
@ComponentV2
export struct VideoCard {
  @Param @Require video: VideoItem;
  /** 所在列表的名称，用来生成共享元素标识 */
  @Param @Require list: string;
  /** 标题下面的一行说明；为空时不占位置 */
  @Param caption: string = '';
  @Param selecting: boolean = false;
  @Param checked: boolean = false;
  /** 随封面原比例决定高度；关闭时固定 3:4 */
  @Param natural: boolean = true;
  @Event onPlay: () => void = () => {
  };
  @Event onSelect: () => void = () => {
  };
  @Event onMore: () => void = () => {
  };
  @Local private ratio: number = DEFAULT_RATIO;
  @Local private source: PlayableSource | null = null;
  @Local private previewing: boolean = false;
  @Local private previewShown: boolean = false;
  @Local private seekTo: number = -1;
  private previewTimer: number = -1;
  private touchStart: number = 0;
  private coverWidth: number = 160;

  @Computed
  get badge(): VideoBadge {
    return badgeOf(this.video);
  }

  @Computed
  get watched(): number {
    return Math.min(1, watchHistory.progress(this.video));
  }

  aboutToAppear(): void {
    // 滚回来时比例已知，不会再跳一次高度。
    const known: number = posterRatio(this.video);
    if (known > 0) {
      this.measured(known);
    }
  }

  aboutToDisappear(): void {
    this.stopPreview();
  }

  private measured(ratio: number): void {
    if (!this.natural) {
      return;
    }
    // 过宽或过高的封面会破坏双列节奏，限制在 3:5 到 5:4 之间。
    const fitted: number = Math.min(1.25, Math.max(0.6, ratio));
    if (Math.abs(fitted - this.ratio) > 0.02) {
      this.ratio = fitted;
    }
  }

  private async startPreview(): Promise<void> {
    if (this.previewing || this.selecting || settings.previews === PreviewPolicy.OFF) {
      return;
    }
    Haptics.heavy();
    this.previewing = true;
    this.previewShown = false;
    this.seekTo = -1;
    try {
      const source: PlayableSource = await playback.resolvePreview(this.video);
      if (!this.previewing) {
        source.release();
        return;
      }
      this.source = source;
      this.previewTimer = setTimeout(() => {
        this.stopPreview();
      }, PREVIEW_LIMIT_MS);
    } catch (e) {
      if (this.previewing) {
        this.stopPreview();
        notices.show(errorText(e, '暂时无法预览此视频'));
      }
    }
  }

  private stopPreview(): void {
    clearTimeout(this.previewTimer);
    this.previewing = false;
    this.previewShown = false;
    const source: PlayableSource | null = this.source;
    this.source = null;
    if (source !== null) {
      source.release();
    }
  }

  private touched(event: TouchEvent): void {
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.previewing) {
        this.stopPreview();
      }
      return;
    }
    if (event.touches.length === 0) {
      return;
    }
    const x: number = event.touches[0].windowX;
    if (event.type === TouchType.Down) {
      this.touchStart = x;
    } else if (event.type === TouchType.Move && this.previewShown && Math.abs(x - this.touchStart) > 8) {
      // 按住后左右滑动：滑过一张封面的宽度约等于整段视频的三分之二。
      this.seekTo = Math.min(1, Math.max(0, (x - this.touchStart) / (this.coverWidth * 1.5)));
    }
  }

  private tap(): void {
    if (this.selecting) {
      Haptics.tick();
      this.onSelect();
    } else {
      this.onPlay();
    }
  }

  @Builder
  cover() {
    Stack({ alignContent: Alignment.BottomStart }) {
      VideoPoster({
        video: this.video,
        onRatio: (ratio: number) => {
          this.measured(ratio);
        }
      })
      if (this.source !== null) {
        SilentPlayer({
          source: this.source,
          seekTo: this.seekTo,
          onFirstFrame: () => {
            this.previewShown = true;
          },
          onFailed: () => {
            this.stopPreview();
            notices.show('暂时无法预览此视频');
          }
        })
          .opacity(this.previewShown ? 1 : 0)
      }
      Column()
        .width('100%')
        .height(62)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0], ['#C2000000', 1]]
        })
      this.meta()
      if (this.watched > 0) {
        Row() {
          Row()
            .width(`${this.watched * 100}%`)
            .height('100%')
            .backgroundColor(COLOR_CYAN)
        }
        .width('100%')
        .height(2)
        .backgroundColor(COLOR_WHITE_30)
      }
      if (this.selecting) {
        this.selection()
      } else {
        this.corner()
      }
      if (this.previewing) {
        Row() {
          Text(this.previewShown ? '左右滑动快进，松开停止' : '正在加载预览')
            .fontSize(FONT_TINY)
            .fontColor(COLOR_WHITE)
            .backgroundColor(COLOR_SCRIM_DEEP)
            .borderRadius(RADIUS_TAG)
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Bottom)
        .padding({ bottom: 36 })
        .hitTestBehavior(HitTestMode.None)
        .transition(FADE_FAST)
      }
    }
    .width('100%')
    .aspectRatio(this.ratio)
    .borderRadius(RADIUS_COVER)
    .clip(true)
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
  }

  @Builder
  meta() {
    Row({ space: 3 }) {
      if (this.video.playCount >= 0) {
        Image($r('app.media.ic_play_line'))
          .width(13)
          .height(13)
          .fillColor(COLOR_WHITE)
        Text(formatCount(this.video.playCount))
          .fontSize(FONT_SMALL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxFontScale(1.3)
      }
      Blank()
      if (this.video.durationSec > 0) {
        Text(formatDuration(this.video.durationSec))
          .fontSize(FONT_SMALL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxFontScale(1.3)
      }
    }
    .width('100%')
    .padding({ left: 9, right: 9, bottom: 8 })
  }

  @Builder
  corner() {
    Row() {
      if (this.badge.text.length > 0) {
        Row({ space: 4 }) {
          if (this.badge.onNas) {
            Row()
              .width(6)
              .height(6)
              .borderRadius(3)
              .backgroundColor(COLOR_CYAN)
          }
          Text(this.badge.text)
            .fontSize(FONT_TINY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_WHITE)
            .maxLines(1)
            .maxFontScale(1.3)
        }
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .borderRadius(RADIUS_TAG)
        .backgroundColor(COLOR_SCRIM_DEEP)
        .margin({ left: 8, top: 9 })
        .transition(POP)
      }
      Blank()
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Stack() {
          LikeIcon({ liked: likes.isLiked(this.video), iconSize: 19, outlined: true })
        }
        .width(32)
        .height(32)
        .borderRadius(16)
        .backgroundColor(COLOR_SCRIM)
      }
      .width(TOUCH_SIZE)
      .height(TOUCH_SIZE)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .clickEffect(PRESS_ICON)
      .accessibilityText(likes.isLiked(this.video) ? '取消喜欢' : '喜欢')
      .onClick(() => {
        if (!likes.isLiked(this.video)) {
          Haptics.pop();
        }
        likes.toggle(this.video);
      })
    }
    .width('100%')
    .height('100%')
    .alignItems(VerticalAlign.Top)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  selection() {
    Stack({ alignContent: Alignment.TopEnd }) {
      if (this.checked) {
        Row()
          .width('100%')
          .height('100%')
          .backgroundColor('#33FE2C55')
          .border({ width: 2, color: COLOR_ACCENT, radius: RADIUS_COVER })
          .transition(FADE_FAST)
        Image($r('app.media.ic_check_circle'))
          .width(26)
          .height(26)
          .fillColor(COLOR_ACCENT)
          .backgroundColor(COLOR_WHITE)
          .borderRadius(13)
          .margin(9)
          .transition(POP)
      } else {
        Image($r('app.media.ic_circle'))
          .width(26)
          .height(26)
          .fillColor(COLOR_WHITE)
          .backgroundColor(COLOR_SCRIM)
          .borderRadius(13)
          .margin(9)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Column() {
      Column() {
        this.cover()
      }
      .width('100%')
      .borderRadius(RADIUS_COVER)
      .geometryTransition(coverId(this.list, this.video), { follow: false })
      .clickEffect(PRESS_CARD)
      .accessibilityGroup(this.selecting)
      .accessibilityText(this.selecting ?
        `${videoTitle(this.video)}，${this.checked ? '已选中' : '未选中'}` : `播放 ${videoTitle(this.video)}`)
      .onAreaChange((_before: Area, after: Area) => {
        this.coverWidth = Math.max(80, Number(after.width));
      })
      .onClick(() => {
        this.tap();
      })
      .gesture(LongPressGesture({ duration: 360 }).onAction(() => {
        this.startPreview();
      }))
      .onTouch((event: TouchEvent) => {
        this.touched(event);
      })

      Row() {
        Column({ space: 2 }) {
          Text(videoTitle(this.video))
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.caption.length > 0) {
            Text(this.caption)
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .padding({ left: 2, top: 8, bottom: 8 })
        .onClick(() => {
          this.tap();
        })
        .gesture(LongPressGesture({ duration: 360 }).onAction(() => {
          if (!this.selecting) {
            Haptics.heavy();
            this.onSelect();
          }
        }))

        if (!this.selecting) {
          ToolButton({
            icon: $r('app.media.ic_more'),
            label: `${videoTitle(this.video)} 的更多操作`,
            tint: COLOR_MUTED,
            iconSize: 18,
            onTap: () => {
              this.onMore();
            }
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .scale(this.selecting && this.checked ? { x: 0.96, y: 0.96 } : { x: 1, y: 1 })
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
  }
}
