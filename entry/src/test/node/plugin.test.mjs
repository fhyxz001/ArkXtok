import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { fixture, load } from './loader.mjs';

const { parsePlugin } = await load('plugin/PluginReader');
const { pluginHosts, pluginWarnings } = await load('plugin/PluginSpec');
const engine = await load('plugin/PluginEngine');

const pluginText = (name) => readFileSync(new URL(`../../../../plugins/${name}.json`, import.meta.url), 'utf8');
const plugin = (name) => {
  const result = parsePlugin(pluginText(name));
  assert.equal(result.error, '', name);
  return result.plugin;
};
const pektino = plugin('pektino');
const twiidol = plugin('twiidol');
const twiclip = plugin('twiclip');
const sfmcompile = plugin('sfmcompile');

const cursor = (extra = {}) => ({ page: 1, cursor: '', offset: 0, seed: '42', ...extra });
const query = (range, sort = '', category = '') => ({ range, sort, category });
const url = (spec, q, c = cursor(), fallback = false) => engine.buildRequest(spec, q, c, fallback).url;
const parse = (spec, q, body, c = cursor(), fallback = false) =>
  engine.parsePage(spec, engine.buildRequest(spec, q, c, fallback), body, c);

test('示例插件只访问声明过的域名', () => {
  assert.deepEqual(pluginHosts(twiclip), ['twiclip.app', 'video.twimg.com', 'pektino.com', 'www.pektino.com', 'pbs.twimg.com']);
  for (const spec of [pektino, twiidol, twiclip, sfmcompile]) {
    assert.deepEqual(pluginWarnings(spec), []);
  }
});

test('榜单 ID 与 NAS 服务端一致', () => {
  const ids = (spec) => spec.channels.map((channel) => channel.id);
  assert.deepEqual(ids(pektino), ['daily', 'weekly', 'monthly', 'all', 'treasure', 'trending', 'random']);
  assert.deepEqual(ids(twiidol), ['daily', 'weekly', 'monthly', 'yearly', 'weekly_likes', 'monthly_likes', 'yearly_likes', 'newest', 'random']);
  assert.deepEqual(ids(twiclip), ['trending', 'daily', 'weekly', 'monthly', 'newest', 'all']);
  assert.deepEqual(ids(sfmcompile), ['newest']);
});

test('TwiClip 请求地址与 Android 相同', () => {
  const at = (offset) => cursor({ offset });
  assert.equal(url(twiclip, query('weekly', 'favorite'), at(40)),
    'https://twiclip.app/api/clips?board=7d&sort=likes&offset=40&likes=0');
  // 热门与最新固定用 rank
  assert.equal(url(twiclip, query('trending', 'favorite')),
    'https://twiclip.app/api/clips?board=heat&sort=rank&offset=0&likes=0');
  assert.equal(url(twiclip, query('newest', 'duration_desc'), at(20)),
    'https://twiclip.app/api/clips?board=newest&sort=rank&offset=20&likes=0');
});

test('TwiIdol 请求地址与 Android 相同', () => {
  assert.equal(url(twiidol, query('daily')),
    'https://www.twiidol.com/api/ranking?range=24h&limit=30&metric=downloads');
  assert.equal(url(twiidol, query('weekly_likes'), cursor({ page: 2, cursor: '30' })),
    'https://www.twiidol.com/api/ranking?range=1w&limit=30&metric=likes&cursor=30');
  assert.equal(url(twiidol, query('newest')), 'https://www.twiidol.com/api/history?range=1y&limit=30');
  assert.equal(url(twiidol, query('random')),
    'https://www.twiidol.com/api/history?range=1y&limit=30&random=1&seed=42');
  assert.match(url(twiidol, query('random'), cursor({ page: 3 })), /seed=44$/);
});

