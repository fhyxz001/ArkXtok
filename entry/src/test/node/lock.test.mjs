import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { load } from './loader.mjs';
import { authTest } from './kits/@kit.UserAuthenticationKit.mjs';

const root = mkdtempSync(join(tmpdir(), 'arkxtok-lock-')).replaceAll('\\', '/');
(await load('common/AppContext')).initAppContext({ filesDir: `${root}/files`, cacheDir: `${root}/cache` });
const { appLock } = await load('service/AppLock');
const { settings } = await load('service/Settings');
const { appUi } = await load('common/AppUi');
settings.load();

test('开启、锁定与解锁都要通过系统验证', async () => {
  authTest.result = 12500003;
  assert.equal(await appLock.setEnabled(true), false);
  assert.equal(settings.appLock, false);
  authTest.result = 12500000;
  assert.equal(await appLock.setEnabled(true), true);
  appLock.start();
  assert.equal(appUi.locked, true);
  authTest.result = 12500009;
  await appLock.unlock();
  assert.deepEqual([appUi.locked, appLock.error], [true, '尝试次数过多，请稍后再试']);
  authTest.result = 12500000;
  await appLock.unlock();
  assert.equal(appUi.locked, false);
});

test('系统验证偶发出错时保持锁定；只有移除锁屏密码后才自动关闭', async () => {
  appLock.start();
  for (const code of [12500002, 201, 12500013]) {
    authTest.status = code;
    await appLock.unlock();
    assert.deepEqual([appUi.locked, settings.appLock, appLock.error], [true, true, '无法打开系统验证，请重试']);
  }
  authTest.status = 12500010;
  await appLock.unlock();
  assert.deepEqual([appUi.locked, settings.appLock], [false, false]);
  await assert.rejects(appLock.setEnabled(true), /锁屏密码/);
});
