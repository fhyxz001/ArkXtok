import assert from 'node:assert/strict';
import { test } from 'node:test';
import { load } from '../loader.mjs';

const { EngineCore, EnginePhase } = await load('components/player/logic/EngineCore');

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** 机器忙时定时器会变慢，等条件成立而不是等固定时间 */
async function until(check, limit = 4000) {
  const end = Date.now() + limit;
  while (!check() && Date.now() < end) { await wait(4); }
  assert.ok(check(), `等待超时：${check}`);
}

/** 按官方文档的状态机实现的假 AVPlayer：在不允许的状态下调用会被拒绝，并记录违规次数 */
class FakePlayer {
  constructor(core, log, options = {}) {
    this.core = core;
    this.log = log;
    this.current = 'idle';
    this.source = null;
    this.surface = '';
    this.illegal = [];
    this.options = { open: 2, prepare: 12, play: 4, pause: 3, reset: 5, seek: 6, ...options };
    this.generation = 0;
    this.settings = {};
    this.seeks = [];
  }
  state() { return this.current; }
  to(state) {
    this.current = state;
    this.log.push(state);
    this.core().onState(state);
  }
  guard(name, allowed) {
    if (!allowed.includes(this.current)) {
      this.illegal.push(`${name}@${this.current}`);
      return false;
    }
    return true;
  }
  async step(ms, generation) {
    await wait(ms);
    return generation === this.generation;
  }
  async open(source) {
    if (!this.guard('open', ['idle'])) { throw new Error('5400102'); }
    const generation = this.generation;
    this.source = source;
    if (source.broken === 'open') { this.source = null; throw new Error('bad url'); }
    if (await this.step(this.options.open, generation)) { this.to('initialized'); }
  }
  attach(surface) {
    this.guard('attach', ['initialized', 'prepared', 'playing', 'paused', 'completed', 'stopped']);
    this.surface = surface;
  }
  async prepare() {
    if (!this.guard('prepare', ['initialized', 'stopped'])) { throw new Error('5400102'); }
    const generation = this.generation;
    const slow = this.source.slow ?? this.options.prepare;
    if (!await this.step(slow, generation)) { throw new Error('reset while preparing'); }
    if (this.source.broken === 'prepare') {
      this.to('error');
      this.core().onError(5400103);
      throw new Error('io');
    }
    this.to('prepared');
  }
  async play() {
    if (!this.guard('play', ['prepared', 'paused', 'completed'])) { throw new Error('5400102'); }
    const generation = this.generation;
    if (!await this.step(this.options.play, generation)) { throw new Error('reset'); }
    this.to('playing');
    setTimeout(() => generation === this.generation && this.core().onRenderedFirstFrame(), 2);
  }
  async pause() {
    if (!this.guard('pause', ['playing'])) { throw new Error('5400102'); }
    const generation = this.generation;
    if (!await this.step(this.options.pause, generation)) { throw new Error('reset'); }
    this.to('paused');
  }
  seek(ms) {
    if (!this.guard('seek', ['prepared', 'playing', 'paused', 'completed'])) { return; }
    const generation = this.generation;
    this.seeks.push(ms);
    setTimeout(() => generation === this.generation && !this.options.loseSeek && this.core().onPlayerSeekDone(), this.options.seek);
  }
  async reset() {
    if (!this.guard('reset', ['initialized', 'prepared', 'playing', 'paused', 'completed', 'stopped', 'error'])) {
      throw new Error('5400102');
    }
    this.generation++;
    await wait(this.options.reset);
    if (this.options.brokenReset) { throw new Error('dead'); }
    this.source = null;
    this.settings = {};
    this.to('idle');
  }
  async release() {
    this.generation++;
    this.released = true;
    this.source = null;
    await wait(1);
    this.to('released');
  }
  setRate(rate) { if (this.guard('rate', ['prepared', 'playing', 'paused', 'completed'])) { this.settings.rate = rate; } }
  setMuted(muted) { if (this.guard('muted', ['prepared', 'playing', 'paused', 'completed'])) { this.settings.muted = muted; } }
  setLoop(loop) { if (this.guard('loop', ['prepared', 'playing', 'paused', 'completed'])) { this.settings.loop = loop; } }
}

function setup(options) {
  const rig = { players: [], closed: [], phases: [], frames: 0, failures: [], interrupted: 0, seeks: [], log: [] };
  rig.core = new EngineCore({
    async create() {
      await wait(1);
      if (options?.failCreate) { throw new Error('no memory'); }
      const player = new FakePlayer(() => rig.core, rig.log, options);
      rig.players.push(player);
      return player;
    },
    closeSource(source) { rig.closed.push(source.name); },
    onPhase(phase) { rig.phases.push(phase); },
    onFirstFrame() { rig.frames++; },
    onSeekDone(ms) { rig.seeks.push(ms); },
    onFailed(code) { rig.failures.push(code); },
    onInterrupted() { rig.interrupted++; }
  });
  rig.player = () => rig.players[rig.players.length - 1];
  rig.illegal = () => rig.players.flatMap((p) => p.illegal);
  return rig;
}

