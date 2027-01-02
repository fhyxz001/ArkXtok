import { appNav } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatRelativeSeconds, formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { SourceInfo, SourceKind, SourceOption } from '../../model/Feed';
import { LIBRARY_SORTS, NasFeature, NasMedia } from '../../model/Nas';
import { VideoItem, videoKey, videoTitle } from '../../model/Video';
import { nasFiles } from '../../service/NasFiles';
import { NasLibraryPager, nasServer } from '../../service/NasServer';
import { PlayQueue } from '../../service/PlayQueue';
import { sources } from '../../service/Sources';
import { BusyRow } from '../../components/nas/BusyRow';
import { AlbumPicker } from '../../components/media/AlbumPicker';
import { WallSelection } from '../../components/media/CoverWall';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { GridSkeleton } from '../../components/media/Skeletons';
import { ListFooter, VideoGrid } from '../../components/media/VideoGrid';
import { VideoMenu } from '../../components/media/VideoMenu';
import { RISE } from '../../components/motion/Motion';
import { COLOR_BG, COLOR_DANGER, PAGE_GUTTER } from '../../components/Theme';
import { ToolButton } from '../../components/ui/Buttons';
import { Chip } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { SearchHeader } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, ChoiceRow } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_SORT: string = 'sort';
const SHEET_MENU: string = 'menu';
const SHEET_ALBUM: string = 'album';
/** 停止输入这么久之后才请求 NAS */
const SEARCH_DELAY_MS: number = 350;

@Builder
export function NasLibraryBuilder() {
  NasLibraryPage()
}

/** NAS 服务端媒体库：服务端下载过的视频，直接在手机上看 */
@ComponentV2
struct NasLibraryPage {
  @Local private pager: NasLibraryPager = new NasLibraryPager();
  @Local private selection: WallSelection = new WallSelection(false);
  @Local private sheet: SheetHost = new SheetHost();
  @Local private searching: boolean = false;
  @Local private query: string = '';
  @Local private menuKey: string = '';
  @Local private started: boolean = false;
  @Local private version: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.reload();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  @Computed
  get videos(): VideoItem[] {
    return this.pager.items.map((item: NasMedia): VideoItem => item.video);
  }

  @Computed
  get menuVideo(): VideoItem | null {
    const found: VideoItem | undefined =
      this.videos.find((video: VideoItem): boolean => videoKey(video) === this.menuKey);
    return found === undefined ? null : found;
  }

  @Monitor('videos')
  onVideos(): void {
    this.selection.keep(this.videos);
  }

  private async reload(): Promise<void> {
    await this.pager.refresh();
    this.started = true;
  }

  /** 条件变化：回到顶部并重新加载 */
  private changed(): void {
    this.selection.leave();
    this.version++;
    this.reload();
  }