test('Pektino 的接口、网页与分类切换', () => {
  assert.equal(url(pektino, query('daily')),
    'https://pektino.com/api/media?page=1&per_page=30&range=timely&ids=&category=&isFilteredOnly=0&sort=pv');
  assert.match(url(pektino, query('weekly', 'favorite', 'kyonyu'), cursor({ page: 2 })),
    /page=2&per_page=30&range=weekly&ids=&category=kyonyu&isFilteredOnly=0&sort=favorite$/);
  assert.equal(url(pektino, query('treasure')), 'https://pektino.com/zh-CN/treasure?sort=favorite');
  assert.equal(url(pektino, query('trending', 'pv'), cursor({ page: 3 })),
    'https://pektino.com/zh-CN/trending?sort=pv&page=3');
  assert.match(url(pektino, query('treasure', '', 'beautiful-girl')), /api\/media\?.*range=all&.*category=beautiful-girl&.*sort=pv$/);
  assert.equal(url(pektino, query('random')), 'https://pektino.com/zh-CN/random');
  assert.equal(url(pektino, query('daily'), cursor(), true), 'https://pektino.com/zh-CN');
  assert.ok(engine.hasFallback(pektino, query('daily'), cursor()));
  assert.ok(!engine.hasFallback(pektino, query('daily'), cursor({ page: 2 })));
  assert.ok(!engine.hasFallback(pektino, query('daily', '', 'beautiful-girl'), cursor()));
});

test('TwiClip 样本：名次、ID、点赞估算与原帖', () => {
  const page = parse(twiclip, query('weekly'), fixture('twiclip.json'), cursor({ offset: 40, page: 2 }));
  assert.equal(page.hasNext, false);
  assert.equal(page.items.length, 4);
  const [first, second, third, fourth] = page.items;
  assert.equal(first.id, '1900000000000000001');
  assert.equal(first.clipId, 'twixive-1900000000000000001');
  assert.equal(first.src, 'https://twiclip.app/media/video/twixive-1900000000000000001');
  assert.equal(first.poster, 'https://twiclip.app/media/cover/twixive-1900000000000000001');
  assert.equal(first.authorUrl, 'https://x.com/example_one');
  assert.equal(first.sourceUrl, '');
  assert.equal(first.durationSec, 4551);
  assert.equal(first.playCount, 221);
  assert.equal(first.likesEstimated, false);
  assert.equal(second.id, '1900000000000000002_0');
  assert.equal(second.likesEstimated, true);
  assert.equal(second.favoriteCount, 3400);
  assert.equal(second.durationSec, 0);
  assert.equal(second.playCount, -1);
  assert.equal(second.title, 'TwiClip #43');
  assert.equal(third.id, 'twiclip_pektino-aB3_9Z');
  assert.equal(third.urlCd, 'aB3_9Z');
  assert.equal(third.sourceUrl, '');
  assert.equal(fourth.sourceUrl, 'https://x.com/example/status/1900000000000000003');
  assert.equal(fourth.author, 'example');
  assert.ok(page.items.every((item) => item.provider === 'twiclip'));
});

test('TwiClip 偏移按原始条数计算，最新榜每页 20 条', () => {
  const rows = (count, id) => Array.from({ length: count }, (_, i) => ({ id: id(i + 1) }));
  const clips = rows(40, (i) => `x-1000000000000000001-${i}`);
  const more = parse(twiclip, query('daily'), JSON.stringify({ items: clips, total: 81 }), cursor({ offset: 40 }));
  assert.equal(more.items.length, 40);
  assert.equal(more.items[0].id, '1000000000000000001');
  assert.equal(more.items[1].id, '1000000000000000001_2');
  assert.equal(more.hasNext, true);
  assert.equal(more.next.offset, 80);
  assert.equal(parse(twiclip, query('daily'), JSON.stringify({ items: clips, total: 80 }), cursor({ offset: 40 })).hasNext, false);
  const newest = parse(twiclip, query('newest'), JSON.stringify({ items: rows(20, (i) => `clip-item-${i}`), total: 50 }));
  assert.equal(newest.hasNext, true);
  assert.equal(newest.next.offset, 20);
});

test('TwiClip 跳过坏条目，不把其他站点当原帖', () => {
  const body = JSON.stringify({
    items: [{}, null, { id: '../media' }, {
      id: 'valid_clip', author: 'a/b', likes: '≈1,234', duration_seconds: '—', caption: '@someone',
      page: 'https://twihub.link/posts/valid_clip'
    }]
  });
  const [row, ...rest] = parse(twiclip, query('all'), body).items;
  assert.equal(rest.length, 0);
  assert.equal(row.id, 'twiclip_valid_clip');
  assert.equal(row.favoriteCount, 1234);
  assert.ok(row.likesEstimated);
  assert.equal(row.author, '');
  assert.equal(row.sourceUrl, '');
  assert.equal(row.durationSec, 0);
  assert.equal(row.title, '@someone');
  assert.throws(() => parse(twiclip, query('daily'), '{}'), /TwiClip .*格式/);
  assert.throws(() => parse(twiclip, query('daily'), '<html>'), /JSON/);
});

