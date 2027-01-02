/**
 * 播放画面上的手势判定。纯逻辑，不依赖系统 Kit，可以直接用 Node 测试。
 */

// —— 单击、双击与连击 ——

export const DOUBLE_TAP_MS: number = 260;
/** 点赞之后这段时间内的每一下都算继续点赞，不会误触发暂停 */
export const COMBO_MS: number = 520;
const DOUBLE_TAP_SLOP: number = 90;

/**
 * 区分单击与双击。系统的双击手势每两下才触发一次，第三下会被当成单击而暂停；
 * 这里逐下判断，才能做出一直点一直冒爱心的连击。
 */
export class TapCounter {
  private lastAt: number = -10000;
  private lastX: number = 0;
  private lastY: number = 0;
  private likedAt: number = -10000;
  private token: number = 0;

  /** 返回 0 表示这一下是点赞；否则返回一个票据，等 DOUBLE_TAP_MS 后用 isSingle() 确认 */
  tap(x: number, y: number, now: number): number {
    this.token++;
    const near: boolean = Math.abs(x - this.lastX) < DOUBLE_TAP_SLOP && Math.abs(y - this.lastY) < DOUBLE_TAP_SLOP;
    const liked: boolean = now - this.likedAt <= COMBO_MS || (now - this.lastAt <= DOUBLE_TAP_MS && near);
    this.lastAt = now;
    this.lastX = x;
    this.lastY = y;
    if (liked) {
      this.likedAt = now;
      return 0;
    }
    return this.token;
  }

  /** 等待期间没有新的点击，确认是单击 */
  isSingle(ticket: number): boolean {
    return ticket !== 0 && ticket === this.token;
  }

  /** 切换视频或手势被打断时作废未确认的单击 */
  reset(): void {
    this.token++;
    this.lastAt = -10000;
    this.likedAt = -10000;
  }
}

// —— 滑动 ——

/** 竖屏时左右边缘用来调亮度和音量的宽度占比，其余留给上下翻页 */
export const EDGE_ZONE: number = 0.16;
/** 首页左右滑动用来切频道，只有画面下方这一段用来快进 */
export const HOME_SEEK_ZONE: number = 0.72;
/** 一次滑过整屏最多快进两分钟，长视频也能精确定位 */
const SWIPE_RANGE_MS: number = 120000;

export enum LevelKind {
  NONE = 0,
  BRIGHTNESS = 1,
  VOLUME = 2
}

/** 从 xFraction 处开始的竖向滑动调什么；NONE 表示交给翻页 */
export function levelKind(xFraction: number, landscape: boolean, brightness: boolean, volume: boolean): LevelKind {
  const edge: number = landscape ? 0.5 : EDGE_ZONE;
  if (xFraction < edge) {
    return brightness ? LevelKind.BRIGHTNESS : LevelKind.NONE;
  }
  if (xFraction >= 1 - edge) {
    return volume ? LevelKind.VOLUME : LevelKind.NONE;
  }
  return LevelKind.NONE;
}

/** 上滑变大；滑过四分之三屏高走完整个范围 */
export function levelAt(initial: number, offsetY: number, height: number, sensitivity: number): number {
  if (!(height > 0)) {
    return initial;
  }
  return Math.min(1, Math.max(0, initial - offsetY * sensitivity / (height * 0.75)));
}

/** 横向滑动是否用来快进；否则交给外层切换频道 */
export function swipeSeeks(yFraction: number, sharesWithChannels: boolean, enabled: boolean): boolean {
  return enabled && (!sharesWithChannels || yFraction >= HOME_SEEK_ZONE);
}

export function swipeSeekTarget(startMs: number, durationMs: number, offsetX: number, width: number,
  sensitivity: number): number {
  if (!(durationMs > 0) || !(width > 0)) {
    return startMs;
  }
  const delta: number = offsetX / width * sensitivity * Math.min(durationMs, SWIPE_RANGE_MS);
  return Math.floor(Math.min(durationMs, Math.max(0, startMs + delta)));
}

// —— 长按倍速 ——

const BOOST_EDGE: number = 0.26;
/** 长按后向下滑过这段距离就锁定倍速，松手也不恢复 */
export const BOOST_LOCK_DISTANCE: number = 64;

/** 长按两侧为倍速，长按中间打开更多操作；横屏处处都是倍速 */
export function longPressBoosts(xFraction: number, landscape: boolean): boolean {
  return landscape || xFraction < BOOST_EDGE || xFraction > 1 - BOOST_EDGE;
}

/** 0 ~ 1，到 1 即可锁定 */
export function boostLockProgress(offsetY: number): number {
  return Math.min(1, Math.max(0, offsetY / BOOST_LOCK_DISTANCE));
}

// —— 双指缩放 ——

export interface ZoomState {
  zoom: number;
  offsetX: number;
  offsetY: number;
}

export const MAX_ZOOM: number = 4;
/** 捏合小于原始大小时允许稍微缩小，松手弹回 */
const MIN_ZOOM: number = 0.82;
/** 捏合到这个比例以下进入清屏 */
export const PINCH_CLEAN: number = 0.86;

export function noZoom(): ZoomState {
  return { zoom: 1, offsetX: 0, offsetY: 0 };
}

export function isZoomed(z: ZoomState): boolean {
  return z.zoom > 1.01;
}

/**
 * base 是手势开始时的状态，scale 是相对开始时的累计比例。
 * 让最初捏住的那一点始终停在两指之间，同时支持双指平移。
 */
export function pinchTo(base: ZoomState, scale: number, startX: number, startY: number, x: number, y: number,
  width: number, height: number): ZoomState {
  const zoom: number = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, base.zoom * scale));
  const pointX: number = (startX - width / 2 - base.offsetX) / base.zoom;
  const pointY: number = (startY - height / 2 - base.offsetY) / base.zoom;
  return keepInside({
    zoom: zoom,
    offsetX: x - width / 2 - pointX * zoom,
    offsetY: y - height / 2 - pointY * zoom
  }, width, height);
}

/** 放大后单指平移 */
export function panTo(base: ZoomState, offsetX: number, offsetY: number, width: number, height: number): ZoomState {
  return keepInside({
    zoom: base.zoom,
    offsetX: base.offsetX + offsetX,
    offsetY: base.offsetY + offsetY
  }, width, height);
}

/** 松手后落位：接近原始大小就还原 */
export function settleZoom(z: ZoomState): ZoomState {
  return z.zoom < 1.06 ? noZoom() : z;
}

/** 画面边缘不离开屏幕边缘 */
function keepInside(z: ZoomState, width: number, height: number): ZoomState {
  const limitX: number = Math.max(0, width * (z.zoom - 1) / 2);
  const limitY: number = Math.max(0, height * (z.zoom - 1) / 2);
  return {
    zoom: z.zoom,
    offsetX: Math.min(limitX, Math.max(-limitX, z.offsetX)),
    offsetY: Math.min(limitY, Math.max(-limitY, z.offsetY))
  };
}
