/**
 * 服务层联动：用一台本地假 NAS（Xtok 服务 + WebDAV + OpenList）走完
 * 连接、配对、校正端口、换 IP、浏览、离线、上传、派单、中转、同步与下载。
 */
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import http from 'node:http';
import { mkdtempSync, existsSync, readFileSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { load } from './loader.mjs';
import { rcpTest } from './kits/@kit.RemoteCommunicationKit.mjs';
import { networkTest } from './kits/@kit.NetworkKit.mjs';
import { agentTest } from './kits/@kit.BasicServicesKit.mjs';

globalThis.NavPathStack = class { clear() {} pushPathByName() {} pop() {} size() { return 0; } };
const root = mkdtempSync(join(tmpdir(), 'arkxtok-svc-')).replaceAll('\\', '/');
(await load('common/AppContext')).initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const { nasHub } = await load('service/NasHub');
const { nasServer, NasLibraryPager } = await load('service/NasServer');
const { nasFiles, NasBrowser } = await load('service/NasFiles');
const { sources } = await load('service/Sources');
const { feeds } = await load('service/Feeds');
const { playback, Playback } = await load('service/Playback');
const { downloads } = await load('service/Downloads');
const { localVideos } = await load('service/LocalVideos');
const { records } = await load('service/Records');
const { likes } = await load('service/Likes');
const { library } = await load('service/Library');
const { watchHistory } = await load('service/WatchHistory');
const { settings } = await load('service/Settings');
const { sync } = await load('service/Sync');
const { proxy } = await load('service/Proxy');
const { network } = await load('service/Network');
const { notices } = await load('common/Notices');
const { newVideo } = await load('model/Video');

const TOKEN = 'xt_device_token_0123456789';
const VIDEO = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypisom'), Buffer.alloc(200000, 7)]);
const nas = {
  code: '123456', account: 'me:密码', seen: [], dav: new Map([['video/电影/第1集.mp4', VIDEO]]), tasks: [], changes: [], pushed: [],
  feed: [], existing: {}, services: { webdav: { port: 5005, tls: false, base_path: '/video' }, openlist: null, smb: null }, later: 0
};
const sent = (path) => nas.seen.filter((item) => item.path.startsWith(path));
const until = async (check, what = check) => {
  for (let i = 0; i < 600 && !check(); i++) await new Promise((resolve) => setTimeout(resolve, 5));
  assert.ok(check(), `等待超时：${what}`);
};

function media(reply, request) {
  const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
  const from = range ? Number(range[1]) : 0;
  const to = range?.[2] ? Math.min(Number(range[2]), VIDEO.length - 1) : VIDEO.length - 1;
  reply.writeHead(range ? 206 : 200, { 'Content-Type': 'video/mp4', 'Content-Length': to - from + 1, 'Content-Range': `bytes ${from}-${to}/${VIDEO.length}` });
  reply.end(VIDEO.subarray(from, to + 1));
}

const api = {
  'GET /hello': () => ({ service: 'xtok-nas', version: 1, api_level: 2, name: '家里的 NAS', enabled: true, pairing: true }),
  'POST /pair': (body) => body.code === nas.code ? { token: TOKEN, device_id: 'd1', name: '家里的 NAS' } : [403, { detail: '配对码错误' }],
  'GET /capabilities': () => ({ version: 1, api_level: 2, name: '家里的 NAS', sources: ['pektino', 'twiclip'], max_batch: 2, services: nas.services,
    features: ['batch', 'progress', 'cancel', 'retry', 'delete', 'library', 'library_delete', 'exists', 'feed', 'relay', 'sync', 'status', 'run_now'] }),
  'GET /sources': () => ({ default: 'pektino', sources: [{ id: 'pektino', label: 'Pektino', note: '', ranges: [
    { id: 'daily', label: '日榜', group: 'rank', sortable: true }, { id: 'random', label: '随机', group: 'discover', sortable: false }],
  sorts: [{ id: 'default', label: '默认' }, { id: 'pv', label: '播放' }], categories: [] }] }),
  'GET /feed': () => ({ items: nas.feed, page: 1, has_next: false }),
  'GET /downloads': () => ({ tasks: nas.tasks, counts: {} }),
  'POST /downloads': (body) => [202, { id: body.video_id, title: body.title, source: body.source, status: 'success', playable: true, media_key: 'k'.repeat(24), origin: 'app' }],
  'POST /downloads/batch': (body) => ({ results: body.items.map((item) => ({ video_id: item.video_id, ok: item.video_id !== 'bad', error: item.video_id === 'bad' ? '地址不合法' : '' })) }),
  'POST /exists': (body) => ({ existing: Object.fromEntries(body.ids.filter((id) => nas.existing[id]).map((id) => [id, nas.existing[id]])) }),
  'POST /relay/sign': (body) => ({ urls: Object.fromEntries(body.urls.map((url) => [url, `/api/xtok/relay?u=${encodeURIComponent(url)}&sig=1`])) }),
  'GET /library': () => ({ items: [{ key: 'm'.repeat(24), id: '555', title: '库', size: VIDEO.length, stream_url: '/api/xtok/media/file/x?sig=1', cover_url: '/api/xtok/media/cover/x?sig=1' },
    { key: '../x', id: '6' }, { key: 'n'.repeat(24), id: '7', stream_url: 'http://evil.example/x' }], page: 1, has_next: false, total: 3 }),
  'POST /sync': (body) => { nas.pushed.push(...body.changes); const out = nas.changes; nas.changes = []; return { cursor: body.cursor + 1, changes: out, has_more: false, rejected: [] }; }
};

function xtok(request, reply, body) {
  const path = request.url.replace('/api/xtok', '').split('?')[0];
  if (path.startsWith('/media/file') || path === '/relay') return media(reply, request);
  const open = path === '/hello' || path === '/pair';
  const done = (status, value) => { reply.writeHead(status, { 'Content-Type': 'application/json' }); reply.end(JSON.stringify(value)); };
  if (!open && request.headers.authorization !== `Bearer ${TOKEN}`) return done(401, { detail: '未授权' });
  if (path.startsWith('/library/')) return path.endsWith('missing1') ? done(404, { detail: '文件不存在' }) : done(200, api['GET /library']().items[0]);
  const result = api[`${request.method} ${path}`]?.(body);
  if (result === undefined) return done(404, { detail: 'Not Found' });
  return Array.isArray(result) ? done(result[0], result[1]) : done(200, result);
}

function dav(request, reply, body, raw) {
  const auth = Buffer.from((request.headers.authorization ?? '').replace('Basic ', ''), 'base64').toString();
  if (auth !== nas.account) { reply.writeHead(401, { 'WWW-Authenticate': 'Basic' }); return reply.end(); }
  const path = decodeURIComponent(request.url).replace(/^\/|\/$/g, '');
  if (request.method === 'PROPFIND') {
    const names = [...nas.dav.keys()].filter((name) => name.startsWith(`${path}/`)).map((name) => name.slice(path.length + 1));
    if (names.length === 0) { reply.writeHead(404); return reply.end(); }
    const tops = [...new Set(names.map((name) => name.split('/')[0] + (name.includes('/') ? '/' : '')))];
    const rows = tops.map((name) => `<d:response><d:href>/${encodeURI(`${path}/${name}`)}</d:href><d:getcontentlength>${nas.dav.get(`${path}/${name}`)?.length ?? 0}</d:getcontentlength>${name.endsWith('/') ? '<d:collection/>' : ''}</d:response>`);
    reply.writeHead(207); return reply.end(`<d:multistatus xmlns:d="DAV:">${rows.join('')}</d:multistatus>`);
  }
  if (request.method === 'PUT') { nas.dav.set(path, raw); reply.writeHead(201); return reply.end(); }
  if (request.method === 'DELETE') { nas.dav.delete(path); reply.writeHead(204); return reply.end(); }
  if (request.method === 'MOVE') {
    const to = decodeURIComponent(new URL(request.headers.destination).pathname).slice(1);
    if (nas.dav.has(to)) { reply.writeHead(412); return reply.end(); }
    nas.dav.set(to, nas.dav.get(path)); nas.dav.delete(path); reply.writeHead(201); return reply.end();
  }
  if (!nas.dav.has(path)) { reply.writeHead(404); return reply.end(); }
  const data = nas.dav.get(path);
  if (data === VIDEO) return media(reply, request);
  reply.writeHead(200, { 'Content-Length': data.length }); return reply.end(data);
}

let server;
const mockMediaHost = (host) => host.endsWith('.com') || host.endsWith('.invalid') ||
  host === 'twiclip.app' || host === 'sfmcompile.club';
let online = true;
before(async () => {
  server = http.createServer((request, reply) => {
    const chunks = [];
    request.on('data', (chunk) => chunks.push(chunk)).on('end', () => {
      const raw = Buffer.concat(chunks);
      const [host, port = '80'] = request.headers.host.split(':');
      let body = null;
      try { body = JSON.parse(raw.toString()); } catch { /* 不是 JSON */ }
      nas.seen.push({ host, port, method: request.method, path: request.url, auth: request.headers.authorization, body });
      if (mockMediaHost(host)) return request.url.includes('gone') ? (reply.writeHead(404), reply.end('no')) : media(reply, request);
      if (port === '2617') return xtok(request, reply, body);
      if (port === '5005') return dav(request, reply, body, raw);
      reply.writeHead(404); reply.end();
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const local = (url) => new URL(url.pathname + url.search, `http://127.0.0.1:${server.address().port}`);
  rcpTest.route = (url) => {
    const isNas = ['192.168.1.10', '192.168.1.99'].includes(url.hostname) && ['2617', '5005'].includes(url.port);
    if (isNas && online) return local(url);
    return mockMediaHost(url.hostname) ? local(url) : new URL('http://127.0.0.1:1/');
  };
  settings.load();
  network.start();
  sources.start();
  feeds.start();
  await Promise.all([records.load(), likes.load(), library.load(), watchHistory.load()]);
  await nasHub.start();
  sources.ready();
  await nasFiles.start();
  await downloads.start();
  sync.start();
});
after(() => { server.close(); server.closeAllConnections(); });

const state = (kind) => nasHub.services.find((item) => item.kind === kind);

test('只填 IP：认出服务，且探测不带任何账号', async () => {
  await nasHub.connect('192.168.1.10');
  assert.equal(state('XTOK').status, 'needAuth');
  assert.equal(state('WEBDAV').status, 'needAuth');
  assert.equal(state('OPENLIST').status, 'offline');
  assert.equal(state('SMB').status, 'unsupported');
  assert.ok(nas.seen.every((item) => item.auth === undefined));
  assert.equal(nasFiles.connections.length, 0, '没有登录成功的连接不出现');
});

test('配对码错误时说明原因，成功后用服务端登记的路径校正连接', async () => {
  await assert.rejects(nasHub.pair('000000'), /配对码错误/);
  assert.equal(nasServer.paired, false);
  await nasHub.pair('123456');
  assert.deepEqual([nasServer.paired, nasServer.online, nasHub.profile.name], [true, true, '家里的 NAS']);
  assert.equal(state('WEBDAV').config.basePath, 'video');
  await until(() => sources.list.length === 1);
  assert.deepEqual([sources.list[0].key, sources.list[0].rangesWithoutSort], ['nas:pektino', ['random']]);
});

test('填错访问密钥不影响现有配对', async () => {
  await assert.rejects(nasHub.useToken('短'), /至少 24 位/);
  await assert.rejects(nasHub.useToken('wrong-token-0123456789-abcdef'), /访问密钥不正确/);
  assert.deepEqual([nasServer.paired, nasHub.profile.paired], [true, true]);
});

test('账号只填一次；密码错误会指出，正确后连接可用', async () => {
  await assert.rejects(nasHub.setAccount('me', '错', true), /账号或密码不对/);
  assert.equal(state('WEBDAV').status, 'authFailed');
  await nasHub.setAccount('me', '密码', true);
  assert.equal(state('WEBDAV').status, 'ok');
  assert.equal(nasFiles.connections.length, 1);
  assert.ok(!sent('/api/').some((item) => (item.auth ?? '').startsWith('Basic')), '密码不会发给 Xtok 服务');
  assert.ok(!nas.seen.some((item) => item.port === '5005' && (item.auth ?? '').startsWith('Bearer')), '令牌不会发给 WebDAV');
  await assert.rejects(nasHub.setAccount('other', '', true), /重新输入密码/);
});

let saved;
test('浏览、离线缓存与混播索引', async () => {
  const conn = nasFiles.connections[0];
  const browser = new NasBrowser(conn.key);
  await browser.start();
  assert.deepEqual(browser.entries.map((item) => [item.name, item.type]), [['电影', 'folder']]);
  await browser.open('电影');
  [saved] = browser.videos();
  assert.equal(saved.title, '第1集.mp4');
  await nasFiles.cacheOffline([saved]);
  assert.match(nasFiles.result, /完成 1 个/);
  assert.equal(nasFiles.isOffline(saved), true);
  await nasFiles.addToIndex(conn.key, '');
  assert.equal(nasFiles.indexedVideos(conn.key).length, 1);
  await browser.open('不存在');
  assert.deepEqual([browser.error, browser.needAccount], ['文件或文件夹不存在', false]);
  assert.equal(browser.up(), true);
  await until(() => !browser.loading);
  assert.equal(browser.entries.length, 1);
});

test('换 IP：配对、账号、离线与索引全部保留', async () => {
  const before = nasFiles.connections[0].key;
  await nasHub.connect('192.168.1.99');
  assert.deepEqual([nasServer.paired, nasServer.online, state('WEBDAV').status], [true, true, 'ok']);
  assert.deepEqual([nasFiles.connections[0].key, nasFiles.connections[0].host], [before, '192.168.1.99']);
  assert.equal(nasFiles.isOffline(saved), true);
  const source = await playback.resolve(saved, Playback.options());
  assert.deepEqual([source.kind, source.fromDownload], ['file', false]);
  source.release();
  const live = await playback.resolve(saved, { onlineOnly: true, exclude: [], token: null });
  assert.equal(live.kind, 'nas');
  assert.ok(live.url.startsWith('http://192.168.1.99:5005/video/'));
  assert.ok(live.headers.Authorization.startsWith('Basic '));
});

test('扫码换到另一台：成功后才切换，失败时原来的配对不变', async () => {
  const link = (host, code) => ({ host, port: 2617, code, tls: false });
  await until(() => !nasHub.probing);
  nas.seen.length = 0;
  await assert.rejects(nasHub.acceptPair(link('192.168.1.10', '000000')), /配对码错误/);
  assert.deepEqual([nasHub.profile.host, nasServer.paired], ['192.168.1.99', true]);
  assert.ok(nas.seen.some((item) => item.host === '192.168.1.10'));
  assert.ok(nas.seen.filter((item) => item.host === '192.168.1.10').every((item) => item.auth === undefined), '令牌与密码不发给新地址');
  for (const host of ['192.168.1.10', '192.168.1.99']) {
    await nasHub.acceptPair(link(host, '123456'));
    await until(() => !nasHub.probing);
    assert.deepEqual([nasHub.profile.host, nasServer.paired, state('WEBDAV').status], [host, true, 'ok'], '局域网内换地址沿用账号');
  }
});

test('上传：校验后改名，同名不覆盖，失败不留临时文件', async () => {
  const conn = nasFiles.connections[0];
  const { writeFileSync, mkdirSync } = await import('node:fs');
  mkdirSync(`${root}/files/videos`, { recursive: true });
  writeFileSync(`${root}/files/videos/我的.mp4`, 'hello');
  await localVideos.scan();
  await nasFiles.upload(conn.key, '电影', localVideos.items);
  assert.equal(nas.dav.get('video/电影/我的.mp4').toString(), 'hello');
  await assert.rejects(nasFiles.upload(conn.key, '电影', localVideos.items), /同名/);
  assert.deepEqual([...nas.dav.keys()].filter((name) => name.includes('.part')), []);
});

const online1 = Object.assign(newVideo('1890000000000000001', 'https://video.twimg.com/a.mp4', 'online'), { provider: 'pektino', title: '标题', author: 'cat' });

test('NAS 源的信息流：推荐频道混合榜单，已有角标来自服务端', async () => {
  nas.existing = { [online1.id]: 'e'.repeat(24) };
  nas.feed = [{ id: online1.id, source: 'pektino', url: online1.src, title: '标题', author: 'cat', relay_url: '/api/xtok/relay?u=1&sig=1', media_key: null },
    { id: '2', url: 'http://192.168.1.1/a.mp4' }, { id: '', url: online1.src }, 'junk'];
  feeds.home.ensureLoaded();
  assert.deepEqual(feeds.home.channels.map((item) => item.label), ['日榜', '推荐']);
  assert.equal(feeds.home.currentId, 'recommend');
  await until(() => feeds.home.current().pager.ready);
  assert.deepEqual(feeds.home.current().pager.items.map((item) => item.id), [online1.id]);
  await until(() => nasServer.mediaKeyOf(online1).length > 0);
});

test('播放顺序：NAS 已有 → 中转 → 原站，失败后依次换源', async () => {
  const options = (exclude) => ({ onlineOnly: false, exclude, token: null });
  const first = await playback.resolve(online1, options([]));
  assert.deepEqual([first.kind, new URL(first.url).pathname], ['nas', '/api/xtok/media/file/x']);
  assert.equal((await playback.fallback(online1, ['nas'])).kind, 'online');
  assert.equal((await playback.fallback(online1, ['nas', 'online'])).kind, 'relay');
  assert.equal(await playback.fallback(online1, ['nas', 'online', 'relay']), null);
  const fromNas = { ...online1, id: '3', relayUrl: 'http://192.168.1.99:2617/api/xtok/relay?old=1' };
  const relayed = await playback.resolve(fromNas, options([]));
  assert.equal(relayed.kind, 'relay');
  assert.match(relayed.url, /sig=1$/, '每次播放都重新签名');
  const gone = { ...online1, id: '4', src: 'https://twiclip.app/media/video/gone', provider: 'twiclip' };
  nasServer.features = nasServer.features.filter((item) => item !== 'relay');
  await assert.rejects(playback.resolve(gone, options([])), (e) => e.kind === 'missing');
  nasServer.features = [...nasServer.features, 'relay'];
});

test('派单：只发允许的来源，批量按服务端上限拆分并逐条报告', async () => {
  assert.equal(nasServer.canSend(online1), true);
  assert.equal(nasServer.canSend({ ...online1, src: 'https://evil.example/a.mp4' }), false);
  nas.seen.length = 0;
  nasServer.send(online1);
  await until(() => sent('/api/xtok/downloads').some((item) => item.method === 'POST'));
  const body = sent('/api/xtok/downloads').find((item) => item.method === 'POST').body;
  assert.match(body.request_id, /^[0-9a-f-]{36}$/);
  assert.deepEqual([body.video_id, body.source, body.url], [online1.id, 'pektino', online1.src]);
  const batch = ['5', 'bad', '6'].map((id) => ({ ...online1, id }));
  const results = await nasServer.sendAll(batch);
  assert.deepEqual(results.map((item) => [item.videoId, item.ok]), [['5', true], ['bad', false], ['6', true]]);
  assert.equal(sent('/api/xtok/downloads/batch').length, 2);
});

test('取消正在保存的任务：显示服务端原因，并取回最新状态', async () => {
  api['POST /downloads/900/cancel'] = () => {
    nas.tasks = [{ id: '900', title: '完成', source: 'pektino', status: 'success', playable: true, media_key: 'q'.repeat(24), origin: 'app' }];
    return [409, { detail: '视频正在保存，无法取消' }];
  };
  await assert.rejects(nasServer.cancelTask('900'), /视频正在保存，无法取消/);
  assert.equal(nasServer.tasks.find((item) => item.id === '900').status, 'success');
  nas.tasks = [];
});

test('媒体库：丢弃不合法的条目与指向别处的地址', async () => {
  const pager = new NasLibraryPager();
  await pager.refresh();
  assert.equal(pager.error, '');
  assert.deepEqual(pager.items.map((item) => [item.video.id, item.video.src.length > 0]), [['555', true], ['7', false]]);
  assert.match(pager.items[0].video.poster, /&size=thumb$/);
});

test('同步：上传本机修改，接收其他设备的修改，冲突时较新的生效', async () => {
  likes.like(online1);
  await until(() => likes.records.length === 1);
  sync.setEnabled(true);
  await until(() => !sync.running && nas.pushed.length > 0);
  const like = nas.pushed.find((item) => item.kind === 'like');
  assert.deepEqual([like.key, like.deleted, like.data.url, like.data.request_id], [online1.id, false, online1.src, undefined]);
  const snapshot = (id) => ({ video_id: id, url: 'https://video.twimg.com/b.mp4', source: 'twiidol', title: id });
  const now = Math.floor(Date.now() / 1000);
  nas.changes = [{ kind: 'like', key: online1.id, updated_at: 5, deleted: true, data: {} }, { kind: 'like', key: '77', updated_at: now, data: snapshot('77') },
    { kind: 'later', key: '88', updated_at: now, data: snapshot('88') }, { kind: 'later', key: 'file_1', updated_at: now, data: { video_id: 'file_1', url: '', source: null, media_key: 'f'.repeat(24) } },
    { kind: 'progress', key: '99', updated_at: now, data: { ...snapshot('99'), position_ms: 9000, duration_ms: 60000 } },
    { kind: 'author', key: 'somebody', updated_at: now, data: { handle: 'SomeBody', relation: 'block' } }, { kind: 'like', key: '66', updated_at: now, data: snapshot('别的') }];
  nas.pushed.length = 0;
  await sync.syncNow();
  assert.deepEqual(likes.records.map((item) => item.video.id).sort(), [online1.id, '77'].sort(), '旧的删除不生效，键与内容不符的丢弃');
  assert.deepEqual(library.album('later').videos.map((item) => [item.id, item.origin]), [['88', 'online'], ['file_1', 'nasMedia']]);
  assert.equal(watchHistory.resumePosition(newVideo('99', '', 'online')), 9000);
  assert.equal(records.relation('SOMEBODY'), 'block');
  await sync.syncNow();
  assert.deepEqual(nas.pushed, [], '收到的修改不会再传回去');
  settings.setIncognito(true);
  nas.seen.length = 0;
  await sync.syncNow();
  assert.equal(nas.seen.length, 0, '无痕时不同步');
  settings.setIncognito(false);
});

const fresh = (id, src = `https://video.twimg.com/${id}.mp4`) => ({ ...online1, id, src });

test('下载到手机：暂停续传、校验、记录与去重', async () => {
  const video = fresh('201');
  assert.equal(await downloads.enqueue([video, video, saved]), 1);
  await until(() => records.flags(video).downloaded);
  assert.equal(downloads.stateOf(video).stage, 'saved');
  await until(() => localVideos.items.some((item) => item.fileName === '201.mp4'));
  const local = localVideos.items.find((item) => item.fileName === '201.mp4');
  assert.deepEqual([local.video.hasDownloadRecord, local.sizeBytes], [true, VIDEO.length]);
  assert.equal(createHash('md5').update(readFileSync(local.path)).digest('hex'), createHash('md5').update(VIDEO).digest('hex'));
  assert.equal(await downloads.enqueue([video]), 0);
  assert.equal(agentTest.configs.at(-1).redirect, false, '系统下载不能再跳转到别处');
  const source = await playback.resolve(video, Playback.options());
  assert.equal(source.fromDownload, true);
  source.release();
  assert.deepEqual(readdirSync(`${root}/files/downloading`), []);
  // 文件被删后回到原站播放，而不是报地址错误。
  assert.equal(await localVideos.remove([local]), 1);
  const again = await playback.resolve(local.video, Playback.options());
  assert.notEqual(again.kind, 'file');
});

test('下载失败：链接失效不重试，仅 Wi-Fi 时等待', async () => {
  const gone = fresh('202', 'https://video.twimg.com/gone.mp4');
  nasServer.features = nasServer.features.filter((item) => item !== 'relay');
  await downloads.enqueue([gone]);
  await until(() => downloads.stateOf(gone).stage === 'failed');
  assert.match(downloads.tasks[0].error, /失效/);
  downloads.clearFailed();
  nasServer.features = [...nasServer.features, 'relay'];
  networkTest.wifi = false;
  settings.setWifiOnly(true);
  network.refresh();
  await until(() => !downloads.online);
  const waiting = fresh('203');
  await downloads.enqueue([waiting]);
  assert.equal(downloads.stateOf(waiting).label, '等 Wi-Fi');
  assert.equal(playback.allowsPreload(), false);
  networkTest.wifi = true;
  network.refresh();
  await until(() => records.flags(waiting).downloaded);
  settings.setWifiOnly(false);
});

test('NAS 文件已被删除：播放与下载都改用原站，角标消失', async () => {
  const key = `${'x'.repeat(16)}missing1`;
  const play = { ...fresh('204'), mediaKey: key };
  assert.equal(nasServer.mediaKeyOf(play), key);
  assert.equal((await playback.resolve(play, Playback.options())).kind, 'online');
  assert.equal(nasServer.mediaKeyOf(play), '');
  const other = `${'y'.repeat(16)}missing1`;
  const video = { ...fresh('205'), mediaKey: other };
  await downloads.enqueue([video]);
  await until(() => records.flags(video).downloaded);
  const only = { ...newVideo('206', '', 'nasMedia'), mediaKey: key };
  await assert.rejects(playback.resolve(only, Playback.options()), (e) => e.kind === 'missing');
});

test('下载刚启动就暂停再继续，不会卡在排队', async () => {
  const video = fresh('207');
  await downloads.enqueue([video]);
  const token = downloads.tasks[0].token;
  assert.equal(downloads.tasks[0].status, 'running');
  downloads.pause(token);
  downloads.resume(token);
  await until(() => records.flags(video).downloaded);
});

test('打开「仅 Wi-Fi」后，已有的系统任务重建为只用 Wi-Fi', async () => {
  const video = fresh('208');
  await downloads.enqueue([video]);
  const token = downloads.tasks[0].token;
  downloads.pause(token);
  await until(() => [...agentTest.tasks.values()].some((task) => task.state === 0x30));
  assert.equal(agentTest.configs.at(-1).network, 0);
  settings.setWifiOnly(true);
  await until(() => agentTest.tasks.size === 0);
  assert.equal(downloads.stateOf(video).stage, 'paused');
  downloads.resume(token);
  await until(() => records.flags(video).downloaded);
  assert.equal(agentTest.configs.at(-1).network, 1);
  settings.setWifiOnly(false);
});

test('开启代理后：原站内容先走 NAS 中转，没有 NAS 时先缓存再播放', async () => {
  assert.equal(proxy.save({ id: '', name: '', host: '127.0.0.1', port: 7890 }), '');
  assert.match(proxy.save({ id: '', name: '', host: 'http://x', port: 1 }), /不带/);
  proxy.setEnabled(true);
  const video = fresh('301');
  assert.equal((await playback.resolve(video, Playback.options())).kind, 'relay');
  nas.seen.length = 0;
  const cached = await playback.resolve(video, { onlineOnly: true, exclude: ['relay', 'nas'], token: null });
  assert.equal(cached.kind, 'file');
  cached.release();
  const config = rcpTest.requests.at(-1).configuration;
  assert.deepEqual(config.proxy, { url: 'http://127.0.0.1:7890', createTunnel: 'auto' });
  proxy.setEnabled(false);
});

test('自动查找只列出真正的 NAS', async () => {
  networkTest.address = '192.168.1.97';
  networkTest.prefix = 29;
  networkTest.open.set('192.168.1.99:2617', server.address().port);
  networkTest.open.set('192.168.1.99:5005', server.address().port);
  networkTest.open.set('192.168.1.98:5005', server.address().port);
  await nasHub.scan();
  assert.deepEqual(nasHub.candidates, [{ host: '192.168.1.99', name: '家里的 NAS', kinds: ['XTOK', 'WEBDAV'], pairing: true }]);
  assert.equal(nasHub.scanDone, nasHub.scanTotal);
});

test('NAS 离线时保留配对与连接；令牌被吊销后要求重新配对', async () => {
  online = false;
  await nasHub.probe();
  assert.deepEqual([state('XTOK').status, nasServer.paired, nasServer.online], ['offline', true, false]);
  assert.equal(nasFiles.connections.length, 1);
  online = true;
  const real = api['GET /capabilities'];
  api['GET /capabilities'] = () => [401, { detail: '未授权' }];
  await nasHub.probe();
  assert.deepEqual([state('XTOK').status, nasServer.paired, nasHub.profile.paired], ['needAuth', false, false]);
  assert.equal(sources.list.length, 0, '解除配对后不再显示 NAS 源');
  api['GET /capabilities'] = real;
  await nasHub.forget();
  assert.deepEqual([nasHub.profile, nasFiles.connections.length, nasHub.hasPassword], [null, 0, false]);
  assert.equal(nasFiles.offlineVideos().length, 1, '离线副本保留，可在存储设置里清理');
  await nasFiles.removeOffline(nasFiles.offlineVideos());
  assert.equal(existsSync(`${root}/files/nas-offline/${saved.id.slice(4)}`), false);
  notices.dismiss(notices.current?.id ?? 0);
});
