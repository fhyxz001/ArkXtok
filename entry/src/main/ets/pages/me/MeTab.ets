import { appNav, Routes, SearchParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { Album, LATER_ID, LikeRecord, WatchRecord } from '../../model/Library';
import { AuthorRelation, VideoItem } from '../../model/Video';
import { library } from '../../service/Library';
import { likes } from '../../service/Likes';
import { nasHub } from '../../service/NasHub';
import { nasServer } from '../../service/NasServer';
import { records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { sources } from '../../service/Sources';
import { watchHistory } from '../../service/WatchHistory';
import { AlbumPicker } from '../../components/media/AlbumPicker';
import { bulkToPhone } from '../../components/media/BulkActions';
import { WallSelection } from '../../components/media/CoverWall';
import { Haptics } from '../../components/motion/Haptics';
import { PRESS_BUTTON, PRESS_CARD, RISE } from '../../components/motion/Motion';
import { SlidePosition, SlideTabs } from '../../components/motion/SlideTabs';
import {
  COLOR_BG,
  COLOR_CARD,
  COLOR_INK,
  COLOR_MUTED,
  FONT_HEADLINE,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TITLE_LARGE,
  PAGE_GUTTER,
  RADIUS_CARD,
  TAB_BAR_HEIGHT
} from '../../components/Theme';
import { backGuard } from '../../components/ui/BackGuard';
import { PrimaryButton, ToolButton } from '../../components/ui/Buttons';
import { FormField } from '../../components/ui/Fields';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';
import { AlbumsPanel, AuthorsPanel, HistoryPanel, LikesPanel, MarksPanel } from './MePanels';

const TAB_LIKES: number = 0;
const TAB_HISTORY: number = 1;
const TAB_ALBUMS: number = 2;
const TAB_AUTHORS: number = 4;
const LABELS: string[] = ['喜欢', '历史', '合集', '书签', '作者'];

const SHEET_CREATE: string = 'create';
const SHEET_AUTHOR: string = 'author';
const SHEET_ALBUM: string = 'album';

/** 只有一个输入框的面板：新建合集、添加作者 */
@ComponentV2
struct NameSheet {
  @Param title: string = '';
  @Param label: string = '';
  @Param hint: string = '';
  @Param actionLabel: string = '';
  @Param limit: number = 40;
  /** 返回空字符串表示成功，否则是要显示的原因 */
  @Event onSubmit: (value: string) => string = () => '';
  @Local private value: string = '';
  @Local private error: string = '';

  private submit(): void {
    if (this.value.trim().length > 0) {
      this.error = this.onSubmit(this.value.trim());
    }
  }

  build() {
    Column() {
      SheetBody({ title: this.title }) {
        Column({ space: 16 }) {
          FormField({
            label: this.label,
            value: this.value,
            placeholder: this.hint,
            limit: this.limit,
            error: this.error,
            onInput: (value: string) => {
              this.value = value;
              this.error = '';
            },
            onDone: () => {
              this.submit();
            }
          })
          PrimaryButton({
            label: this.actionLabel,
            usable: this.value.trim().length > 0,
            onTap: () => {
              this.submit();
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      }
    }
    .width('100%')
  }
}

/** 概览里的一个数字，点按跳到对应页 */
@ComponentV2
struct StatItem {
  @Param value: number = 0;
  @Param label: string = '';
  @Event onTap: () => void = () => {
  };

  build() {
    Column({ space: 1 }) {
      Text(`${this.value}`)
        .fontSize(FONT_TITLE_LARGE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
        .maxLines(1)
        .maxFontScale(1.5)
      Text(this.label)
        .fontSize(FONT_SMALL)
        .fontColor(COLOR_MUTED)
        .maxLines(1)
        .maxFontScale(1.5)
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .clickEffect(PRESS_BUTTON)
    .accessibilityGroup(true)
    .accessibilityText(`${this.label} ${this.value}`)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 快捷入口卡片 */
@ComponentV2
struct ShortcutCard {
  @Param @Require icon: Resource;
  @Param label: string = '';
  @Param detail: string = '';
  @Event onTap: () => void = () => {
  };

  build() {
    Column({ space: 5 }) {
      Image(this.icon)
        .width(24)
        .height(24)
        .fillColor(COLOR_INK)
      Text(this.label)
        .fontSize(FONT_LABEL)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_INK)
        .maxLines(1)
        .maxFontScale(1.5)
      Text(this.detail)
        .fontSize(FONT_SMALL)
        .fontColor(COLOR_MUTED)
        .maxLines(1)
        .maxFontScale(1.5)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 12, bottom: 12 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 我：数据概览、快捷入口，以及喜欢 / 历史 / 合集 / 书签 / 作者 */
@ComponentV2
export struct MeTab {
  @Param active: boolean = false;
  /** Swiper 已经停稳的页 */
  @Local private page: number = TAB_LIKES;
  /** 页签高亮的页，切换动画一开始就变 */
  @Local private tab: number = TAB_LIKES;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private likeSelection: WallSelection = new WallSelection(true);
  @Local private historySelection: WallSelection = new WallSelection(true);
  private slide: SlidePosition = new SlidePosition(TAB_LIKES);
  private swiper: SwiperController = new SwiperController();
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    backGuard.register('me', (): boolean => {
      if (!this.active || !this.selecting()) {
        return false;
      }
      this.leave();
      return true;
    });
  }

  aboutToDisappear(): void {
    backGuard.unregister('me');
  }

  @Monitor('active')
  onActive(): void {
    if (!this.active) {
      this.leave();
    }
  }

  private selecting(): boolean {
    return this.likeSelection.active || this.historySelection.active;
  }

  private leave(): void {
    this.likeSelection.leave();
    this.historySelection.leave();
  }

  private current(): WallSelection {
    return this.historySelection.active ? this.historySelection : this.likeSelection;
  }

  /** 多选范围内的全部视频 */
  private pool(): VideoItem[] {
    return this.historySelection.active ?
      watchHistory.records.map((record: WatchRecord): VideoItem => record.video) :
      likes.records.map((record: LikeRecord): VideoItem => record.video);
  }

  private chosen(): VideoItem[] {
    return this.current().pick(this.pool());
  }

  private go(page: number): void {
    if (page !== this.tab) {
      this.tab = page;
      this.swiper.changeIndex(page, true);
    }
  }

  private gap(): number {
    return (this.selecting() ? SELECTION_BAR_HEIGHT : TAB_BAR_HEIGHT) + appUi.bottomInset;
  }

  private later(): string {
    const album: Album | null = library.album(LATER_ID);
    return album === null || album.videos.length === 0 ? '暂无' : `${album.videos.length} 个`;
  }

  private nasState(): string {
    if (nasHub.profile === null) {
      return '未设置';
    }
    return nasServer.online ? '已连接' : (nasServer.paired ? '未连接' : '未配对');
  }

  /** 取消选中的喜欢 */
  private unlike(): void {
    const videos: VideoItem[] = this.chosen();
    this.leave();
    likes.removeAll(videos);
  }

  private forget(): void {
    const keys: string[] = this.historySelection.keys;
    this.leave();
    watchHistory.remove(keys);
    notices.show(`已移除 ${keys.length} 条记录`);
  }

  private createAlbum(name: string): string {
    const reason: string = library.createAlbum(name, []);
    if (reason.length === 0) {
      Haptics.pop();
      this.sheet.hide();
    }
    return reason;
  }

  private follow(input: string): string {
    const handle: string = input.startsWith('@') ? input.substring(1) : input;
    if (!new RegExp('^[A-Za-z0-9_.-]{1,40}$').test(handle)) {
      return '账号只能包含字母、数字和下划线';
    }
    if (records.relation(handle) === AuthorRelation.FOLLOW) {
      return '已经关注了这位作者';
    }
    Haptics.pop();
    records.setRelation(handle, AuthorRelation.FOLLOW);
    this.sheet.hide();
    return '';
  }

  // —— 界面 ——

  @Builder
  topBar() {
    Row() {
      Text('我')
        .fontSize(FONT_HEADLINE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
      if (settings.incognito) {
        Row({ space: 4 }) {
          Image($r('app.media.ic_incognito'))
            .width(15)
            .height(15)
            .fillColor(COLOR_MUTED)
          Text('无痕')
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
        }
        .margin({ left: 10 })
        .transition(RISE)
      }
      Blank()
      ToolButton({
        icon: $r('app.media.ic_search'),
        label: '搜索',
        onTap: () => {
          appNav.openSearch(new SearchParam());
        }
      })
      ToolButton({
        icon: $r('app.media.ic_settings'),
        label: '设置',
        onTap: () => {
          appNav.open(Routes.SETTINGS);
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: PAGE_GUTTER, right: 6 })
  }

  @Builder
  overview() {
    Column({ space: 14 }) {
      Row() {
        StatItem({
          value: likes.records.length,
          label: '喜欢',
          onTap: () => {
            this.go(TAB_LIKES);
          }
        })
          .layoutWeight(1)
        StatItem({
          value: records.follows.length,
          label: '关注',
          onTap: () => {
            this.go(TAB_AUTHORS);
          }
        })
          .layoutWeight(1)
        StatItem({
          value: library.albums.length,
          label: '合集',
          onTap: () => {
            this.go(TAB_ALBUMS);
          }
        })
          .layoutWeight(1)
        StatItem({
          value: watchHistory.records.length,
          label: '最近看过',
          onTap: () => {
            this.go(TAB_HISTORY);
          }
        })
          .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 8 }) {
        ShortcutCard({
          icon: $r('app.media.ic_later'),
          label: '稍后再看',
          detail: this.later(),
          onTap: () => {
            appNav.openWithId(Routes.ALBUM, LATER_ID);
          }
        })
          .layoutWeight(1)
        ShortcutCard({
          icon: $r('app.media.ic_nas'),
          label: '我的 NAS',
          detail: this.nasState(),
          onTap: () => {
            appNav.open(nasHub.profile === null ? Routes.NAS_SETUP : Routes.NAS);
          }
        })
          .layoutWeight(1)
        ShortcutCard({
          icon: $r('app.media.ic_plugin'),
          label: '数据源',
          detail: `${sources.list.length} 个`,
          onTap: () => {
            appNav.open(Routes.PLUGINS);
          }
        })
          .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 4, bottom: 8 })
  }

  @Builder
  pages() {
    Column() {
      SlideTabs({
        labels: LABELS,
        active: this.tab,
        slide: this.slide,
        centered: true,
        onPick: (index: number) => {
          if (!this.selecting()) {
            this.go(index);
          }
        }
      })
      Swiper(this.swiper) {
        LikesPanel({ selection: this.likeSelection, gap: this.gap() })
        HistoryPanel({ selection: this.historySelection, gap: this.gap() })
        AlbumsPanel({
          gap: this.gap(),
          onCreate: () => {
            this.sheet.show(SHEET_CREATE);
          }
        })
        MarksPanel({ gap: this.gap() })
        AuthorsPanel({
          gap: this.gap(),
          onAdd: () => {
            this.sheet.show(SHEET_AUTHOR);
          }
        })
      }
      .index(this.page)
      .loop(false)
      .indicator(false)
      .cachedCount(1)
      .effectMode(EdgeEffect.Spring)
      .disableSwipe(this.selecting())
      .duration(280)
      .width('100%')
      .layoutWeight(1)
      .onAnimationStart((_index: number, target: number) => {
        this.tab = target;
      })
      .onChange((index: number) => {
        this.page = index;
        this.tab = index;
      })
      .onContentDidScroll((selected: number, index: number, position: number) => {
        this.slide.follow(selected, index, position);
      })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  bar() {
    SelectionBar({
      count: this.current().keys.length,
      allChosen: this.current().allOf(this.pool()),
      onClose: () => {
        this.leave();
      },
      onToggleAll: () => {
        this.current().toggleAll(this.pool());
      }
    }) {
      BarAction({
        icon: $r('app.media.ic_star_line'),
        label: '合集',
        usable: this.current().keys.length > 0,
        onTap: () => {
          this.sheet.show(SHEET_ALBUM);
        }
      })
        .layoutWeight(1)
      BarAction({
        icon: $r('app.media.ic_download'),
        label: '到手机',
        usable: this.current().keys.length > 0,
        onTap: () => {
          const videos: VideoItem[] = this.chosen();
          this.leave();
          bulkToPhone(videos);
        }
      })
        .layoutWeight(1)
      if (this.historySelection.active) {
        BarAction({
          icon: $r('app.media.ic_trash'),
          label: '移除记录',
          strong: true,
          usable: this.historySelection.keys.length > 0,
          onTap: () => {
            this.forget();
          }
        })
          .layoutWeight(1)
      } else {
        BarAction({
          icon: $r('app.media.ic_heart_line'),
          label: '取消喜欢',
          strong: true,
          usable: this.likeSelection.keys.length > 0,
          onTap: () => {
            this.unlike();
          }
        })
          .layoutWeight(1)
      }
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_CREATE) {
      NameSheet({
        title: '新建合集',
        label: '合集名称',
        hint: '例如：下饭',
        actionLabel: '创建',
        onSubmit: (value: string): string => this.createAlbum(value)
      })
    } else if (this.sheet.kind === SHEET_AUTHOR) {
      NameSheet({
        title: '关注作者',
        label: '作者账号',
        hint: '不需要输入 @',
        actionLabel: '关注',
        onSubmit: (value: string): string => this.follow(value)
      })
    } else if (this.sheet.kind === SHEET_ALBUM) {
      SheetBody({ title: `把 ${this.current().keys.length} 个视频加入合集` }) {
        AlbumPicker({
          videos: this.chosen(),
          onDone: () => {
            this.sheet.hide();
            this.leave();
          }
        })
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.topBar()
        Scroll(this.scroller) {
          Column() {
            this.overview()
            this.pages()
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })

      if (this.selecting()) {
        this.bar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
  }
}
