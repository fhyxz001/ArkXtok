import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { load } from './loader.mjs';
import { castTest } from './kits/@kit.AVSessionKit.mjs';

const root = mkdtempSync(join(tmpdir(), 'arkxtok-cast-')).replaceAll('\\', '/');
globalThis.NavPathStack = class { clear() {} pushPathByName() {} pop() {} size() { return 0; } };
(await load('common/AppContext')).initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const { cast } = await load('service/Cast');
const target = { play() {}, pause() {}, next() {}, previous() {}, seek() {} };

test('快速开关投屏面板：会话只创建一次，关闭后不残留', async () => {
  const first = cast.attach(target);
  const closed = cast.detach();
  const again = cast.attach(target);
  await Promise.all([first, closed, again]);
  assert.deepEqual([castTest.created, castTest.alive], [1, 1]);
  await cast.detach();
  assert.equal(castTest.alive, 0);
  const pending = cast.attach(target);
  await cast.detach();
  await pending;
  assert.equal(castTest.alive, 0, '创建期间关闭面板，会话随即销毁');
});
