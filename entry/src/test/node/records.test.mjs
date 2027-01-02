/** 备份互通、同步冲突、搜索、本地筛选与下载队列存取 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { load } from './loader.mjs';

const { newVideo, videoKey } = await load('model/Video');
const backup = await load('model/BackupCodec');
const { emptyLibrary, mergeLibrary } = await load('model/LibraryState');
const { defaultPlayerPrefs } = await load('model/Prefs');
const syncRules = await load('model/SyncRules');
const search = await load('model/SearchRules');
const local = await load('model/LocalRules');
const jobs = await load('model/DownloadJob');
const { isNewerVersion } = await load('common/Format');

const online = (id, change = {}) => Object.assign(newVideo(id, `https://video.twimg.com/${id}.mp4`, 'online'), { provider: 'pektino' }, change);
const conn = 'a'.repeat(32);
const nasFile = Object.assign(newVideo(`nas:${'b'.repeat(32)}`, '', 'nasFile'), { nasSourceKey: conn, nasPath: '电影/1.mp4', title: '1.mp4' });
const media = Object.assign(newVideo('123', '', 'nasMedia'), { mediaKey: 'c'.repeat(24) });
const phoneOnly = newVideo('file-1', '/data/1.mp4', 'local');

/** Xtok 的 VideoEntry 与各级对象的全部字段；它遇到其他字段会拒绝整个文件 */
const ENTRY = ['id', 'src', 'poster', 'title', 'pv', 'favorite', 'commentCount', 'durationSec', 'postedAt', 'tweetUrl', 'tweetAccount',
  'authorUrl', 'urlCd', 'isLocal', 'isNas', 'hasDownloadRecord', 'nasSourceKey', 'nasPath', 'provider'];

function sampleBackup() {
  const library = emptyLibrary();
  library.albums[0].videos = [online('1'), nasFile, media, phoneOnly];
  library.searches = ['猫'];
  library.marks = [{ key: 'video:1', video: online('1'), marks: [{ positionMs: 1000, note: '片段 1' }], updatedAt: 1 },
    { key: 'local:/data/1.mp4', video: phoneOnly, marks: [{ positionMs: 1, note: 'x' }], updatedAt: 1 }];
  return backup.encodeBackup(library, [{ video: online('2', { durationSec: 31, playCount: 5 }), likedAt: 1700000000000 }],
    [{ video: online('3'), positionMs: 9000.5, durationMs: 60000, watchedAt: 2 }, { video: online('4'), positionMs: 1, durationMs: 2, watchedAt: 1 }],
    defaultPlayerPrefs(), true, 'LIGHT');
}

test('导出的备份只含 Xtok 认识的字段', () => {
  const root = JSON.parse(sampleBackup());
  const only = (value, allowed) => assert.deepEqual(Object.keys(value).filter((key) => !allowed.includes(key)), []);
  only(root, ['version', 'library', 'likes', 'recents', 'player', 'theme']);
  only(root.library, ['albums', 'recent', 'unavailable', 'marks']);
  only(root.player, ['muted', 'mode', 'portraitFit', 'landscapeFit', 'seekGesture', 'brightnessGesture', 'volumeGesture', 'zoomGesture',
    'sensitivity', 'wifiOnly', 'playbackRate', 'resumePolicy', 'holdSpeed']);
  const videos = [...root.library.albums.flatMap((a) => a.videos), ...root.likes.map((l) => l.video), ...root.recents.map((r) => r.video)];
  videos.forEach((video) => only(video, ENTRY));
  root.library.albums.forEach((album) => only(album, ['id', 'name', 'videos', 'coverKey']));
  root.recents.forEach((record) => { only(record, ['video', 'positionMs', 'durationMs']); assert.ok(Number.isInteger(record.positionMs)); });
  assert.deepEqual(Object.keys(root.library.marks), ['video:1'], '本地文件的书签不导出');
  // Xtok 要求非 NAS 视频的地址必须有效，否则整个文件都无法导入。
  videos.filter((video) => !video.isNas).forEach((video) => assert.ok(video.src.startsWith('https://')));
});

