/**
 * 严格的 http(s) 地址解析，用于白名单与重定向校验。
 * 宁可拒绝怪异写法，也不猜测：不同组件对同一地址理解不一致正是绕过校验的常见手段。
 * 纯逻辑，不依赖系统 Kit。
 */

export const MAX_URL_LENGTH: number = 4096;

export interface UrlParts {
  /** http 或 https */
  scheme: string;
  /** 小写主机名；IPv6 不含方括号 */
  host: string;
  port: number;
  /** 以 / 开头，保持原有编码 */
  path: string;
  /** 不含问号 */
  query: string;
  hasUser: boolean;
  hasFragment: boolean;
}

/** 无法识别或含有危险字符时返回 null */
export function parseUrl(raw: string): UrlParts | null {
  if (raw.length === 0 || raw.length > MAX_URL_LENGTH || raw.includes('\\')) {
    return null;
  }
  for (let i = 0; i < raw.length; i++) {
    const code: number = raw.charCodeAt(i);
    if (code <= 32 || code === 127 || code === 0xa0 || code === 0x3000 || code === 0xfeff ||
      (code >= 0x2000 && code <= 0x200f) || code === 0x2028 || code === 0x2029) {
      return null;
    }
  }
  const mark: number = raw.indexOf('://');
  if (mark < 0) {
    return null;
  }
  const scheme: string = raw.substring(0, mark).toLowerCase();
  if (scheme !== 'http' && scheme !== 'https') {
    return null;
  }
  let rest: string = raw.substring(mark + 3);
  const hash: number = rest.indexOf('#');
  if (hash >= 0) {
    rest = rest.substring(0, hash);
  }
  const question: number = rest.indexOf('?');
  const query: string = question < 0 ? '' : rest.substring(question + 1);
  if (question >= 0) {
    rest = rest.substring(0, question);
  }
  const slash: number = rest.indexOf('/');
  let authority: string = slash < 0 ? rest : rest.substring(0, slash);
  const path: string = slash < 0 ? '/' : rest.substring(slash);
  const at: number = authority.lastIndexOf('@');
  if (at >= 0) {
    authority = authority.substring(at + 1);
  }
  let host: string = authority;
  let portText: string = '';
  if (authority.startsWith('[')) {
    const end: number = authority.indexOf(']');
    if (end < 0) {
      return null;
    }
    host = authority.substring(1, end);
    const tail: string = authority.substring(end + 1);
    if (tail.length > 0 && !tail.startsWith(':')) {
      return null;
    }
    portText = tail.substring(1);
    if (!new RegExp('^[0-9a-fA-F:.]{2,45}$').test(host) || !host.includes(':')) {
      return null;
    }
  } else {
    const colon: number = authority.indexOf(':');
    if (colon >= 0) {
      host = authority.substring(0, colon);
      portText = authority.substring(colon + 1);
      if (portText.length === 0) {
        return null;
      }
    }
    if (!isHostName(host)) {
      return null;
    }
  }
  let port: number = scheme === 'https' ? 443 : 80;
  if (portText.length > 0) {
    if (!new RegExp('^\\d{1,5}$').test(portText)) {
      return null;
    }
    port = Number(portText);
    if (port < 1 || port > 65535) {
      return null;
    }
  }
  return {
    scheme: scheme,
    host: host.toLowerCase(),
    port: port,
    path: path,
    query: query,
    hasUser: at >= 0,
    hasFragment: hash >= 0
  };
}

/** 域名，或写法规范的 IPv4。拒绝 127.1、0x7f.1、2130706433 这类变形地址 */
function isHostName(host: string): boolean {
  if (host.length === 0 || host.length > 253) {
    return false;
  }
  const labels: string[] = host.split('.');
  const label: RegExp = new RegExp('^[A-Za-z0-9_](?:[A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?$');
  for (const part of labels) {
    if (!label.test(part)) {
      return false;
    }
  }
  const last: string = labels[labels.length - 1];
  return !new RegExp('^(?:\\d+|0[xX][0-9a-fA-F]*)$').test(last) || parseIpv4(host) !== null;
}

