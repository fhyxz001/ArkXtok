import { appNav, Routes } from '../../common/AppNav';
import { formatCount } from '../../common/Format';
import { errorText } from '../../common/AppError';
import { notices } from '../../common/Notices';
import { DownloadStage, DownloadState } from '../../model/Download';
import { NasTask, NasTaskStatus } from '../../model/Nas';
import { AuthorRelation, isOnline, VideoItem } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { library } from '../../service/Library';
import { likes } from '../../service/Likes';
import { nasServer } from '../../service/NasServer';
import { records } from '../../service/Records';
import { sources } from '../../service/Sources';
import { systemBridge } from '../../service/SystemBridge';
import { Haptics } from '../motion/Haptics';
import { LikeIcon } from '../motion/LikeButton';
import { PRESS_ICON, SPRING_POP } from '../motion/Motion';
import { COLOR_CYAN, COLOR_GOLD, COLOR_HEART, COLOR_WHITE, COLOR_WHITE_30, FONT_SMALL, VIDEO_TEXT_SHADOW } from '../Theme';
import { PlayerPanel } from './PlayerPanel';
import { PlayerSlot } from './PlayerSession';
import { ShadedIcon } from './ShadedIcon';

const RAIL_WIDTH: number = 60;
const ICON: number = 34;

/** 右侧操作栏：头像与关注、喜欢、原帖、书签、下载、分享、更多 */
@ComponentV2
export struct ActionRail {
  @Param @Require slot: PlayerSlot;
  /** 可用高度较小时收紧间距 */
  @Param compact: boolean = false;
  @Event onPanel: (panel: PlayerPanel) => void = (_panel: PlayerPanel) => {
  };

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private likeLabel(): string {
    const video: VideoItem = this.video();
    const liked: boolean = likes.isLiked(video);
    if (video.favoriteCount < 0) {
      return liked ? '已赞' : '点赞';
    }
    return `${video.likesEstimated ? '约' : ''}${formatCount(video.favoriteCount + (liked ? 1 : 0))}`;
  }

  private postLabel(): string {
    const video: VideoItem = this.video();
    if (video.sourceUrl.length === 0) {
      return sources.resolvingIds.includes(video.id) ? '查询中' : '原帖';
    }
    return video.commentCount >= 0 ? formatCount(video.commentCount) : '原帖';
  }

  private openPost(): void {
    const video: VideoItem = this.video();
    if (video.sourceUrl.length > 0) {
      systemBridge.openLink(video.sourceUrl);
      return;
    }
    if (sources.resolvingIds.includes(video.id)) {
      return;
    }
    sources.resolveLinks(video).then(() => {
      notices.show('已找到原帖，再点一次打开');
    }).catch((error: Error) => {
      notices.show(errorText(error, '没有找到原帖'));
    });
  }

