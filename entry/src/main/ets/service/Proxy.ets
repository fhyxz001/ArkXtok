/**
 * 应用内 HTTP 代理。数据请求、封面预取与预缓存走代理；系统播放器与系统下载不支持应用内代理，
 * 开启代理后在线视频改用 NAS 中转，没有 NAS 时先缓存再播放。NAS 与局域网地址始终直连。
 */
import { randomUuid } from '../common/Hash';
import { JsonObject, objectList, readCount, readText } from '../common/Json';
import { errorText } from '../common/AppError';
import { parseUrl, UrlParts } from '../common/Url';
import { httpFetch, HttpOptions, httpOptions, HttpReply, setHttpProxy } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import { InstalledPlugin, plugins } from './Plugins';

const MAX_SCHEMES: number = 20;

export interface ProxyScheme {
  id: string;
  name: string;
  host: string;
  port: number;
}

export interface ProxyTest {
  ok: boolean;
  elapsedMs: number;
  message: string;
}

@ObservedV2
export class ProxySettings {
  @Trace enabled: boolean = false;
  @Trace schemes: ProxyScheme[] = [];
  @Trace selectedId: string = '';
  /** 正在测试的方案；直连为 'direct'；空字符串表示没有在测试 */
  @Trace testingId: string = '';
  private readonly store: PrefStore = new PrefStore('arkxtok_proxy');
  private readonly listeners: (() => void)[] = [];

  /** 启动时调用一次 */
  load(): void {
    const list: ProxyScheme[] = [];
    for (const item of objectList(this.store.json('schemes'))) {
      const scheme: ProxyScheme | null = readScheme(item);
      if (scheme !== null && list.length < MAX_SCHEMES) {
        list.push(scheme);
      }
    }
    this.schemes = list;
    this.selectedId = this.store.text('selected', '');
    this.enabled = this.store.flag('enabled', false) && this.current() !== null;
    this.apply();
  }

  /** 网络出口变化时回调 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  current(): ProxyScheme | null {
    return this.schemes.find((item: ProxyScheme): boolean => item.id === this.selectedId) ?? null;
  }

  /** 正在使用的代理地址；没有开启时为空字符串 */
  activeUrl(): string {
    const scheme: ProxyScheme | null = this.enabled ? this.current() : null;
    return scheme === null ? '' : proxyUrl(scheme);
  }

  setEnabled(value: boolean): void {
    if (this.current() === null && this.schemes.length > 0) {
      this.selectedId = this.schemes[0].id;
    }
    this.enabled = value && this.current() !== null;
    this.save();
  }

  select(id: string): void {
    if (this.schemes.some((item: ProxyScheme): boolean => item.id === id)) {
      this.selectedId = id;
      this.save();
    }
  }

  /** id 为空字符串表示新增。合法返回空字符串，否则返回原因 */
  save(scheme: ProxyScheme | null = null): string {
    if (scheme !== null) {
      const error: string = schemeError(scheme);
      if (error.length > 0) {
        return error;
      }
      if (scheme.id.length === 0 && this.schemes.length >= MAX_SCHEMES) {
        return `最多保存 ${MAX_SCHEMES} 个方案`;
      }
      const host: string = scheme.host.trim();
      const next: ProxyScheme = {
        id: scheme.id.length > 0 ? scheme.id : randomUuid(),
        name: scheme.name.trim().length > 0 ? scheme.name.trim().substring(0, 40) : `${host}:${scheme.port}`,
        host: host,
        port: scheme.port
      };
      const known: boolean = this.schemes.some((item: ProxyScheme): boolean => item.id === next.id);
      this.schemes = known ? this.schemes.map((item: ProxyScheme): ProxyScheme => item.id === next.id ? next : item) :
        this.schemes.concat([next]);
      if (this.current() === null) {
        this.selectedId = next.id;
      }
    }
    this.store.put('schemes', JSON.stringify(this.schemes));
    this.store.put('selected', this.selectedId);
    this.store.put('enabled', this.enabled);
    this.store.save();
    this.apply();
    return '';
  }

