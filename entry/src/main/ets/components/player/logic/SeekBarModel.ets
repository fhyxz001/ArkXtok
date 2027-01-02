/**
 * 进度条的状态逻辑。纯函数，不依赖系统 Kit，可以直接用 Node 测试。
 *
 * 三个阶段：
 * - IDLE：跟随播放器上报的位置；
 * - DRAGGING：只听手指，播放器上报的位置一律忽略，否则滑块会来回跳；
 * - SETTLING：已松手、跳转还没完成。滑块停在目标处，直到跳转完成或超时才重新跟随，
 *   这样不会先弹回旧位置再跳过去。
 */

export enum SeekPhase {
  IDLE = 0,
  DRAGGING = 1,
  SETTLING = 2
}

export interface SeekBarState {
  phase: SeekPhase;
  positionMs: number;
  /** 0 表示未知，此时不能拖动 */
  durationMs: number;
  /** 已缓冲到的位置 */
  bufferedMs: number;
  /** 拖动或落位的目标 */
  targetMs: number;
  /** 手指位移换算的基准点 */
  anchorMs: number;
  anchorOffset: number;
  /** 进入 SETTLING 的时间 */
  settleAt: number;
}

/** 跳转完成事件可能丢失，超过这个时间就重新跟随播放器 */
export const SETTLE_TIMEOUT_MS: number = 2500;
/** 播放位置已到目标附近，视为跳转完成 */
const SETTLE_TOLERANCE_MS: number = 700;
/** 拖到最右端时停在结尾前一点，避免立刻跳到下一条 */
const TAIL_GUARD_MS: number = 300;

export function newSeekBar(durationMs: number): SeekBarState {
  return {
    phase: SeekPhase.IDLE,
    positionMs: 0,
    durationMs: validMs(durationMs),
    bufferedMs: 0,
    targetMs: 0,
    anchorMs: 0,
    anchorOffset: 0,
    settleAt: 0
  };
}

function validMs(value: number): number {
  return value > 0 && value < Number.MAX_SAFE_INTEGER ? Math.floor(value) : 0;
}

function copy(s: SeekBarState): SeekBarState {
  return {
    phase: s.phase,
    positionMs: s.positionMs,
    durationMs: s.durationMs,
    bufferedMs: s.bufferedMs,
    targetMs: s.targetMs,
    anchorMs: s.anchorMs,
    anchorOffset: s.anchorOffset,
    settleAt: s.settleAt
  };
}

export function canSeek(s: SeekBarState): boolean {
  return s.durationMs > 0;
}

/** 播放器上报了新的位置 */
export function onProgress(s: SeekBarState, positionMs: number, now: number): SeekBarState {
  const position: number = clampMs(positionMs, s.durationMs);
  if (s.phase === SeekPhase.DRAGGING || (s.phase === SeekPhase.IDLE && position === s.positionMs)) {
    return s;
  }
  const next: SeekBarState = copy(s);
  if (s.phase === SeekPhase.SETTLING) {
    const arrived: boolean = Math.abs(position - s.targetMs) <= SETTLE_TOLERANCE_MS;
    if (!arrived && now - s.settleAt < SETTLE_TIMEOUT_MS) {
      return s;
    }
    next.phase = SeekPhase.IDLE;
  }
  next.positionMs = position;
  return next;
}

export function onDuration(s: SeekBarState, durationMs: number): SeekBarState {
  const duration: number = validMs(durationMs);
  if (duration === 0 || duration === s.durationMs) {
    return s;
  }
  const next: SeekBarState = copy(s);
  next.durationMs = duration;
  next.positionMs = clampMs(s.positionMs, duration);
  next.targetMs = clampMs(s.targetMs, duration);
  return next;
}

export function onBuffered(s: SeekBarState, bufferedMs: number): SeekBarState {
  const buffered: number = clampMs(bufferedMs, s.durationMs);
  if (buffered === s.bufferedMs) {
    return s;
  }
  const next: SeekBarState = copy(s);
  next.bufferedMs = buffered;
  return next;
}

/** offset：手指此刻的横向位移，后续位移以它为起点 */
export function beginDrag(s: SeekBarState, offset: number): SeekBarState {
  if (!canSeek(s)) {
    return s;
  }
  const next: SeekBarState = copy(s);
  // 上一次跳转还没完成就再次拖动时，从目标处继续，而不是从旧位置。
  const from: number = s.phase === SeekPhase.IDLE ? s.positionMs : s.targetMs;
  next.phase = SeekPhase.DRAGGING;
  next.targetMs = from;
  next.anchorMs = from;
  next.anchorOffset = offset;
  return next;
}

/**
 * 相对拖动：滑过整条轨道等于整段时长，手指按在哪里都不会让画面突然跳走。
 * 顶到两端后立刻重设基准，往回滑马上有反应，不用先把滑过头的距离补回来。
 */
