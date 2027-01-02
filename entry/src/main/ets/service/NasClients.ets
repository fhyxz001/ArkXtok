/**
 * WebDAV 与 OpenList 的文件接口。账号只发给 NAS 本身，跳转到网盘直链时不会带上。
 */
import { AppError, ErrorKind } from '../common/AppError';
import { CancelToken } from '../common/Async';
import { randomUuid } from '../common/Hash';
import { JsonObject, parseObject, readText } from '../common/Json';
import { isLanHost, parseUrl, sameOrigin, UrlParts } from '../common/Url';
import {
  basicAuth, httpDownload, httpFetch, HttpDigest, HttpOptions, httpOptions, HttpReply, httpResolve, httpSha256,
  replyText, replyTotal
} from '../data/Http';
import { NasConnection, NasEntry, NasServiceKind } from '../model/Nas';
import {
  connectionOrigin, joinPath, openListCode, openListData, openListDirectUrl, openListPath, parseMultiStatus,
  parseOpenList, uploadPath, validNasPath, webDavUrl
} from '../model/NasListing';
import { serviceOrigin } from '../model/NasSetup';

const LIST_BYTES: number = 32 * 1024 * 1024;
/** 单个文件的上限，只用来防止异常响应写满存储 */
const FILE_BYTES: number = 64 * 1024 * 1024 * 1024;
const TRANSFER_MS: number = 6 * 60 * 60 * 1000;

const PROPFIND_BODY: string = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop>' +
  '<d:displayname/><d:getcontentlength/><d:getlastmodified/><d:resourcetype/></d:prop></d:propfind>';

/** 已跟随重定向的最终地址。headers 只在仍属于 NAS 时才带账号 */
export interface NasLocation {
  url: string;
  headers: Record<string, string>;
  /** -1 未知 */
  size: number;
}

export interface NasFileClient {
  list(path: string, token: CancelToken | null): Promise<NasEntry[]>;
  locate(path: string, sign: string, token: CancelToken | null): Promise<NasLocation>;
  download(path: string, sign: string, target: string, token: CancelToken,
    onProgress: (received: number, total: number) => void): Promise<void>;
}

export function openNasClient(conn: NasConnection): NasFileClient {
  if (conn.kind === NasServiceKind.WEBDAV) {
    return new WebDavClient(conn);
  }
  if (conn.kind === NasServiceKind.OPENLIST) {
    return new OpenListClient(conn);
  }
  throw new AppError(ErrorKind.UNSUPPORTED, '此版本不支持 SMB，请改用 WebDAV');
}

/** 只访问这台 NAS */
function nasOptions(conn: NasConnection, method: string, auth: string, token: CancelToken | null): HttpOptions {
  const origin: UrlParts | null = parseUrl(connectionOrigin(conn));
  const options: HttpOptions = httpOptions((url: string): boolean => {
    const target: UrlParts | null = parseUrl(url);
    return origin !== null && target !== null && sameOrigin(origin, target);
  });
  options.method = method;
  options.direct = true;
  options.connectMs = 8000;
  options.token = token;
  if (auth.length > 0) {
    options.headers['Authorization'] = auth;
  }
  return options;
}

/** 网盘直链会跳到其他站点：只接受 HTTPS，或仍在局域网内的地址 */
function allowStorage(options: HttpOptions): void {
  options.maxRedirects = 5;
  options.check = (url: string): boolean => {
    const target: UrlParts | null = parseUrl(url);
    return target !== null && !target.hasUser && (target.scheme === 'https' || isLanHost(target.host));
  };
}

function statusError(status: number): AppError {
  if (status === 401) {
    return new AppError(ErrorKind.AUTH, '账号或密码不对。如果它和其他服务的账号不同，请单独设置', false, status);
  }
  if (status === 403) {
    return new AppError(ErrorKind.AUTH, '这个账号没有访问权限，请在 NAS 上授权', false, status);
  }
  if (status === 404 || status === 410) {
    return new AppError(ErrorKind.MISSING, '文件或文件夹不存在', false, status);
  }
  return new AppError(ErrorKind.NETWORK, `NAS 返回 HTTP ${status}`, status >= 500, status);
}

function requirePath(path: string): void {
  if (!validNasPath(path)) {
    throw new AppError(ErrorKind.FORMAT, '路径包含不支持的字符');
  }
}