test('TwiIdol 样本：推文 ID 去重，不冒充播放与时间', () => {
  const page = parse(twiidol, query('weekly'), fixture('twiidol-ranking.json'));
  assert.equal(page.next.cursor, '30');
  assert.equal(page.hasNext, true);
  assert.equal(page.items.length, 2);
  const [first, second] = page.items;
  assert.equal(first.id, '1900000000000000001');
  assert.match(first.src, /^https:\/\/video\.twimg\.com\/.*\.mp4\?tag=1$/);
  assert.equal(first.title, 'Example Idol One');
  assert.equal(first.author, 'example_one');
  assert.equal(first.sourceUrl, 'https://x.com/i/web/status/1900000000000000001');
  assert.equal(first.postedAt, '');
  assert.deepEqual([first.durationSec, first.playCount, first.favoriteCount], [0, -1, -1]);
  assert.equal(second.title, '@example_two');
  assert.equal(second.postedAt, '2026-12-21T05:50:03.905Z');
  assert.equal(parse(twiidol, query('weekly'), '{"ok":true,"items":[],"nextCursor":null}').hasNext, false);
});

test('TwiIdol 拒绝不可信视频地址，接受毫秒时间戳', () => {
  const body = JSON.stringify({
    items: [
      { tweetId: '1900000000000000010', bestVideoUrl: 'https://video.twimg.com.invalid/1.mp4' },
      { tweetId: '1900000000000000011', bestVideoUrl: 'http://video.twimg.com/1.mp4' },
      { tweetId: '1900000000000000013', bestVideoUrl: 'https://user@video.twimg.com/1.mp4' },
      { tweetId: '1900000000000000014', bestVideoUrl: 'https://video.twimg.com/1.m3u8' },
      { tweetId: '1900000000000000012', bestVideoUrl: 'https://video.twimg.com/media/ok.mp4', ts: 1798497601483, userName: 'ok_user' }
    ], nextCursor: null
  });
  const items = parse(twiidol, query('weekly'), body).items;
  assert.deepEqual(items.map((item) => item.id), ['1900000000000000012']);
  assert.match(items[0].postedAt, /^2026-/);
});

test('SFMCompile 页面：条目、翻页与封面升级 https', () => {
  const html = `<html><article class="post"><a class="t" href="https://sfmcompile.club/first-clip/" rel="bookmark">A &amp; B</a>
    <video poster="http://sfmcompile.club/wp-content/uploads/a.jpg"><source src="http://sfmcompile.club/wp-content/uploads/2026/12/a.mp4"></video></article>
    <ARTICLE><p>广告</p></ARTICLE>
    <article><video src='https://sfmcompile.club/wp-content/uploads/2026/12/Raw Name.mp4'></video></article>
    <article><video src='https://sfmcompile.club/wp-content/uploads/2026/12/raw.name.mp4'></video></article>
    <article><video src='https://evil.invalid/wp-content/uploads/x.mp4'></video></article></html>`;
  const page = parse(sfmcompile, query('newest'), html);
  assert.deepEqual(page.items.map((item) => item.id), ['sfmcompile_first-clip', 'sfmcompile_raw_name']);
  const [first, second] = page.items;
  assert.equal(first.title, 'A & B');
  assert.equal(first.src, 'https://sfmcompile.club/wp-content/uploads/2026/12/a.mp4');
  assert.equal(first.poster, 'https://sfmcompile.club/wp-content/uploads/a.jpg');
  assert.equal(first.sourceUrl, 'https://sfmcompile.club/first-clip/');
  assert.equal(second.sourceUrl, second.src);
  assert.equal(page.hasNext, true);
  assert.equal(url(sfmcompile, query('newest')), 'https://sfmcompile.club/');
  assert.equal(url(sfmcompile, query('newest'), page.next), 'https://sfmcompile.club/page/2/');
  assert.equal(parse(sfmcompile, query('newest'), '<html></html>').hasNext, false);
});

