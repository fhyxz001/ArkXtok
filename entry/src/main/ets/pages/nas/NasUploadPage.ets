import { appNav } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { LocalFilter, LocalVideo } from '../../model/Local';
import { NasConnection, NasEntry, NasEntryType } from '../../model/Nas';
import { LocalVideos, localVideos } from '../../service/LocalVideos';
import { NasBrowser, NasFiles, nasFiles } from '../../service/NasFiles';
import { ListSkeleton } from '../../components/media/Skeletons';
import { VideoPoster } from '../../components/media/VideoPoster';
import { Haptics } from '../../components/motion/Haptics';
import { PRESS_CARD, RISE, staggerRise } from '../../components/motion/Motion';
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
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_CARD,
  RADIUS_COVER
} from '../../components/Theme';
import { PlainButton, PrimaryButton, TextAction } from '../../components/ui/Buttons';
import { ChipOption, ChipStrip } from '../../components/ui/Chips';
import { EmptyView } from '../../components/ui/EmptyView';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow } from '../../components/ui/Rows';
import { UploadParam } from './UploadParam';

const STEP_FILES: number = 0;
const STEP_FOLDER: number = 1;

@Builder
export function NasUploadBuilder(_name: string, param: Object | null) {
  NasUploadPage({ param: param instanceof UploadParam ? param : new UploadParam([]) })
}

/** 上传：先选视频，再选 NAS 文件夹 */
@ComponentV2
struct NasUploadPage {
  @Param param: UploadParam = new UploadParam([]);
  @Local private files: NasFiles = nasFiles;
  @Local private local: LocalVideos = localVideos;
  @Local private step: number = STEP_FILES;
  @Local private chosen: string[] = [];
  @Local private connectionKey: string = '';
  @Local private browser: NasBrowser | null = null;
  @Local private uploading: boolean = false;

  aboutToAppear(): void {
    this.chosen = this.param.files.map((item: LocalVideo): string => item.path);
    this.step = this.chosen.length > 0 ? STEP_FOLDER : STEP_FILES;
    const targets: NasConnection[] = this.targets();
    if (targets.length > 0) {
      const wanted: NasConnection | undefined =
        targets.find((item: NasConnection): boolean => item.key === this.param.connectionKey);
      this.useConnection(wanted === undefined ? targets[0].key : wanted.key,
        wanted === undefined ? '' : this.param.path);
    }
    if (!this.local.loaded) {
      localVideos.scan().catch(() => {
        // 失败原因由 error 字段显示。
      });
    }
  }

  aboutToDisappear(): void {
    if (this.browser !== null) {
      this.browser.close();
    }
  }

  private targets(): NasConnection[] {
    return this.files.connections.filter((item: NasConnection): boolean => item.canUpload);
  }

  private chips(): ChipOption[] {
    return this.targets().map((item: NasConnection): ChipOption => {
      const option: ChipOption = { id: item.key, label: item.label };
      return option;
    });
  }

  private useConnection(key: string, path: string): void {
    if (this.browser !== null) {
      this.browser.close();
    }
    this.connectionKey = key;
    const browser: NasBrowser = new NasBrowser(key);
    this.browser = browser;
    const opened: Promise<void> = path.length > 0 ? browser.open(path) : browser.start();
    opened.catch(() => {
      // 失败原因由 error 字段显示。
    });
  }

  private go(path: string): void {
    if (this.browser !== null) {
      this.browser.open(path).catch(() => {
        // 失败原因由 error 字段显示。
      });
    }
  }

  private folders(): NasEntry[] {
    return this.browser === null ? [] :
      this.browser.entries.filter((entry: NasEntry): boolean => entry.type === NasEntryType.FOLDER);
  }

  private path(): string {
    return this.browser === null ? '' : this.browser.path;
  }

  @Computed
  get picked(): LocalVideo[] {
    const known: string[] = this.local.items.map((item: LocalVideo): string => item.path);
    return this.local.items.concat(this.param.files.filter((item: LocalVideo): boolean => !known.includes(item.path)))
      .filter((item: LocalVideo): boolean => this.chosen.includes(item.path));
  }

  @Computed
  get candidates(): LocalVideo[] {
    return this.local.visible(LocalFilter.ALL, '');
  }

  private totalSize(): string {
    return formatSize(this.picked.reduce((sum: number, item: LocalVideo): number =>
      sum + Math.max(0, item.sizeBytes), 0));
  }

  private toggle(item: LocalVideo): void {
    Haptics.tick();
    this.chosen = this.chosen.includes(item.path) ?
      this.chosen.filter((path: string): boolean => path !== item.path) : this.chosen.concat([item.path]);
  }

  private back(): boolean {
    if (this.step === STEP_FOLDER) {
      if (this.browser !== null && this.browser.up()) {
        return true;
      }
      if (this.param.files.length === 0) {
        this.step = STEP_FILES;
        return true;
      }
    }
    return false;
  }

  private async upload(): Promise<void> {
    if (this.uploading || this.picked.length === 0) {
      return;
    }
    if (this.files.busy.length > 0) {
      notices.show('请等当前任务完成，或先停止它');
      return;
    }
    this.uploading = true;
    try {
      await nasFiles.upload(this.connectionKey, this.path(), this.picked);
      Haptics.pop();
      notices.show(this.files.result.length > 0 ? this.files.result : '上传完成');
      appNav.back();
    } catch (e) {
      notices.show(errorText(e, '上传失败，请重试'));
    } finally {
      this.uploading = false;
    }
  }

