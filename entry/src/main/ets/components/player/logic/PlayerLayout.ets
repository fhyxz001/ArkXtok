/**
 * 画面尺寸、预加载窗口与等待提示的计算。纯逻辑，不依赖系统 Kit，可以直接用 Node 测试。
 */
import { VideoFit } from '../../../model/Prefs';

export interface BoxSize {
  width: number;
  height: number;
}

/** 按画面比例算出视频区域的大小；裁剪填满时会超出屏幕，由外层裁掉 */
export function fitBox(fit: VideoFit, boxWidth: number, boxHeight: number, videoWidth: number,
  videoHeight: number): BoxSize {
  const full: BoxSize = { width: boxWidth, height: boxHeight };
  if (!(boxWidth > 0) || !(boxHeight > 0) || fit === VideoFit.STRETCH) {
    return full;
  }
  if (fit === VideoFit.WIDE) {
    return contain(boxWidth, boxHeight, 16 / 9);
  }
  if (fit === VideoFit.CLASSIC) {
    return contain(boxWidth, boxHeight, 4 / 3);
  }
  if (!(videoWidth > 0) || !(videoHeight > 0)) {
    return full;
  }
  const aspect: number = videoWidth / videoHeight;
  if (fit === VideoFit.CROP) {
    return boxWidth / boxHeight > aspect ? { width: boxWidth, height: boxWidth / aspect }
      : { width: boxHeight * aspect, height: boxHeight };
  }
  return contain(boxWidth, boxHeight, aspect);
}

function contain(boxWidth: number, boxHeight: number, aspect: number): BoxSize {
  return boxWidth / boxHeight > aspect ? { width: boxHeight * aspect, height: boxHeight }
    : { width: boxWidth, height: boxWidth / aspect };
}

/** 横向视频在竖屏里上下留黑，足够高时在画面下方放「全屏观看」 */
export function showsFullscreenHint(boxWidth: number, boxHeight: number, videoWidth: number,
  videoHeight: number): boolean {
  return boxHeight > boxWidth && videoHeight > 0 && videoWidth / videoHeight >= 1.25;
}

/** 一条视频在当前窗口里该做什么 */
export enum SlotDuty {
  /** 不持有播放器，只显示封面 */
  RELEASE = 0,
  /** 准备好但不播放，滑过去立刻出画面 */
  PRELOAD = 1,
  /** 当前条 */
  PLAY = 2
}

/**
 * 只有当前条播放；它出了首帧并且不在缓冲时，才给前后条准备，避免抢带宽。
 * 先准备下一条，下一条就绪后再准备上一条。
 */
export function slotDuty(index: number, current: number, feedActive: boolean, currentSteady: boolean,
  nextReady: boolean, preload: boolean): SlotDuty {
  if (index === current) {
    return SlotDuty.PLAY;
  }
  if (!feedActive || !preload || !currentSteady) {
    return SlotDuty.RELEASE;
  }
  if (index === current + 1) {
    return SlotDuty.PRELOAD;
  }
  return index === current - 1 && nextReady ? SlotDuty.PRELOAD : SlotDuty.RELEASE;
}

/** 已经准备好的前后条在当前条短暂缓冲时不丢弃，否则来回滑动会反复重新加载 */
export function keepsPreload(index: number, current: number): boolean {
  return Math.abs(index - current) <= 1;
}

export enum WaitHint {
  NONE = 0,
  /** 首帧之前 */
  STARTING = 1,
  STARTING_SLOW = 2,
  /** 播放中缓冲 */
  BUFFERING = 3,
  BUFFERING_SLOW = 4
}

const STARTING_MS: number = 500;
const BUFFERING_MS: number = 350;
const SLOW_MS: number = 8000;

/** 短暂等待不提示，避免加载动画一闪而过；等太久则给出重试入口 */
export function waitHint(firstFrame: boolean, buffering: boolean, elapsedMs: number): WaitHint {
  if (firstFrame && !buffering) {
    return WaitHint.NONE;
  }
  if (elapsedMs >= SLOW_MS) {
    return firstFrame ? WaitHint.BUFFERING_SLOW : WaitHint.STARTING_SLOW;
  }
  if (!firstFrame) {
    return elapsedMs >= STARTING_MS ? WaitHint.STARTING : WaitHint.NONE;
  }
  return elapsedMs >= BUFFERING_MS ? WaitHint.BUFFERING : WaitHint.NONE;
}

/** 下一次需要重新判断的延迟；0 表示不需要再判断 */
export function nextWaitCheck(firstFrame: boolean, buffering: boolean, elapsedMs: number): number {
  if (firstFrame && !buffering) {
    return 0;
  }
  const first: number = firstFrame ? BUFFERING_MS : STARTING_MS;
  if (elapsedMs < first) {
    return first - elapsedMs;
  }
  return elapsedMs < SLOW_MS ? SLOW_MS - elapsedMs : 0;
}

// —— 顶部频道指示条 ——

export interface TabFrame {
  x: number;
  width: number;
}

/**
 * 指示条位置。position 可以是小数，滑动频道时指示条跟着手指走，
 * 在两个页签中间时略微拉长。
 */
export function indicatorAt(frames: TabFrame[], position: number, barWidth: number): TabFrame {
  if (frames.length === 0) {
    return { x: 0, width: 0 };
  }
  const clamped: number = Math.min(frames.length - 1, Math.max(0, position));
  const from: number = Math.floor(clamped);
  const to: number = Math.min(frames.length - 1, from + 1);
  const t: number = clamped - from;
  const center: number = centerOf(frames[from]) + (centerOf(frames[to]) - centerOf(frames[from])) * t;
  const width: number = barWidth * (1 + 0.7 * Math.sin(Math.PI * t));
  return { x: center - width / 2, width: width };
}

function centerOf(frame: TabFrame): number {
  return frame.x + frame.width / 2;
}

/** 页签的选中程度，0 ~ 1，用来过渡文字大小与透明度 */
export function tabEmphasis(index: number, position: number): number {
  return Math.max(0, 1 - Math.abs(index - position));
}
