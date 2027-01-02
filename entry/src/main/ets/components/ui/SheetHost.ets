import { AppUi, appUi } from '../../common/AppUi';

/** 离场动画结束的回调最晚这么久会到；超时说明面板根本没弹出来 */
const CLOSE_TIMEOUT_MS: number = 700;
/** 关闭状态先落到组件上，再重新拉起 */
const REOPEN_DELAY_MS: number = 16;

/**
 * 一个页面只绑定一个底部面板，用 kind 区分内容。
 * 面板的离场动画结束前不能再次拉起，所以关闭过程中的新请求会排队，等 closed() 后再打开。
 */
@ObservedV2
export class SheetHost {
  @Trace open: boolean = false;
  @Trace kind: string = '';
  @Trace private ui: AppUi = appUi;
  private closing: boolean = false;
  private queued: string = '';
  private turn: number = 0;

  /** 面板显示在所有页面之上，会盖住应用锁遮罩，所以上锁时一律收起 */
  @Monitor('ui.locked')
  onLock(): void {
    if (this.ui.locked) {
      this.queued = '';
      this.hide();
    }
  }

  /** 打开面板；已经打开时直接换内容，不会先关再开 */
  show(kind: string): void {
    if (this.closing) {
      this.queued = kind;
      return;
    }
    this.kind = kind;
    this.open = true;
  }

  hide(): void {
    this.queued = '';
    if (!this.open) {
      return;
    }
    this.open = false;
    this.closing = true;
    this.turn++;
    const turn: number = this.turn;
    // 面板还没真正弹出就被收起时，系统不会回调离场，超时后自行复位。
    setTimeout(() => {
      if (this.closing && this.turn === turn) {
        this.closed();
      }
    }, CLOSE_TIMEOUT_MS);
  }

  /** 离场动画结束后由 sheetOptions 调用；用户下拉关闭时也会走到这里 */
  closed(): void {
    this.open = false;
    this.closing = false;
    if (this.queued.length > 0) {
      const next: string = this.queued;
      this.queued = '';
      setTimeout(() => {
        this.show(next);
      }, REOPEN_DELAY_MS);
    }
  }
}
