/**
 * 异步小工具：串行队列、取消令牌、防抖。
 * 纯逻辑，不依赖系统 Kit。
 */
import { AppError, ErrorKind } from './AppError';

export function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve: (value: void) => void): void => {
    setTimeout((): void => resolve(), Math.max(0, ms));
  });
}

/** 依次执行任务，前一个结束（无论成败）才开始下一个。用于「读 → 改 → 写」 */
export class SerialQueue {
  private tail: Promise<void> = Promise.resolve();
  private count: number = 0;

  /** 还有任务在排队或执行 */
  get busy(): boolean {
    return this.count > 0;
  }

  run<T>(task: () => Promise<T>): Promise<T> {
    this.count++;
    const result: Promise<T> = this.tail.then((): Promise<T> => task());
    this.tail = result.then((): void => {
      this.count--;
    }, (): void => {
      this.count--;
    });
    return result;
  }
}

/** 同时最多执行 limit 个任务，其余排队 */
export class Limiter {
  private readonly limit: number;
  private running: number = 0;
  private readonly waiting: (() => void)[] = [];

  constructor(limit: number) {
    this.limit = limit;
  }

  async run<T>(task: () => Promise<T>): Promise<T> {
    if (this.running >= this.limit) {
      await new Promise<void>((resolve: (value: void) => void): void => {
        this.waiting.push((): void => resolve());
      });
    } else {
      this.running++;
    }
    try {
      return await task();
    } finally {
      const next: (() => void) | undefined = this.waiting.shift();
      // 名额直接交给下一个，期间不会被插队。
      if (next === undefined) {
        this.running--;
      } else {
        next();
      }
    }
  }
}

/** 取消令牌。取消后，使用它的请求会抛出 kind 为 CANCELED 的 AppError */
export class CancelToken {
  private handlers: (() => void)[] = [];
  private done: boolean = false;

  get canceled(): boolean {
    return this.done;
  }

  cancel(): void {
    if (this.done) {
      return;
    }
    this.done = true;
    const handlers: (() => void)[] = this.handlers;
    this.handlers = [];
    for (const handler of handlers) {
      handler();
    }
  }

  /** 返回注销函数 */
  onCancel(handler: () => void): () => void {
    if (this.done) {
      handler();
      return (): void => {
      };
    }
    this.handlers.push(handler);
    return (): void => {
      this.handlers = this.handlers.filter((item: () => void): boolean => item !== handler);
    };
  }

  check(): void {
    if (this.done) {
      throw canceledError();
    }
  }
}

export function canceledError(): AppError {
  return new AppError(ErrorKind.CANCELED, '已取消');
}

/** 停止触发 waitMs 后执行最后一次 */
export class Debouncer {
  private timer: number = -1;
  private readonly waitMs: number;

  constructor(waitMs: number) {
    this.waitMs = waitMs;
  }

  schedule(action: () => void): void {
    this.cancel();
    this.timer = setTimeout((): void => {
      this.timer = -1;
      action();
    }, this.waitMs);
  }

  cancel(): void {
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }
}

/** 以不超过 limit 的并发处理全部条目；单条失败由 task 自己处理 */
export async function forEachLimit<T>(items: T[], limit: number, task: (item: T, index: number) => Promise<void>): Promise<void> {
  let next: number = 0;
  const workers: Promise<void>[] = [];
  const work: () => Promise<void> = async (): Promise<void> => {
    while (next < items.length) {
      const index: number = next++;
      await task(items[index], index);
    }
  };
  for (let i = 0; i < Math.min(limit, items.length); i++) {
    workers.push(work());
  }
  await Promise.all(workers);
}