/** 先解析跳转再交给播放器：播放器自己跟随跳转时，可能把账号带给其他站点 */
async function resolveLocation(conn: NasConnection, url: string, options: HttpOptions): Promise<NasLocation> {
  const auth: string = options.headers['Authorization'] ?? '';
  allowStorage(options);
  const reply: HttpReply = await httpResolve(url, options);
  if (reply.status !== 200 && reply.status !== 206) {
    throw statusError(reply.status);
  }
  const origin: UrlParts | null = parseUrl(connectionOrigin(conn));
  const target: UrlParts | null = parseUrl(reply.url);
  const headers: Record<string, string> = {};
  if (auth.length > 0 && origin !== null && target !== null && sameOrigin(origin, target)) {
    headers['Authorization'] = auth;
  }
  return { url: reply.url, headers: headers, size: replyTotal(reply) };
}

async function downloadLocation(location: NasLocation, target: string, token: CancelToken,
  onProgress: (received: number, total: number) => void): Promise<void> {
  const options: HttpOptions = httpOptions((_url: string): boolean => true);
  allowStorage(options);
  const final: UrlParts | null = parseUrl(location.url);
  options.direct = final !== null && isLanHost(final.host);
  options.token = token;
  options.totalMs = TRANSFER_MS;
  options.maxBytes = FILE_BYTES;
  for (const name of Object.keys(location.headers)) {
    options.headers[name] = location.headers[name];
  }
  const reply: HttpReply = await httpDownload(location.url, target, options, onProgress);
  if (reply.status !== 200) {
    throw statusError(reply.status);
  }
  const expected: number = replyTotal(reply);
  if (reply.bytes <= 0 || (expected >= 0 && expected !== reply.bytes)) {
    throw new AppError(ErrorKind.NETWORK, '文件没有传输完整，请重试', true);
  }
}

// ── WebDAV ──

export class WebDavClient implements NasFileClient {
  private readonly conn: NasConnection;

  constructor(conn: NasConnection) {
    this.conn = conn;
  }

  async list(path: string, token: CancelToken | null): Promise<NasEntry[]> {
    requirePath(path);
    const options: HttpOptions = this.options('PROPFIND', token);
    options.headers['Depth'] = '1';
    options.headers['Content-Type'] = 'application/xml; charset=utf-8';
    options.body = PROPFIND_BODY;
    options.maxBytes = LIST_BYTES;
    const reply: HttpReply = await httpFetch(webDavUrl(this.conn, path, true), options);
    if (reply.status !== 207) {
      throw reply.status >= 200 && reply.status < 400 ?
        new AppError(ErrorKind.FORMAT, '这个地址不是 WebDAV 文件夹') : statusError(reply.status);
    }
    return parseMultiStatus(replyText(reply), this.conn.basePath, path);
  }

  locate(path: string, _sign: string, token: CancelToken | null): Promise<NasLocation> {
    requirePath(path);
    return resolveLocation(this.conn, webDavUrl(this.conn, path, false), this.options('GET', token));
  }

  async download(path: string, sign: string, target: string, token: CancelToken,
    onProgress: (received: number, total: number) => void): Promise<void> {
    await downloadLocation(await this.locate(path, sign, token), target, token, onProgress);
  }

  /**
   * 先传到随机命名的临时文件，回读校验后再改名，且禁止覆盖同名文件。
   * 失败时只清理自己创建的临时文件。
   */
  async upload(source: string, sha256: string, size: number, folder: string, name: string,
    token: CancelToken): Promise<void> {
    const destination: string = uploadPath(folder, name);
    if (destination.length === 0) {
      throw new AppError(ErrorKind.FORMAT, '文件名包含 NAS 不支持的字符');
    }
    const staging: string = joinPath(folder, `.tw-${randomUuid()}.part`);
    try {
      const put: HttpOptions = this.options('PUT', token);
      put.headers['If-None-Match'] = '*';
      put.headers['Content-Type'] = 'application/octet-stream';
      put.uploadPath = source;
      put.totalMs = TRANSFER_MS;
      this.requireDone(await httpFetch(webDavUrl(this.conn, staging, false), put), [200, 201, 204]);
      const verify: HttpOptions = this.options('GET', token);
      verify.totalMs = TRANSFER_MS;
      verify.maxBytes = FILE_BYTES;
      const written: HttpDigest = await httpSha256(webDavUrl(this.conn, staging, false), verify);
      if (written.status !== 200 || written.bytes !== size || written.sha256 !== sha256) {
        throw new AppError(ErrorKind.NETWORK, '上传后校验不一致，请重试', true);
      }
      const move: HttpOptions = this.options('MOVE', token);
      move.headers['Destination'] = webDavUrl(this.conn, destination, false);
      move.headers['Overwrite'] = 'F';
      const moved: HttpReply = await httpFetch(webDavUrl(this.conn, staging, false), move);
      if (moved.status === 412) {
        throw new AppError(ErrorKind.STORAGE, 'NAS 上已有同名文件');
      }
      this.requireDone(moved, [201]);
    } catch (e) {
      await this.discard(staging);
      throw e as Error;
    }
  }

