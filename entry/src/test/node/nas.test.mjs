/** NAS 地址、配对链接、目录解析与索引规则。样本与 Xtok 的 NasAddressTest / NasLibraryTest 一致 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { load } from './loader.mjs';

const setup = await load('model/NasSetup');
const listing = await load('model/NasListing');
const index = await load('model/NasIndex');
const url = await load('common/Url');

test('只有私有地址算局域网', () => {
  for (const host of ['10.0.0.1', '172.16.0.1', '172.31.255.1', '192.168.1.10', '169.254.3.4', '127.0.0.1', 'localhost', '::1']) {
    assert.equal(url.isLanHost(host), true, host);
  }
  for (const host of ['8.8.8.8', '172.15.0.1', '172.32.0.1', '192.169.1.1', 'nas.example.com', '192.168.1', '192.168.1.256', '010.1.1.1', '']) {
    assert.equal(url.isLanHost(host), false, host);
  }
});

test('地址栏接受 IP、带端口的 IP 与完整地址', () => {
  const parse = (text) => { const r = setup.parseHostInput(text); return r.error ? null : [r.host, r.port, r.tls]; };
  assert.deepEqual(parse(' 192.168.1.10 '), ['192.168.1.10', 0, false]);
  assert.deepEqual(parse('192.168.1.10:8080'), ['192.168.1.10', 8080, false]);
  assert.deepEqual(parse('http://192.168.1.10:2617/'), ['192.168.1.10', 2617, false]);
  assert.deepEqual(parse('https://nas.example.com'), ['nas.example.com', 443, true]);
  assert.deepEqual(parse('https://nas.example.com:8443'), ['nas.example.com', 8443, true]);
  for (const bad of ['', '8.8.8.8', 'nas.example.com', 'http://nas.example.com', '192.168.1.10/path', 'https://u:p@nas.example.com',
    '192.168.1.10?x=1', '192.168.1.999', 'ftp://192.168.1.10', '192.168.1.10:0', '192.168.1.10:99999', '192.168.1.10 evil']) {
    assert.equal(parse(bad), null, bad);
  }
});

test('配对链接只接受局域网地址', () => {
  assert.deepEqual(setup.parsePairLink('xtok://pair?h=192.168.1.10&p=2617&c=123456&tls=0'),
    { host: '192.168.1.10', port: 2617, code: '123456', tls: false });
  assert.deepEqual(setup.parsePairLink('xtok://pair?h=nas.example.com&p=8443&c=123456&tls=1'),
    { host: 'nas.example.com', port: 8443, code: '123456', tls: true });
  for (const bad of ['', 'https://pair?h=192.168.1.10&p=2617&c=123456', 'xtok://other?h=192.168.1.10&p=2617&c=123456',
    'xtok://pair/path?h=192.168.1.10&p=2617&c=123456', 'xtok://pair?h=8.8.8.8&p=2617&c=123456&tls=0',
    'xtok://pair?h=nas.example.com&p=2617&c=123456&tls=0', 'xtok://pair?h=192.168.1.10&h=8.8.8.8&p=2617&c=123456',
    'xtok://pair?h=192.168.1.10%40evil.example&p=2617&c=123456', 'xtok://pair?h=192.168.1.10&p=0&c=123456',
    'xtok://pair?h=192.168.1.10&p=2617&c=12345', 'xtok://pair?h=192.168.1.10&p=2617&c=12345a',
    'xtok://pair?h=192.168.1.10&p=2617&c=%']) {
    assert.equal(setup.parsePairLink(bad), null, bad);
  }
});

test('自动查找不超出手机所在的小网段', () => {
  const wide = setup.lanCandidates('192.168.1.77', 16);
  assert.equal(wide.length, 253);
  assert.ok(wide.every((ip) => ip.startsWith('192.168.1.')) && !wide.includes('192.168.1.77'));
  assert.deepEqual(setup.lanCandidates('192.168.1.66', 29),
    ['192.168.1.65', '192.168.1.67', '192.168.1.68', '192.168.1.69', '192.168.1.70']);
  for (const [ip, prefix] of [['100.64.0.5', 24], ['8.8.8.8', 24], ['192.168.1.2', 32]]) {
    assert.deepEqual(setup.lanCandidates(ip, prefix), []);
  }
});

test('改 IP 后连接标识不变，历史与离线缓存不会丢', () => {
  const before = setup.newProfile('nas-1', '192.168.1.10');
  before.username = 'me';
  const after = { ...setup.copyProfile(before), host: '192.168.1.99' };
  const key = (p, change = {}) => setup.connectionOf(p, { ...setup.serviceConfig(p, 'WEBDAV'), ...change }, 'pw').key;
  assert.equal(key(before), key(after));
  assert.equal(key(before), key(before, { port: 5006, tls: true }));
  assert.notEqual(key(before), key(before, { basePath: 'video' }));
  assert.notEqual(key(before), key(before, { ownAccount: true, username: 'other' }));
  const restored = setup.decodeProfile(JSON.parse(setup.encodeProfile(after)));
  assert.deepEqual(restored, after);
  assert.equal(setup.decodeProfile({ id: 'x', host: 'a b' }), null);
});

test('路径校验拒绝越级与控制字符', () => {
  for (const ok of ['', 'a', '电影/第 1 季/01.mp4', "it's/100%.mp4"]) assert.equal(listing.validNasPath(ok), true, ok);
  for (const bad of ['..', 'a/../b', './a', 'a//b', '/a', 'a/', 'a\\b', 'C:/a', 'a\u0000b', ' ']) {
    assert.equal(listing.validNasPath(bad), false, JSON.stringify(bad));
  }
  assert.equal(listing.uploadPath('电影', 'a.mp4'), '电影/a.mp4');
  for (const name of ['.a.mp4', 'a/b.mp4', 'a.txt', '', '..']) assert.equal(listing.uploadPath('', name), '');
});

const dav = (items) => `<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">${items}</D:multistatus>`;
const davItem = (href, props) => `<D:response><D:href>${href}</D:href><D:propstat><D:prop>${props}</D:prop></D:propstat></D:response>`;

test('WebDAV 目录只接受请求目录的直接子项', () => {
  const xml = dav([
    davItem('/video/%E7%94%B5%E5%BD%B1/', '<D:resourcetype><D:collection/></D:resourcetype>'),
    davItem('/video/%E7%94%B5%E5%BD%B1/%E7%AC%AC10%E9%9B%86.mp4', '<D:displayname>第10集.mp4</D:displayname><D:getcontentlength>2048</D:getcontentlength><D:getlastmodified>Mon, 12 Jan 2026 10:00:00 GMT</D:getlastmodified><D:resourcetype/>'),
    davItem('http://192.168.1.10:5005/video/%E7%94%B5%E5%BD%B1/%E7%AC%AC2%E9%9B%86.mp4', '<D:getcontentlength>7</D:getcontentlength>'),
    davItem('/video/%E7%94%B5%E5%BD%B1/A%26B%20%3Cx%3E/', '<D:displayname>A&amp;B &lt;x&gt;</D:displayname><D:resourcetype><D:collection/></D:resourcetype>'),
    davItem('/video/%E7%94%B5%E5%BD%B1/deep/x.mp4', ''),
    davItem('/video/%E7%94%B5%E5%BD%B1/../secret.mp4', ''),
    davItem('/other/x.mp4', ''), davItem('/video/%E7%94%B5%E5%BD%B1/.hidden.mp4', ''), davItem('/video/%E7%94%B5%E5%BD%B1/readme.txt', ''),
    davItem('/video/%E7%94%B5%E5%BD%B1/a.JPG', '<D:displayname><![CDATA[照片 & 图]]></D:displayname>')
  ].join('<!-- <D:response> -->'));
  const entries = listing.parseMultiStatus(xml, 'video', '电影');
  assert.deepEqual(entries.map((e) => [e.name, e.type]), [
    ['A&B <x>', 'folder'], ['照片 & 图', 'image'], ['第2集.mp4', 'video'], ['第10集.mp4', 'video']
  ]);
  const episode = entries[3];
  assert.deepEqual([episode.path, episode.size, episode.modifiedMs], ['电影/第10集.mp4', 2048, Date.UTC(2026, 0, 12, 10)]);
  for (const broken of ['', '<', '<a', '<D:response><D:href>', '<![CDATA[', '<!--']) {
    assert.deepEqual(listing.parseMultiStatus(broken, '', ''), []);
  }
});

test('OpenList 目录丢弃不合法的名称', () => {
  const entries = listing.parseOpenList({ content: [
    { name: 'b.mp4', size: 9, is_dir: false, modified: '2026-01-02T03:04:05Z', sign: 's=:0' },
    { name: '文件夹', size: 0, is_dir: true }, { name: '../x.mp4' }, { name: 'a/b.mp4' }, { name: '.x.mp4' }, { name: 'x.exe' }, 3, null
  ] }, 'top');
  assert.deepEqual(entries.map((e) => [e.path, e.type, e.size]), [['top/文件夹', 'folder', -1], ['top/b.mp4', 'video', 9]]);
  assert.equal(entries[1].sign, 's=:0');
  assert.equal(entries[1].modifiedMs, Date.UTC(2026, 0, 2, 3, 4, 5));
});

test('名称里的数字按大小排序', () => {
  const names = ['第10集', '第2集', '第02集b', 'a', 'B', '第1集'];
  assert.deepEqual(names.sort(listing.naturalCompare), ['a', 'B', '第1集', '第2集', '第02集b', '第10集']);
});

const file = (path, size = 1, modifiedMs = 0) => ({ path, name: path.split('/').pop(), type: 'video', size, modifiedMs, sign: '' });
const folder = (path) => ({ path, name: path, type: 'folder', size: -1, modifiedMs: 0, sign: '' });

test('索引扫描：中途断网不会发布残缺结果，越级条目会被忽略', async () => {
  const tree = { a: [folder('a/b'), file('a/1.mp4', 1, 5), file('c/9.mp4')], 'a/b': [file('a/b/2.mp4', 1, 9), folder('a/b')] };
  const found = await index.scanFolders(['a'], async (path) => tree[path], () => {});
  assert.deepEqual(found.map((e) => e.path), ['a/b/2.mp4', 'a/1.mp4']);
  await assert.rejects(index.scanFolders(['a'], async (path) => {
    if (path === 'a/b') throw new Error('断网');
    return tree[path];
  }, () => {}));
});

test('索引的目录合并、移除与存取', () => {
  let state = index.mergeScan(index.emptyIndex('k'), 'a/b', [file('a/b/2.mp4')]);
  state = index.mergeScan(state, 'c', [file('c/3.mp4')]);
  state = index.mergeScan(state, 'a', [file('a/b/2.mp4'), file('a/1.mp4')]);
  assert.deepEqual(state.roots, ['c', 'a']);
  assert.equal(state.videos.length, 3);
  state = index.withOffline(state, [{ key: 'f'.repeat(32), entry: file('a/1.mp4') }]);
  const removed = index.removeRoot(state, 'a');
  assert.deepEqual(removed.videos.map((e) => e.path), ['c/3.mp4']);
  assert.equal(removed.offline.length, 1, '移出混播不影响离线副本');
  assert.deepEqual(index.decodeIndexes(index.encodeIndexes([state])), [state]);
  assert.equal(index.decodeIndexes('{'), null);
  const hostile = JSON.stringify({ connections: [{ connectionKey: 'k', roots: ['../x'], videos: [{ path: '../x.mp4' }],
    offline: [{ key: '../../x', entry: file('a.mp4') }] }] });
  assert.deepEqual(index.decodeIndexes(hostile), [index.emptyIndex('k')]);
});
