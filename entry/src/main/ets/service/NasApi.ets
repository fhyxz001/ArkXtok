/**
 * Xtok 服务端接口的底层调用：地址、令牌、错误翻译。令牌只发往已配对的同一来源。
 */
import { AppError, ErrorKind } from '../common/AppError';
import { CancelToken } from '../common/Async';
import { JsonObject, parseObject, readText } from '../common/Json';
import { originOf, parseUrl, UrlParts } from '../common/Url';
import { httpFetch, HttpOptions, httpOptions, HttpReply, replyText } from '../data/Http';

const PREFIX: string = '/api/xtok';

export interface NasCall {
  method: string;
  /** 以 / 开头，不含 /api/xtok */
  path: string;
  /** null 表示没有请求体 */
  body: Object | null;
  /** 没有令牌时也能调用（hello、pair） */
  isPublic: boolean;
  totalMs: number;
  token: CancelToken | null;
}

export function nasGet(path: string): NasCall {
  return { method: 'GET', path: path, body: null, isPublic: false, totalMs: 20000, token: null };
}

export function nasPost(path: string, body: Object): NasCall {
  return { method: 'POST', path: path, body: body, isPublic: false, totalMs: 20000, token: null };
}

export function nasDelete(path: string): NasCall {
  return { method: 'DELETE', path: path, body: null, isPublic: false, totalMs: 20000, token: null };
}

export class NasApi {
  /** 例如 http://192.168.1.10:2617，不以斜杠结尾 */
  private base: string = '';
  private secret: string = '';
  /** 连接变化后加一，用来丢弃旧连接返回的结果 */
  private version: number = 0;
  private onUnauthorized: () => void = (): void => {
  };

  get generation(): number {
    return this.version;
  }

  get baseUrl(): string {
    return this.base;
  }

  get hasToken(): boolean {
    return this.base.length > 0 && this.secret.length > 0;
  }

  configure(base: string, secret: string): void {
    if (base !== this.base || secret !== this.secret) {
      this.base = base;
      this.secret = secret;
      this.version++;
    }
  }

  /** 令牌失效时回调一次 */
  setUnauthorizedHandler(handler: () => void): void {
    this.onUnauthorized = handler;
  }

  async call(request: NasCall): Promise<JsonObject> {
    if (this.base.length === 0 || (!request.isPublic && this.secret.length === 0)) {
      throw new AppError(ErrorKind.AUTH, '请先在「我的 NAS」里完成配对');
    }
    return this.send(this.base, request, this.secret);
  }

  /** 对尚未保存的地址发请求（查找与配对时使用），绝不带上已有令牌 */
  async callAt(base: string, request: NasCall, secret: string = ''): Promise<JsonObject> {
    return this.send(base, request, secret);
  }

  /** 服务端给出的相对地址换成绝对地址；不是本接口的路径返回空字符串 */
  absolute(path: string): string {
    return absoluteNasUrl(this.base, path);
  }

  private async send(base: string, request: NasCall, secret: string): Promise<JsonObject> {
    const origin: UrlParts | null = parseUrl(base);
    if (origin === null) {
      throw new AppError(ErrorKind.FORMAT, 'NAS 地址不正确');
    }
    const url: string = `${base}${PREFIX}${request.path}`;
    const options: HttpOptions = httpOptions((target: string): boolean => {
      const parts: UrlParts | null = parseUrl(target);
      return parts !== null && originOf(parts) === originOf(origin);
    });
    options.method = request.method;
    options.direct = true;
    options.connectMs = 5000;
    options.totalMs = request.totalMs;
    options.maxBytes = 4 * 1024 * 1024;
    options.token = request.token;
    options.headers['Accept'] = 'application/json';
    if (!request.isPublic && secret.length > 0) {
      options.headers['Authorization'] = `Bearer ${secret}`;
    }
    if (request.body !== null) {
      options.headers['Content-Type'] = 'application/json';
      options.body = JSON.stringify(request.body);
    }
    const reply: HttpReply = await httpFetch(url, options);
    const data: JsonObject | null = parseObject(replyText(reply));
    if (reply.status >= 200 && reply.status < 300) {
      if (data === null) {
        throw new AppError(ErrorKind.FORMAT, 'NAS 返回的数据不兼容，请更新服务端');
      }
      return data;
    }
    throw this.failure(reply.status, data === null ? '' : readText(data, 'detail', 160), request,
      base === this.base && secret === this.secret);
  }

  private failure(status: number, detail: string, request: NasCall, isCurrent: boolean): AppError {
    if (status === 401 && !request.isPublic) {
      if (isCurrent) {
        this.onUnauthorized();
      }
      return new AppError(ErrorKind.AUTH, '配对已失效，请重新配对', false, status);
    }
    if (detail.length > 0) {
      const kind: ErrorKind = status === 404 ? ErrorKind.MISSING : status === 429 ? ErrorKind.BLOCKED : ErrorKind.OTHER;
      return new AppError(kind, detail, status >= 500, status);
    }
    if (status === 404 || status === 405) {
      return new AppError(ErrorKind.UNSUPPORTED, 'NAS 服务端版本较旧，不支持此功能', false, status);
    }
    return new AppError(ErrorKind.NETWORK, `NAS 返回 HTTP ${status}`, status >= 500, status);
  }
}

/** 只接受 /api/xtok/ 下的相对路径，防止服务端数据把令牌或请求引到别处 */
export function absoluteNasUrl(base: string, path: string): string {
  if (base.length === 0 || !path.startsWith(`${PREFIX}/`) || path.includes('..') ||
    parseUrl(`${base}${path}`) === null) {
    return '';
  }
  return `${base}${path}`;
}

export const nasApi: NasApi = new NasApi();