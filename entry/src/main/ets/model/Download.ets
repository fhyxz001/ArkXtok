/**
 * 下载到手机的任务模型。纯逻辑，不依赖系统 Kit。
 */
import { VideoItem } from './Video';

export enum DownloadStatus {
  /** 等待空闲位置、网络或 Wi-Fi */
  WAITING = 'waiting',
  RUNNING = 'running',
  PAUSED = 'paused',
  FAILED = 'failed'
}

export interface DownloadTask {
  /** 任务自身的唯一标识，同一视频重新下载时会变 */
  token: string;
  video: VideoItem;
  status: DownloadStatus;
  /** 失败原因 */
  error: string;
  received: number;
  /** -1 未知 */
  total: number;
  /** 字节每秒 */
  speed: number;
  /** 下载完成后计入本机推荐偏好 */
  learn: boolean;
  createdAt: number;
}

/** 按钮与角标上显示的下载状态 */
export enum DownloadStage {
  NEW = 'new',
  WAITING = 'waiting',
  RUNNING = 'running',
  PAUSED = 'paused',
  FAILED = 'failed',
  SAVED = 'saved'
}

export interface DownloadState {
  stage: DownloadStage;
  /** 短文案：「到手机」「42%」「等 Wi-Fi」「已下载」 */
  label: string;
  /** 0 ~ 100 */
  percent: number;
}

export function downloadPercent(task: DownloadTask): number {
  if (task.total <= 0) {
    return 0;
  }
  return Math.max(0, Math.min(99, Math.floor(task.received * 100 / task.total)));
}