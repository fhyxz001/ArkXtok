import assert from 'node:assert/strict';
import { test } from 'node:test';
import { load } from '../loader.mjs';

const bar = await load('components/player/logic/SeekBarModel');
const gesture = await load('components/player/logic/GestureLogic');
const layout = await load('components/player/logic/PlayerLayout');
const { VideoFit } = await load('model/Prefs');
const { describeFailure } = await load('components/player/logic/PlayFailure');
const { VideoOrigin } = await load('model/Video');

const close = (actual, expected, tolerance = 0.001) =>
  assert.ok(Math.abs(actual - expected) <= tolerance, `${actual} ≠ ${expected}`);

// —— 进度条 ——

test('拖动中忽略播放器上报的位置', () => {
  let s = bar.onProgress(bar.newSeekBar(60000), 10000, 0);
  s = bar.beginDrag(s, 0);
  s = bar.dragTo(s, 100, 300);
  assert.equal(bar.onProgress(s, 11000, 50), s);
  assert.equal(bar.shownMs(s), 30000);
});

test('相对拖动：从当前位置开始，不会跳到手指处', () => {
  let s = bar.onProgress(bar.newSeekBar(100000), 20000, 0);
  s = bar.beginDrag(s, 7);
  assert.equal(bar.shownMs(s), 20000);
  s = bar.dragTo(s, 7, 300);
  assert.equal(bar.shownMs(s), 20000);
  s = bar.dragTo(s, 37, 300);
  close(bar.shownMs(s), 30000);
});

test('顶到端点后往回滑立刻生效', () => {
  let s = bar.beginDrag(bar.onProgress(bar.newSeekBar(100000), 90000, 0), 0);
  s = bar.dragTo(s, 200, 300);
  assert.equal(bar.shownMs(s), 100000);
  s = bar.dragTo(s, 170, 300);
  close(bar.shownMs(s), 90000);
  s = bar.dragTo(s, -900, 300);
  assert.equal(bar.shownMs(s), 0);
  s = bar.dragTo(s, -870, 300);
  close(bar.shownMs(s), 10000);
});

test('松手后停在目标处，直到跳转完成，不会弹回旧位置', () => {
  let s = bar.beginDrag(bar.onProgress(bar.newSeekBar(100000), 10000, 0), 0);
  s = bar.commitDrag(bar.dragTo(s, 150, 300), 1000);
  const target = bar.seekTarget(s);
  close(target, 60000);
  const same = bar.onProgress(s, 10100, 1100);
  assert.equal(same, s, '旧位置不应显示');
  close(bar.shownMs(same), 60000);
  s = bar.onSeekDone(s, target);
  assert.equal(s.phase, bar.SeekPhase.IDLE);
  s = bar.onProgress(s, 60100, 1300);
  assert.equal(bar.shownMs(s), 60100);
});

test('只认最后一次跳转的完成事件', () => {
  let s = bar.jumpTo(bar.newSeekBar(100000), 30000, 0);
  s = bar.jumpTo(s, 70000, 10);
  assert.equal(bar.onSeekDone(s, 30000), s);
  assert.equal(bar.onSeekDone(s, 70000).phase, bar.SeekPhase.IDLE);
});

test('完成事件丢失时超时恢复跟随', () => {
  const s = bar.jumpTo(bar.newSeekBar(100000), 30000, 0);
  assert.equal(bar.onProgress(s, 5000, 1000), s);
  const after = bar.onProgress(s, 5000, bar.SETTLE_TIMEOUT_MS);
  assert.equal(after.phase, bar.SeekPhase.IDLE);
  assert.equal(bar.shownMs(after), 5000);
});

test('落位中再次拖动从目标处继续', () => {
  let s = bar.jumpTo(bar.onProgress(bar.newSeekBar(100000), 10000, 0), 50000, 0);
  s = bar.beginDrag(s, 0);
  assert.equal(bar.shownMs(s), 50000);
});

