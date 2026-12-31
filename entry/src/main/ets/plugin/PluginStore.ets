/**
 * 已装插件的本地存储：preferences 里存插件原文 + 来源 + 启用 id。
 * 插件 JSON 一般几 KB，preferences 足够。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { parsePlugin, PluginSpec } from './PluginSpec';

export interface InstalledPlugin {
  spec: PluginSpec;
  raw: string;
  /** file / url / paste */
  sourceKind: string;
  sourceUrl: string;
}

interface StoredEntry {
  raw: string;
  sourceKind: string;
  sourceUrl: string;
}

const STORE_NAME: string = 'arkxtok_plugins';
const KEY_PLUGINS: string = 'plugins_v1';
const KEY_ACTIVE: string = 'active_plugin_id';

export class PluginStore {
  private pref: preferences.Preferences | null = null;
  private plugins: InstalledPlugin[] = [];
  private activeId: string = '';

  init(context: common.Context): void {
    try {
      this.pref = preferences.getPreferencesSync(context, { name: STORE_NAME });
    } catch (e) {
      this.pref = null;
    }
    this.load();
  }

  private load(): void {
    this.plugins = [];
    this.activeId = '';
    if (this.pref === null) {
      return;
    }
    try {
      const rawList: string = this.pref.getSync(KEY_PLUGINS, '') as string;
      if (rawList.length > 0) {
        const entries: StoredEntry[] = JSON.parse(rawList) as StoredEntry[];
        for (let i = 0; i < entries.length; i++) {
          const parsed = parsePlugin(entries[i].raw);
          if (parsed.ok && parsed.plugin !== null) {
            this.plugins.push({
              spec: parsed.plugin,
              raw: entries[i].raw,
              sourceKind: entries[i].sourceKind || 'paste',
              sourceUrl: entries[i].sourceUrl || ''
            });
          }
        }
      }
      this.activeId = this.pref.getSync(KEY_ACTIVE, '') as string;
    } catch (e) {
      this.plugins = [];
      this.activeId = '';
    }
    if (this.activePlugin() === null && this.plugins.length > 0) {
      this.activeId = this.plugins[0].spec.id;
    }
  }

  private save(): void {
    if (this.pref === null) {
      return;
    }
    const entries: StoredEntry[] = [];
    for (let i = 0; i < this.plugins.length; i++) {
      entries.push({
        raw: this.plugins[i].raw,
        sourceKind: this.plugins[i].sourceKind,
        sourceUrl: this.plugins[i].sourceUrl
      });
    }
    try {
      this.pref.putSync(KEY_PLUGINS, JSON.stringify(entries));
      this.pref.putSync(KEY_ACTIVE, this.activeId);
      this.pref.flush().catch(() => {
      });
    } catch (e) {
      // 存储失败不阻断使用，下次启动会回到旧状态
    }
  }

  list(): InstalledPlugin[] {
    return this.plugins;
  }

  activePlugin(): InstalledPlugin | null {
    for (let i = 0; i < this.plugins.length; i++) {
      if (this.plugins[i].spec.id === this.activeId) {
        return this.plugins[i];
      }
    }
    return null;
  }

  findById(id: string): InstalledPlugin | null {
    for (let i = 0; i < this.plugins.length; i++) {
      if (this.plugins[i].spec.id === id) {
        return this.plugins[i];
      }
    }
    return null;
  }

  /** 新增或更新（同 id 覆盖）并设为启用 */
  addAndActivate(installed: InstalledPlugin): void {
    let replaced: boolean = false;
    for (let i = 0; i < this.plugins.length; i++) {
      if (this.plugins[i].spec.id === installed.spec.id) {
        this.plugins[i] = installed;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      this.plugins.push(installed);
    }
    this.activeId = installed.spec.id;
    this.save();
  }

  setActive(id: string): void {
    if (this.findById(id) !== null) {
      this.activeId = id;
      this.save();
    }
  }

  remove(id: string): void {
    const next: InstalledPlugin[] = [];
    for (let i = 0; i < this.plugins.length; i++) {
      if (this.plugins[i].spec.id !== id) {
        next.push(this.plugins[i]);
      }
    }
    this.plugins = next;
    if (this.activeId === id) {
      this.activeId = next.length > 0 ? next[0].spec.id : '';
    }
    this.save();
  }
}
