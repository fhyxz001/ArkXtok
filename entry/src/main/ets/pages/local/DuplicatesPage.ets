import { appNav } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatRelativeSeconds, formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { DuplicateScan, LocalVideo } from '../../model/Local';
import { videoKey } from '../../model/Video';
import { LocalVideos, localVideos } from '../../service/LocalVideos';
import { PlayQueue } from '../../service/PlayQueue';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { coverId } from '../../components/media/VideoCard';
import { VideoRow } from '../../components/media/VideoRow';
import { DuoLoading } from '../../components/motion/DuoLoading';
import { staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_BG,
  COLOR_DANGER,
  COLOR_MUTED,
  FONT_LABEL,
  FONT_SMALL,
  PAGE_GUTTER
} from '../../components/Theme';
import { PlainButton, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { SubHeader } from '../../components/ui/Headers';

@Builder
export function DuplicatesBuilder() {
  DuplicatesPage()
}

/** 按文件内容查找重复的本地视频；不会自动删除 */
@ComponentV2
struct DuplicatesPage {
  @Local private store: LocalVideos = localVideos;
  @Local private result: DuplicateScan | null = null;
  @Local private error: string = '';
  @Local private scanning: boolean = false;
  private closed: boolean = false;

  aboutToAppear(): void {
    this.scan();
  }

  aboutToDisappear(): void {
    this.closed = true;
    if (this.scanning) {
      localVideos.cancelBusy();
    }
  }

  private async scan(): Promise<void> {
    if (this.scanning) {
      return;
    }
    this.scanning = true;
    this.error = '';
    this.result = null;
    try {
      const result: DuplicateScan = await localVideos.findDuplicates();
      if (!this.closed) {
        this.result = result;
      }
    } catch (e) {
      this.error = errorText(e, '检测没有完成，请重试');
    } finally {
      this.scanning = false;
    }
  }

  private saving(groups: LocalVideo[][]): string {
    const bytes: number = groups.reduce((sum: number, group: LocalVideo[]): number =>
      sum + Math.max(0, group[0].sizeBytes) * (group.length - 1), 0);
    return formatSize(bytes);
  }

  private remove(item: LocalVideo): void {
    confirmAction(this.getUIContext(), {
      title: '删除这个副本？',
      message: `会删除文件「${item.fileName}」，无法撤销。`,
      actionLabel: '删除',
      danger: true
    }, () => {
      this.removeNow(item);
    });
  }

  private async removeNow(item: LocalVideo): Promise<void> {
    try {
      const count: number = await localVideos.remove([item]);
      if (count === 0) {
        notices.show('删除失败，请重试');
        return;
      }
      if (this.result !== null) {
        const groups: LocalVideo[][] = this.result.groups
          .map((group: LocalVideo[]): LocalVideo[] =>
            group.filter((one: LocalVideo): boolean => one.path !== item.path))
          .filter((group: LocalVideo[]): boolean => group.length > 1);
        this.result = { groups: groups, skipped: this.result.skipped };
      }
      notices.show('已删除副本');
    } catch (e) {
      notices.show(errorText(e, '删除失败，请重试'));
    }
  }

  @Builder
  groupHeader(index: number, group: LocalVideo[]) {
    Text(`第 ${index + 1} 组 · ${group.length} 个相同文件 · 每个 ${formatSize(group[0].sizeBytes)}`)
      .fontSize(FONT_LABEL)
      .fontWeight(FontWeight.Medium)
      .fontColor(COLOR_ACCENT_INK)
      .width('100%')
      .padding({ top: 14, bottom: 8 })
  }

  private groups(): LocalVideo[][] {
    return this.result === null ? [] : this.result.groups;
  }

  private summary(): string {
    const skipped: number = this.result === null ? 0 : this.result.skipped;
    return `扫描 ${this.store.items.length} 个文件，跳过 ${skipped} 个。每组留一个可节省 ${this.saving(this.groups())}，不会自动删除。`;
  }

  @Builder
  list() {
    List() {
      ListItem() {
        Text(this.summary())
          .fontSize(FONT_SMALL)
          .lineHeight(18)
          .fontColor(COLOR_MUTED)
          .padding({ top: 4 })
      }
      ForEach(this.groups(), (group: LocalVideo[], index: number) => {
        ListItemGroup({ header: this.groupHeader(index, group), space: 8 }) {
          ForEach(group, (item: LocalVideo) => {
            ListItem() {
              VideoRow({
                video: item.video,
                list: 'duplicates',
                caption: `${item.fileName} · ${formatRelativeSeconds(Math.floor(item.modifiedMs / 1000), Date.now())}`,
                onPlay: () => {
                  openPlayerFrom(PlayQueue.ofVideos('重复视频', [item.video], 0),
                    coverId('duplicates', item.video));
                }
              }) {
                ToolButton({
                  icon: $r('app.media.ic_trash'),
                  label: `删除 ${item.fileName}`,
                  tint: COLOR_DANGER,
                  iconSize: 20,
                  onTap: () => {
                    this.remove(item);
                  }
                })
              }
            }
            .transition(staggerRise(index))
          }, (item: LocalVideo) => item.path)
        }
      }, (group: LocalVideo[]) => group.map((item: LocalVideo): string => videoKey(item.video)).join('|'))
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    .contentEndOffset(appUi.bottomInset + 20)
    .scrollBar(BarState.Off)
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '查找重复视频' })
        Column() {
          if (this.scanning) {
            Column({ space: 18 }) {
              DuoLoading({ ballSize: 14 })
              Text(this.store.busy.length > 0 ? this.store.busy : '正在比对文件内容')
                .fontSize(FONT_LABEL)
                .fontColor(COLOR_MUTED)
              Row() {
                PlainButton({
                  label: '停止',
                  wide: false,
                  onTap: () => {
                    localVideos.cancelBusy();
                  }
                })
              }
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else if (this.groups().length > 0) {
            this.list()
          } else if (this.error.length > 0) {
            EmptyView({
              icon: $r('app.media.ic_warning'),
              title: '检测没有完成',
              message: this.error,
              actionLabel: '重新检测',
              onAction: () => {
                this.scan();
              }
            })
          } else {
            EmptyView({
              icon: $r('app.media.ic_check'),
              title: '没有重复的视频',
              message: `已比对 ${this.store.items.length} 个文件的完整内容。`,
              actionLabel: '完成',
              onAction: () => {
                appNav.back();
              }
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
