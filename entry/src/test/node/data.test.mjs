import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import http from 'node:http';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { load } from './loader.mjs';
import { rcpTest } from './kits/@kit.RemoteCommunicationKit.mjs';
import { assetTest } from './kits/@kit.AssetStoreKit.mjs';

const root = mkdtempSync(join(tmpdir(), 'arkxtok-')).replaceAll('\\', '/');
const { initAppContext } = await load('common/AppContext');
initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const net = await load('data/Http');
const files = await load('data/Files');
const secrets = await load('data/Secrets');
const { database } = await load('data/Database');
const { CancelToken, SerialQueue, forEachLimit, delay } = await load('common/Async');

let server;
const seen = [];
before(async () => {
  server = http.createServer((request, reply) => {
    seen.push({ url: request.url, host: request.headers.host, auth: request.headers.authorization, method: request.method });
    const go = (location, status = 302) => { reply.writeHead(status, { Location: location }); reply.end(); };
    const routes = {
      '/ok': () => { reply.setHeader('X-Test', 'A'); reply.end('你好'); },
      '/big': () => reply.end('x'.repeat(300000)),
      '/to-cdn': () => go('https://cdn.invalid/ok'),
      '/to-lan': () => go('http://192.168.1.1/admin'),
      '/to-evil': () => go('https://evil.invalid/ok'),
      '/loop': () => go('/loop'),
      '/to-cdn-page': () => { reply.writeHead(302, { Location: 'https://cdn.invalid/ok', 'Content-Type': 'text/html' }); reply.end('<h1>moved</h1>'.repeat(50)); },
      '/to-evil-page': () => { reply.writeHead(302, { Location: 'https://evil.invalid/ok', 'Content-Type': 'text/html' }); reply.end('<h1>moved</h1>'.repeat(50)); },
      '/long-page': () => { reply.setHeader('Content-Type', 'text/html'); reply.end('x'.repeat(300000)); },
      '/slow': () => setTimeout(() => reply.end('late'), 3000).unref(),
      '/missing': () => { reply.statusCode = 404; reply.end('no'); }
    };
    (routes[request.url] ?? routes['/missing'])();
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  // 所有 .invalid 域名都指向本地假服务器
  rcpTest.route = (url) => url.hostname.endsWith('.invalid') ? new URL(url.pathname + url.search, `http://127.0.0.1:${server.address().port}`) : url;
});
after(() => server.close());

const hosts = ['https://site.invalid/', 'https://cdn.invalid/'];
const options = (extra = {}) => Object.assign(net.httpOptions((url) => hosts.some((host) => url.startsWith(host))), extra);

test('读取文本并规范响应头', async () => {
  const reply = await net.httpFetch('https://site.invalid/ok', options());
  assert.equal(reply.status, 200);
  assert.equal(reply.headers['x-test'], 'A');
  assert.equal(net.replyText(reply), '你好');
  assert.equal(rcpTest.requests.at(-1).configuration.transfer.autoRedirect, false);
  assert.equal(rcpTest.requests.at(-1).configuration.proxy, 'system');
});

test('重定向逐跳校验，跨来源去掉账号', async () => {
  seen.length = 0;
  const reply = await net.httpFetch('https://site.invalid/to-cdn', options({ maxRedirects: 3, headers: { Authorization: 'Bearer secret' } }));
  assert.equal(reply.url, 'https://cdn.invalid/ok');
  assert.deepEqual(seen.map((item) => [item.host, item.auth]), [['site.invalid', 'Bearer secret'], ['cdn.invalid', undefined]]);
  await assert.rejects(net.httpFetch('https://site.invalid/to-evil', options({ maxRedirects: 3 })), /不允许/);
  await assert.rejects(net.httpFetch('https://site.invalid/to-lan', options({ maxRedirects: 3 })), /不安全|不允许/);
  await assert.rejects(net.httpFetch('https://site.invalid/loop', options({ maxRedirects: 3 })), /次数过多/);
  assert.ok(!seen.some((item) => item.host === 'evil.invalid' || item.url === '/admin'));
  // 不允许跳转时原样返回，由调用方判断
  assert.equal((await net.httpFetch('https://site.invalid/to-evil', options())).status, 302);
});

test('起始地址不合规时不发请求', async () => {
  seen.length = 0;
  await assert.rejects(net.httpFetch('https://evil.invalid/ok', options()), /允许范围/);
  await assert.rejects(net.httpFetch('file:///etc/passwd', options({ check: () => true })), /允许范围/);
  assert.equal(seen.length, 0);
});

test('超过上限立即中断', async () => {
  await assert.rejects(net.httpFetch('https://site.invalid/big', options({ maxBytes: 1000 })), /过大/);
});

test('只解析跳转，不下载正文', async () => {
  const reply = await net.httpResolve('https://site.invalid/to-cdn', options({ maxRedirects: 3 }));
  assert.equal(reply.url, 'https://cdn.invalid/ok');
  const big = await net.httpResolve('https://site.invalid/big', options());
  assert.equal(big.status, 200);
  assert.equal(big.body.byteLength, 0);
});

test('跳转页与错误页带正文时，状态与校验仍然准确', async () => {
  const moved = await net.httpResolve('https://site.invalid/to-cdn-page', options({ maxRedirects: 3 }));
  assert.equal(moved.url, 'https://cdn.invalid/ok');
  await assert.rejects(net.httpResolve('https://site.invalid/to-evil-page', options({ maxRedirects: 3 })), /不允许/);
  assert.equal((await net.httpResolve('https://site.invalid/missing', options())).status, 404);
  await assert.rejects(net.httpResolve('https://site.invalid/long-page', options()), /不是视频/);
  const path = `${files.cacheDir('download')}/moved.bin`;
  await net.httpDownload('https://site.invalid/to-cdn-page', path, options({ maxRedirects: 3 }), () => {});
  assert.equal(readFileSync(path, 'utf8'), '你好', '跳转页的内容不能残留在文件里');
});

test('边下载边计算校验值', async () => {
  const digest = await net.httpSha256('https://site.invalid/big', options({ maxBytes: 1e6 }));
  assert.deepEqual([digest.status, digest.bytes], [200, 300000]);
  assert.equal(digest.sha256, createHash('sha256').update('x'.repeat(300000)).digest('hex'));
});

test('取消与超时', async () => {
  const token = new CancelToken();
  const pending = net.httpFetch('https://site.invalid/slow', options({ token }));
  setTimeout(() => token.cancel(), 30);
  await assert.rejects(pending, (e) => e.kind === 'canceled');
  await assert.rejects(net.httpFetch('https://site.invalid/ok', options({ token })), (e) => e.kind === 'canceled');
  await assert.rejects(net.httpFetch('https://site.invalid/slow', options({ totalMs: 50 })), (e) => e.kind === 'network' && e.retryable && /超时/.test(e.message));
});

test('代理只用于外网，NAS 直连', async () => {
  net.setHttpProxy('http://127.0.0.1:7890');
  await net.httpFetch('https://site.invalid/ok', options());
  assert.deepEqual(rcpTest.requests.at(-1).configuration.proxy, { url: 'http://127.0.0.1:7890', createTunnel: 'auto' });
  await net.httpFetch('https://site.invalid/ok', options({ direct: true }));
  assert.equal(rcpTest.requests.at(-1).configuration.proxy, 'no-proxy');
  net.setHttpProxy('');
});

test('下载到文件并报告进度', async () => {
  const path = `${files.cacheDir('download')}/a.bin`;
  const ticks = [];
  const reply = await net.httpDownload('https://site.invalid/big', path, options({ maxBytes: 1e6 }), (done, total) => ticks.push([done, total]));
  assert.equal(reply.bytes, 300000);
  assert.equal(files.fileSize(path), 300000);
  assert.equal(ticks.at(-1)[0], 300000);
  const small = `${files.cacheDir('download')}/b.bin`;
  await assert.rejects(net.httpDownload('https://site.invalid/big', small, options({ maxBytes: 1000 }), () => {}), /过大/);
  assert.ok(await files.removeFile(small));
  assert.ok(await files.removeFile(small));
});

test('原子写入不会留下半个文件', async () => {
  const path = `${files.dataDir('state')}/a.json`;
  assert.equal(await files.readTextOrNull(path), null);
  await files.writeTextAtomic(path, '{"a":1}');
  await files.writeTextAtomic(path, '{}');
  assert.equal(readFileSync(path, 'utf8'), '{}');
  writeFileSync(`${path}.tmp`, 'broken');
  assert.equal(await files.readTextOrNull(path), '{}');
});

test('密码绑定地址，地址变了就读不到', async () => {
  await secrets.saveSecret('nas', 'http://192.168.1.10', '密码 123');
  assert.equal(await secrets.loadSecret('nas', 'http://192.168.1.10'), '密码 123');
  assert.equal(await secrets.loadSecret('nas', 'http://192.168.1.11'), '');
  assert.ok([...assetTest.items.values()].every((value) => !Buffer.from(value).toString().includes('192.168')));
  await secrets.saveSecret('nas', 'x', '');
  assert.equal(await secrets.loadSecret('nas', 'x'), '');
  await secrets.removeSecret('nas');
});

test('数据库事务失败时全部回滚', async () => {
  const insert = 'INSERT INTO likes(key, video, liked_at) VALUES(?,?,?)';
  await database.run(insert, ['a', '{}', 1]);
  await assert.rejects(database.batch([{ sql: insert, args: ['b', '{}', 2] }, { sql: insert, args: ['a', '{}', 3] }]), /写入失败/);
  await database.run(insert, ['c', '{}', 4]);
  const rows = await database.query('SELECT key FROM likes ORDER BY key', []);
  assert.deepEqual(rows.map((row) => row.key), ['a', 'c']);
});

test('串行队列与并发限制', async () => {
  const queue = new SerialQueue();
  const order = [];
  const first = queue.run(async () => { await delay(20); order.push(1); });
  const second = queue.run(async () => { order.push(2); throw new Error('x'); });
  const third = queue.run(async () => order.push(3));
  await first;
  await assert.rejects(second);
  await third;
  assert.deepEqual(order, [1, 2, 3]);
  await delay(0);
  assert.equal(queue.busy, false);
  let running = 0;
  let peak = 0;
  await forEachLimit([...Array(10).keys()], 3, async () => { peak = Math.max(peak, ++running); await delay(5); running--; });
  assert.equal(peak, 3);
});