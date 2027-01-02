/**
 * 唯一的 HTTP 出口，基于 Remote Communication Kit。
 *
 * 不使用系统 http 模块，是因为它在 API 12 上无法关闭自动重定向，也不支持 WebDAV 的自定义方法。
 * 这里关闭自动重定向，由 check 逐跳校验目标地址；跨来源跳转时去掉 Authorization；响应超过上限立即中断。
 */
import { rcp } from '@kit.RemoteCommunicationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppError, ErrorKind } from '../common/AppError';
import { canceledError, CancelToken } from '../common/Async';
import { parseUrl, resolveLocation, sameOrigin, UrlParts } from '../common/Url';

export const DESKTOP_UA: string = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';
export const APP_UA: string = 'ArkXtok/1.0';

const MB: number = 1024 * 1024;
/** 探测地址时最多读取的内容 */
const PROBE_BYTES: number = 64 * 1024;

export interface HttpOptions {
  method: string;
  headers: Record<string, string>;
  /** 空字符串表示没有请求体 */
  body: string;
  /** 上传的本地文件；空字符串表示没有 */
  uploadPath: string;
  maxBytes: number;
  connectMs: number;
  /** 整个传输的时限 */
  totalMs: number;
  /** 局域网与 NAS 直连，不走应用代理和系统代理 */
  direct: boolean;
  /** 为空时使用应用当前的代理设置；测试代理时指定地址，或用 no-proxy 表示直连 */
  proxy: string;
  maxRedirects: number;
  /** 起始地址与每一跳重定向都必须通过，否则不会发出请求 */
  check: (url: string) => boolean;
  token: CancelToken | null;
}

export interface HttpReply {
  status: number;
  /** 键名全部小写 */
  headers: Record<string, string>;
  /** 最终地址 */
  url: string;
  bytes: number;
  body: ArrayBuffer;
}

export interface HttpDigest {
  status: number;
  bytes: number;
  /** 小写十六进制 */
  sha256: string;
}

/** 应用内代理地址，空字符串表示跟随系统。由 service/Proxy.ets 写入 */
class HttpState {
  proxyUrl: string = '';
  session: rcp.Session | null = null;
}

const state: HttpState = new HttpState();

export function setHttpProxy(url: string): void {
  state.proxyUrl = url;
}

export function httpOptions(check: (url: string) => boolean): HttpOptions {
  return {
    method: 'GET',
    headers: {},
    body: '',
    uploadPath: '',
    maxBytes: 2 * MB,
    connectMs: 10000,
    totalMs: 30000,
    direct: false,
    proxy: '',
    maxRedirects: 0,
    check: check,
    token: null
  };
}

/** 发送请求并把响应读进内存。任何 HTTP 状态都会正常返回，由调用方判断 */
export async function httpFetch(url: string, options: HttpOptions): Promise<HttpReply> {
  const sink: MemorySink = new MemorySink(options.maxBytes);
  const reply: HttpReply = await follow(url, options, sink);
  reply.body = sink.join();
  return reply;
}

/**
 * 下载到文件。错误页也会写进文件，调用方必须检查 status，并在失败或取消时删除文件。
 * onProgress 的 total 未知时为 -1。
 */
export async function httpDownload(url: string, path: string, options: HttpOptions,
  onProgress: (received: number, total: number) => void): Promise<HttpReply> {
  const file: fileIo.File = await fileIo.open(path,
    fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  const sink: FileSink = new FileSink(file.fd, options.maxBytes, onProgress);
  try {
    const reply: HttpReply = await follow(url, options, sink);
    await fileIo.fsync(file.fd);
    return reply;
  } finally {
    fileIo.closeSync(file);
  }
}

/** 读取全部内容并计算 SHA-256，不写入文件；用于上传后回读校验 */
export async function httpSha256(url: string, options: HttpOptions): Promise<HttpDigest> {
  const sink: DigestSink = new DigestSink(options.maxBytes);
  const reply: HttpReply = await follow(url, options, sink);
  return { status: reply.status, bytes: reply.bytes, sha256: sink.finish() };
}

/**
 * 只跟随重定向，返回不再跳转的最终地址，不下载内容。
 * 用于把需要跳转的视频地址交给播放器或系统下载之前逐跳校验。
 */
export async function httpResolve(url: string, options: HttpOptions): Promise<HttpReply> {
  options.headers['Range'] = 'bytes=0-0';
  const sink: ProbeSink = new ProbeSink();
  return follow(url, options, sink);
}

export function replyText(reply: HttpReply): string {
  return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(reply.body));
}

