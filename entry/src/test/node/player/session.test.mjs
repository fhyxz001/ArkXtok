import assert from 'node:assert/strict';
import { afterEach, beforeEach, test } from 'node:test';
import { load } from '../loader.mjs';
import { cast, pip, settings, until, wait, world } from './fakes.mjs';

const { PlayerSession } = await load('components/player/PlayerSession');
const { enginePool } = await load('components/player/VideoEngine');
const { PlayQueue } = await load('service/PlayQueue');
const { newVideo, VideoOrigin } = await load('model/Video');
const { AppError, ErrorKind } = await load('common/AppError');
const { notices } = await load('common/Notices');

const opened = [];
/** 用例中途失败也要收尾，否则会话里的定时器会让进程一直不退出 */
afterEach(() => { for (const session of opened.splice(0)) { session.dispose(); } });

beforeEach(async () => {
  enginePool.drain();
  await wait(10);
  world.reset();
  notices.current = null;
});

/** 代替 Swiper 与 VideoPage：只为当前条和前后各一条创建页面与画面 */
function open(count, options = {}) {
  const videos = Array.from({ length: count }, (_, i) => newVideo(`v${i}`, `https://x.invalid/v${i}`, VideoOrigin.ONLINE));
  const queue = options.shuffled ? PlayQueue.ofShuffled('测试', videos) : PlayQueue.ofVideos('测试', videos, options.start ?? 0);
  const session = new PlayerSession('test', queue, options.startMs ?? -1, options.playing ?? true);
  opened.push(session);
  const pages = new Map();
  const rig = {
    session, queue,
    layout() {
      for (const [key, slot] of pages) {
        const at = queue.items.findIndex((item) => item.key === key);
        if (at < 0 || Math.abs(at - queue.index) > 1) { slot.clearSurface(`s-${key}`); session.forget(slot); pages.delete(key); }
      }
      for (let i = Math.max(0, queue.index - 1); i <= Math.min(queue.items.length - 1, queue.index + 1); i++) {
        const item = queue.items[i];
        if (!pages.has(item.key)) { const slot = session.slotFor(item); pages.set(item.key, slot); slot.setSurface(`s-${item.key}`); session.plan(); }
      }
    },
    go(index) { session.moveTo(index); rig.layout(); },
    remove(keys) { session.remove(keys); session.syncItems(); rig.layout(); },
    playingIds: () => world.playing().map((p) => p.source?.id),
    player: (id) => world.players.find((p) => p.source?.id === id)
  };
  session.navigate = (index) => rig.go(index);
  rig.layout();
  session.setActive(options.active ?? true);
  return rig;
}

const playing = (rig, id) => () => rig.playingIds().join() === id && rig.session.current.engine?.framed === true;

test('只有当前条播放，首帧之后才准备前后条', async () => {
  const rig = open(5, { start: 2 });
  await until(playing(rig, 'v2'));
  await until(() => rig.player('v3')?.state === 'prepared' && rig.player('v1')?.state === 'prepared');
  assert.deepEqual(rig.playingIds(), ['v2']);
  assert.equal(world.alive().length, 3);
  assert.deepEqual(world.prefetched.at(-1), ['v4'], '紧邻的下一条由播放器准备，不重复预取');
  assert.deepEqual(world.illegal, []);
  rig.session.dispose();
});

test('滑到已准备好的下一条立即播放，并复用播放器', async () => {
  const rig = open(8);
  await until(() => rig.player('v1')?.state === 'prepared');
  for (let i = 1; i < 7; i++) {
    rig.go(i);
    await until(playing(rig, `v${i}`));
    await until(() => rig.player(`v${i + 1}`)?.state === 'prepared');
  }
  assert.ok(world.players.length <= 5, `来回复用，不应每条都新建（实际 ${world.players.length}）`);
  assert.deepEqual(world.illegal, []);
  rig.session.dispose();
});