  remove(id: string): void {
    this.schemes = this.schemes.filter((item: ProxyScheme): boolean => item.id !== id);
    if (this.selectedId === id) {
      this.selectedId = this.schemes.length > 0 ? this.schemes[0].id : '';
      // 正在使用的代理被删除后回到直连，不会悄悄改用另一个。
      this.enabled = false;
    }
    this.save();
  }

  /** 用当前数据源测试连通性；scheme 为 null 表示直连。不会抛错 */
  async test(scheme: ProxyScheme | null): Promise<ProxyTest> {
    this.testingId = scheme === null ? 'direct' : scheme.id;
    const started: number = Date.now();
    const target: string = testUrl();
    const site: UrlParts | null = parseUrl(target);
    try {
      const options: HttpOptions = httpOptions((url: string): boolean => {
        const parts: UrlParts | null = parseUrl(url);
        return parts !== null && parts.scheme === 'https' && !parts.hasUser;
      });
      options.proxy = scheme === null ? 'no-proxy' : proxyUrl(scheme);
      options.maxRedirects = 3;
      options.maxBytes = 4 * 1024 * 1024;
      options.totalMs = 15000;
      const reply: HttpReply = await httpFetch(target, options);
      const elapsed: number = Date.now() - started;
      if (reply.status === 403 || reply.status === 429) {
        return { ok: false, elapsedMs: elapsed, message: `能连上，但 ${site === null ? '站点' : site.host} 限制了这个网络` };
      }
      return { ok: reply.status < 500, elapsedMs: elapsed,
        message: reply.status < 500 ? `连接正常，${elapsed} 毫秒` : `站点返回 HTTP ${reply.status}` };
    } catch (e) {
      return { ok: false, elapsedMs: Date.now() - started, message: errorText(e as Object, '无法连接') };
    } finally {
      this.testingId = '';
    }
  }

  private apply(): void {
    const scheme: ProxyScheme | null = this.enabled ? this.current() : null;
    setHttpProxy(scheme === null ? '' : proxyUrl(scheme));
    for (const listener of this.listeners) {
      listener();
    }
  }
}

function proxyUrl(scheme: ProxyScheme): string {
  return `http://${scheme.host.includes(':') ? `[${scheme.host}]` : scheme.host}:${scheme.port}`;
}

/** 合法返回空字符串 */
export function schemeError(scheme: ProxyScheme): string {
  const host: string = scheme.host.trim();
  if (host.length === 0) {
    return '请填写代理地址';
  }
  if (!Number.isInteger(scheme.port) || scheme.port < 1 || scheme.port > 65535) {
    return '端口要在 1 到 65535 之间';
  }
  const url: UrlParts | null = parseUrl(proxyUrl({ id: '', name: '', host: host, port: scheme.port }));
  return url === null || url.hasUser || url.path !== '/' || url.query.length > 0 || url.hasFragment ?
    '地址只填 IP 或域名，不带 http:// 和端口' : '';
}

function readScheme(item: JsonObject): ProxyScheme | null {
  const scheme: ProxyScheme = {
    id: readText(item, 'id', 60),
    name: readText(item, 'name', 40),
    host: readText(item, 'host', 253),
    port: readCount(item, 'port', 0)
  };
  return scheme.id.length > 0 && schemeError(scheme).length === 0 ? scheme : null;
}

/** 有插件时测试插件站点，否则用系统常用的连通性地址 */
function testUrl(): string {
  const plugin: InstalledPlugin | undefined =
    plugins.installed.find((item: InstalledPlugin): boolean => item.enabled && item.spec.hosts.length > 0);
  return plugin === undefined ? 'https://www.huawei.com/' : `https://${plugin.spec.hosts[0]}/`;
}

export const proxy: ProxySettings = new ProxySettings();
