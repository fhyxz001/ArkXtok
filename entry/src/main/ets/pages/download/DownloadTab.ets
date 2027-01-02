import { appNav, AppNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { DownloadStatus, DownloadTask } from '../../model/Download';
import { LocalVideo } from '../../model/Local';
import { VideoItem, videoKey, VideoRecord, videoTitle } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { localVideos } from '../../service/LocalVideos';
import { nasFiles } from '../../service/NasFiles';
import { nasServer } from '../../service/NasServer';
import { records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { SlidePosition, SlideTabs } from '../../components/motion/SlideTabs';
import { COLOR_BG, COLOR_DANGER, PAGE_GUTTER, TAB_BAR_HEIGHT } from '../../components/Theme';
import { backGuard } from '../../components/ui/BackGuard';
import { ToolButton } from '../../components/ui/Buttons';
import { ChipGroup, ChipOption } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { TabHeader } from '../../components/ui/Headers';
import { ActionRow, NoteText, SwitchRow } from '../../components/ui/Rows';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';
import { UploadParam } from '../nas/UploadParam';
import { NasTaskList } from './NasTaskList';
import { PHONE_DELETED, PHONE_DONE, PHONE_FAILED, PHONE_TASKS, PhoneDownloads, PhoneSelection } from './PhoneDownloads';

const SHEET_SETTINGS: string = 'settings';
const SHEET_TASK: string = 'task';
const SHEET_RECORD: string = 'record';
const PAGES: string[] = ['手机', 'NAS'];
const PAGE_PHONE: number = 0;
const PAGE_NAS: number = 1;

const LANES: ChipOption[] = [
  { id: '1', label: '1 个' },
  { id: '2', label: '2 个' },
  { id: '3', label: '3 个' },
  { id: '4', label: '4 个' }
];
const RETRIES: ChipOption[] = [
  { id: '0', label: '不重试' },
  { id: '1', label: '1 次' },
  { id: '2', label: '2 次' },
  { id: '3', label: '3 次' }
];

/** 打开时默认显示的分类：有任务看任务，没有任务就看已完成 */
function firstFilter(): string {
  if (downloads.tasks.some((task: DownloadTask): boolean => task.status !== DownloadStatus.FAILED)) {
    return PHONE_TASKS;
  }
  if (downloads.tasks.length > 0) {
    return PHONE_FAILED;
  }
  return records.downloaded.length > 0 ? PHONE_DONE : PHONE_TASKS;
}

/** 下载中心：手机与 NAS 两页，左右滑动切换 */
@ComponentV2
export struct DownloadTab {
  @Param active: boolean = false;
  @Local private nav: AppNav = appNav;
  /** Swiper 已经停稳的页 */
  @Local private page: number = PAGE_PHONE;
  /** 页签高亮的页，切换动画一开始就变 */
  @Local private tab: number = PAGE_PHONE;
  @Local private selection: PhoneSelection = new PhoneSelection();
  @Local private sheet: SheetHost = new SheetHost();
  @Local private menuId: string = '';
  @Local private phoneFocus: string = '';
  @Local private nasFocus: string = '';
  @Local private busy: boolean = false;
  private slide: SlidePosition = new SlidePosition(PAGE_PHONE);
  private swiper: SwiperController = new SwiperController();
  private opened: boolean = false;

  aboutToAppear(): void {
    backGuard.register('downloads', (): boolean => {
      if (!this.active || !this.selection.active) {
        return false;
      }
      this.selection.leave();
      return true;
    });
    this.onActive();
  }

  aboutToDisappear(): void {
    backGuard.unregister('downloads');
  }

  @Monitor('active', 'nav.focusId')
  onActive(): void {
    if (!this.active) {
      this.selection.leave();
      return;
    }
    if (!this.opened) {
      this.opened = true;
      this.selection.filter = firstFilter();
    }
    const id: string = this.nav.focusId;
    if (id.length === 0) {
      return;
    }
    this.nav.focusId = '';
    const onPhone: boolean = downloads.tasks.some((task: DownloadTask): boolean => task.video.id === id || task.token === id) ||
      records.downloaded.some((record: VideoRecord): boolean => record.video.id === id);
    this.go(onPhone ? PAGE_PHONE : PAGE_NAS);
    // 先清空再赋值，连续两次定位同一条也会生效。
    this.phoneFocus = '';
    this.nasFocus = '';
    setTimeout(() => {
      if (onPhone) {
        this.phoneFocus = id;
      } else {
        this.nasFocus = id;
      }
    }, 30);
  }

  private go(page: number): void {
    if (page !== this.tab) {
      this.tab = page;
      this.swiper.changeIndex(page, true);
    }
  }

  private gap(): number {
    return (this.selection.active ? SELECTION_BAR_HEIGHT : TAB_BAR_HEIGHT) + appUi.bottomInset;
  }

  @Computed
  get menuTask(): DownloadTask | null {
    const found: DownloadTask | undefined =
      downloads.tasks.find((task: DownloadTask): boolean => task.token === this.menuId);
    return found === undefined ? null : found;
  }

  @Computed
  get menuRecord(): VideoRecord | null {
    const found: VideoRecord | undefined =
      records.downloaded.find((record: VideoRecord): boolean => record.video.id === this.menuId);
    return found === undefined ? null : found;
  }

  /** 面板打开期间任务可能刚好下载完成，没有可操作的对象就收起 */
  @Monitor('menuTask')
  onMenuTask(): void {
    if (this.sheet.open && this.sheet.kind === SHEET_TASK && this.menuTask === null) {
      this.sheet.hide();
    }
  }

  // —— 多选 ——

  private visibleIds(): string[] {
    if (this.selection.filter === PHONE_DONE) {
      return records.downloaded.map((record: VideoRecord): string => record.video.id);
    }
    const failed: boolean = this.selection.filter === PHONE_FAILED;
    return downloads.tasks.filter((task: DownloadTask): boolean => (task.status === DownloadStatus.FAILED) === failed)
      .map((task: DownloadTask): string => task.token);
  }

  private allChosen(): boolean {
    return this.selection.ids.length > 0 && this.selection.ids.length === this.visibleIds().length;
  }

  private chosenVideos(): VideoItem[] {
    return records.downloaded.filter((record: VideoRecord): boolean => this.selection.ids.includes(record.video.id))
      .map((record: VideoRecord): VideoItem => record.video);
  }

  private cancelChosen(): void {
    const tokens: string[] = this.selection.ids;
    confirmAction(this.getUIContext(), {
      title: `取消 ${tokens.length} 个下载？`,
      message: '会删除这些任务已下载的部分。',
      actionLabel: '取消下载',
      danger: true
    }, () => {
      for (const token of tokens) {
        downloads.cancel(token);
      }
      this.selection.leave();
    });
  }

  private async toGallery(videos: VideoItem[]): Promise<void> {
    this.busy = true;
    try {
      const saved: number = await downloads.saveToGallery(videos);
      if (saved > 0) {
        notices.show(`已存到图库 ${saved} 个`);
        this.selection.leave();
      }
    } catch (e) {
      notices.show(errorText(e, '保存失败，请重试'));
    } finally {
      this.busy = false;
    }
  }

  private async toFiles(videos: VideoItem[]): Promise<void> {
    this.busy = true;
    try {
      const saved: number = await downloads.exportTo(videos);
      if (saved > 0) {
        notices.show(`已保存 ${saved} 个文件`);
        this.selection.leave();
      }
    } catch (e) {
      notices.show(errorText(e, '保存失败，请重试'));
    } finally {
      this.busy = false;
    }
  }

  private localFiles(videos: VideoItem[]): LocalVideo[] {
    const keys: string[] = videos.map((video: VideoItem): string => videoKey(video));
    return localVideos.items.filter((item: LocalVideo): boolean => keys.includes(videoKey(item.video)));
  }

  private removeFiles(videos: VideoItem[]): void {
    const files: LocalVideo[] = this.localFiles(videos);
    if (files.length === 0) {
      notices.show('文件已经不在手机里，可以直接移除记录');
      return;
    }
    confirmAction(this.getUIContext(), {
      title: `删除 ${files.length} 个视频文件？`,
      message: '会从手机删除文件，无法撤销。喜欢和合集不受影响。',
      actionLabel: '删除',
      danger: true
    }, () => {
      this.selection.leave();
      localVideos.remove(files).then((count: number) => {
        notices.show(`已删除 ${count} 个`);
      }).catch((e: Error) => {
        notices.show(errorText(e, '删除失败，请重试'));
      });
    });
  }

  // —— 界面 ——

  @Builder
  settingsSheet() {
    SheetBody({ title: '下载设置' }) {
      SwitchRow({
        icon: $r('app.media.ic_wifi'),
        label: '仅 Wi-Fi 时下载和预加载',
        note: '不影响手动播放',
        checked: settings.wifiOnly,
        onToggle: (next: boolean) => {
          settings.setWifiOnly(next);
        }
      })
      if (nasServer.paired) {
        SwitchRow({
          icon: $r('app.media.ic_nas'),
          label: '默认下载到 NAS',
          note: '点下载按钮时优先交给 NAS，仍可在菜单里选到手机',
          checked: settings.nasPreferred,
          onToggle: (next: boolean) => {
            settings.setNasPreferred(next);
          }
        })
      }
      Column() {
        ChipGroup({
          title: '同时下载',
          options: LANES,
          activeIds: [`${downloads.concurrency}`],
          onPick: (id: string) => {
            downloads.configure(Number(id), downloads.retries);
          }
        })
        ChipGroup({
          title: '失败后自动重试',
          options: RETRIES,
          activeIds: [`${downloads.retries}`],
          onPick: (id: string) => {
            downloads.configure(downloads.concurrency, Number(id));
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      NoteText({ text: '视频下载到应用内，可随时存到图库或其他文件夹。卸载应用会一并删除还没有另存的视频。' })
    }
  }

  @Builder
  taskSheet() {
    SheetBody({ title: this.menuTask === null ? '' : videoTitle(this.menuTask.video),
      note: this.menuTask === null ? '' : this.menuTask.error }) {
      if (this.menuTask !== null && this.menuTask.status === DownloadStatus.WAITING) {
        ActionRow({
          icon: $r('app.media.ic_top'),
          label: '优先下载',
          onTap: () => {
            this.sheet.hide();
            downloads.prioritize(this.menuId);
          }
        })
      }
      ActionRow({
        icon: $r('app.media.ic_select'),
        label: '批量选择',
        onTap: () => {
          this.sheet.hide();
          this.selection.enter(this.menuId);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_trash'),
        label: '取消下载',
        ink: COLOR_DANGER,
        onTap: () => {
          this.sheet.hide();
          downloads.cancel(this.menuId);
        }
      })
    }
  }

  @Builder
  recordSheet() {
    SheetBody({ title: this.menuRecord === null ? '' : videoTitle(this.menuRecord.video) }) {
      ActionRow({
        icon: $r('app.media.ic_image'),
        label: '存到图库',
        note: '系统会再确认一次',
        onTap: () => {
          this.withRecord((video: VideoItem) => {
            this.toGallery([video]);
          });
        }
      })
      ActionRow({
        icon: $r('app.media.ic_folder'),
        label: '另存为文件',
        onTap: () => {
          this.withRecord((video: VideoItem) => {
            this.toFiles([video]);
          });
        }
      })
      ActionRow({
        icon: $r('app.media.ic_select'),
        label: '批量选择',
        onTap: () => {
          this.sheet.hide();
          this.selection.enter(this.menuId);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_close'),
        label: '移除记录',
        note: '保留文件，之后可以重新下载',
        onTap: () => {
          this.sheet.hide();
          records.removeRecord(this.menuId);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_trash'),
        label: '删除文件',
        ink: COLOR_DANGER,
        onTap: () => {
          this.withRecord((video: VideoItem) => {
            this.removeFiles([video]);
          });
        }
      })
    }
  }

  private withRecord(action: (video: VideoItem) => void): void {
    const record: VideoRecord | null = this.menuRecord;
    this.sheet.hide();
    if (record !== null) {
      action(record.video);
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_SETTINGS) {
      this.settingsSheet()
    } else if (this.sheet.kind === SHEET_TASK) {
      this.taskSheet()
    } else if (this.sheet.kind === SHEET_RECORD) {
      this.recordSheet()
    }
  }

  @Builder
  bar() {
    SelectionBar({
      count: this.selection.ids.length,
      allChosen: this.allChosen(),
      onClose: () => {
        this.selection.leave();
      },
      onToggleAll: () => {
        this.selection.ids = this.allChosen() ? [] : this.visibleIds();
      }
    }) {
      if (this.selection.filter === PHONE_DONE) {
        if (nasFiles.connections.length > 0) {
          BarAction({
            icon: $r('app.media.ic_cloud_up'),
            label: '传到 NAS',
            usable: this.selection.ids.length > 0,
            onTap: () => {
              this.upload();
            }
          })
            .layoutWeight(1)
        }
        BarAction({
          icon: $r('app.media.ic_trash'),
          label: '删除',
          usable: this.selection.ids.length > 0,
          onTap: () => {
            this.removeFiles(this.chosenVideos());
          }
        })
          .layoutWeight(1)
        BarAction({
          icon: $r('app.media.ic_image'),
          label: '存到图库',
          strong: true,
          busy: this.busy,
          usable: this.selection.ids.length > 0 && !this.busy,
          onTap: () => {
            this.toGallery(this.chosenVideos());
          }
        })
          .layoutWeight(1)
      } else {
        BarAction({
          icon: $r('app.media.ic_trash'),
          label: '取消',
          usable: this.selection.ids.length > 0,
          onTap: () => {
            this.cancelChosen();
          }
        })
          .layoutWeight(1)
        if (this.selection.filter === PHONE_TASKS) {
          BarAction({
            icon: $r('app.media.ic_pause_fill'),
            label: '暂停',
            usable: this.selection.ids.length > 0,
            onTap: () => {
              for (const token of this.selection.ids) {
                downloads.pause(token);
              }
              this.selection.leave();
            }
          })
            .layoutWeight(1)
        }
        BarAction({
          icon: this.selection.filter === PHONE_FAILED ? $r('app.media.ic_refresh') : $r('app.media.ic_play_fill'),
          label: this.selection.filter === PHONE_FAILED ? '重试' : '继续',
          strong: true,
          usable: this.selection.ids.length > 0,
          onTap: () => {
            for (const token of this.selection.ids) {
              downloads.resume(token);
            }
            this.selection.leave();
          }
        })
          .layoutWeight(1)
      }
    }
  }

  private upload(): void {
    const files: LocalVideo[] = this.localFiles(this.chosenVideos());
    if (files.length === 0) {
      notices.show('选中的文件已经不在手机里');
      return;
    }
    this.selection.leave();
    appNav.stack.pushPathByName(Routes.NAS_UPLOAD, new UploadParam(files));
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        TabHeader({ title: '下载' }) {
          ToolButton({
            icon: $r('app.media.ic_select'),
            label: '批量选择',
            usable: this.tab === PAGE_PHONE && this.selection.filter !== PHONE_DELETED && this.visibleIds().length > 0,
            onTap: () => {
              if (!this.selection.active) {
                this.selection.enter('');
              }
            }
          })
          ToolButton({
            icon: $r('app.media.ic_settings'),
            label: '下载设置',
            onTap: () => {
              this.sheet.show(SHEET_SETTINGS);
            }
          })
        }
        SlideTabs({
          labels: PAGES,
          active: this.tab,
          slide: this.slide,
          centered: true,
          onPick: (index: number) => {
            this.go(index);
          }
        })
        Swiper(this.swiper) {
          PhoneDownloads({
            selection: this.selection,
            gap: this.gap(),
            focusId: this.phoneFocus,
            onTaskMenu: (token: string) => {
              this.menuId = token;
              this.sheet.show(SHEET_TASK);
            },
            onRecordMenu: (videoId: string) => {
              this.menuId = videoId;
              this.sheet.show(SHEET_RECORD);
            },
            onSettings: () => {
              this.sheet.show(SHEET_SETTINGS);
            }
          })
          NasTaskList({
            active: this.active && this.tab === PAGE_NAS,
            gap: this.gap(),
            focusId: this.nasFocus
          })
        }
        .index(this.page)
        .loop(false)
        .indicator(false)
        .effectMode(EdgeEffect.Spring)
        .disableSwipe(this.selection.active)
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
      .padding({ top: appUi.topInset })

      if (this.selection.active) {
        this.bar()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
  }
}
