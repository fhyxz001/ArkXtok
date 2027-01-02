/**
 * 会话测试用的假环境：假 AVPlayer、假服务。
 * AVPlayer 严格按官方状态机拒绝非法调用，并统计同时发声的实例。
 */
import { registerHooks } from 'node:module';

globalThis.XComponentController ??= class {};

export const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
export async function until(check, limit = 5000) {
  const end = Date.now() + limit;
  while (!check() && Date.now() < end) { await wait(4); }
  if (!check()) { throw new Error(`等待超时：${check}`); }
}

export const world = {
  players: [], sources: [], illegal: [], notices: [], reports: [], skipped: [], missing: [], prefetched: [],
  /** id → 行为：{ fail: 错误码, frames: false, resolveError, slowResolve } */
  behavior: {}, fallbacks: {}, preload: true, resume: {}, limit: Infinity, frameOnPrepare: false, throwOnReset: false, ready: [], localCopies: [], tokens: {},
  reset() {
    for (const name of ['players', 'sources', 'illegal', 'notices', 'reports', 'skipped', 'missing', 'prefetched']) { this[name].length = 0; }
    this.behavior = {}; this.fallbacks = {}; this.preload = true; this.resume = {}; this.limit = Infinity; this.frameOnPrepare = false; this.throwOnReset = false; this.localCopies.length = 0; this.tokens = {}; this.ready.length = 0;
    Object.assign(settings.player, { muted: false, mode: 'ONE', playbackRate: 1, holdSpeed: 2 });
    settings.incognito = false; cast.active = false; pip.active = false;
  },
  alive() { return this.players.filter((p) => p.state !== 'released'); },
  playing() { return this.players.filter((p) => p.state === 'playing'); },
  openSources() { return this.sources.filter((s) => !s.released); }
};

class FakeAVPlayer {
  state = 'idle'; surfaceId = ''; duration = -1; handlers = {}; epoch = 0; source = null; looping = false; calls = [];
  on(type, handler) { this.handlers[type] = handler; }
  off(type) { delete this.handlers[type]; }
  emit(type, ...args) { this.handlers[type]?.(...args); }
  set loop(value) { this.looping = value; }
  get loop() { return this.looping; }
  need(name, ...states) {
    if (!states.includes(this.state)) { world.illegal.push(`${name}@${this.state}`); throw Object.assign(new Error('not permitted'), { code: 5400102 }); }
  }
  to(state, reason = 1) { this.state = state; this.emit('stateChange', state, reason); }
  async after(ms) { const epoch = this.epoch; await wait(ms); if (epoch !== this.epoch) { throw new Error('reset'); } }
  async openSource(source) { this.need('open', 'idle'); this.source = source; await this.after(1); this.to('initialized'); }
  async setPlaybackStrategy() { this.need('strategy', 'initialized'); }
  async prepare() {
    this.need('prepare', 'initialized', 'stopped');
    await this.after(6);
    const code = world.behavior[this.source.id]?.fail;
    if (code && !(world.behavior[this.source.id].once && this.source.attempt > 1)) {
      this.to('error'); this.emit('error', { code }); throw new Error('io');
    }
    this.duration = 30000;
    this.emit('durationUpdate', 30000);
    this.emit('videoSizeChange', 1080, 1920);
    this.to('prepared');
    if (world.frameOnPrepare) { this.emit('startRenderFrame'); }
  }
  async play() {
    this.need('play', 'prepared', 'paused', 'completed');
    await this.after(3);
    this.to('playing');
    setTimeout(() => this.state === 'playing' && this.emit('startRenderFrame'), 3);
  }
  async pause() { this.need('pause', 'playing'); await this.after(2); this.to('paused'); }
  reset() { if (world.throwOnReset) { world.throwOnReset = false; throw new Error('sync throw'); } return this.doReset(); }
  async doReset() { this.need('reset', 'initialized', 'prepared', 'playing', 'paused', 'completed', 'stopped', 'error'); this.epoch++; await wait(3); this.source = null; this.to('idle'); }
  async release() { this.epoch++; this.state = 'released'; await wait(1); }
  async setMediaMuted(_type, muted) { this.need('muted', 'prepared', 'playing', 'paused', 'completed'); this.muted = muted; }
  setVolume() {}
  setSpeed(speed) { this.need('speed', 'prepared', 'playing', 'paused', 'completed'); this.speed = speed; }
  seek(ms) { this.need('seek', 'prepared', 'playing', 'paused', 'completed'); this.calls.push(ms); const epoch = this.epoch; setTimeout(() => epoch === this.epoch && this.emit('seekDone', ms), 4); }
  /** 测试里推进播放 */
  tick(ms) { this.emit('timeUpdate', ms); }
  finish() { if (this.looping) { this.emit('endOfStream'); this.tick(0); } else { this.to('completed'); } }
}