test('时长未知时不能拖动，也不会算出 NaN', () => {
  const s = bar.newSeekBar(-1);
  assert.equal(bar.canSeek(s), false);
  assert.equal(bar.beginDrag(s, 0), s);
  assert.equal(bar.jumpTo(s, 5000, 0), s);
  assert.equal(bar.shownFraction(bar.onProgress(s, 5000, 0)), 0);
  assert.equal(bar.spokenProgress(s), '时长未知');
  assert.equal(bar.onDuration(s, Number.NaN), s);
});

test('拖到最右端留出一点余量，短视频除外', () => {
  const long = bar.jumpTo(bar.newSeekBar(60000), 60000, 0);
  assert.equal(bar.seekTarget(long), 59700);
  assert.equal(bar.onSeekDone(long, 59700).phase, bar.SeekPhase.IDLE);
  assert.equal(bar.seekTarget(bar.jumpTo(bar.newSeekBar(900), 900, 0)), 900);
});

test('手势被打断时回到真实位置', () => {
  let s = bar.beginDrag(bar.onProgress(bar.newSeekBar(60000), 9000, 0), 0);
  s = bar.cancelDrag(bar.dragTo(s, 200, 300));
  assert.equal(bar.shownMs(s), 9000);
});

test('循环回到开头时不做倒退动画', () => {
  assert.equal(bar.glideMs(59900, 0, bar.SeekPhase.IDLE), 0);
  assert.equal(bar.glideMs(1000, 1100, bar.SeekPhase.IDLE), 120);
  assert.equal(bar.glideMs(1000, 1100, bar.SeekPhase.DRAGGING), 0);
  assert.equal(bar.glideMs(1000, 30000, bar.SeekPhase.IDLE), 0);
});

test('缓冲条不短于播放位置', () => {
  let s = bar.onProgress(bar.newSeekBar(10000), 5000, 0);
  close(bar.bufferedFraction(s), 0.5);
  s = bar.onBuffered(s, 8000);
  close(bar.bufferedFraction(s), 0.8);
  close(bar.bufferedFraction(bar.onBuffered(s, 99999)), 1);
});

test('读屏文案', () => {
  const s = bar.onProgress(bar.newSeekBar(3725000), 65000, 0);
  assert.equal(bar.spokenProgress(s), '1分5秒，共1小时2分5秒');
});

// —— 手势 ——

test('单击需要等待确认，双击立即点赞', () => {
  const taps = new gesture.TapCounter();
  const first = taps.tap(100, 100, 1000);
  assert.ok(first > 0);
  assert.equal(taps.isSingle(first), true);
  assert.equal(taps.tap(110, 105, 1200), 0);
  assert.equal(taps.isSingle(first), false, '成为双击后单击作废');
});

test('连击：点赞后的每一下都继续点赞，不会暂停', () => {
  const taps = new gesture.TapCounter();
  taps.tap(100, 100, 0);
  for (let t = 200; t < 2600; t += 400) {
    assert.equal(taps.tap(100 + t / 10, 120, t), 0);
  }
  const later = taps.tap(100, 100, 4000);
  assert.ok(later > 0);
  assert.equal(taps.isSingle(later), true);
});

test('两次点击太慢或相距太远不算双击', () => {
  const taps = new gesture.TapCounter();
  taps.tap(100, 100, 0);
  assert.ok(taps.tap(100, 100, 400) > 0);
  assert.ok(taps.tap(300, 100, 500) > 0);
  const ticket = taps.tap(20, 20, 2000);
  taps.reset();
  assert.equal(taps.isSingle(ticket), false);
});

test('边缘滑动调亮度音量，中间留给翻页', () => {
  const { levelKind, LevelKind } = gesture;
  assert.equal(levelKind(0.05, false, true, true), LevelKind.BRIGHTNESS);
  assert.equal(levelKind(0.95, false, true, true), LevelKind.VOLUME);
  assert.equal(levelKind(0.5, false, true, true), LevelKind.NONE);
  assert.equal(levelKind(0.3, false, true, true), LevelKind.NONE);
  assert.equal(levelKind(0.05, false, false, true), LevelKind.NONE);
  assert.equal(levelKind(0.3, true, true, true), LevelKind.BRIGHTNESS);
  assert.equal(levelKind(0.7, true, true, true), LevelKind.VOLUME);
});

