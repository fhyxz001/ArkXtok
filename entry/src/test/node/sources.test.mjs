/** 导入插件后由手机直接取流：走完服务层的请求、解析、分页、原帖查询与站点限流。 */
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { fixture, load } from './loader.mjs';
import { rcpTest } from './kits/@kit.RemoteCommunicationKit.mjs';

const root = mkdtempSync(join(tmpdir(), 'arkxtok-src-')).replaceAll('\\', '/');
globalThis.NavPathStack = class { clear() {} pushPathByName() {} pop() {} size() { return 0; } };
(await load('common/AppContext')).initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const { plugins } = await load('service/Plugins');
const { sources } = await load('service/Sources');
const { firstCursor } = await load('model/Feed');

const pluginText = (name) => readFileSync(new URL(`../../../../plugins/${name}.json`, import.meta.url), 'utf8');
const query = { range: '', sort: '', category: '' };
const seen = [];
let mode = 'ok';
let server;

before(async () => {
  server = http.createServer((request, reply) => {
    const host = request.headers.host.split(':')[0];
    seen.push(`${host}${request.url}`);
    const send = (status, type, body, headers = {}) => { reply.writeHead(status, { 'Content-Type': type, ...headers }); reply.end(body); };
    if (mode === 'blocked') return send(403, 'text/html', 'no');
    if (host === 'twiclip.app' && request.url.startsWith('/api/clips')) return send(200, 'application/json', fixture('twiclip.json'));
    if (host === 'twiclip.app') return send(302, 'text/plain', '', { Location: 'https://x.com/example_one/status/1900000000000000001' });
    if (mode === 'huge') return send(200, 'text/html', '<p>'.repeat(1024 * 1024));
    return request.url === '/' ? send(200, 'text/html', fixture('sfmcompile-page.html')) : send(404, 'text/html', 'no');
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  rcpTest.route = (url) => ['twiclip.app', 'sfmcompile.club'].includes(url.hostname) ?
    new URL(url.pathname + url.search, `http://127.0.0.1:${server.address().port}`) : new URL('http://127.0.0.1:1/');
  sources.start();
  await plugins.load();
  sources.ready();
});
after(() => { server.close(); server.closeAllConnections(); });

const source = (id) => sources.list.find((item) => item.id === id);

test('导入后立即出现在数据源列表，停用后隐藏但保留', async () => {
  for (const name of ['twiclip', 'sfmcompile']) {
    await plugins.install(plugins.previewText(pluginText(name)));
  }
  assert.deepEqual(sources.list.map((item) => item.id), ['twiclip', 'sfmcompile']);
  await plugins.setEnabled('twiclip', false);
  assert.deepEqual([sources.list.length, plugins.installed.length], [1, 2]);
  await assert.rejects(sources.fetchPage({ ...source('sfmcompile'), id: 'twiclip' }, query, firstCursor('1')), (e) => e.kind === 'missing');
  await plugins.setEnabled('twiclip', true);
});

test('JSON 源：按声明请求与分页，原帖从跳转地址取得', async () => {
  const page = await sources.fetchPage(source('twiclip'), { ...query, range: 'daily' }, firstCursor('1'));
  assert.ok(seen.at(-1).startsWith('twiclip.app/api/clips?board=1d&'), seen.at(-1));
  assert.ok(page.items.length > 0);
  const count = seen.length;
  await sources.fetchPage(source('twiclip'), { ...query, range: 'daily' }, firstCursor('1'));
  assert.equal(seen.length, count, '短时间内重复打开使用缓存');
  const video = page.items.find((item) => item.sourceUrl.length === 0 && sources.canResolveLinks(item));
  const links = await sources.resolveLinks(video);
  assert.deepEqual([links.sourceUrl, links.author], ['https://x.com/example_one/status/1900000000000000001', 'example_one']);
  assert.deepEqual([sources.resolved.id, sources.resolved.author], [video.id, 'example_one']);
});

test('HTML 源：提取条目，没有下一页时正常结束，过大的页面报错', async () => {
  const first = await sources.fetchPage(source('sfmcompile'), { ...query, range: 'newest' }, firstCursor('1'));
  assert.equal(first.items[0].id, 'sfmcompile_sample-post-1');
  const second = await sources.fetchPage(source('sfmcompile'), { ...query, range: 'newest' }, { ...first.next, page: 2 });
  assert.deepEqual([second.items.length, second.hasNext], [0, false]);
  mode = 'huge';
  await assert.rejects(sources.fetchPage(source('sfmcompile'), { ...query, range: 'newest' }, firstCursor('1'), true), (e) => /[\u4e00-\u9fff]/.test(e.message));
});

test('被站点限制后暂停请求，换代理后恢复', async () => {
  mode = 'blocked';
  const fetch = () => sources.fetchPage(source('sfmcompile'), { ...query, range: 'newest' }, firstCursor('1'), true);
  await assert.rejects(fetch(), (e) => e.kind === 'blocked');
  const count = seen.length;
  await assert.rejects(fetch(), /已暂停请求/);
  assert.equal(seen.length, count, '暂停期间不再发请求');
  mode = 'ok';
  sources.resetGates();
  assert.ok((await fetch()).items.length > 0);
});
