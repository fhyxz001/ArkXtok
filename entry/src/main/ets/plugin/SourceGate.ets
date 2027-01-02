/**
 * 单个站点的请求闸门：串行执行、保持最小间隔，失败后退避，被限流时暂停。
 * 纯逻辑，不依赖系统 Kit；时钟与等待由外部传入，便于测试。
 */
import { AppError, ErrorKind } from '../common/AppError';
import { SerialQueue } from '../common/Async';

const BLOCK_MS: number = 15 * 60 * 1000;
const MIN_BACKOFF_MS: number = 2000;
const MAX_BACKOFF_MS: number = 60000;
/** 剩余退避时间不超过它时直接等待，不打扰用户 */
const QUIET_WAIT_MS: number = 4000;

export class SourceGate {
  private readonly name: string;
  private readonly intervalMs: number;
  private readonly now: () => number;
  private readonly sleep: (ms: number) => Promise<void>;
  private readonly queue: SerialQueue = new SerialQueue();
  private nextAt: number = 0;
  private blockedUntil: number = 0;
  private backoffMs: number = MIN_BACKOFF_MS;

  constructor(name: string, intervalMs: number, now: () => number, sleep: (ms: number) => Promise<void>) {
    this.name = name;
    this.intervalMs = intervalMs;
    this.now = now;
    this.sleep = sleep;
  }

  /** 更换网络出口（代理）后，之前的暂停不再适用 */
  reset(): void {
    this.nextAt = 0;
    this.blockedUntil = 0;
    this.backoffMs = MIN_BACKOFF_MS;
  }

  run<T>(task: () => Promise<T>): Promise<T> {
    return this.queue.run(async (): Promise<T> => {
      const paused: number = this.blockedUntil - this.now();
      if (paused > QUIET_WAIT_MS) {
        const wait: string = paused > 90000 ? `${Math.ceil(paused / 60000)} 分钟` : `${Math.ceil(paused / 1000)} 秒`;
        throw new AppError(ErrorKind.BLOCKED, `${this.name} 已暂停请求，约 ${wait}后可重试`);
      }
      const waitMs: number = Math.max(paused, this.nextAt - this.now());
      if (waitMs > 0) {
        await this.sleep(waitMs);
      }
      this.nextAt = this.now() + this.intervalMs;
      try {
        const result: T = await task();
        this.backoffMs = MIN_BACKOFF_MS;
        return result;
      } catch (e) {
        this.penalize(e as Object);
        throw e as Error;
      }
    });
  }

  private penalize(error: Object): void {
    const kind: ErrorKind = error instanceof AppError ? error.kind : ErrorKind.OTHER;
    if (kind === ErrorKind.CANCELED) {
      return;
    }
    if (kind === ErrorKind.BLOCKED) {
      this.blockedUntil = this.now() + BLOCK_MS;
      return;
    }
    this.blockedUntil = Math.max(this.blockedUntil, this.now() + this.backoffMs);
    this.backoffMs = Math.min(MAX_BACKOFF_MS, this.backoffMs * 2);
  }
}