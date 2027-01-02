import assert from 'node:assert/strict';
import { test } from 'node:test';
import { load } from '../loader.mjs';

const { ListSource } = await load('components/ui/ListSource');
const { CellSource } = await load('components/ui/CellSource');
const { SheetHost } = await load('components/ui/SheetHost');
const { splitHits } = await load('components/media/TextHits');
const { filterTags } = await load('pages/discover/FilterTags');
const { defaultFilters } = await load('model/Feed');

/** 按 LazyForEach 的规则重放通知，得到界面上实际的列表 */
function mirror(source) {
  const shown = source.all().slice();
  const events = [];
  source.registerDataChangeListener({
    onDataReloaded() { events.push('reload'); shown.splice(0, shown.length, ...source.all()); },
    onDataAdd(i) { events.push(`add ${i}`); shown.splice(i, 0, source.getData(i)); },
    onDataDelete(i) { events.push(`delete ${i}`); shown.splice(i, 1); }
  });
  return { shown, events };
}
const make = (text) => { const s = new ListSource((x) => x); s.replace([...text]); return s; };

test('追加只通知新增，已有的行不动', () => {
  const s = make('abc'), m = mirror(s);
  s.replace([...'abcde']);
  assert.deepEqual(m.events, ['add 3', 'add 4']);
  assert.equal(m.shown.join(''), 'abcde');
});

test('删除从后往前通知，界面与数据一致', () => {
  const s = make('abcdef'), m = mirror(s);
  s.replace([...'ace']);
  assert.deepEqual(m.events, ['delete 5', 'delete 3', 'delete 1']);
  assert.equal(m.shown.join(''), 'ace');
  assert.equal(s.totalCount(), 3);
});

test('换序、替换、清空都整体重载；内容没变不通知', () => {
  const s = make('abc'), m = mirror(s);
  s.replace([...'abc']);
  assert.deepEqual(m.events, []);
  s.replace([...'cba']);
  s.replace([...'xba']);
  s.replace([]);
  s.replace([]);
  s.replace([...'q']);
  assert.deepEqual(m.events, ['reload', 'reload', 'reload', 'reload']);
  assert.equal(m.shown.join(''), 'q');
});

test('随机改动后界面始终与数据一致', () => {
  let seed = 7;
  const rnd = (n) => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed % n; };
  const s = make('abcdefgh'), m = mirror(s);
  for (let i = 0; i < 400; i++) {
    let next = s.all().slice();
    const kind = rnd(4);
    if (kind === 0) next = next.filter(() => rnd(4) > 0);
    else if (kind === 1) next.push(...Array.from({ length: rnd(4) }, (_, k) => `n${i}-${k}`));
    else if (kind === 2) next.reverse();
    else if (next.length > 0) next.splice(rnd(next.length), 1, `r${i}`);
    s.replace(next);
    assert.deepEqual(m.shown, next, `第 ${i} 步`);
  }
});

test('同一个数据源里的重复监听只登记一次，注销后不再通知', () => {
  const s = make('a'); const calls = [];
  const listener = { onDataReloaded() { calls.push(1); }, onDataAdd() { calls.push(1); }, onDataDelete() { calls.push(1); } };
  s.registerDataChangeListener(listener); s.registerDataChangeListener(listener);
  s.replace([...'ab']);
  assert.equal(calls.length, 1);
  s.unregisterDataChangeListener(listener);
  s.replace([...'abc']);
  assert.equal(calls.length, 1);
});

test('内容变化时原位更新同一格，不触发任何重建通知', () => {
  const s = new CellSource((x) => x.id); const { events } = mirror(s);
  s.update([{ id: 'a', n: 1 }, { id: 'b', n: 1 }]);
  const first = s.getData(0);
  s.update([{ id: 'a', n: 2 }, { id: 'b', n: 1 }]);
  assert.deepEqual(events, ['reload']);
  assert.equal(s.getData(0), first);
  assert.equal(first.value.n, 2);
});

