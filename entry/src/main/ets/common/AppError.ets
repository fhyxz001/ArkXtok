/**
 * 服务层对外抛出的错误。message 是可以直接显示给用户的中文。
 * 纯逻辑，不依赖系统 Kit。
 */
export enum ErrorKind {
  /** 连不上、超时、断网 */
  NETWORK = 'network',
  /** 需要登录，或账号、密钥、配对已失效 */
  AUTH = 'auth',
  /** 文件或视频不存在 */
  MISSING = 'missing',
  /** 被限流，暂停一段时间后再试 */
  BLOCKED = 'blocked',
  /** 返回内容不符合约定 */
  FORMAT = 'format',
  /** 本机读写失败或空间不足 */
  STORAGE = 'storage',
  /** 功能不受支持（系统版本、服务端版本或协议） */
  UNSUPPORTED = 'unsupported',
  /** 用户取消 */
  CANCELED = 'canceled',
  OTHER = 'other'
}

export class AppError extends Error {
  readonly kind: ErrorKind;
  /** 原样重试有意义（网络抖动、签名过期等） */
  readonly retryable: boolean;
  /** HTTP 状态码；没有则为 0 */
  readonly status: number;

  constructor(kind: ErrorKind, message: string, retryable: boolean = false, status: number = 0) {
    super(message);
    this.kind = kind;
    this.retryable = retryable;
    this.status = status;
  }
}

/** 取给用户看的说明；系统错误只给笼统提示，不暴露内部信息 */
export function errorText(error: Object, fallback: string): string {
  return error instanceof AppError && error.message.length > 0 ? error.message : fallback;
}

export function isCanceled(error: Object): boolean {
  return error instanceof AppError && error.kind === ErrorKind.CANCELED;
}