test('上滑增大，范围不越界', () => {
  close(gesture.levelAt(0.5, -150, 800, 1), 0.75);
  assert.equal(gesture.levelAt(0.5, -9000, 800, 1), 1);
  assert.equal(gesture.levelAt(0.5, 9000, 800, 1), 0);
  assert.equal(gesture.levelAt(0.5, 100, 0, 1), 0.5);
});

test('首页只有下方区域横滑快进，其余切频道', () => {
  assert.equal(gesture.swipeSeeks(0.4, true, true), false);
  assert.equal(gesture.swipeSeeks(0.8, true, true), true);
  assert.equal(gesture.swipeSeeks(0.4, false, true), true);
  assert.equal(gesture.swipeSeeks(0.8, true, false), false);
});

test('横滑快进：长视频一屏最多两分钟', () => {
  assert.equal(gesture.swipeSeekTarget(600000, 3600000, 180, 360, 1), 660000);
  assert.equal(gesture.swipeSeekTarget(10000, 30000, 360, 360, 1), 30000);
  assert.equal(gesture.swipeSeekTarget(10000, 30000, -360, 360, 1), 0);
  assert.equal(gesture.swipeSeekTarget(10000, 0, 100, 360, 1), 10000);
});

test('长按两侧倍速，中间打开菜单，横屏处处倍速', () => {
  assert.equal(gesture.longPressBoosts(0.1, false), true);
  assert.equal(gesture.longPressBoosts(0.9, false), true);
  assert.equal(gesture.longPressBoosts(0.5, false), false);
  assert.equal(gesture.longPressBoosts(0.5, true), true);
  assert.equal(gesture.boostLockProgress(-20), 0);
  assert.equal(gesture.boostLockProgress(gesture.BOOST_LOCK_DISTANCE), 1);
});

test('捏合以两指中心为锚点，边缘不露底', () => {
  const z = gesture.pinchTo(gesture.noZoom(), 2, 90, 200, 90, 200, 360, 800);
  assert.equal(z.zoom, 2);
  // 锚点在屏幕上的位置不变：中心 + 偏移 + 点 * 倍数。
  close(180 + z.offsetX + (90 - 180) * 2, 90);
  close(400 + z.offsetY + (200 - 400) * 2, 200);
  const far = gesture.pinchTo(gesture.noZoom(), 2, 0, 0, 900, 900, 360, 800);
  assert.equal(far.offsetX, 180);
  assert.equal(far.offsetY, 400);
});

test('缩放范围与落位', () => {
  assert.equal(gesture.pinchTo(gesture.noZoom(), 99, 180, 400, 180, 400, 360, 800).zoom, gesture.MAX_ZOOM);
  const small = gesture.pinchTo(gesture.noZoom(), 0.1, 180, 400, 180, 400, 360, 800);
  assert.ok(small.zoom < gesture.PINCH_CLEAN);
  assert.deepEqual(gesture.settleZoom(small), gesture.noZoom());
  const z = { zoom: 2, offsetX: 0, offsetY: 0 };
  assert.equal(gesture.settleZoom(z), z);
  assert.equal(gesture.panTo(z, 999, -999, 360, 800).offsetX, 180);
});

// —— 布局 ——

test('画面比例', () => {
  assert.deepEqual(layout.fitBox(VideoFit.FIT, 360, 800, 1920, 1080), { width: 360, height: 202.5 });
  assert.deepEqual(layout.fitBox(VideoFit.FIT, 800, 360, 1080, 1920), { width: 202.5, height: 360 });
  const crop = layout.fitBox(VideoFit.CROP, 360, 800, 1920, 1080);
  assert.equal(crop.height, 800);
  assert.ok(crop.width > 360);
  assert.deepEqual(layout.fitBox(VideoFit.STRETCH, 360, 800, 1, 1), { width: 360, height: 800 });
  assert.deepEqual(layout.fitBox(VideoFit.WIDE, 360, 800, 1, 1), { width: 360, height: 202.5 });
  assert.deepEqual(layout.fitBox(VideoFit.CLASSIC, 360, 800, 1, 1), { width: 360, height: 270 });
  assert.deepEqual(layout.fitBox(VideoFit.FIT, 360, 800, 0, 0), { width: 360, height: 800 });
});

