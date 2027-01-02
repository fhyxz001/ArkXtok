import { AVCastPicker } from '@kit.AVSessionKit';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatDuration, formatPosition } from '../../common/Format';
import { notices } from '../../common/Notices';
import { TimeMark } from '../../model/Library';
import {
  choiceLabel,
  Choice,
  copyPlayerPrefs,
  PLAY_MODES,
  PLAYBACK_SPEEDS,
  PlayerPrefs,
  PlayMode,
  VIDEO_FITS,
  VideoFit
} from '../../model/Prefs';
import { VideoItem, VideoOrigin, videoTitle } from '../../model/Video';
import { cast } from '../../service/Cast';
import { library } from '../../service/Library';
import { LocalVideo } from '../../model/Local';
import { localVideos } from '../../service/LocalVideos';
import { pip } from '../../service/Pip';
import { playback } from '../../service/Playback';
import { QueueItem } from '../../service/PlayQueue';
import { settings } from '../../service/Settings';
import { AlbumPicker } from '../media/AlbumPicker';
import { QuickAction, VideoMenu } from '../media/VideoMenu';
import { VideoPoster } from '../media/VideoPoster';
import { Haptics } from '../motion/Haptics';
import {
  COLOR_ACCENT_INK,
  COLOR_ACCENT_TINT,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_HEART,
  COLOR_INK,
  COLOR_MUTED,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TITLE,
  PAGE_GUTTER,
  RADIUS_COVER
} from '../Theme';
import { ToolButton } from '../ui/Buttons';
import { ChipGroup, ChipOption } from '../ui/Chips';
import { confirmAction } from '../ui/Dialogs';
import { FormField } from '../ui/Fields';
import { ListSource } from '../ui/ListSource';
import { ActionRow, ChoiceRow, NoteText } from '../ui/Rows';
import { SheetBody } from '../ui/Sheets';
import { PlayerPanel } from './PlayerPanel';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { rateLabel } from './PlayerStatus';

function speedLabel(rate: number): string {
  return rate === 1 ? '1× 正常' : rateLabel(rate);
}

/** 更多：视频操作用通用的 VideoMenu，再追加只属于播放器的项 */
@ComponentV2
export struct MorePanel {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  @Event onClose: () => void = () => {
  };
  @Event onSwitch: (panel: PlayerPanel) => void = (_panel: PlayerPanel) => {
  };
  @Event onRotate: () => void = () => {
  };

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private canSwitchSource(): boolean {
    return this.video().origin === VideoOrigin.ONLINE &&
      (this.slot.fromDownload || playback.hasLocalCopy(this.video()));
  }

  private modeLabel(): string {
    return this.session.queue.shuffled ? '随机队列' : choiceLabel(PLAY_MODES, settings.player.mode);
  }

  private captureCover(): void {
    this.onClose();
    localVideos.captureCover(this.video(), this.slot.positionMs()).then(() => {
      notices.show('已设为封面');
    }).catch((error: Error) => {
      notices.show(errorText(error, '截取封面失败'));
    });
  }

  private removeFile(): void {
    const video: VideoItem = this.video();
    const key: string = this.slot.key;
    const file: LocalVideo | undefined = localVideos.items.find((item: LocalVideo): boolean => item.video.src === video.src);
    this.onClose();
    if (file === undefined) {
      notices.show('文件已不在本地视频里');
      return;
    }
    confirmAction(this.getUIContext(), {
      title: '删除本地视频？',
      message: `将从手机删除「${videoTitle(video).substring(0, 48)}」，此操作无法撤销。`,
      actionLabel: '删除',
      danger: true
    }, () => {
      localVideos.remove([file]).then((count: number) => {
        if (count > 0) {
          this.session.remove([key]);
        }
      }).catch((error: Error) => {
        notices.show(errorText(error, '删除失败'));
      });
    });
  }

