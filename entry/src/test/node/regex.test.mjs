import assert from 'node:assert/strict';
import { test } from 'node:test';
import { load } from './loader.mjs';

const { SafeRegex } = await load('plugin/SafeRegex');

function native(pattern, flags, text) {
  const match = new RegExp(pattern, flags).exec(text);
  return match === null ? null : { index: match.index, end: match.index + match[0].length, groups: [...match].map((g) => g ?? '') };
}

test('与 JavaScript 正则结果一致', () => {
  const cases = [
    ['<article\\b', 'i', 'x <ARTICLE class="a"> <articles>'],
    ['poster=["\'](https?://[^"\']+)["\']', 'i', '<video POSTER="http://a.b/c.jpg" poster=\'https://d.e/f\'>'],
    ['<a[^>]+href=["\'](https://s-d\\.invalid/([a-z0-9-]+)/)["\'][^>]*>([^<]{2,200})</a>', 'i', '<a class=x href="https://s-d.invalid/a-b/" rel=1>Title &amp; x</a>'],
    ['(a|ab)(c|bcd)(d*)', '', 'abcd'],
    ['(?:(a)|b)*', '', 'x'],
    ['(?:(a)|b)+', '', 'zab'],
    ['a+?b', '', 'aaab'],
    ['^(\\d{2,4})(?:-(\\d+))?$', '', '1234-5'],
    ['\\bfoo\\b', '', 'afoo foo'],
    ['[\\S\\n]+', '', '  ab\ncd  '],
    ['[^\\s"\'<>]+\\.mp4', 'i', 'src="https://a/b.MP4?x"'],
    ['x{0}y', '', 'y'],
    ['.+', '', '\nab\ncd'],
    ['.+', 's', '\nab\ncd'],
    ['[-a]+', '', 'b-a-'],
    ['中[文字]+', '', '这是中文字。']
  ];
  for (const [pattern, flags, text] of cases) {
    if (pattern === '(?:(a)|b)*') {
      // 可匹配空串的循环体不存在，但整体可以为空。
      assert.deepEqual(SafeRegex.compile(pattern, flags).exec(text), native(pattern, flags, text));
      continue;
    }
    assert.deepEqual(SafeRegex.compile(pattern, flags).exec(text), native(pattern, flags, text), pattern);
  }
});

test('随机表达式与 JavaScript 正则对照', () => {
  let seed = 7;
  const random = (n) => { seed = (seed * 1103515245 + 12345) % 2147483648; return Math.floor(seed / 65536) % n; };
  const pick = (list) => list[random(list.length)];
  const atom = (depth) => {
    const kind = random(depth > 0 ? 8 : 5);
    if (kind < 3) return pick(['a', 'b', 'c']);
    if (kind === 3) return pick(['[ab]', '[^a]', '\\w', '.']);
    if (kind === 4) return pick(['a', '\\d', 'b']);
    return `${pick(['(', '(?:'])}${expr(depth - 1)})`;
  };
  const expr = (depth) => {
    const parts = [];
    for (let i = 0; i <= random(3); i++) {
      parts.push(atom(depth) + pick(['', '', '', '*', '+', '?', '{1,2}', '*?', '+?', '{2}']));
    }
    return random(4) === 0 ? `${parts.join('')}|${atom(depth)}` : parts.join('');
  };
  let compared = 0;
  for (let i = 0; i < 20000; i++) {
    const pattern = pick(['', '^']) + expr(2) + pick(['', '', '$', '\\b']);
    const text = Array.from({ length: random(9) }, () => pick(['a', 'b', 'c', '1', ' '])).join('');
    let compiled;
    try {
      compiled = SafeRegex.compile(pattern);
    } catch (e) {
      assert.match(e.message, /空内容|连续/, pattern);
      continue;
    }
    compared++;
    assert.deepEqual(compiled.exec(text), native(pattern, '', text), `${pattern} ← "${text}"`);
  }
  assert.ok(compared > 10000, `只对照了 ${compared} 条`);
});

test('灾难性回溯的表达式保持线性', () => {
  const text = `${'a'.repeat(20000)}!`;
  for (const pattern of ['(a+)+$', '(a|aa)+$', '(?:a*b?a+)+$', '([a-z]+)*\\d']) {
    const started = performance.now();
    const regex = (() => { try { return SafeRegex.compile(pattern); } catch { return null; } })();
    if (regex !== null) {
      assert.ok(regex.exec(text) === null, pattern);
    }
    assert.ok(performance.now() - started < 4000, `${pattern} 用时 ${performance.now() - started}ms`);
  }
});

test('不支持或写错的语法给出中文原因', () => {
  for (const pattern of ['(?=a)', '(?<n>a)', '\\1', '(a', 'a)', '[a', '*a', 'a**', '(a*)*', 'a{2,1}', 'a{x}', '\\', '[z-a]', '(?:a{1000}){1000}', 'a'.repeat(700)]) {
    assert.throws(() => SafeRegex.compile(pattern), (e) => /[\u4e00-\u9fff]/.test(e.message), pattern);
  }
  assert.throws(() => SafeRegex.compile('a', 'g'));
});

test('findAll 与空匹配', () => {
  const pages = SafeRegex.compile('(?:[?&]|&amp;)page=(\\d+)').findAll('?page=2 &amp;page=13 x page=9', 100);
  assert.deepEqual(pages.map((m) => m.groups[1]), ['2', '13']);
  assert.equal(SafeRegex.compile('a?').findAll('bab', 10).length, 4);
});