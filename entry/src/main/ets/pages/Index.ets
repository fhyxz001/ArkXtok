import { common } from '@kit.AbilityKit';
import { ChannelBar } from '../components/ChannelBar';
import { StateView } from '../components/StateView';
import {
  COLOR_BG,
  COLOR_CARD,
  COLOR_HEART,
  COLOR_MUTED,
  COLOR_WHITE,
  COLOR_WHITE_68
} from '../components/Theme';
import { MediaItem } from '../model/MediaItem';
import { fetchPage } from '../plugin/PluginEngine';
import { PageResult } from '../plugin/PluginMapping';
import { PluginOption, PluginSpec } from '../plugin/PluginSpec';
import { InstalledPlugin, PluginStore } from '../plugin/PluginStore';
import { DiscoverPage } from './DiscoverPage';
import { FeedPage } from './FeedPage';
import { PluginsPage } from './PluginsPage';

/**
 * 三 Tab 容器 + 全局状态：当前插件、频道/排序/分类选择、视频列表与分页。
 * 首页与发现共用同一份数据。
 */
@Entry
@Component
struct Index {
  @StorageProp('appInForeground') appInForeground: boolean = true;

  @State private filtersOpen: boolean = false;
  @State private currentTab: number = 0;
  @State private plugins: InstalledPlugin[] = [];
  @State private activeId: string = '';
  @State private activeSpec: PluginSpec | null = null;
  @State private channelId: string = '';
  @State private sortId: string = '';
  @State private categoryId: string = '';
  @State private items: MediaItem[] = [];
  @State private currentIndex: number = 0;
  @State private muted: boolean = false;
  @State private loading: boolean = false;
  @State private loadingMore: boolean = false;
  @State private refreshing: boolean = false;
  @State private errorText: string = '';

  private store: PluginStore = new PluginStore();
  private page: number = 1;
  private hasNext: boolean = false;
  private loadToken: number = 0;
  private tabsController: TabsController = new TabsController();

  aboutToAppear(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.store.init(context);
    this.syncFromStore();
    if (this.activeSpec !== null) {
      this.reload();
    }
  }

  private syncFromStore(): void {
    this.plugins = this.store.list().slice();
    const active: InstalledPlugin | null = this.store.activePlugin();
    this.activeId = active === null ? '' : active.spec.id;
    this.activeSpec = active === null ? null : active.spec;
    this.resetSelections();
  }

  private resetSelections(): void {
    const spec: PluginSpec | null = this.activeSpec;
    this.channelId = spec !== null && spec.channels.length > 0 ? spec.channels[0].id : '';
    this.sortId = spec !== null && spec.sorts.length > 0 ? spec.sorts[0].id : '';
    this.categoryId = spec !== null && spec.categories.length > 0 ? spec.categories[0].id : '';
  }

  private selectedValue(options: PluginOption[], selectedId: string): string {
    for (let i = 0; i < options.length; i++) {
      if (options[i].id === selectedId) {
        return options[i].value;
      }
    }
    return options.length > 0 ? options[0].value : '';
  }

  private async reload(): Promise<void> {
    const spec: PluginSpec | null = this.activeSpec;
    if (spec === null) {
      this.items = [];
      return;
    }
    const token: number = ++this.loadToken;
    this.loading = true;
    this.errorText = '';
    this.page = spec.pagination.pageStart;
    this.hasNext = false;
    try {
      const result: PageResult = await fetchPage(spec, {
        page: this.page,
        channel: this.selectedValue(spec.channels, this.channelId),
        sort: this.selectedValue(spec.sorts, this.sortId),
        category: this.selectedValue(spec.categories, this.categoryId)
      });
      if (token !== this.loadToken) {
        return;
      }
      this.items = result.items;
      this.hasNext = result.hasNext;
      this.currentIndex = 0;
    } catch (e) {
      if (token !== this.loadToken) {
        return;
      }
      this.items = [];
      this.errorText = '加载失败，请检查网络或插件配置后重试';
    } finally {
      if (token === this.loadToken) {
        this.loading = false;
        this.refreshing = false;
      }
    }
  }

