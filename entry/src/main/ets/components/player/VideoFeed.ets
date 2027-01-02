import { errorText } from '../../common/AppError';
import { appNav } from '../../common/AppNav';
import { AppUi, appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { AuthorRecord, VideoItem, VideoRecord, videoKey } from '../../model/Video';
import { Cast, cast, CastTarget } from '../../service/Cast';
import { Pip, pip, PipTarget } from '../../service/Pip';
import { PlayQueue, QueueItem } from '../../service/PlayQueue';
import { Records, records } from '../../service/Records';
import { Settings, settings } from '../../service/Settings';
import { Sources, sources } from '../../service/Sources';
import { DuoLoading } from '../motion/DuoLoading';
import { Haptics } from '../motion/Haptics';
import { FADE_FAST } from '../motion/Motion';
import { COLOR_WHITE, VIDEO_BG } from '../Theme';
import { backGuard } from '../ui/BackGuard';
import { ToolButton } from '../ui/Buttons';
import { ListSource } from '../ui/ListSource';
import { SheetHost, sheetOptions } from '../ui/Sheets';
import { LandscapeControls } from './LandscapeControls';
import { isZoomed } from './logic/GestureLogic';
import { PlayerPanel } from './PlayerPanel';
import { CastPanel, MarksPanel, MorePanel, OptionsPanel, QueuePanel, SpeedPanel } from './PlayerPanels';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { TopHint } from './PlayerStatus';
import { playerWindow } from './PlayerWindow';
import { VideoPage } from './VideoPage';

/** 在第一条继续下拉超过这个距离后松手，触发刷新 */
const PULL_REFRESH: number = 76;

/** 被其他页面或频道盖住这么久之后，交还解码器 */
const PARK_AFTER_MS: number = 12000;

/** 播控中心、画中画与投屏设备发来的指令都转给会话 */
class RemoteTarget implements CastTarget, PipTarget {
  private readonly session: PlayerSession;

  constructor(session: PlayerSession) {
    this.session = session;
  }

  play(): void {
    this.session.current?.setWanted(true);
  }

  pause(): void {
    this.session.current?.setWanted(false);
  }

  next(): void {
    this.session.next();
  }

  previous(): void {
    this.session.previous();
  }

  seek(positionMs: number): void {
    this.session.jump(positionMs);
  }

  /** 电视播完一条，按播放方式决定循环还是换下一条 */
  ended: () => void = () => {
    if (this.session.current !== null) {
      this.session.advance(this.session.current);
    }
  };
}

/**
 * 沉浸式竖屏信息流：上下翻页、提示气泡、横屏控制栏与底部面板。
 * 首页的每个频道和播放页都用它，来源只由 PlayerSession 里的队列决定。
 */
@ComponentV2
export struct VideoFeed {
  @Param @Require session: PlayerSession;
  /** 与 session.queue 相同，单独传入才能监听条目变化 */
  @Param @Require queue: PlayQueue;
  /** 页面正在显示。前后台由组件自己处理 */
  @Param active: boolean = false;
  @Param homeFeed: boolean = false;
  @Param bottomGap: number = 0;
  /** 提示气泡离状态栏的距离，避开页面自己的标题栏 */
  @Param topGap: number = 64;
  @Param exitLabel: string = '返回';
  /** 支持在第一条下拉刷新 */
  @Param refreshable: boolean = false;
  @Param refreshing: boolean = false;
  @Event onExit: () => void = () => {
  };
  @Event onRefresh: () => void = () => {
  };
  /** 队列被清空（全部不感兴趣或删除） */
  @Event onEmpty: () => void = () => {
  };
  @Local private ui: AppUi = appUi;
  @Local private prefs: Settings = settings;
  @Local private marks: Records = records;
  @Local private screen: Cast = cast;
  @Local private floating: Pip = pip;
  @Local private origins: Sources = sources;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private lockProgress: number = 0;
  /** 第一条继续下拉的距离 */
  @Local private pull: number = 0;
  private swiper: SwiperController = new SwiperController();
  private source: ListSource<QueueItem> = new ListSource<QueueItem>((item: QueueItem): string => item.key);
  /**
   * Swiper 实际停在哪一页，只在翻页落定后更新。
   * 其他属性变化时 index() 会跟着重新下发：给旧页码会跳回去，提前给目标页码则没有翻页动画。
   */
  private shownIndex: number = 0;
  private moving: boolean = false;
  /** 翻页动画中不能改动数据源，等动画结束再同步 */
  private pendingSync: boolean = false;
  private castAttached: boolean = false;
  /** 系统栏是由这个信息流隐藏的，离开时负责恢复 */
  private hidBars: boolean = false;
  private parkTimer: number = -1;
  private syncTimer: number = -1;

  aboutToAppear(): void {
    this.shownIndex = this.queue.index;
    this.source.replace(this.queue.items);
    this.session.navigate = (index: number, animated: boolean) => {
      this.swiper.changeIndex(index, animated);
    };
    this.syncActive();
    if (this.homeFeed) {
      backGuard.register(`feed:${this.session.owner}`, (): boolean => this.active && this.session.stepBack());
    }
  }

  aboutToDisappear(): void {
    if (this.homeFeed) {
      backGuard.unregister(`feed:${this.session.owner}`);
    }
    clearTimeout(this.parkTimer);
    clearTimeout(this.syncTimer);
    this.leaveImmersive();
    this.detachCast();
    if (this.floating.active && this.active) {
      pip.stop().catch(() => {
      });
    }
  }

  // —— 状态同步 ——

  @Monitor('active', 'ui.foreground', 'floating.active')
  onActiveChange(): void {
    this.syncActive();
  }

  private syncActive(): void {
    this.session.setActive(this.active && (appUi.foreground || pip.active));
    clearTimeout(this.parkTimer);
    if (!this.active) {
      this.parkTimer = setTimeout(() => {
        this.session.park();
      }, PARK_AFTER_MS);
      // 被其他页面盖住：恢复竖屏与系统栏，不影响上面的页面。
      this.leaveImmersive();
    } else {
      this.syncImmersive();
    }
  }

  /** 清屏与横屏时隐藏系统栏；首页同时收起底部导航 */
  @Monitor('session.clean', 'ui.landscape')
  onImmersiveChange(): void {
    if (this.active) {
      if (!appUi.landscape) {
        this.session.locked = false;
      }
      this.syncImmersive();
    }
  }

  private syncImmersive(): void {
    const immersive: boolean = this.session.clean || appUi.landscape;
    if (immersive || this.hidBars) {
      this.hidBars = immersive;
      playerWindow.setBarsHidden(immersive);
      if (this.homeFeed) {
        appNav.immersive = immersive;
      }
    }
  }

  private leaveImmersive(): void {
    if (this.hidBars) {
      this.hidBars = false;
      playerWindow.setBarsHidden(false);
      playerWindow.setLandscape(false);
      if (this.homeFeed) {
        appNav.immersive = false;
      }
    }
  }

  @Monitor('prefs.player')
  onPrefsChange(): void {
    this.session.applyPrefs();
  }

  @Monitor('queue.items')
  onItemsChange(): void {
    if (this.moving) {
      this.pendingSync = true;
    } else {
      this.syncItems();
    }
  }

  private syncItems(): void {
    this.pendingSync = false;
    const before: string = this.session.current === null ? '' : this.session.current.key;
    this.source.replace(this.queue.items);
    this.session.syncItems();
    if (this.queue.items.length === 0) {
      this.sheet.hide();
      this.onEmpty();
    } else if (this.queue.index !== this.shownIndex ||
      (this.session.current !== null && this.session.current.key !== before)) {
      // 当前条被移除，或它前面的条目被移除：让画面停在队列的当前条。
      this.shownIndex = this.queue.index;
      this.swiper.changeIndex(this.queue.index, false);
    }
  }

  /** 播放过程中标记不感兴趣或屏蔽作者后，把相关视频移出当前队列 */
  @Monitor('marks.ignored', 'marks.blocks')
  onRecordsChange(monitor: IMonitor): void {
    const ignored: IMonitorValue<VideoRecord[]> | undefined = monitor.value<VideoRecord[]>('marks.ignored');
    const blocks: IMonitorValue<AuthorRecord[]> | undefined = monitor.value<AuthorRecord[]>('marks.blocks');
    const keys: string[] = [];
    if (ignored !== undefined && monitor.dirty.includes('marks.ignored')) {
      const known: string[] = ignored.before.map((record: VideoRecord): string => videoKey(record.video));
      for (const record of ignored.now) {
        const key: string = videoKey(record.video);
        if (!known.includes(key)) {
          keys.push(key);
        }
      }
    }
    if (blocks !== undefined && monitor.dirty.includes('marks.blocks')) {
      const known: string[] = blocks.before.map((record: AuthorRecord): string => record.handle);
      const added: string[] = blocks.now.map((record: AuthorRecord): string => record.handle)
        .filter((handle: string): boolean => !known.includes(handle));
      for (const item of this.queue.items) {
        if (added.includes(item.video.author.toLowerCase())) {
          keys.push(item.key);
        }
      }
    }
    this.session.remove(keys);
  }

  /** 查到原帖后，操作栏的作者与「原帖」按钮立即可用 */
  @Monitor('origins.resolved')
  onLinksResolved(): void {
    const video: VideoItem | null = this.origins.resolved;
    if (video === null) {
      return;
    }
    const key: string = videoKey(video);
    if (this.queue.items.some((item: QueueItem): boolean => item.key === key)) {
      this.queue.update(video);
    }
  }

  /** 连上播控会话后，翻页时把视频信息同步过去；正在投屏时电视会跟着换片 */
  @Monitor('session.current')
  onSlotChange(): void {
    this.syncCast();
    if (this.active && pip.active) {
      // 用户在应用里翻到了别的视频，小窗里的画面已经不是当前条。
      pip.stop().catch(() => {
      });
    }
  }

  private syncCast(): void {
    const slot: PlayerSlot | null = this.session.current;
    if (!this.castAttached || slot === null || slot.isAlbum()) {
      return;
    }
    cast.setVideo(slot.item.video, slot.positionMs(), slot.durationMs()).catch((error: Error) => {
      if (cast.active) {
        notices.show(errorText(error, '投屏失败'));
      }
    });
    this.syncCastState();
  }

  private syncCastState(): void {
    const slot: PlayerSlot | null = this.session.current;
    if (this.castAttached && !cast.active && slot !== null) {
      cast.setState(slot.wanted && !slot.finished, slot.positionMs(), settings.player.playbackRate);
    }
  }

  @Monitor('screen.active')
  onCastChange(): void {
    // 投屏开始后本机停下，结束后恢复；由 apply() 按 cast.active 决定。
    if (this.active && this.session.current !== null) {
      this.session.current.apply();
    }
  }

  @Monitor('screen.positionMs', 'screen.durationMs')
  onCastProgress(): void {
    if (this.active && cast.active) {
      this.session.current?.scrubber.duration(cast.durationMs);
      this.session.current?.scrubber.progress(cast.positionMs);
    }
  }

  // —— 面板 ——

  private openPanel(panel: PlayerPanel): void {
    if (panel === PlayerPanel.CAST && !this.castAttached) {
      this.castAttached = true;
      cast.attach(new RemoteTarget(this.session)).then(() => {
        this.syncCast();
      }).catch((error: Error) => {
        this.castAttached = false;
        notices.show(errorText(error, '投屏暂时不可用'));
      });
    }
    this.sheet.show(panel);
  }

  /** 关掉投屏面板又没有连接设备时，不保留播控会话 */
  @Monitor('sheet.open')
  onSheetChange(): void {
    if (!this.sheet.open && !cast.active) {
      this.detachCast();
    }
  }

  private detachCast(): void {
    if (this.castAttached) {
      this.castAttached = false;
      cast.detach().catch(() => {
      });
    }
  }

  private stopCast(): void {
    this.sheet.hide();
    cast.stop().then((positionMs: number) => {
      this.session.jump(positionMs);
      this.session.current?.setWanted(true);
      this.detachCast();
    }).catch((error: Error) => {
      notices.show(errorText(error, '停止投屏失败'));
    });
  }

  private startPip(): void {
    const slot: PlayerSlot | null = this.session.current;
    if (slot === null || slot.controller === null || slot.engine === null) {
      return;
    }
    slot.setWanted(true);
    pip.start(slot.controller, slot.engine.videoWidth, slot.engine.videoHeight, new RemoteTarget(this.session))
      .catch((error: Error) => {
        notices.show(errorText(error, '无法进入画中画'));
      });
  }

  /** @Monitor 的路径不能穿过可能为空的对象，先算成普通值再监听 */
  @Computed
  get currentPlaying(): boolean {
    const slot: PlayerSlot | null = this.session.current;
    return slot !== null && slot.wanted && !slot.finished;
  }

  @Monitor('currentPlaying')
  onWantedChange(): void {
    if (this.active && pip.active && this.session.current !== null) {
      pip.setPlaying(this.session.current.wanted);
    }
    this.syncCastState();
  }

  private toggleOrientation(): void {
    this.session.clean = false;
    this.session.locked = false;
    playerWindow.setLandscape(!appUi.landscape);
  }

  // —— 翻页 ——

  private swipeDisabled(): boolean {
    const prefs: boolean = settings.player.brightnessGesture || settings.player.volumeGesture;
    return this.session.scrubbing || this.session.boosting || this.session.locked || isZoomed(this.session.zoom) ||
      (appUi.landscape && prefs);
  }

  private toolsVisible(): boolean {
    return !appUi.landscape && !pip.active && !this.session.clean && !this.session.scrubbing && !this.session.boosting;
  }

  private endMove(index: number): void {
    this.moving = false;
    this.shownIndex = index;
    this.session.moveTo(this.queueIndex(index));
    if (this.pendingSync) {
      // 一次翻页会先后收到 onChange 与 onAnimationEnd，都按旧列表编号；等它们处理完再换数据。
      clearTimeout(this.syncTimer);
      this.syncTimer = setTimeout(() => {
        if (!this.moving && this.pendingSync) {
          this.syncItems();
        }
      }, 0);
    }
  }

  /** Swiper 的页码对应它正在显示的列表；翻页途中队列可能已经增删，按 key 换算。找不到返回 -1 */
  private queueIndex(index: number): number {
    if (index < 0 || index >= this.source.totalCount()) {
      return -1;
    }
    const key: string = this.source.getData(index).key;
    const items: QueueItem[] = this.queue.items;
    return index < items.length && items[index].key === key ? index
      : items.findIndex((item: QueueItem): boolean => item.key === key);
  }

  private release(): void {
    const enough: boolean = this.refreshable && !this.refreshing && this.pull >= PULL_REFRESH;
    this.pull = 0;
    if (enough) {
      Haptics.pop();
      this.onRefresh();
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Swiper(this.swiper) {
        LazyForEach(this.source, (item: QueueItem) => {
          VideoPage({
            session: this.session,
            slot: this.session.slotFor(item),
            homeFeed: this.homeFeed,
            bottomGap: this.bottomGap,
            exitLabel: this.exitLabel,
            onPanel: (panel: PlayerPanel) => {
              this.openPanel(panel);
            },
            onExit: () => {
              this.onExit();
            },
            onFullscreen: () => {
              this.toggleOrientation();
            },
            onLockProgress: (progress: number) => {
              this.lockProgress = progress;
            }
          })
        }, (item: QueueItem) => item.key)
      }
      .index(this.shownIndex)
      .vertical(true)
      .loop(false)
      .indicator(false)
      .cachedCount(1)
      .disableSwipe(this.swipeDisabled())
      .effectMode(EdgeEffect.Spring)
      .width('100%')
      .height('100%')
      .backgroundColor(VIDEO_BG)
      .onSizeChange((_before: SizeOptions, after: SizeOptions) => {
        this.session.viewWidth = Number(after.width);
        this.session.viewHeight = Number(after.height);
      })
      .onGestureSwipe((index: number, info: SwiperAnimationEvent) => {
        this.moving = true;
        if (this.refreshable && index === 0) {
          const before: number = this.pull;
          this.pull = Math.max(0, info.currentOffset);
          if (before < PULL_REFRESH && this.pull >= PULL_REFRESH) {
            Haptics.tick();
          }
        }
      })
      .onAnimationStart((index: number, target: number) => {
        this.moving = true;
        if (index === 0 && this.pull > 0) {
          this.release();
        }
        // 松手就切换播放，不等动画结束；下一条已经准备好，滑入时就有画面。
        this.session.moveTo(this.queueIndex(target));
      })
      .onAnimationEnd((index: number) => {
        this.endMove(index);
      })
      .onChange((index: number) => {
        this.endMove(index);
      })

      if (this.pull > 0 || this.refreshing) {
        Row() {
          DuoLoading({ ballSize: 12, label: '正在刷新' })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: appUi.topInset + this.topGap + 6 })
        .opacity(this.refreshing ? 1 : Math.min(1, this.pull / PULL_REFRESH))
        .scale({
          x: this.refreshing ? 1 : 0.6 + 0.4 * Math.min(1, this.pull / PULL_REFRESH),
          y: this.refreshing ? 1 : 0.6 + 0.4 * Math.min(1, this.pull / PULL_REFRESH)
        })
        .hitTestBehavior(HitTestMode.None)
      }

      if (!this.homeFeed && this.toolsVisible()) {
        Row() {
          ToolButton({
            icon: $r('app.media.ic_playlist'),
            label: '播放列表',
            tint: COLOR_WHITE,
            onTap: () => {
              this.openPanel(PlayerPanel.QUEUE);
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .padding({ right: 8, top: appUi.topInset + 2, bottom: 20 })
        .linearGradient({ direction: GradientDirection.Bottom, colors: [['#8C000000', 0], ['#00000000', 1]] })
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(FADE_FAST)
      }

      if (!pip.active) {
        TopHint({ session: this.session, lockProgress: this.lockProgress, topGap: this.topGap })
      }

      if (appUi.landscape && !pip.active && this.session.current !== null && !this.session.current.isAlbum()) {
        LandscapeControls({
          session: this.session,
          slot: this.session.current,
          onPanel: (panel: PlayerPanel) => {
            this.openPanel(panel);
          },
          onExit: () => {
            playerWindow.setLandscape(false);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(VIDEO_BG)
    .bindSheet(this.sheet.open, this.panels(), sheetOptions(this.sheet))
  }

  @Builder
  panels() {
    Column() {
      if (this.session.current !== null) {
        if (this.sheet.kind === PlayerPanel.MORE) {
          MorePanel({
            session: this.session,
            slot: this.session.current,
            onClose: () => {
              this.sheet.hide();
            },
            onSwitch: (panel: PlayerPanel) => {
              this.openPanel(panel);
            },
            onRotate: () => {
              this.toggleOrientation();
            }
          })
        } else if (this.sheet.kind === PlayerPanel.MARKS) {
          MarksPanel({
            session: this.session,
            slot: this.session.current,
            onClose: () => {
              this.sheet.hide();
            }
          })
        } else if (this.sheet.kind === PlayerPanel.SPEED) {
          SpeedPanel({
            onClose: () => {
              this.sheet.hide();
            }
          })
        } else if (this.sheet.kind === PlayerPanel.OPTIONS) {
          OptionsPanel({
            session: this.session,
            onClose: () => {
              this.sheet.hide();
            },
            onSwitch: (panel: PlayerPanel) => {
              this.openPanel(panel);
            },
            onPip: () => {
              this.startPip();
            }
          })
        } else if (this.sheet.kind === PlayerPanel.QUEUE) {
          QueuePanel({
            session: this.session,
            onClose: () => {
              this.sheet.hide();
            }
          })
        } else if (this.sheet.kind === PlayerPanel.CAST) {
          CastPanel({
            onStop: () => {
              this.stopCast();
            }
          })
        }
      }
    }
    .width('100%')
  }
}
