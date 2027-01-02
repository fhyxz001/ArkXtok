import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatPosition, formatRelativeSeconds, formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { NasConnection, NasEntry, NasEntryType } from '../../model/Nas';
import { WatchRecord } from '../../model/Library';
import { VideoItem, videoKey, VideoOrigin, videoTitle } from '../../model/Video';
import { NasBrowser, NasFiles, nasFiles } from '../../service/NasFiles';
import { PlayQueue, QueueItem } from '../../service/PlayQueue';
import { searchTerms } from '../../service/Search';
import { settings } from '../../service/Settings';
import { watchHistory } from '../../service/WatchHistory';
import { BusyRow } from '../../components/nas/BusyRow';
import { CoverWall, WallSelection } from '../../components/media/CoverWall';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton } from '../../components/media/Skeletons';
import { coverId } from '../../components/media/VideoCard';
import { VideoMenu } from '../../components/media/VideoMenu';
import { VideoRow } from '../../components/media/VideoRow';
import { Haptics } from '../../components/motion/Haptics';
import { PRESS_BUTTON, PRESS_CARD, staggerRise } from '../../components/motion/Motion';
import { SlideTabs } from '../../components/motion/SlideTabs';
import {
  COLOR_ACCENT,
  COLOR_BG,
  COLOR_BORDER_STRONG,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_LABEL,
  PAGE_GUTTER,
  RADIUS_CARD,
  TOUCH_SIZE
} from '../../components/Theme';
import { PlainButton, PrimaryButton, ToolButton } from '../../components/ui/Buttons';
import { ChipOption, ChipStrip } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { SearchHeader } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ListSource } from '../../components/ui/ListSource';
import { ActionRow, NoteText } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';
import { UploadParam } from './UploadParam';

const TABS: string[] = ['文件', '混播', '离线'];
const TAB_FILES: number = 0;
const TAB_MIX: number = 1;
const TAB_OFFLINE: number = 2;

const SHEET_MENU: string = 'menu';
const SHEET_TOOLS: string = 'tools';
const SHEET_PINS: string = 'pins';

interface Crumb {
  name: string;
  path: string;
}

@Builder
export function NasFilesBuilder() {
  NasFilesPage()
}

/** 文件列表里的一个视频 */
@ComponentV2
struct FileRow {
  @Param @Require video: VideoItem;
  @Param @Require entry: NasEntry;
  @Param @Require selection: WallSelection;
  /** 离线状态变化后由页面加一 */
  @Param version: number = 0;
  @Event onPlay: (video: VideoItem) => void = () => {
  };
  @Event onMore: (video: VideoItem) => void = () => {
  };

  private checked(): boolean {
    return this.selection.keys.includes(videoKey(this.video));
  }

  private caption(): string {
    const offline: string = this.version >= 0 && nasFiles.isOffline(this.video) ? '已离线' : '';
    return [offline, formatSize(this.entry.size),
      formatRelativeSeconds(Math.floor(this.entry.modifiedMs / 1000), Date.now())]
      .filter((part: string): boolean => part.length > 0).join(' · ');
  }

  build() {
    Row({ space: 8 }) {
      if (this.selection.active) {
        Image(this.checked() ? $r('app.media.ic_check_circle') : $r('app.media.ic_circle'))
          .width(22)
          .height(22)
          .fillColor(this.checked() ? COLOR_ACCENT : COLOR_BORDER_STRONG)
      }
      Column() {
        VideoRow({
          video: this.video,
          list: 'nas-files',
          caption: this.caption(),
          onPlay: () => {
            if (this.selection.active) {
              Haptics.tick();
              this.selection.toggle(videoKey(this.video));
            } else {
              this.onPlay(this.video);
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
                this.onMore(this.video);
              }
            })
          }
        }
      }
      .layoutWeight(1)
    }
    .width('100%')
    .gesture(LongPressGesture({ duration: 360 }).onAction(() => {
      if (!this.selection.active) {
        Haptics.heavy();
        this.selection.enter(videoKey(this.video));
      }
    }))
  }
}

