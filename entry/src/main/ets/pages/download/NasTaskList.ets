import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { formatRelativeSeconds, formatSize, formatSpeed } from '../../common/Format';
import { notices } from '../../common/Notices';
import { NasFeature, NasTask, NasTaskStatus } from '../../model/Nas';
import { VideoItem } from '../../model/Video';
import { NasServer, nasServer } from '../../service/NasServer';
import { PlayQueue } from '../../service/PlayQueue';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton } from '../../components/media/Skeletons';
import { DuoLoading } from '../../components/motion/DuoLoading';
import { Haptics } from '../../components/motion/Haptics';
import { DUR_NORMAL, EASE_OUT, PRESS_CARD, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_ACCENT_TINT,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_INK,
  COLOR_MUTED,
  COLOR_ON_ACCENT,
  COLOR_SCRIM_DEEP,
  COLOR_WHITE,
  COLOR_WHITE_68,
  FONT_LABEL,
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_CARD,
  RADIUS_COVER,
  TOUCH_SIZE,
  VIDEO_PLACEHOLDER
} from '../../components/Theme';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { ChipOption, ChipStrip } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { Cell, CellSource } from '../../components/ui/CellSource';
import { ProgressLine } from '../../components/ui/ProgressLine';
import { ActionRow } from '../../components/ui/Rows';

const FILTER_ALL: string = 'all';
const FILTER_ACTIVE: string = 'active';
const FILTER_DONE: string = 'done';
const FILTER_FAILED: string = 'failed';

function running(task: NasTask): boolean {
  return task.status === NasTaskStatus.PENDING || task.status === NasTaskStatus.RUNNING;
}

function stopped(task: NasTask): boolean {
  return task.status === NasTaskStatus.FAILED || task.status === NasTaskStatus.CANCELED;
}

function inFilter(task: NasTask, filter: string): boolean {
  if (filter === FILTER_ACTIVE) {
    return running(task);
  }
  if (filter === FILTER_DONE) {
    return task.status === NasTaskStatus.SUCCESS;
  }
  return filter === FILTER_FAILED ? stopped(task) : true;
}

function statusText(task: NasTask): string {
  if (task.status === NasTaskStatus.PENDING) {
    return '排队中';
  }
  const total: string = formatSize(task.total);
  if (task.status === NasTaskStatus.RUNNING) {
    const parts: string[] = [task.progress >= 0 ? `${Math.floor(task.progress * 100)}%` : '下载中'];
    if (task.received > 0) {
      parts.push(total.length > 0 ? `${formatSize(task.received)} / ${total}` : formatSize(task.received));
    }
    if (task.speed > 0) {
      parts.push(formatSpeed(task.speed));
    }
    return parts.join(' · ');
  }
  if (task.status === NasTaskStatus.FAILED) {
    return task.error.length > 0 ? `失败：${task.error}` : '下载失败';
  }
  return [task.status === NasTaskStatus.CANCELED ? '已取消' : '已完成', total,
    formatRelativeSeconds(task.updatedAt, Date.now())].filter((part: string): boolean => part.length > 0).join(' · ');
}

/** 一条 NAS 任务。进度一直在变，所以按 id 从服务里取最新状态，不靠外层刷新 */
@ComponentV2
struct NasTaskRow {
  @Param @Require taskId: string;
  @Param highlighted: boolean = false;
  @Event onPlay: () => void = () => {
  };
  @Local private busy: boolean = false;

  @Computed
  get task(): NasTask | null {
    const found: NasTask | undefined = nasServer.tasks.find((item: NasTask): boolean => item.id === this.taskId);
    return found === undefined ? null : found;
  }

