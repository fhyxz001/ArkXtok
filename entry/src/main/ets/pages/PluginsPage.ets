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
  previewPanel() {
    if (this.pendingSpec !== null) {
      Column({ space: 8 }) {
        Text('导入预览')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_MUTED)
        Text(`${this.pendingSpec.name}  v${this.pendingSpec.version}`)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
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
        Text(`请求域名：${pluginHost(this.pendingSpec.request.url)}`)
          .fontSize(13)
          .fontColor(COLOR_CYAN)
        if (!pluginIsHttps(this.pendingSpec)) {
          Text('⚠ 该插件使用 http 明文请求，确认来源可信再启用')
            .fontSize(13)
            .fontColor(COLOR_HEART)
        }
        if (this.pendingSpec.channels.length > 0) {
          Text(`频道：${this.pendingSpec.channels.map((c: PluginOption) => c.label).join(' / ')}`)
            .fontSize(13)
            .fontColor(COLOR_MUTED)
        }
        if (this.existingVersion(this.pendingSpec.id).length > 0) {
          Text(`已装有同 id 插件（v${this.existingVersion(this.pendingSpec.id)}），导入将覆盖更新`)
            .fontSize(13)
            .fontColor(COLOR_CYAN)
        }
        Row({ space: 12 }) {
          Button('确认导入并启用')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_HEART)
            .fontColor('#000000')
            .borderRadius(20)
            .padding({ top: 10, bottom: 10 })
            .layoutWeight(1)
            .onClick(() => {
              this.confirmImport();
            })
          Button('取消')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_FILL)
            .fontColor(COLOR_WHITE)
            .borderRadius(20)
            .padding({ top: 10, bottom: 10 })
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
      Row() {
        Text(installed.spec.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
          .layoutWeight(1)
        if (installed.spec.id === this.activeId) {
          Text('已启用')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor('#000000')
            .backgroundColor(COLOR_HEART)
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
      Row({ space: 12 }) {
        if (installed.spec.id !== this.activeId) {
          Button('启用')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_HEART)
            .fontColor('#000000')
            .borderRadius(18)
            .padding({ left: 22, right: 22, top: 8, bottom: 8 })
            .onClick(() => {
              this.onActivate(installed.spec.id);
            })
        }
        Button('删除')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(COLOR_FILL)
          .fontColor(COLOR_HEART)
          .borderRadius(18)
          .padding({ left: 22, right: 22, top: 8, bottom: 8 })
          .onClick(() => {
            this.onRemove(installed.spec.id);
          })
      }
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
        Text('数据源插件')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_WHITE)
          .width('100%')
          .margin({ top: 8 })
        Text('ArkXtok 不内置数据源。导入一个 JSON 插件后，首页和发现页会按插件声明的频道刷视频。')
          .fontSize(14)
          .lineHeight(21)
          .fontColor(COLOR_MUTED)
          .width('100%')

        this.previewPanel()

        Row({ space: 6 }) {
          Button('文件导入')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(COLOR_HEART)
            .fontColor('#000000')
            .borderRadius(10)
            .padding({ top: 11, bottom: 11 })
            .layoutWeight(1)
            .enabled(!this.busy)
            .onClick(() => {
              this.importFromFile();
            })
          Button('URL 导入')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(this.importMode === 'url' ? COLOR_WHITE : COLOR_FILL)
            .fontColor(this.importMode === 'url' ? '#000000' : COLOR_MUTED)
            .borderRadius(10)
            .padding({ top: 11, bottom: 11 })
            .layoutWeight(1)
            .onClick(() => {
              this.importMode = this.importMode === 'url' ? '' : 'url';
            })
          Button('粘贴导入')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(this.importMode === 'paste' ? COLOR_WHITE : COLOR_FILL)
            .fontColor(this.importMode === 'paste' ? '#000000' : COLOR_MUTED)
            .borderRadius(10)
            .padding({ top: 11, bottom: 11 })
            .layoutWeight(1)
            .onClick(() => {
              this.importMode = this.importMode === 'paste' ? '' : 'paste';
            })
        }
        .width('100%')
        .padding(6)
        .backgroundColor(COLOR_CARD)
        .borderRadius(14)

        if (this.importMode === 'url') {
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
            Button(this.busy ? '下载中…' : '下载并预览')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(COLOR_HEART)
              .fontColor('#000000')
              .borderRadius(20)
              .padding({ top: 11, bottom: 11 })
              .width('100%')
              .enabled(!this.busy)
              .onClick(() => {
                this.importFromUrl();
              })
          }
          .width('100%')
        }

        if (this.importMode === 'paste') {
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
            Button('校验并预览')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(COLOR_HEART)
              .fontColor('#000000')
              .borderRadius(20)
              .padding({ top: 11, bottom: 11 })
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

        if (this.plugins.length === 0) {
          Column({ space: 14 }) {
            Text('▦')
              .fontSize(30)
              .fontColor(COLOR_MUTED)
              .width(76)
              .height(76)
              .textAlign(TextAlign.Center)
              .backgroundColor('#17FFFFFF')
              .borderRadius(38)
              .lineHeight(76)
            Text('还没有安装任何插件')
              .fontSize(14)
              .fontColor(COLOR_MUTED)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ top: 36, bottom: 36 })
        } else {
          Text('已安装')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_MUTED)
            .width('100%')
            .margin({ top: 6 })
          ForEach(this.plugins, (installed: InstalledPlugin) => {
            this.pluginCard(installed)
          }, (installed: InstalledPlugin) => installed.spec.id)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
    .scrollBar(BarState.Off)
  }
}