  @Builder
  fileRow(item: LocalVideo) {
    Row({ space: 12 }) {
      Image(this.chosen.includes(item.path) ? $r('app.media.ic_check_circle') : $r('app.media.ic_circle'))
        .width(22)
        .height(22)
        .fillColor(this.chosen.includes(item.path) ? COLOR_ACCENT : COLOR_BORDER_STRONG)
      Column() {
        VideoPoster({ video: item.video, markSize: 16 })
      }
      .width(44)
      .height(58)
      .borderRadius(RADIUS_COVER)
      .clip(true)

      Column({ space: 3 }) {
        Text(item.fileName)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_INK)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(formatSize(item.sizeBytes))
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .accessibilityText(`${item.fileName}，${this.chosen.includes(item.path) ? '已选中' : '未选中'}`)
    .onClick(() => {
      this.toggle(item);
    })
  }

  @Builder
  fileStep() {
    Column() {
      if (this.candidates.length > 0) {
        List({ space: 8 }) {
          ForEach(this.candidates, (item: LocalVideo, index: number) => {
            ListItem() {
              this.fileRow(item)
            }
            .transition(staggerRise(index))
          }, (item: LocalVideo) => item.path)
        }
        .width('100%')
        .height('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
        .scrollBar(BarState.Off)
      } else if (!this.local.loaded) {
        ListSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_film'),
          title: '手机里没有可上传的视频',
          message: '先下载视频，或在「本地」页从图库导入。'
        })
      }
    }
    .width('100%')
    .layoutWeight(1)

    Column() {
      PrimaryButton({
        label: this.chosen.length > 0 ? `选好了 ${this.chosen.length} 个，下一步` : '请选择视频',
        usable: this.chosen.length > 0,
        onTap: () => {
          this.step = STEP_FOLDER;
        }
      })
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 12, bottom: appUi.bottomInset + 12 })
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
    .constraintSize({ minHeight: 56 })
    .padding({ left: 16, right: 14, top: 8, bottom: 8 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .onClick(() => {
      this.go(entry.path);
    })
  }

  @Builder
  folderStep() {
    if (this.targets().length > 1) {
      ChipStrip({
        options: this.chips(),
        activeId: this.connectionKey,
        onPick: (key: string) => {
          if (key !== this.connectionKey && !this.uploading) {
            this.useConnection(key, '');
          }
        }
      })
    }
    Row() {
      Text(`保存到 /${this.path()}`)
        .fontSize(FONT_LABEL)
        .fontColor(COLOR_MUTED)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (this.path().length > 0) {
        TextAction({
          label: '上一级',
          usable: !this.uploading,
          onTap: () => {
            if (this.browser !== null) {
              this.browser.up();
            }
          }
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .padding({ left: PAGE_GUTTER, right: 4 })

    Column() {
      if (this.folders().length > 0) {
        List({ space: 8 }) {
          ForEach(this.folders(), (entry: NasEntry, index: number) => {
            ListItem() {
              this.folderRow(entry)
            }
            .transition(staggerRise(index))
          }, (entry: NasEntry) => entry.path)
        }
        .width('100%')
        .height('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
        .scrollBar(BarState.Off)
      } else if (this.browser !== null && this.browser.error.length > 0) {
        EmptyView({
          icon: $r('app.media.ic_cloud_off'),
          title: '打不开这个文件夹',
          message: this.browser.error,
          actionLabel: '重试',
          onAction: () => {
            this.go(this.path());
          }
        })
      } else if (this.browser === null || this.browser.loading) {
        ListSkeleton()
      } else {
        EmptyView({
          icon: $r('app.media.ic_folder_open'),
          title: '没有子文件夹',
          message: '可以直接上传到当前文件夹。'
        })
      }
    }
    .width('100%')
    .layoutWeight(1)

    Column({ space: 10 }) {
      if (this.uploading) {
        Text(this.files.busy.length > 0 ? this.files.busy : '正在准备上传')
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_MUTED)
          .textAlign(TextAlign.Center)
          .width('100%')
          .transition(RISE)
        PlainButton({
          label: '停止上传',
          onTap: () => {
            nasFiles.cancelBusy();
          }
        })
      } else {
        ActionRow({
          icon: $r('app.media.ic_film'),
          label: `${this.picked.length} 个视频`,
          detail: this.totalSize(),
          inert: true
        })
        PrimaryButton({
          label: '上传到这里',
          usable: this.picked.length > 0 && this.browser !== null && this.browser.error.length === 0,
          onTap: () => {
            this.upload();
          }
        })
      }
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8, bottom: appUi.bottomInset + 12 })
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: this.step === STEP_FILES ? '选择要上传的视频' : '选择 NAS 文件夹' })
        if (this.targets().length === 0) {
          Column() {
            EmptyView({
              icon: $r('app.media.ic_cloud_up'),
              title: '没有可以上传的连接',
              message: '上传需要 WebDAV。请在 NAS 上开启 WebDAV，并填写账号。OpenList 只支持浏览。'
            })
          }
          .width('100%')
          .layoutWeight(1)
        } else if (this.step === STEP_FILES) {
          this.fileStep()
        } else {
          this.folderStep()
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
    .onBackPressed(() => this.back())
  }
}