test('换序后沿用原来的格子；重复的键只保留第一个', () => {
  const s = new CellSource((x) => x.id); const { events, shown } = mirror(s);
  const one = (id, n = 1) => ({ id, n });
  s.update([one('a'), one('b'), one('a', 9)]);
  assert.deepEqual(s.all().map((c) => [c.key, c.value.n]), [['a', 1], ['b', 1]]);
  const a = s.getData(0);
  s.update([one('b'), one('a', 3), one('c')]);
  assert.equal(s.getData(1), a);
  assert.equal(a.value.n, 3);
  s.update([one('b'), one('c')]);
  assert.deepEqual(events, ['reload', 'reload', 'delete 1']);
  assert.deepEqual(shown.map((c) => c.key), ['b', 'c']);
});

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

test('面板：离场结束前的新请求排队，结束后再打开', async () => {
  const s = new SheetHost();
  s.show('a');
  s.show('b');
  assert.deepEqual([s.open, s.kind], [true, 'b'], '已打开时直接换内容');
  s.hide();
  s.show('c');
  assert.equal(s.open, false, '离场动画没结束不能拉起');
  s.closed();
  await wait(40);
  assert.deepEqual([s.open, s.kind], [true, 'c']);
});

test('面板：用户下拉关闭后可以再次打开', () => {
  const s = new SheetHost();
  s.show('a');
  s.closed();
  assert.equal(s.open, false);
  s.show('a');
  assert.equal(s.open, true);
});

test('面板：没有离场回调时超时复位，不会卡住', async () => {
  const s = new SheetHost();
  s.show('a'); s.hide(); s.show('b');
  await wait(800);
  assert.deepEqual([s.open, s.kind], [true, 'b']);
});

test('面板：上锁时收起，并丢弃排队的请求', async () => {
  const { appUi } = await load('common/AppUi');
  const s = new SheetHost();
  s.show('a'); s.hide(); s.show('b');
  appUi.locked = true;
  s.onLock();
  s.closed();
  await wait(40);
  assert.equal(s.open, false);
  appUi.locked = false;
});

test('搜索高亮：忽略大小写、合并重叠、保留原文', () => {
  const join = (p) => p.map((x) => x.hit ? `[${x.text}]` : x.text).join('');
  assert.equal(join(splitHits('Hello World', ['world', 'LO'])), 'Hel[lo] [World]');
  assert.equal(join(splitHits('aaaa', ['aa'])), '[aaaa]');
  assert.equal(join(splitHits('abcd', ['abc', 'bcd'])), '[abcd]');
  assert.equal(join(splitHits('视频 猫咪', ['猫'])), '视频 [猫]咪');
  assert.equal(join(splitHits('a.b', ['.'])), 'a[.]b', '关键词不当作正则');
  assert.deepEqual(splitHits('', ['a']), []);
  assert.equal(join(splitHits('abc', [''])), 'abc');
  assert.equal(splitHits('İstanbul', ['stan']).map((x) => x.text).join(''), 'İstanbul', '大小写长度不同也不丢字');
});

test('筛选标签：默认没有标签，逐个移除后回到默认', () => {
  assert.deepEqual(filterTags(defaultFilters()), []);
  const f = { ...defaultFilters(), author: 'abc', order: 'newest', minDuration: 30, seenFilter: 'ALL',
    onlyUndownloaded: true, onlyFollowed: true, showHidden: true };
  let tags = filterTags(f);
  assert.deepEqual(tags.map((t) => t.label), ['@abc', '最新发布', '≥ 30 秒', '全部显示', '仅未下载', '仅关注', '包含已隐藏']);
  let guard = 0;
  while (tags.length > 0 && guard++ < 20) {
    const before = tags.length;
    tags = filterTags(tags[0].reset);
    assert.equal(tags.length, before - 1, '每次只移除一项');
  }
  assert.equal(tags.length, 0);
  assert.equal(f.author, 'abc', '不修改传入的筛选');
});