  private async discard(path: string): Promise<void> {
    const options: HttpOptions = this.options('DELETE', null);
    options.totalMs = 10000;
    try {
      await httpFetch(webDavUrl(this.conn, path, false), options);
    } catch (e) {
      // 清理失败不影响结果，临时文件以点开头，不会出现在列表里。
    }
  }

  private requireDone(reply: HttpReply, accepted: number[]): void {
    if (!accepted.includes(reply.status)) {
      throw reply.status === 507 ? new AppError(ErrorKind.STORAGE, 'NAS 空间不足') : statusError(reply.status);
    }
  }

  private options(method: string, token: CancelToken | null): HttpOptions {
    const anonymous: boolean = this.conn.username.length === 0 && this.conn.password.length === 0;
    return nasOptions(this.conn, method, anonymous ? '' : basicAuth(this.conn.username, this.conn.password), token);
  }
}

// ── OpenList ──

/** 登录令牌只保存在内存里；连接、账号或密码变化后自动失效 */
class TokenCache {
  private readonly tokens: Map<string, string> = new Map<string, string>();

  key(conn: NasConnection): string {
    return [connectionOrigin(conn), conn.username, conn.password].join('\n');
  }

  get(conn: NasConnection): string {
    return this.tokens.get(this.key(conn)) ?? '';
  }

  set(conn: NasConnection, token: string): void {
    this.tokens.set(this.key(conn), token);
  }

  drop(conn: NasConnection): void {
    this.tokens.delete(this.key(conn));
  }
}

const openListTokens: TokenCache = new TokenCache();

export class OpenListClient implements NasFileClient {
  private readonly conn: NasConnection;

  constructor(conn: NasConnection) {
    this.conn = conn;
  }

  async list(path: string, token: CancelToken | null): Promise<NasEntry[]> {
    requirePath(path);
    const body: Record<string, Object> = {
      'path': openListPath(this.conn, path), 'password': '', 'page': 1, 'per_page': 0, 'refresh': false
    };
    return parseOpenList(openListData(await this.call('/api/fs/list', body, token)), path);
  }

  async locate(path: string, sign: string, token: CancelToken | null): Promise<NasLocation> {
    requirePath(path);
    const auth: string = await this.login(token, false);
    let url: string = openListDirectUrl(this.conn, path, sign);
    if (sign.length === 0) {
      const body: Record<string, Object> = { 'path': openListPath(this.conn, path), 'password': '' };
      const data: JsonObject | null = openListData(await this.call('/api/fs/get', body, token));
      const fresh: string = data === null ? '' : readText(data, 'sign', 500);
      const raw: string = data === null ? '' : readText(data, 'raw_url');
      url = fresh.length > 0 || parseUrl(raw) === null ? openListDirectUrl(this.conn, path, fresh) : raw;
    }
    return resolveLocation(this.conn, url, nasOptions(this.conn, 'GET', this.ownsUrl(url) ? auth : '', token));
  }

  async download(path: string, sign: string, target: string, token: CancelToken,
    onProgress: (received: number, total: number) => void): Promise<void> {
    await downloadLocation(await this.locate(path, sign, token), target, token, onProgress);
  }

  private ownsUrl(url: string): boolean {
    const origin: UrlParts | null = parseUrl(connectionOrigin(this.conn));
    const target: UrlParts | null = parseUrl(url);
    return origin !== null && target !== null && sameOrigin(origin, target);
  }

  /** 令牌过期时重新登录一次 */
  private async call(path: string, body: Object, token: CancelToken | null): Promise<JsonObject> {
    let root: JsonObject | null = null;
    for (const renew of [false, true]) {
      const auth: string = await this.login(token, renew);
      const options: HttpOptions = nasOptions(this.conn, 'POST', auth, token);
      options.headers['Content-Type'] = 'application/json';
      options.body = JSON.stringify(body);
      options.maxBytes = LIST_BYTES;
      const reply: HttpReply = await httpFetch(`${connectionOrigin(this.conn)}${path}`, options);
      if (reply.status !== 200 && reply.status !== 401) {
        throw statusError(reply.status);
      }
      root = parseObject(replyText(reply));
      const code: number = reply.status === 401 ? 401 : openListCode(root);
      if (code === 200 && root !== null) {
        return root;
      }
      if (code !== 401 || auth.length === 0) {
        throw this.failure(code, root);
      }
    }
    throw this.failure(401, root);
  }