  build() {
    Column({ space: this.compact ? 8 : 15 }) {
      if (this.video().author.length > 0) {
        AuthorBadge({ handle: this.video().author })
      }

      Column({ space: 2 }) {
        LikeIcon({ liked: likes.isLiked(this.video()), iconSize: ICON, shaded: true })
        RailLabel({ content: this.likeLabel() })
      }
      .width(RAIL_WIDTH)
      .clickEffect(PRESS_ICON)
      .accessibilityGroup(true)
      .accessibilityText(`${likes.isLiked(this.video()) ? '取消喜欢' : '喜欢'}，${this.likeLabel()}`)
      .onClick(() => {
        Haptics.pop();
        likes.toggle(this.video());
      })

      if (this.video().sourceUrl.length > 0 || sources.canResolveLinks(this.video())) {
        Column({ space: 2 }) {
          ShadedIcon({ icon: $r('app.media.ic_comment'), extent: ICON })
          RailLabel({ content: this.postLabel() })
        }
        .width(RAIL_WIDTH)
        .clickEffect(PRESS_ICON)
        .accessibilityGroup(true)
        .accessibilityText(this.video().sourceUrl.length > 0 ? `在原帖查看评论，${this.postLabel()}` : '查询原帖链接')
        .onClick(() => {
          this.openPost();
        })
      }

      if (!this.slot.isAlbum()) {
        Column({ space: 2 }) {
          ShadedIcon({
            icon: $r('app.media.ic_star'),
            extent: ICON,
            tint: library.isCollected(this.video()) || library.marks(this.video()).length > 0 ? COLOR_GOLD : COLOR_WHITE
          })
          RailLabel({ content: library.marks(this.video()).length > 0 ? `${library.marks(this.video()).length}` : '书签' })
        }
        .width(RAIL_WIDTH)
        .clickEffect(PRESS_ICON)
        .accessibilityGroup(true)
        .accessibilityText('书签与收藏')
        .onClick(() => {
          Haptics.tick();
          this.onPanel(PlayerPanel.MARKS);
        })
      }

      if (isOnline(this.video())) {
        DownloadButton({ video: this.video(), onChoose: () => {
          this.onPanel(PlayerPanel.MORE);
        } })
      }

      if (!this.slot.isAlbum()) {
        Column({ space: 2 }) {
          ShadedIcon({ icon: $r('app.media.ic_share'), extent: ICON })
          RailLabel({ content: '分享' })
        }
        .width(RAIL_WIDTH)
        .clickEffect(PRESS_ICON)
        .accessibilityGroup(true)
        .accessibilityText('分享')
        .onClick(() => {
          systemBridge.shareVideo(this.video());
        })

        Column({ space: 2 }) {
          ShadedIcon({ icon: $r('app.media.ic_more'), extent: ICON })
          RailLabel({ content: '更多' })
        }
        .width(RAIL_WIDTH)
        .clickEffect(PRESS_ICON)
        .accessibilityGroup(true)
        .accessibilityText('更多操作')
        .onClick(() => {
          Haptics.tick();
          this.onPanel(PlayerPanel.MORE);
        })
      }
    }
    .width(RAIL_WIDTH)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

@ComponentV2
struct RailLabel {
  @Param @Require content: string;

  build() {
    Text(this.content)
      .fontSize(FONT_SMALL)
      .fontWeight(FontWeight.Medium)
      .fontColor(COLOR_WHITE)
      .maxLines(1)
      .maxFontScale(1.3)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textShadow(VIDEO_TEXT_SHADOW)
  }
}

/** 头像与关注。关注后加号变成对勾，停留片刻再收起 */
@ComponentV2
struct AuthorBadge {
  @Param @Require handle: string;
  @Local private justFollowed: boolean = false;
  private timer: number = -1;

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  private followed(): boolean {
    return records.relation(this.handle) === AuthorRelation.FOLLOW;
  }

  private follow(): void {
    if (this.followed()) {
      return;
    }
    Haptics.pop();
    this.justFollowed = true;
    records.setRelation(this.handle, AuthorRelation.FOLLOW);
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.justFollowed = false;
    }, 900);
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Text(this.handle.substring(0, 1).toUpperCase())
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_WHITE)
        .textAlign(TextAlign.Center)
        .maxFontScale(1.2)
        .width(48)
        .height(48)
        .borderRadius(24)
        .border({ width: 1.5, color: COLOR_WHITE })
        .linearGradient({ angle: 145, colors: [['#5B6673', 0], ['#1B1C23', 1]] })
        .clickEffect(PRESS_ICON)
        .accessibilityText(`作者 ${this.handle}`)
        .onClick(() => {
          appNav.openWithId(Routes.AUTHOR, this.handle);
        })
      Row() {
        Image(this.followed() ? $r('app.media.ic_check') : $r('app.media.ic_add'))
          .width(13)
          .height(13)
          .fillColor(this.followed() ? COLOR_HEART : COLOR_WHITE)
      }
      .width(22)
      .height(22)
      .borderRadius(11)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.followed() ? COLOR_WHITE : COLOR_HEART)
      .position({ x: 19, y: 37 })
      .rotate({ angle: this.followed() ? 0 : -90 })
      .scale({
        x: !this.followed() || this.justFollowed ? 1 : 0,
        y: !this.followed() || this.justFollowed ? 1 : 0
      })
      .animation({ curve: SPRING_POP })
      // 看到的圆很小，热区放大到头像下半部。
      .responseRegion({ x: -12, y: -8, width: 46, height: 38 })
      .enabled(!this.followed())
      .accessibilityText(`关注 ${this.handle}`)
      .onClick(() => {
        this.follow();
      })
    }
    .width(60)
    .height(60)
  }
}