test('飞快连滑之后只剩最后一条在播，来源没有泄漏', async () => {
  const rig = open(30);
  for (let i = 1; i < 30; i++) {
    rig.go(i);
    await wait(i % 4 === 0 ? 12 : 1);
  }
  await until(playing(rig, 'v29'));
  await until(() => rig.player('v28')?.state === 'prepared');
  await wait(40);
  assert.deepEqual(rig.playingIds(), ['v29']);
  assert.deepEqual(world.openSources().map((s) => s.id).sort(), ['v28', 'v29']);
  assert.deepEqual(world.illegal, []);
  rig.session.dispose();
  await until(() => world.openSources().length === 0 && world.alive().length === 0);
});

test('准备好就有首帧（API 17）：划到下一条时照样安排后续预取', async () => {
  world.frameOnPrepare = true;
  const rig = open(8);
  await until(() => rig.player('v1')?.state === 'prepared' && rig.session.slotFor(rig.queue.items[1]).engine?.framed);
  assert.deepEqual(rig.playingIds(), ['v0']);
  world.prefetched.length = 0;
  world.ready.length = 0;
  rig.go(1);
  await until(playing(rig, 'v1'));
  await until(() => rig.player('v2')?.state === 'prepared');
  assert.ok(world.prefetched.some((ids) => ids.join() === 'v3,v4,v5'), JSON.stringify(world.prefetched));
  assert.ok(world.ready.includes('v1'));
  rig.session.dispose();
});

test('断网或省流时，手机里已有的视频仍然提前准备', async () => {
  world.preload = false;
  world.localCopies.push('v1');
  const rig = open(4);
  await until(playing(rig, 'v0'));
  await until(() => rig.player('v1')?.state === 'prepared');
  rig.go(1);
  await until(playing(rig, 'v1'));
  await wait(60);
  assert.equal(rig.player('v2'), undefined, '需要联网的不提前准备');
  rig.session.dispose();
});

test('播放器接口直接抛错时换一个播放器，不会卡住', async () => {
  world.preload = false;
  const rig = open(4);
  await until(playing(rig, 'v0'));
  world.throwOnReset = true;
  rig.go(1);
  await until(playing(rig, 'v1'));
  rig.go(2);
  await until(playing(rig, 'v2'));
  assert.equal(world.throwOnReset, false, '确实走到了抛错的分支');
  // 上一条的播放器按设计保留，方便往回划；抛错的那个已经丢弃。
  await until(() => world.openSources().map((s) => s.id).join() === 'v1,v2');
  assert.equal(world.players.filter((p) => p.state === 'released').length, 1);
  rig.session.dispose();
  enginePool.drain();
  await until(() => world.alive().length === 0);
});

test('省流时不提前准备，只交给预取服务', async () => {
  world.preload = false;
  const rig = open(6);
  await until(playing(rig, 'v0'));
  await wait(40);
  assert.equal(world.alive().length, 1);
  assert.deepEqual(world.prefetched.at(-1), ['v1', 'v2', 'v3', 'v4']);
  rig.session.dispose();
});

test('取地址很慢时划走，迟到的结果不会抢着播放', async () => {
  world.behavior.v0 = { slowResolve: 80 };
  const rig = open(4);
  await wait(10);
  rig.go(1);
  await until(playing(rig, 'v1'));
  rig.go(2);
  await until(playing(rig, 'v2'));
  assert.equal(world.tokens.v0.canceled, true, '划走后取消请求，不再占用流量');
  assert.equal(world.tokens.v2.canceled, false);
  await wait(120);
  assert.deepEqual(rig.playingIds(), ['v2']);
  assert.equal(world.openSources().some((s) => s.id === 'v0'), false);
  rig.session.dispose();
});

test('失败时自动换来源，保留进度', async () => {
  world.behavior.v0 = { fail: 5411002 };
  world.fallbacks.v0 = ['relay'];
  const rig = open(2);
  await until(playing(rig, 'v0'));
  assert.equal(rig.player('v0').source.kind, 'relay');
  assert.equal(rig.session.current.failure, '');
  assert.match(notices.current.message, /切换/);
  rig.session.dispose();
});

