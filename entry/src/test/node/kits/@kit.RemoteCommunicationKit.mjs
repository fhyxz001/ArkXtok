/** 用 Node 的 http 模拟 rcp：不跟随重定向，错误码按「1007900000 + curl 错误码」给出 */
import http from 'node:http';
import { readFileSync } from 'node:fs';

class UploadFromFile { constructor(path) { this.path = path; } }
class Request {
  constructor(url, method = 'GET', headers = {}, content = undefined) {
    Object.assign(this, { url, method, headers, content, configuration: undefined });
  }
}

/** 测试可以读取最近的请求配置，并把 .invalid 域名指到本地假服务器 */
export const rcpTest = { requests: [], route: null };

const failure = (curl) => Object.assign(new Error('rcp'), { code: 1007900000 + curl });

class Session {
  active = new Map();
  fetch(request) {
    rcpTest.requests.push(request);
    return new Promise((resolve, reject) => {
      const config = request.configuration ?? {};
      const events = config.tracing?.httpEventsHandler ?? {};
      const original = new URL(request.url);
      const routed = rcpTest.route?.(original) ?? original;
      const body = request.content instanceof UploadFromFile ? readFileSync(request.content.path) : request.content;
      const outgoing = http.request(routed, { method: request.method, headers: { ...request.headers, Host: original.host } }, (reply) => {
        events.onHeaderReceive?.(reply.headers);
        const chunks = [];
        reply.on('data', (chunk) => {
          const copy = chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength);
          if (events.onDataReceive) { events.onDataReceive(copy); } else { chunks.push(chunk); }
        });
        reply.on('end', () => { this.active.delete(request); resolve({ statusCode: reply.statusCode, headers: reply.headers, body: Buffer.concat(chunks).buffer }); });
        reply.on('error', () => reject(failure(56)));
      });
      const timer = setTimeout(() => outgoing.destroy(failure(28)), config.transfer?.timeout?.transferMs ?? 60000);
      outgoing.on('close', () => clearTimeout(timer));
      outgoing.on('error', (e) => reject(typeof e.code === 'number' ? e : failure(e.code === 'ENOTFOUND' ? 6 : 7)));
      this.active.set(request, () => { outgoing.destroy(failure(992)); reject(failure(992)); });
      outgoing.end(body);
    });
  }
  cancel(request) { const stop = this.active.get(request); this.active.delete(request); stop?.(); }
  close() {}
}
export const rcp = { Request, UploadFromFile, createSession: () => new Session() };