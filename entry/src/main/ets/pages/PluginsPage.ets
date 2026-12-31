import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { fetchText } from '../plugin/PluginEngine';
import { parsePlugin, pluginHost, pluginIsHttps, PluginOption, PluginSpec } from '../plugin/PluginSpec';
import { InstalledPlugin } from '../plugin/PluginStore';
import {
  COLOR_BG,
  COLOR_BORDER,
  COLOR_CARD,
  COLOR_CYAN,
  COLOR_FILL,
  COLOR_HEART,
  COLOR_MUTED,
  COLOR_WHITE
} from '../components/Theme';

const MAX_PLUGIN_BYTES: number = 1024 * 1024;

/**
 * 插件页：已装列表 + 三种导入（文件 / URL / 粘贴）+ 导入预览确认。
 * 导入先校验并预览，用户确认后才交给上层启用。
 */
@Component
export struct PluginsPage {
  @Prop plugins: InstalledPlugin[] = [];
  @Prop activeId: string = '';
  onConfirmImport: (installed: InstalledPlugin) => void = (_installed: InstalledPlugin) => {
  };
  onActivate: (id: string) => void = (_id: string) => {
  };
  onRemove: (id: string) => void = (_id: string) => {
  };

  @State private importMode: string = '';
  @State private urlInput: string = '';
  @State private pasteInput: string = '';
  @State private errorText: string = '';
  @State private busy: boolean = false;
  @State private pendingSpec: PluginSpec | null = null;
  @State private pendingRaw: string = '';
  @State private pendingKind: string = '';
  @State private pendingUrl: string = '';

  private beginPreview(raw: string, kind: string, sourceUrl: string): void {
    const parsed = parsePlugin(raw);
    if (!parsed.ok || parsed.plugin === null) {
      this.errorText = `插件校验失败：${parsed.error}`;
      return;
    }
    this.errorText = '';
    this.pendingSpec = parsed.plugin;
    this.pendingRaw = raw;
    this.pendingKind = kind;
    this.pendingUrl = sourceUrl;
  }

  private confirmImport(): void {
    if (this.pendingSpec === null) {
      return;
    }
    const installed: InstalledPlugin = {
      spec: this.pendingSpec,
      raw: this.pendingRaw,
      sourceKind: this.pendingKind,
      sourceUrl: this.pendingUrl
    };
    this.pendingSpec = null;
    this.pendingRaw = '';
    this.importMode = '';
    this.urlInput = '';
    this.pasteInput = '';
    this.onConfirmImport(installed);
  }

