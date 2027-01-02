/**
 * 与真实 NAS 服务端联调，默认跳过。先在服务端仓库启动开发服务器（自带假站点，不访问外网）：
 *   .venv\Scripts\python.exe tests\devserver.py --port 2621 --reset
 * 再运行：
 *   XTOK_DEV=http://127.0.0.1:2621 node --test entry/src/test/node/live.test.mjs
 */
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { before, test } from 'node:test';
import { load } from './loader.mjs';

const dev = process.env.XTOK_DEV ?? '';
const options = { skip: dev.length === 0 ? '没有设置 XTOK_DEV' : false };
globalThis.NavPathStack = class { clear() {} pushPathByName() {} pop() {} size() { return 0; } };
const root = mkdtempSync(join(tmpdir(), 'arkxtok-live-')).replaceAll('\\', '/');
(await load('common/AppContext')).initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const { nasHub } = await load('service/NasHub');
const { nasServer, NasLibraryPager } = await load('service/NasServer');
const { sources } = await load('service/Sources');
const { playback } = await load('service/Playback');
const { sync } = await load('service/Sync');
const { likes } = await load('service/Likes');
const { library } = await load('service/Library');
const { records } = await load('service/Records');
const { watchHistory } = await load('service/WatchHistory');
const { nasFiles } = await load('service/NasFiles');
const { localVideos } = await load('service/LocalVideos');
const { firstCursor } = await load('model/Feed');
const { videoKey } = await load('model/Video');