  private async run(action: () => Promise<void>, fallback: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await action();
    } catch (e) {
      notices.show(errorText(e, fallback));
    } finally {
      this.busy = false;
    }
  }

  private cancel(): void {
    confirmAction(this.getUIContext(), {
      title: '取消 NAS 下载？',
      message: '未完成的临时文件会从 NAS 上清理。',
      actionLabel: '取消下载',
      danger: true
    }, () => {
      this.run((): Promise<void> => nasServer.cancelTask(this.taskId), '取消失败，请重试');
    });
  }

  @Builder
  cover() {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.ic_nas'))
        .width(20)
        .height(20)
        .fillColor(COLOR_WHITE_68)
      if (this.task !== null && this.task.coverUrl.length > 0) {
        Image(this.task.coverUrl)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .autoResize(true)
          .draggable(false)
      }
      if (this.task !== null && this.task.playable) {
        Row() {
          Image($r('app.media.ic_play_fill'))
            .width(13)
            .height(13)
            .fillColor(COLOR_WHITE)
        }
        .width(28)
        .height(28)
        .borderRadius(14)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(COLOR_SCRIM_DEEP)
      }
    }
    .width(58)
    .height(76)
    .borderRadius(RADIUS_COVER)
    .backgroundColor(VIDEO_PLACEHOLDER)
    .clip(true)
  }

  build() {
    Row({ space: 12 }) {
      this.cover()
      if (this.task !== null) {
        Column({ space: 6 }) {
          Text(this.task.title.length > 0 ? this.task.title : this.task.id)
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.task.status === NasTaskStatus.RUNNING) {
            ProgressLine({ value: this.task.progress })
          }
          Text(statusText(this.task))
            .fontSize(FONT_SMALL)
            .lineHeight(17)
            .fontColor(this.task.status === NasTaskStatus.FAILED ? COLOR_DANGER : COLOR_MUTED)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.busy) {
          Column() {
            LoadingProgress()
              .width(20)
              .height(20)
              .color(COLOR_MUTED)
          }
          .width(TOUCH_SIZE)
        } else if (running(this.task) && nasServer.has(NasFeature.CANCEL)) {
          ToolButton({
            icon: $r('app.media.ic_close'),
            label: '取消下载',
            tint: COLOR_FAINT,
            iconSize: 18,
            onTap: () => {
              this.cancel();
            }
          })
        } else if (stopped(this.task) && nasServer.has(NasFeature.RETRY)) {
          ToolButton({
            icon: $r('app.media.ic_refresh'),
            label: '重试',
            iconSize: 20,
            onTap: () => {
              this.run((): Promise<void> => nasServer.retryTask(this.taskId), '重试失败');
            }
          })
        }
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 96 })
    .padding({ left: 10, right: 4, top: 10, bottom: 10 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(this.highlighted ? COLOR_ACCENT_TINT : COLOR_CARD)
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .clickEffect(PRESS_CARD)
    .onClick(() => {
      if (this.task !== null && this.task.playable) {
        this.onPlay();
      }
    })
  }
}

/** 下载中心与任务页会先后显示、隐藏，按使用者计数，最后一个离开才停止轮询 */
class TaskWatch {
  private static users: number = 0;

  static change(on: boolean): void {
    TaskWatch.users += on ? 1 : -1;
    nasServer.watchTasks(TaskWatch.users > 0);
  }
}

/** NAS 下载任务列表。下载中心的第二页与 NAS 任务页共用 */
@ComponentV2
export struct NasTaskList {
  /** 页面可见时才轮询 */
  @Param active: boolean = false;
  @Param gap: number = 0;
  /** 打开后要定位的任务 */
  @Param focusId: string = '';
  @Local private server: NasServer = nasServer;
  @Local private filter: string = FILTER_ALL;
  @Local private pulling: boolean = false;
  @Local private highlight: string = '';
  private source: CellSource<NasTask> = new CellSource<NasTask>((task: NasTask): string => task.id);
  private scroller: ListScroller = new ListScroller();
  private highlightTimer: number = -1;
  private located: string = '';
  private watching: boolean = false;

  aboutToAppear(): void {
    this.refill();
    this.onActive();
  }

  aboutToDisappear(): void {
    clearTimeout(this.highlightTimer);
    this.watch(false);
  }

