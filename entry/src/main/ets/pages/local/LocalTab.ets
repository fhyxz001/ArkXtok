import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatRelativeSeconds, formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { LOCAL_FILTERS, LOCAL_SORTS, LocalFilter, LocalSort, LocalVideo } from '../../model/Local';
import { Choice } from '../../model/Prefs';
import { VideoItem, videoKey } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { LocalVideos, localVideos } from '../../service/LocalVideos';
import { nasFiles } from '../../service/NasFiles';
import { PlayQueue } from '../../service/PlayQueue';
import { AlbumPicker } from '../../components/media/AlbumPicker';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { GridSkeleton } from '../../components/media/Skeletons';
import { ListFooter, VideoGrid } from '../../components/media/VideoGrid';
import { VideoMenu } from '../../components/media/VideoMenu';
import { PRESS_BUTTON, RISE } from '../../components/motion/Motion';
import {
  COLOR_BG,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_INK,
  COLOR_MUTED,
  FONT_LABEL,
  PAGE_GUTTER,
  RADIUS_COVER,
  TAB_BAR_HEIGHT,
  TOUCH_SIZE
} from '../../components/Theme';
import { backGuard } from '../../components/ui/BackGuard';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { ChipOption, ChipStrip } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { SearchHeader } from '../../components/ui/Fields';
import { TabHeader } from '../../components/ui/Headers';
import { ActionRow, ChoiceRow, NoteText } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';
import { UploadParam } from '../nas/UploadParam';

const SHEET_SORT: string = 'sort';
const SHEET_IMPORT: string = 'import';
const SHEET_MENU: string = 'menu';
const SHEET_ALBUM: string = 'album';

function filterOptions(): ChipOption[] {
  const options: ChipOption[] = [];
  for (const choice of LOCAL_FILTERS) {
    options.push({ id: choice.value, label: choice.label });
  }
  return options;
}

const FILTER_OPTIONS: ChipOption[] = filterOptions();

function emptyHint(filter: LocalFilter): string {
  if (filter === LocalFilter.UNFINISHED) {
    return '最近播放过、还可以继续看的本地视频会显示在这里。';
  }
  if (filter === LocalFilter.LIKED) {
    return '点视频上的爱心后，可以在这里找到它。';
  }
  if (filter === LocalFilter.DOWNLOADED) {
    return '在本应用里下载完成的视频会显示在这里。';
  }
  if (filter === LocalFilter.RECENT) {
    return '最近 7 天没有新增视频。';
  }
  return filter === LocalFilter.LARGE ? '没有超过 100 MB 的视频。' : '试试其他关键词。';
}

/** 本地：应用内下载与导入的视频 */
@ComponentV2
export struct LocalTab {
  @Param active: boolean = false;
  @Local private store: LocalVideos = localVideos;
  @Local private filter: LocalFilter = LocalFilter.ALL;
  @Local private query: string = '';
  @Local private searching: boolean = false;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private selecting: boolean = false;
  @Local private selectedKeys: string[] = [];
  @Local private menuKey: string = '';
  @Local private working: boolean = false;

  aboutToAppear(): void {
    backGuard.register('local', (): boolean => {
      if (!this.active) {
        return false;
      }
      if (this.selecting) {
        this.leaveSelection();
        return true;
      }
      if (this.searching) {
        this.closeSearch();
        return true;
      }
      return false;
    });
    this.onActive();
  }

  aboutToDisappear(): void {
    backGuard.unregister('local');
  }

  @Monitor('active')
  onActive(): void {
    if (this.active) {
      this.rescan();
    } else if (this.selecting) {
      this.leaveSelection();
    }
  }

  /** 搜索、筛选、排序后的列表 */
  @Computed
  get shown(): LocalVideo[] {
    return this.store.visible(this.filter, this.query);
  }

  @Computed
  get videos(): VideoItem[] {
    return this.shown.map((item: LocalVideo): VideoItem => item.video);
  }

  @Computed
  get menuItem(): LocalVideo | null {
    const found: LocalVideo | undefined =
      this.store.items.find((item: LocalVideo): boolean => videoKey(item.video) === this.menuKey);
    return found === undefined ? null : found;
  }

  private async rescan(): Promise<void> {
    try {
      await localVideos.scan();
    } catch (e) {
      // 失败原因由 error 字段显示。
    }
  }

  private gap(): number {
    return (this.selecting ? SELECTION_BAR_HEIGHT : TAB_BAR_HEIGHT) + appUi.bottomInset + 8;
  }

