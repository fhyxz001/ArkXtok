import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { SourceInfo, SourceKind } from '../../model/Feed';
import { PluginChannel, pluginHosts } from '../../plugin/PluginSpec';
import { nasServer } from '../../service/NasServer';
import { InstalledPlugin, PluginOrigin, PluginPreview, plugins, Plugins } from '../../service/Plugins';
import { Sources, sources } from '../../service/Sources';
import { systemBridge } from '../../service/SystemBridge';
import { scanText } from '../../components/nas/ScanCode';
import { Haptics } from '../../components/motion/Haptics';
import { DUR_NORMAL, EASE_OUT, PRESS_CARD, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_ACCENT_INK,
  COLOR_ACCENT_TINT,
  COLOR_BG,
  COLOR_BORDER,
  COLOR_CARD,
  COLOR_DANGER,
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
  RADIUS_COVER
} from '../../components/Theme';
import { PrimaryButton, TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, NoteText } from '../../components/ui/Rows';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_IMPORT: string = 'import';
const SHEET_LINK: string = 'link';
const SHEET_TEXT: string = 'text';
const SHEET_PREVIEW: string = 'preview';
const SHEET_DETAIL: string = 'detail';

@Builder
export function PluginsBuilder() {
  PluginsPage()
}

/** 一个小标题加若干行文字 */
@ComponentV2
struct FactBlock {
  @Param title: string = '';
  @Param lines: string[] = [];

