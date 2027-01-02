/** 返回 true 表示已经处理这次返回 */
export type BackHandler = () => boolean;

/**
 * 页签页的返回键：退出多选、关闭搜索等。
 * 二级页面用 NavDestination.onBackPressed，不经过这里。
 */
class BackGuard {
  private handlers: Map<string, BackHandler> = new Map<string, BackHandler>();

  /** 页签页在 aboutToAppear 登记，处理函数自己判断当前页签是否可见 */
  register(name: string, handler: BackHandler): void {
    this.handlers.set(name, handler);
  }

  unregister(name: string): void {
    this.handlers.delete(name);
  }

  /** 由 Index.onBackPress 调用 */
  handle(): boolean {
    for (const handler of this.handlers.values()) {
      if (handler()) {
        return true;
      }
    }
    return false;
  }
}

export const backGuard: BackGuard = new BackGuard();
