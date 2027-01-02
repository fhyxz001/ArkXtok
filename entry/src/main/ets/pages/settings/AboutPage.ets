import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { systemBridge } from '../../service/SystemBridge';
import { ReleaseInfo, updates, Updates } from '../../service/Updates';
import { RISE } from '../../components/motion/Motion';
import {
  COLOR_BG,
  COLOR_INK,
  COLOR_MUTED,
  FONT_HEADLINE,
  FONT_LABEL,
  PAGE_GUTTER
} from '../../components/Theme';
import { PrimaryButton } from '../../components/ui/Buttons';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, NoteText, SettingsGroup } from '../../components/ui/Rows';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

@Builder
export function AboutBuilder() {
  AboutPage()
}

@ComponentV2
struct AboutPage {
  @Local private updater: Updates = updates;
  @Local private release: ReleaseInfo | null = null;
  @Local private sheet: SheetHost = new SheetHost();

  private async check(): Promise<void> {
    try {
      const found: ReleaseInfo | null = await updates.check();
      if (found === null) {
        notices.show('已经是最新版本');
      } else {
        this.release = found;
        this.sheet.show('release');
      }
    } catch (e) {
      notices.show(errorText(e, '检查更新失败，请稍后再试'));
    }
  }

  @Builder
  sheetContent() {
    SheetBody({ title: this.release === null ? '' : `新版本 ${this.release.version}` }) {
      Column({ space: 18 }) {
        Text(this.release === null ? '' : this.release.notes)
          .fontSize(FONT_LABEL)
          .lineHeight(22)
          .fontColor(COLOR_INK)
          .width('100%')
        PrimaryButton({
          label: '打开下载页',
          onTap: () => {
            if (this.release !== null) {
              systemBridge.openLink(this.release.pageUrl);
            }
            this.sheet.hide();
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    }
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '关于' })
        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 6 }) {
              Image($r('app.media.startIcon'))
                .width(76)
                .height(76)
                .borderRadius(18)
                .draggable(false)
              Text('ArkXtok')
                .fontSize(FONT_HEADLINE)
                .fontWeight(FontWeight.Bold)
                .fontColor(COLOR_INK)
                .margin({ top: 8 })
              Text(`版本 ${systemBridge.versionName()}`)
                .fontSize(FONT_LABEL)
                .fontColor(COLOR_MUTED)
            }
            .width('100%')
            .padding({ top: 24, bottom: 24 })
            .transition(RISE)

            SettingsGroup({}) {
              ActionRow({
                icon: $r('app.media.ic_refresh'),
                label: '检查更新',
                busy: this.updater.checking,
                onTap: () => {
                  this.check();
                }
              })
            }
            NoteText({
              text: 'ArkXtok 是一个视频播放器，本身不提供任何内容。视频来自你配置的 NAS 或导入的数据源插件，请遵守当地法律和来源网站的条款，只保存获得授权的内容。'
            })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: appUi.bottomInset + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