  build() {
    Column({ space: 6 }) {
      Text(this.title)
        .fontSize(FONT_SMALL)
        .fontColor(COLOR_MUTED)
      ForEach(this.lines, (line: string) => {
        Text(line)
          .fontSize(FONT_LABEL)
          .lineHeight(20)
          .fontColor(COLOR_INK)
          .wordBreak(WordBreak.BREAK_ALL)
      }, (line: string) => line)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

/** 插件会访问的域名与频道，安装前和详情里都要完整列出 */
@ComponentV2
struct PluginFacts {
  @Param @Require plugin: InstalledPlugin;
  @Param hosts: string[] = [];

  build() {
    Column({ space: 14 }) {
      if (this.plugin.spec.description.length > 0) {
        Text(this.plugin.spec.description)
          .fontSize(FONT_LABEL)
          .lineHeight(21)
          .fontColor(COLOR_INK)
          .width('100%')
      }
      if (this.hosts.length > 0) {
        FactBlock({ title: `会访问 ${this.hosts.length} 个域名`, lines: this.hosts })
      }
      FactBlock({
        title: '频道',
        lines: [this.plugin.spec.channels.map((item: PluginChannel): string => item.label).join('、')]
      })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
  }
}

@ComponentV2
struct PluginCard {
  @Param @Require plugin: InstalledPlugin;
  /** 正在检查更新的插件 ID */
  @Param checking: string = '';
  @Event onDetail: () => void = () => {
  };
  @Event onUpdate: () => void = () => {
  };
  @Event onRemove: () => void = () => {
  };

  /** 启停状态从服务里取，切换时只有开关和图标变化 */
  @Computed
  get active(): boolean {
    const found: InstalledPlugin | undefined =
      plugins.installed.find((item: InstalledPlugin): boolean => item.spec.id === this.plugin.spec.id);
    return found !== undefined && found.enabled;
  }

  private originText(): string {
    if (this.plugin.origin === PluginOrigin.URL) {
      return '来自链接，可以检查更新';
    }
    return this.plugin.origin === PluginOrigin.FILE ? '来自文件' : '来自文本';
  }

  private async toggle(): Promise<void> {
    Haptics.tick();
    try {
      await plugins.setEnabled(this.plugin.spec.id, !this.active);
    } catch (e) {
      notices.show(errorText(e, '操作失败，请重试'));
    }
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        Text(this.plugin.spec.name.substring(0, 1).toUpperCase())
          .width(44)
          .height(44)
          .borderRadius(RADIUS_COVER)
          .fontSize(FONT_TITLE)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.active ? COLOR_ACCENT_INK : COLOR_FAINT)
          .textAlign(TextAlign.Center)
          .maxFontScale(1.3)
          .backgroundColor(this.active ? COLOR_ACCENT_TINT : COLOR_FILL)
          .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
        Column({ space: 3 }) {
          Text(this.plugin.spec.name)
            .fontSize(FONT_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${this.plugin.spec.version} · ${this.active ? this.originText() : '已停用'}`)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_MUTED)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Toggle({ type: ToggleType.Switch, isOn: this.active })
          .selectedColor(COLOR_ACCENT)
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
      }
      .width('100%')
      .constraintSize({ minHeight: 72 })
      .padding({ left: 14, right: 12, top: 12, bottom: 12 })
      .clickEffect(PRESS_CARD)
      .accessibilityGroup(true)
      .accessibilityText(`${this.plugin.spec.name}，${this.active ? '已启用' : '已停用'}`)
      .onClick(() => {
        this.toggle();
      })

      Row() {
        TextAction({
          label: '详情',
          ink: COLOR_INK,
          onTap: () => {
            this.onDetail();
          }
        })
        if (this.plugin.origin === PluginOrigin.URL) {
          TextAction({
            label: this.checking === this.plugin.spec.id ? '检查中' : '检查更新',
            usable: this.checking.length === 0,
            onTap: () => {
              this.onUpdate();
            }
          })
        }
        Blank()
        TextAction({
          label: '删除',
          ink: COLOR_DANGER,
          onTap: () => {
            this.onRemove();
          }
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })
      .border({ width: { top: 0.5 }, color: COLOR_BORDER })
    }
    .width('100%')
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
  }
}

/** 数据源：NAS 提供的来源，以及用户导入的插件 */
@ComponentV2
struct PluginsPage {
  @Local private store: Plugins = plugins;
  @Local private directory: Sources = sources;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private preview: PluginPreview | null = null;
  @Local private detailId: string = '';
  @Local private link: string = '';
  @Local private raw: string = '';
  @Local private error: string = '';
  @Local private busy: boolean = false;
  @Local private checkingId: string = '';

  @Computed
  get nasSources(): SourceInfo[] {
    return this.directory.list.filter((item: SourceInfo): boolean => item.kind === SourceKind.NAS);
  }

  @Computed
  get detail(): InstalledPlugin | null {
    const found: InstalledPlugin | undefined =
      this.store.installed.find((item: InstalledPlugin): boolean => item.spec.id === this.detailId);
    return found === undefined ? null : found;
  }

  private show(preview: PluginPreview): void {
    this.preview = preview;
    this.error = '';
    this.sheet.show(SHEET_PREVIEW);
  }

  private async load(action: () => Promise<PluginPreview | null>): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const preview: PluginPreview | null = await action();
      if (preview !== null) {
        this.show(preview);
      }
    } catch (e) {
      this.error = errorText(e, '无法读取插件，请检查内容');
      if (this.sheet.kind !== SHEET_LINK && this.sheet.kind !== SHEET_TEXT || !this.sheet.open) {
        notices.show(this.error);
      }
    } finally {
      this.busy = false;
    }
  }

  private fromFile(): void {
    this.sheet.hide();
    this.load((): Promise<PluginPreview | null> => plugins.previewFile());
  }

  private fromLink(): void {
    const url: string = this.link.trim();
    if (!url.startsWith('https://') && !url.startsWith('http://')) {
      this.error = '请输入 https:// 开头的地址';
      return;
    }
    this.load((): Promise<PluginPreview | null> => plugins.previewUrl(url));
  }

  private fromText(): void {
    const text: string = this.raw;
    this.load(async (): Promise<PluginPreview | null> => plugins.previewText(text));
  }

  private async fromScan(): Promise<void> {
    this.sheet.hide();
    const text: string = await scanText(this.getUIContext().getHostContext());
    if (text.length === 0) {
      return;
    }
    if (text.startsWith('https://') || text.startsWith('http://')) {
      this.load((): Promise<PluginPreview | null> => plugins.previewUrl(text));
    } else {
      this.load(async (): Promise<PluginPreview | null> => plugins.previewText(text));
    }
  }

  private async install(): Promise<void> {
    if (this.preview === null || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const updated: boolean = this.preview.installedVersion.length > 0;
      const name: string = this.preview.plugin.spec.name;
      await plugins.install(this.preview);
      Haptics.pop();
      this.sheet.hide();
      this.link = '';
      this.raw = '';
      notices.show(updated ? `「${name}」已更新` : `「${name}」已安装，可以在发现页切换`);
    } catch (e) {
      this.error = errorText(e, '安装失败，请重试');
    } finally {
      this.busy = false;
    }
  }

  private async checkUpdate(id: string): Promise<void> {
    this.checkingId = id;
    try {
      const next: PluginPreview | null = await plugins.checkUpdate(id);
      if (next === null) {
        notices.show('已经是最新版本');
      } else {
        this.show(next);
      }
    } catch (e) {
      notices.show(errorText(e, '检查更新失败，请重试'));
    } finally {
      this.checkingId = '';
    }
  }

  private remove(plugin: InstalledPlugin): void {
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: `删除「${plugin.spec.name}」？`,
      message: '只删除这个数据源，喜欢、历史和下载的视频不受影响。',
      actionLabel: '删除',
      danger: true
    }, () => {
      plugins.remove(plugin.spec.id).then(() => {
        notices.show('已删除数据源');
      }).catch((e: Error) => {
        notices.show(errorText(e, '删除失败，请重试'));
      });
    });
  }

  @Builder
  sectionTitle(title: string) {
    Text(title)
      .fontSize(FONT_LABEL)
      .fontWeight(FontWeight.Medium)
      .fontColor(COLOR_MUTED)
      .width('100%')
      .padding({ left: 4, top: 10 })
  }

  @Builder
  nasCard() {
    Column() {
      if (!nasServer.paired) {
        ActionRow({
          icon: $r('app.media.ic_nas'),
          label: '连接 NAS 获取来源',
          note: '配对后直接使用 NAS 的全部来源，不用导入插件',
          arrow: true,
          onTap: () => {
            appNav.open(Routes.NAS_SETUP);
          }
        })
      } else if (this.nasSources.length > 0) {
        ForEach(this.nasSources, (source: SourceInfo) => {
          ActionRow({
            icon: $r('app.media.ic_cloud'),
            label: source.label,
            note: source.note,
            detail: '由 NAS 提供',
            inert: true
          })
        }, (source: SourceInfo) => `${source.key}:${source.label}:${source.note}`)
      } else {
        ActionRow({
          icon: $r('app.media.ic_cloud_off'),
          label: this.directory.loading ? '正在读取 NAS 来源' :
            (this.directory.error.length > 0 ? this.directory.error : 'NAS 没有提供来源'),
          busy: this.directory.loading,
          detail: '重试',
          onTap: () => {
            sources.refresh().catch(() => {
              // 失败原因由 error 字段显示。
            });
          }
        })
      }
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clip(true)
  }

  @Builder
  emptyPlugins() {
    Column({ space: 10 }) {
      Image($r('app.media.ic_plugin'))
        .width(34)
        .height(34)
        .fillColor(COLOR_FAINT)
      Text('还没有导入插件')
        .fontSize(FONT_BODY)
        .fontColor(COLOR_INK)
      Text('插件是一份 JSON 说明，告诉应用怎么读取某个网站的公开列表，不会执行任何代码。')
        .fontSize(FONT_SMALL)
        .lineHeight(18)
        .fontColor(COLOR_MUTED)
        .textAlign(TextAlign.Center)
      PrimaryButton({
        label: '导入插件',
        wide: false,
        onTap: () => {
          this.sheet.show(SHEET_IMPORT);
        }
      })
    }
    .width('100%')
    .padding(24)
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
  }

  @Builder
  importSheet() {
    SheetBody({ title: '导入数据源插件' }) {
      ActionRow({
        icon: $r('app.media.ic_link'),
        label: '从链接导入',
        note: '以后可以检查更新',
        arrow: true,
        onTap: () => {
          this.error = '';
          this.sheet.show(SHEET_LINK);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_folder'),
        label: '从文件导入',
        note: '选择 .json 文件',
        arrow: true,
        onTap: () => {
          this.fromFile();
        }
      })
      ActionRow({
        icon: $r('app.media.ic_paste'),
        label: '粘贴文本',
        arrow: true,
        onTap: () => {
          this.error = '';
          this.sheet.show(SHEET_TEXT);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_scan'),
        label: '扫码导入',
        arrow: true,
        onTap: () => {
          this.fromScan();
        }
      })
    }
  }

  @Builder
  linkSheet() {
    SheetBody({ title: '从链接导入' }) {
      Column({ space: 16 }) {
        FormField({
          label: '插件地址',
          value: this.link,
          placeholder: 'https://',
          limit: 2000,
          kind: InputType.URL,
          enterKey: EnterKeyType.Go,
          error: this.error,
          onInput: (value: string) => {
            this.link = value;
            this.error = '';
          },
          onDone: () => {
            this.fromLink();
          }
        })
        PrimaryButton({
          label: '下一步',
          busy: this.busy,
          usable: this.link.trim().length > 0,
          onTap: () => {
            this.fromLink();
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    }
  }

  @Builder
  textSheet() {
    SheetBody({ title: '粘贴插件内容' }) {
      Column({ space: 12 }) {
        TextArea({ text: this.raw, placeholder: '把插件的 JSON 粘贴到这里' })
          .height(180)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_INK)
          .placeholderColor(COLOR_FAINT)
          .caretColor(COLOR_ACCENT)
          .backgroundColor(COLOR_CARD)
          .borderRadius(RADIUS_COVER)
          .border({ width: 1, color: this.error.length > 0 ? COLOR_DANGER : COLOR_BORDER })
          .accessibilityText('插件 JSON 内容')
          .onChange((value: string) => {
            if (value !== this.raw) {
              this.raw = value;
              this.error = '';
            }
          })
        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(FONT_SMALL)
            .lineHeight(18)
            .fontColor(COLOR_DANGER)
            .width('100%')
        }
        PrimaryButton({
          label: '下一步',
          busy: this.busy,
          usable: this.raw.trim().length > 0,
          onTap: () => {
            this.fromText();
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    }
  }

  private previewNote(preview: PluginPreview): string {
    const author: string = preview.plugin.spec.author.length > 0 ? ` · ${preview.plugin.spec.author}` : '';
    if (preview.installedVersion.length > 0) {
      return `${preview.installedVersion} → ${preview.plugin.spec.version}${author}`;
    }
    return `版本 ${preview.plugin.spec.version}${author}`;
  }

  @Builder
  previewSheet() {
    SheetBody({
      title: this.preview === null ? '' : this.preview.plugin.spec.name,
      note: this.preview === null ? '' : this.previewNote(this.preview)
    }) {
      Column({ space: 14 }) {
        if (this.preview !== null) {
          PluginFacts({ plugin: this.preview.plugin, hosts: this.preview.hosts })
          ForEach(this.preview.warnings, (warning: string) => {
            Row({ space: 10 }) {
              Image($r('app.media.ic_warning'))
                .width(18)
                .height(18)
                .fillColor(COLOR_DANGER)
              Text(warning)
                .fontSize(FONT_LABEL)
                .lineHeight(20)
                .fontColor(COLOR_DANGER)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (warning: string) => warning)
        }
        Text('只安装你信任的插件。它只能访问上面列出的域名。')
          .fontSize(FONT_SMALL)
          .lineHeight(18)
          .fontColor(COLOR_MUTED)
          .width('100%')
        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_DANGER)
            .width('100%')
        }
        PrimaryButton({
          label: this.preview !== null && this.preview.installedVersion.length > 0 ? '更新' : '安装',
          busy: this.busy,
          onTap: () => {
            this.install();
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
    }
  }

  private detailHosts(): string[] {
    return this.detail === null ? [] : pluginHosts(this.detail.spec);
  }

  @Builder
  detailSheet() {
    SheetBody({
      title: this.detail === null ? '' : this.detail.spec.name,
      note: this.detail === null ? '' : `版本 ${this.detail.spec.version}`
    }) {
      if (this.detail !== null) {
        Column() {
          PluginFacts({ plugin: this.detail, hosts: this.detailHosts() })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: 8 })
        if (this.detail.spec.homepage.length > 0) {
          ActionRow({
            icon: $r('app.media.ic_external'),
            label: '插件主页',
            onTap: () => {
              if (this.detail !== null) {
                systemBridge.openLink(this.detail.spec.homepage);
              }
            }
          })
        }
        ActionRow({
          icon: $r('app.media.ic_copy'),
          label: '复制插件内容',
          onTap: () => {
            if (this.detail !== null) {
              systemBridge.copy(this.detail.raw, '插件内容');
            }
          }
        })
      }
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_IMPORT) {
      this.importSheet()
    } else if (this.sheet.kind === SHEET_LINK) {
      this.linkSheet()
    } else if (this.sheet.kind === SHEET_TEXT) {
      this.textSheet()
    } else if (this.sheet.kind === SHEET_PREVIEW) {
      this.previewSheet()
    } else if (this.sheet.kind === SHEET_DETAIL) {
      this.detailSheet()
    }
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '数据源' }) {
          ToolButton({
            icon: $r('app.media.ic_add'),
            label: '导入插件',
            onTap: () => {
              this.sheet.show(SHEET_IMPORT);
            }
          })
        }
        Scroll() {
          Column({ space: 10 }) {
            this.sectionTitle('来自 NAS')
            this.nasCard()
            this.sectionTitle('插件')
            if (this.store.installed.length > 0) {
              ForEach(this.store.installed, (plugin: InstalledPlugin, index: number) => {
                Column() {
                  PluginCard({
                    plugin: plugin,
                    checking: this.checkingId,
                    onDetail: () => {
                      this.detailId = plugin.spec.id;
                      this.sheet.show(SHEET_DETAIL);
                    },
                    onUpdate: () => {
                      this.checkUpdate(plugin.spec.id);
                    },
                    onRemove: () => {
                      this.remove(plugin);
                    }
                  })
                }
                .width('100%')
                .transition(staggerRise(index))
              }, (plugin: InstalledPlugin) => `${plugin.spec.id}:${plugin.spec.version}`)
            } else if (this.store.loaded) {
              this.emptyPlugins()
            }
            NoteText({ text: '停用的来源不会出现在发现页和首页。' })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: appUi.bottomInset + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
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