export function basicAuth(username: string, password: string): string {
  const bytes: Uint8Array = new util.TextEncoder().encodeInto(`${username}:${password}`);
  return `Basic ${new util.Base64Helper().encodeToStringSync(bytes)}`;
}

/** Content-Range 或 Content-Length 给出的完整大小；未知返回 -1 */
export function replyTotal(reply: HttpReply): number {
  const range: string = reply.headers['content-range'] ?? '';
  const match: RegExpExecArray | null = new RegExp('/(\\d+)\\s*$').exec(range);
  if (match !== null) {
    return Number(match[1]);
  }
  const length: string = reply.headers['content-length'] ?? '';
  return reply.status === 200 && new RegExp('^\\d+$').test(length) ? Number(length) : -1;
}

export function toHex(bytes: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

// ── 内部实现 ──

/** 响应体的去处。返回 false 表示不再需要，立即中断 */
interface Sink {
  /** 读到足够内容后主动中断算成功 */
  stopsEarly: boolean;
  reset(headers: Record<string, string>): void;
  write(data: ArrayBuffer): boolean;
  size(): number;
}

class MemorySink implements Sink {
  stopsEarly: boolean = false;
  private readonly limit: number;
  private chunks: ArrayBuffer[] = [];
  private total: number = 0;

  constructor(limit: number) {
    this.limit = limit;
  }

  reset(_headers: Record<string, string>): void {
    this.chunks = [];
    this.total = 0;
  }

  write(data: ArrayBuffer): boolean {
    this.total += data.byteLength;
    if (this.total > this.limit) {
      return false;
    }
    // 系统可能复用回调里的缓冲区，必须复制。
    this.chunks.push(data.slice(0));
    return true;
  }

  size(): number {
    return this.total;
  }

  join(): ArrayBuffer {
    const out: Uint8Array = new Uint8Array(this.total);
    let offset: number = 0;
    for (const chunk of this.chunks) {
      out.set(new Uint8Array(chunk), offset);
      offset += chunk.byteLength;
    }
    return out.buffer as ArrayBuffer;
  }
}

class FileSink implements Sink {
  stopsEarly: boolean = false;
  private readonly fd: number;
  private readonly limit: number;
  private readonly onProgress: (received: number, total: number) => void;
  private offset: number = 0;
  private expected: number = -1;

  constructor(fd: number, limit: number, onProgress: (received: number, total: number) => void) {
    this.fd = fd;
    this.limit = limit;
    this.onProgress = onProgress;
  }

  reset(headers: Record<string, string>): void {
    // 重定向响应可能带有内容，不能留在最终文件里。
    fileIo.truncateSync(this.fd, 0);
    this.offset = 0;
    const length: string = headers['content-length'] ?? '';
    this.expected = new RegExp('^\\d+$').test(length) ? Number(length) : -1;
  }

  write(data: ArrayBuffer): boolean {
    if (this.offset + data.byteLength > this.limit) {
      return false;
    }
    let written: number = 0;
    while (written < data.byteLength) {
      const part: ArrayBuffer = written === 0 ? data : data.slice(written);
      const count: number = fileIo.writeSync(this.fd, part, { offset: this.offset + written });
      if (count <= 0) {
        throw new AppError(ErrorKind.STORAGE, '写入失败，请检查存储空间');
      }
      written += count;
    }
    this.offset += data.byteLength;
    this.onProgress(this.offset, this.expected);
    return true;
  }

  size(): number {
    return this.offset;
  }
}

class DigestSink implements Sink {
  stopsEarly: boolean = false;
  private readonly limit: number;
  private digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  private total: number = 0;

  constructor(limit: number) {
    this.limit = limit;
  }

  reset(_headers: Record<string, string>): void {
    this.digest = cryptoFramework.createMd('SHA256');
    this.total = 0;
  }

  write(data: ArrayBuffer): boolean {
    this.total += data.byteLength;
    if (this.total > this.limit) {
      return false;
    }
    if (data.byteLength > 0) {
      this.digest.updateSync({ data: new Uint8Array(data) });
    }
    return true;
  }

  size(): number {
    return this.total;
  }

  finish(): string {
    return toHex(this.digest.digestSync().data);
  }
}

/**
 * 只关心状态与响应头。响应头回调里没有状态码，中断后就无从得知，
 * 所以先把跳转页、错误页这类小响应读完；只有明显是文件内容时才中断。
 */
class ProbeSink implements Sink {
  stopsEarly: boolean = true;
  private total: number = 0;

  reset(_headers: Record<string, string>): void {
    this.total = 0;
  }

  write(data: ArrayBuffer): boolean {
    this.total += data.byteLength;
    return this.total <= PROBE_BYTES;
  }

  size(): number {
    return this.total;
  }
}

async function follow(url: string, options: HttpOptions, sink: Sink): Promise<HttpReply> {
  let current: string = url;
  const headers: Record<string, string> = {};
  for (const name of Object.keys(options.headers)) {
    headers[name] = options.headers[name];
  }
  for (let hop = 0; ; hop++) {
    const target: UrlParts | null = parseUrl(current);
    if (target === null || !options.check(current)) {
      throw new AppError(ErrorKind.FORMAT, hop === 0 ? '地址不在允许范围内' : '跳转到了不允许的地址，已停止');
    }
    const reply: HttpReply = await send(current, headers, options, sink);
    const location: string = reply.headers['location'] ?? '';
    if (reply.status < 300 || reply.status >= 400 || location.length === 0 || options.maxRedirects === 0) {
      return reply;
    }
    if (hop >= options.maxRedirects) {
      throw new AppError(ErrorKind.NETWORK, '重定向次数过多');
    }
    const next: string = resolveLocation(current, location);
    const nextParts: UrlParts | null = parseUrl(next);
    if (nextParts === null || (target.scheme === 'https' && nextParts.scheme !== 'https')) {
      throw new AppError(ErrorKind.FORMAT, '跳转到了不安全的地址，已停止');
    }
    if (!sameOrigin(target, nextParts)) {
      dropCredentials(headers);
    }
    current = next;
  }
}

/** 账号信息绝不带到其他来源 */
function dropCredentials(headers: Record<string, string>): void {
  for (const name of Object.keys(headers)) {
    if (name.toLowerCase() === 'authorization') {
      headers[name] = '';
    }
  }
}

async function send(url: string, headers: Record<string, string>, options: HttpOptions, sink: Sink): Promise<HttpReply> {
  const token: CancelToken | null = options.token;
  if (token !== null) {
    token.check();
  }
  const outgoing: Record<string, string> = {};
  for (const name of Object.keys(headers)) {
    if (headers[name].length > 0) {
      outgoing[name] = headers[name];
    }
  }
  if (!Object.keys(outgoing).some((name: string): boolean => name.toLowerCase() === 'user-agent')) {
    outgoing['User-Agent'] = options.direct ? APP_UA : DESKTOP_UA;
  }
  let content: rcp.RequestContent | undefined = undefined;
  if (options.uploadPath.length > 0) {
    content = new rcp.UploadFromFile(options.uploadPath);
  } else if (options.body.length > 0) {
    content = options.body;
  }
  const session: rcp.Session = openSession();
  const request: rcp.Request = new rcp.Request(url, options.method, outgoing as rcp.RequestHeaders, content);
  let received: Record<string, string> = {};
  let failure: AppError | null = null;
  let stopped: boolean = false;
  let started: boolean = false;
  const begin: (incoming: Record<string, string>) => void = (incoming: Record<string, string>): void => {
    if (!started) {
      started = true;
      received = incoming;
      try {
        sink.reset(incoming);
      } catch (e) {
        stopped = true;
        failure = new AppError(ErrorKind.STORAGE, '写入失败，请检查存储空间');
      }
    }
  };
  request.configuration = {
    transfer: {
      autoRedirect: false,
      timeout: { connectMs: options.connectMs, transferMs: options.totalMs }
    },
    proxy: proxyFor(options),
    tracing: {
      httpEventsHandler: {
        onHeaderReceive: (incoming: rcp.ResponseHeaders): void => begin(lowerHeaders(incoming)),
        onDataReceive: (data: ArrayBuffer): number => {
          if (stopped) {
            return data.byteLength;
          }
          begin(received);
          try {
            stopped = !sink.write(data);
          } catch (e) {
            stopped = true;
            failure = e instanceof AppError ? e : new AppError(ErrorKind.STORAGE, '写入失败，请检查存储空间');
          }
          if (stopped) {
            session.cancel(request);
          }
          return data.byteLength;
        }
      }
    }
  };
  const release: () => void = token === null ? (): void => {
  } : token.onCancel((): void => session.cancel(request));
  try {
    const response: rcp.Response = await session.fetch(request);
    checkStopped(stopped, failure, sink, token);
    const finalHeaders: Record<string, string> = lowerHeaders(response.headers);
    begin(finalHeaders);
    return { status: response.statusCode, headers: finalHeaders, url: url, bytes: sink.size(), body: new ArrayBuffer(0) };
  } catch (e) {
    checkStopped(stopped, failure, sink, token);
    if (stopped && sink.stopsEarly) {
      const type: string = received['content-type'] ?? '';
      if (received['location'] !== undefined || type.startsWith('text/')) {
        throw new AppError(ErrorKind.NETWORK, '服务器返回的不是视频，链接可能已失效', true);
      }
      return { status: 200, headers: received, url: url, bytes: 0, body: new ArrayBuffer(0) };
    }
    throw e instanceof AppError ? e : networkError(e as BusinessError, options.direct);
  } finally {
    release();
  }
}

function checkStopped(stopped: boolean, failure: AppError | null, sink: Sink, token: CancelToken | null): void {
  if (token !== null && token.canceled) {
    throw canceledError();
  }
  if (failure !== null) {
    throw failure;
  }
  if (stopped && !sink.stopsEarly) {
    throw new AppError(ErrorKind.FORMAT, '返回的内容过大，已停止');
  }
}

function openSession(): rcp.Session {
  if (state.session === null) {
    state.session = rcp.createSession();
  }
  return state.session;
}

function proxyFor(options: HttpOptions): rcp.ProxyConfiguration {
  if (options.direct || options.proxy === 'no-proxy') {
    return 'no-proxy';
  }
  const url: string = options.proxy.length > 0 ? options.proxy : state.proxyUrl;
  return url.length > 0 ? { url: url, createTunnel: 'auto' } : 'system';
}

function lowerHeaders(source: rcp.ResponseHeaders): Record<string, string> {
  const headers: Record<string, string | string[] | undefined> = source as Record<string, string | string[] | undefined>;
  const out: Record<string, string> = {};
  for (const name of Object.keys(headers)) {
    const value: string | string[] | undefined = headers[name];
    if (value !== undefined) {
      out[name.toLowerCase()] = typeof value === 'string' ? value : value.join(', ');
    }
  }
  return out;
}

/** RCP 的错误码是 1007900000 加上 curl 错误码 */
function networkError(error: BusinessError, direct: boolean): AppError {
  const code: number = error.code - 1007900000;
  const target: string = direct ? 'NAS' : '服务器';
  if (code === 6 || code === 5) {
    return new AppError(ErrorKind.NETWORK, code === 5 ? '代理地址无法解析' : `找不到${target}，请检查地址与网络`, true);
  }
  if (code === 7) {
    return new AppError(ErrorKind.NETWORK, `无法连接${target}，请检查网络${direct ? '和端口' : '或代理设置'}`, true);
  }
  if (code === 28) {
    return new AppError(ErrorKind.NETWORK, `连接${target}超时，请稍后重试`, true);
  }
  if (code === 35 || code === 51 || code === 58 || code === 59 || code === 60 || code === 77) {
    return new AppError(ErrorKind.NETWORK, '安全连接失败，请检查证书、系统时间或代理');
  }
  return new AppError(ErrorKind.NETWORK, '网络连接失败，请稍后重试', true);
}