  build() {
    VideoMenu({
      video: this.video(),
      onClose: () => {
        this.onClose();
      }
    }) {
      ActionRow({
        icon: $r('app.media.ic_mark'),
        label: '时间点书签',
        detail: `${library.marks(this.video()).length} 个`,
        onTap: () => {
          this.onSwitch(PlayerPanel.MARKS);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_tune'),
        label: '播放设置',
        detail: `${rateLabel(settings.player.playbackRate)} · ${this.modeLabel()}`,
        onTap: () => {
          this.onSwitch(PlayerPanel.OPTIONS);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_playlist'),
        label: '播放列表',
        detail: `${this.session.queue.index + 1} / ${this.session.queue.items.length}`,
        onTap: () => {
          this.onSwitch(PlayerPanel.QUEUE);
        }
      })
      ActionRow({
        icon: appUi.landscape ? $r('app.media.ic_fullscreen_exit') : $r('app.media.ic_fullscreen'),
        label: appUi.landscape ? '退出横屏' : '横屏观看',
        onTap: () => {
          this.onClose();
          this.onRotate();
        }
      })
      if (this.canSwitchSource()) {
        ActionRow({
          icon: $r('app.media.ic_swap'),
          label: '播放来源',
          detail: this.slot.fromDownload ? '本地 · 切换在线' : '在线 · 切换本地',
          onTap: () => {
            this.onClose();
            this.slot.switchSource();
          }
        })
      }
      if (this.video().origin === VideoOrigin.LOCAL) {
        ActionRow({
          icon: $r('app.media.ic_camera'),
          label: '将当前画面设为封面',
          onTap: () => {
            this.captureCover();
          }
        })
        ActionRow({
          icon: $r('app.media.ic_trash'),
          label: '删除本地文件',
          ink: COLOR_DANGER,
          onTap: () => {
            this.removeFile();
          }
        })
      }
    }
  }
}

/** 播放速度，横屏控制栏里的快捷入口 */
@ComponentV2
export struct SpeedPanel {
  @Event onClose: () => void = () => {
  };

  build() {
    SheetBody({ title: '播放速度' }) {
      ForEach(PLAYBACK_SPEEDS, (rate: number) => {
        ChoiceRow({
          label: speedLabel(rate),
          chosen: settings.player.playbackRate === rate,
          onPick: () => {
            const next: PlayerPrefs = copyPlayerPrefs(settings.player);
            next.playbackRate = rate;
            settings.updatePlayer(next);
            this.onClose();
          }
        })
      }, (rate: number) => `${rate}`)
    }
  }
}

/** 播放设置：倍速、播放方式、画面比例，以及静音、画中画、投屏、清屏 */
@ComponentV2
export struct OptionsPanel {
  @Param @Require session: PlayerSession;
  @Event onClose: () => void = () => {
  };
  @Event onSwitch: (panel: PlayerPanel) => void = (_panel: PlayerPanel) => {
  };
  @Event onPip: () => void = () => {
  };
  /** 横竖屏的画面比例分别记忆 */
  @Local private wide: boolean = appUi.landscape;

  private speeds(): ChipOption[] {
    return PLAYBACK_SPEEDS.map((rate: number): ChipOption => ({ id: `${rate}`, label: rateLabel(rate) }));
  }

  private modes(): ChipOption[] {
    return PLAY_MODES.map((choice: Choice<PlayMode>): ChipOption => ({ id: choice.value, label: choice.label }));
  }

  private fits(): ChipOption[] {
    return VIDEO_FITS.map((choice: Choice<VideoFit>): ChipOption => ({ id: choice.value, label: choice.label }));
  }

  private change(edit: (prefs: PlayerPrefs) => void): void {
    const next: PlayerPrefs = copyPlayerPrefs(settings.player);
    edit(next);
    settings.updatePlayer(next);
  }

  private pickMode(id: string): void {
    const choice: Choice<PlayMode> | undefined = PLAY_MODES.find((item: Choice<PlayMode>): boolean => item.value === id);
    if (choice !== undefined) {
      this.change((prefs: PlayerPrefs) => {
        prefs.mode = choice.value;
      });
    }
  }

  private pickFit(id: string): void {
    const choice: Choice<VideoFit> | undefined = VIDEO_FITS.find((item: Choice<VideoFit>): boolean => item.value === id);
    if (choice === undefined) {
      return;
    }
    this.change((prefs: PlayerPrefs) => {
      if (this.wide) {
        prefs.landscapeFit = choice.value;
      } else {
        prefs.portraitFit = choice.value;
      }
    });
  }

  private canCast(): boolean {
    return this.session.current !== null && cast.supports(this.session.current.item.video);
  }

  build() {
    SheetBody({ title: '播放设置' }) {
      Row({ space: 4 }) {
        QuickAction({
          icon: settings.player.muted ? $r('app.media.ic_muted') : $r('app.media.ic_sound'),
          label: settings.player.muted ? '已静音' : '静音',
          active: settings.player.muted,
          order: 0,
          onTap: () => {
            Haptics.tick();
            this.change((prefs: PlayerPrefs) => {
              prefs.muted = !prefs.muted;
            });
          }
        })
        if (!appUi.landscape) {
          QuickAction({
            icon: $r('app.media.ic_clean'),
            label: '清屏',
            order: 1,
            onTap: () => {
              this.onClose();
              this.session.clean = true;
              notices.show('已清屏，轻点画面恢复');
            }
          })
        }
        if (pip.available()) {
          QuickAction({
            icon: $r('app.media.ic_pip'),
            label: '画中画',
            order: 2,
            onTap: () => {
              this.onClose();
              this.onPip();
            }
          })
        }
        if (this.canCast()) {
          QuickAction({
            icon: $r('app.media.ic_cast'),
            label: cast.active ? '正在投屏' : '投屏',
            active: cast.active,
            order: 3,
            onTap: () => {
              this.onSwitch(PlayerPanel.CAST);
            }
          })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, bottom: 4 })

      Column() {
        ChipGroup({
          title: '播放速度',
          options: this.speeds(),
          activeIds: [`${settings.player.playbackRate}`],
          onPick: (id: string) => {
            this.change((prefs: PlayerPrefs) => {
              prefs.playbackRate = Number(id);
            });
          }
        })
        if (this.session.queue.shuffled) {
          Text('当前是已打乱的队列，会按顺序播放完')
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
            .width('100%')
            .margin({ top: 12 })
        } else {
          ChipGroup({
            title: '播放方式',
            options: this.modes(),
            activeIds: [settings.player.mode],
            onPick: (id: string) => {
              this.pickMode(id);
            }
          })
        }
        ChipGroup({
          title: '画面比例 · 横竖屏分别记忆',
          options: [{ id: 'tall', label: '竖屏' }, { id: 'wide', label: '横屏' }],
          activeIds: [this.wide ? 'wide' : 'tall'],
          onPick: (id: string) => {
            this.wide = id === 'wide';
          }
        })
        ChipGroup({
          options: this.fits(),
          activeIds: [this.wide ? settings.player.landscapeFit : settings.player.portraitFit],
          onPick: (id: string) => {
            this.pickFit(id);
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    }
  }
}

/** 书签与收藏：保存当前时间点、跳到书签、加入合集 */
@ComponentV2
export struct MarksPanel {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  @Event onClose: () => void = () => {
  };
  @Local private note: string = '';
  @Local private choosingAlbum: boolean = false;
  /** 打开面板时的位置。播放仍在继续，保存的应是用户想记下的那一刻 */
  @Local private capturedMs: number = 0;

  aboutToAppear(): void {
    this.capturedMs = this.slot.positionMs();
  }

  private video(): VideoItem {
    return this.slot.item.video;
  }

  private save(): void {
    library.addMark(this.video(), this.capturedMs, this.note.trim());
    this.note = '';
    Haptics.pop();
  }

  build() {
    Column() {
      if (this.choosingAlbum) {
        SheetBody({ title: '收藏到合集' }) {
          AlbumPicker({
            videos: [this.video()],
            onDone: () => {
              this.onClose();
            }
          })
        }
      } else {
        SheetBody({ title: '书签与收藏' }) {
          ActionRow({
            icon: library.isCollected(this.video()) ? $r('app.media.ic_star') : $r('app.media.ic_star_line'),
            label: '收藏到合集',
            detail: library.isCollected(this.video()) ? '已收藏' : '',
            arrow: true,
            onTap: () => {
              this.choosingAlbum = true;
            }
          })
          ActionRow({
            icon: $r('app.media.ic_later'),
            label: library.isLater(this.video()) ? '移出稍后再看' : '加入稍后再看',
            onTap: () => {
              Haptics.pop();
              library.toggleLater(this.video());
            }
          })
          Column({ space: 4 }) {
            FormField({
              label: '书签备注（可选）',
              value: this.note,
              placeholder: '例如：精彩片段',
              limit: 60,
              onInput: (value: string) => {
                this.note = value;
              },
              onDone: () => {
                this.save();
              }
            })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8 })

          ActionRow({
            icon: $r('app.media.ic_mark'),
            label: '保存当前时间点',
            ink: COLOR_ACCENT_INK,
            detail: formatPosition(this.capturedMs),
            onTap: () => {
              this.save();
            }
          })
          ForEach(library.marks(this.video()), (mark: TimeMark) => {
            Row() {
              Column() {
                ActionRow({
                  icon: $r('app.media.ic_play_line'),
                  label: mark.note,
                  detail: formatPosition(mark.positionMs),
                  onTap: () => {
                    this.session.jump(mark.positionMs);
                    this.onClose();
                  }
                })
              }
              .layoutWeight(1)
              ToolButton({
                icon: $r('app.media.ic_trash'),
                label: `删除书签 ${mark.note}`,
                tint: COLOR_MUTED,
                iconSize: 20,
                onTap: () => {
                  library.removeMark(this.video(), mark.positionMs);
                }
              })
            }
            .width('100%')
            .padding({ right: 8 })
          }, (mark: TimeMark) => `${mark.positionMs}:${mark.note}`)
        }
      }
    }
    .width('100%')
  }
}

/** 播放列表，打开时自动滚到当前条 */
@ComponentV2
export struct QueuePanel {
  @Param @Require session: PlayerSession;
  @Event onClose: () => void = () => {
  };
  private source: ListSource<QueueItem> = new ListSource<QueueItem>((item: QueueItem): string => item.key);

  aboutToAppear(): void {
    this.source.replace(this.session.queue.items);
  }

  @Monitor('session.current')
  onCurrentChange(): void {
    this.source.replace(this.session.queue.items);
  }

  private chosen(item: QueueItem): boolean {
    return this.session.current !== null && this.session.current.key === item.key;
  }

  private play(item: QueueItem): void {
    const index: number = this.session.queue.items.findIndex((other: QueueItem): boolean => other.key === item.key);
    this.onClose();
    if (index >= 0 && index !== this.session.queue.index) {
      this.session.navigate(index, false);
    }
  }

  build() {
    Column() {
      Text(`播放列表 · ${this.session.queue.items.length}`)
        .fontSize(FONT_TITLE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
        .padding({ top: 26, bottom: 10 })
      List({ initialIndex: Math.max(0, this.session.queue.index - 1) }) {
        LazyForEach(this.source, (item: QueueItem) => {
          ListItem() {
            Row({ space: 12 }) {
              Stack() {
                VideoPoster({ video: item.video, markSize: 18 })
              }
              .width(76)
              .height(50)
              .borderRadius(RADIUS_COVER)
              .clip(true)
              Text(videoTitle(item.video))
                .fontSize(FONT_LABEL)
                .lineHeight(20)
                .fontWeight(this.chosen(item) ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.chosen(item) ? COLOR_ACCENT_INK : COLOR_INK)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (this.chosen(item)) {
                Text('正在播放')
                  .fontSize(FONT_SMALL)
                  .fontColor(COLOR_ACCENT_INK)
              } else {
                Text(formatDuration(item.video.durationSec))
                  .fontSize(FONT_SMALL)
                  .fontColor(COLOR_FAINT)
              }
            }
            .width('100%')
            .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8, bottom: 8 })
            .backgroundColor(this.chosen(item) ? COLOR_ACCENT_TINT : Color.Transparent)
            .accessibilityGroup(true)
            .onClick(() => {
              Haptics.tick();
              this.play(item);
            })
          }
        }, (item: QueueItem) => item.key)
      }
      .width('100%')
      .height(Math.min(appUi.windowHeight * 0.58, Math.max(132, this.session.queue.items.length * 66)))
      .cachedCount(4)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .onReachEnd(() => {
        if (this.session.queue.hasMore) {
          this.session.queue.loadMore().then(() => {
            this.source.replace(this.session.queue.items);
          });
        }
      })
    }
    .width('100%')
    .padding({ bottom: appUi.bottomInset + 8 })
  }
}

/** 投屏。设备由系统面板选择，接收设备自行访问视频地址 */
@ComponentV2
export struct CastPanel {
  @Event onStop: () => void = () => {
  };

  build() {
    SheetBody({ title: '投屏' }) {
      Row({ space: 14 }) {
        // 组件只接受固定色值，不支持资源色。
        AVCastPicker({ normalColor: appUi.dark ? '#FFFFFF' : '#161823', activeColor: COLOR_HEART })
          .width(40)
          .height(40)
        Column({ space: 2 }) {
          Text(cast.active ? `正在投屏到 ${cast.deviceName}` : '点左侧图标选择设备')
            .fontSize(FONT_TITLE)
            .fontColor(COLOR_INK)
          Text('手机与电视需要在同一个 Wi-Fi')
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 6, bottom: 12 })
      if (cast.active) {
        ActionRow({
          icon: $r('app.media.ic_close'),
          label: '停止投屏',
          ink: COLOR_DANGER,
          onTap: () => {
            this.onStop();
          }
        })
      }
      NoteText({ text: '投屏时由电视直接访问视频地址。手机本地文件与 WebDAV、OpenList 里的视频不能投屏。' })
    }
  }
}