  private async importFromFile(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['JSON (.json)|.json', '全部文件|*'];
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      const raw: string = this.readTextFile(uris[0]);
      this.beginPreview(raw, 'file', '');
    } catch (e) {
      this.errorText = '读取文件失败，请换一个文件重试';
    } finally {
      this.busy = false;
    }
  }

  private readTextFile(uri: string): string {
    const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat: fileIo.Stat = fileIo.statSync(file.fd);
      if (stat.size > MAX_PLUGIN_BYTES) {
        throw new Error('文件过大');
      }
      const chunks: Uint8Array[] = [];
      let offset: number = 0;
      while (offset < stat.size) {
        const buffer: ArrayBuffer = new ArrayBuffer(65536);
        const readLen: number = fileIo.readSync(file.fd, buffer, { offset: offset });
        if (readLen <= 0) {
          break;
        }
        chunks.push(new Uint8Array(buffer, 0, readLen));
        offset += readLen;
      }
      const merged: Uint8Array = new Uint8Array(offset);
      let pos: number = 0;
      for (let i = 0; i < chunks.length; i++) {
        merged.set(chunks[i], pos);
        pos += chunks[i].length;
      }
      return util.TextDecoder.create('utf-8').decodeToString(merged);
    } finally {
      fileIo.closeSync(file);
    }
  }

  private async importFromUrl(): Promise<void> {
    const url: string = this.urlInput.trim();
    if (!url.startsWith('https://') && !url.startsWith('http://')) {
      this.errorText = '请输入 http(s) 开头的插件直链';
      return;
    }
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const headers: Record<string, string> = {};
      headers['Accept'] = 'application/json';
      const raw: string = await fetchText(url, headers);
      if (raw.length > MAX_PLUGIN_BYTES) {
        this.errorText = '插件文件过大';
        return;
      }
      this.beginPreview(raw, 'url', url);
    } catch (e) {
      this.errorText = '下载插件失败，请检查链接和网络';
    } finally {
      this.busy = false;
    }
  }

  private existingVersion(id: string): string {
    for (let i = 0; i < this.plugins.length; i++) {
      if (this.plugins[i].spec.id === id) {
        return this.plugins[i].spec.version;
      }
    }
    return '';
  }

  @Builder
  importChoice(icon: Resource, label: string, mode: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 8 }) {
        Image(icon).width(25).height(25)
        Text(label)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
      }
    }
    .height(86)
    .layoutWeight(1)
    .borderRadius(12)
    .backgroundColor(this.importMode === mode ? '#401B27' : COLOR_CARD)
    .border({ width: 1, color: this.importMode === mode ? COLOR_HEART : COLOR_BORDER })
    .enabled(!this.busy)
    .accessibilityText(label)
    .onClick(() => {
      this.errorText = '';
      if (mode === 'file') {
        this.importMode = '';
        this.importFromFile();
      } else {
        this.importMode = this.importMode === mode ? '' : mode;
      }
    })
  }

  private askRemove(installed: InstalledPlugin): void {
    this.getUIContext().showAlertDialog({
      title: '删除插件？',
      message: `将从本机移除「${installed.spec.name}」。如需再次使用，请重新导入。`,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: COLOR_HEART,
        action: () => {
          this.onRemove(installed.spec.id);
        }
      }
    });
  }

  @Builder
  previewPanel() {
    if (this.pendingSpec !== null) {
      Column({ space: 8 }) {
        Text('确认插件信息')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_MUTED)
        Text(`${this.pendingSpec.name}  v${this.pendingSpec.version}`)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
        if (this.pendingSpec.author.length > 0) {
          Text(`作者：${this.pendingSpec.author}`)
            .fontSize(13)
            .fontColor(COLOR_MUTED)
        }
        if (this.pendingSpec.description.length > 0) {
          Text(this.pendingSpec.description)
            .fontSize(13)
            .fontColor(COLOR_MUTED)
        }
        Text(`请求域名  ${pluginHost(this.pendingSpec.request.url)}`)
          .fontSize(14)
          .fontColor(COLOR_CYAN)
          .width('100%')
          .padding(12)
          .backgroundColor('#102D2E')
          .borderRadius(8)
        if (!pluginIsHttps(this.pendingSpec)) {
          Text('此插件使用 HTTP 明文请求，请确认来源可信后再启用。')
            .fontSize(13)
            .fontColor('#FF899E')
        }
        if (this.pendingSpec.channels.length > 0) {
          Text(`频道：${this.pendingSpec.channels.map((c: PluginOption) => c.label).join(' / ')}`)
            .fontSize(13)
            .fontColor(COLOR_MUTED)
        }
        if (this.existingVersion(this.pendingSpec.id).length > 0) {
          Text(`将覆盖已安装的版本 v${this.existingVersion(this.pendingSpec.id)}`)
            .fontSize(13)
            .fontColor('#FFD296')
        }
        Row({ space: 12 }) {
          Button('导入并启用', { type: ButtonType.Normal })
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_HEART)
            .fontColor(COLOR_WHITE)
            .borderRadius(8)
            .height(44)
            .layoutWeight(2)
            .onClick(() => {
              this.confirmImport();
            })
          Button('取消', { type: ButtonType.Normal })
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_FILL)
            .fontColor(COLOR_WHITE)
            .borderRadius(8)
            .height(44)
            .layoutWeight(1)
            .onClick(() => {
              this.pendingSpec = null;
              this.pendingRaw = '';
            })
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(16)
      .backgroundColor(COLOR_CARD)
      .borderRadius(14)
    }
  }

  @Builder
  pluginCard(installed: InstalledPlugin) {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Text(installed.spec.name.substring(0, 1).toUpperCase())
          .width(38)
          .height(38)
          .borderRadius(19)
          .backgroundColor(installed.spec.id === this.activeId ? '#163638' : COLOR_FILL)
          .fontColor(installed.spec.id === this.activeId ? COLOR_CYAN : COLOR_WHITE)
          .fontWeight(FontWeight.Bold)
          .fontSize(18)
          .textAlign(TextAlign.Center)
        Text(installed.spec.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (installed.spec.id === this.activeId) {
          Text('使用中')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_CYAN)
            .backgroundColor('#163638')
            .borderRadius(6)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        }
      }
      .width('100%')
      Text(`v${installed.spec.version} · ${pluginHost(installed.spec.request.url)}` +
        (installed.spec.author.length > 0 ? ` · ${installed.spec.author}` : ''))
        .fontSize(12)
        .fontColor(COLOR_MUTED)
      if (installed.spec.description.length > 0) {
        Text(installed.spec.description)
          .fontSize(13)
          .fontColor(COLOR_MUTED)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        Blank()
        Button('删除', { type: ButtonType.Normal })
          .fontSize(14)
          .backgroundColor(COLOR_CARD)
          .fontColor(COLOR_MUTED)
          .height(42)
          .accessibilityText(`删除${installed.spec.name}`)
          .onClick(() => {
            this.askRemove(installed);
          })
        if (installed.spec.id !== this.activeId) {
          Button('切换使用', { type: ButtonType.Normal })
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_HEART)
            .fontColor(COLOR_WHITE)
            .borderRadius(8)
            .height(42)
            .onClick(() => {
              this.onActivate(installed.spec.id);
            })
        }
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .backgroundColor(COLOR_CARD)
    .borderRadius(14)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text('我的插件')
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .width('100%')
          .margin({ top: 8 })
        Text('导入可信的 JSON 插件，为首页和发现提供视频。')
          .fontSize(14)
          .lineHeight(21)
          .fontColor(COLOR_MUTED)
          .width('100%')

        if (this.pendingSpec !== null) {
          this.previewPanel()
        } else {
          Row({ space: 10 }) {
            this.importChoice($r('app.media.ic_import_file'), '本地文件', 'file')
            this.importChoice($r('app.media.ic_import_link'), '链接导入', 'url')
            this.importChoice($r('app.media.ic_import_paste'), '粘贴文本', 'paste')
          }
          .width('100%')
        }

        if (this.pendingSpec === null && this.importMode === 'url') {
          Column({ space: 10 }) {
            TextInput({ placeholder: '粘贴插件 JSON 直链', text: this.urlInput })
              .fontSize(14)
              .fontColor(COLOR_WHITE)
              .placeholderColor(COLOR_MUTED)
              .backgroundColor(COLOR_CARD)
              .border({ width: 1, color: COLOR_BORDER })
              .borderRadius(10)
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .onChange((value: string) => {
                this.urlInput = value;
              })
            Button(this.busy ? '下载中…' : '下载并预览', { type: ButtonType.Normal })
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(COLOR_HEART)
              .fontColor(COLOR_WHITE)
              .borderRadius(8)
              .height(44)
              .width('100%')
              .enabled(!this.busy)
              .onClick(() => {
                this.importFromUrl();
              })
          }
          .width('100%')
        }

        if (this.pendingSpec === null && this.importMode === 'paste') {
          Column({ space: 10 }) {
            TextArea({ placeholder: '粘贴插件 JSON 全文', text: this.pasteInput })
              .fontSize(13)
              .fontColor(COLOR_WHITE)
              .placeholderColor(COLOR_MUTED)
              .backgroundColor(COLOR_CARD)
              .border({ width: 1, color: COLOR_BORDER })
              .borderRadius(10)
              .padding(14)
              .height(180)
              .onChange((value: string) => {
                this.pasteInput = value;
              })
            Button('校验并预览', { type: ButtonType.Normal })
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(COLOR_HEART)
              .fontColor(COLOR_WHITE)
              .borderRadius(8)
              .height(44)
              .width('100%')
              .onClick(() => {
                this.beginPreview(this.pasteInput, 'paste', '');
              })
          }
          .width('100%')
        }

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(13)
            .lineHeight(19)
            .fontColor('#FFB3C1')
            .width('100%')
            .padding(12)
            .backgroundColor('#3A141D')
            .borderRadius(10)
        }

        if (this.pendingSpec === null) {
          Text(`已安装  ${this.plugins.length}`)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_WHITE)
            .width('100%')
            .margin({ top: 14 })
          if (this.plugins.length === 0) {
            Text('暂无插件，选择上方任一方式导入')
              .fontSize(14)
              .fontColor(COLOR_MUTED)
              .textAlign(TextAlign.Center)
              .padding({ top: 46, bottom: 46 })
              .width('100%')
              .backgroundColor(COLOR_CARD)
              .borderRadius(12)
          } else {
            ForEach(this.plugins, (installed: InstalledPlugin) => {
              this.pluginCard(installed)
            }, (installed: InstalledPlugin) => installed.spec.id)
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .backgroundColor(COLOR_BG)
    .scrollBar(BarState.Off)
  }
}