  @Monitor('active', 'server.paired')
  onActive(): void {
    this.watch(this.active && this.server.paired);
  }

  private watch(on: boolean): void {
    if (on !== this.watching) {
      this.watching = on;
      TaskWatch.change(on);
    }
  }

  @Monitor('server.tasks', 'filter')
  refill(): void {
    this.source.update(this.server.tasks.filter((task: NasTask): boolean => inFilter(task, this.filter)));
    this.locate();
  }

  @Monitor('focusId')
  onFocusChange(): void {
    this.located = '';
    this.locate();
  }

  private locate(): void {
    if (this.focusId.length === 0 || this.located === this.focusId) {
      return;
    }
    const index: number = this.source.all().findIndex((cell: Cell<NasTask>): boolean => cell.key === this.focusId);
    if (index < 0) {
      return;
    }
    this.located = this.focusId;
    this.highlight = this.focusId;
    setTimeout(() => {
      this.scroller.scrollToIndex(index, false, ScrollAlign.CENTER);
    }, 60);
    clearTimeout(this.highlightTimer);
    this.highlightTimer = setTimeout(() => {
      this.highlight = '';
    }, 2600);
  }

  private chips(): ChipOption[] {
    const active: number = this.server.counts.pending + this.server.counts.running;
    const failed: number = this.server.counts.failed + this.server.counts.canceled;
    return [
      { id: FILTER_ALL, label: '全部' },
      { id: FILTER_ACTIVE, label: active > 0 ? `进行中 ${active}` : '进行中' },
      { id: FILTER_DONE, label: this.server.counts.success > 0 ? `已完成 ${this.server.counts.success}` : '已完成' },
      { id: FILTER_FAILED, label: failed > 0 ? `未完成 ${failed}` : '未完成' }
    ];
  }

  private play(id: string): void {
    const videos: VideoItem[] = [];
    let start: number = 0;
    for (const task of this.server.tasks) {
      const video: VideoItem | null = inFilter(task, this.filter) ? nasServer.taskVideo(task) : null;
      if (video !== null) {
        if (task.id === id) {
          start = videos.length;
        }
        videos.push(video);
      }
    }
    openPlayerFrom(PlayQueue.ofVideos('NAS 下载', videos, start), '');
  }

  private async retryAll(): Promise<void> {
    const targets: NasTask[] = this.server.tasks.filter((task: NasTask): boolean => stopped(task));
    let failed: number = 0;
    for (const task of targets) {
      try {
        await nasServer.retryTask(task.id);
      } catch (e) {
        failed++;
      }
    }
    notices.show(failed === 0 ? `已重新提交 ${targets.length} 个任务` : `${failed} 个任务重试失败`);
  }

  private clearEnded(): void {
    const targets: NasTask[] = this.server.tasks.filter((task: NasTask): boolean => !running(task));
    confirmAction(this.getUIContext(), {
      title: `清除 ${targets.length} 条任务记录？`,
      message: '只清除记录，不会删除 NAS 上的视频文件。',
      actionLabel: '清除',
      danger: false
    }, () => {
      this.removeAll(targets);
    });
  }

  private async removeAll(targets: NasTask[]): Promise<void> {
    let failed: number = 0;
    for (const task of targets) {
      try {
        await nasServer.deleteTask(task.id);
      } catch (e) {
        failed++;
      }
    }
    notices.show(failed === 0 ? '已清除' : `${failed} 条记录清除失败`);
  }

  private async remove(id: string): Promise<void> {
    try {
      await nasServer.deleteTask(id);
    } catch (e) {
      notices.show(errorText(e, '移除失败，请重试'));
    }
  }

  private async pull(): Promise<void> {
    this.pulling = true;
    try {
      await nasServer.refreshTasks();
    } catch (e) {
      // 失败原因由 tasksError 显示。
    } finally {
      this.pulling = false;
    }
  }

  private ended(): boolean {
    return this.server.tasks.some((task: NasTask): boolean => !running(task));
  }