export function dragTo(s: SeekBarState, offset: number, trackWidth: number): SeekBarState {
  if (s.phase !== SeekPhase.DRAGGING || !(trackWidth > 0)) {
    return s;
  }
  const raw: number = s.anchorMs + (offset - s.anchorOffset) / trackWidth * s.durationMs;
  const target: number = clampMs(raw, s.durationMs);
  const next: SeekBarState = copy(s);
  next.targetMs = target;
  if (raw < 0 || raw > s.durationMs) {
    next.anchorMs = target;
    next.anchorOffset = offset;
  }
  return next;
}

/** 画面上左右滑动快进：位移按另一种比例换算，直接给出目标位置 */
export function dragToMs(s: SeekBarState, targetMs: number): SeekBarState {
  if (s.phase !== SeekPhase.DRAGGING) {
    return s;
  }
  const next: SeekBarState = copy(s);
  next.targetMs = clampMs(targetMs, s.durationMs);
  return next;
}

/** 松手，进入落位阶段。真正要跳转的位置取 seekTarget() */
export function commitDrag(s: SeekBarState, now: number): SeekBarState {
  if (s.phase !== SeekPhase.DRAGGING) {
    return s;
  }
  return settle(s, s.targetMs, now);
}

/** 手势被系统打断：放弃这次拖动 */
export function cancelDrag(s: SeekBarState): SeekBarState {
  if (s.phase !== SeekPhase.DRAGGING) {
    return s;
  }
  const next: SeekBarState = copy(s);
  next.phase = SeekPhase.IDLE;
  return next;
}

/** 点按轨道、读屏调节、画面左右滑动都走这里 */
export function jumpTo(s: SeekBarState, targetMs: number, now: number): SeekBarState {
  return canSeek(s) ? settle(s, clampMs(targetMs, s.durationMs), now) : s;
}

function settle(s: SeekBarState, targetMs: number, now: number): SeekBarState {
  const next: SeekBarState = copy(s);
  next.phase = SeekPhase.SETTLING;
  next.targetMs = targetMs;
  next.positionMs = targetMs;
  next.settleAt = now;
  return next;
}

/** 播放器报告跳转完成。doneMs 是当时请求的位置，只认最后一次请求 */
export function onSeekDone(s: SeekBarState, doneMs: number): SeekBarState {
  if (s.phase !== SeekPhase.SETTLING || Math.abs(doneMs - seekTarget(s)) > 50) {
    return s;
  }
  const next: SeekBarState = copy(s);
  next.phase = SeekPhase.IDLE;
  next.positionMs = s.targetMs;
  return next;
}

/** 交给播放器的整数毫秒 */
export function seekTarget(s: SeekBarState): number {
  const last: number = s.durationMs > TAIL_GUARD_MS * 4 ? s.durationMs - TAIL_GUARD_MS : s.durationMs;
  return Math.floor(Math.min(s.targetMs, last));
}

/** 当前应显示的位置 */
export function shownMs(s: SeekBarState): number {
  return s.phase === SeekPhase.IDLE ? s.positionMs : s.targetMs;
}

/** 0 ~ 1；时长未知时为 0 */
export function shownFraction(s: SeekBarState): number {
  return fractionOf(shownMs(s), s.durationMs);
}

export function bufferedFraction(s: SeekBarState): number {
  return Math.max(fractionOf(s.bufferedMs, s.durationMs), shownFraction(s));
}

function fractionOf(value: number, total: number): number {
  return total > 0 ? Math.min(1, Math.max(0, value / total)) : 0;
}

function clampMs(value: number, durationMs: number): number {
  if (!(value > 0)) {
    return 0;
  }
  return durationMs > 0 ? Math.min(value, durationMs) : value;
}

/**
 * 细线移动用的补间时长。位置每 100ms 上报一次，直接赋值会一格一格跳；
 * 正常前进时用线性补间接上，循环回到开头、跳转或拖动时不补间。
 */
export function glideMs(previousMs: number, nextMs: number, phase: SeekPhase): number {
  const step: number = nextMs - previousMs;
  return phase === SeekPhase.IDLE && step > 0 && step <= 800 ? 120 : 0;
}

/** 读屏朗读：「1分05秒，共3分20秒」 */
export function spokenProgress(s: SeekBarState): string {
  return s.durationMs > 0 ? `${spokenTime(shownMs(s))}，共${spokenTime(s.durationMs)}` : '时长未知';
}

function spokenTime(ms: number): string {
  const total: number = Math.floor(ms / 1000);
  const hours: number = Math.floor(total / 3600);
  const minutes: number = Math.floor((total % 3600) / 60);
  const seconds: number = total % 60;
  const head: string = hours > 0 ? `${hours}小时` : '';
  return hours > 0 || minutes > 0 ? `${head}${minutes}分${seconds}秒` : `${seconds}秒`;
}