const row = (id, extra = {}) => ({ id, mp4: `https://video.twimg.com/v/${id}.mp4`, time: 31, ...extra });

test('Pektino 接口：字段回退、毫秒时长与页数', () => {
  const body = JSON.stringify({
    currentPage: 1, lastPage: 3, items: [
      row(101, { title: '标题', tweet_account: '@demo', tweet_url: 'http://twitter.com/demo/status/123', pv: '20', favorite: 5, _count: { comments: 7 }, time: 31000, url_cd: 'abcDEF12', thumbnail: 'https://pbs.twimg.com/a.jpg', posted_at: '2026-12-01T00:00:00Z' }),
      { id: 0, url_cd: 'zz_9-Xy8', url: 'https://video.twimg.com/v/b.mp4', tweet_url: 'https://x.com/other/status/9' },
      { url: 'https://video.twimg.com/ext_tw_video/190000000000000123/pu/vid/c.mp4' },
      { id: 'bad', url: 'https://tracker.invalid/x.mp4' }
    ]
  });
  const page = parse(pektino, query('daily'), body);
  assert.equal(page.hasNext, true);
  const [first, second, third, ...rest] = page.items;
  assert.equal(rest.length, 0);
  assert.equal(first.id, '101');
  assert.equal(first.durationSec, 31);
  assert.equal(first.commentCount, 7);
  assert.equal(first.playCount, 20);
  assert.equal(first.author, 'demo');
  assert.equal(first.sourceUrl, 'https://twitter.com/demo/status/123');
  assert.equal(first.urlCd, 'abcDEF12');
  assert.equal(second.id, 'zz_9-Xy8');
  assert.equal(second.author, 'other');
  assert.equal(second.title, '@other');
  assert.equal(third.id, '190000000000000123');
});

test('Pektino 网页：拼接流式片段，取最长的视频数组', () => {
  const items = [row('a1'), row('a2', { title: '带 ] 和 \\" 的标题' }), { id: 'broken' }];
  const flight = `{"movies":[{"id":1,"name":"不是视频"}],"initialItems":${JSON.stringify(items)}}`;
  const half = Math.floor(flight.length / 2);
  const push = (text) => `<script>self.__next_f.push([1,${JSON.stringify(text)}])</script>`;
  // 片段之间以换行拼接，所以在字段边界切开。
  const cut = flight.indexOf('"initialItems"');
  assert.ok(half > 0 && cut > 0);
  const html = `<a href="?sort=pv&amp;page=2">2</a><a href="?page=7">7</a>${push(flight.slice(0, cut))}${push(flight.slice(cut))}<script>self.__next_f.push(oops)</script>`;
  const page = parse(pektino, query('treasure'), html);
  assert.deepEqual(page.items.map((item) => item.id), ['a1', 'a2']);
  assert.equal(page.hasNext, true);
  assert.equal(parse(pektino, query('treasure'), html, cursor({ page: 7 })).hasNext, false);
  const random = parse(pektino, query('random'), html);
  assert.equal(random.hasNext, true);
});

test('懒查询原帖', () => {
  const clip = { clipId: 'twixive-1900000000000000001', urlCd: '' };
  assert.equal(engine.linkUrl(twiclip, clip), 'https://twiclip.app/tweet/twixive-1900000000000000001');
  assert.deepEqual(engine.parseLinks(twiclip, 'https://x.com/example_one/status/1900000000000000999', true),
    { sourceUrl: 'https://x.com/example_one/status/1900000000000000999', author: 'example_one', authorUrl: 'https://x.com/example_one' });
  assert.equal(engine.parseLinks(twiclip, 'https://ads.invalid/', true).sourceUrl, '');
  assert.equal(engine.linkUrl(pektino, { urlCd: '../x', clipId: '' }), '');
  assert.equal(engine.linkUrl(pektino, { urlCd: 'abcDEF12', clipId: '' }), 'https://pektino.com/zh-CN/movie/abcDEF12');
  const html = `<script>self.__next_f.push([1,${JSON.stringify('{"tweet_url":"https:\\/\\/x.com\\/demo\\/status\\/77","tweet_account":"@demo"}')}])</script>`;
  assert.deepEqual(engine.parseLinks(pektino, html, false),
    { sourceUrl: 'https://x.com/demo/status/77', author: 'demo', authorUrl: 'https://x.com/demo' });
  assert.equal(engine.parseLinks(pektino, '<a href="https://twitter.com/abc/status/5">', false).sourceUrl, 'https://twitter.com/abc/status/5');
});