test('备份可以完整恢复，缺少 NAS 连接的条目会跳过并计数', () => {
  const text = sampleBackup();
  const full = backup.decodeBackup(text, [conn], 1);
  assert.equal(full.skipped, 0);
  assert.deepEqual(full.library.albums[0].videos.map((v) => [v.id, v.origin]), [['1', 'online'], [nasFile.id, 'nasFile'], ['123', 'nasMedia']]);
  assert.equal(full.library.albums[0].videos[2].mediaKey, media.mediaKey);
  assert.deepEqual([full.likes[0].likedAt, full.likes[0].video.durationSec, full.likes[0].video.playCount], [1700000000000, 31, 5]);
  assert.deepEqual(full.recents.map((r) => r.video.id), ['3', '4']);
  assert.ok(full.recents[0].watchedAt > full.recents[1].watchedAt && full.recents[0].watchedAt < 1000);
  assert.deepEqual([full.theme, full.wifiOnly, full.library.searches[0]], ['LIGHT', true, '猫']);
  assert.equal(backup.decodeBackup(text, [], 1).skipped, 1);
});

test('读取 Xtok 导出的备份，恶意内容不会被采用', () => {
  const xtok = { version: 1, theme: 'GRAPHITE', player: { playbackRate: 1.5 }, recents: [], library: { albums: [
    { id: 'favorites', name: '默认收藏夹', videos: [{ id: '9', src: 'https://video.twimg.com/9.mp4', urlCd: 'ab', isLocal: false }] },
    { id: 'later', name: '稍后再看' }, { id: '../x', name: '坏' },
    { id: '5f0c7c4e-2b1a-4b7e-9a55-0d8a3c0f1e22', name: '猫', videos: [{ src: 'content://media/1', isLocal: true }] }
  ], marks: { 'video:ab': [{ positionMs: 5, note: 'n' }, { positionMs: -1, note: 'x' }] } },
  likes: [{ video: { src: 'javascript:alert(1)' }, likedAt: 1 }, { video: { src: 'https://u:p@a.b/1.mp4' }, likedAt: 1 },
    { video: { id: 'nas:1', src: 'http://evil/1.mp4', isNas: true, nasSourceKey: conn, nasPath: '../x' }, likedAt: 1 }] };
  const data = backup.decodeBackup(JSON.stringify(xtok), [conn], 1);
  assert.equal(data.skipped, 4);
  assert.equal(data.theme, 'NIGHT');
  assert.deepEqual(data.library.albums.map((a) => a.name), ['默认收藏夹', '稍后再看', '猫']);
  assert.equal(videoKey(data.library.albums[0].videos[0]), 'video:ab');
  assert.deepEqual(data.library.marks[0].marks, [{ positionMs: 5, note: 'n' }]);
  const merged = mergeLibrary(emptyLibrary(), data.library);
  assert.equal(merged.albums.length, 3);
  for (const bad of ['', '[]', '{}', '{"version":2,"library":{},"likes":[]}', '{"version":1,"library":{}}']) {
    assert.equal(backup.decodeBackup(bad, [], 1), null, bad);
  }
});

test('同步：只接受严格更新的修改，丢弃未知类型与坏数据', () => {
  const changes = syncRules.readChanges([
    { kind: 'like', key: '1', updated_at: 5, deleted: false, data: { title: 'a' } }, { kind: 'like', key: '2', updated_at: 4 },
    { kind: 'author', key: 'somebody', updated_at: 9, deleted: true }, { kind: 'author', key: 'BAD NAME', updated_at: 9 },
    { kind: 'note', key: '1', updated_at: 5 }, { kind: 'like', key: '../1', updated_at: 5 }, { kind: 'like', key: '3', updated_at: 0 }, null, 7
  ]);
  assert.deepEqual(changes.map((c) => [c.kind, c.key, c.deleted]), [['like', '1', false], ['like', '2', false], ['author', 'somebody', true]]);
  const stamps = new Map([['like:1', { updatedAt: 5, pushed: true }], ['like:2', { updatedAt: 3, pushed: false }]]);
  assert.deepEqual(changes.map((c) => syncRules.acceptsChange(c, stamps)), [false, true, true]);
});

