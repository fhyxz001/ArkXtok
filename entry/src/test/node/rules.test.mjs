import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { test } from 'node:test';
import { load } from './loader.mjs';

const urls = await load('common/Url');
const rules = await load('common/MediaRules');
const hash = await load('common/Hash');
const format = await load('common/Format');

test('MD5 与标准实现一致', () => {
  for (const text of ['', 'a', '视频🎬', 'x'.repeat(55), 'x'.repeat(56), 'x'.repeat(64), 'https://a.b/c?d=1'.repeat(40)]) {
    assert.equal(hash.md5Hex(text), createHash('md5').update(text, 'utf8').digest('hex'), text.slice(0, 20));
  }
  // Java: UUID.nameUUIDFromBytes("hello".getBytes())
  assert.equal(hash.nameUuid('hello'), '5d41402a-bc4b-3a76-b971-9d911017c592');
  assert.match(hash.randomUuid(), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
});

test('从视频地址生成 ID', () => {
  assert.equal(rules.idFromUrl('https://video.twimg.com/ext_tw_video/190000000000000123/pu/a.mp4'), '190000000000000123');
  assert.equal(rules.idFromUrl('https://video.twimg.com/tweet_video/EabcD-1.mp4?tag=1'), 'EabcD-1');
  for (const odd of ['https://a.b/c d.mp4', 'https://a.b/c%20d.mp4', 'https://a.b/%E8%A7%86.mp4', 'https://a.b/']) {
    assert.equal(rules.idFromUrl(odd), createHash('md5').update(odd).digest('hex').slice(0, 16));
  }
});

test('ID 逐字符替换，不合并也不去首尾', () => {
  assert.equal(rules.safeId('sfmcompile_a..b_'), 'sfmcompile_a__b_');
  assert.equal(rules.safeId('中'.repeat(120)).length, 100);
});

test('NAS 派单地址规则', () => {
  const ok = [
    ['pektino', 'https://video.twimg.com/a/b.MP4?tag=12'], ['pektino', 'https://www.pektino.com/x.mp4'],
    ['twiidol', 'https://video.twimg.com/a.mp4'], ['twiclip', 'https://twiclip.app/media/video/x-123'],
    ['sfmcompile', 'https://sfmcompile.club/wp-content/uploads/2026/a.mp4']
  ];
  const bad = [
    ['pektino', 'https://video.twimg.com/a.m3u8'], ['pektino', 'https://video.twimg.com.example.com/a.mp4'],
    ['twiidol', 'https://pektino.com/a.mp4'], ['twiclip', 'https://twiclip.app/media/video/a/b'],
    ['twiclip', 'https://twiclip.app/media/video/abc'], ['sfmcompile', 'https://sfmcompile.club/a.mp4'],
    ['pektino', 'http://video.twimg.com/a.mp4'], ['pektino', 'https://video.twimg.com:8443/a.mp4'],
    ['pektino', 'https://u:p@video.twimg.com/a.mp4'], ['pektino', 'https://video.twimg.com/a.mp4#x'], ['other', 'https://video.twimg.com/a.mp4']
  ];
  for (const [source, url] of ok) assert.ok(rules.isSendableUrl(source, url), url);
  for (const [source, url] of bad) assert.ok(!rules.isSendableUrl(source, url), url);
});

test('X 账号与原帖', () => {
  assert.equal(rules.cleanHandle(' @Demo_1 '), 'Demo_1');
  for (const raw of ['i', 'Home', 'a/b', '', '@', 'x'.repeat(31)]) assert.equal(rules.cleanHandle(raw), '', raw);
  assert.equal(rules.xPostHandle('https://x.com/demo/status/1?s=20'), 'demo');
  assert.equal(rules.xPostHandle('https://x.com/i/web/status/1'), '');
  for (const raw of ['http://x.com/demo/status/1', 'https://x.com/demo', 'https://x.com.invalid/demo/status/1']) {
    assert.equal(rules.xPostHandle(raw), null, raw);
  }
});

test('地址解析拒绝歧义写法', () => {
  for (const raw of ['https://a.com\\@b.com/', 'https://a.com /', 'https://127.1/', 'https://0x7f.0.0.1/', 'https://2130706433/',
    'https://01.2.3.4/', 'https://a.com:/', 'https://a.com:99999/', 'https://[::1', 'ftp://a.com', 'https:///x', 'https://a..b/', 'https://a%2eb.com/', 'https://例子.com/']) {
    assert.equal(urls.parseUrl(raw), null, raw);
  }
  const url = urls.parseUrl('HTTPS://User:p@Example.COM:443/a/b?c=d#e');
  assert.deepEqual([url.scheme, url.host, url.port, url.path, url.query, url.hasUser, url.hasFragment],
    ['https', 'example.com', 443, '/a/b', 'c=d', true, true]);
});

test('局域网与公网判断', () => {
  for (const host of ['10.0.0.1', '192.168.1.2', '172.16.0.1', '172.31.255.255', '127.0.0.1', 'localhost']) assert.ok(urls.isLanHost(host), host);
  for (const host of ['172.32.0.1', '8.8.8.8', '192.169.0.1', 'nas.example.com']) assert.ok(!urls.isLanHost(host), host);
  for (const host of ['8.8.8.8', 'nas.local', 'router.lan', 'intranet', '::1']) assert.ok(!urls.isPublicHost(host), host);
});

test('重定向地址解析', () => {
  const base = 'https://a.com/x/y?z=1';
  assert.equal(urls.resolveLocation(base, '/b'), 'https://a.com/b');
  assert.equal(urls.resolveLocation(base, 'b'), 'https://a.com/x/b');
  assert.equal(urls.resolveLocation(base, '//b.com/c'), 'https://b.com/c');
  assert.equal(urls.resolveLocation(base, '?q'), 'https://a.com/x/y?q');
  assert.equal(urls.resolveLocation('http://10.0.0.1:5005/a', 'c'), 'http://10.0.0.1:5005/c');
  for (const bad of ['javascript:alert(1)', 'file:///etc/passwd', '']) assert.equal(urls.resolveLocation(base, bad), '');
});

test('数字、时长、大小与时间', () => {
  assert.deepEqual([0, 9999, 10000, 12345, 99994999, 100000000, -1, NaN].map(format.formatCount),
    ['0', '9999', '1万', '1.2万', '9999.5万', '1亿', '', '']);
  assert.equal(format.formatCount(99999999), '1亿');
  assert.deepEqual([0, 0.4, 65, 3661].map(format.formatDuration), ['', '00:01', '01:05', '1:01:01']);
  assert.deepEqual([0, 999, 61000].map(format.formatPosition), ['00:00', '00:00', '01:01']);
  assert.deepEqual([0, 512, 1536, 1048576, 1610612736].map(format.formatSize), ['', '512 B', '2 KB', '1.0 MB', '1.50 GB']);
  assert.equal(format.parseTimestampMs('2026-12-01T08:00:00+08:00'), Date.UTC(2026, 11, 1));
  assert.equal(format.parseTimestampMs('1798497601483'), 1798497601483);
  assert.equal(format.parseTimestampMs('1798497601'), 1798497601000);
  for (const bad of ['', 'abc', '2026-13-01', '2026-12-01T99:00:00Z']) assert.equal(format.parseTimestampMs(bad), 0, bad);
  const now = Date.UTC(2026, 11, 10);
  assert.equal(format.formatRelativeTime('2026-12-09T23:00:00Z', now), '1小时前');
  assert.equal(format.formatRelativeTime('2026-12-11T00:00:00Z', now), '');
  assert.equal(format.safeFileName('a/b:c.mp4'), 'a_b_c.mp4');
});