  private async loadMore(): Promise<void> {
    const spec: PluginSpec | null = this.activeSpec;
    if (spec === null || this.loading || this.loadingMore || !this.hasNext) {
      return;
    }
    const token: number = this.loadToken;
    this.loadingMore = true;
    try {
      const nextPage: number = this.page + 1;
      const result: PageResult = await fetchPage(spec, {
        page: nextPage,
        channel: this.selectedValue(spec.channels, this.channelId),
        sort: this.selectedValue(spec.sorts, this.sortId),
        category: this.selectedValue(spec.categories, this.categoryId)
      });
      if (token !== this.loadToken) {
        return;
      }
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < this.items.length; i++) {
        seen.add(this.items[i].id);
      }
      const merged: MediaItem[] = this.items.slice();
      for (let i = 0; i < result.items.length; i++) {
        if (!seen.has(result.items[i].id)) {
          seen.add(result.items[i].id);
          merged.push(result.items[i]);
        }
      }
      this.items = merged;
      this.page = nextPage;
      this.hasNext = result.hasNext;
    } catch (e) {
      if (token === this.loadToken) {
        this.hasNext = false;
      }
    } finally {
      this.loadingMore = false;
    }
  }

  private onPluginChanged(): void {
    this.filtersOpen = false;
    this.loadToken++;
    this.loading = false;
    this.refreshing = false;
    this.syncFromStore();
    this.items = [];
    this.currentIndex = 0;
    this.errorText = '';
    if (this.activeSpec !== null) {
      this.reload();
    }
  }

  private goTab(index: number): void {
    this.currentTab = index;
    this.tabsController.changeIndex(index);
  }

  private openSource(url: string): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    context.openLink(url, { appLinkingOnly: false }).catch(() => {
    });
  }

  @Builder
  headerBar() {
    if (this.activeSpec !== null) {
      Column() {
        Row() {
          Button({ type: ButtonType.Circle }) {
            if (this.loading) {
              LoadingProgress().width(21).height(21).color(COLOR_WHITE)
            } else {
              Image($r('app.media.ic_refresh')).width(23).height(23)
            }
          }
          .width(44).height(44).backgroundColor(Color.Transparent)
          .accessibilityText('刷新视频').enabled(!this.loading)
          .onClick(() => { this.reload(); })
          Column() {
            if (this.activeSpec.channels.length > 0) {
              ChannelBar({
                options: this.activeSpec.channels,
                selectedId: this.channelId,
                variant: 'tab',
                onSelect: (option: PluginOption) => {
                  if (option.id !== this.channelId) {
                    this.filtersOpen = false;
                    this.channelId = option.id;
                    this.reload();
                  }
                }
              })
            } else {
              Text(this.activeSpec.name)
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor(COLOR_WHITE)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1)
          if (this.activeSpec.sorts.length > 0 || this.activeSpec.categories.length > 0) {
            Button({ type: ButtonType.Circle }) {
              Image($r('app.media.ic_filter')).width(24).height(24)
                .fillColor(this.filtersOpen ? COLOR_HEART : COLOR_WHITE)
            }
            .width(44).height(44).backgroundColor(Color.Transparent)
            .accessibilityText(this.filtersOpen ? '收起筛选' : '展开筛选')
            .onClick(() => { this.filtersOpen = !this.filtersOpen; })
          } else {
            Column().width(44)
          }
        }
        .width('100%').height(54).padding({ left: 6, right: 6 })
        if (this.filtersOpen) {
          ChannelBar({
            options: this.activeSpec.sorts,
            selectedId: this.sortId,
            variant: 'chip',
            onSelect: (option: PluginOption) => {
              if (option.id !== this.sortId) {
                this.sortId = option.id;
                this.reload();
              }
            }
          })
          ChannelBar({
            options: this.activeSpec.categories,
            selectedId: this.categoryId,
            variant: 'chip',
            onSelect: (option: PluginOption) => {
              if (option.id !== this.categoryId) {
                this.categoryId = option.id;
                this.reload();
              }
            }
          })
        }
      }
      .width('100%')
      .padding({ bottom: this.filtersOpen ? 10 : 0 })
      .backgroundColor(this.filtersOpen ? '#F218181C' : Color.Transparent)
    }
  }

  @Builder
  loadingView() {
    Column({ space: 12 }) {
      LoadingProgress().width(32).height(32).color(COLOR_HEART)
      Text('正在加载视频').fontSize(14).fontColor(COLOR_MUTED)
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center)
  }

  @Builder
  mediaContent(discover: boolean) {
    if (this.activeSpec === null) {
      StateView({
        symbol: $r('app.media.ic_stack'),
        title: '导入插件，开始刷视频',
        message: 'ArkXtok 不内置视频源。你可以选择本地文件、输入链接或粘贴 JSON。',
        actionLabel: '导入插件',
        onAction: () => {
          this.goTab(2);
        }
      })
    } else if (this.loading && this.items.length === 0) {
      this.loadingView()
    } else if (this.errorText.length > 0 && this.items.length === 0) {
      StateView({
        symbol: $r('app.media.ic_refresh'),
        title: '加载失败',
        message: this.errorText,
        actionLabel: '重试',
        onAction: () => {
          this.reload();
        }
      })
    } else if (this.items.length === 0) {
      StateView({
        symbol: $r('app.media.ic_grid'),
        title: '暂无内容',
        message: '当前频道没有返回视频，换个频道或稍后再试',
        actionLabel: '刷新',
        onAction: () => {
          this.reload();
        }
      })
    } else if (!discover) {
      FeedPage({
        items: this.items,
        currentIndex: $currentIndex,
        muted: $muted,
        active: this.currentTab === 0,
        appInForeground: this.appInForeground,
        onLoadMore: () => {
          this.loadMore();
        },
        onOpenSource: (url: string) => {
          this.openSource(url);
        }
      })
    } else {
      DiscoverPage({
        items: this.items,
        selectedIndex: this.currentIndex,
        refreshing: $refreshing,
        onSelect: (index: number) => {
          this.currentIndex = index;
          this.goTab(0);
        },
        onLoadMore: () => {
          this.loadMore();
        },
        onRefresh: () => {
          this.reload();
        }
      })
    }
  }

  @Builder
  tabLabel(label: string, index: number) {
    Column() {
      Divider().color('#22FFFFFF').strokeWidth(0.5)
      Row({ space: 7 }) {
        if (index === 1) {
          Image($r('app.media.ic_grid')).width(19).height(19)
            .opacity(this.currentTab === index ? 1 : 0.65)
        }
        Text(label)
          .fontSize(this.currentTab === index ? 17 : 16)
          .fontWeight(this.currentTab === index ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.currentTab === index ? COLOR_WHITE : COLOR_WHITE_68)
          .maxLines(1)
      }.layoutWeight(1).justifyContent(FlexAlign.Center)
    }
    .width('100%').height(54)
  }

  build() {
    Column() {
      Tabs({ barPosition: BarPosition.End, index: this.currentTab, controller: this.tabsController }) {
        TabContent() {
          Stack({ alignContent: Alignment.TopStart }) {
            this.mediaContent(false)
            Column() {
              this.headerBar()
            }
            .width('100%')
            .padding({ bottom: 16 })
            .linearGradient({ direction: GradientDirection.Bottom,
              colors: [['#AD000000', 0], ['#66000000', 0.65], ['#00000000', 1]] })
          }.width('100%').height('100%')
        }
        .tabBar(this.tabLabel('首页', 0))

        TabContent() {
          Column() {
            this.headerBar()
            Column() {
              this.mediaContent(true)
            }.width('100%').layoutWeight(1)
          }.width('100%').height('100%').backgroundColor(COLOR_CARD)
        }
        .tabBar(this.tabLabel('发现', 1))

        TabContent() {
          PluginsPage({
            plugins: this.plugins,
            activeId: this.activeId,
            onConfirmImport: (installed: InstalledPlugin) => {
              this.store.addAndActivate(installed);
              this.onPluginChanged();
              this.goTab(0);
            },
            onActivate: (id: string) => {
              this.store.setActive(id);
              this.onPluginChanged();
            },
            onRemove: (id: string) => {
              this.store.remove(id);
              this.onPluginChanged();
            }
          })
        }
        .tabBar(this.tabLabel('插件', 2))
      }
      .width('100%')
      .height('100%')
      .backgroundColor(COLOR_BG)
      .barHeight(54)
      .barBackgroundColor(COLOR_BG)
      .onChange((index: number) => {
        this.filtersOpen = false;
        this.currentTab = index;
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }
}
