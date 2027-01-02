/**
 * 数据源插件的导入、预览、安装与更新。应用不内置任何站点。
 */
import { picker } from '@kit.CoreFileKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';
import { SerialQueue } from '../common/Async';
import { JsonObject, objectList, parseObject, readFlag, readText } from '../common/Json';
import { isLanHost, parseUrl, UrlParts } from '../common/Url';
import { copyUriTo, cacheDir, dataDir, fileSize, readTextOrNull, removeFile, writeTextAtomic } from '../data/Files';
import { httpFetch, httpOptions, HttpOptions, HttpReply, replyText } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import { MAX_PLUGIN_CHARS, parsePlugin } from '../plugin/PluginReader';
import { ParseResult, pluginHosts, PluginSpec, pluginWarnings } from '../plugin/PluginSpec';

export enum PluginOrigin {
  FILE = 'file',
  URL = 'url',
  PASTE = 'paste'
}

export interface InstalledPlugin {
  spec: PluginSpec;
  raw: string;
  origin: PluginOrigin;
  /** origin 为 URL 时的地址 */
  originUrl: string;
  /** 停用后不出现在数据源列表里，但仍保留 */
  enabled: boolean;
}

/** 安装前给用户确认的内容 */
export interface PluginPreview {
  plugin: InstalledPlugin;
  /** 会访问的全部域名，必须完整展示 */
  hosts: string[];
  /** 需要提醒用户的问题，例如使用明文 HTTP */
  warnings: string[];
  /** 已安装的同 ID 插件版本；没有则为空字符串 */
  installedVersion: string;
}

const MAX_PLUGINS: number = 30;

@ObservedV2
export class Plugins {
  @Trace installed: InstalledPlugin[] = [];
  @Trace loaded: boolean = false;
  private readonly queue: SerialQueue = new SerialQueue();
  private readonly listeners: (() => void)[] = [];

  async load(): Promise<void> {
    let text: string | null = await readTextOrNull(this.path());
    if (text === null) {
      // 0.1 版把插件存在偏好里，首次升级时搬过来。
      text = new PrefStore('arkxtok_plugins').text('plugins_v1', '');
      text = text.length > 0 ? `{"plugins":${text}}` : null;
    }
    const root: JsonObject | null = text === null ? null : parseObject(text);
    const list: InstalledPlugin[] = [];
    for (const item of objectList(root === null ? null : root['plugins'])) {
      const raw: string = readText(item, 'raw', MAX_PLUGIN_CHARS);
      const parsed: ParseResult = parsePlugin(raw);
      const spec: PluginSpec | null = parsed.plugin;
      if (spec !== null && !list.some((known: InstalledPlugin): boolean => known.spec.id === spec.id)) {
        const origin: string = readText(item, 'origin', 10) || readText(item, 'sourceKind', 10);
        list.push({
          spec: spec,
          raw: raw,
          origin: origin === 'url' ? PluginOrigin.URL : origin === 'file' ? PluginOrigin.FILE : PluginOrigin.PASTE,
          originUrl: readText(item, 'originUrl') || readText(item, 'sourceUrl'),
          enabled: readFlag(item, 'enabled', true)
        });
      }
    }
    this.installed = list;
    this.loaded = true;
    this.changed();
  }

  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  /** 正在使用的插件；已停用的返回 null */
  find(id: string): PluginSpec | null {
    const found: InstalledPlugin | undefined =
      this.installed.find((item: InstalledPlugin): boolean => item.spec.id === id && item.enabled);
    return found === undefined ? null : found.spec;
  }

  /** 内容不合法时抛 AppError，message 说明具体字段 */
  previewText(raw: string): PluginPreview {
    return this.preview(raw, PluginOrigin.PASTE, '');
  }

  async previewUrl(url: string): Promise<PluginPreview> {
    const address: string = url.trim();
    return this.preview(await this.download(address), PluginOrigin.URL, address);
  }

  /** 打开系统文件选择器；用户取消返回 null */
  async previewFile(): Promise<PluginPreview | null> {
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.json'];
    const uris: string[] = await new picker.DocumentViewPicker(appContext()).select(options);
    if (uris.length === 0) {
      return null;
    }
    const path: string = `${cacheDir('import')}/plugin.json`;
    try {
      await copyUriTo(uris[0], path);
      if (fileSize(path) > MAX_PLUGIN_CHARS) {
        throw new AppError(ErrorKind.FORMAT, '插件文件过大');
      }
      return this.preview(await readTextOrNull(path) ?? '', PluginOrigin.FILE, '');
    } catch (e) {
      throw e instanceof AppError ? e : new AppError(ErrorKind.STORAGE, '无法读取所选文件');
    } finally {
      await removeFile(path);
    }
  }

