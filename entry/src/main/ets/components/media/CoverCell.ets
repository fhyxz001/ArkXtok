import { formatCount, formatDuration, formatPosition } from '../../common/Format';
import { WatchRecord } from '../../model/Library';
import { VideoItem, VideoOrigin, videoTitle } from '../../model/Video';
import { watchHistory } from '../../service/WatchHistory';
import { Haptics } from '../motion/Haptics';
import { DUR_NORMAL, EASE_OUT, FADE_FAST, POP, PRESS_CARD } from '../motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_CYAN,
  COLOR_SCRIM,
  COLOR_WHITE,
  COLOR_WHITE_30,
  FONT_SMALL
} from '../Theme';
import { coverId } from './VideoCard';
import { VideoPoster } from './VideoPoster';

/** 「我」的三列封面墙：只有画面和一个最有用的数字 */
@ComponentV2
export struct CoverCell {
  @Param @Require video: VideoItem;
  @Param @Require list: string;
  @Param selecting: boolean = false;
  @Param checked: boolean = false;
  @Event onPlay: () => void = () => {
  };
  @Event onHold: () => void = () => {
  };
  @Event onSelect: () => void = () => {
  };

  /** 续播位置 → 播放数 → 时长 → 来源 */
  private label(): string {
    const record: WatchRecord | null = watchHistory.find(this.video);
    if (record !== null && watchHistory.resumePosition(this.video) > 0) {
      return formatPosition(record.positionMs);
    }
    if (this.video.playCount >= 0) {
      return formatCount(this.video.playCount);
    }
    if (this.video.durationSec > 0) {
      return formatDuration(this.video.durationSec);
    }
    if (this.video.origin === VideoOrigin.LOCAL) {
      return '本地';
    }
    if (this.video.origin !== VideoOrigin.ONLINE) {
      return 'NAS';
    }
    return this.video.author.length > 0 ? `@${this.video.author}` : '';
  }

  @Computed
  get watched(): number {
    return Math.min(1, watchHistory.progress(this.video));
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      VideoPoster({ video: this.video, markSize: 22 })
      Column()
        .width('100%')
        .height(52)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0], ['#B8000000', 1]]
        })
      Row({ space: 3 }) {
        Image($r('app.media.ic_play_line'))
          .width(13)
          .height(13)
          .fillColor(COLOR_WHITE)
        Text(this.label())
          .fontSize(FONT_SMALL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxLines(1)
          .maxFontScale(1.3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .padding(7)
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
        Stack({ alignContent: Alignment.TopEnd }) {
          if (this.checked) {
            Row()
              .width('100%')
              .height('100%')
              .backgroundColor('#40FE2C55')
              .transition(FADE_FAST)
            Image($r('app.media.ic_check_circle'))
              .width(24)
              .height(24)
              .fillColor(COLOR_ACCENT)
              .backgroundColor(COLOR_WHITE)
              .borderRadius(12)
              .margin(7)
              .transition(POP)
          } else {
            Image($r('app.media.ic_circle'))
              .width(24)
              .height(24)
              .fillColor(COLOR_WHITE)
              .backgroundColor(COLOR_SCRIM)
              .borderRadius(12)
              .margin(7)
          }
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .aspectRatio(0.75)
    .clip(true)
    .geometryTransition(coverId(this.list, this.video), { follow: false })
    .scale(this.selecting && this.checked ? { x: 0.94, y: 0.94 } : { x: 1, y: 1 })
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .accessibilityText(this.selecting ?
      `${videoTitle(this.video)}，${this.checked ? '已选中' : '未选中'}` : `播放 ${videoTitle(this.video)}`)
    .onClick(() => {
      if (this.selecting) {
        Haptics.tick();
        this.onSelect();
      } else {
        this.onPlay();
      }
    })
    .gesture(LongPressGesture({ duration: 360 }).onAction(() => {
      if (!this.selecting) {
        Haptics.heavy();
        this.onHold();
      }
    }))
  }
}
