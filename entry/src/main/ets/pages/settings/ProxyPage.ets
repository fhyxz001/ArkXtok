import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { nasServer } from '../../service/NasServer';
import { proxy, ProxyScheme, ProxySettings, ProxyTest } from '../../service/Proxy';
import { PRESS_CARD, RISE, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_BG,
  COLOR_BORDER_STRONG,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FEEDBACK,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_CARD
} from '../../components/Theme';
import { PrimaryButton, TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { NoteText, SettingsGroup, SwitchRow } from '../../components/ui/Rows';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

/** testingId 与测试结果里代表「不用代理」的标识 */
const DIRECT: string = 'direct';

/** 最近一次测试的结果，target 是方案 ID 或 DIRECT */
interface TestReport {
  target: string;
  ok: boolean;
  text: string;
}

@Builder
export function ProxyBuilder() {
  ProxyPage()
}

/** 应用内代理：可以保存多个方案，随时切换和测试 */
@ComponentV2
struct ProxyPage {
  @Local private store: ProxySettings = proxy;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private report: TestReport | null = null;
  @Local private editing: string = '';
  @Local private name: string = '';
  @Local private host: string = '';
  @Local private port: string = '';
  @Local private error: string = '';

  private edit(scheme: ProxyScheme | null): void {
    this.editing = scheme === null ? '' : scheme.id;
    this.name = scheme === null ? '' : scheme.name;
    this.host = scheme === null ? '' : scheme.host;
    this.port = scheme === null ? '' : `${scheme.port}`;
    this.error = '';
    this.sheet.show('edit');
  }

  private save(): void {
    const port: number = Number(this.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
      this.error = '端口要在 1 到 65535 之间';
      return;
    }
    const host: string = this.host.trim();
    const reason: string = proxy.save({
      id: this.editing,
      name: this.name.trim().length > 0 ? this.name.trim() : `${host}:${port}`,
      host: host,
      port: port
    });
    if (reason.length > 0) {
      this.error = reason;
    } else {
      this.report = null;
      this.sheet.hide();
    }
  }

  private remove(scheme: ProxyScheme): void {
    confirmAction(this.getUIContext(), {
      title: '删除代理方案？',
      message: `会删除「${scheme.name}」。正在使用时会改为直连。`,
      actionLabel: '删除',
      danger: true
    }, () => {
      proxy.remove(scheme.id);
      this.report = null;
    });
  }

  private async test(scheme: ProxyScheme | null): Promise<void> {
    if (this.store.testingId.length > 0) {
      return;
    }
    const target: string = scheme === null ? DIRECT : scheme.id;
    this.report = null;
    try {
      const result: ProxyTest = await proxy.test(scheme);
      this.report = {
        target: target,
        ok: result.ok,
        text: result.ok ? `连接正常 · ${result.elapsedMs} 毫秒` :
          (result.message.length > 0 ? result.message : '连接失败')
      };
    } catch (e) {
      this.report = { target: target, ok: false, text: errorText(e, '连接失败') };
    }
  }

  private reportOf(target: string): string {
    return this.report !== null && this.report.target === target ? this.report.text : '';
  }

  private reportInk(): ResourceColor {
    return this.report !== null && this.report.ok ? COLOR_FEEDBACK : COLOR_DANGER;
  }

  @Builder
  schemeCard(scheme: ProxyScheme) {
    Column() {
      Row({ space: 12 }) {
        Image(this.store.selectedId === scheme.id ? $r('app.media.ic_check_circle') : $r('app.media.ic_circle'))
          .width(22)
          .height(22)
          .fillColor(this.store.selectedId === scheme.id ? COLOR_ACCENT_INK : COLOR_BORDER_STRONG)
        Column({ space: 2 }) {
          Text(scheme.name)
            .fontSize(FONT_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.reportOf(scheme.id).length > 0 ? this.reportOf(scheme.id) : `${scheme.host}:${scheme.port}`)
            .fontSize(FONT_SMALL)
            .lineHeight(17)
            .fontColor(this.reportOf(scheme.id).length > 0 ? this.reportInk() : COLOR_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .constraintSize({ minHeight: 60 })
      .padding({ left: 16, right: 16, top: 10 })
      .clickEffect(PRESS_CARD)
      .accessibilityGroup(true)
      .accessibilityText(`${scheme.name}${this.store.selectedId === scheme.id ? '，已选中' : ''}`)
      .onClick(() => {
        proxy.select(scheme.id);
      })

      Row() {
        Blank()
        TextAction({
          label: this.store.testingId === scheme.id ? '测试中' : '测试',
          usable: this.store.testingId.length === 0,
          onTap: () => {
            this.test(scheme);
          }
        })
        TextAction({
          label: '编辑',
          ink: COLOR_INK,
          onTap: () => {
            this.edit(scheme);
          }
        })
        TextAction({
          label: '删除',
          ink: COLOR_DANGER,
          onTap: () => {
            this.remove(scheme);
          }
        })
      }
      .width('100%')
      .padding({ right: 4 })
    }
    .width('100%')
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
  }

  @Builder
  sheetContent() {
    SheetBody({ title: this.editing.length === 0 ? '添加代理' : '编辑代理' }) {
      Column({ space: 14 }) {
        FormField({
          label: '名称',
          value: this.name,
          placeholder: '可以不填',
          limit: 40,
          enterKey: EnterKeyType.Next,
          onInput: (value: string) => {
            this.name = value;
          }
        })
        FormField({
          label: '服务器',
          value: this.host,
          placeholder: '例如 192.168.1.2',
          limit: 200,
          kind: InputType.URL,
          enterKey: EnterKeyType.Next,
          onInput: (value: string) => {
            this.host = value;
            this.error = '';
          }
        })
        FormField({
          label: '端口',
          value: this.port,
          placeholder: '例如 7890',
          limit: 5,
          kind: InputType.Number,
          error: this.error,
          onInput: (value: string) => {
            this.port = value;
            this.error = '';
          },
          onDone: () => {
            this.save();
          }
        })
        PrimaryButton({
          label: '保存',
          usable: this.host.trim().length > 0 && this.port.length > 0,
          onTap: () => {
            this.save();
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
        SubHeader({ title: '代理' }) {
          ToolButton({
            icon: $r('app.media.ic_add'),
            label: '添加代理',
            onTap: () => {
              this.edit(null);
            }
          })
        }
        Scroll() {
          Column({ space: 12 }) {
            SettingsGroup({}) {
              SwitchRow({
                icon: $r('app.media.ic_globe'),
                label: '使用 HTTP 代理',
                note: this.store.schemes.length === 0 ? '请先添加一个代理' : '列表、封面、预加载和下载都会走代理',
                checked: this.store.enabled,
                usable: this.store.schemes.length > 0,
                onToggle: (next: boolean) => {
                  proxy.setEnabled(next);
                }
              })
              Row() {
                Text(this.reportOf(DIRECT).length > 0 ? this.reportOf(DIRECT) : '不用代理时能否连上数据源')
                  .fontSize(FONT_SMALL)
                  .lineHeight(17)
                  .fontColor(this.reportOf(DIRECT).length > 0 ? this.reportInk() : COLOR_MUTED)
                  .layoutWeight(1)
                TextAction({
                  label: this.store.testingId === DIRECT ? '测试中' : '测试直连',
                  usable: this.store.testingId.length === 0,
                  onTap: () => {
                    this.test(null);
                  }
                })
              }
              .width('100%')
              .padding({ left: 20, right: 6 })
            }
            ForEach(this.store.schemes, (scheme: ProxyScheme, index: number) => {
              Column() {
                this.schemeCard(scheme)
              }
              .width('100%')
              .transition(staggerRise(index))
            }, (scheme: ProxyScheme) => `${scheme.id}:${scheme.name}:${scheme.host}:${scheme.port}`)
            if (this.store.enabled) {
              Column() {
                NoteText({
                  text: nasServer.paired ? '系统播放器不支持应用内代理，所以开启后在线视频会由 NAS 中转播放。' :
                    '系统播放器不支持应用内代理。没有连接 NAS 时，在线视频会先缓存再播放，开始得会慢一些。'
                })
              }
              .transition(RISE)
            }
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
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
