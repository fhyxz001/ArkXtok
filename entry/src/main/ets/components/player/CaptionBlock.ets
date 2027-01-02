import { appNav, Routes } from '../../common/AppNav';
import { formatCount, formatRelativeTime } from '../../common/Format';
import { VideoItem, VideoOrigin } from '../../model/Video';
import { nasServer } from '../../service/NasServer';
import { systemBridge } from '../../service/SystemBridge';
import { DUR_NORMAL, EASE_OUT } from '../motion/Motion';
import {
  COLOR_CYAN,
  COLOR_WHITE,
  COLOR_WHITE_82,
  FONT_BODY,
  FONT_CHANNEL,
  FONT_SMALL,
  FONT_TINY,
  RADIUS_TAG,
  VIDEO_TEXT_SHADOW
} from '../Theme';
import { PlayerSlot } from './PlayerSession';

const TITLE_LINE_HEIGHT: number = 21;
const COLLAPSED_LINES: number = 2;

/** 左下角信息：作者、标题（可展开）、来源标记。点作者进主页，长按复制 */
@ComponentV2
export struct CaptionBlock {
  @Param @Require slot: PlayerSlot;
  /** 展开后标题最多占多高 */
  @Param maxTitleHeight: number = 260;
  @Param expanded: boolean = false;
  @Event onExpand: (expanded: boolean) => void = (_expanded: boolean) => {
  };
  @Local private overflow: boolean = false;
  private measuredWidth: number = 0;
  private measuredTitle: string = '';

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private authorText(): string {
    const video: VideoItem = this.video();
    if (video.author.length > 0) {
      return `@${video.author}`;
    }
    if (this.slot.isAlbum()) {
      return '图片合集';
    }
    if (video.origin === VideoOrigin.LOCAL) {
      return '本地视频';
    }
    return video.origin === VideoOrigin.ONLINE ? '在线视频' : 'NAS 视频';
  }

  private onNas(): boolean {
    return this.video().origin === VideoOrigin.ONLINE && nasServer.mediaKeyOf(this.video()).length > 0;
  }

  /** 标题超过两行才显示「展开」 */
  private measure(width: number): void {
    const title: string = this.video().title;
    if (width <= 0 || (width === this.measuredWidth && title === this.measuredTitle)) {
      return;
    }
    this.measuredWidth = width;
    this.measuredTitle = title;
    this.overflow = this.textHeight(title, width, 200) > this.textHeight(title, width, COLLAPSED_LINES) + 1;
  }

  private textHeight(title: string, width: number, lines: number): number {
    const size: SizeOptions = this.getUIContext().getMeasureUtils().measureTextSize({
      textContent: title,
      constraintWidth: width,
      fontSize: FONT_BODY,
      lineHeight: TITLE_LINE_HEIGHT,
      maxLines: lines
    });
    return size.height === undefined ? 0 : Number(size.height);
  }

  build() {
    Column({ space: 6 }) {
      if (this.onNas()) {
        Row({ space: 4 }) {
          Image($r('app.media.ic_nas'))
            .width(12)
            .height(12)
            .fillColor(COLOR_CYAN)
          Text('NAS 已有')
            .fontSize(FONT_TINY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_WHITE)
        }
        .padding({ left: 7, right: 8, top: 4, bottom: 4 })
        .borderRadius(RADIUS_TAG)
        .backgroundColor('#4D000000')
        .accessibilityGroup(true)
      }

      Row() {
        Text(this.authorText())
          .fontSize(FONT_CHANNEL - 1)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .textShadow(VIDEO_TEXT_SHADOW)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
        if (formatRelativeTime(this.video().postedAt, Date.now()).length > 0) {
          Text(` · ${formatRelativeTime(this.video().postedAt, Date.now())}`)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_WHITE_82)
            .textShadow(VIDEO_TEXT_SHADOW)
            .maxLines(1)
        }
      }
      .constraintSize({ minHeight: 30 })
      .gesture(
        LongPressGesture({ duration: 400 })
          .onAction(() => {
            if (this.video().author.length > 0) {
              systemBridge.copy(`@${this.video().author}`, '作者账号');
            }
          })
      )
      .onClick(() => {
        if (this.video().author.length > 0) {
          appNav.openWithId(Routes.AUTHOR, this.video().author);
        }
      })

      if (this.video().title.length > 0) {
        Column({ space: 2 }) {
          Scroll() {
            Text(this.video().title)
              .fontSize(FONT_BODY)
              .lineHeight(TITLE_LINE_HEIGHT)
              .fontColor(COLOR_WHITE)
              .textShadow(VIDEO_TEXT_SHADOW)
              .maxLines(this.expanded ? 200 : COLLAPSED_LINES)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .onAreaChange((_before: Area, after: Area) => {
                this.measure(Number(after.width));
              })
          }
          .width('100%')
          .constraintSize({ maxHeight: this.maxTitleHeight })
          .scrollBar(BarState.Off)
          .scrollable(this.expanded ? ScrollDirection.Vertical : ScrollDirection.None)
          .edgeEffect(EdgeEffect.None)

          if (this.overflow) {
            Text(this.expanded ? '收起' : '展开')
              .fontSize(FONT_BODY - 1)
              .fontWeight(FontWeight.Bold)
              .fontColor(COLOR_WHITE)
              .textShadow(VIDEO_TEXT_SHADOW)
              .padding({ top: 2, bottom: 2, right: 12 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
        .gesture(
          LongPressGesture({ duration: 400 })
            .onAction(() => {
              systemBridge.copy(this.video().title, '标题');
            })
        )
        .onClick(() => {
          if (this.overflow) {
            this.onExpand(!this.expanded);
          }
        })
      }

      if (this.video().playCount >= 0) {
        Row({ space: 4 }) {
          Image($r('app.media.ic_play_line'))
            .width(12)
            .height(12)
            .fillColor(COLOR_WHITE_82)
          Text(`${formatCount(this.video().playCount)} 次播放`)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_WHITE_82)
            .textShadow(VIDEO_TEXT_SHADOW)
        }
        .accessibilityGroup(true)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    // 文字之间的空白仍归画面手势，点这里照样能暂停。
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