const until = async (check, label) => {
  for (let i = 0; i < 1500 && !check(); i++) await new Promise((resolve) => setTimeout(resolve, 20));
  assert.ok(check(), `等待超时：${label}`);
};
const admin = async (method, path, body) => {
  const reply = await fetch(`${dev}/api${path}`, { method, body: body && JSON.stringify(body),
    headers: { 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' } });
  return reply.json();
};
const bytes = async (url, headers = {}) => {
  const reply = await fetch(url, { headers });
  return [reply.status, (await reply.arrayBuffer()).byteLength];
};

before(async () => {
  if (dev.length === 0) return;
  sources.start();
  await Promise.all([records.load(), likes.load(), library.load(), watchHistory.load()]);
  await nasHub.start();
  sources.ready();
  await nasFiles.start();
});

const feed = new Map();

test('配对并读取全部数据源', options, async () => {
  await nasHub.connect(dev);
  assert.equal(nasHub.services[0].status, 'needAuth');
  const { pairing } = await admin('POST', '/admin/xtok/pairing');
  await assert.rejects(nasHub.pair(pairing.code === '000000' ? '111111' : '000000'), /配对码/);
  await nasHub.pair(pairing.code);
  assert.deepEqual([nasServer.paired, nasServer.online, nasHub.services[0].status], [true, true, 'ok']);
  await until(() => sources.list.length > 0, '数据源');
  assert.deepEqual(sources.list.map((item) => item.id), ['pektino', 'twiidol', 'twiclip', 'sfmcompile']);
});

test('四个数据源的每个榜单都能取到并播放', options, async () => {
  for (const source of sources.list) {
    for (const range of source.ranges) {
      const page = await sources.fetchPage(source, { range: range.id, sort: '', category: '' }, firstCursor('7'), true);
      assert.ok(page.items.length > 0, `${source.id}/${range.id}`);
      assert.ok(page.items.every((item) => item.provider === source.id && item.src.startsWith('https://')));
      if (!feed.has(source.id)) feed.set(source.id, page.items);
    }
    const [video] = feed.get(source.id);
    const played = await playback.resolve(video, { onlineOnly: false, exclude: ['online'], token: null });
    assert.ok(['relay', 'nas'].includes(played.kind), `${source.id} ${played.kind}`);
    assert.deepEqual(await bytes(played.url, { Range: 'bytes=0-99' }), [206, 100], source.id);
    assert.equal(nasServer.canSend(video), true, `${source.id} ${video.src}`);
  }
});

test('四个数据源都能派单、下载完成，随后「NAS 已有」并能播放', options, async () => {
  const picked = [...feed.values()].map((items) => items.at(-1));
  const results = await nasServer.sendAll(picked);
  assert.deepEqual(results.map((item) => [item.ok, item.error]), picked.map(() => [true, '']));
  nasServer.watchTasks(true);
  await until(() => picked.every((video) => nasServer.taskOf(video)?.status === 'success'), '下载完成');
  nasServer.watchTasks(false);
  for (const video of picked) {
    assert.ok(nasServer.mediaKeyOf(video).length > 0, video.id);
    const played = await playback.resolve(video, { onlineOnly: false, exclude: [], token: null });
    assert.equal(played.kind, 'nas');
    assert.deepEqual(await bytes(played.url, { Range: 'bytes=0-9' }), [206, 10]);
  }
  const again = await nasServer.sendAll(picked);
  assert.ok(again.every((item) => item.ok), '重复派单返回已有任务');
  await nasServer.deleteTask(picked[0].id);
  await nasServer.refreshTasks();
  assert.equal(nasServer.taskOf(picked[0]), null);
});

test('媒体库分页、搜索、保存到手机与删除', options, async () => {
  const pager = new NasLibraryPager();
  await pager.refresh();
  assert.equal(pager.error, '');
  assert.ok(pager.items.length >= 15 && pager.total >= pager.items.length);
  const [first] = pager.items;
  assert.equal((await bytes(first.video.poster))[0], 200);
  await nasFiles.saveToPhone([first.video]);
  assert.match(nasFiles.result, /完成 1 个/);
  const file = localVideos.items.find((item) => videoKey(item.video) === videoKey(first.video));
  assert.equal(readFileSync(file.path).length, first.size);
  pager.query = '手动放入';
  await pager.refresh();
  assert.equal(pager.items.length, 1);
  assert.match(pager.items[0].video.id, /^file_/);
  const total = pager.total;
  assert.equal(await pager.remove([pager.items[0].key]), 1);
  assert.equal(pager.total, total - 1);
  await assert.rejects(nasServer.streamUrl('0'.repeat(24)), (error) => error.kind === 'missing');
});

test('与网页后台同步：喜欢、发到手机、作者关系', options, async () => {
  const [video] = feed.get('twiidol');
  likes.like(video);
  await until(() => likes.records.length === 1, '点赞');
  sync.start();
  sync.setEnabled(true);
  await until(() => !sync.running && sync.lastSyncAt > 0, '首次同步');
  assert.equal(sync.error, '');
  assert.ok((await admin('GET', '/admin/likes')).ids.includes(video.id), '网页能看到手机点的赞');
  const [local] = (await admin('GET', '/poster')).items ?? [];
  if (local !== undefined) await admin('POST', '/admin/later', { media_key: local.media_key });
  const online = feed.get('twiclip')[0];
  const sent = await admin('POST', '/admin/later', { item: { video_id: online.id, source: 'twiclip', url: online.src, clip_id: online.clipId, title: '发到手机' } });
  assert.equal(sent.ok, true, JSON.stringify(sent));
  await sync.syncNow();
  assert.ok(library.album('later').videos.some((item) => item.id === online.id), '收到网页发来的视频');
  records.setRelation('SomeBody', 'block');
  await until(() => records.relation('somebody') === 'block', '屏蔽作者');
  await sync.syncNow();
  assert.equal(sync.error, '');
  await nasServer.loadStatus();
  assert.ok(nasServer.status.libraryCount > 0 && nasServer.status.diskTotal > 0);
});

test('后台吊销设备后，手机要求重新配对', options, async () => {
  const { devices } = await admin('GET', '/admin/xtok');
  await admin('DELETE', `/admin/xtok/devices/${devices[0].id}`);
  await nasHub.probe();
  assert.deepEqual([nasServer.paired, nasHub.services[0].status], [false, 'needAuth']);
});
