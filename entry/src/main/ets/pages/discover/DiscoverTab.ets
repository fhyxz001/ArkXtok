import { appNav, Routes, SearchParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { formatCount, formatRelativeTime } from '../../common/Format';
import {
  activeFilterCount,
  copyFilters,
  defaultFilters,
  FeedFilters,
  SourceInfo,
  SourceKind,
  SourceOption
} from '../../model/Feed';
import { SeenFilter } from '../../model/Prefs';
import { VideoItem, videoKey } from '../../model/Video';
import { FeedPager } from '../../service/FeedPager';
import { DiscoverFeed, feeds } from '../../service/Feeds';
import { nasServer } from '../../service/NasServer';
import { PlayQueue } from '../../service/PlayQueue';
import { records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { Sources, sources } from '../../service/Sources';
import { systemBridge } from '../../service/SystemBridge';
import { AlbumPicker } from '../../components/media/AlbumPicker';
import { bulkToNas, bulkToPhone } from '../../components/media/BulkActions';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { GridSkeleton } from '../../components/media/Skeletons';
import { ListFooter, VideoGrid } from '../../components/media/VideoGrid';
import { VideoMenu } from '../../components/media/VideoMenu';
import { Haptics } from '../../components/motion/Haptics';
import { FADE, PRESS_BUTTON, RISE } from '../../components/motion/Motion';
import { SlideTabs } from '../../components/motion/SlideTabs';
import {
  COLOR_ACCENT_INK,
  COLOR_BG,
  COLOR_INK,
  COLOR_MUTED,
  FONT_TITLE_LARGE,
  PAGE_GUTTER,
  TAB_BAR_HEIGHT,
  TOUCH_SIZE
} from '../../components/Theme';
import { backGuard } from '../../components/ui/BackGuard';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { Chip, ChipStrip } from '../../components/ui/Chips';
import { EmptyView } from '../../components/ui/EmptyView';
import { ActionRow, ChoiceRow, NoteText } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';
import { FilterSheet } from './FilterSheet';
import { FilterTag, filterTags } from './FilterTags';

const SHEET_SOURCE: string = 'source';
const SHEET_FILTER: string = 'filter';
const SHEET_INFO: string = 'info';
const SHEET_MENU: string = 'menu';
const SHEET_ALBUM: string = 'album';

/** 发现：数据源、榜单、排序、分类、筛选与双列瀑布流 */
@ComponentV2
export struct DiscoverTab {
  @Param active: boolean = false;
  @Local private feed: DiscoverFeed = feeds.discover;
  @Local private pager: FeedPager = feeds.discover.pager;
  @Local private directory: Sources = sources;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private selecting: boolean = false;
  @Local private selectedKeys: string[] = [];
  @Local private menuKey: string = '';
  @Local private topToken: number = 0;
  @Local private sending: boolean = false;
  private atTop: boolean = true;

  aboutToAppear(): void {
    backGuard.register('discover', (): boolean => {
      if (!this.active || !this.selecting) {
        return false;
      }
      this.leaveSelection();
      return true;
    });
    this.onActive();
  }

  aboutToDisappear(): void {
    backGuard.unregister('discover');
  }

  @Monitor('active')
  onActive(): void {
    if (this.active) {
      this.feed.ensureLoaded();
    } else if (this.selecting) {
      this.leaveSelection();
    }
  }

  @Monitor('pager.items')
  onItems(): void {
    if (this.pager.items.length > 0 && nasServer.paired) {
      nasServer.checkExists(this.pager.items);
    }
    if (this.selecting) {
      const keys: string[] = this.pager.items.map((video: VideoItem): string => videoKey(video));
      this.selectedKeys = this.selectedKeys.filter((key: string): boolean => keys.includes(key));
    }
  }

  @Monitor('feed.source', 'feed.range', 'feed.sort', 'feed.category')
  onQueryChange(): void {
    this.atTop = true;
    if (this.selecting) {
      this.leaveSelection();
    }
  }

  /** 查询到原帖后列表里的对象会被替换，按 key 重新取才能看到最新内容 */
  @Computed
  get menuVideo(): VideoItem | null {
    for (const video of this.pager.items) {
      if (videoKey(video) === this.menuKey) {
        return video;
      }
    }
    return null;
  }

  private gap(): number {
    return (this.selecting ? SELECTION_BAR_HEIGHT : TAB_BAR_HEIGHT) + appUi.bottomInset + 8;
  }

  private ranges(): SourceOption[] {
    return this.feed.source === null ? [] : this.feed.source.ranges;
  }

  private rangeIndex(): number {
    return this.ranges().findIndex((option: SourceOption): boolean => option.id === this.feed.range);
  }

  private categories(): SourceOption[] {
    const source: SourceInfo | null = this.feed.source;
    if (source === null || source.categories.length === 0) {
      return [];
    }
    if (source.categories.some((item: SourceOption): boolean => item.id.length === 0)) {
      return source.categories;
    }
    const all: SourceOption = { id: '', label: '全部分类' };
    return [all].concat(source.categories);
  }

  /** 页签文字要保持同一个数组，否则每次刷新都会重新测量指示条 */
  @Computed
  get rangeLabels(): string[] {
    return this.ranges().map((option: SourceOption): string => option.label);
  }

  private resetToken(): string {
    const key: string = this.feed.source === null ? '' : this.feed.source.key;
    return `${key}/${this.feed.range}/${this.feed.sort}/${this.feed.category}`;
  }

  /** 再点一次当前榜单：不在顶部就回到顶部，已在顶部就刷新 */
  private pickRange(index: number): void {
    if (index !== this.rangeIndex()) {
      this.feed.selectRange(this.ranges()[index].id);
    } else if (!this.atTop) {
      this.topToken++;
    } else if (!this.pager.loading) {
      this.pager.refresh();
    }
  }

  private caption(video: VideoItem): string {
    const parts: string[] = [];
    if (video.author.length > 0) {
      parts.push(`@${video.author}`);
    }
    if (video.favoriteCount >= 0) {
      parts.push(`${video.likesEstimated ? '约 ' : ''}${formatCount(video.favoriteCount)} 赞`);
    }
    const time: string = formatRelativeTime(video.postedAt, Date.now());
    if (time.length > 0) {
      parts.push(time);
    }
    return parts.join(' · ');
  }

  private play(video: VideoItem, transitionId: string): void {
    const key: string = videoKey(video);
    const index: number = this.pager.items.findIndex((item: VideoItem): boolean => videoKey(item) === key);
    if (index >= 0) {
      const range: number = this.rangeIndex();
      const title: string = range >= 0 ? this.ranges()[range].label : '发现';
      openPlayerFrom(PlayQueue.ofPager(title, this.pager, index), transitionId);
    }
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
    return this.pager.items.length > 0 && this.selectedKeys.length === this.pager.items.length;
  }

  private chooseNew(): void {
    this.selectedKeys = this.pager.items
      .filter((video: VideoItem): boolean => !records.flags(video).downloaded)
      .map((video: VideoItem): string => videoKey(video));
  }

  private chosen(): VideoItem[] {
    return this.pager.items.filter((video: VideoItem): boolean => this.selectedKeys.includes(videoKey(video)));
  }

  private toPhone(): void {
    const videos: VideoItem[] = this.chosen();
    this.leaveSelection();
    bulkToPhone(videos);
  }

  private async toNas(): Promise<void> {
    this.sending = true;
    if (await bulkToNas(this.chosen())) {
      this.leaveSelection();
    }
    this.sending = false;
  }

  // —— 界面 ——

  @Builder
  header() {
    if (this.selecting) {
      Row() {
        Text('选择视频')
          .fontSize(FONT_TITLE_LARGE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .layoutWeight(1)
        TextAction({
          label: '选中未下载',
          onTap: () => {
            this.chooseNew();
          }
        })
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: PAGE_GUTTER, right: 6 })
      .transition(FADE)
    } else {
      Row() {
        Row({ space: 4 }) {
          Text(this.feed.source === null ? '发现' : this.feed.source.label)
            .fontSize(FONT_TITLE_LARGE)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: appUi.windowWidth * 0.42 })
          if (this.directory.list.length > 0) {
            Image($r('app.media.ic_chevron_down'))
              .width(16)
              .height(16)
              .fillColor(COLOR_MUTED)
          }
        }
        .constraintSize({ minHeight: TOUCH_SIZE })
        .padding({ left: PAGE_GUTTER, right: 10 })
        .clickEffect(PRESS_BUTTON)
        .accessibilityGroup(true)
        .accessibilityText(this.feed.source === null ? '发现' : `当前数据源 ${this.feed.source.label}，点按切换`)
        .onClick(() => {
          if (this.directory.list.length > 0) {
            Haptics.tick();
            this.sheet.show(SHEET_SOURCE);
          }
        })

        Blank()
        if (this.feed.source !== null) {
          ToolButton({
            icon: $r('app.media.ic_search'),
            label: '搜索',
            onTap: () => {
              appNav.openSearch(new SearchParam('', true));
            }
          })
          ToolButton({
            icon: $r('app.media.ic_tune'),
            label: '筛选',
            badge: activeFilterCount(settings.filters),
            onTap: () => {
              this.sheet.show(SHEET_FILTER);
            }
          })
          ToolButton({
            icon: $r('app.media.ic_select'),
            label: '批量选择',
            usable: this.pager.items.length > 0,
            onTap: () => {
              this.enterSelection('');
            }
          })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ right: 6 })
      .transition(FADE)
    }
  }

  @Builder
  tabs() {
    Column() {
      if (this.ranges().length > 1) {
        SlideTabs({
          labels: this.rangeLabels,
          active: this.rangeIndex(),
          centered: this.ranges().length <= 4,
          onPick: (index: number) => {
            this.pickRange(index);
          }
        })
      }
      if (this.feed.source !== null && this.feed.sortable() && this.feed.source.sorts.length > 1) {
        ChipStrip({
          options: this.feed.source.sorts,
          activeId: this.feed.sort,
          onPick: (id: string) => {
            this.feed.selectSort(id);
          }
        })
      }
      if (this.categories().length > 1) {
        ChipStrip({
          options: this.categories(),
          activeId: this.feed.category,
          onPick: (id: string) => {
            this.feed.selectCategory(id);
          }
        })
      }
      if (filterTags(settings.filters).length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(filterTags(settings.filters), (tag: FilterTag) => {
              Chip({
                label: tag.label,
                active: true,
                removable: true,
                onTap: () => {
                  this.feed.applyFilters(tag.reset);
                }
              })
            }, (tag: FilterTag) => `${tag.label}:${JSON.stringify(tag.reset)}`)
          }
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
        }
        .width('100%')
        .align(Alignment.Start)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .transition(RISE)
      }
    }
    .width('100%')
  }

  private openTerms(): void {
    if (this.feed.source !== null) {
      systemBridge.openLink(this.feed.source.termsUrl);
    }
  }

  @Builder
  noSource() {
    EmptyView({
      icon: $r('app.media.ic_plugin'),
      title: '还没有数据源',
      message: this.directory.error.length > 0 ? this.directory.error :
        'ArkXtok 不内置视频源。连接家里的 NAS，可以直接使用它的全部来源；也可以导入数据源插件。',
      actionLabel: nasServer.paired ? '检查 NAS' : '连接 NAS',
      onAction: () => {
        appNav.open(nasServer.paired ? Routes.NAS : Routes.NAS_SETUP);
      }
    }) {
      TextAction({
        label: '导入插件',
        onTap: () => {
          appNav.open(Routes.PLUGINS);
        }
      })
    }
  }

  @Builder
  failed() {
    EmptyView({
      icon: $r('app.media.ic_cloud_off'),
      title: '暂时无法加载',
      message: this.pager.error,
      actionLabel: '重新加载',
      onAction: () => {
        this.pager.refresh();
      }
    }) {
      if (this.directory.list.length > 1) {
        TextAction({
          label: '换一个来源',
          ink: COLOR_MUTED,
          onTap: () => {
            this.sheet.show(SHEET_SOURCE);
          }
        })
      }
    }
  }

  @Builder
  nothing() {
    EmptyView({
      icon: $r('app.media.ic_search'),
      title: '没有可显示的视频',
      message: filterTags(settings.filters).length > 0 ? '当前筛选条件下没有匹配的视频。' :
        '看过的视频默认会隐藏 7 天，可以改为全部显示。',
      actionLabel: filterTags(settings.filters).length > 0 ? '清空筛选' : '全部显示',
      onAction: () => {
        const next: FeedFilters = defaultFilters();
        if (filterTags(settings.filters).length === 0) {
          next.seenFilter = SeenFilter.ALL;
        }
        this.feed.applyFilters(next);
      }
    }) {
      if (this.pager.hasNext) {
        TextAction({
          label: this.pager.loadingMore ? '正在加载' : '继续加载',
          usable: !this.pager.loadingMore,
          onTap: () => {
            this.pager.more(true);
          }
        })
      }
    }
  }

  @Builder
  grid() {
    VideoGrid({
      items: this.pager.items,
      list: 'discover',
      selecting: this.selecting,
      selectedKeys: this.selectedKeys,
      resetToken: this.resetToken(),
      topToken: this.topToken,
      gap: this.gap(),
      captionOf: (video: VideoItem): string => this.caption(video),
      onRefresh: (): Promise<void> => this.pager.refresh(),
      onNearEnd: () => {
        if (this.pager.hasNext && !this.pager.loadingMore && this.pager.moreError.length === 0) {
          this.pager.more();
        }
      },
      onPlay: (video: VideoItem, transitionId: string) => {
        this.play(video, transitionId);
      },
      onSelect: (video: VideoItem) => {
        this.toggle(video);
      },
      onMore: (video: VideoItem) => {
        this.menuKey = videoKey(video);
        this.sheet.show(SHEET_MENU);
      },
      onTopChange: (atTop: boolean) => {
        this.atTop = atTop;
      }
    }) {
      ListFooter({
        loading: this.pager.loadingMore,
        hasMore: this.pager.hasNext,
        error: this.pager.moreError,
        gap: this.gap(),
        onMore: () => {
          this.pager.more(true);
        }
      })
    }
  }

  @Builder
  body() {
    if (this.feed.source === null) {
      if (this.directory.loading) {
        GridSkeleton()
      } else {
        this.noSource()
      }
    } else if (this.pager.items.length > 0) {
      this.grid()
    } else if (this.pager.error.length > 0) {
      this.failed()
    } else if (this.pager.loading || !this.pager.ready) {
      GridSkeleton()
    } else {
      this.nothing()
    }
  }

  @Builder
  sourceSheet() {
    SheetBody({ title: '切换数据源' }) {
      ForEach(this.directory.list, (source: SourceInfo) => {
        ChoiceRow({
          label: source.label,
          note: source.note.length > 0 ? `${source.kind === SourceKind.NAS ? 'NAS 代取' : '插件'} · ${source.note}` :
            (source.kind === SourceKind.NAS ? 'NAS 代取，手机不需要代理' : '插件，手机直接访问'),
          chosen: this.feed.source !== null && this.feed.source.key === source.key,
          onPick: () => {
            this.sheet.hide();
            this.feed.selectSource(source.key);
          }
        })
      }, (source: SourceInfo) => `${source.key}:${source.label}`)
      if (this.directory.error.length > 0) {
        NoteText({ text: this.directory.error, ink: COLOR_ACCENT_INK })
      }
      if (this.feed.source !== null && (this.feed.source.note.length > 0 || this.feed.source.termsUrl.length > 0)) {
        ActionRow({
          icon: $r('app.media.ic_info'),
          label: '当前来源说明',
          onTap: () => {
            this.sheet.show(SHEET_INFO);
          }
        })
      }
      ActionRow({
        icon: $r('app.media.ic_plugin'),
        label: '管理数据源',
        arrow: true,
        onTap: () => {
          this.sheet.hide();
          appNav.open(Routes.PLUGINS);
        }
      })
    }
  }

  @Builder
  infoSheet() {
    SheetBody({
      title: this.feed.source === null ? '' : this.feed.source.label,
      note: this.feed.source === null ? '' : this.feed.source.note
    }) {
      if (this.feed.source !== null && this.feed.source.termsUrl.length > 0) {
        ActionRow({
          icon: $r('app.media.ic_external'),
          label: '查看使用条款',
          onTap: () => {
            this.openTerms();
          }
        })
      }
      ActionRow({
        icon: $r('app.media.ic_swap'),
        label: '换一个来源',
        onTap: () => {
          this.sheet.show(SHEET_SOURCE);
        }
      })
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_SOURCE) {
      this.sourceSheet()
    } else if (this.sheet.kind === SHEET_INFO) {
      this.infoSheet()
    } else if (this.sheet.kind === SHEET_FILTER) {
      FilterSheet({
        initial: settings.filters,
        onApply: (filters: FeedFilters) => {
          this.sheet.hide();
          this.feed.applyFilters(filters);
        }
      })
    } else if (this.sheet.kind === SHEET_ALBUM) {
      SheetBody({ title: `把 ${this.selectedKeys.length} 个视频加入合集` }) {
        AlbumPicker({
          videos: this.chosen(),
          onDone: () => {
            this.sheet.hide();
            this.leaveSelection();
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
          this.enterSelection(this.menuKey);
        },
        onAuthor: (handle: string) => {
          const next: FeedFilters = copyFilters(settings.filters);
          next.author = handle;
          this.feed.applyFilters(next);
        }
      })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.header()
        if (this.feed.source !== null) {
          this.tabs()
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
        SelectionBar({
          count: this.selectedKeys.length,
          allChosen: this.allChosen(),
          onClose: () => {
            this.leaveSelection();
          },
          onToggleAll: () => {
            this.selectedKeys = this.allChosen() ? [] :
              this.pager.items.map((video: VideoItem): string => videoKey(video));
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
          if (nasServer.paired) {
            BarAction({
              icon: $r('app.media.ic_cloud_down'),
              label: '到 NAS',
              usable: this.selectedKeys.length > 0 && !this.sending,
              busy: this.sending,
              onTap: () => {
                this.toNas();
              }
            })
              .layoutWeight(1)
          }
          BarAction({
            icon: $r('app.media.ic_download'),
            label: '到手机',
            usable: this.selectedKeys.length > 0,
            strong: true,
            onTap: () => {
              this.toPhone();
            }
          })
            .layoutWeight(1)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
  }
}
