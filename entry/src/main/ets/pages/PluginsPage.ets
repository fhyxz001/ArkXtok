import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { fetchText } from '../plugin/PluginEngine';
import { parsePlugin, pluginHost, pluginIsHttps, PluginOption, PluginSpec } from '../plugin/PluginSpec';
import { InstalledPlugin } from '../plugin/PluginStore';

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
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
        Text(`${this.pendingSpec.name}  v${this.pendingSpec.version}`)
          .fontSize(15)
          .fontColor('#EEEEEE')
        if (this.pendingSpec.author.length > 0) {
          Text(`作者：${this.pendingSpec.author}`)
            .fontSize(13)
            .fontColor('#AAAAAA')
        }
        if (this.pendingSpec.description.length > 0) {
          Text(this.pendingSpec.description)
            .fontSize(13)
            .fontColor('#AAAAAA')
        }
        Text(`请求域名：${pluginHost(this.pendingSpec.request.url)}`)
          .fontSize(13)
          .fontColor('#FFCC66')
        if (!pluginIsHttps(this.pendingSpec)) {
          Text('⚠ 该插件使用 http 明文请求，确认来源可信再启用')
            .fontSize(13)
            .fontColor('#FF6666')
        }
        if (this.pendingSpec.channels.length > 0) {
          Text(`频道：${this.pendingSpec.channels.map((c: PluginOption) => c.label).join(' / ')}`)
            .fontSize(13)
            .fontColor('#AAAAAA')
        }
        if (this.existingVersion(this.pendingSpec.id).length > 0) {
          Text(`已装有同 id 插件（v${this.existingVersion(this.pendingSpec.id)}），导入将覆盖更新`)
            .fontSize(13)
            .fontColor('#FFCC66')
        }
        Row({ space: 12 }) {
          Button('确认导入并启用')
            .fontSize(15)
            .backgroundColor('#FE2C55')
            .fontColor('#FFFFFF')
            .borderRadius(20)
            .layoutWeight(1)
            .onClick(() => {
              this.confirmImport();
            })
          Button('取消')
            .fontSize(15)
            .backgroundColor('#333333')
            .fontColor('#FFFFFF')
            .borderRadius(20)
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
      .backgroundColor('#1E1E1E')
      .borderRadius(12)
    }
  }

  @Builder
  pluginCard(installed: InstalledPlugin) {
    Column({ space: 6 }) {
      Row() {
        Text(installed.spec.name)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .layoutWeight(1)
        if (installed.spec.id === this.activeId) {
          Text('已启用')
            .fontSize(12)
            .fontColor('#FFFFFF')
            .backgroundColor('#FE2C55')
            .borderRadius(10)
            .padding({ left: 10, right: 10, top: 3, bottom: 3 })
        }
      }
      .width('100%')
      Text(`v${installed.spec.version} · ${pluginHost(installed.spec.request.url)}` +
        (installed.spec.author.length > 0 ? ` · ${installed.spec.author}` : ''))
        .fontSize(13)
        .fontColor('#999999')
      if (installed.spec.description.length > 0) {
        Text(installed.spec.description)
          .fontSize(13)
          .fontColor('#AAAAAA')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 12 }) {
        if (installed.spec.id !== this.activeId) {
          Button('启用')
            .fontSize(14)
            .backgroundColor('#FE2C55')
            .fontColor('#FFFFFF')
            .borderRadius(16)
            .onClick(() => {
              this.onActivate(installed.spec.id);
            })
        }
        Button('删除')
          .fontSize(14)
          .backgroundColor('#333333')
          .fontColor('#FF8888')
          .borderRadius(16)
          .onClick(() => {
            this.onRemove(installed.spec.id);
          })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .backgroundColor('#1A1A1A')
    .borderRadius(12)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text('数据源插件')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .width('100%')
        Text('ArkXtok 不内置数据源。导入一个 JSON 插件后，首页和发现页会按插件声明的频道刷视频。')
          .fontSize(13)
          .fontColor('#999999')
          .width('100%')

        this.previewPanel()

        Row({ space: 10 }) {
          Button('文件导入')
            .fontSize(14)
            .backgroundColor('#FE2C55')
            .fontColor('#FFFFFF')
            .borderRadius(18)
            .layoutWeight(1)
            .enabled(!this.busy)
            .onClick(() => {
              this.importFromFile();
            })
          Button('URL 导入')
            .fontSize(14)
            .backgroundColor(this.importMode === 'url' ? '#FE2C55' : '#333333')
            .fontColor('#FFFFFF')
            .borderRadius(18)
            .layoutWeight(1)
            .onClick(() => {
              this.importMode = this.importMode === 'url' ? '' : 'url';
            })
          Button('粘贴导入')
            .fontSize(14)
            .backgroundColor(this.importMode === 'paste' ? '#FE2C55' : '#333333')
            .fontColor('#FFFFFF')
            .borderRadius(18)
            .layoutWeight(1)
            .onClick(() => {
              this.importMode = this.importMode === 'paste' ? '' : 'paste';
            })
        }
        .width('100%')

        if (this.importMode === 'url') {
          Column({ space: 10 }) {
            TextInput({ placeholder: '粘贴插件 JSON 直链', text: this.urlInput })
              .fontSize(14)
              .fontColor('#FFFFFF')
              .placeholderColor('#777777')
              .backgroundColor('#1A1A1A')
              .borderRadius(10)
              .onChange((value: string) => {
                this.urlInput = value;
              })
            Button(this.busy ? '下载中…' : '下载并预览')
              .fontSize(15)
              .backgroundColor('#FE2C55')
              .fontColor('#FFFFFF')
              .borderRadius(18)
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
              .fontColor('#FFFFFF')
              .placeholderColor('#777777')
              .backgroundColor('#1A1A1A')
              .borderRadius(10)
              .height(180)
              .onChange((value: string) => {
                this.pasteInput = value;
              })
            Button('校验并预览')
              .fontSize(15)
              .backgroundColor('#FE2C55')
              .fontColor('#FFFFFF')
              .borderRadius(18)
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
            .fontColor('#FF8888')
            .width('100%')
        }

        if (this.plugins.length === 0) {
          Text('还没有安装任何插件')
            .fontSize(15)
            .fontColor('#888888')
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 24, bottom: 24 })
        } else {
          ForEach(this.plugins, (installed: InstalledPlugin) => {
            this.pluginCard(installed)
          }, (installed: InstalledPlugin) => installed.spec.id)
        }
      }
      .width('100%')
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .scrollBar(BarState.Off)
  }
}