const values = (names) => Object.fromEntries(names.map(([name, value]) => [name, value]));
export const media = {
  async createAVPlayer() {
    await wait(1);
    if (world.alive().length >= world.limit) { throw new Error('no memory'); }
    const player = new FakeAVPlayer();
    world.players.push(player);
    return player;
  },
  PlaybackSpeed: values([['SPEED_FORWARD_0_75_X', 0], ['SPEED_FORWARD_1_00_X', 1], ['SPEED_FORWARD_1_25_X', 2], ['SPEED_FORWARD_2_00_X', 4], ['SPEED_FORWARD_0_50_X', 5], ['SPEED_FORWARD_1_50_X', 6], ['SPEED_FORWARD_3_00_X', 7]]),
  SeekMode: { SEEK_CLOSEST: 2 }, MediaType: { MEDIA_TYPE_AUD: 0 },
  BufferingInfoType: { BUFFERING_START: 1, BUFFERING_END: 2, BUFFERING_PERCENT: 3, CACHED_DURATION: 4 }
};
export const audio = {
  InterruptHint: { INTERRUPT_HINT_RESUME: 1, INTERRUPT_HINT_PAUSE: 2, INTERRUPT_HINT_STOP: 3 },
  AudioStreamDeviceChangeReason: { REASON_OLD_DEVICE_UNAVAILABLE: 2 }
};
export const AVVolumePanel = () => {};
export const window = { Orientation: { PORTRAIT: 1, AUTO_ROTATION_LANDSCAPE: 7 } };
// Node 的类型剥离会把同时用作命名空间类型的 Kit 导入误删，这里补成全局变量。
Object.assign(globalThis, { media, audio, window });
export const vibrator = { isSupportEffectSync: () => false, startVibration: async () => {} };
export const deviceInfo = { sdkApiVersion: 12 };

// —— 服务 ——

export const PlayableKind = { FILE: 'file', ONLINE: 'online', NAS: 'nas', RELAY: 'relay' };
const attempts = new Map();
class FakeSource {
  released = false;
  constructor(id, kind, fromDownload) {
    Object.assign(this, { id, kind, fromDownload, url: `https://x.invalid/${id}` });
    this.attempt = (attempts.get(id) ?? 0) + 1;
    attempts.set(id, this.attempt);
    world.sources.push(this);
  }
  applyTo(player) { return player.openSource(this); }
  release() { if (this.released) { world.illegal.push(`double release ${this.id}`); } this.released = true; }
}
export { FakeSource as PlayableSource };
export const playback = {
  async resolve(video, options) {
    const plan = world.behavior[video.id] ?? {};
    world.tokens[video.id] = options.token;
    await wait(plan.slowResolve ?? 2);
    if (plan.resolveError) { throw plan.resolveError; }
    return new FakeSource(video.id, options.exclude.includes('online') ? 'relay' : (plan.kind ?? 'online'), plan.kind === 'file');
  },
  async fallback(video, failed) {
    await wait(1);
    const next = (world.fallbacks[video.id] ?? []).find((kind) => !failed.includes(kind));
    if (!next) { return null; }
    world.behavior[video.id] = { ...world.behavior[video.id], fail: 0 };
    return new FakeSource(video.id, next, false);
  },
  hasLocalCopy: (video) => world.localCopies.includes(video.id),
  allowsPreload: () => world.preload,
  prefetch(videos) { world.prefetched.push(videos.map((v) => v.id)); },
  stopPrefetch() {}
};
export const cast = { active: false, playing: false, play() {}, pause() {}, seek() {}, async setVideo() {} };
export const feeds = { videoReady(video) { world.ready.push(video.id); }, videoMissing(video) { world.missing.push(video.id); } };
export const recommender = { skipped(video) { world.skipped.push(video.id); } };
export const settings = { player: { muted: false, mode: 'ONE', playbackRate: 1, holdSpeed: 2 }, incognito: false };
export class WatchClock {
  startedAt = -1; total = 0;
  setPlaying(on, now) { if (on && this.startedAt < 0) { this.startedAt = now; } else if (!on && this.startedAt >= 0) { this.total = this.elapsed(now); this.startedAt = -1; } }
  elapsed(now) { return this.total + (this.startedAt >= 0 ? now - this.startedAt : 0); }
}
export const watchHistory = {
  resumePosition: (video) => world.resume[video.id] ?? 0,
  report(video, position, duration, played) { world.reports.push({ id: video.id, position, duration, played }); }
};

export const pip = { active: false };

const SERVICES = /service\/(Cast|Pip|Feeds|Playback|Recommender|Settings|WatchHistory)$/;
const KITS = new Set(['@kit.MediaKit', '@kit.AudioKit', '@kit.ArkUI', '@kit.SensorServiceKit', '@kit.BasicServicesKit']);
registerHooks({
  resolve(specifier, context, next) {
    return KITS.has(specifier) || SERVICES.test(specifier) ? { url: import.meta.url, shortCircuit: true } : next(specifier, context);
  }
});
