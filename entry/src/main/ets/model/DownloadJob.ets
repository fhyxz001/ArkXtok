/**
 * 下载队列的内部状态与存储格式。界面只看 DownloadTask。
 * 纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, parseObject, readChoice, readCount, readFlag, readText } from '../common/Json';
import { parseUrl, UrlParts } from '../common/Url';
import { DownloadStatus } from './Download';
import { VideoItem } from './Video';
import { encodeVideo, readVideo } from './VideoCodec';

export interface DownloadJob {
  token: string;
  video: VideoItem;
  status: DownloadStatus;
  error: string;
  received: number;
  /** -1 未知 */
  total: number;
  speed: number;
  learn: boolean;
  createdAt: number;
  /** 系统下载任务的 ID；没有则为空字符串 */
  taskId: string;
  /** 已自动重试的次数，同时决定用哪个来源 */
  attempts: number;
  /** 在此之前不重试 */
  readyAt: number;
  /** 计算速度用的上一个采样点 */
  sampledAt: number;
  sampledBytes: number;
}

const STATUSES: DownloadStatus[] = [DownloadStatus.WAITING, DownloadStatus.RUNNING, DownloadStatus.PAUSED,
  DownloadStatus.FAILED];

export function encodeJobs(jobs: DownloadJob[]): string {
  const list: Object[] = jobs.map((job: DownloadJob): Object => {
    const out: Record<string, Object> = {
      'token': job.token,
      'video': JSON.parse(encodeVideo(job.video)) as Object,
      'status': job.status as string,
      'error': job.error,
      'received': job.received,
      'total': job.total,
      'learn': job.learn,
      'createdAt': job.createdAt,
      'taskId': job.taskId,
      'attempts': job.attempts
    };
    return out;
  });
  const root: Record<string, Object> = { 'version': 1, 'jobs': list };
  return JSON.stringify(root);
}

/** 损坏的单条丢弃；token 会拼进文件名，必须是 UUID */
export function decodeJobs(text: string): DownloadJob[] {
  const root: JsonObject | null = parseObject(text);
  const out: DownloadJob[] = [];
  for (const item of objectList(root === null ? null : root['jobs'])) {
    const source: JsonObject | null = asObject(item['video']);
    const video: VideoItem | null = source === null ? null : readVideo(source);
    const token: string = readText(item, 'token', 60);
    if (video === null || !new RegExp('^[0-9a-f-]{36}$').test(token) ||
      out.some((job: DownloadJob): boolean => job.token === token)) {
      continue;
    }
    out.push({
      token: token,
      video: video,
      status: readChoice(item, 'status', STATUSES, DownloadStatus.WAITING),
      error: readText(item, 'error', 200),
      received: readCount(item, 'received', 0),
      total: readCount(item, 'total', -1),
      speed: 0,
      learn: readFlag(item, 'learn', false),
      createdAt: readCount(item, 'createdAt', 0),
      taskId: readText(item, 'taskId', 60),
      attempts: readCount(item, 'attempts', 0),
      readyAt: 0,
      sampledAt: 0,
      sampledBytes: 0
    });
  }
  return out;
}

/** 与 Xtok 一样以视频 ID 命名，扩展名取自地址 */
export function downloadName(video: VideoItem): string {
  const url: UrlParts | null = parseUrl(video.src);
  const match: RegExpExecArray | null = url === null ? null : new RegExp('\\.(mp4|webm|mov|m4v|mkv)$', 'i').exec(url.path);
  return `${video.id}.${match === null ? 'mp4' : match[1].toLowerCase()}`;
}