test('网络抖动自动重试一次，仍失败才停在错误面板', { timeout: 15000 }, async () => {
  world.behavior.v0 = { fail: 5411002 };
  const rig = open(2);
  await until(() => rig.session.current.failureNote.includes('重试'));
  assert.match(rig.session.current.failure, /网络/);
  await until(() => rig.session.current.failure.length > 0 && rig.session.current.failureNote === '', 6000);
  assert.equal(world.sources.filter((s) => s.id === 'v0').length, 2);
  world.behavior.v0 = {};
  rig.session.togglePlay();
  await until(playing(rig, 'v0'));
  rig.session.dispose();
});

test('失效视频标记后跳到下一条', { timeout: 10000 }, async () => {
  world.behavior.v0 = { resolveError: new AppError(ErrorKind.MISSING, '视频已下架', false, 404) };
  const rig = open(3);
  await until(() => rig.session.current.failure === '视频已下架');
  assert.deepEqual(world.missing, ['v0']);
  await until(playing(rig, 'v1'), 5000);
  assert.equal(rig.queue.index, 1);
  rig.session.dispose();
});

test('预加载失败不打扰当前条，轮到它时重新尝试', async () => {
  world.behavior.v1 = { fail: 5400106 };
  const rig = open(3);
  await until(() => rig.session.slotFor(rig.queue.items[1]).failure.length > 0);
  assert.equal(rig.session.current.failure, '');
  world.behavior.v1 = {};
  rig.go(1);
  await until(playing(rig, 'v1'));
  rig.session.dispose();
});

test('前后台：离开暂停并释放前后条，回来继续', async () => {
  const rig = open(3, { start: 1 });
  await until(() => rig.player('v2')?.state === 'prepared' && rig.player('v0')?.state === 'prepared');
  rig.session.setActive(false);
  await until(() => world.playing().length === 0);
  assert.equal(rig.session.current.wanted, true);
  await until(() => world.openSources().length === 1);
  rig.session.setActive(true);
  await until(playing(rig, 'v1'));
  assert.deepEqual(world.illegal, []);
  rig.session.dispose();
});

test('页面长时间不可见时交还播放器，回来从原位置接着播', async () => {
  const rig = open(3);
  await until(playing(rig, 'v0'));
  rig.player('v0').tick(7000);
  rig.session.setActive(false);
  rig.session.park();
  await until(() => world.openSources().length === 0);
  assert.equal(rig.session.current.engine, null);
  rig.session.setActive(true);
  await until(playing(rig, 'v0'));
  assert.deepEqual(rig.player('v0').calls, [7000]);
  rig.session.togglePlay();
  await until(() => world.playing().length === 0);
  rig.session.setActive(false);
  rig.session.park();
  rig.session.setActive(true);
  await until(() => rig.player('v0')?.state === 'prepared');
  await wait(30);
  assert.equal(world.playing().length, 0, '原来是暂停的，回来仍然暂停');
  assert.deepEqual(world.illegal, []);
  rig.session.dispose();
});

test('页面仍在显示时不会被停放', async () => {
  const rig = open(2);
  await until(playing(rig, 'v0'));
  rig.session.park();
  await wait(20);
  assert.deepEqual(rig.playingIds(), ['v0']);
  rig.session.dispose();
});

test('系统先于应用暂停时，回到前台仍会继续播放', async () => {
  const rig = open(2);
  await until(playing(rig, 'v0'));
  rig.player('v0').to('paused', 2);
  assert.equal(rig.session.current.wanted, false);
  rig.session.setActive(false);
  rig.session.setActive(true);
  await until(playing(rig, 'v0'));
  rig.session.dispose();
});