  private summary(): string {
    const bytes: number = this.shown.reduce((sum: number, item: LocalVideo): number =>
      sum + Math.max(0, item.sizeBytes), 0);
    const size: string = formatSize(bytes);
    return this.shown.length === 0 ? '' : `${this.shown.length} 个${size.length > 0 ? ` · ${size}` : ''}`;
  }

  private caption(video: VideoItem): string {
    const key: string = videoKey(video);
    const item: LocalVideo | undefined = this.shown.find((one: LocalVideo): boolean => videoKey(one.video) === key);
    if (item === undefined) {
      return '';
    }
    return [formatSize(item.sizeBytes), formatRelativeSeconds(Math.floor(item.modifiedMs / 1000), Date.now())]
      .filter((part: string): boolean => part.length > 0).join(' · ');
  }

  private closeSearch(): void {
    this.searching = false;
    this.query = '';
  }

  private play(video: VideoItem, transitionId: string): void {
    const key: string = videoKey(video);
    const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
    openPlayerFrom(PlayQueue.ofVideos('本地', this.videos, Math.max(0, index)), transitionId);
  }

  // —— 多选 ——

  private enterSelection(first: string): void {
    this.selecting = true;
    this.selectedKeys = first.length > 0 ? [first] : [];
    appNav.tabBarHidden = true;
  }

  private leaveSelection(): void {
    this.selecting = false;
    this.selectedKeys = [];
    appNav.tabBarHidden = false;
  }

  private toggle(video: VideoItem): void {
    const key: string = videoKey(video);
    if (!this.selecting) {
      this.enterSelection(key);
    } else {
      this.selectedKeys = this.selectedKeys.includes(key) ?
        this.selectedKeys.filter((item: string): boolean => item !== key) : this.selectedKeys.concat([key]);
    }
  }

  private allChosen(): boolean {
    return this.shown.length > 0 && this.selectedKeys.length === this.shown.length;
  }

  private chosen(): LocalVideo[] {
    return this.shown.filter((item: LocalVideo): boolean => this.selectedKeys.includes(videoKey(item.video)));
  }

  // —— 操作 ——

  private async importFrom(gallery: boolean): Promise<void> {
    this.sheet.hide();
    try {
      const count: number = gallery ? await localVideos.importFromGallery() : await localVideos.importFromFiles();
      if (count > 0) {
        notices.show(`已导入 ${count} 个视频`);
        this.filter = LocalFilter.ALL;
      }
    } catch (e) {
      notices.show(errorText(e, '导入失败，请检查剩余空间后重试'));
    }
  }

  private remove(items: LocalVideo[]): void {
    if (items.length === 0) {
      return;
    }
    confirmAction(this.getUIContext(), {
      title: items.length === 1 ? '删除这个视频？' : `删除 ${items.length} 个视频？`,
      message: '会从应用里删除文件，无法撤销。已存到图库的副本不受影响。',
      actionLabel: '删除',
      danger: true
    }, () => {
      this.removeNow(items);
    });
  }

  private async removeNow(items: LocalVideo[]): Promise<void> {
    if (this.selecting) {
      this.leaveSelection();
    }
    try {
      const count: number = await localVideos.remove(items);
      notices.show(count === items.length ? `已删除 ${count} 个` : `已删除 ${count} 个，${items.length - count} 个失败`);
    } catch (e) {
      notices.show(errorText(e, '删除失败，请重试'));
    }
  }

  private async exportItems(items: LocalVideo[], gallery: boolean): Promise<void> {
    const videos: VideoItem[] = items.map((item: LocalVideo): VideoItem => item.video);
    this.working = true;
    try {
      const count: number = gallery ? await downloads.saveToGallery(videos) : await downloads.exportTo(videos);
      if (count > 0) {
        notices.show(gallery ? `已存到图库 ${count} 个` : `已保存 ${count} 个文件`);
        if (this.selecting) {
          this.leaveSelection();
        }
      }
    } catch (e) {
      notices.show(errorText(e, '保存失败，请重试'));
    } finally {
      this.working = false;
    }
  }

  private async changeCover(video: VideoItem): Promise<void> {
    this.sheet.hide();
    try {
      if (await localVideos.pickCover(video)) {
        notices.show('封面已更换');
      }
    } catch (e) {
      notices.show(errorText(e, '更换封面失败'));
    }
  }

  private upload(items: LocalVideo[]): void {
    if (this.selecting) {
      this.leaveSelection();
    }
    appNav.stack.pushPathByName(Routes.NAS_UPLOAD, new UploadParam(items));
  }

  // —— 界面 ——

