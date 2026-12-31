import { common } from '@kit.AbilityKit';
import { ChannelBar } from '../components/ChannelBar';
import { StateView } from '../components/StateView';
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
    if (this.activeSpec !== null && this.currentTab !== 2) {
      Column() {
        Row() {
          Text(this.activeSpec.name)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .layoutWeight(1)
          Text('↻')
            .fontSize(20)
            .fontColor('#FFFFFF')
            .padding(6)
            .onClick(() => {
              this.reload();
            })
        }
        .width('100%')
        .padding({ left: 14, right: 8, top: 8 })
        ChannelBar({
          options: this.activeSpec.channels,
          selectedId: this.channelId,
          onSelect: (option: PluginOption) => {
            if (option.id !== this.channelId) {
              this.channelId = option.id;
              this.reload();
            }
          }
        })
        ChannelBar({
          options: this.activeSpec.sorts,
          selectedId: this.sortId,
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
          onSelect: (option: PluginOption) => {
            if (option.id !== this.categoryId) {
              this.categoryId = option.id;
              this.reload();
            }
          }
        })
      }
      .width('100%')
      .backgroundColor('#000000')
    }
  }

  @Builder
  feedContent() {
    if (this.activeSpec === null) {
      StateView({
        title: '还没有数据源插件',
        message: 'ArkXtok 不内置数据源，先导入一个 JSON 插件才能刷视频',
        actionLabel: '去导入插件',
        onAction: () => {
          this.goTab(2);
        }
      })
    } else if (this.loading && this.items.length === 0) {
      Column({ space: 14 }) {
        LoadingProgress()
          .width(44)
          .height(44)
          .color('#FE2C55')
        Text('加载中…')
          .fontSize(14)
          .fontColor('#AAAAAA')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#000000')
    } else if (this.errorText.length > 0 && this.items.length === 0) {
      StateView({
        title: '加载失败',
        message: this.errorText,
        actionLabel: '重试',
        onAction: () => {
          this.reload();
        }
      })
    } else if (this.items.length === 0) {
      StateView({
        title: '暂无内容',
        message: '当前频道没有返回视频，换个频道或稍后再试',
        actionLabel: '刷新',
        onAction: () => {
          this.reload();
        }
      })
    } else {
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
    }
  }

  @Builder
  discoverContent() {
    if (this.activeSpec === null) {
      StateView({
        title: '还没有数据源插件',
        message: 'ArkXtok 不内置数据源，先导入一个 JSON 插件才能刷视频',
        actionLabel: '去导入插件',
        onAction: () => {
          this.goTab(2);
        }
      })
    } else if (this.loading && this.items.length === 0) {
      Column({ space: 14 }) {
        LoadingProgress()
          .width(44)
          .height(44)
          .color('#FE2C55')
        Text('加载中…')
          .fontSize(14)
          .fontColor('#AAAAAA')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#000000')
    } else if (this.errorText.length > 0 && this.items.length === 0) {
      StateView({
        title: '加载失败',
        message: this.errorText,
        actionLabel: '重试',
        onAction: () => {
          this.reload();
        }
      })
    } else if (this.items.length === 0) {
      StateView({
        title: '暂无内容',
        message: '当前频道没有返回视频，换个频道或稍后再试',
        actionLabel: '刷新',
        onAction: () => {
          this.reload();
        }
      })
    } else {
      DiscoverPage({
        items: this.items,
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

  build() {
    Column() {
      this.headerBar()
      Tabs({ barPosition: BarPosition.End, index: this.currentTab, controller: this.tabsController }) {
        TabContent() {
          this.feedContent()
        }
        .tabBar('首页')

        TabContent() {
          this.discoverContent()
        }
        .tabBar('发现')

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
        .tabBar('插件')
      }
      .width('100%')
      .layoutWeight(1)
      .backgroundColor('#000000')
      .barBackgroundColor('#111111')
      .onChange((index: number) => {
        this.currentTab = index;
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
