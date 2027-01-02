import { appNav, Routes, SearchParam } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { Choice } from '../../model/Prefs';
import { VideoItem, videoKey } from '../../model/Video';
import { feeds } from '../../service/Feeds';
import { Library, library } from '../../service/Library';
import { nasServer } from '../../service/NasServer';
import { PlayQueue } from '../../service/PlayQueue';
import { catalog, SEARCH_SCOPES, SearchHit, SearchScope, SearchSession, searchTerms } from '../../service/Search';
import { settings } from '../../service/Settings';
import { bulkToPhone } from '../../components/media/BulkActions';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton } from '../../components/media/Skeletons';
import { coverId } from '../../components/media/VideoCard';
import { VideoMenu } from '../../components/media/VideoMenu';
import { VideoRow } from '../../components/media/VideoRow';
import { PRESS_BUTTON, staggerRise } from '../../components/motion/Motion';
import { SlideTabs } from '../../components/motion/SlideTabs';
import {
  COLOR_ACCENT_INK,
  COLOR_BG,
  COLOR_FAINT,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_SMALL,
  FONT_TITLE,
  PAGE_GUTTER,
  TOUCH_SIZE
} from '../../components/Theme';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { SearchHeader } from '../../components/ui/Fields';
import { Cell, CellSource } from '../../components/ui/CellSource';
import { ActionRow } from '../../components/ui/Rows';
import { SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_MENU: string = 'menu';

@Builder
export function SearchBuilder(_name: string, param: Object) {
  SearchPage({ param: param as SearchParam })
}

/** 全局搜索：只查手机里已有或收录过的内容，不向站点发送关键词 */
@ComponentV2
struct SearchPage {
  @Param param: SearchParam = new SearchParam();
  @Local private session: SearchSession = new SearchSession();
  @Local private store: Library = library;
  @Local private query: string = '';
  @Local private scope: SearchScope = SearchScope.ALL;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private menuKey: string = '';
  private scopes: Choice<SearchScope>[] = [];
  private labels: string[] = [];
  private source: CellSource<SearchHit> =
    new CellSource<SearchHit>((hit: SearchHit): string => videoKey(hit.video));

  aboutToAppear(): void {
    this.scopes = SEARCH_SCOPES.filter((choice: Choice<SearchScope>): boolean =>
      choice.value !== SearchScope.CURRENT || this.param.fromDiscovery);
    this.labels = this.scopes.map((choice: Choice<SearchScope>): string => choice.label);
    this.scope = this.param.fromDiscovery ? SearchScope.CURRENT : SearchScope.ALL;
    this.query = this.param.query;
  }

  @Computed
  get words(): string[] {
    return searchTerms(this.query);
  }

  @Computed
  get menuVideo(): VideoItem | null {
    const hit: SearchHit | undefined =
      this.session.hits.find((item: SearchHit): boolean => videoKey(item.video) === this.menuKey);
    return hit === undefined ? null : hit.video;
  }

  @Monitor('query', 'scope')
  run(): void {
    this.session.search(this.query, this.scope, this.param.fromDiscovery ? feeds.discover.pager.items : []);
  }

  @Monitor('session.hits')
  onHits(): void {
    this.source.update(this.session.hits);
  }

  private hint(): string {
    if (this.scope === SearchScope.CURRENT) {
      return '标题、ID 或 @作者';
    }
    if (this.scope === SearchScope.AUTHOR) {
      return '作者账号';
    }
    if (this.scope === SearchScope.NAS) {
      return 'NAS 文件名或路径';
    }
    return this.scope === SearchScope.LOCAL ? '视频标题或文件名' : '视频、作者、文件名';
  }

  private explain(): string {
    if (this.scope === SearchScope.CURRENT) {
      const label: string = feeds.discover.source === null ? '发现页' : feeds.discover.source.label;
      return `只搜索「${label}」已加载的 ${feeds.discover.pager.items.length} 个视频。切换到「全部」可搜索本机收录。`;
    }
    return nasServer.paired ? '搜索手机里收录过的内容和你的 NAS 媒体库，不会把关键词发给任何网站。用空格分隔多个关键词。' :
      '只搜索手机里收录过的内容，不会把关键词发给任何网站。用空格分隔多个关键词。';
  }

  private remember(): void {
    if (this.words.length > 0) {
      library.rememberSearch(this.query.trim());
    }
  }

  private play(hit: SearchHit): void {
    this.remember();
    const key: string = videoKey(hit.video);
    const videos: VideoItem[] = this.session.hits.map((item: SearchHit): VideoItem => item.video);
    const index: number = videos.findIndex((video: VideoItem): boolean => videoKey(video) === key);
    openPlayerFrom(PlayQueue.ofVideos('搜索结果', videos, Math.max(0, index)), coverId('search', hit.video));
  }

  private downloadAll(): void {
    const videos: VideoItem[] = this.session.hits.map((item: SearchHit): VideoItem => item.video);
    confirmAction(this.getUIContext(), {
      title: '下载这些搜索结果？',
      message: '会自动跳过已下载、已排队，以及没有有效链接的视频。',
      actionLabel: '开始下载',
      danger: false
    }, () => {
      bulkToPhone(videos);
    });
  }

  private clearCatalog(): void {
    confirmAction(this.getUIContext(), {
      title: '清空收录？',
      message: '会清空浏览过的在线视频索引，不影响当前列表、喜欢、历史和下载。',
      actionLabel: '清空',
      danger: true
    }, () => {
      catalog.clear().then(() => {
        notices.show('已清空收录');
      }).catch((e: Error) => {
        notices.show(errorText(e, '清空失败，请重试'));
      });
    });
  }

  @Builder
  recentRow(term: string) {
    Row({ space: 12 }) {
      Image($r('app.media.ic_history'))
        .width(18)
        .height(18)
        .fillColor(COLOR_FAINT)
      Text(term)
        .fontSize(FONT_BODY)
        .fontColor(COLOR_INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      ToolButton({
        icon: $r('app.media.ic_close'),
        label: `删除搜索记录 ${term}`,
        tint: COLOR_FAINT,
        iconSize: 13,
        onTap: () => {
          library.removeSearch(term);
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: TOUCH_SIZE })
    .padding({ left: PAGE_GUTTER, right: 4 })
    .clickEffect(PRESS_BUTTON)
    .onClick(() => {
      this.query = term;
    })
  }

  @Builder
  idle() {
    List() {
      ListItem() {
        Column({ space: 6 }) {
          Text(this.explain())
            .fontSize(FONT_SMALL)
            .lineHeight(18)
            .fontColor(COLOR_MUTED)
          if (settings.incognito) {
            Text('无痕模式 · 不记录本次搜索')
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_ACCENT_INK)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 12, bottom: 10 })
      }
      if (!settings.incognito && this.store.recentSearches.length > 0) {
        ListItem() {
          Row() {
            Text('最近搜索')
              .fontSize(FONT_TITLE)
              .fontWeight(FontWeight.Bold)
              .fontColor(COLOR_INK)
              .layoutWeight(1)
            TextAction({
              label: '清空',
              ink: COLOR_MUTED,
              hint: '清空搜索记录',
              onTap: () => {
                library.clearSearches();
              }
            })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: 4 })
        }
        ForEach(this.store.recentSearches, (term: string) => {
          ListItem() {
            this.recentRow(term)
          }
        }, (term: string) => term)
      }
      if (this.scope !== SearchScope.CURRENT && catalog.count > 0) {
        ListItem() {
          ActionRow({
            icon: $r('app.media.ic_database'),
            label: '清空收录',
            note: '浏览过的在线视频会自动收录，方便以后搜索',
            detail: `${catalog.count} 条`,
            onTap: () => {
              this.clearCatalog();
            }
          })
        }
      }
    }
    .width('100%')
    .height('100%')
    .contentEndOffset(appUi.bottomInset + 16)
    .scrollBar(BarState.Off)
    .onScrollStart(() => {
      this.getUIContext().getFocusController().clearFocus();
    })
  }

  @Builder
  results() {
    List({ space: 8 }) {
      ForEach(this.session.authors, (handle: string) => {
        ListItem() {
          ActionRow({
            icon: $r('app.media.ic_profile'),
            label: `@${handle}`,
            detail: '已关注',
            arrow: true,
            onTap: () => {
              this.remember();
              appNav.openWithId(Routes.AUTHOR, handle);
            }
          })
        }
      }, (handle: string) => `author:${handle}`)
      ListItem() {
        Row() {
          Text(`${this.session.hits.length} 个视频`)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
            .layoutWeight(1)
          TextAction({
            label: '全部下载',
            usable: this.session.hits.length > 0,
            onTap: () => {
              this.downloadAll();
            }
          })
        }
        .width('100%')
      }
      LazyForEach(this.source, (cell: Cell<SearchHit>, index: number) => {
        ListItem() {
          VideoRow({
            video: cell.value.video,
            list: 'search',
            caption: cell.value.detail,
            words: this.words,
            onPlay: () => {
              this.play(cell.value);
            }
          }) {
            ToolButton({
              icon: $r('app.media.ic_more'),
              label: '更多操作',
              tint: COLOR_FAINT,
              iconSize: 18,
              onTap: () => {
                this.menuKey = videoKey(cell.value.video);
                this.sheet.show(SHEET_MENU);
              }
            })
          }
        }
        .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (cell: Cell<SearchHit>) => cell.key)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(appUi.bottomInset + 16)
    .scrollBar(BarState.Off)
    .cachedCount(4)
    .onScrollStart(() => {
      this.getUIContext().getFocusController().clearFocus();
    })
  }

  @Builder
  empty() {
    EmptyView({
      icon: $r('app.media.ic_search'),
      title: '没有找到',
      message: this.scope === SearchScope.CURRENT ? '当前列表没有匹配的视频。' : '只能找到收录过的内容，试试其他关键词或分类。',
      actionLabel: this.scope === SearchScope.ALL ? '清空关键词' : '搜索全部',
      onAction: () => {
        if (this.scope === SearchScope.ALL) {
          this.query = '';
        } else {
          this.scope = SearchScope.ALL;
        }
      }
    }) {
      if (this.scope === SearchScope.CURRENT && feeds.discover.pager.hasNext) {
        TextAction({
          label: feeds.discover.pager.loadingMore ? '正在加载' : '加载下一页并搜索',
          usable: !feeds.discover.pager.loadingMore,
          onTap: () => {
            feeds.discover.pager.more(true).then(() => {
              this.run();
            });
          }
        })
      }
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_MENU && this.menuVideo !== null) {
      VideoMenu({
        video: this.menuVideo,
        onClose: () => {
          this.sheet.hide();
        }
      })
    }
  }

  build() {
    NavDestination() {
      Column() {
        SearchHeader({
          value: this.query,
          placeholder: this.hint(),
          autoFocus: this.param.query.length === 0,
          onInput: (value: string) => {
            this.query = value;
          },
          onSearch: () => {
            this.remember();
          },
          onBack: () => {
            appNav.back();
          }
        })
        SlideTabs({
          labels: this.labels,
          active: this.scopes.findIndex((choice: Choice<SearchScope>): boolean => choice.value === this.scope),
          onPick: (index: number) => {
            this.scope = this.scopes[index].value;
          }
        })
        Column() {
          if (this.words.length === 0) {
            this.idle()
          } else if (this.session.hits.length > 0 || this.session.authors.length > 0) {
            this.results()
          } else if (this.session.searching) {
            ListSkeleton()
          } else {
            this.empty()
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
