import { appNav, MainTab, Routes, SearchParam } from '../common/AppNav';
import { appUi } from '../common/AppUi';
import { DUR_FAST, EASE_OUT } from '../components/motion/Motion';
import { SlidePosition, SlideTabs } from '../components/motion/SlideTabs';
import { isZoomed } from '../components/player/logic/GestureLogic';
import { PlayerSession } from '../components/player/PlayerSession';
import { PlayerSkeleton } from '../components/player/PlayerSkeleton';
import { VideoFeed } from '../components/player/VideoFeed';
import { COLOR_INK, COLOR_WHITE, FONT_CHANNEL, VIDEO_BG, VIDEO_TEXT_SHADOW } from '../components/Theme';
import { TextAction, ToolButton } from '../components/ui/Buttons';
import { EmptyView } from '../components/ui/EmptyView';
import { VideoItem, videoKey } from '../model/Video';
import { feeds, HomeChannel, HomeFeed, HomeRestorePoint } from '../service/Feeds';
import { nasHub } from '../service/NasHub';
import { NasServer, nasServer } from '../service/NasServer';
import { Network, network } from '../service/Network';
import { pip } from '../service/Pip';
import { PlayQueue } from '../service/PlayQueue';
import { sources } from '../service/Sources';

/** 顶部栏的高度，不含状态栏 */
const HOME_HEADER: number = 50;

/** 首页：左右滑动切换频道，上下滑动切换视频 */
@ComponentV2
export struct FeedPage {
  /** 首页页签可见，且上面没有盖着其他页面 */
  @Param active: boolean = false;
  @Local private home: HomeFeed = feeds.home;
  @Local private nas: NasServer = nasServer;
  @Local private net: Network = network;
  /** 正在拖动进度、缩放或清屏时，锁住频道并收起顶部栏 */
  @Local private busy: boolean = false;
  private swiper: SwiperController = new SwiperController();
  private slide: SlidePosition = new SlidePosition(0);
  /** 每个频道对象一个编号，更换来源后即使频道同名也会重建页面 */
  private serials: WeakMap<HomeChannel, number> = new WeakMap<HomeChannel, number>();
  private serial: number = 0;
  /** Swiper 实际停在哪个频道，只在翻页落定后更新；index() 重新下发时才不会跳回旧频道 */
  private shownIndex: number = 0;

  aboutToAppear(): void {
    this.home.ensureLoaded();
    this.shownIndex = Math.max(0, this.indexOf(this.home.currentId));
    this.slide.value = this.shownIndex;
  }

  /** 换了数据源，频道整体更新：回到当前频道所在的位置 */
  @Monitor('home.channels')
  onChannelsChange(): void {
    const index: number = Math.max(0, this.indexOf(this.home.currentId));
    this.shownIndex = index;
    this.slide.value = index;
    this.swiper.changeIndex(index, false);
  }

  @Monitor('home.currentId')
  onChannelSwitched(): void {
    this.busy = false;
  }

  /** 网络或 NAS 恢复后，之前加载失败的频道自动重来，不用手动点重试 */
  @Monitor('nas.online', 'net.online')
  onBackOnline(): void {
    const channel: HomeChannel | null = this.home.current();
    if (channel !== null && (nasServer.online || network.online) && channel.pager.items.length === 0 &&
      channel.pager.error.length > 0) {
      this.refresh();
    }
  }

  private indexOf(id: string): number {
    return this.home.channels.findIndex((channel: HomeChannel): boolean => channel.id === id);
  }

  private labels(): string[] {
    return this.home.channels.map((channel: HomeChannel): string => channel.label);
  }

  private choose(index: number): void {
    if (index >= 0 && index < this.home.channels.length && this.home.channels[index].id !== this.home.currentId) {
      this.home.select(this.home.channels[index].id);
    }
  }

  private channelKey(channel: HomeChannel): string {
    let serial: number | undefined = this.serials.get(channel);
    if (serial === undefined) {
      serial = ++this.serial;
      this.serials.set(channel, serial);
    }
    return `${serial}:${channel.id}`;
  }

  private refreshing(): boolean {
    const channel: HomeChannel | null = this.home.current();
    return channel !== null && channel.pager.loading;
  }