  @Builder
  header() {
    if (this.searching) {
      SearchHeader({
        value: this.query,
        placeholder: '文件名、标题或 @作者',
        onInput: (value: string) => {
          this.query = value;
        },
        onBack: () => {
          this.closeSearch();
        }
      })
    } else {
      TabHeader({ title: this.selecting ? '选择视频' : '本地', detail: this.summary() }) {
        if (!this.selecting) {
          ToolButton({
            icon: $r('app.media.ic_search'),
            label: '搜索本地视频',
            onTap: () => {
              this.searching = true;
            }
          })
          ToolButton({
            icon: $r('app.media.ic_sort'),
            label: '排序',
            onTap: () => {
              this.sheet.show(SHEET_SORT);
            }
          })
          ToolButton({
            icon: $r('app.media.ic_add'),
            label: '导入视频',
            onTap: () => {
              this.sheet.show(SHEET_IMPORT);
            }
          })
        }
      }
    }
  }

  @Builder
  shortcut(icon: Resource, label: string, route: string) {
    Row({ space: 8 }) {
      Image(icon)
        .width(18)
        .height(18)
        .fillColor(COLOR_INK)
      Text(label)
        .fontSize(FONT_LABEL)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_INK)
        .maxLines(1)
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: TOUCH_SIZE })
    .justifyContent(FlexAlign.Center)
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_COVER)
    .clickEffect(PRESS_BUTTON)
    .accessibilityGroup(true)
    .onClick(() => {
      appNav.open(route);
    })
  }

  @Builder
  busyRow() {
    Row({ space: 10 }) {
      LoadingProgress()
        .width(20)
        .height(20)
        .color(COLOR_MUTED)
      Text(this.store.busy)
        .fontSize(FONT_LABEL)
        .fontColor(COLOR_MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      TextAction({
        label: '停止',
        onTap: () => {
          localVideos.cancelBusy();
        }
      })
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: 4 })
    .transition(RISE)
  }

  @Builder
  body() {
    if (this.shown.length > 0) {
      VideoGrid({
        items: this.videos,
        list: 'local',
        selecting: this.selecting,
        selectedKeys: this.selectedKeys,
        resetToken: `${this.filter}/${this.store.sort}/${this.query}`,
        gap: this.gap(),
        captionOf: (video: VideoItem): string => this.caption(video),
        onRefresh: (): Promise<void> => this.rescan(),
        onPlay: (video: VideoItem, transitionId: string) => {
          this.play(video, transitionId);
        },
        onSelect: (video: VideoItem) => {
          this.toggle(video);
        },
        onMore: (video: VideoItem) => {
          this.menuKey = videoKey(video);
          this.sheet.show(SHEET_MENU);
        }
      }) {
        ListFooter({ endText: '已经到底了', gap: this.gap() })
      }
    } else if (!this.store.loaded) {
      GridSkeleton()
    } else if (this.store.error.length > 0 && this.store.items.length === 0) {
      EmptyView({
        icon: $r('app.media.ic_warning'),
        title: '无法读取本地视频',
        message: this.store.error,
        actionLabel: '重试',
        onAction: () => {
          this.rescan();
        }
      })
    } else if (this.store.items.length === 0) {
      EmptyView({
        icon: $r('app.media.ic_film'),
        title: '还没有本地视频',
        message: '下载的视频会保存在这里，也可以从图库或文件导入。',
        actionLabel: '导入视频',
        onAction: () => {
          this.sheet.show(SHEET_IMPORT);
        }
      })
    } else {
      EmptyView({
        icon: $r('app.media.ic_search'),
        title: '没有匹配的视频',
        message: this.query.length > 0 ? '试试其他关键词。' : emptyHint(this.filter),
        actionLabel: '查看全部',
        onAction: () => {
          this.closeSearch();
          this.filter = LocalFilter.ALL;
        }
      })
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_SORT) {
      SheetBody({ title: '排序' }) {
        ForEach(LOCAL_SORTS, (choice: Choice<LocalSort>) => {
          ChoiceRow({
            label: choice.label,
            chosen: this.store.sort === choice.value,
            onPick: () => {
              this.sheet.hide();
              localVideos.setSort(choice.value);
            }
          })
        }, (choice: Choice<LocalSort>) => choice.value)
      }
    } else if (this.sheet.kind === SHEET_IMPORT) {
      SheetBody({ title: '导入视频' }) {
        ActionRow({
          icon: $r('app.media.ic_image'),
          label: '从图库选择',
          arrow: true,
          onTap: () => {
            this.importFrom(true);
          }
        })
        ActionRow({
          icon: $r('app.media.ic_folder'),
          label: '从文件选择',
          arrow: true,
          onTap: () => {
            this.importFrom(false);
          }
        })
        NoteText({ text: '导入会复制一份到应用内，原文件不变。系统不允许应用直接读取整个图库，所以需要你来选择。' })
      }
    } else if (this.sheet.kind === SHEET_ALBUM) {
      SheetBody({ title: `把 ${this.selectedKeys.length} 个视频加入合集` }) {
        AlbumPicker({
          videos: this.chosen().map((item: LocalVideo): VideoItem => item.video),
          onDone: () => {
            this.sheet.hide();
            this.leaveSelection();
          }
        })
      }
    } else if (this.sheet.kind === SHEET_MENU && this.menuItem !== null) {
      VideoMenu({
        video: this.menuItem.video,
        selectable: true,
        onClose: () => {
          this.sheet.hide();
        },
        onSelect: () => {
          this.enterSelection(this.menuKey);
        }
      }) {
        ActionRow({
          icon: $r('app.media.ic_image'),
          label: '更换封面',
          onTap: () => {
            if (this.menuItem !== null) {
              this.changeCover(this.menuItem.video);
            }
          }
        })
        ActionRow({
          icon: $r('app.media.ic_upload'),
          label: '存到图库',
          onTap: () => {
            this.withMenuItem((item: LocalVideo) => {
              this.exportItems([item], true);
            });
          }
        })
        ActionRow({
          icon: $r('app.media.ic_folder'),
          label: '另存为文件',
          onTap: () => {
            this.withMenuItem((item: LocalVideo) => {
              this.exportItems([item], false);
            });
          }
        })
        if (nasFiles.connections.length > 0) {
          ActionRow({
            icon: $r('app.media.ic_cloud_up'),
            label: '上传到 NAS',
            arrow: true,
            onTap: () => {
              this.withMenuItem((item: LocalVideo) => {
                this.upload([item]);
              });
            }
          })
        }
        ActionRow({
          icon: $r('app.media.ic_trash'),
          label: '删除文件',
          ink: COLOR_DANGER,
          onTap: () => {
            this.withMenuItem((item: LocalVideo) => {
              this.remove([item]);
            });
          }
        })
      }
    }
  }

  private withMenuItem(action: (item: LocalVideo) => void): void {
    const item: LocalVideo | null = this.menuItem;
    this.sheet.hide();
    if (item !== null) {
      action(item);
    }
  }

  @Builder
  bar() {
    SelectionBar({
      count: this.selectedKeys.length,
      allChosen: this.allChosen(),
      onClose: () => {
        this.leaveSelection();
      },
      onToggleAll: () => {
        this.selectedKeys = this.allChosen() ? [] :
          this.shown.map((item: LocalVideo): string => videoKey(item.video));
      }
    }) {
      BarAction({
        icon: $r('app.media.ic_star_line'),
        label: '合集',
        usable: this.selectedKeys.length > 0,
        onTap: () => {
          this.sheet.show(SHEET_ALBUM);
        }
      })
        .layoutWeight(1)
      if (nasFiles.connections.length > 0) {
        BarAction({
          icon: $r('app.media.ic_cloud_up'),
          label: '传到 NAS',
          usable: this.selectedKeys.length > 0,
          onTap: () => {
            this.upload(this.chosen());
          }
        })
          .layoutWeight(1)
      }
      BarAction({
        icon: $r('app.media.ic_image'),
        label: '存到图库',
        busy: this.working,
        usable: this.selectedKeys.length > 0 && !this.working,
        onTap: () => {
          this.exportItems(this.chosen(), true);
        }
      })
        .layoutWeight(1)
      BarAction({
        icon: $r('app.media.ic_trash'),
        label: '删除',
        strong: true,
        usable: this.selectedKeys.length > 0,
        onTap: () => {
          this.remove(this.chosen());
        }
      })
        .layoutWeight(1)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.header()
        if (!this.searching && !this.selecting) {
          Row({ space: 8 }) {
            this.shortcut($r('app.media.ic_nas'), '我的 NAS', Routes.NAS)
            this.shortcut($r('app.media.ic_copy'), '查找重复', Routes.DUPLICATES)
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 2, bottom: 4 })
          .transition(RISE)
        }
        if (!this.selecting && this.store.items.length > 0) {
          ChipStrip({
            options: FILTER_OPTIONS,
            activeId: this.filter,
            onPick: (id: string) => {
              this.filter = id as LocalFilter;
            }
          })
        }
        if (this.store.busy.length > 0) {
          this.busyRow()
        }
        Column() {
          this.body()
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })

      if (this.selecting) {
        this.bar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
  }
}