const source = (name, extra = {}) => ({ name, ...extra });

test('正常起播：画面就绪后依次打开、准备、播放', async () => {
  const rig = setup();
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await wait(20);
  assert.equal(rig.player().current, 'idle', '没有画面时不应提前打开来源');
  rig.core.setSurface('s1');
  await until(() => rig.player()?.current === 'playing' && rig.frames === 1);
  assert.equal(rig.player().surface, 's1');
  assert.equal(rig.frames, 1);
  assert.deepEqual(rig.phases, [EnginePhase.LOADING, EnginePhase.READY, EnginePhase.PLAYING]);
  assert.deepEqual(rig.illegal(), []);
});

test('预加载：准备好但不播放，轮到时立即播放', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.load(source('next'), 0);
  await until(() => rig.player()?.current === 'prepared');
  assert.equal(rig.frames, 0);
  rig.core.setPlaying(true);
  await until(() => rig.player().current === 'playing');
  assert.equal(rig.player().current, 'playing');
});

test('准备过程中换片会打断旧的准备，只播放最后一条', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('slow', { slow: 5000 }), 0);
  await wait(20);
  rig.core.load(source('b'), 0);
  rig.core.load(source('c'), 0);
  rig.core.load(source('d'), 0);
  await until(() => rig.player()?.source?.name === 'd' && rig.player().current === 'playing');
  assert.equal(rig.player().source.name, 'd');
  assert.equal(rig.player().current, 'playing');
  assert.deepEqual(rig.closed.sort(), ['b', 'c', 'slow'], '被替换的来源都要关闭且只关一次');
  assert.deepEqual(rig.illegal(), []);
});

test('来源刚交出、还没初始化时换片', async () => {
  const rig = setup({ open: 15 });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await wait(6);
  rig.core.load(source('b'), 0);
  await until(() => rig.player()?.source?.name === 'b' && rig.player().current === 'playing');
  assert.equal(rig.player().source.name, 'b');
  assert.equal(rig.player().current, 'playing');
  assert.deepEqual(rig.closed, ['a']);
  assert.deepEqual(rig.illegal(), []);
});

test('随机快速操作后状态仍与最后的意图一致', async () => {
  let seed = 7;
  const random = () => { seed = (seed * 48271) % 2147483647; return seed / 2147483647; };
  for (let round = 0; round < 12; round++) {
    const rig = setup({ open: 1 + random() * 6, prepare: random() * 18, play: random() * 6, pause: random() * 6, reset: random() * 8 });
    const opened = [];
    rig.core.setSurface('s1');
    let last = null;
    for (let i = 0; i < 30; i++) {
      const pick = random();
      if (pick < 0.45) { last = source(`v${i}`); opened.push(last.name); rig.core.load(last, random() < 0.3 ? 4000 : 0); }
      else if (pick < 0.55) { last = null; rig.core.unload(); }
      else if (pick < 0.75) { rig.core.setPlaying(random() < 0.5); }
      else if (pick < 0.9) { rig.core.seek(Math.floor(random() * 9000)); }
      else { rig.core.setRate(random() < 0.5 ? 1 : 2); }
      await wait(random() * 9);
    }
    rig.core.setPlaying(true);
    if (last === null) { await wait(200); } else {
      await until(() => rig.player()?.source?.name === last.name && rig.player().current === 'playing');
    }
    if (last === null) {
      assert.equal(rig.player()?.source ?? null, null);
      assert.deepEqual([...rig.closed].sort(), [...opened].sort());
    } else {
      assert.equal(rig.player().source.name, last.name);
      assert.equal(rig.player().current, 'playing', `round ${round}`);
      assert.deepEqual([...rig.closed].sort(), opened.filter((n) => n !== last.name).sort());
    }
    assert.deepEqual(rig.illegal(), [], `round ${round}`);
    rig.core.release();
    await until(() => rig.players.every((p) => p.released) && rig.closed.length === opened.length);
    assert.ok(rig.players.every((p) => p.released));
    assert.deepEqual([...rig.closed].sort(), [...opened].sort(), '释放后所有来源都已关闭');
  }
});

test('续播：先跳到上次位置再播放，期间忽略旧的时间上报', async () => {
  const rig = setup({ seek: 150 });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 42000);
  await until(() => rig.player()?.current === 'prepared');
  assert.equal(rig.core.acceptTime(0), false);
  assert.equal(rig.player().current, 'prepared', '跳转完成前不播放');
  await until(() => rig.player().current === 'playing');
  assert.deepEqual(rig.player().seeks, [42000]);
  assert.equal(rig.player().current, 'playing');
  assert.equal(rig.core.acceptTime(42100), true);
});