  private swipeable(task: NasTask): boolean {
    return !running(task) && this.server.has(NasFeature.DELETE);
  }

  @Builder
  swipeEnd(id: string, removable: boolean) {
    if (removable) {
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
      .accessibilityText('移除任务记录')
      .onClick(() => {
        Haptics.tick();
        this.remove(id);
      })
    }
  }

  @Builder
  pullHead() {
    Column() {
      DuoLoading({ ballSize: 10 })
    }
    .width('100%')
    .constraintSize({ minHeight: 32 })
    .justifyContent(FlexAlign.Center)
    .clip(true)
  }

  @Builder
  list() {
    Refresh({ refreshing: this.pulling, builder: this.pullHead() }) {
      List({ space: 8, scroller: this.scroller }) {
        LazyForEach(this.source, (cell: Cell<NasTask>, index: number) => {
          ListItem() {
            NasTaskRow({
              taskId: cell.value.id,
              highlighted: this.highlight === cell.value.id,
              onPlay: () => {
                this.play(cell.value.id);
              }
            })
          }
          .swipeAction({ end: this.swipeEnd(cell.value.id, this.swipeable(cell.value)) })
          .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
        }, (cell: Cell<NasTask>) => cell.key)
      }
      .width('100%')
      .height('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      .contentEndOffset(this.gap + 12)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      .cachedCount(4)
    }
    .width('100%')
    .height('100%')
    .onRefreshing(() => {
      this.pull();
    })
  }

  @Builder
  filterBar() {
    Row() {
      Column() {
        ChipStrip({
          options: this.chips(),
          activeId: this.filter,
          onPick: (id: string) => {
            this.filter = id;
          }
        })
      }
      .layoutWeight(1)
      if (this.filter === FILTER_FAILED && this.server.tasks.some(stopped) && this.server.has(NasFeature.RETRY)) {
        TextAction({
          label: '全部重试',
          onTap: () => {
            this.retryAll();
          }
        })
      } else if (this.ended() && this.server.has(NasFeature.DELETE)) {
        TextAction({
          label: '清除记录',
          ink: COLOR_MUTED,
          onTap: () => {
            this.clearEnded();
          }
        })
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      if (!this.server.paired) {
        EmptyView({
          icon: $r('app.media.ic_cloud_down'),
          title: '让 NAS 替你下载',
          message: '配对后，在视频的更多菜单里选「下载到 NAS」。手机关掉也会继续，不占手机空间。',
          actionLabel: '连接 NAS',
          onAction: () => {
            appNav.open(Routes.NAS_SETUP);
          }
        })
      } else if (this.server.tasks.length > 0) {
        this.filterBar()
        if (this.server.tasksError.length > 0) {
          ActionRow({
            icon: $r('app.media.ic_warning'),
            label: this.server.tasksError,
            ink: COLOR_DANGER,
            detail: '重试',
            onTap: () => {
              this.pull();
            }
          })
        }
        Column() {
          if (this.server.tasks.some((task: NasTask): boolean => inFilter(task, this.filter))) {
            this.list()
          } else {
            EmptyView({ icon: $r('app.media.ic_cloud_down'), title: '这里没有任务' })
          }
        }
        .width('100%')
        .layoutWeight(1)
      } else if (this.server.tasksError.length > 0) {
        EmptyView({
          icon: $r('app.media.ic_cloud_off'),
          title: '连不上 NAS',
          message: this.server.tasksError,
          actionLabel: '重试',
          busy: this.server.tasksLoading,
          onAction: () => {
            this.pull();
          }
        }) {
          TextAction({
            label: '检查 NAS 设置',
            ink: COLOR_MUTED,
            onTap: () => {
              appNav.open(Routes.NAS);
            }
          })
        }
      } else if (this.server.tasksLoading) {
        ListSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_cloud_down'),
          title: '还没有 NAS 下载任务',
          message: '在视频的更多菜单里选「下载到 NAS」，也可以在发现页批量选择。'
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
