import { appNav, MainTab, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { notices } from '../../common/Notices';
import { DownloadStage } from '../../model/Download';
import { NasTask, NasTaskStatus } from '../../model/Nas';
import { AuthorRelation, isOnline, VideoItem, videoTitle } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { library } from '../../service/Library';
import { nasServer } from '../../service/NasServer';
import { records } from '../../service/Records';
import { sources } from '../../service/Sources';
import { systemBridge } from '../../service/SystemBridge';
import { Haptics } from '../motion/Haptics';
import { PRESS_ICON, staggerRise } from '../motion/Motion';
import { COLOR_ACCENT_INK, COLOR_DANGER, COLOR_FILL, COLOR_INK, COLOR_MUTED, FONT_TINY } from '../Theme';
import { ActionRow } from '../ui/Rows';
import { SheetBody } from '../ui/Sheets';
import { AlbumPicker } from './AlbumPicker';

/** 面板顶部的圆形快捷操作 */
@ComponentV2
export struct QuickAction {
  @Param @Require icon: Resource;
  @Param @Require label: string;
  @Param active: boolean = false;
  @Param usable: boolean = true;
  @Param order: number = 0;
  @Event onTap: () => void = () => {
  };

  build() {
    Column({ space: 7 }) {
      Column() {
        Image(this.icon)
          .width(24)
          .height(24)
          .fillColor(this.active ? COLOR_ACCENT_INK : COLOR_INK)
      }
      .width(54)
      .height(54)
      .borderRadius(27)
      .backgroundColor(COLOR_FILL)
      .justifyContent(FlexAlign.Center)

      Text(this.label)
        .fontSize(FONT_TINY)
        .lineHeight(15)
        .fontColor(COLOR_MUTED)
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(72)
    .padding({ top: 4, bottom: 4 })
    .opacity(this.usable ? 1 : 0.4)
    .enabled(this.usable)
    .clickEffect(PRESS_ICON)
    .transition(staggerRise(this.order))
    .accessibilityGroup(true)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * 视频的「更多」面板。下载、收藏、作者、原帖都在这里，按视频的来源和状态只显示能用的项。
 * 删除本地文件、移出合集等只属于某个列表的操作，用尾随闭包追加在最后。
 */
@ComponentV2
export struct VideoMenu {
  @Param @Require video: VideoItem;
  /** 所在页面支持多选 */
  @Param selectable: boolean = false;
  /** 所在页面支持「只看这位作者」 */
  @Param filterable: boolean = false;
  @BuilderParam extra: () => void = this.noExtra;
  @Event onClose: () => void = () => {
  };
  @Event onSelect: () => void = () => {
  };
  @Event onAuthor: (handle: string) => void = () => {
  };
  @Local private choosingAlbum: boolean = false;

  @Builder
  noExtra() {
  }

  private phoneIcon(): Resource {
    const stage: DownloadStage = downloads.stateOf(this.video).stage;
    if (stage === DownloadStage.SAVED) {
      return $r('app.media.ic_check');
    }
    if (stage === DownloadStage.RUNNING || stage === DownloadStage.WAITING) {
      return $r('app.media.ic_pause_fill');
    }
    return stage === DownloadStage.FAILED ? $r('app.media.ic_refresh') : $r('app.media.ic_download');
  }

  private phoneLabel(): string {
    const stage: DownloadStage = downloads.stateOf(this.video).stage;
    if (stage === DownloadStage.NEW) {
      return '下载到手机';
    }
    if (stage === DownloadStage.SAVED) {
      return '查看下载';
    }
    if (stage === DownloadStage.PAUSED) {
      return '继续下载';
    }
    return stage === DownloadStage.FAILED ? '重试下载' : '暂停下载';
  }

  private nasTask(): NasTask | null {
    const task: NasTask | null = nasServer.taskOf(this.video);
    return task !== null && (task.status === NasTaskStatus.PENDING || task.status === NasTaskStatus.RUNNING) ?
      task : null;
  }

  private toPhone(): void {
    if (downloads.stateOf(this.video).stage === DownloadStage.SAVED) {
      this.onClose();
      appNav.switchTab(MainTab.DOWNLOADS, this.video.id);
      return;
    }
    downloads.act(this.video);
    this.onClose();
  }

  private toNas(): void {
    const task: NasTask | null = this.nasTask();
    this.onClose();
    if (task !== null) {
      appNav.openWithId(Routes.NAS_TASKS, task.id);
    } else {
      nasServer.send(this.video);
    }
  }

  private async findSource(): Promise<void> {
    try {
      await sources.resolveLinks(this.video);
      notices.show('已补全原帖与作者');
    } catch (e) {
      notices.show(errorText(e, '没有找到原帖'));
    }
  }

  private relate(relation: AuthorRelation): void {
    records.setRelation(this.video.author, relation);
    this.onClose();
  }

  @Builder
  quick() {
    Scroll() {
      Row({ space: 2 }) {
        if (isOnline(this.video)) {
          QuickAction({
            icon: this.phoneIcon(),
            label: this.phoneLabel(),
            order: 0,
            onTap: () => {
              this.toPhone();
            }
          })
        }
        if (nasServer.mediaKeyOf(this.video).length > 0) {
          QuickAction({ icon: $r('app.media.ic_nas'), label: 'NAS 已有', order: 1, usable: false })
        } else if (nasServer.canSend(this.video)) {
          QuickAction({
            icon: $r('app.media.ic_cloud_down'),
            label: this.nasTask() === null ? '下载到 NAS' : '查看 NAS 任务',
            order: 1,
            onTap: () => {
              this.toNas();
            }
          })
        }
        QuickAction({
          icon: $r('app.media.ic_later'),
          label: library.isLater(this.video) ? '移出稍后再看' : '稍后再看',
          active: library.isLater(this.video),
          order: 2,
          onTap: () => {
            Haptics.pop();
            library.toggleLater(this.video);
          }
        })
        QuickAction({
          icon: library.isCollected(this.video) ? $r('app.media.ic_star') : $r('app.media.ic_star_line'),
          label: library.isCollected(this.video) ? '已收藏' : '收藏',
          active: library.isCollected(this.video),
          order: 3,
          onTap: () => {
            this.choosingAlbum = true;
          }
        })
        QuickAction({
          icon: $r('app.media.ic_share'),
          label: '分享',
          order: 4,
          onTap: () => {
            this.onClose();
            systemBridge.shareVideo(this.video);
          }
        })
        if (this.selectable) {
          QuickAction({
            icon: $r('app.media.ic_select'),
            label: '批量选择',
            order: 5,
            onTap: () => {
              this.onClose();
              this.onSelect();
            }
          })
        }
      }
      .padding({ left: 14, right: 14 })
      .alignItems(VerticalAlign.Top)
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    .align(Alignment.Start)
  }

  @Builder
  rows() {
    if (this.video.author.length > 0) {
      if (this.filterable) {
        ActionRow({
          icon: $r('app.media.ic_person_search'),
          label: `只看 @${this.video.author}`,
          onTap: () => {
            this.onClose();
            this.onAuthor(this.video.author);
          }
        })
      }
      if (records.relation(this.video.author) === AuthorRelation.FOLLOW) {
        ActionRow({
          icon: $r('app.media.ic_check'),
          label: `取消关注 @${this.video.author}`,
          onTap: () => {
            this.relate(AuthorRelation.NONE);
          }
        })
      } else {
        ActionRow({
          icon: $r('app.media.ic_person_add'),
          label: `关注 @${this.video.author}`,
          onTap: () => {
            this.relate(AuthorRelation.FOLLOW);
          }
        })
      }
    }
    if (this.video.sourceUrl.length > 0) {
      ActionRow({
        icon: $r('app.media.ic_external'),
        label: '打开原帖',
        onTap: () => {
          this.onClose();
          systemBridge.openLink(this.video.sourceUrl);
        }
      })
    } else if (sources.canResolveLinks(this.video)) {
      ActionRow({
        icon: $r('app.media.ic_link'),
        label: sources.resolvingIds.includes(this.video.id) ? '正在查询原帖' : '查询原帖',
        busy: sources.resolvingIds.includes(this.video.id),
        onTap: () => {
          this.findSource();
        }
      })
    }
    if (this.video.authorUrl.length > 0) {
      ActionRow({
        icon: $r('app.media.ic_profile'),
        label: '作者主页',
        onTap: () => {
          this.onClose();
          systemBridge.openLink(this.video.authorUrl);
        }
      })
    }
    if (this.video.author.length > 0 && records.relation(this.video.author) !== AuthorRelation.BLOCK) {
      ActionRow({
        icon: $r('app.media.ic_block'),
        label: `屏蔽 @${this.video.author}`,
        ink: COLOR_DANGER,
        onTap: () => {
          this.relate(AuthorRelation.BLOCK);
        }
      })
    }
    if (isOnline(this.video)) {
      ActionRow({
        icon: records.flags(this.video).ignored ? $r('app.media.ic_eye') : $r('app.media.ic_eye_off'),
        label: records.flags(this.video).ignored ? '恢复显示' : '不感兴趣',
        onTap: () => {
          this.onClose();
          if (records.flags(this.video).ignored) {
            records.restoreIgnored(this.video);
          } else {
            records.ignore(this.video);
          }
        }
      })
    }
    this.extra()
  }

  build() {
    Column() {
      if (this.choosingAlbum) {
        SheetBody({ title: '收藏到合集' }) {
          AlbumPicker({
            videos: [this.video],
            onDone: () => {
              this.onClose();
            }
          })
        }
      } else {
        SheetBody({ title: videoTitle(this.video) }) {
          this.quick()
          Column() {
            this.rows()
          }
          .width('100%')
          .margin({ top: 10 })
        }
      }
    }
    .width('100%')
  }
}
