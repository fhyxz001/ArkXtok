import { formatDuration } from '../../common/Format';
import { VideoItem, videoTitle } from '../../model/Video';
import { watchHistory } from '../../service/WatchHistory';
import { PRESS_CARD } from '../motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_CARD,
  COLOR_CYAN,
  COLOR_INK,
  COLOR_MUTED,
  COLOR_SCRIM_DEEP,
  COLOR_WHITE,
  COLOR_WHITE_30,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TINY,
  RADIUS_CARD,
  RADIUS_COVER,
  RADIUS_TAG
} from '../Theme';
import { splitHits, TextPiece } from './TextHits';
import { coverId } from './VideoCard';
import { VideoPoster } from './VideoPoster';

/** 列表里的一行视频：小封面 + 两行文字 + 右侧操作 */
@ComponentV2
export struct VideoRow {
  @Param @Require video: VideoItem;
  @Param @Require list: string;
  @Param caption: string = '';
  /** 需要高亮的搜索词 */
  @Param words: string[] = [];
  /** 说明文字用提示色，例如下载失败的原因 */
  @Param captionInk: ResourceColor = COLOR_MUTED;
  @BuilderParam trailing: () => void = this.noTrailing;
  @Event onPlay: () => void = () => {
  };

  @Builder
  noTrailing() {
  }

  @Computed
  get watched(): number {
    return Math.min(1, watchHistory.progress(this.video));
  }

  build() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        VideoPoster({ video: this.video, markSize: 20 })
        if (this.video.durationSec > 0) {
          Text(formatDuration(this.video.durationSec))
            .fontSize(FONT_TINY)
            .fontColor(COLOR_WHITE)
            .maxFontScale(1.2)
            .backgroundColor(COLOR_SCRIM_DEEP)
            .borderRadius(RADIUS_TAG)
            .padding({ left: 4, right: 4, top: 1, bottom: 1 })
            .margin(4)
        }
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
      }
      .width(66)
      .height(88)
      .borderRadius(RADIUS_COVER)
      .clip(true)
      .geometryTransition(coverId(this.list, this.video), { follow: false })

      Column({ space: 4 }) {
        Text() {
          ForEach(splitHits(videoTitle(this.video), this.words), (piece: TextPiece) => {
            Span(piece.text)
              .fontColor(piece.hit ? COLOR_ACCENT_INK : COLOR_INK)
          }, (piece: TextPiece, index: number) => `${index}:${piece.hit}:${piece.text}`)
        }
        .fontSize(FONT_LABEL)
        .lineHeight(20)
        .fontWeight(FontWeight.Medium)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.caption.length > 0) {
          Text() {
            ForEach(splitHits(this.caption, this.words), (piece: TextPiece) => {
              Span(piece.text)
                .fontColor(piece.hit ? COLOR_ACCENT_INK : this.captionInk)
            }, (piece: TextPiece, index: number) => `${index}:${piece.hit}:${piece.text}`)
          }
          .fontSize(FONT_SMALL)
          .lineHeight(17)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      this.trailing()
    }
    .width('100%')
    .padding({ left: 10, right: 6, top: 10, bottom: 10 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .onClick(() => {
      this.onPlay();
    })
  }
}