export function parseIpv4(host: string): number[] | null {
  const parts: string[] = host.split('.');
  if (parts.length !== 4) {
    return null;
  }
  const out: number[] = [];
  for (const part of parts) {
    if (!new RegExp('^(?:0|[1-9]\\d{0,2})$').test(part) || Number(part) > 255) {
      return null;
    }
    out.push(Number(part));
  }
  return out;
}

/** 本机或局域网地址。明文 HTTP 只允许发往这些地址 */
export function isLanHost(host: string): boolean {
  if (host === 'localhost' || host === '::1') {
    return true;
  }
  const ip: number[] | null = parseIpv4(host);
  return ip !== null && (ip[0] === 10 || ip[0] === 127 || (ip[0] === 192 && ip[1] === 168) ||
    (ip[0] === 172 && ip[1] >= 16 && ip[1] <= 31) || (ip[0] === 169 && ip[1] === 254));
}

/** 公网域名。插件只能访问这类地址，不能借应用探测用户的内网 */
export function isPublicHost(host: string): boolean {
  if (host.includes(':') || parseIpv4(host) !== null || !host.includes('.')) {
    return false;
  }
  for (const suffix of ['.local', '.localhost', '.lan', '.internal', '.home.arpa']) {
    if (host.endsWith(suffix)) {
      return false;
    }
  }
  return true;
}

/** scheme://host:port，默认端口省略 */
export function originOf(url: UrlParts): string {
  const host: string = url.host.includes(':') ? `[${url.host}]` : url.host;
  const standard: boolean = url.port === (url.scheme === 'https' ? 443 : 80);
  return standard ? `${url.scheme}://${host}` : `${url.scheme}://${host}:${url.port}`;
}

export function sameOrigin(a: UrlParts, b: UrlParts): boolean {
  return a.scheme === b.scheme && a.host === b.host && a.port === b.port;
}

/** 按重定向规则解析 Location；无法解析返回空字符串 */
export function resolveLocation(base: string, location: string): string {
  const from: UrlParts | null = parseUrl(base);
  const target: string = location.trim();
  if (from === null || target.length === 0 || target.length > MAX_URL_LENGTH) {
    return '';
  }
  let absolute: string;
  if (new RegExp('^[A-Za-z][A-Za-z0-9+.-]*:').test(target)) {
    absolute = target;
  } else if (target.startsWith('//')) {
    absolute = `${from.scheme}:${target}`;
  } else if (target.startsWith('/')) {
    absolute = `${originOf(from)}${target}`;
  } else if (target.startsWith('?')) {
    absolute = `${originOf(from)}${from.path}${target}`;
  } else {
    const folder: string = from.path.substring(0, from.path.lastIndexOf('/') + 1);
    absolute = `${originOf(from)}${folder}${target}`;
  }
  return parseUrl(absolute) === null ? '' : absolute;
}

/** 展示用链接（原帖、作者主页）：只接受 http(s)，否则返回空字符串 */
export function safeHttpUrl(raw: string): string {
  const text: string = raw.trim();
  const url: UrlParts | null = parseUrl(text);
  return url === null || url.hasUser ? '' : text;
}

/** HTTPS、443 端口、无账号信息、无 fragment，且主机在 hosts 内；hosts 为空表示任意公网域名 */
export function trustedHttps(raw: string, hosts: string[]): UrlParts | null {
  const url: UrlParts | null = parseUrl(raw);
  if (url === null || url.scheme !== 'https' || url.port !== 443 || url.hasUser || url.hasFragment) {
    return null;
  }
  return (hosts.length === 0 ? isPublicHost(url.host) : hosts.includes(url.host)) ? url : null;
}
