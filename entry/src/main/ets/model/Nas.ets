/**
 * NAS 相关模型：统一地址、协议服务、文件条目、服务端任务与媒体库。
 * 纯逻辑，不依赖系统 Kit。
 */
import { SourceOption } from './Feed';
import { VideoItem } from './Video';

/** 一个 NAS 上可能提供的四种服务，共用同一个主机地址 */
export enum NasServiceKind {
  /** Xtok 服务端：代下载、媒体库、发现、中转、同步 */
  XTOK = 'XTOK',
  WEBDAV = 'WEBDAV',
  OPENLIST = 'OPENLIST',
  SMB = 'SMB'
}

/** 某个服务的连接参数，不含主机与密码 */
export interface NasServiceConfig {
  kind: NasServiceKind;
  enabled: boolean;
  port: number;
  tls: boolean;
  /** WebDAV / OpenList 为根路径；SMB 为「共享名」或「共享名/子目录」 */
  basePath: string;
  /** 使用单独的账号；为 false 时用共用账号 */
  ownAccount: boolean;
  /** ownAccount 为 true 时有效 */
  username: string;
  /** 用户手动改过端口等参数，自动探测不再覆盖 */
  custom: boolean;
}

/** 用户唯一需要填写的 NAS 信息 */
export interface NasProfile {
  /** 固定不变的标识。改 IP 不会改变它，所以历史与离线缓存不会丢 */
  id: string;
  /** NAS 名称，来自服务端或用户 */
  name: string;
  /** 局域网 IPv4，或启用 HTTPS 时的域名 */
  host: string;
  /** 共用账号 */
  username: string;
  rememberPassword: boolean;
  services: NasServiceConfig[];
  /** 已与 Xtok 服务端配对 */
  paired: boolean;
  /** 配对得到的设备 ID；使用访问密钥连接时为空 */
  deviceId: string;
}

export enum ProbeStatus {
  /** 还没有探测 */
  IDLE = 'idle',
  PROBING = 'probing',
  OK = 'ok',
  /** 服务在线，但需要配对或账号密码 */
  NEED_AUTH = 'needAuth',
  /** 账号密码或密钥错误 */
  AUTH_FAILED = 'authFailed',
  /** 端口没有响应 */
  OFFLINE = 'offline',
  /** 有响应，但不是这个服务或版本不兼容 */
  MISMATCH = 'mismatch',
  /** 此版本的应用不支持（SMB 直连） */
  UNSUPPORTED = 'unsupported'
}

/** 「我的 NAS」页逐项显示的探测结果 */
export interface NasServiceState {
  kind: NasServiceKind;
  label: string;
  status: ProbeStatus;
  /** 一行说明，例如「端口 5005」「需要账号密码」 */
  detail: string;
  config: NasServiceConfig;
}

/** 自动查找得到的一台 NAS */
export interface NasCandidate {
  host: string;
  /** 有 Xtok 服务时为服务端名称，否则为主机地址 */
  name: string;
  /** 响应的服务 */
  kinds: NasServiceKind[];
  /** 服务端正在等待配对 */
  pairing: boolean;
}

/** xtok://pair 链接的内容。必须让用户确认目标地址后才能配对 */
export interface PairRequest {
  host: string;
  port: number;
  code: string;
  tls: boolean;
}

/** WebDAV / OpenList / SMB 连接。由 NasProfile 生成，不需要用户逐个填写 */
export interface NasConnection {
  /** 稳定标识，由 NasProfile.id、协议、根路径与账号决定，不含主机与端口 */
  key: string;
  kind: NasServiceKind;
  label: string;
  host: string;
  port: number;
  tls: boolean;
  basePath: string;
  username: string;
  password: string;
  canUpload: boolean;
}

export enum NasEntryType {
  FOLDER = 'folder',
  VIDEO = 'video',
  IMAGE = 'image'
}

export interface NasEntry {
  /** 相对连接根路径，用 / 分隔，开头没有 / */
  path: string;
  name: string;
  type: NasEntryType;
  /** 字节；-1 未知 */
  size: number;
  /** 毫秒；0 未知 */
  modifiedMs: number;
  /** OpenList 直链签名 */
  sign: string;
}

export enum NasTaskStatus {
  PENDING = 'pending',
  RUNNING = 'running',
  SUCCESS = 'success',
  FAILED = 'failed',
  CANCELED = 'canceled'
}

/** 任务来路：手机派单、网页后台、定时任务 */
export enum NasTaskOrigin {
  APP = 'app',
  WEB = 'web',
  SCHEDULE = 'schedule'
}

/** NAS 代下载任务 */
export interface NasTask {
  id: string;
  title: string;
  source: string;
  author: string;
  status: NasTaskStatus;
  error: string;
  playable: boolean;
  received: number;
  /** -1 未知 */
  total: number;
  /** 0 ~ 1；-1 未知 */
  progress: number;
  speed: number;
  createdAt: number;
  updatedAt: number;
  mediaKey: string;
  /** 绝对地址，可直接给 Image */
  coverUrl: string;
  origin: NasTaskOrigin;
}

export interface NasTaskCounts {
  pending: number;
  running: number;
  success: number;
  failed: number;
  canceled: number;
}

export function emptyCounts(): NasTaskCounts {
  return { pending: 0, running: 0, success: 0, failed: 0, canceled: 0 };
}

/** 批量派单的逐条结果 */
export interface NasBatchResult {
  videoId: string;
  ok: boolean;
  error: string;
}

/** NAS 媒体库条目。video 可直接放进播放队列 */
export interface NasMedia {
  key: string;
  video: VideoItem;
  size: number;
  /** Unix 秒 */
  addedAt: number;
}

export const LIBRARY_SORTS: SourceOption[] = [
  { id: 'added_desc', label: '最近添加' },
  { id: 'added_asc', label: '最早添加' },
  { id: 'name_asc', label: '名称' },
  { id: 'size_desc', label: '文件最大' },
  { id: 'duration_desc', label: '时长最长' },
  { id: 'random', label: '随机' }
];

/** NAS 服务端能力；旧版服务端缺少的能力对应入口要隐藏 */
export enum NasFeature {
  BATCH = 'batch',
  PROGRESS = 'progress',
  CANCEL = 'cancel',
  RETRY = 'retry',
  DELETE = 'delete',
  LIBRARY = 'library',
  LIBRARY_DELETE = 'library_delete',
  EXISTS = 'exists',
  FEED = 'feed',
  RELAY = 'relay',
  SYNC = 'sync',
  STATUS = 'status',
  RUN_NOW = 'run_now'
}

/** NAS 首页状态卡。时间为 Unix 秒，0 表示没有；容量为字节，-1 表示未知 */
export interface NasStatus {
  schedulerEnabled: boolean;
  schedulerRunning: boolean;
  lastRunAt: number;
  lastResult: string;
  nextRunAt: number;
  progressTotal: number;
  progressDone: number;
  diskFree: number;
  diskTotal: number;
  queuePending: number;
  queueRunning: number;
  queueFailed: number;
  libraryCount: number;
  librarySize: number;
}