  private input(value: string): void {
    this.query = value;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.applyQuery();
    }, SEARCH_DELAY_MS);
  }

  private applyQuery(): void {
    clearTimeout(this.timer);
    const text: string = this.query.trim();
    if (text !== this.pager.query) {
      this.pager.query = text;
      this.changed();
    }
  }

  private closeSearch(): void {
    this.searching = false;
    this.query = '';
    this.applyQuery();
  }

  private back(): boolean {
    if (this.selection.active) {
      this.selection.leave();
      return true;
    }
    if (this.searching) {
      this.closeSearch();
      return true;
    }
    return false;
  }

  private nasSources(): SourceInfo[] {
    return sources.list.filter((source: SourceInfo): boolean => source.kind === SourceKind.NAS);
  }

  private sourceLabel(id: string): string {
    const found: SourceInfo | undefined = this.nasSources().find((item: SourceInfo): boolean => item.id === id);
    return found === undefined ? id : found.label;
  }

  private filtered(): boolean {
    return this.pager.query.length > 0 || this.pager.source.length > 0 || this.pager.author.length > 0;
  }

  private caption(video: VideoItem): string {
    const key: string = videoKey(video);
    const item: NasMedia | undefined =
      this.pager.items.find((one: NasMedia): boolean => videoKey(one.video) === key);
    if (item === undefined) {
      return '';
    }
    return [video.author.length > 0 ? `@${video.author}` : '', formatSize(item.size),
      formatRelativeSeconds(item.addedAt, Date.now())].filter((part: string): boolean => part.length > 0).join(' · ');
  }

  private play(video: VideoItem, transitionId: string): void {
    const key: string = videoKey(video);
    const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
    openPlayerFrom(PlayQueue.ofSource('NAS 媒体库', this.pager, Math.max(0, index)), transitionId);
  }

  private remove(videos: VideoItem[]): void {
    const keys: string[] = videos.map((video: VideoItem): string => video.mediaKey);
    confirmAction(this.getUIContext(), {
      title: videos.length === 1 ? '从 NAS 删除这个视频？' : `从 NAS 删除 ${videos.length} 个视频？`,
      message: videos.length === 1 ? `会删除 NAS 上的文件「${videoTitle(videos[0]).substring(0, 40)}」，无法撤销。` :
        '会删除 NAS 上的视频文件，无法撤销。',
      actionLabel: '从 NAS 删除',
      danger: true
    }, () => {
      this.removeNow(keys);
    });
  }

  private async removeNow(keys: string[]): Promise<void> {
    this.selection.leave();
    try {
      const count: number = await this.pager.remove(keys);
      notices.show(count === keys.length ? `已从 NAS 删除 ${count} 个` :
        `已删除 ${count} 个，${keys.length - count} 个失败`);
    } catch (e) {
      notices.show(errorText(e, '删除失败，请重试'));
    }
  }

  private async saveToPhone(videos: VideoItem[]): Promise<void> {
    this.selection.leave();
    if (nasFiles.busy.length > 0) {
      notices.show('请等当前任务完成，或先停止它');
      return;
    }
    try {
      await nasFiles.saveToPhone(videos);
      notices.show(nasFiles.result);
    } catch (e) {
      notices.show(errorText(e, '保存失败，请重试'));
    }
  }

  @Builder
  header() {
    if (this.searching) {
      SearchHeader({
        value: this.query,
        placeholder: '标题、文件名或作者',
        onInput: (value: string) => {
          this.input(value);
        },
        onSearch: () => {
          this.applyQuery();
        },
        onBack: () => {
          this.closeSearch();
        }
      })
    } else {
      SubHeader({
        title: this.pager.total > 0 ? `NAS 媒体库 · ${this.pager.total}` : 'NAS 媒体库',
        onBack: () => {
          if (!this.back()) {
            appNav.back();
          }
        }
      }) {
        ToolButton({
          icon: $r('app.media.ic_search'),
          label: '搜索媒体库',
          onTap: () => {
            this.searching = true;
          }
        })
        ToolButton({
          icon: $r('app.media.ic_sort'),
          label: '排序与筛选',
          onTap: () => {
            this.sheet.show(SHEET_SORT);
          }
        })
      }
    }
  }

  @Builder
  filters() {
    Row({ space: 6 }) {
      if (this.pager.source.length > 0) {
        Chip({
          label: this.sourceLabel(this.pager.source),
          active: true,
          removable: true,
          onTap: () => {
            this.pager.source = '';
            this.changed();
          }
        })
      }
      if (this.pager.author.length > 0) {
        Chip({
          label: `@${this.pager.author}`,
          active: true,
          removable: true,
          onTap: () => {
            this.pager.author = '';
            this.changed();
          }
        })
      }
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .transition(RISE)
  }

  @Builder
  body() {
    if (this.videos.length > 0) {
      VideoGrid({
        items: this.videos,
        list: 'nas-library',
        selecting: this.selection.active,
        selectedKeys: this.selection.keys,
        resetToken: `${this.version}`,
        gap: appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 8),
        captionOf: (video: VideoItem): string => this.caption(video),
        onRefresh: (): Promise<void> => this.reload(),
        onNearEnd: () => {
          if (this.pager.hasNext && !this.pager.loadingMore && this.pager.moreError.length === 0) {
            this.pager.more();
          }
        },
        onPlay: (video: VideoItem, transitionId: string) => {
          this.play(video, transitionId);
        },
        onSelect: (video: VideoItem) => {
          if (this.selection.active) {
            this.selection.toggle(videoKey(video));
          } else {
            this.selection.enter(videoKey(video));
          }
        },
        onMore: (video: VideoItem) => {
          this.menuKey = videoKey(video);
          this.sheet.show(SHEET_MENU);
        }
      }) {
        ListFooter({
          loading: this.pager.loadingMore,
          hasMore: this.pager.hasNext,
          error: this.pager.moreError,
          gap: appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 8),
          onMore: () => {
            this.pager.more();
          }
        })
      }
    } else if (this.pager.error.length > 0) {
      EmptyView({
        icon: $r('app.media.ic_cloud_off'),
        title: '无法读取媒体库',
        message: this.pager.error,
        actionLabel: '重试',
        busy: this.pager.loading,
        onAction: () => {
          this.reload();
        }
      })
    } else if (this.pager.loading || !this.started) {
      GridSkeleton()
    } else if (this.filtered()) {
      EmptyView({
        icon: $r('app.media.ic_search'),
        title: '没有匹配的视频',
        actionLabel: '查看全部',
        onAction: () => {
          this.pager.source = '';
          this.pager.author = '';
          this.query = '';
          this.pager.query = '';
          this.changed();
        }
      })
    } else {
      EmptyView({
        icon: $r('app.media.ic_film'),
        title: '媒体库还是空的',
        message: 'NAS 下载完成的视频会出现在这里。'
      })
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_SORT) {
      SheetBody({ title: '排序与筛选' }) {
        ForEach(LIBRARY_SORTS, (option: SourceOption) => {
          ChoiceRow({
            label: option.label,
            chosen: this.pager.sort === option.id,
            onPick: () => {
              this.sheet.hide();
              this.pager.sort = option.id;
              this.changed();
            }
          })
        }, (option: SourceOption) => option.id)
        if (this.nasSources().length > 1) {
          ForEach(this.nasSources(), (source: SourceInfo) => {
            ActionRow({
              icon: $r('app.media.ic_plugin'),
              label: `只看 ${source.label}`,
              onTap: () => {
                this.sheet.hide();
                this.pager.source = source.id;
                this.changed();
              }
            })
          }, (source: SourceInfo) => `source:${source.id}:${source.label}`)
        }
      }
    } else if (this.sheet.kind === SHEET_ALBUM) {
      SheetBody({ title: `把 ${this.selection.keys.length} 个视频加入合集` }) {
        AlbumPicker({
          videos: this.selection.pick(this.videos),
          onDone: () => {
            this.sheet.hide();
            this.selection.leave();
          }
        })
      }
    } else if (this.sheet.kind === SHEET_MENU && this.menuVideo !== null) {
      VideoMenu({
        video: this.menuVideo,
        selectable: true,
        filterable: true,
        onClose: () => {
          this.sheet.hide();
        },
        onSelect: () => {
          this.selection.enter(this.menuKey);
        },
        onAuthor: (handle: string) => {
          this.pager.author = handle;
          this.changed();
        }
      }) {
        ActionRow({
          icon: $r('app.media.ic_phone'),
          label: '保存到手机',
          onTap: () => {
            this.withMenuVideo((video: VideoItem) => {
              this.saveToPhone([video]);
            });
          }
        })
        if (nasServer.has(NasFeature.LIBRARY_DELETE)) {
          ActionRow({
            icon: $r('app.media.ic_trash'),
            label: '从 NAS 删除',
            ink: COLOR_DANGER,
            onTap: () => {
              this.withMenuVideo((video: VideoItem) => {
                this.remove([video]);
              });
            }
          })
        }
      }
    }
  }

  private withMenuVideo(action: (video: VideoItem) => void): void {
    const video: VideoItem | null = this.menuVideo;
    this.sheet.hide();
    if (video !== null) {
      action(video);
    }
  }

  @Builder
  bar() {
    SelectionBar({
      count: this.selection.keys.length,
      allChosen: this.selection.allOf(this.videos),
      onClose: () => {
        this.selection.leave();
      },
      onToggleAll: () => {
        this.selection.toggleAll(this.videos);
      }
    }) {
      BarAction({
        icon: $r('app.media.ic_star_line'),
        label: '合集',
        usable: this.selection.keys.length > 0,
        onTap: () => {
          this.sheet.show(SHEET_ALBUM);
        }
      })
        .layoutWeight(1)
      BarAction({
        icon: $r('app.media.ic_phone'),
        label: '存到手机',
        usable: this.selection.keys.length > 0,
        onTap: () => {
          this.saveToPhone(this.selection.pick(this.videos));
        }
      })
        .layoutWeight(1)
      if (nasServer.has(NasFeature.LIBRARY_DELETE)) {
        BarAction({
          icon: $r('app.media.ic_trash'),
          label: '从 NAS 删除',
          strong: true,
          usable: this.selection.keys.length > 0,
          onTap: () => {
            this.remove(this.selection.pick(this.videos));
          }
        })
          .layoutWeight(1)
      }
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          this.header()
          if (this.pager.source.length > 0 || this.pager.author.length > 0) {
            this.filters()
          }
          BusyRow()
          Column() {
            this.body()
          }
          .width('100%')
          .layoutWeight(1)
        }
        .width('100%')
        .height('100%')
        .padding({ top: appUi.topInset })

        if (this.selection.active) {
          this.bar()
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
    .onBackPressed(() => this.back())
  }
}