test('来电打断后恢复；用户主动暂停则不自动恢复', async () => {
  const rig = open(2);
  await until(playing(rig, 'v0'));
  rig.player('v0').emit('audioInterrupt', { hintType: 2 });
  await until(() => world.playing().length === 0);
  rig.player('v0').emit('audioInterrupt', { hintType: 1 });
  await until(playing(rig, 'v0'));
  rig.session.togglePlay();
  await until(() => world.playing().length === 0);
  rig.player('v0').emit('audioInterrupt', { hintType: 1 });
  await wait(30);
  assert.equal(world.playing().length, 0);
  rig.session.dispose();
});

test('单个循环、顺序播放与列表末尾', async () => {
  const rig = open(3, { start: 1 });
  await until(playing(rig, 'v1'));
  rig.player('v1').finish();
  await wait(20);
  assert.equal(rig.queue.index, 1, '单个循环留在原地');
  settings.player.mode = 'ORDERED';
  rig.session.applyPrefs();
  rig.player('v1').finish();
  await until(playing(rig, 'v2'));
  rig.player('v2').finish();
  await wait(30);
  assert.equal(rig.session.current.finished, true);
  rig.session.togglePlay();
  await until(playing(rig, 'v2'));
  assert.equal(rig.session.current.finished, false);
  rig.session.dispose();
});

test('画中画里播完后循环当前条，不换片', async () => {
  settings.player.mode = 'LIST';
  const rig = open(3);
  await until(playing(rig, 'v0'));
  pip.active = true;
  rig.player('v0').finish();
  await until(playing(rig, 'v0'));
  assert.equal(rig.queue.index, 0);
  rig.session.dispose();
});

test('投屏时本机停下，播放与进度指令发给电视；结束后本机恢复', async () => {
  const rig = open(2);
  const sent = [];
  Object.assign(cast, { playing: true, pause() { sent.push('pause'); }, seek(ms) { sent.push(ms); } });
  await until(playing(rig, 'v0'));
  cast.active = true;
  rig.session.current.apply();
  await until(() => world.playing().length === 0);
  rig.session.togglePlay();
  rig.session.jump(9000);
  assert.deepEqual(sent, ['pause', 9000]);
  assert.equal(rig.session.current.wanted, true, '不改变本机原来的播放意愿');
  cast.active = false;
  rig.session.current.apply();
  await until(playing(rig, 'v0'));
  rig.session.dispose();
});

test('电视播完按播放方式处理：单个循环重播，列表模式换下一条，手机在后台也一样', async () => {
  const rig = open(3);
  const sent = [];
  Object.assign(cast, { play() { sent.push('play'); }, seek(ms) { sent.push(ms); } });
  await until(playing(rig, 'v0'));
  cast.active = true;
  rig.session.current.apply();
  rig.session.advance(rig.session.current);
  assert.deepEqual(sent, [0, 'play']);
  assert.equal(rig.queue.index, 0);
  settings.player.mode = 'LIST';
  rig.session.setActive(false);
  rig.session.navigate = () => {};
  rig.session.advance(rig.session.current);
  assert.equal(rig.queue.index, 1, '后台没有翻页动画也要切换');
  await wait(60);
  assert.equal(world.playing().length, 0, '投屏期间手机不出声');
  rig.session.dispose();
});

test('列表循环从末尾回到开头；只有一条时原地重播', async () => {
  settings.player.mode = 'LIST';
  const rig = open(3, { start: 2 });
  await until(playing(rig, 'v2'));
  rig.player('v2').finish();
  await until(playing(rig, 'v0'));
  rig.session.dispose();
  const single = open(1);
  await until(playing(single, 'v0'));
  single.player('v0').finish();
  await until(playing(single, 'v0'));
  single.session.dispose();
});

test('续播位置、指定起点与暂停状态', async () => {
  world.resume.v0 = 12000;
  const rig = open(2);
  await until(playing(rig, 'v0'));
  assert.deepEqual(rig.player('v0').calls, [12000]);
  assert.match(rig.session.current.hint, /已续播至 00:12/);
  assert.equal(rig.session.current.canRestart, true);
  rig.session.current.restart();
  await until(() => rig.player('v0').calls.at(-1) === 0);
  rig.session.dispose();
  const marked = open(2, { startMs: 5000, playing: false });
  await until(() => marked.player('v0')?.state === 'prepared' && marked.player('v0').calls.length > 0);
  await wait(20);
  assert.deepEqual(marked.player('v0').calls, [5000]);
  assert.equal(world.playing().length, 0);
  marked.session.dispose();
});

