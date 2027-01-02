import { appNav, MainTab } from '../../common/AppNav';
import { formatDuration, formatRelativeSeconds, formatSize, formatSpeed } from '../../common/Format';
import { downloadPercent, DownloadStatus, DownloadTask } from '../../model/Download';
import { VideoItem, VideoRecord, videoTitle } from '../../model/Video';
import { Downloads, downloads } from '../../service/Downloads';
import { PlayQueue } from '../../service/PlayQueue';
import { Records, records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { bulkToPhone } from '../../components/media/BulkActions';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton } from '../../components/media/Skeletons';
import { coverId } from '../../components/media/VideoCard';
import { VideoPoster } from '../../components/media/VideoPoster';
import { VideoRow } from '../../components/media/VideoRow';
import { Haptics } from '../../components/motion/Haptics';
import { DUR_NORMAL, EASE_OUT, FADE, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_ACCENT_INK,
  COLOR_ACCENT_TINT,
  COLOR_BORDER_STRONG,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_FEEDBACK,
  COLOR_INK,
  COLOR_MUTED,
  COLOR_ON_ACCENT,
  FONT_LABEL,
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_CARD,
  RADIUS_COVER
} from '../../components/Theme';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { ChipOption, ChipStrip } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { Cell, CellSource } from '../../components/ui/CellSource';
import { ProgressLine } from '../../components/ui/ProgressLine';

export const PHONE_TASKS: string = 'tasks';
export const PHONE_DONE: string = 'done';
export const PHONE_FAILED: string = 'failed';
export const PHONE_DELETED: string = 'deleted';

/** 手机下载的多选状态，由下载中心持有，底部操作栏也要用 */
@ObservedV2
export class PhoneSelection {
  @Trace active: boolean = false;
  /** 任务用 token，记录用视频 ID */
  @Trace ids: string[] = [];
  @Trace filter: string = PHONE_TASKS;

  enter(first: string): void {
    this.active = true;
    this.ids = first.length > 0 ? [first] : [];
    appNav.tabBarHidden = true;
  }

  leave(): void {
    if (this.active) {
      this.active = false;
      this.ids = [];
      appNav.tabBarHidden = false;
    }
  }

  toggle(id: string): void {
    this.ids = this.ids.includes(id) ? this.ids.filter((item: string): boolean => item !== id) :
      this.ids.concat([id]);
  }
}

function recordSource(): CellSource<VideoRecord> {
  return new CellSource<VideoRecord>((record: VideoRecord): string => record.video.id);
}

/** 一条下载任务。进度持续变化，所以按 token 从服务里取最新状态 */
@ComponentV2
struct TaskRow {
  @Param @Require token: string;
  @Param selecting: boolean = false;
  @Param checked: boolean = false;
  @Param highlighted: boolean = false;
  @Event onSelect: () => void = () => {
  };
  @Event onHold: () => void = () => {
  };
  @Event onMore: () => void = () => {
  };

  @Computed
  get task(): DownloadTask | null {
    const found: DownloadTask | undefined =
      downloads.tasks.find((item: DownloadTask): boolean => item.token === this.token);
    return found === undefined ? null : found;
  }

  private sizeText(task: DownloadTask): string {
    const total: string = formatSize(task.total);
    const received: string = formatSize(task.received);
    return `${received.length > 0 ? received : '0 B'} / ${total.length > 0 ? total : '未知大小'}`;
  }

  private statusText(task: DownloadTask): string {
    if (task.status === DownloadStatus.FAILED) {
      return task.error.length > 0 ? task.error : '下载失败';
    }
    if (task.status === DownloadStatus.PAUSED) {
      return '已暂停';
    }
    if (task.status === DownloadStatus.RUNNING) {
      return downloadPercent(task) >= 99 ? '即将完成' : formatSpeed(task.speed);
    }
    if (!downloads.online) {
      return settings.wifiOnly ? '等待 Wi-Fi' : '等待网络';
    }
    return '排队中';
  }

  private press(task: DownloadTask): void {
    Haptics.tick();
    if (task.status === DownloadStatus.RUNNING || task.status === DownloadStatus.WAITING) {
      downloads.pause(task.token);
    } else {
      downloads.resume(task.token);
    }
  }

  @Builder
  controls() {
    if (this.task !== null && !this.selecting) {
      if (this.task.status === DownloadStatus.RUNNING || this.task.status === DownloadStatus.WAITING) {
        ToolButton({
          icon: $r('app.media.ic_pause_fill'),
          label: '暂停',
          iconSize: 20,
          onTap: () => {
            if (this.task !== null) {
              this.press(this.task);
            }
          }
        })
      } else {
        ToolButton({
          icon: this.task.status === DownloadStatus.FAILED ? $r('app.media.ic_refresh') : $r('app.media.ic_play_fill'),
          label: this.task.status === DownloadStatus.FAILED ? '重试' : '继续',
          tint: COLOR_ACCENT_INK,
          iconSize: 20,
          onTap: () => {
            if (this.task !== null) {
              this.press(this.task);
            }
          }
        })
      }
      ToolButton({
        icon: $r('app.media.ic_more'),
        label: '更多操作',
        tint: COLOR_FAINT,
        iconSize: 18,
        onTap: () => {
          this.onMore();
        }
      })
    }
  }