  private refresh(): void {
    if (!this.refreshing()) {
      this.home.refresh().catch(() => {
        // 失败原因由频道自己的错误状态显示。
      });
    }
  }

  private headerVisible(): boolean {
    return !this.busy && !appUi.landscape && !pip.active;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.home.source === null && !sources.loaded) {
        // 来源还没读完，不能急着让用户去添加。
        PlayerSkeleton()
      } else if (this.home.source === null) {
        this.guide()
      } else {
        Swiper(this.swiper) {
          ForEach(this.home.channels, (channel: HomeChannel) => {
            ChannelFeed({
              channel: channel,
              pagerRevision: channel.generation,
              active: this.active && this.home.currentId === channel.id,
              onRefresh: () => {
                this.refresh();
              },
              onBusy: (busy: boolean) => {
                if (this.home.currentId === channel.id) {
                  this.busy = busy;
                }
              }
            })
          }, (channel: HomeChannel) => this.channelKey(channel))
        }
        .index(this.shownIndex)
        .loop(false)
        .indicator(false)
        .cachedCount(1)
        .effectMode(EdgeEffect.Spring)
        .disableSwipe(this.busy || appUi.landscape || this.home.channels.length < 2)
        .width('100%')
        .height('100%')
        .onContentDidScroll((selected: number, index: number, position: number) => {
          this.slide.follow(selected, index, position);
        })
        .onAnimationStart((_index: number, target: number) => {
          this.choose(target);
        })
        .onChange((index: number) => {
          this.shownIndex = index;
          this.choose(index);
        })
        this.header()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(VIDEO_BG)
  }

  @Builder
  header() {
    Row() {
      ToolButton({
        icon: $r('app.media.ic_refresh'),
        label: '换一批',
        tint: COLOR_WHITE,
        iconSize: 22,
        usable: !this.refreshing(),
        onTap: () => {
          this.refresh();
        }
      })
      Column() {
        if (this.home.channels.length > 1) {
          SlideTabs({
            labels: this.labels(),
            active: Math.max(0, this.indexOf(this.home.currentId)),
            slide: this.slide,
            onVideo: true,
            centered: true,
            onPick: (index: number) => {
              this.swiper.changeIndex(index, true);
            }
          })
        } else if (this.home.channels.length === 1) {
          Text(this.home.channels[0].label)
            .fontSize(FONT_CHANNEL)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_WHITE)
            .textShadow(VIDEO_TEXT_SHADOW)
        }
      }
      .layoutWeight(1)
      ToolButton({
        icon: $r('app.media.ic_search'),
        label: '全局搜索',
        tint: COLOR_WHITE,
        iconSize: 22,
        onTap: () => {
          appNav.openSearch(new SearchParam());
        }
      })
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: appUi.topInset + 2, bottom: 16 })
    .linearGradient({ direction: GradientDirection.Bottom, colors: [['#80000000', 0], ['#00000000', 1]] })
    .opacity(this.headerVisible() ? 1 : 0)
    .translate({ y: this.headerVisible() ? 0 : -12 })
    .animation({ duration: DUR_FAST, curve: EASE_OUT })
    .enabled(this.headerVisible())
    .hitTestBehavior(this.headerVisible() ? HitTestMode.Transparent : HitTestMode.None)
  }

  /** 还没有任何数据源 */
  @Builder
  guide() {
    WithTheme({ colorMode: ThemeColorMode.DARK }) {
      EmptyView({
        icon: $r('app.media.ic_film'),
        title: '先添加一个视频来源',
        message: '连接家里的 NAS，就能直接看到它提供的全部来源；也可以导入数据源插件。',
        actionLabel: '连接我的 NAS',
        onAction: () => {
          appNav.open(nasHub.profile === null ? Routes.NAS_SETUP : Routes.NAS);
        }
      }) {
        TextAction({
          label: '导入数据源插件',
          ink: COLOR_INK,
          onTap: () => {
            appNav.open(Routes.PLUGINS);
          }
        })
      }
    }
  }
}