const v1 = (change = {}) => JSON.stringify({
  schemaVersion: 1, id: 'demo', name: '示例', version: '1.0.0', type: 'http-json',
  request: { url: 'https://example.com/api/list', query: { page: '{page}', per_page: '{perPage}', range: '{channel}', sort: '{sort}', category: '{category}' } },
  channels: [{ id: 'daily', label: '日榜', value: 'timely' }],
  pagination: { pageStart: 1, perPage: 30, itemsPath: 'data.list' },
  mapping: { id: 'id', videoUrl: ['mp4', 'url'], title: 'title', duration: 'time', author: 'user' }, ...change
});

test('v1 插件继续可用', () => {
  const spec = parsePlugin(v1()).plugin;
  assert.equal(url(spec, query('daily')), 'https://example.com/api/list?page=1&per_page=30&range=timely&sort=&category=');
  const page = parse(spec, query('daily'), JSON.stringify({
    data: { list: [{ id: 'a b', mp4: 'https://cdn.example.com/a.mp4', title: 'T', time: 12, user: '@某人' }, { url: 'http://192.168.1.1/x.mp4' }, { url: 'ftp://x' }] }
  }));
  assert.deepEqual(page.items.map((item) => [item.id, item.author, item.durationSec]), [['a b', '某人', 12]]);
  assert.equal(pluginWarnings(spec).length, 1);
  assert.equal(pluginWarnings(parsePlugin(v1({ request: { url: 'http://example.com/x' } })).plugin).length, 2);
});

test('导入时拒绝危险或错误的声明', () => {
  const base = JSON.parse(pluginText('twiclip'));
  const bad = (change, pattern) => {
    const copy = structuredClone(base);
    change(copy);
    const result = parsePlugin(JSON.stringify(copy));
    assert.equal(result.ok, false);
    assert.match(result.error, pattern);
  };
  bad((p) => { p.requests.clips.url = 'https://other.invalid/api'; }, /没有写进 hosts/);
  bad((p) => { p.requests.clips.url = 'https://{board}.twiclip.app/api'; }, /https 地址/);
  bad((p) => { p.requests.clips.url = 'http://twiclip.app/api'; }, /https 地址/);
  bad((p) => { p.requests.clips.url = 'https://twiclip.app:8443/api'; }, /https 地址/);
  bad((p) => { p.hosts.push('192.168.1.1'); }, /公网域名/);
  bad((p) => { p.hosts.push('localhost'); }, /公网域名/);
  bad((p) => { p.mediaHosts.push('nas.local'); }, /公网域名/);
  bad((p) => { delete p.mediaHosts; }, /mediaHosts 必填/);
  bad((p) => { p.requests.clips.headers.Cookie = 'a=1'; }, /不允许包含 Cookie/);
  bad((p) => { p.requests.clips.headers['X-A'] = 'a\r\nHost: b'; }, /不合法/);
  bad((p) => { p.requests.clips.query.x = '{unknown}'; }, /没有对应的变量/);
  bad((p) => { p.channels[0].vars.board = '../admin'; }, /路径/);
  bad((p) => { p.mapping.id[0].match = '(a+)+(?=b)'; }, /前后查找/);
  bad((p) => { p.mapping.id[0].match = '(a*)*'; }, /空内容/);
  bad((p) => { p.channels[1].id = 'trending'; }, /不能重复/);
  bad((p) => { p.recommend = ['nope']; }, /recommend/);
  bad((p) => { p.schemaVersion = 3; }, /schemaVersion 3/);
  for (const text of ['', '[]', 'null', '{"schemaVersion":1}', 'x'.repeat(300000)]) {
    assert.equal(parsePlugin(text).ok, false);
  }
  for (const target of ['http://127.0.0.1/a', 'https://192.168.1.10/a', 'https://localhost/a', 'https://router.lan/a', 'https://[::1]/a', 'https://0x7f.1/a']) {
    assert.match(parsePlugin(v1({ request: { url: target } })).error, /request\.url/, target);
  }
});