  build() {
    Row({ space: 12 }) {
      if (this.task !== null) {
        if (this.selecting) {
          Image(this.checked ? $r('app.media.ic_check_circle') : $r('app.media.ic_circle'))
            .width(22)
            .height(22)
            .fillColor(this.checked ? COLOR_ACCENT : COLOR_BORDER_STRONG)
            .transition(FADE)
        }
        Column() {
          VideoPoster({ video: this.task.video, markSize: 18 })
        }
        .width(58)
        .height(76)
        .borderRadius(RADIUS_COVER)
        .clip(true)

        Column({ space: 6 }) {
          Text(videoTitle(this.task.video))
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          ProgressLine({
            value: this.task.total > 0 ? downloadPercent(this.task) / 100 : -1,
            ink: this.task.status === DownloadStatus.FAILED ? COLOR_DANGER : COLOR_FEEDBACK
          })
          Row({ space: 8 }) {
            Text(this.sizeText(this.task))
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_MUTED)
              .maxLines(1)
            Text(this.statusText(this.task))
              .fontSize(FONT_SMALL)
              .fontColor(this.task.status === DownloadStatus.FAILED ? COLOR_DANGER : COLOR_MUTED)
              .textAlign(TextAlign.End)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row() {
          this.controls()
        }
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 96 })
    .padding({ left: 10, right: this.selecting ? 12 : 0, top: 10, bottom: 10 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(this.highlighted ? COLOR_ACCENT_TINT : COLOR_CARD)
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .onClick(() => {
      if (this.selecting) {
        Haptics.tick();
        this.onSelect();
      } else {
        this.onMore();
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

/** 下载到手机：任务、已完成、失败、已删除 */
@ComponentV2
export struct PhoneDownloads {
  @Param @Require selection: PhoneSelection;
  @Param gap: number = 0;
  @Param focusId: string = '';
  @Event onTaskMenu: (token: string) => void = () => {
  };
  @Event onRecordMenu: (videoId: string) => void = () => {
  };
  @Event onSettings: () => void = () => {
  };
  @Local private queue: Downloads = downloads;
  @Local private store: Records = records;
  @Local private highlight: string = '';
  private tasks: CellSource<DownloadTask> = new CellSource<DownloadTask>((task: DownloadTask): string => task.token);
  private done: CellSource<VideoRecord> = recordSource();
  private deleted: CellSource<VideoRecord> = recordSource();
  private scroller: ListScroller = new ListScroller();
  private timer: number = -1;

  aboutToAppear(): void {
    this.onTasks();
    this.onDone();
    this.onDeleted();
    this.onFocusChange();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  private pending(): DownloadTask[] {
    return this.queue.tasks.filter((task: DownloadTask): boolean => task.status !== DownloadStatus.FAILED);
  }

  private failures(): DownloadTask[] {
    return this.queue.tasks.filter((task: DownloadTask): boolean => task.status === DownloadStatus.FAILED);
  }

  @Monitor('queue.tasks', 'selection.filter')
  onTasks(): void {
    this.tasks.update(this.selection.filter === PHONE_FAILED ? this.failures() : this.pending());
  }

  @Monitor('store.downloaded')
  onDone(): void {
    this.done.update(this.store.downloaded);
  }

  @Monitor('store.deleted')
  onDeleted(): void {
    this.deleted.update(this.store.deleted);
  }

  /** 从提示或菜单跳过来时，切到条目所在的分类并高亮 */
  @Monitor('focusId')
  onFocusChange(): void {
    if (this.focusId.length === 0) {
      return;
    }
    const id: string = this.focusId;
    const task: DownloadTask | undefined =
      this.queue.tasks.find((item: DownloadTask): boolean => item.video.id === id || item.token === id);
    let index: number = -1;
    if (task !== undefined) {
      this.selection.filter = task.status === DownloadStatus.FAILED ? PHONE_FAILED : PHONE_TASKS;
      this.onTasks();
      index = this.tasks.all().findIndex((cell: Cell<DownloadTask>): boolean => cell.key === task.token);
      this.highlight = task.token;
    } else {
      index = this.store.downloaded.findIndex((item: VideoRecord): boolean => item.video.id === id);
      if (index >= 0) {
        this.selection.filter = PHONE_DONE;
        this.highlight = id;
      }
    }
    if (index >= 0) {
      setTimeout(() => {
        this.scroller.scrollToIndex(index, false, ScrollAlign.CENTER);
      }, 80);
      clearTimeout(this.timer);
      this.timer = setTimeout(() => {
        this.highlight = '';
      }, 2600);
    }
  }

  private chips(): ChipOption[] {
    const count: (label: string, value: number) => string = (label: string, value: number): string =>
      value > 0 ? `${label} ${value}` : label;
    return [
      { id: PHONE_TASKS, label: count('任务', this.pending().length) },
      { id: PHONE_DONE, label: count('已完成', this.store.downloaded.length) },
      { id: PHONE_FAILED, label: count('失败', this.failures().length) },
      { id: PHONE_DELETED, label: '已删除' }
    ];
  }

  private summary(): string {
    const active: number =
      this.queue.tasks.filter((task: DownloadTask): boolean => task.status === DownloadStatus.RUNNING).length;
    return active > 0 ? `${active} 个下载中 · ${formatSpeed(this.queue.speed)}` : `${this.pending().length} 个任务`;
  }

  private canPause(): boolean {
    return this.pending().some((task: DownloadTask): boolean => task.status !== DownloadStatus.PAUSED);
  }

  private play(record: VideoRecord): void {
    const videos: VideoItem[] = this.store.downloaded.map((item: VideoRecord): VideoItem => item.video);
    const index: number =
      this.store.downloaded.findIndex((item: VideoRecord): boolean => item.video.id === record.video.id);
    openPlayerFrom(PlayQueue.ofVideos('已下载', videos, Math.max(0, index)),
      coverId('downloaded', record.video));
  }

  private recordCaption(record: VideoRecord): string {
    return [record.video.author.length > 0 ? `@${record.video.author}` : '', formatSize(record.video.sizeBytes),
      formatDuration(record.video.durationSec), formatRelativeSeconds(record.updatedAt, Date.now())]
      .filter((part: string): boolean => part.length > 0).join(' · ');
  }

  @Builder
  swipeEnd(token: string) {
    if (!this.selection.active) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Image($r('app.media.ic_trash'))
          .width(20)
          .height(20)
          .fillColor(COLOR_ON_ACCENT)
      }
      .width(64)
      .height('100%')
      .margin({ left: 8 })
      .borderRadius(RADIUS_CARD)
      .backgroundColor(COLOR_ACCENT)
      .accessibilityText('取消下载')
      .onClick(() => {
        confirmAction(this.getUIContext(), {
          title: '取消下载？',
          message: '会删除这个任务已下载的部分，不影响其他视频。',
          actionLabel: '取消下载',
          danger: true
        }, () => {
          downloads.cancel(token);
        });
      })
    }
  }

  @Builder
  taskList() {
    List({ space: 8, scroller: this.scroller }) {
      LazyForEach(this.tasks, (cell: Cell<DownloadTask>, index: number) => {
        ListItem() {
          TaskRow({
            token: cell.value.token,
            selecting: this.selection.active,
            checked: this.selection.ids.includes(cell.value.token),
            highlighted: this.highlight === cell.value.token,
            onSelect: () => {
              this.selection.toggle(cell.value.token);
            },
            onHold: () => {
              this.selection.enter(cell.value.token);
            },
            onMore: () => {
              this.onTaskMenu(cell.value.token);
            }
          })
        }
        .swipeAction({ end: this.swipeEnd(cell.value.token) })
        .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (cell: Cell<DownloadTask>) => cell.key)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(this.gap + 12)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .cachedCount(4)
  }

  @Builder
  doneList() {
    List({ space: 8, scroller: this.scroller }) {
      LazyForEach(this.done, (cell: Cell<VideoRecord>, index: number) => {
        ListItem() {
          Row({ space: 8 }) {
            if (this.selection.active) {
              Image(this.selection.ids.includes(cell.value.video.id) ? $r('app.media.ic_check_circle') :
                $r('app.media.ic_circle'))
                .width(22)
                .height(22)
                .fillColor(this.selection.ids.includes(cell.value.video.id) ? COLOR_ACCENT : COLOR_BORDER_STRONG)
            }
            Column() {
              VideoRow({
                video: cell.value.video,
                list: 'downloaded',
                caption: this.recordCaption(cell.value),
                onPlay: () => {
                  if (this.selection.active) {
                    Haptics.tick();
                    this.selection.toggle(cell.value.video.id);
                  } else {
                    this.play(cell.value);
                  }
                }
              }) {
                if (!this.selection.active) {
                  ToolButton({
                    icon: $r('app.media.ic_more'),
                    label: '更多操作',
                    tint: COLOR_FAINT,
                    iconSize: 18,
                    onTap: () => {
                      this.onRecordMenu(cell.value.video.id);
                    }
                  })
                }
              }
            }
            .layoutWeight(1)
            .borderRadius(RADIUS_CARD)
            .border({ width: 1, color: this.highlight === cell.value.video.id ? COLOR_ACCENT : Color.Transparent })
            .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
          }
          .width('100%')
          .gesture(LongPressGesture({ duration: 360 }).onAction(() => {
            if (!this.selection.active) {
              Haptics.heavy();
              this.selection.enter(cell.value.video.id);
            }
          }))
        }
        .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (cell: Cell<VideoRecord>) => cell.key)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(this.gap + 12)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .cachedCount(4)
  }

  @Builder
  deletedList() {
    List({ space: 8 }) {
      LazyForEach(this.deleted, (cell: Cell<VideoRecord>, index: number) => {
        ListItem() {
          VideoRow({
            video: cell.value.video,
            list: 'deleted',
            caption: `删除于 ${formatRelativeSeconds(cell.value.updatedAt, Date.now())}`,
            onPlay: () => {
              openPlayerFrom(PlayQueue.ofVideos('已删除', [cell.value.video], 0),
                coverId('deleted', cell.value.video));
            }
          }) {
            ToolButton({
              icon: $r('app.media.ic_download'),
              label: '重新下载',
              iconSize: 20,
              onTap: () => {
                bulkToPhone([cell.value.video]);
              }
            })
            ToolButton({
              icon: $r('app.media.ic_close'),
              label: '移除记录',
              tint: COLOR_FAINT,
              iconSize: 16,
              onTap: () => {
                records.removeRecord(cell.value.video.id);
              }
            })
          }
        }
        .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (cell: Cell<VideoRecord>) => cell.key)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(this.gap + 12)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .cachedCount(4)
  }

  @Builder
  summaryRow() {
    Row() {
      if (this.selection.filter === PHONE_TASKS && this.pending().length > 0) {
        Text(this.summary())
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .layoutWeight(1)
        TextAction({
          label: this.canPause() ? '全部暂停' : '全部继续',
          onTap: () => {
            if (this.canPause()) {
              downloads.pauseAll();
            } else {
              downloads.resumeAll();
            }
          }
        })
      } else if (this.selection.filter === PHONE_FAILED && this.failures().length > 0) {
        Text(`${this.failures().length} 个任务没有完成`)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .layoutWeight(1)
        TextAction({
          label: '清空',
          ink: COLOR_MUTED,
          onTap: () => {
            confirmAction(this.getUIContext(), {
              title: '清空失败任务？',
              message: '会删除这些任务已下载的部分。之后仍可以重新下载。',
              actionLabel: '清空',
              danger: true
            }, () => {
              downloads.clearFailed();
            });
          }
        })
        TextAction({
          label: '全部重试',
          onTap: () => {
            downloads.retryFailed();
            this.selection.filter = PHONE_TASKS;
          }
        })
      } else if (this.selection.filter === PHONE_DONE && this.store.downloaded.length > 0) {
        Text('视频保存在应用内，可存到图库或文件')
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .layoutWeight(1)
        TextAction({
          label: '在本地查看',
          onTap: () => {
            appNav.switchTab(MainTab.LOCAL);
          }
        })
      }
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: 4 })
  }

  @Builder
  content() {
    if (!this.queue.loaded || !this.store.loaded) {
      ListSkeleton()
    } else if (this.selection.filter === PHONE_TASKS && this.pending().length === 0) {
      EmptyView({
        icon: $r('app.media.ic_download'),
        title: '没有下载任务',
        message: '在视频的更多菜单里选「下载到手机」，退出应用后也会继续下载。',
        actionLabel: '下载设置',
        onAction: () => {
          this.onSettings();
        }
      })
    } else if (this.selection.filter === PHONE_FAILED && this.failures().length === 0) {
      EmptyView({ icon: $r('app.media.ic_check'), title: '没有失败的任务' })
    } else if (this.selection.filter === PHONE_DONE && this.store.downloaded.length === 0) {
      EmptyView({ icon: $r('app.media.ic_film'), title: '还没有下载完成的视频', message: '下载完成后可以在这里直接播放。' })
    } else if (this.selection.filter === PHONE_DELETED && this.store.deleted.length === 0) {
      EmptyView({ icon: $r('app.media.ic_trash'), title: '没有已删除的记录', message: '删除下载的视频后，会在这里保留记录。' })
    } else if (this.selection.filter === PHONE_DONE) {
      this.doneList()
    } else if (this.selection.filter === PHONE_DELETED) {
      this.deletedList()
    } else {
      this.taskList()
    }
  }

  build() {
    Column() {
      ChipStrip({
        options: this.chips(),
        activeId: this.selection.filter,
        onPick: (id: string) => {
          this.selection.leave();
          this.selection.filter = id;
        }
      })
      this.summaryRow()
      Column() {
        this.content()
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}
