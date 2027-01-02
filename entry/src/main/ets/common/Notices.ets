/**
 * 全局提示。界面根部放一个宿主组件监听 notices.current，其余代码只管调用 show()。
 */
export interface Notice {
  id: number;
  message: string;
  /** 空字符串表示没有按钮 */
  actionLabel: string;
  /** 建议停留毫秒数 */
  durationMs: number;
}

@ObservedV2
export class Notices {
  @Trace current: Notice | null = null;
  private nextId: number = 1;
  private action: () => void = () => {
  };

  show(message: string): void {
    // 用户可能正要点「撤销」，普通提示不抢占。
    if (message.length === 0 || (this.current !== null && this.current.actionLabel === '撤销')) {
      return;
    }
    this.publish(message, '', 2200, () => {
    });
  }

  showAction(message: string, actionLabel: string, action: () => void): void {
    this.publish(message, actionLabel, 5000, action);
  }

  /** 点击提示上的按钮 */
  run(id: number): void {
    if (this.current === null || this.current.id !== id) {
      return;
    }
    const action: () => void = this.action;
    this.dismiss(id);
    action();
  }

  dismiss(id: number): void {
    if (this.current !== null && this.current.id === id) {
      this.current = null;
      this.action = () => {
      };
    }
  }

  private publish(message: string, actionLabel: string, durationMs: number, action: () => void): void {
    this.action = action;
    this.current = { id: this.nextId++, message: message, actionLabel: actionLabel, durationMs: durationMs };
  }
}

export const notices: Notices = new Notices();