test('原型链上的字段不会被当成数据', () => {
  const copy = JSON.parse(v1());
  copy.mapping.title = 'constructor.name';
  copy.mapping.author = '__proto__.x';
  const spec = parsePlugin(JSON.stringify(copy)).plugin;
  const item = parse(spec, query('daily'), JSON.stringify({ data: { list: [{ id: 'a', mp4: 'https://cdn.example.com/a.mp4' }] } })).items[0];
  assert.equal(item.title, 'a');
  assert.equal(item.author, '');
});

test('视频 ID 与三端共用的对照样本一致', async () => {
  const { RuleContext } = await load('plugin/FieldRules');
  const { idFromUrl } = await load('common/MediaRules');
  const samples = JSON.parse(fixture('video-ids.json'));
  let compared = 0;
  const check = (spec, sample, body) => {
    let id = null;
    try {
      id = parse(spec, query('daily'), JSON.stringify({ items: [body] })).items[0].id;
    } catch (e) {
      assert.equal(e.kind, 'format');
    }
    assert.equal(id, sample.id, JSON.stringify(sample.input));
    compared++;
  };
  for (const sample of samples.pektino) check(pektino, sample, sample.input);
  for (const sample of samples.twiidol) check(twiidol, sample, { bestVideoUrl: 'https://video.twimg.com/a.mp4', ...sample.input });
  for (const sample of samples.twiclip) check(twiclip, sample, sample.input);
  for (const sample of samples.sfmcompile) {
    assert.equal(new RuleContext(sample.input).first(sfmcompile.mapping.fields.id, () => true), sample.id);
    compared++;
  }
  assert.equal(idFromUrl('https://pektino.com/'), '5d52dae428c33f7a');
  assert.equal(compared, Object.values(samples).filter(Array.isArray).flat().length);
});
test('SFMCompile 样本页与服务端解析结果一致', () => {
  const page = parse(sfmcompile, query('newest'), fixture('sfmcompile-page.html'));
  assert.deepEqual(page.items.map((item) => [item.id, item.title]), [
    ['sfmcompile_sample-post-1', "Sample & Title 'One'"], ['sfmcompile_My_Clip_02', 'My.Clip_02']
  ]);
  assert.ok(page.items.every((item) => item.src.startsWith('https://sfmcompile.club/wp-content/uploads/')));
});

test('异常页面：没有闭合的标签和数组不会卡住解析', () => {
  const fill = (unit, size) => unit.repeat(Math.ceil(size / unit.length)).slice(0, size);
  const size = 1024 * 1024;
  const run = (spec, range, body) => {
    const started = performance.now();
    let items = [];
    try { items = parse(spec, query(range), body).items; } catch (e) { assert.equal(e.kind, 'format', e.message); }
    const used = performance.now() - started;
    assert.ok(used < 4000, `${spec.id} ${body.slice(0, 40)} 用时 ${used.toFixed(0)}ms`);
    return items;
  };
  for (const unit of ['<a ', '<a href="https://sfmcompile.club/a', 'poster="https://a', '<article><a ']) {
    run(sfmcompile, 'newest', `<article>${fill(unit, size)}`);
  }
  const good = '"items":[{"id":"abcd","mp4":"https://video.twimg.com/a.mp4"}]';
  for (const unit of ['self.__next_f.push([', '"items":[', '"initialItems":["']) {
    run(pektino, 'treasure', fill(unit, size));
    assert.equal(run(pektino, 'treasure', good + fill('"items":[', size)).length, 1, '预算用完时保留已经找到的结果');
  }
  run(pektino, 'treasure', fill('"items":[', size / 2) + fill(']', size / 2));
  // 合法但很大的页面不能被误伤。
  const large = `${good}${fill('<p class="text">正常内容 a=1&amp;b=2</p>', 7 * size)}<a href="?sort=pv&amp;page=9">`;
  const built = engine.buildRequest(pektino, query('treasure'), cursor(), false);
  const page = engine.parsePage(pektino, built, large, cursor());
  assert.deepEqual([page.items.length, page.hasNext], [1, true]);
});
