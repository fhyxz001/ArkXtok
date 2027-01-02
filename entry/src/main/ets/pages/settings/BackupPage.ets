import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { backup, BackupSummary } from '../../service/Backup';
import { settings } from '../../service/Settings';
import { COLOR_ACCENT_INK, COLOR_BG, PAGE_GUTTER } from '../../components/Theme';
import { confirmAction } from '../../components/ui/Dialogs';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, NoteText, SettingsGroup } from '../../components/ui/Rows';

@Builder
export function BackupBuilder() {
  BackupPage()
}

/** 备份与恢复，文件与安卓版 Xtok 通用 */
@ComponentV2
struct BackupPage {
  @Local private exporting: boolean = false;
  @Local private restoring: boolean = false;

  private async exportNow(): Promise<void> {
    this.exporting = true;
    try {
      if (await backup.exportToFile()) {
        notices.show('备份已保存');
      }
    } catch (e) {
      notices.show(errorText(e, '备份失败，请检查剩余空间'));
    } finally {
      this.exporting = false;
    }
  }

  private async choose(): Promise<void> {
    this.restoring = true;
    try {
      const summary: BackupSummary | null = await backup.pick();
      if (summary !== null) {
        this.confirm(summary);
      }
    } catch (e) {
      notices.show(errorText(e, '这个文件不是有效的备份'));
    } finally {
      this.restoring = false;
    }
  }

  private confirm(summary: BackupSummary): void {
    const parts: string[] = [`${summary.likes} 个喜欢`, `${summary.albums} 个合集`, `${summary.marks} 个书签`];
    if (summary.recents > 0) {
      parts.push(`${summary.recents} 条观看记录`);
    }
    const skipped: string = summary.skipped > 0 ?
      `\n${summary.skipped} 条来自这台手机没有的 NAS 或本地文件，不会恢复。` : '';
    confirmAction(this.getUIContext(), {
      title: '合并这份备份？',
      message: `包含 ${parts.join('、')}。\n手机里已有的记录会保留，主题和播放设置按备份恢复。${skipped}`,
      actionLabel: '合并恢复',
      danger: false
    }, () => {
      this.apply();
    });
  }

  private async apply(): Promise<void> {
    this.restoring = true;
    try {
      await backup.apply();
      notices.show('备份已恢复');
    } catch (e) {
      notices.show(errorText(e, '没有全部恢复，已写入的记录会保留，可以再试一次'));
    } finally {
      this.restoring = false;
    }
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '备份与恢复' })
        Scroll() {
          Column({ space: 12 }) {
            SettingsGroup({}) {
              ActionRow({
                icon: $r('app.media.ic_upload'),
                label: '导出备份',
                note: '保存成一个文件，可以放进网盘或电脑',
                busy: this.exporting,
                onTap: () => {
                  this.exportNow();
                }
              })
              ActionRow({
                icon: $r('app.media.ic_import'),
                label: '从备份恢复',
                note: '支持安卓版 Xtok 导出的备份',
                busy: this.restoring,
                onTap: () => {
                  this.choose();
                }
              })
            }
            if (settings.incognito) {
              NoteText({ text: '无痕模式下不会导出搜索和观看记录。', ink: COLOR_ACCENT_INK })
            }
            NoteText({
              text: '包含喜欢、合集、书签、搜索记录、最近观看、主题和播放设置。文件没有加密，可能含有视频链接和文件名，请妥善保管，只恢复可信的备份。'
            })
            NoteText({ text: '不包含视频文件、NAS 地址和密码、代理、应用锁、数据源插件和推荐偏好。' })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 6, bottom: appUi.bottomInset + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