test('搜索：全部关键词命中才算，完全相同的排最前', () => {
  assert.deepEqual(search.searchTerms(' @Cat  cat 猫 猫 '), ['Cat', 'cat', '猫']);
  const items = [{ title: '我的猫咪', author: 'x', extra: '' }, { title: '猫咪日常', author: 'y', extra: '' }, { title: '狗', author: '猫咪', extra: '' }];
  assert.deepEqual(search.rankHits(items, '猫咪'), [2, 1, 0]);
  assert.equal(search.matchesTerms(items[1], ['猫咪', 'Y']), true);
  assert.equal(search.matchesTerms(items[1], ['猫咪', 'z']), false);
});

test('本地视频筛选、排序与命名', () => {
  const item = (name, size, modifiedMs, durationSec = 0) => ({ video: Object.assign(newVideo(name, name, 'local'), { title: name, durationSec }),
    fileName: `${name}.mp4`, path: name, sizeBytes: size, modifiedMs });
  const day = 86400000;
  const items = [item('第10集', 200 * 1024 * 1024, 0, 5), item('第2集', 5, 9 * day, 0), item('a', 6, 10 * day, 9)];
  const names = (list) => list.map((i) => i.video.title);
  const none = () => false;
  assert.deepEqual(names(local.selectLocal(items, 'recent', '', 10 * day, none, none)), ['第2集', 'a']);
  assert.deepEqual(names(local.selectLocal(items, 'large', '', 0, none, none)), ['第10集']);
  assert.deepEqual(names(local.selectLocal(items, 'all', '集 2', 0, none, none)), ['第2集']);
  assert.deepEqual(names(local.sortLocal(items, 'NAME_ASC', () => 0)), ['a', '第2集', '第10集']);
  assert.deepEqual(names(local.sortLocal(items, 'SHORTEST', () => 0)), ['第10集', 'a', '第2集'], '时长未知排最后');
  const taken = new Set(['a.mp4', 'a (2).mp4']);
  assert.equal(local.uniqueName('a.MP4', (n) => taken.has(n)), 'a (3).mp4');
  assert.equal(local.uniqueName('../..\\x:y.mp4', () => false), '_.._x_y.mp4');
  assert.equal(local.uniqueName('...', () => false), 'video.mp4');
});

test('下载队列存取：坏数据丢弃，标识必须是 UUID', () => {
  const token = '5f0c7c4e-2b1a-4b7e-9a55-0d8a3c0f1e22';
  const job = { token, video: online('1'), status: 'paused', error: '', received: 5, total: 9, speed: 3, learn: true, createdAt: 1,
    taskId: '77', attempts: 1, readyAt: 9, sampledAt: 9, sampledBytes: 9 };
  const text = jobs.encodeJobs([job]);
  const [back] = jobs.decodeJobs(text);
  assert.deepEqual([back.token, back.status, back.received, back.taskId, back.speed], [token, 'paused', 5, '77', 0]);
  assert.deepEqual(jobs.decodeJobs(text.replace(token, '../../etc')), []);
  assert.deepEqual(jobs.decodeJobs('oops'), []);
  assert.equal(jobs.downloadName(online('1', { src: 'https://a.b/x.WEBM?q=1' })), '1.webm');
  assert.equal(jobs.downloadName(online('1', { src: 'https://twiclip.app/media/video/x-1' })), '1.mp4');
});

test('版本号逐段比较', () => {
  for (const [a, b, newer] of [['1.10.0', '1.9.9', true], ['1.0', '1.0.0', false], ['0.1.0', '0.2', false], ['1.0.1-beta', '1.0.0', true]]) {
    assert.equal(isNewerVersion(a, b), newer, `${a} > ${b}`);
  }
});