test('连续跳转只执行第一个和最后一个', async () => {
  const rig = setup({ seek: 20 });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  for (const ms of [1000, 2000, 3000, 4000]) { rig.core.seek(ms); }
  await until(() => rig.seeks.length > 0);
  assert.deepEqual(rig.player().seeks, [1000, 4000]);
  assert.deepEqual(rig.seeks, [4000]);
});

test('跳转完成事件丢失时不会卡住', { timeout: 8000 }, async () => {
  const rig = setup({ loseSeek: true });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 3000);
  await until(() => rig.player()?.current === 'prepared');
  await until(() => rig.player().current === 'playing');
});

test('播完停住，重播从头开始', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  rig.player().to('completed');
  await wait(30);
  assert.equal(rig.player().current, 'completed', '不应自动重播');
  rig.core.replay();
  await until(() => rig.player().current === 'playing');
  assert.deepEqual(rig.player().seeks, [0]);
  assert.equal(rig.player().current, 'playing');
});

test('系统暂停后不抢着恢复，用户点播放才继续', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  rig.player().to('paused');
  await wait(30);
  assert.equal(rig.player().current, 'paused');
  assert.equal(rig.interrupted, 1);
  rig.core.setPlaying(true);
  await until(() => rig.player().current === 'playing');
});

test('快速暂停再播放，以最后一次为准且不误判为系统暂停', async () => {
  const rig = setup({ pause: 12 });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  rig.core.setPlaying(false);
  await wait(4);
  rig.core.setPlaying(true);
  await until(() => rig.player()?.current === 'playing' && rig.frames === 1);
  assert.equal(rig.interrupted, 0);
});

test('准备失败只报告一次错误，并能换片恢复', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('bad', { broken: 'prepare' }), 0);
  await until(() => rig.failures.length > 0);
  await wait(60);
  assert.deepEqual(rig.failures, [5400103]);
  assert.equal(rig.phases.at(-1), EnginePhase.FAILED);
  rig.core.load(source('good'), 0);
  await until(() => rig.player()?.current === 'playing');
  assert.equal(rig.player().current, 'playing');
  assert.deepEqual(rig.closed, ['bad']);
});

test('地址无法打开时报告错误并关闭来源', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('bad', { broken: 'open' }), 0);
  await until(() => rig.failures.length > 0);
  assert.equal(rig.failures.length, 1);
  assert.deepEqual(rig.closed, ['bad']);
  rig.core.load(source('good'), 0);
  await until(() => rig.player()?.current === 'playing');
  assert.equal(rig.player().current, 'playing');
});

test('播放服务退出后丢弃实例，重新加载时新建', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  rig.core.onError(5400105);
  await wait(20);
  assert.deepEqual(rig.failures, [5400105]);
  assert.deepEqual(rig.closed, ['a']);
  rig.core.load(source('a2'), 1000);
  await until(() => rig.players.length === 2 && rig.player().current === 'playing');
  assert.equal(rig.players.length, 2);
  assert.equal(rig.player().current, 'playing');
});

test('重置失败时换一个新的播放器', async () => {
  const rig = setup({ brokenReset: true });
  rig.core.setSurface('s1');
  rig.core.setPlaying(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'playing');
  rig.core.load(source('b'), 0);
  await until(() => rig.players.length === 2 && rig.player().current === 'playing');
  assert.equal(rig.players.length, 2);
  assert.equal(rig.player().source.name, 'b');
  assert.equal(rig.player().current, 'playing');
});

test('创建失败会报告，不会反复创建', async () => {
  const rig = setup({ failCreate: true });
  rig.core.setSurface('s1');
  rig.core.load(source('a'), 0);
  await until(() => rig.failures.length > 0);
  await wait(40);
  assert.deepEqual(rig.failures, [0]);
});

test('倍速、静音、循环在准备好之后生效，换片后重新应用', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.setRate(2);
  rig.core.setMuted(true);
  rig.core.setLoop(true);
  rig.core.load(source('a'), 0);
  await until(() => rig.player()?.current === 'prepared');
  await wait(20);
  assert.deepEqual(rig.player().settings, { loop: true, muted: true, rate: 2 });
  rig.core.load(source('b'), 0);
  await until(() => rig.player().source?.name === 'b' && rig.player().current === 'prepared');
  await wait(20);
  assert.deepEqual(rig.player().settings, { loop: true, muted: true, rate: 2 });
  assert.deepEqual(rig.illegal(), []);
});

test('释放后再加载会直接关闭来源', async () => {
  const rig = setup();
  rig.core.release();
  rig.core.load(source('late'), 0);
  await wait(10);
  assert.deepEqual(rig.closed, ['late']);
  assert.equal(rig.players.length, 0);
});

test('创建途中释放不会留下播放器', async () => {
  const rig = setup();
  rig.core.setSurface('s1');
  rig.core.load(source('a'), 0);
  rig.core.release();
  await wait(20);
  assert.equal(rig.players.length, 1);
  assert.equal(rig.player().released, true);
  assert.deepEqual(rig.closed, ['a']);
});
