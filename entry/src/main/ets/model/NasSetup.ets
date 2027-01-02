/**
 * NAS 地址、配对链接与连接生成规则，与 Xtok 的 NasAddress.kt / NasProfile.kt 一致。
 * 纯逻辑，不依赖系统 Kit。
 */
import { md5Hex } from '../common/Hash';
import { asObject, JsonObject, objectList, readCount, readFlag, readText } from '../common/Json';
import { isLanHost, parseIpv4, parseUrl, UrlParts } from '../common/Url';
import { NasConnection, NasProfile, NasServiceConfig, NasServiceKind, PairRequest } from './Nas';

export const XTOK_PORT: number = 2617;

/** 界面上的固定顺序 */
export const NAS_KINDS: NasServiceKind[] = [NasServiceKind.XTOK, NasServiceKind.WEBDAV, NasServiceKind.OPENLIST,
  NasServiceKind.SMB];

export function nasKindLabel(kind: NasServiceKind): string {
  if (kind === NasServiceKind.XTOK) {
    return 'Xtok 服务';
  }
  return kind === NasServiceKind.WEBDAV ? 'WebDAV' : kind === NasServiceKind.OPENLIST ? 'OpenList' : 'SMB';
}

export interface PortChoice {
  port: number;
  tls: boolean;
}

/** 没有其他线索时依次尝试的端口 */
export function commonPorts(kind: NasServiceKind): PortChoice[] {
  if (kind === NasServiceKind.XTOK) {
    return [{ port: XTOK_PORT, tls: false }];
  }
  if (kind === NasServiceKind.WEBDAV) {
    return [{ port: 5005, tls: false }, { port: 5006, tls: true }];
  }
  return [{ port: kind === NasServiceKind.OPENLIST ? 5244 : 445, tls: false }];
}

export function defaultService(kind: NasServiceKind): NasServiceConfig {
  const first: PortChoice = commonPorts(kind)[0];
  return {
    kind: kind,
    enabled: true,
    port: first.port,
    tls: first.tls,
    basePath: '',
    ownAccount: false,
    username: '',
    custom: false
  };
}

export function copyService(c: NasServiceConfig): NasServiceConfig {
  return {
    kind: c.kind,
    enabled: c.enabled,
    port: c.port,
    tls: c.tls,
    basePath: c.basePath,
    ownAccount: c.ownAccount,
    username: c.username,
    custom: c.custom
  };
}

export function copyProfile(p: NasProfile): NasProfile {
  return {
    id: p.id,
    name: p.name,
    host: p.host,
    username: p.username,
    rememberPassword: p.rememberPassword,
    services: p.services.map((item: NasServiceConfig): NasServiceConfig => copyService(item)),
    paired: p.paired,
    deviceId: p.deviceId
  };
}

export function newProfile(id: string, host: string): NasProfile {
  return {
    id: id,
    name: '我的 NAS',
    host: host,
    username: '',
    rememberPassword: true,
    services: NAS_KINDS.map((kind: NasServiceKind): NasServiceConfig => defaultService(kind)),
    paired: false,
    deviceId: ''
  };
}

export function serviceConfig(profile: NasProfile, kind: NasServiceKind): NasServiceConfig {
  return profile.services.find((item: NasServiceConfig): boolean => item.kind === kind) ?? defaultService(kind);
}

export function withService(profile: NasProfile, config: NasServiceConfig): NasProfile {
  const next: NasProfile = copyProfile(profile);
  next.services = next.services.map((item: NasServiceConfig): NasServiceConfig =>
    item.kind === config.kind ? copyService(config) : item);
  return next;
}

/** 用户输入的结果。port 为 0 表示没有指定端口 */
export interface HostInput {
  host: string;
  port: number;
  tls: boolean;
  /** 非空表示输入不合法 */
  error: string;
}

/** 接受 IP、IP:端口，或完整地址。明文 HTTP 只能用于局域网 */
export function parseHostInput(input: string): HostInput {
  const text: string = input.trim().replace(new RegExp('/+$'), '');
  const explicit: boolean = text.includes('://');
  const url: UrlParts | null = parseUrl(explicit ? text : `http://${text}`);
  const fail: (message: string) => HostInput = (message: string): HostInput =>
    ({ host: '', port: 0, tls: false, error: message });
  if (text.length === 0) {
    return fail('请输入 NAS 的局域网 IP');
  }
  if (url === null || url.hasUser || url.hasFragment || url.query.length > 0 || url.path !== '/') {
    return fail('地址格式不正确，例如 192.168.1.10');
  }
  const tls: boolean = url.scheme === 'https';
  if (!tls && !isLanHost(url.host)) {
    return fail(parseIpv4(url.host) !== null ? '这不是局域网 IP，通常以 192.168 或 10 开头' :
      '域名需要以 https:// 开头，局域网请直接填 IP');
  }
  const authority: string = explicit ? text.substring(text.indexOf('://') + 3) : text;
  const hasPort: boolean = authority.substring(authority.lastIndexOf(']') + 1).includes(':');
  return { host: url.host, port: hasPort ? url.port : tls ? 443 : 0, tls: tls, error: '' };
}

export function hostInUrl(host: string): string {
  return host.includes(':') ? `[${host}]` : host;
}

/** 服务的来源地址，不以斜杠结尾 */
export function serviceOrigin(host: string, port: number, tls: boolean): string {
  return `${tls ? 'https' : 'http'}://${hostInUrl(host)}:${port}`;
}