/** 下载按钮：按默认去向派单到 NAS 或下载到手机，外圈显示进度；长按选择去向 */
@ComponentV2
struct DownloadButton {
  @Param @Require video: VideoItem;
  @Event onChoose: () => void = () => {
  };

  private toNas(): boolean {
    return nasServer.prefersNas(this.video);
  }

  private onNas(): boolean {
    return nasServer.mediaKeyOf(this.video).length > 0;
  }

  /** 0 ~ 100；不在下载时为 -1 */
  private percent(): number {
    if (this.toNas()) {
      const task: NasTask | null = nasServer.taskOf(this.video);
      if (task === null || task.status !== NasTaskStatus.RUNNING) {
        return -1;
      }
      return task.progress < 0 ? 0 : task.progress * 100;
    }
    const state: DownloadState = downloads.stateOf(this.video);
    return state.stage === DownloadStage.RUNNING || state.stage === DownloadStage.PAUSED ? state.percent : -1;
  }

  private done(): boolean {
    return this.toNas() ? this.onNas() : downloads.stateOf(this.video).stage === DownloadStage.SAVED;
  }

  private text(): string {
    if (!this.toNas()) {
      return downloads.stateOf(this.video).label;
    }
    if (this.onNas()) {
      return '已在 NAS';
    }
    const task: NasTask | null = nasServer.taskOf(this.video);
    if (task === null || task.status === NasTaskStatus.CANCELED) {
      return '到 NAS';
    }
    if (task.status === NasTaskStatus.FAILED) {
      return '重试';
    }
    if (task.status === NasTaskStatus.PENDING) {
      return '排队中';
    }
    return task.progress < 0 ? '下载中' : `${Math.floor(task.progress * 100)}%`;
  }

  private tint(): string {
    return this.done() ? COLOR_CYAN : COLOR_WHITE;
  }

  build() {
    Column({ space: 2 }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.percent() >= 0) {
          Progress({ value: this.percent(), total: 100, type: ProgressType.Ring })
            .width(ICON + 4)
            .height(ICON + 4)
            .color(COLOR_CYAN)
            .backgroundColor(COLOR_WHITE_30)
            .style({ strokeWidth: 2.5 })
          Image(this.toNas() ? $r('app.media.ic_cloud_down') : $r('app.media.ic_download'))
            .width(18)
            .height(18)
            .fillColor(COLOR_WHITE)
        } else {
          ShadedIcon({
            icon: this.done() ? $r('app.media.ic_check_circle')
              : (this.toNas() ? $r('app.media.ic_cloud_down') : $r('app.media.ic_download')),
            extent: ICON - 2,
            tint: this.tint()
          })
        }
      }
      .width(ICON + 4)
      .height(ICON)
      RailLabel({ content: this.text() })
    }
    .width(RAIL_WIDTH)
    .clickEffect(PRESS_ICON)
    .accessibilityGroup(true)
    .accessibilityText(`${this.toNas() ? '下载到 NAS' : '下载到手机'}，${this.text()}`)
    .gesture(
      LongPressGesture({ duration: 400 })
        .onAction(() => {
          Haptics.heavy();
          this.onChoose();
        })
    )
    .onClick(() => {
      Haptics.tick();
      if (this.toNas()) {
        if (this.onNas()) {
          notices.show('NAS 已有这个视频');
        } else {
          nasServer.send(this.video);
        }
      } else {
        downloads.act(this.video);
      }
    })
  }
}