  private failure(code: number, root: JsonObject | null): AppError {
    const message: string = root === null ? '' : readText(root, 'message', 200).toLowerCase();
    if (code === 401) {
      return statusError(401);
    }
    if (code === 403) {
      return statusError(403);
    }
    if (message.includes('not found')) {
      return statusError(404);
    }
    return code === 0 ? new AppError(ErrorKind.FORMAT, '这个地址不是 OpenList') :
      new AppError(ErrorKind.NETWORK, `OpenList 返回错误（${code}）`, true, code);
  }

  /** 只有密码没有用户名时，密码就是 OpenList 的永久令牌；都没有则以游客访问 */
  private async login(token: CancelToken | null, renew: boolean): Promise<string> {
    if (this.conn.password.length === 0) {
      return '';
    }
    if (this.conn.username.length === 0) {
      return this.conn.password;
    }
    const known: string = openListTokens.get(this.conn);
    if (known.length > 0 && !renew) {
      return known;
    }
    openListTokens.drop(this.conn);
    const options: HttpOptions = nasOptions(this.conn, 'POST', '', token);
    const body: Record<string, Object> = { 'username': this.conn.username, 'password': this.conn.password };
    options.headers['Content-Type'] = 'application/json';
    options.body = JSON.stringify(body);
    const reply: HttpReply = await httpFetch(`${connectionOrigin(this.conn)}/api/auth/login`, options);
    const root: JsonObject | null = parseObject(replyText(reply));
    const code: number = openListCode(root);
    if (reply.status >= 500 || root === null) {
      throw statusError(reply.status === 200 ? 502 : reply.status);
    }
    if (reply.status === 429 || code === 429) {
      throw new AppError(ErrorKind.BLOCKED, 'OpenList 登录失败次数过多，请稍后再试', false, 429);
    }
    const data: JsonObject | null = openListData(root);
    const next: string = data === null ? '' : readText(data, 'token');
    if (code !== 200 || next.length === 0) {
      throw statusError(401);
    }
    openListTokens.set(this.conn, next);
    return next;
  }
}

// ── 探测：不带任何账号 ──

export enum FileProbe {
  /** 无需登录即可访问 */
  OPEN = 'open',
  /** 服务存在，需要登录 */
  LOCKED = 'locked',
  /** 端口上是其他程序 */
  OTHER = 'other',
  /** 没有响应 */
  NONE = 'none',
  /** HTTPS 证书不受信任 */
  CERTIFICATE = 'certificate'
}

/** 判断某个端口上是不是 WebDAV 或 OpenList */
export async function probeFileService(kind: NasServiceKind, host: string, port: number, tls: boolean,
  timeoutMs: number): Promise<FileProbe> {
  const origin: string = serviceOrigin(host, port, tls);
  const webDav: boolean = kind === NasServiceKind.WEBDAV;
  const options: HttpOptions = httpOptions((url: string): boolean => url.startsWith(`${origin}/`));
  options.direct = true;
  options.connectMs = timeoutMs;
  options.totalMs = timeoutMs + 2000;
  options.maxBytes = 512 * 1024;
  if (webDav) {
    options.method = 'PROPFIND';
    options.headers['Depth'] = '0';
  }
  try {
    const reply: HttpReply = await httpFetch(webDav ? `${origin}/` : `${origin}/api/public/settings`, options);
    if (webDav) {
      if (reply.status === 207) {
        return FileProbe.OPEN;
      }
      return reply.status === 401 || reply.headers['dav'] !== undefined ? FileProbe.LOCKED : FileProbe.OTHER;
    }
    const root: JsonObject | null = reply.status === 200 ? parseObject(replyText(reply)) : null;
    return openListCode(root) === 200 && openListData(root) !== null ? FileProbe.LOCKED : FileProbe.OTHER;
  } catch (e) {
    if (e instanceof AppError && e.kind === ErrorKind.FORMAT) {
      return FileProbe.OTHER;
    }
    return e instanceof AppError && e.kind === ErrorKind.NETWORK && !e.retryable ? FileProbe.CERTIFICATE :
      FileProbe.NONE;
  }
}