/** xtok://pair?h=…&p=…&c=…&tls=0。参数重复、缺失，或用明文指向公网都视为无效 */
export function parsePairLink(raw: string): PairRequest | null {
  const text: string = raw.trim();
  if (text.length > 512 || !text.toLowerCase().startsWith('xtok://')) {
    return null;
  }
  const url: UrlParts | null = parseUrl(`https://${text.substring(7)}`);
  if (url === null || url.host !== 'pair' || url.port !== 443 || url.path !== '/' || url.hasUser || url.hasFragment) {
    return null;
  }
  const values: Map<string, string> = new Map<string, string>();
  for (const pair of url.query.split('&')) {
    const mark: number = pair.indexOf('=');
    const name: string = mark < 0 ? pair : pair.substring(0, mark);
    if (values.has(name)) {
      return null;
    }
    try {
      values.set(name, mark < 0 ? '' : decodeURIComponent(pair.substring(mark + 1)).trim());
    } catch (e) {
      return null;
    }
  }
  const host: string = (values.get('h') ?? '').toLowerCase();
  const port: string = values.get('p') ?? '';
  const code: string = values.get('c') ?? '';
  const tls: boolean = values.get('tls') === '1';
  if (!new RegExp('^[1-9]\\d{0,4}$').test(port) || Number(port) > 65535 || !isPairCode(code) ||
    (!tls && !isLanHost(host))) {
    return null;
  }
  const target: UrlParts | null = parseUrl(serviceOrigin(host, Number(port), tls));
  return target === null || target.hasUser || target.host !== host ? null :
    { host: host, port: Number(port), code: code, tls: tls };
}

export function isPairCode(text: string): boolean {
  return new RegExp('^\\d{6}$').test(text);
}

/** 自动查找的范围：最多手机所在的 /24 网段，更大的网段会太慢，也像在扫描端口 */
export function lanCandidates(address: string, prefixLength: number): string[] {
  const own: number[] | null = parseIpv4(address);
  if (own === null || !isLanHost(address) || own[0] === 127 || prefixLength < 1 || prefixLength > 30) {
    return [];
  }
  const size: number = Math.pow(2, 32 - Math.max(prefixLength, 24));
  const first: number = Math.floor(own[3] / size) * size;
  const out: string[] = [];
  for (let last = first + 1; last < first + size - 1; last++) {
    if (last !== own[3]) {
      out.push(`${own[0]}.${own[1]}.${own[2]}.${last}`);
    }
  }
  return out;
}

/** 去掉首尾斜杠，统一分隔符 */
export function cleanBasePath(path: string): string {
  return path.trim().split('\\').join('/').split('/').filter((part: string): boolean => part.length > 0).join('/');
}

/** 连接实际使用的账号 */
export function accountOf(profile: NasProfile, config: NasServiceConfig): string {
  return config.ownAccount ? config.username : profile.username;
}

/**
 * 由同一个 NAS 地址生成 WebDAV / OpenList / SMB 连接。
 * key 不含主机与端口，改 IP 后历史、离线缓存与索引继续有效。
 */
export function connectionOf(profile: NasProfile, config: NasServiceConfig, password: string): NasConnection {
  const username: string = accountOf(profile, config);
  const base: string = cleanBasePath(config.basePath);
  return {
    key: md5Hex([profile.id, config.kind as string, base, username].join('\n')),
    kind: config.kind,
    label: nasKindLabel(config.kind),
    host: profile.host,
    port: config.port,
    tls: config.tls,
    basePath: base,
    username: username,
    password: password,
    canUpload: config.kind === NasServiceKind.WEBDAV
  };
}

// ── 存储格式 ──

export function encodeProfile(p: NasProfile): string {
  return JSON.stringify(p);
}

/** 内容损坏返回 null */
export function decodeProfile(source: JsonObject | null): NasProfile | null {
  if (source === null) {
    return null;
  }
  const id: string = readText(source, 'id', 60);
  const host: string = readText(source, 'host', 253);
  if (id.length === 0 || parseUrl(`https://${hostInUrl(host)}`) === null) {
    return null;
  }
  const profile: NasProfile = newProfile(id, host);
  const name: string = readText(source, 'name', 60);
  profile.name = name.length > 0 ? name : profile.name;
  profile.username = readText(source, 'username', 128);
  profile.rememberPassword = readFlag(source, 'rememberPassword', true);
  profile.paired = readFlag(source, 'paired', false);
  profile.deviceId = readText(source, 'deviceId', 80);
  const saved: JsonObject[] = objectList(source['services']);
  profile.services = NAS_KINDS.map((kind: NasServiceKind): NasServiceConfig => {
    const item: JsonObject | null = asObject(saved.find((entry: JsonObject): boolean =>
      readText(entry, 'kind', 20) === kind));
    return item === null ? defaultService(kind) : readService(kind, item);
  });
  return profile;
}

function readService(kind: NasServiceKind, item: JsonObject): NasServiceConfig {
  const config: NasServiceConfig = defaultService(kind);
  const port: number = readCount(item, 'port', 0);
  config.enabled = readFlag(item, 'enabled', true);
  config.port = port >= 1 && port <= 65535 ? Math.floor(port) : config.port;
  config.tls = readFlag(item, 'tls', config.tls);
  config.basePath = cleanBasePath(readText(item, 'basePath', 500));
  config.ownAccount = readFlag(item, 'ownAccount', false);
  config.username = readText(item, 'username', 128);
  config.custom = readFlag(item, 'custom', false);
  return config;
}