  /** 写盘成功后才生效，失败抛 AppError */
  async install(preview: PluginPreview): Promise<void> {
    const plugin: InstalledPlugin = preview.plugin;
    await this.save((list: InstalledPlugin[]): InstalledPlugin[] => {
      const index: number = list.findIndex((item: InstalledPlugin): boolean => item.spec.id === plugin.spec.id);
      if (index < 0) {
        if (list.length >= MAX_PLUGINS) {
          throw new AppError(ErrorKind.STORAGE, `最多安装 ${MAX_PLUGINS} 个插件`);
        }
        return list.concat([plugin]);
      }
      const next: InstalledPlugin[] = list.slice();
      next[index] = withEnabled(plugin, list[index].enabled);
      return next;
    });
  }

  async setEnabled(id: string, value: boolean): Promise<void> {
    await this.save((list: InstalledPlugin[]): InstalledPlugin[] => list.map((item: InstalledPlugin): InstalledPlugin =>
      item.spec.id === id ? withEnabled(item, value) : item));
  }

  async remove(id: string): Promise<void> {
    await this.save((list: InstalledPlugin[]): InstalledPlugin[] =>
      list.filter((item: InstalledPlugin): boolean => item.spec.id !== id));
  }

  /** 仅 URL 导入的插件可以检查更新；没有新版本返回 null */
  async checkUpdate(id: string): Promise<PluginPreview | null> {
    const current: InstalledPlugin | undefined =
      this.installed.find((item: InstalledPlugin): boolean => item.spec.id === id);
    if (current === undefined || current.originUrl.length === 0) {
      throw new AppError(ErrorKind.UNSUPPORTED, '只有通过链接导入的插件可以检查更新');
    }
    const preview: PluginPreview = await this.previewUrl(current.originUrl);
    if (preview.plugin.spec.id !== id) {
      throw new AppError(ErrorKind.FORMAT, '链接里的插件已经换成了另一个，未更新');
    }
    return preview.plugin.raw.trim() === current.raw.trim() ? null : preview;
  }

  private preview(raw: string, origin: PluginOrigin, originUrl: string): PluginPreview {
    const parsed: ParseResult = parsePlugin(raw);
    if (parsed.plugin === null) {
      throw new AppError(ErrorKind.FORMAT, parsed.error);
    }
    const spec: PluginSpec = parsed.plugin;
    const existing: InstalledPlugin | undefined =
      this.installed.find((item: InstalledPlugin): boolean => item.spec.id === spec.id);
    return {
      plugin: { spec: spec, raw: raw, origin: origin, originUrl: originUrl, enabled: true },
      hosts: pluginHosts(spec),
      warnings: pluginWarnings(spec),
      installedVersion: existing === undefined ? '' : existing.spec.version
    };
  }

  private async download(address: string): Promise<string> {
    const target: UrlParts | null = parseUrl(address);
    if (target === null || target.hasUser) {
      throw new AppError(ErrorKind.FORMAT, '请输入完整的 http(s) 链接');
    }
    const local: boolean = isLanHost(target.host);
    if (target.scheme === 'http' && !local) {
      throw new AppError(ErrorKind.FORMAT, '外网链接必须使用 https，防止插件在传输中被篡改');
    }
    const options: HttpOptions = httpOptions((url: string): boolean => {
      const hop: UrlParts | null = parseUrl(url);
      // 外网链接不能跳转到局域网，反过来也不行。
      return hop !== null && !hop.hasUser && isLanHost(hop.host) === local && (local || hop.scheme === 'https');
    });
    options.maxRedirects = 3;
    options.maxBytes = MAX_PLUGIN_CHARS;
    options.direct = local;
    const reply: HttpReply = await httpFetch(address, options);
    if (reply.status !== 200) {
      throw new AppError(ErrorKind.NETWORK, `下载插件失败（HTTP ${reply.status}）`, true, reply.status);
    }
    return replyText(reply);
  }

  private async save(change: (list: InstalledPlugin[]) => InstalledPlugin[]): Promise<void> {
    await this.queue.run(async (): Promise<void> => {
      const next: InstalledPlugin[] = change(this.installed);
      const list: Object[] = next.map((item: InstalledPlugin): Object => {
        const out: Record<string, Object> = {
          'raw': item.raw,
          'origin': item.origin as string,
          'originUrl': item.originUrl,
          'enabled': item.enabled
        };
        return out;
      });
      const root: Record<string, Object> = { 'version': 2, 'plugins': list };
      try {
        await writeTextAtomic(this.path(), JSON.stringify(root));
      } catch (e) {
        throw new AppError(ErrorKind.STORAGE, '插件保存失败，请检查手机存储空间');
      }
      this.installed = next;
    });
    this.changed();
  }

  private changed(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }

  private path(): string {
    return `${dataDir('state')}/plugins.json`;
  }
}

function withEnabled(item: InstalledPlugin, enabled: boolean): InstalledPlugin {
  return { spec: item.spec, raw: item.raw, origin: item.origin, originUrl: item.originUrl, enabled: enabled };
}

export const plugins: Plugins = new Plugins();