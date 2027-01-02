import { Haptics } from '../motion/Haptics';
import {
  beginDrag,
  cancelDrag,
  canSeek,
  commitDrag,
  dragTo,
  dragToMs,
  glideMs,
  jumpTo,
  newSeekBar,
  onBuffered,
  onDuration,
  onProgress,
  onSeekDone,
  SeekBarState,
  SeekPhase,
  seekTarget
} from './logic/SeekBarModel';

/**
 * 一条视频的进度状态。播放器上报的位置与手指拖动都汇总到这里，
 * 竖屏进度条、横屏控制栏和画面上的左右滑动共用同一份，不会互相打架。
 */
@ObservedV2
export class Scrubber {
  @Trace state: SeekBarState = newSeekBar(0);
  /** 这次位置变化用多长的补间接上；0 表示直接跳到位 */
  @Trace glide: number = 0;
  private atEdge: boolean = false;

  // —— 播放器上报 ——

  reset(durationMs: number, positionMs: number): void {
    this.glide = 0;
    this.state = onProgress(newSeekBar(durationMs), positionMs, Date.now());
  }

  progress(positionMs: number): void {
    const next: SeekBarState = onProgress(this.state, positionMs, Date.now());
    if (next !== this.state) {
      this.glide = glideMs(this.state.positionMs, next.positionMs, next.phase);
      this.state = next;
    }
  }

  duration(durationMs: number): void {
    this.state = onDuration(this.state, durationMs);
  }

  buffered(bufferedMs: number): void {
    this.state = onBuffered(this.state, bufferedMs);
  }

  seekDone(positionMs: number): void {
    this.glide = 0;
    this.state = onSeekDone(this.state, positionMs);
  }

  // —— 手指 ——

  usable(): boolean {
    return canSeek(this.state);
  }

  isDragging(): boolean {
    return this.state.phase === SeekPhase.DRAGGING;
  }

  begin(offset: number): void {
    this.glide = 0;
    this.atEdge = false;
    this.state = beginDrag(this.state, offset);
    Haptics.tick();
  }

  drag(offset: number, trackWidth: number): void {
    this.state = dragTo(this.state, offset, trackWidth);
    this.feelEdge();
  }

  dragToMs(targetMs: number): void {
    this.state = dragToMs(this.state, targetMs);
    this.feelEdge();
  }

  /** 松手，返回要跳转的位置；没有在拖动时返回 -1 */
  commit(): number {
    if (!this.isDragging()) {
      return -1;
    }
    this.state = commitDrag(this.state, Date.now());
    return seekTarget(this.state);
  }

  cancel(): void {
    this.state = cancelDrag(this.state);
  }

  /** 直接跳到某个位置；时长未知时返回 -1 */
  jump(targetMs: number): number {
    if (!canSeek(this.state)) {
      return -1;
    }
    this.glide = 0;
    this.state = jumpTo(this.state, targetMs, Date.now());
    return seekTarget(this.state);
  }

  /** 拖到两端时震一下，往回拖之后才会再次提示 */
  private feelEdge(): void {
    const target: number = this.state.targetMs;
    const edge: boolean = target <= 0 || target >= this.state.durationMs;
    if (edge && !this.atEdge) {
      Haptics.tick();
    }
    this.atEdge = edge;
  }
}