/** WebDAV / OpenList 文件：浏览、混播、离线缓存与归档 */
@ComponentV2
struct NasFilesPage {
  @Local private files: NasFiles = nasFiles;
  @Local private connectionKey: string = '';
  /** 还没有连接时是一个空的占位，不会发请求 */
  @Local private browser: NasBrowser = new NasBrowser('');
  @Local private tab: number = TAB_FILES;
  @Local private selection: WallSelection = new WallSelection(false);
  @Local private sheet: SheetHost = new SheetHost();
  @Local private menuKey: string = '';
  /** 常用文件夹、索引等没有单独的状态字段，改动后加一让界面重新读取 */
  @Local private version: number = 0;
  @Local private searching: boolean = false;
  @Local private query: string = '';
  private source: ListSource<NasEntry> = new ListSource<NasEntry>((entry: NasEntry): string =>
    `${entry.path}:${entry.size}:${entry.modifiedMs}`);
  private crumbScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.onConnections();
  }

  aboutToDisappear(): void {
    this.browser.close();
  }

  @Monitor('files.connections')
  onConnections(): void {
    const exists: boolean =
      this.files.connections.some((item: NasConnection): boolean => item.key === this.connectionKey);
    if (!exists && this.files.connections.length > 0) {
      this.openConnection(this.files.connections[0].key);
    }
  }

  @Monitor('browser.entries', 'query')
  onEntries(): void {
    this.source.replace(this.browser.entries.filter((entry: NasEntry): boolean =>
      entry.type !== NasEntryType.IMAGE && this.matches(entry.name)));
  }

  @Monitor('shown')
  onShown(): void {
    this.selection.keep(this.shown);
  }

  /** 搜索当前列表，空格分隔的关键词要全部命中 */
  private matches(text: string): boolean {
    const lower: string = text.toLowerCase();
    return searchTerms(this.query).every((word: string): boolean => lower.includes(word.toLowerCase()));
  }

  private closeSearch(): void {
    this.searching = false;
    this.query = '';
  }

  @Monitor('browser.path')
  onPath(): void {
    this.selection.leave();
    this.closeSearch();
    setTimeout(() => {
      this.crumbScroller.scrollEdge(Edge.End);
    }, 60);
  }

  @Monitor('files.result')
  onResult(): void {
    if (this.files.result.length > 0) {
      notices.show(this.files.result);
      this.version++;
    }
  }

  private openConnection(key: string): void {
    this.browser.close();
    this.selection.leave();
    this.connectionKey = key;
    const browser: NasBrowser = new NasBrowser(key);
    this.browser = browser;
    browser.start().catch(() => {
      // 失败原因由 error 字段显示。
    });
  }

  private open(path: string): void {
    this.sheet.hide();
    this.tab = TAB_FILES;
    this.browser.open(path).catch(() => {
      // 失败原因由 error 字段显示。
    });
  }

  private refresh(): void {
    this.browser.refresh().catch(() => {
      // 失败原因由 error 字段显示。
    });
  }

  private path(): string {
    return this.browser.path;
  }

  private folderName(): string {
    const parts: string[] = this.path().split('/').filter((part: string): boolean => part.length > 0);
    return parts.length === 0 ? '根目录' : parts[parts.length - 1];
  }

  private crumbs(): Crumb[] {
    const list: Crumb[] = [{ name: '根目录', path: '' }];
    let path: string = '';
    for (const part of this.path().split('/')) {
      if (part.length > 0) {
        path = path.length > 0 ? `${path}/${part}` : part;
        list.push({ name: part, path: path });
      }
    }
    return list;
  }

  private connection(): NasConnection | null {
    return nasFiles.connection(this.connectionKey);
  }

  private connectionChips(): ChipOption[] {
    return this.files.connections.map((item: NasConnection): ChipOption => {
      const option: ChipOption = { id: item.key, label: item.label };
      return option;
    });
  }

  /** 多数时候就是从「我的 NAS」进来的，直接退回去 */
  private openNas(): void {
    if (appNav.stack.getIndexByName(Routes.NAS).length > 0) {
      appNav.stack.popToName(Routes.NAS);
    } else {
      appNav.open(Routes.NAS);
    }
  }

  private folderHit(): boolean {
    return this.browser.entries.some((entry: NasEntry): boolean =>
      entry.type === NasEntryType.FOLDER && this.matches(entry.name));
  }

  private canUpload(): boolean {
    const connection: NasConnection | null = this.connection();
    return connection !== null && connection.canUpload;
  }

  private images(): number {
    return this.browser.entries.filter((entry: NasEntry): boolean => entry.type === NasEntryType.IMAGE).length;
  }

  /** version 参与计算，只是为了在索引或离线变化后重新读取 */
  private videos(): VideoItem[] {
    if (this.version < 0) {
      return [];
    }
    if (this.tab === TAB_MIX) {
      return nasFiles.indexedVideos(this.connectionKey);
    }
    if (this.tab === TAB_OFFLINE) {
      return nasFiles.offlineVideos();
    }
    return this.browser.videos();
  }

  @Computed
  get shown(): VideoItem[] {
    return this.query.length === 0 ? this.videos() :
      this.videos().filter((video: VideoItem): boolean => this.matches(`${videoTitle(video)} ${video.nasPath}`));
  }

  /** 这个连接里上次没看完的视频 */
  @Computed
  get last(): WatchRecord | null {
    const found: WatchRecord | undefined = watchHistory.records.find((record: WatchRecord): boolean =>
      record.video.origin === VideoOrigin.NAS_FILE && record.video.nasSourceKey === this.connectionKey &&
        watchHistory.resumePosition(record.video) > 0);
    return found === undefined || settings.incognito ? null : found;
  }

  @Computed
  get roots(): string[] {
    return this.version < 0 ? [] : nasFiles.indexedFolders(this.connectionKey);
  }

  @Computed
  get pinned(): string[] {
    return this.version < 0 ? [] : nasFiles.pins(this.connectionKey);
  }

  @Computed
  get menuVideo(): VideoItem | null {
    const found: VideoItem | undefined =
      this.shown.find((video: VideoItem): boolean => videoKey(video) === this.menuKey);
    return found === undefined ? null : found;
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
    return this.tab === TAB_FILES && this.browser.up();
  }

  // —— 播放 ——

  private playFile(video: VideoItem): void {
    const items: QueueItem[] = this.browser.queueItems();
    const key: string = videoKey(video);
    const index: number = items.findIndex((item: QueueItem): boolean => item.key === key);
    openPlayerFrom(PlayQueue.ofItems(this.folderName(), items, Math.max(0, index)), coverId('nas-files', video));
  }

  private playImages(): void {
    const items: QueueItem[] = this.browser.queueItems();
    const index: number = items.findIndex((item: QueueItem): boolean => item.images.length > 0);
    openPlayerFrom(PlayQueue.ofItems(this.folderName(), items, Math.max(0, index)), '');
  }

  private playWall(video: VideoItem, transitionId: string): void {
    const key: string = videoKey(video);
    const index: number = this.shown.findIndex((item: VideoItem): boolean => videoKey(item) === key);
    openPlayerFrom(PlayQueue.ofVideos(TABS[this.tab], this.shown, Math.max(0, index)), transitionId);
  }

  // —— 长任务 ——

  private async run(action: () => Promise<void>, fallback: string): Promise<void> {
    if (this.files.busy.length > 0) {
      notices.show('请等当前任务完成，或先停止它');
      return;
    }
    try {
      await action();
    } catch (e) {
      notices.show(errorText(e, fallback));
    } finally {
      this.version++;
    }
  }

  private cacheOffline(videos: VideoItem[]): void {
    this.selection.leave();
    this.run((): Promise<void> => nasFiles.cacheOffline(videos), '缓存失败，请重试');
  }

  private saveToPhone(videos: VideoItem[]): void {
    this.selection.leave();
    this.run((): Promise<void> => nasFiles.saveToPhone(videos), '保存失败，请重试');
  }

  private removeOffline(videos: VideoItem[]): void {
    confirmAction(this.getUIContext(), {
      title: `移除 ${videos.length} 个离线副本？`,
      message: '只释放手机空间，不会删除 NAS 上的文件。',
      actionLabel: '移除',
      danger: true
    }, () => {
      this.selection.leave();
      this.run((): Promise<void> => nasFiles.removeOffline(videos), '移除失败，请重试');
    });
  }

  private setArchive(): void {
    const path: string = this.path();
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: '自动归档到这里？',
      message: `以后下载到手机的视频会自动传一份到「${this.folderName()}」，校验后保留手机原件，不覆盖同名文件。`,
      actionLabel: '开启',
      danger: false
    }, () => {
      this.run((): Promise<void> => nasFiles.setArchive(this.connectionKey, path), '无法开启自动归档');
    });
  }

  private archivedHere(): boolean {
    return this.files.archiveKey === this.connectionKey && this.files.archivePath === this.path();
  }

  // —— 界面 ——

  @Builder
  crumbBar() {
    Row() {
      ToolButton({
        icon: this.pinned.includes(this.path()) ? $r('app.media.ic_star') : $r('app.media.ic_star_line'),
        label: '常用文件夹',
        iconSize: 20,
        onTap: () => {
          this.sheet.show(SHEET_PINS);
        }
      })
      Scroll(this.crumbScroller) {
        Row() {
          ForEach(this.crumbs(), (crumb: Crumb, index: number) => {
            Row({ space: 2 }) {
              if (index > 0) {
                Image($r('app.media.ic_chevron_right'))
                  .width(11)
                  .height(11)
                  .fillColor(COLOR_FAINT)
              }
              Text(crumb.name)
                .fontSize(FONT_LABEL)
                .fontWeight(crumb.path === this.path() ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(crumb.path === this.path() ? COLOR_INK : COLOR_MUTED)
                .maxLines(1)
                .padding({ left: 6, right: 6 })
            }
            .constraintSize({ minHeight: TOUCH_SIZE })
            .clickEffect(PRESS_BUTTON)
            .accessibilityGroup(true)
            .onClick(() => {
              if (crumb.path !== this.path()) {
                this.open(crumb.path);
              }
            })
          }, (crumb: Crumb) => `${crumb.path}|${crumb.name}|${this.path()}`)
        }
      }
      .layoutWeight(1)
      .align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .padding({ left: 4, right: 8 })
  }

  @Builder
  folderRow(entry: NasEntry) {
    Row({ space: 14 }) {
      Image($r('app.media.ic_folder'))
        .width(24)
        .height(24)
        .fillColor(COLOR_INK)
      Text(entry.name)
        .fontSize(FONT_BODY)
        .fontColor(COLOR_INK)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Image($r('app.media.ic_chevron_right'))
        .width(14)
        .height(14)
        .fillColor(COLOR_FAINT)
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 16, right: 14, top: 8, bottom: 8 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .accessibilityText(`文件夹 ${entry.name}`)
    .onClick(() => {
      if (!this.selection.active) {
        this.open(entry.path);
      }
    })
  }

  private videoOf(entry: NasEntry): VideoItem | null {
    return entry.type === NasEntryType.VIDEO ? nasFiles.video(this.connectionKey, entry) : null;
  }

  @Builder
  entryRow(entry: NasEntry) {
    if (entry.type === NasEntryType.FOLDER) {
      this.folderRow(entry)
    } else if (this.videoOf(entry) !== null) {
      FileRow({
        video: this.videoOf(entry) as VideoItem,
        entry: entry,
        selection: this.selection,
        version: this.version,
        onPlay: (video: VideoItem) => {
          this.playFile(video);
        },
        onMore: (video: VideoItem) => {
          this.menuKey = videoKey(video);
          this.sheet.show(SHEET_MENU);
        }
      })
    }
  }

  @Builder
  fileList() {
    List({ space: 8 }) {
      if (this.last !== null && !this.searching && !this.selection.active) {
        ListItem() {
          Column() {
            ActionRow({
              icon: $r('app.media.ic_play_fill'),
              label: `继续看 ${videoTitle(this.last.video)}`,
              detail: formatPosition(this.last.positionMs),
              onTap: () => {
                if (this.last !== null) {
                  openPlayerFrom(PlayQueue.ofVideos('继续观看', [this.last.video], 0), '');
                }
              }
            })
          }
          .width('100%')
          .backgroundColor(COLOR_CARD)
          .borderRadius(RADIUS_CARD)
          .clip(true)
        }
      }
      if (this.images() > 0 && !this.searching) {
        ListItem() {
          Column() {
            ActionRow({
              icon: $r('app.media.ic_image'),
              label: '图片合集',
              detail: `${this.images()} 张`,
              arrow: true,
              onTap: () => {
                this.playImages();
              }
            })
          }
          .width('100%')
          .backgroundColor(COLOR_CARD)
          .borderRadius(RADIUS_CARD)
          .clip(true)
        }
      }
      LazyForEach(this.source, (entry: NasEntry, index: number) => {
        ListItem() {
          this.entryRow(entry)
        }
        .transition(index < 10 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (entry: NasEntry) => `${this.connectionKey}:${entry.path}:${entry.size}:${entry.modifiedMs}`)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 16))
    .scrollBar(BarState.Auto)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .cachedCount(4)
  }

  @Builder
  filesTab() {
    this.crumbBar()
    Column() {
      if (this.searching && this.shown.length === 0 && this.query.length > 0 && !this.folderHit()) {
        EmptyView({ icon: $r('app.media.ic_search'), title: '没有匹配的文件', message: '只搜索当前文件夹，试试其他关键词。' })
      } else if (this.browser.entries.length > 0) {
        this.fileList()
      } else if (this.browser.error.length > 0) {
        EmptyView({
          icon: this.browser.needAccount ? $r('app.media.ic_key') : $r('app.media.ic_cloud_off'),
          title: this.browser.needAccount ? '需要登录' : '打不开这个文件夹',
          message: this.browser.error,
          actionLabel: this.browser.needAccount ? '填写账号' : '重试',
          onAction: () => {
            if (this.browser.needAccount) {
              this.openNas();
            } else {
              this.refresh();
            }
          }
        })
      } else if (this.browser.loading) {
        ListSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_folder_open'),
          title: '这个文件夹里没有视频',
          message: '这里只显示文件夹、视频和图片。'
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  mixTab() {
    if (this.shown.length > 0) {
      Row({ space: 10 }) {
        Column() {
          PrimaryButton({
            label: '随机播放',
            onTap: () => {
              openPlayerFrom(PlayQueue.ofShuffled('混播', this.shown), '');
            }
          })
        }
        .layoutWeight(1)

        Column() {
          PlainButton({
            label: `管理 ${this.roots.length} 个文件夹`,
            onTap: () => {
              this.sheet.show(SHEET_TOOLS);
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8, bottom: 10 })
      Column() {
        this.wall()
      }
      .width('100%')
      .layoutWeight(1)
    } else {
      Column() {
        EmptyView({
          icon: $r('app.media.ic_shuffle'),
          title: '把喜欢的文件夹混在一起播',
          message: this.roots.length > 0 ? '加入的文件夹里还没有找到视频，可以重新扫描。' :
            '打开任意文件夹，在右上角菜单里选「加入混播」，会包含所有子文件夹。',
          actionLabel: this.roots.length > 0 ? '管理文件夹' : '去选文件夹',
          onAction: () => {
            if (this.roots.length > 0) {
              this.sheet.show(SHEET_TOOLS);
            } else {
              this.tab = TAB_FILES;
            }
          }
        })
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  @Builder
  offlineTab() {
    Column() {
      if (this.shown.length > 0) {
        this.wall()
      } else {
        EmptyView({
          icon: $r('app.media.ic_offline'),
          title: '还没有离线视频',
          message: '在视频的更多菜单里选「离线缓存」，没有网络也能看。'
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  wall() {
    CoverWall({
      videos: this.shown,
      list: `nas-wall-${this.tab}`,
      selection: this.selection,
      gap: appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 0),
      onPlay: (video: VideoItem, transitionId: string) => {
        this.playWall(video, transitionId);
      }
    })
  }

  @Builder
  pinSheet() {
    SheetBody({ title: '常用文件夹' }) {
      ActionRow({
        icon: $r('app.media.ic_home_line'),
        label: '根目录',
        onTap: () => {
          this.open('');
        }
      })
      if (this.path().length > 0) {
        ActionRow({
          icon: this.pinned.includes(this.path()) ? $r('app.media.ic_star') : $r('app.media.ic_star_line'),
          label: this.pinned.includes(this.path()) ? '从常用移除当前文件夹' : '把当前文件夹加入常用',
          detail: this.folderName(),
          onTap: () => {
            Haptics.pop();
            nasFiles.togglePin(this.connectionKey, this.path());
            this.version++;
          }
        })
      }
      ForEach(this.pinned, (path: string) => {
        ActionRow({
          icon: $r('app.media.ic_folder'),
          label: `/${path}`,
          onTap: () => {
            this.open(path);
          }
        })
      }, (path: string) => path)
      if (this.pinned.length === 0) {
        NoteText({ text: '常去的文件夹加到这里，下次一步打开。' })
      }
    }
  }

  @Builder
  toolSheet() {
    SheetBody({ title: this.tab === TAB_FILES ? this.folderName() : TABS[this.tab] }) {
      if (this.shown.length > 0) {
        ActionRow({
          icon: $r('app.media.ic_select'),
          label: '批量选择',
          onTap: () => {
            this.sheet.hide();
            this.selection.enter('');
          }
        })
      }
      if (this.tab === TAB_FILES) {
        if (!this.roots.includes(this.path())) {
          ActionRow({
            icon: $r('app.media.ic_shuffle'),
            label: '加入混播',
            note: '包含所有子文件夹，扫描后可以随机播放',
            onTap: () => {
              const path: string = this.path();
              this.sheet.hide();
              this.run((): Promise<void> => nasFiles.addToIndex(this.connectionKey, path), '扫描失败，请重试');
            }
          })
        }
        if (this.canUpload()) {
          ActionRow({
            icon: $r('app.media.ic_cloud_up'),
            label: '上传手机视频到这里',
            arrow: true,
            onTap: () => {
              this.sheet.hide();
              appNav.stack.pushPathByName(Routes.NAS_UPLOAD, new UploadParam([], this.connectionKey, this.path()));
            }
          })
          if (!this.archivedHere()) {
            ActionRow({
              icon: $r('app.media.ic_archive'),
              label: '自动归档到这里',
              note: '以后下载到手机的视频自动传一份',
              onTap: () => {
                this.setArchive();
              }
            })
          }
        }
        ActionRow({
          icon: $r('app.media.ic_refresh'),
          label: '刷新',
          onTap: () => {
            this.sheet.hide();
            this.refresh();
          }
        })
      }
      if (this.files.archiveKey.length > 0) {
        ActionRow({
          icon: $r('app.media.ic_cloud_off'),
          label: '关闭自动归档',
          note: `当前归档到 /${this.files.archivePath}`,
          onTap: () => {
            this.sheet.hide();
            this.run((): Promise<void> => nasFiles.setArchive('', ''), '关闭失败，请重试');
          }
        })
        if (this.files.archivePending > 0) {
          ActionRow({
            icon: $r('app.media.ic_sync'),
            label: '重试归档',
            detail: `${this.files.archivePending} 个待传`,
            onTap: () => {
              this.sheet.hide();
              nasFiles.retryArchive();
            }
          })
        }
      }
      if (this.roots.length > 0) {
        ActionRow({
          icon: $r('app.media.ic_search'),
          label: '重新扫描混播文件夹',
          detail: `${this.roots.length} 个`,
          onTap: () => {
            this.sheet.hide();
            this.run((): Promise<void> => nasFiles.rescan(this.connectionKey), '扫描失败，已保留原来的内容');
          }
        })
        ForEach(this.roots, (root: string) => {
          ActionRow({
            icon: $r('app.media.ic_close'),
            label: `移出混播 /${root}`,
            note: '不会删除文件',
            onTap: () => {
              this.sheet.hide();
              this.run((): Promise<void> => nasFiles.removeFromIndex(this.connectionKey, root), '移除失败，请重试');
            }
          })
        }, (root: string) => root)
      }
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_PINS) {
      this.pinSheet()
    } else if (this.sheet.kind === SHEET_TOOLS) {
      this.toolSheet()
    } else if (this.sheet.kind === SHEET_MENU && this.menuVideo !== null) {
      VideoMenu({
        video: this.menuVideo,
        selectable: true,
        onClose: () => {
          this.sheet.hide();
        },
        onSelect: () => {
          this.selection.enter(this.menuKey);
        }
      }) {
        ActionRow({
          icon: $r('app.media.ic_offline'),
          label: this.menuVideo !== null && nasFiles.isOffline(this.menuVideo) ? '移除离线副本' : '离线缓存',
          note: '只在应用内播放，没有网络也能看',
          onTap: () => {
            this.withMenuVideo((video: VideoItem) => {
              if (nasFiles.isOffline(video)) {
                this.removeOffline([video]);
              } else {
                this.cacheOffline([video]);
              }
            });
          }
        })
        ActionRow({
          icon: $r('app.media.ic_phone'),
          label: '保存到手机',
          note: '保存到「本地」，可以再存到图库',
          onTap: () => {
            this.withMenuVideo((video: VideoItem) => {
              this.saveToPhone([video]);
            });
          }
        })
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
      allChosen: this.selection.allOf(this.shown),
      onClose: () => {
        this.selection.leave();
      },
      onToggleAll: () => {
        this.selection.toggleAll(this.shown);
      }
    }) {
      if (this.tab === TAB_OFFLINE) {
        BarAction({
          icon: $r('app.media.ic_trash'),
          label: '移除离线',
          usable: this.selection.keys.length > 0,
          onTap: () => {
            this.removeOffline(this.selection.pick(this.shown));
          }
        })
          .layoutWeight(1)
      } else {
        BarAction({
          icon: $r('app.media.ic_offline'),
          label: '离线缓存',
          usable: this.selection.keys.length > 0,
          onTap: () => {
            this.cacheOffline(this.selection.pick(this.shown));
          }
        })
          .layoutWeight(1)
      }
      BarAction({
        icon: $r('app.media.ic_phone'),
        label: '存到手机',
        strong: true,
        usable: this.selection.keys.length > 0,
        onTap: () => {
          this.saveToPhone(this.selection.pick(this.shown));
        }
      })
        .layoutWeight(1)
    }
  }

  @Builder
  content() {
    if (this.files.connections.length > 1) {
      ChipStrip({
        options: this.connectionChips(),
        activeId: this.connectionKey,
        onPick: (key: string) => {
          if (key !== this.connectionKey) {
            this.openConnection(key);
          }
        }
      })
    }
    SlideTabs({
      labels: TABS,
      active: this.tab,
      centered: true,
      onPick: (index: number) => {
        this.selection.leave();
        this.closeSearch();
        this.tab = index;
      }
    })
    BusyRow()
    if (this.tab === TAB_FILES) {
      this.filesTab()
    } else if (this.tab === TAB_MIX) {
      this.mixTab()
    } else {
      this.offlineTab()
    }
  }

  @Builder
  header() {
    SubHeader({
      title: 'NAS 文件',
      onBack: () => {
        if (this.selection.active) {
          this.selection.leave();
        } else {
          appNav.back();
        }
      }
    }) {
      if (this.files.connections.length > 0 && !this.selection.active) {
        ToolButton({
          icon: $r('app.media.ic_search'),
          label: '搜索',
          onTap: () => {
            this.searching = true;
          }
        })
        ToolButton({
          icon: $r('app.media.ic_more'),
          label: '文件夹操作',
          onTap: () => {
            this.sheet.show(SHEET_TOOLS);
          }
        })
      }
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          if (this.searching) {
            SearchHeader({
              value: this.query,
              placeholder: this.tab === TAB_FILES ? '搜索当前文件夹' : '文件名或路径',
              onInput: (value: string) => {
                this.query = value;
              },
              onBack: () => {
                this.closeSearch();
              }
            })
          } else {
            this.header()
          }
          if (this.files.connections.length > 0) {
            this.content()
          } else {
            Column() {
              EmptyView({
                icon: $r('app.media.ic_folder'),
                title: '还没有可浏览的文件服务',
                message: '在 NAS 上开启 WebDAV 或 OpenList，并填写账号后，就能在这里浏览和播放。',
                actionLabel: '检查我的 NAS',
                onAction: () => {
                  this.openNas();
                }
              })
            }
            .width('100%')
            .layoutWeight(1)
          }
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