/** 一个频道。离开后保留播放位置，整批刷新后从第一条开始 */
@ComponentV2
struct ChannelFeed {
  @Param @Require channel: HomeChannel;
  /** 等于 channel.generation，变化表示换了一批内容 */
  @Param pagerRevision: number = 0;
  @Param active: boolean = false;
  @Event onRefresh: () => void = () => {
  };
  @Event onBusy: (busy: boolean) => void = (_busy: boolean) => {
  };
  @Local private session: PlayerSession | null = null;

  aboutToAppear(): void {
    this.openSession();
  }

  aboutToDisappear(): void {
    this.closeSession(true);
  }

  @Monitor('pagerRevision')
  onRevision(): void {
    this.closeSession(false);
    this.openSession();
  }

  // @Monitor 的路径不能穿过可能为空或不可观察的对象，先算成普通值再监听。

  @Computed
  get loadedCount(): number {
    return this.channel.pager.items.length;
  }

  @Computed
  get playingKey(): string {
    return this.session === null || this.session.current === null ? '' : this.session.current.key;
  }

  /** 正在拖动进度、倍速、清屏或缩放，首页应锁住频道并收起顶部栏 */
  @Computed
  get interacting(): boolean {
    const session: PlayerSession | null = this.session;
    return session !== null &&
      (session.scrubbing || session.boosting || session.clean || isZoomed(session.zoom));
  }

  @Monitor('loadedCount')
  onItems(): void {
    if (this.session === null) {
      this.openSession();
    }
  }

  @Monitor('playingKey')
  onCurrent(): void {
    if (this.playingKey.length > 0) {
      this.channel.currentKey = this.playingKey;
    }
  }

  @Monitor('interacting')
  onInteraction(): void {
    this.onBusy(this.interacting);
  }

  private openSession(): void {
    const items: VideoItem[] = this.channel.pager.items;
    if (items.length === 0) {
      return;
    }
    const restore: HomeRestorePoint | null = this.channel.restore;
    const key: string = restore === null ? this.channel.currentKey : restore.videoKey;
    const index: number = items.findIndex((item: VideoItem): boolean => videoKey(item) === key);
    const resumes: boolean = restore !== null && index >= 0 && restore.positionMs > 0;
    const queue: PlayQueue = PlayQueue.ofPager(this.channel.label, this.channel.pager, Math.max(0, index));
    this.session = new PlayerSession(`home:${this.channel.id}`, queue,
      resumes && restore !== null ? restore.positionMs : -1, restore === null || restore.playing);
    this.channel.restore = null;
  }

  private closeSession(remember: boolean): void {
    const session: PlayerSession | null = this.session;
    if (session === null) {
      return;
    }
    this.channel.restore = remember ? session.restorePoint() : null;
    this.session = null;
    session.dispose();
    this.onBusy(false);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.session !== null) {
        VideoFeed({
          session: this.session,
          queue: this.session.queue,
          active: this.active,
          homeFeed: true,
          topGap: HOME_HEADER,
          exitLabel: '换一批',
          refreshable: true,
          refreshing: this.channel.pager.loading,
          onRefresh: () => {
            this.onRefresh();
          },
          onExit: () => {
            this.onRefresh();
          },
          onEmpty: () => {
            this.closeSession(false);
            this.onRefresh();
          }
        })
      } else if (this.channel.pager.loading || this.channel.pager.loadingMore || !this.channel.pager.ready &&
        this.channel.pager.error.length === 0) {
        PlayerSkeleton()
      } else {
        WithTheme({ colorMode: ThemeColorMode.DARK }) {
          EmptyView({
            icon: this.channel.pager.error.length > 0 ? $r('app.media.ic_cloud_off') : $r('app.media.ic_film'),
            title: this.channel.pager.error.length > 0 ? '视频暂时加载失败' : '暂时没有新视频',
            message: this.channel.pager.error.length > 0 ? this.channel.pager.error : '可以切换频道，或去发现看看其他来源。',
            actionLabel: this.channel.pager.error.length > 0 ? '重新加载' : '刷新',
            busy: this.channel.pager.loading,
            onAction: () => {
              this.onRefresh();
            }
          }) {
            TextAction({
              label: '打开发现',
              ink: COLOR_INK,
              onTap: () => {
                appNav.switchTab(MainTab.DISCOVER);
              }
            })
          }
        }
      }
    }
    .width('100%')
    .height('100%')
  }
}