test('长按倍速只影响当前条，锁定后松手仍保持，换片复位', async () => {
  const rig = open(3);
  await until(() => rig.player('v1')?.state === 'prepared');
  rig.session.beginBoost();
  assert.equal(rig.player('v0').speed, 4);
  assert.notEqual(rig.player('v1').speed, 4);
  rig.session.lockBoost();
  rig.session.releaseBoost();
  assert.equal(rig.player('v0').speed, 4);
  rig.session.endBoost();
  assert.equal(rig.player('v0').speed, 1);
  rig.session.beginBoost();
  rig.go(1);
  await until(playing(rig, 'v1'));
  assert.equal(rig.session.boosting, false);
  assert.notEqual(rig.player('v1').speed, 4);
  rig.session.dispose();
});

test('拖动进度：松手跳到目标，旧的时间上报不会让滑块弹回', async () => {
  const rig = open(1);
  await until(playing(rig, 'v0'));
  const player = rig.player('v0');
  player.tick(3000);
  assert.equal(rig.session.beginScrub(0), true);
  rig.session.current.scrubber.drag(150, 300);
  player.tick(3100);
  assert.equal(rig.session.current.scrubber.state.targetMs, 18000);
  rig.session.endScrub();
  assert.equal(rig.session.scrubbing, false);
  player.tick(3200);
  assert.equal(rig.session.current.scrubber.state.positionMs, 18000);
  await until(() => player.calls.includes(18000));
  await wait(15);
  player.tick(18100);
  assert.equal(rig.session.current.scrubber.state.positionMs, 18100);
  rig.session.dispose();
});

test('移除当前条后停在接替它的那一条；全部移除后释放', async () => {
  const rig = open(3, { start: 1 });
  await until(playing(rig, 'v1'));
  rig.remove([rig.queue.items[1].key]);
  await until(playing(rig, 'v2'));
  assert.equal(rig.queue.items.length, 2);
  rig.remove(rig.queue.items.map((item) => item.key));
  assert.equal(rig.session.current, null);
  await until(() => world.openSources().length === 0);
  rig.session.dispose();
});

test('快速划走计入不感兴趣信号，认真看过的会上报进度', async () => {
  const rig = open(3);
  await until(playing(rig, 'v0'));
  rig.player('v0').tick(200);
  await wait(20);
  rig.go(1);
  assert.deepEqual(world.skipped, ['v0']);
  await until(playing(rig, 'v1'));
  rig.player('v1').tick(9000);
  await wait(20);
  rig.go(2);
  assert.deepEqual(world.skipped, ['v0']);
  const last = world.reports.filter((r) => r.id === 'v1').at(-1);
  assert.equal(last.position, 9000);
  assert.equal(last.duration, 30000);
  rig.session.dispose();
});

test('播放器数量达到系统上限时只影响预加载', async () => {
  world.limit = 1;
  const rig = open(3);
  await until(playing(rig, 'v0'));
  await wait(60);
  assert.equal(rig.session.current.failure, '');
  assert.deepEqual(rig.playingIds(), ['v0']);
  rig.session.dispose();
});

test('返回键逐层退出', () => {
  const rig = open(1, { active: false });
  rig.session.locked = true;
  rig.session.clean = true;
  rig.session.zoom = { zoom: 2, offsetX: 10, offsetY: 0 };
  assert.equal(rig.session.stepBack(), true);
  assert.equal(rig.session.locked, false);
  assert.equal(rig.session.stepBack(), true);
  assert.equal(rig.session.clean, false);
  assert.equal(rig.session.stepBack(), true);
  assert.equal(rig.session.zoom.zoom, 1);
  assert.equal(rig.session.stepBack(), false);
  rig.session.dispose();
});
