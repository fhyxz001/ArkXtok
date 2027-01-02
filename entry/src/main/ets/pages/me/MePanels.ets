import { appNav, Routes } from '../../common/AppNav';
import { formatPosition } from '../../common/Format';
import { notices } from '../../common/Notices';
import { Album, LATER_ID, LikeRecord, MarkedVideo, TimeMark, WatchRecord } from '../../model/Library';
import { AuthorRecord, AuthorRelation, VideoItem, videoKey } from '../../model/Video';
import { library, Library } from '../../service/Library';
import { Likes, likes } from '../../service/Likes';
import { PlayQueue } from '../../service/PlayQueue';
import { Records, records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { systemBridge } from '../../service/SystemBridge';
import { WatchHistory, watchHistory } from '../../service/WatchHistory';
import { bulkToPhone } from '../../components/media/BulkActions';
import { CoverWall, WallSelection } from '../../components/media/CoverWall';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton, WallSkeleton } from '../../components/media/Skeletons';
import { coverId } from '../../components/media/VideoCard';
import { VideoPoster } from '../../components/media/VideoPoster';
import { VideoRow } from '../../components/media/VideoRow';
import { PRESS_BUTTON, PRESS_CARD, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_ACCENT_TINT,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_FILL,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TITLE,
  PAGE_GUTTER,
  RADIUS_CARD,
  RADIUS_COVER,
  RADIUS_PILL,
  TOUCH_SIZE
} from '../../components/Theme';
import { TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';

/** 列表上方的一行：左边数量说明，右边一个文字操作 */
@ComponentV2
struct PanelBar {
  @Param @Require text: string;
  @Param actionLabel: string = '';
  @Param secondLabel: string = '';
  @Event onAction: () => void = () => {
  };
  @Event onSecond: () => void = () => {
  };

  build() {
    Row() {
      Text(this.text)
        .fontSize(FONT_SMALL)
        .fontColor(COLOR_MUTED)
        .maxLines(2)
        .layoutWeight(1)
      if (this.secondLabel.length > 0) {
        TextAction({
          label: this.secondLabel,
          ink: COLOR_MUTED,
          onTap: () => {
            this.onSecond();
          }
        })
      }
      if (this.actionLabel.length > 0) {
        TextAction({
          label: this.actionLabel,
          onTap: () => {
            this.onAction();
          }
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: TOUCH_SIZE })
    .padding({ left: PAGE_GUTTER, right: 4 })
  }
}

/** 喜欢 */
@ComponentV2
export struct LikesPanel {
  @Param @Require selection: WallSelection;
  @Param gap: number = 0;
  @Local private store: Likes = likes;

  @Computed
  get videos(): VideoItem[] {
    return this.store.records.map((record: LikeRecord): VideoItem => record.video);
  }

  private downloadAll(): void {
    const videos: VideoItem[] = this.videos;
    confirmAction(this.getUIContext(), {
      title: '下载全部喜欢的视频？',
      message: '在线视频会下载到手机，自动跳过已下载、已排队以及没有有效链接的视频。',
      actionLabel: '开始下载',
      danger: false
    }, () => {
      bulkToPhone(videos);
    });
  }

  build() {
    Column() {
      if (this.videos.length > 0) {
        PanelBar({
          text: `${this.videos.length} 个喜欢`,
          secondLabel: '随机播放',
          actionLabel: '全部下载',
          onSecond: () => {
            openPlayerFrom(PlayQueue.ofShuffled('喜欢', this.videos), '');
          },
          onAction: () => {
            this.downloadAll();
          }
        })
        Column() {
          CoverWall({
            videos: this.videos,
            list: 'likes',
            selection: this.selection,
            nested: true,
            gap: this.gap,
            onPlay: (video: VideoItem, transitionId: string) => {
              const key: string = videoKey(video);
              const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
              openPlayerFrom(PlayQueue.ofVideos('喜欢', this.videos, Math.max(0, index)),
                transitionId);
            }
          })
        }
        .layoutWeight(1)
      } else if (!this.store.loaded) {
        WallSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_heart_line'),
          title: '还没有喜欢的视频',
          message: '轻点封面上的爱心，或在播放时双击画面。'
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 观看历史 */
@ComponentV2
export struct HistoryPanel {
  @Param @Require selection: WallSelection;
  @Param gap: number = 0;
  @Local private store: WatchHistory = watchHistory;

  @Computed
  get videos(): VideoItem[] {
    return this.store.records.map((record: WatchRecord): VideoItem => record.video);
  }

  private hint(): string {
    if (settings.incognito) {
      return '无痕模式 · 不再新增记录';
    }
    return settings.keepHistory ? '最近 50 条 · 保存在这台手机' : '仅本次使用，重启后清空';
  }

  private clear(): void {
    confirmAction(this.getUIContext(), {
      title: '清空观看历史？',
      message: '会同时清除续播进度和「已看过」记录，不影响喜欢、合集和下载。',
      actionLabel: '清空',
      danger: true
    }, () => {
      this.selection.leave();
      watchHistory.clear();
    });
  }

  build() {
    Column() {
      if (this.videos.length > 0) {
        PanelBar({
          text: this.hint(),
          actionLabel: '清空',
          onAction: () => {
            this.clear();
          }
        })
        Column() {
          CoverWall({
            videos: this.videos,
            list: 'history',
            selection: this.selection,
            nested: true,
            gap: this.gap,
            onPlay: (video: VideoItem, transitionId: string) => {
              const key: string = videoKey(video);
              const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
              openPlayerFrom(PlayQueue.ofVideos('观看历史', this.videos, Math.max(0, index)),
                transitionId);
            }
          })
        }
        .layoutWeight(1)
      } else {
        EmptyView({
          icon: $r('app.media.ic_history'),
          title: '还没有观看记录',
          message: settings.incognito ? '无痕模式下不记录观看历史。' : '播放满 2 秒的视频会显示在这里，下次可以接着看。'
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 合集卡片：一大两小三张封面 */
@ComponentV2
struct AlbumCard {
  @Param @Require album: Album;
  @Event onOpen: () => void = () => {
  };

  /** 封面图在前，其余按顺序补足三张 */
  private covers(): VideoItem[] {
    const first: VideoItem | null = library.cover(this.album);
    if (first === null) {
      return [];
    }
    const key: string = videoKey(first);
    return [first].concat(this.album.videos.filter((video: VideoItem): boolean => videoKey(video) !== key)).slice(0, 3);
  }

  @Builder
  tile(index: number) {
    Column() {
      if (this.covers().length > index) {
        VideoPoster({ video: this.covers()[index], markSize: 0 })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(COLOR_FILL)
  }

  build() {
    Column({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        Row({ space: 2 }) {
          Column() {
            this.tile(0)
          }
          .layoutWeight(2)
          .height('100%')

          if (this.covers().length > 1) {
            Column({ space: 2 }) {
              this.tile(1)
              this.tile(2)
            }
            .layoutWeight(1)
            .height('100%')
          }
        }
        .width('100%')
        .height('100%')

        if (this.covers().length === 0) {
          Image(this.album.id === LATER_ID ? $r('app.media.ic_later') : $r('app.media.ic_album'))
            .width(28)
            .height(28)
            .fillColor(COLOR_FAINT)
        }
      }
      .width('100%')
      .aspectRatio(1.2)
      .borderRadius(RADIUS_COVER)
      .clip(true)

      Column({ space: 2 }) {
        Text(this.album.name)
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.album.videos.length} 个视频`)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .accessibilityText(`${this.album.name}，${this.album.videos.length} 个视频`)
    .onClick(() => {
      this.onOpen();
    })
  }
}

/** 合集，含默认收藏夹与稍后再看 */
@ComponentV2
export struct AlbumsPanel {
  @Param gap: number = 0;
  @Event onCreate: () => void = () => {
  };
  @Local private store: Library = library;

  build() {
    Column() {
      PanelBar({
        text: `${this.store.albums.length} 个合集`,
        actionLabel: '新建合集',
        onAction: () => {
          this.onCreate();
        }
      })
      Grid() {
        ForEach(this.store.albums, (album: Album, index: number) => {
          GridItem() {
            AlbumCard({
              album: album,
              onOpen: () => {
                appNav.openWithId(Routes.ALBUM, album.id);
              }
            })
          }
          .transition(staggerRise(index))
        }, (album: Album) =>
          `${album.id}:${album.name}:${album.coverKey}:${album.videos.length}:${album.videos.slice(0, 3)
            .map((video: VideoItem): string => videoKey(video)).join(',')}`)
      }
      .columnsTemplate('1fr 1fr')
      .columnsGap(12)
      .rowsGap(18)
      .width('100%')
      .layoutWeight(1)
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: this.gap + 12 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.None)
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }
    .width('100%')
    .height('100%')
  }
}

/** 书签：按视频分组，点时间点直接从那里开始播 */
@ComponentV2
export struct MarksPanel {
  @Param gap: number = 0;
  @Local private store: Library = library;

  private play(item: MarkedVideo, mark: TimeMark): void {
    appNav.openPlayer(PlayQueue.ofVideos('书签', [item.video], 0), '', mark.positionMs);
  }

  private remove(item: MarkedVideo, mark: TimeMark): void {
    library.removeMark(item.video, mark.positionMs);
    notices.showAction(`已删除书签「${mark.note}」`, '撤销', () => {
      library.addMark(item.video, mark.positionMs, mark.note);
    });
  }

  @Builder
  markRow(item: MarkedVideo, mark: TimeMark) {
    Row({ space: 10 }) {
      Text(formatPosition(mark.positionMs))
        .fontSize(FONT_SMALL)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_ACCENT_INK)
        .backgroundColor(COLOR_ACCENT_TINT)
        .borderRadius(RADIUS_PILL)
        .padding({ left: 9, right: 9, top: 4, bottom: 4 })
      Text(mark.note)
        .fontSize(FONT_LABEL)
        .fontColor(COLOR_INK)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      ToolButton({
        icon: $r('app.media.ic_close'),
        label: `删除书签 ${mark.note}`,
        tint: COLOR_FAINT,
        iconSize: 14,
        onTap: () => {
          this.remove(item, mark);
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: TOUCH_SIZE })
    .padding({ left: 12 })
    .clickEffect(PRESS_BUTTON)
    .onClick(() => {
      this.play(item, mark);
    })
  }

  build() {
    Column() {
      if (this.store.markedVideos().length > 0) {
        List({ space: 10 }) {
          ForEach(this.store.markedVideos(), (item: MarkedVideo, index: number) => {
            ListItem() {
              Column() {
                VideoRow({
                  video: item.video,
                  list: 'marks',
                  caption: `${item.marks.length} 个书签`,
                  onPlay: () => {
                    openPlayerFrom(PlayQueue.ofVideos('书签', [item.video], 0),
                      coverId('marks', item.video));
                  }
                })
                ForEach(item.marks, (mark: TimeMark) => {
                  this.markRow(item, mark)
                }, (mark: TimeMark) => `${mark.positionMs}:${mark.note}`)
              }
              .width('100%')
              .backgroundColor(COLOR_CARD)
              .borderRadius(RADIUS_CARD)
              .clip(true)
            }
            .transition(staggerRise(index))
          }, (item: MarkedVideo) => `${videoKey(item.video)}:${item.marks.map((mark: TimeMark): string =>
            `${mark.positionMs}${mark.note}`).join(',')}`)
        }
        .width('100%')
        .height('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 10 })
        .contentEndOffset(this.gap + 12)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      } else if (!this.store.loaded) {
        ListSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_mark'),
          title: '还没有书签',
          message: '播放时打开更多菜单，选「书签」记下当前时间点，以后可以直接跳到那里。'
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 关注的作者 */
@ComponentV2
export struct AuthorsPanel {
  @Param gap: number = 0;
  @Event onAdd: () => void = () => {
  };
  @Local private store: Records = records;

  build() {
    Column() {
      PanelBar({
        text: this.store.follows.length > 0 ? `关注了 ${this.store.follows.length} 位作者` : '还没有关注作者',
        secondLabel: this.store.blocks.length > 0 ? `已屏蔽 ${this.store.blocks.length}` : '',
        actionLabel: '添加',
        onSecond: () => {
          appNav.openWithId(Routes.RECORDS, 'blocked');
        },
        onAction: () => {
          this.onAdd();
        }
      })
      if (this.store.follows.length > 0) {
        List() {
          ForEach(this.store.follows, (author: AuthorRecord, index: number) => {
            ListItem() {
              AuthorRow({ author: author })
            }
            .transition(staggerRise(index))
          }, (author: AuthorRecord) => `${author.handle}:${author.updatedAt}`)
        }
        .width('100%')
        .layoutWeight(1)
        .contentEndOffset(this.gap + 12)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
        .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      } else {
        Column() {
          EmptyView({
            icon: $r('app.media.ic_people'),
            title: '还没有关注作者',
            message: '在视频的更多菜单里关注作者，也可以直接添加账号。'
          })
        }
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** 作者一行，关注与屏蔽列表共用 */
@ComponentV2
export struct AuthorRow {
  @Param @Require author: AuthorRecord;

  private blocked(): boolean {
    return this.author.relation === AuthorRelation.BLOCK;
  }

  build() {
    Row({ space: 12 }) {
      Text(this.author.displayHandle.substring(0, 1).toUpperCase())
        .width(42)
        .height(42)
        .borderRadius(21)
        .fontSize(FONT_TITLE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
        .textAlign(TextAlign.Center)
        .maxFontScale(1.3)
        .backgroundColor(COLOR_FILL)
      Column({ space: 2 }) {
        Text(`@${this.author.displayHandle}`)
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.author.note.length > 0) {
          Text(this.author.note)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      ToolButton({
        icon: $r('app.media.ic_external'),
        label: `打开 @${this.author.displayHandle} 的主页`,
        tint: COLOR_MUTED,
        iconSize: 20,
        onTap: () => {
          systemBridge.openLink(`https://x.com/${encodeURIComponent(this.author.displayHandle)}`);
        }
      })
      TextAction({
        label: this.blocked() ? '解除屏蔽' : '取消关注',
        ink: COLOR_MUTED,
        hint: `${this.blocked() ? '解除屏蔽' : '取消关注'} @${this.author.displayHandle}`,
        onTap: () => {
          records.setRelation(this.author.handle, AuthorRelation.NONE);
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: PAGE_GUTTER, right: 4 })
    .clickEffect(PRESS_CARD)
    .onClick(() => {
      if (!this.blocked()) {
        appNav.openWithId(Routes.AUTHOR, this.author.handle);
      }
    })
  }
}