test('横向视频在竖屏里提示全屏观看', () => {
  assert.equal(layout.showsFullscreenHint(360, 800, 1920, 1080), true);
  assert.equal(layout.showsFullscreenHint(360, 800, 1080, 1080), false);
  assert.equal(layout.showsFullscreenHint(800, 360, 1920, 1080), false);
  assert.equal(layout.showsFullscreenHint(360, 800, 0, 0), false);
});

test('预加载顺序：当前条稳定后先下一条，再上一条', () => {
  const { slotDuty, SlotDuty } = layout;
  assert.equal(slotDuty(3, 3, true, false, false, true), SlotDuty.PLAY);
  assert.equal(slotDuty(4, 3, true, false, false, true), SlotDuty.RELEASE);
  assert.equal(slotDuty(4, 3, true, true, false, true), SlotDuty.PRELOAD);
  assert.equal(slotDuty(2, 3, true, true, false, true), SlotDuty.RELEASE);
  assert.equal(slotDuty(2, 3, true, true, true, true), SlotDuty.PRELOAD);
  assert.equal(slotDuty(5, 3, true, true, true, true), SlotDuty.RELEASE);
  assert.equal(slotDuty(4, 3, true, true, false, false), SlotDuty.RELEASE, '省流时不预加载');
});

test('等待提示：短等待不打扰，久等给出重试', () => {
  const { waitHint, WaitHint, nextWaitCheck } = layout;
  assert.equal(waitHint(false, false, 300), WaitHint.NONE);
  assert.equal(waitHint(false, true, 900), WaitHint.STARTING);
  assert.equal(waitHint(false, true, 9000), WaitHint.STARTING_SLOW);
  assert.equal(waitHint(true, true, 200), WaitHint.NONE);
  assert.equal(waitHint(true, true, 500), WaitHint.BUFFERING);
  assert.equal(waitHint(true, true, 8000), WaitHint.BUFFERING_SLOW);
  assert.equal(waitHint(true, false, 9999), WaitHint.NONE);
  assert.equal(nextWaitCheck(false, false, 0), 500);
  assert.equal(nextWaitCheck(true, true, 350), 7650);
  assert.equal(nextWaitCheck(true, true, 9000), 0);
});

test('频道指示条跟手移动，在中间略微拉长', () => {
  const frames = [{ x: 0, width: 60 }, { x: 60, width: 80 }, { x: 140, width: 60 }];
  assert.deepEqual(layout.indicatorAt(frames, 0, 20), { x: 20, width: 20 });
  const middle = layout.indicatorAt(frames, 0.5, 20);
  close(middle.x + middle.width / 2, 65);
  assert.ok(middle.width > 30);
  close(layout.indicatorAt(frames, 9, 20).x, 160);
  assert.deepEqual(layout.indicatorAt([], 1, 20), { x: 0, width: 0 });
  assert.equal(layout.tabEmphasis(1, 1), 1);
  close(layout.tabEmphasis(1, 1.25), 0.75);
  assert.equal(layout.tabEmphasis(0, 2), 0);
});

// —— 错误说明 ——

test('错误码翻译区分来源，并给出是否失效、是否值得重试', () => {
  const missing = describeFailure(5411007, VideoOrigin.ONLINE);
  assert.equal(missing.missing, true);
  assert.equal(missing.transient, false);
  assert.match(describeFailure(5411007, VideoOrigin.LOCAL).message, /本地/);
  assert.match(describeFailure(5411002, VideoOrigin.NAS_FILE).message, /NAS/);
  assert.equal(describeFailure(5411002, VideoOrigin.ONLINE).transient, true);
  assert.equal(describeFailure(5400103, VideoOrigin.ONLINE).transient, true);
  assert.equal(describeFailure(5400103, VideoOrigin.LOCAL).transient, false);
  assert.equal(describeFailure(5400106, VideoOrigin.ONLINE).transient, false);
  assert.equal(describeFailure(0, VideoOrigin.ONLINE).message, '无法播放此视频');
  assert.match(describeFailure(1234, VideoOrigin.ONLINE).message, /1234/);
});
