import { appNav, IdParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { Album, isBuiltInAlbum, LATER_ID } from '../../model/Library';
import { VideoItem, videoKey, videoTitle } from '../../model/Video';
import { Library, library } from '../../service/Library';
import { PlayQueue } from '../../service/PlayQueue';
import { bulkToNas, bulkToPhone } from '../../components/media/BulkActions';
import { CoverWall, WallSelection } from '../../components/media/CoverWall';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { WallSkeleton } from '../../components/media/Skeletons';
import { VideoPoster } from '../../components/media/VideoPoster';
import { Haptics } from '../../components/motion/Haptics';
import { FADE } from '../../components/motion/Motion';
import {
  COLOR_BG,
  COLOR_DANGER,
  COLOR_MUTED,
  COLOR_SCRIM_DEEP,
  COLOR_WHITE,
  FONT_LABEL,
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_COVER,
  RADIUS_TAG,
  TOUCH_SIZE
} from '../../components/Theme';
import { PlainButton, PrimaryButton, TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_MENU: string = 'menu';
const SHEET_RENAME: string = 'rename';
const SHEET_MOVE: string = 'move';

@Builder
export function AlbumBuilder(_name: string, param: Object) {
  AlbumPage({ albumId: (param as IdParam).id })
}

/** 一个合集，也用于稍后再看 */
@ComponentV2
struct AlbumPage {
  @Param albumId: string = '';
  @Local private store: Library = library;
  @Local private selection: WallSelection = new WallSelection(false);
  @Local private sheet: SheetHost = new SheetHost();
  @Local private sorting: boolean = false;
  @Local private name: string = '';
  @Local private error: string = '';
  @Local private sending: boolean = false;
  @Local private dragged: VideoItem | null = null;

  @Computed
  get album(): Album | null {
    const found: Album | undefined = this.store.albums.find((item: Album): boolean => item.id === this.albumId);
    return found === undefined ? null : found;
  }

  @Computed
  get videos(): VideoItem[] {
    return this.album === null ? [] : this.album.videos;
  }

  private later(): boolean {
    return this.albumId === LATER_ID;
  }

  private others(): Album[] {
    return this.store.albums.filter((item: Album): boolean => item.id !== this.albumId && item.id !== LATER_ID);
  }

  private play(shuffled: boolean): void {
    const title: string = this.album === null ? '合集' : this.album.name;
    openPlayerFrom(shuffled ? PlayQueue.ofShuffled(title, this.videos) : PlayQueue.ofVideos(title, this.videos, 0), '');
  }

  private back(): boolean {
    if (this.selection.active) {
      this.selection.leave();
      return true;
    }
    if (this.sorting) {
      this.sorting = false;
      return true;
    }
    return false;
  }

  private rename(): void {
    const reason: string = library.renameAlbum(this.albumId, this.name.trim());
    if (reason.length > 0) {
      this.error = reason;
    } else {
      this.sheet.hide();
    }
  }

  private remove(): void {
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: '删除这个合集？',
      message: '只删除合集，里面的视频不会从喜欢或下载里移除。',
      actionLabel: '删除',
      danger: true
    }, () => {
      const id: string = this.albumId;
      appNav.back();
      library.deleteAlbum(id);
    });
  }

  private clear(): void {
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: '清空稍后再看？',
      message: '只清空列表，不影响喜欢和下载。',
      actionLabel: '清空',
      danger: true
    }, () => {
      library.transfer(this.albumId, this.videos.map((video: VideoItem): string => videoKey(video)), '');
    });
  }

  /** 移出后可以撤销 */
  private takeOut(): void {
    const videos: VideoItem[] = this.selection.pick(this.videos);
    const id: string = this.albumId;
    this.selection.leave();
    library.transfer(id, videos.map((video: VideoItem): string => videoKey(video)), '');
    notices.showAction(`已移出 ${videos.length} 个视频`, '撤销', () => {
      library.addAll(id, videos);
    });
  }

  private moveTo(target: Album): void {
    const keys: string[] = this.selection.keys;
    this.sheet.hide();
    this.selection.leave();
    library.transfer(this.albumId, keys, target.id);
    notices.show(`已移到「${target.name}」`);
  }

  private cover(): void {
    const key: string = this.selection.keys[0];
    this.selection.leave();
    library.setCover(this.albumId, key);
    notices.show('已设为合集封面');
  }

  private async toNas(): Promise<void> {
    this.sending = true;
    if (await bulkToNas(this.selection.pick(this.videos))) {
      this.selection.leave();
    }
    this.sending = false;
  }

  @Builder
  dragImage() {
    Column() {
      if (this.dragged !== null) {
        VideoPoster({ video: this.dragged, markSize: 0 })
      }
    }
    .width(104)
    .height(138)
    .borderRadius(RADIUS_COVER)
    .clip(true)
  }

  /** 长按拖动调整顺序。系统的拖拽需要 GridItem 大小一致，所以与普通封面墙分开写 */
  @Builder
  sorter() {
    Grid() {
      ForEach(this.videos, (video: VideoItem, index: number) => {
        GridItem() {
          Stack({ alignContent: Alignment.TopStart }) {
            VideoPoster({ video: video, markSize: 22 })
            Text(`${index + 1}`)
              .fontSize(FONT_SMALL)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_WHITE)
              .backgroundColor(COLOR_SCRIM_DEEP)
              .borderRadius(RADIUS_TAG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .margin(6)
          }
          .width('100%')
          .aspectRatio(0.75)
          .borderRadius(RADIUS_COVER)
          .clip(true)
        }
        .accessibilityText(`第 ${index + 1} 个，${videoTitle(video)}，长按拖动`)
      }, (video: VideoItem) => videoKey(video))
    }
    .columnsTemplate('1fr 1fr 1fr')
    .columnsGap(8)
    .rowsGap(8)
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: appUi.bottomInset + 16 })
    .scrollBar(BarState.Off)
    .editMode(true)
    .supportAnimation(true)
    .onItemDragStart((_event: ItemDragInfo, itemIndex: number) => {
      Haptics.heavy();
      this.dragged = this.videos[itemIndex];
      return this.dragImage();
    })
    .onItemDrop((_event: ItemDragInfo, itemIndex: number, insertIndex: number, isSuccess: boolean) => {
      this.dragged = null;
      if (isSuccess && insertIndex >= 0 && insertIndex < this.videos.length && insertIndex !== itemIndex) {
        library.move(this.albumId, itemIndex, insertIndex);
      }
    })
  }

  @Builder
  actions() {
    if (this.sorting) {
      TextAction({
        label: '完成',
        onTap: () => {
          this.sorting = false;
        }
      })
    } else if (!this.selection.active && this.album !== null) {
      if (this.videos.length > 0) {
        ToolButton({
          icon: $r('app.media.ic_select'),
          label: '批量选择',
          onTap: () => {
            this.selection.enter('');
          }
        })
      }
      ToolButton({
        icon: $r('app.media.ic_more'),
        label: '合集操作',
        onTap: () => {
          this.sheet.show(SHEET_MENU);
        }
      })
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_MENU && this.album !== null) {
      SheetBody({ title: this.album.name }) {
        if (this.videos.length > 1) {
          ActionRow({
            icon: $r('app.media.ic_move'),
            label: '调整顺序',
            onTap: () => {
              this.sheet.hide();
              this.sorting = true;
            }
          })
        }
        if (this.videos.length > 0) {
          ActionRow({
            icon: $r('app.media.ic_download'),
            label: '全部下载到手机',
            onTap: () => {
              this.sheet.hide();
              bulkToPhone(this.videos);
            }
          })
        }
        if (!isBuiltInAlbum(this.album)) {
          ActionRow({
            icon: $r('app.media.ic_edit'),
            label: '重命名',
            onTap: () => {
              this.name = this.album === null ? '' : this.album.name;
              this.error = '';
              this.sheet.show(SHEET_RENAME);
            }
          })
          ActionRow({
            icon: $r('app.media.ic_trash'),
            label: '删除合集',
            ink: COLOR_DANGER,
            onTap: () => {
              this.remove();
            }
          })
        } else if (this.later() && this.videos.length > 0) {
          ActionRow({
            icon: $r('app.media.ic_clean'),
            label: '清空列表',
            ink: COLOR_DANGER,
            onTap: () => {
              this.clear();
            }
          })
        }
      }
    } else if (this.sheet.kind === SHEET_RENAME) {
      SheetBody({ title: '重命名合集' }) {
        Column({ space: 16 }) {
          FormField({
            label: '合集名称',
            value: this.name,
            limit: 40,
            error: this.error,
            onInput: (value: string) => {
              this.name = value;
              this.error = '';
            },
            onDone: () => {
              this.rename();
            }
          })
          PrimaryButton({
            label: '保存',
            usable: this.name.trim().length > 0,
            onTap: () => {
              this.rename();
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      }
    } else if (this.sheet.kind === SHEET_MOVE) {
      SheetBody({ title: `把 ${this.selection.keys.length} 个视频移到` }) {
        ForEach(this.others(), (album: Album) => {
          ActionRow({
            icon: $r('app.media.ic_album'),
            label: album.name,
            detail: `${album.videos.length} 个`,
            onTap: () => {
              this.moveTo(album);
            }
          })
        }, (album: Album) => `${album.id}:${album.name}:${album.videos.length}`)
      }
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
      if (!this.later()) {
        BarAction({
          icon: $r('app.media.ic_image'),
          label: '设为封面',
          usable: this.selection.keys.length === 1,
          onTap: () => {
            this.cover();
          }
        })
          .layoutWeight(1)
      }
      if (this.others().length > 0) {
        BarAction({
          icon: $r('app.media.ic_folder'),
          label: '移到合集',
          usable: this.selection.keys.length > 0,
          onTap: () => {
            this.sheet.show(SHEET_MOVE);
          }
        })
          .layoutWeight(1)
      }
      BarAction({
        icon: $r('app.media.ic_cloud_down'),
        label: '到 NAS',
        busy: this.sending,
        usable: this.selection.keys.length > 0 && !this.sending,
        onTap: () => {
          this.toNas();
        }
      })
        .layoutWeight(1)
      BarAction({
        icon: $r('app.media.ic_trash'),
        label: '移出',
        strong: true,
        usable: this.selection.keys.length > 0,
        onTap: () => {
          this.takeOut();
        }
      })
        .layoutWeight(1)
    }
  }

  @Builder
  content() {
    if (this.videos.length > 0 && this.sorting) {
      Text('长按封面拖动，松手保存')
        .fontSize(FONT_LABEL)
        .fontColor(COLOR_MUTED)
        .padding({ left: PAGE_GUTTER, top: 4, bottom: 12 })
        .width('100%')
      Column() {
        this.sorter()
      }
      .layoutWeight(1)
      .transition(FADE)
    } else if (this.videos.length > 0) {
      if (!this.selection.active) {
        Row({ space: 10 }) {
          Column() {
            PrimaryButton({
              label: '播放全部',
              onTap: () => {
                this.play(false);
              }
            })
          }
          .layoutWeight(1)

          Column() {
            PlainButton({
              label: '随机播放',
              onTap: () => {
                this.play(true);
              }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
        .constraintSize({ minHeight: TOUCH_SIZE })
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 2, bottom: 12 })
        .transition(FADE)
      }
      Column() {
        CoverWall({
          videos: this.videos,
          list: `album-${this.albumId}`,
          selection: this.selection,
          gap: appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 0),
          onPlay: (video: VideoItem, transitionId: string) => {
            const key: string = videoKey(video);
            const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
            openPlayerFrom(PlayQueue.ofVideos(this.album === null ? '合集' : this.album.name, this.videos,
              Math.max(0, index)), transitionId);
          }
        })
      }
      .layoutWeight(1)
    } else if (!this.store.loaded) {
      WallSkeleton()
    } else {
      EmptyView({
        icon: this.later() ? $r('app.media.ic_later') : $r('app.media.ic_album'),
        title: this.later() ? '没有稍后再看的视频' : '合集还是空的',
        message: this.later() ? '在视频的更多菜单里选「稍后再看」，有空时从这里继续。' : '在视频的更多菜单里选「收藏」，就能加到这个合集。'
      })
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          SubHeader({
            title: this.album === null ? '合集' : `${this.album.name} · ${this.videos.length}`,
            onBack: () => {
              if (!this.back()) {
                appNav.back();
              }
            }
          }) {
            this.actions()
          }
          Column() {
            this.content()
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
