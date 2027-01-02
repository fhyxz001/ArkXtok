/**
 * XTOK_API.md 里各种对象与本机模型的互转。服务端数据同样按不可信处理：类型不对当作没有值。
 * 纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, readCount, readFlag, readText, textList } from '../common/Json';
import { safeHttpUrl, trustedHttps } from '../common/Url';
import { SourceInfo, SourceKind, SourceOption } from './Feed';
import {
  NasFeature, NasMedia, NasServiceConfig, NasServiceKind, NasStatus, NasTask, NasTaskCounts, NasTaskOrigin,
  NasTaskStatus
} from './Nas';
import { newVideo, VideoItem, VideoOrigin } from './Video';

/** 把服务端的相对签名路径换成绝对地址；无效返回空字符串 */
export type UrlResolver = (path: string) => string;

export interface NasCapabilities {
  name: string;
  sources: string[];
  features: NasFeature[];
  maxBatch: number;
  /** 服务端登记的文件服务；没有登记的不在列表里 */
  services: NasServiceConfig[];
}

const FEATURES: NasFeature[] = [NasFeature.BATCH, NasFeature.PROGRESS, NasFeature.CANCEL, NasFeature.RETRY,
  NasFeature.DELETE, NasFeature.LIBRARY, NasFeature.LIBRARY_DELETE, NasFeature.EXISTS, NasFeature.FEED,
  NasFeature.RELAY, NasFeature.SYNC, NasFeature.STATUS, NasFeature.RUN_NOW];

/** 不兼容时返回 null */
export function readCapabilities(source: JsonObject): NasCapabilities | null {
  const sources: string[] = textList(source['sources']);
  if (readCount(source, 'version', 0) !== 1 || sources.length === 0) {
    return null;
  }
  const names: string[] = textList(source['features']);
  return {
    name: readText(source, 'name', 60),
    sources: sources,
    features: FEATURES.filter((feature: NasFeature): boolean => names.includes(feature)),
    maxBatch: Math.max(1, Math.min(100, readCount(source, 'max_batch', 1))),
    services: readServices(asObject(source['services']))
  };
}

function readServices(source: JsonObject | null): NasServiceConfig[] {
  const out: NasServiceConfig[] = [];
  if (source === null) {
    return out;
  }
  const keys: string[] = ['webdav', 'openlist', 'smb'];
  const kinds: NasServiceKind[] = [NasServiceKind.WEBDAV, NasServiceKind.OPENLIST, NasServiceKind.SMB];
  for (let i = 0; i < keys.length; i++) {
    const item: JsonObject | null = asObject(source[keys[i]]);
    const port: number = item === null ? 0 : readCount(item, 'port', 0);
    if (item !== null && port > 0 && port <= 65535) {
      const share: string = trimSlashes(readText(item, 'share', 200));
      const base: string = trimSlashes(readText(item, 'base_path', 500));
      out.push({
        kind: kinds[i],
        enabled: true,
        port: port,
        tls: readFlag(item, 'tls', false),
        basePath: [share, base].filter((part: string): boolean => part.length > 0).join('/'),
        ownAccount: false,
        username: '',
        custom: false
      });
    }
  }
  return out;
}

export function trimSlashes(path: string): string {
  return path.trim().replace(new RegExp('^/+|/+$', 'g'), '');
}

// ── 发现页 ──

export function readSources(root: JsonObject): SourceInfo[] {
  const out: SourceInfo[] = [];
  for (const item of objectList(root['sources'])) {
    const id: string = readText(item, 'id', 32);
    const ranges: JsonObject[] = objectList(item['ranges']).filter((range: JsonObject): boolean =>
      readText(range, 'id', 40).length > 0);
    if (!new RegExp('^[a-z0-9][a-z0-9_-]{0,31}$').test(id) || ranges.length === 0) {
      continue;
    }
    const ids: string[] = ranges.map((range: JsonObject): string => readText(range, 'id', 40));
    const label: string = readText(item, 'label', 40);
    out.push({
      key: `nas:${id}`,
      id: id,
      label: label.length > 0 ? label : id,
      note: readText(item, 'note', 200),
      kind: SourceKind.NAS,
      ranges: readOptions(ranges),
      sorts: readOptions(objectList(item['sorts'])),
      categories: readOptions(objectList(item['categories'])),
      rangesWithoutSort: ranges.filter((range: JsonObject): boolean => !readFlag(range, 'sortable', false))
        .map((range: JsonObject): string => readText(range, 'id', 40)),
      recommend: recommendRanges(ids),
      termsUrl: ''
    });
  }
  return out;
}

/** 首页推荐默认混合日榜、周榜与随机；没有这些榜单时取前三个 */
export function recommendRanges(ids: string[]): string[] {
  const preferred: string[] = ['daily', 'weekly', 'trending', 'random'].filter((id: string): boolean => ids.includes(id));
  return (preferred.length >= 2 ? preferred : ids).slice(0, 3);
}

function readOptions(items: JsonObject[]): SourceOption[] {
  return items.filter((item: JsonObject): boolean => readText(item, 'label', 20).length > 0)
    .map((item: JsonObject): SourceOption => ({ id: readText(item, 'id', 60), label: readText(item, 'label', 20) }));
}

/** 视频地址不合规的条目返回 null；来自 NAS 本地文件的条目（有 media_key）允许没有地址 */
export function readFeedVideo(item: JsonObject, absolute: UrlResolver): VideoItem | null {
  const id: string = firstText(item, ['id', 'video_id'], 200);
  const url: string = readText(item, 'url');
  const mediaKey: string = readText(item, 'media_key', 80);
  const playable: boolean = trustedHttps(url, []) !== null;
  if (id.length === 0 || (!playable && mediaKey.length === 0)) {
    return null;
  }
  const video: VideoItem = newVideo(id, playable ? url : '', playable ? VideoOrigin.ONLINE : VideoOrigin.NAS_MEDIA);
  const thumbnail: string = readText(item, 'thumbnail');
  video.originPoster = trustedHttps(thumbnail, []) === null ? '' : thumbnail;
  const relayed: string = absolute(readText(item, 'relay_thumbnail'));
  video.poster = relayed.length > 0 ? relayed : video.originPoster;
  video.relayUrl = absolute(readText(item, 'relay_url'));
  video.title = readText(item, 'title', 500);
  video.author = readText(item, 'author', 80);
  video.authorUrl = safeHttpUrl(readText(item, 'author_url'));
  video.sourceUrl = safeHttpUrl(readText(item, 'source_url'));
  video.provider = readText(item, 'source', 40);
  video.urlCd = readText(item, 'url_cd', 64);
  video.clipId = readText(item, 'clip_id', 128);
  video.durationSec = readCount(item, 'duration', 0);
  video.playCount = readCount(item, 'play_count', -1);
  video.favoriteCount = readCount(item, 'favorite_count', -1);
  video.commentCount = readCount(item, 'comment_count', -1);
  video.likesEstimated = readFlag(item, 'likes_estimated', false);
  video.postedAt = readText(item, 'posted_at', 40);
  video.mediaKey = mediaKey;
  return video;
}

function firstText(item: JsonObject, keys: string[], max: number): string {
  for (const key of keys) {
    const value: string = readText(item, key, max);
    if (value.length > 0) {
      return value;
    }
  }
  return '';
}

// ── 媒体库 ──

export function readMedia(item: JsonObject, absolute: UrlResolver): NasMedia | null {
  const key: string = readText(item, 'key', 80);
  const id: string = readText(item, 'id', 200);
  if (!new RegExp('^[A-Za-z0-9_-]{8,80}$').test(key) || id.length === 0) {
    return null;
  }
  const video: VideoItem = newVideo(id, absolute(readText(item, 'stream_url')), VideoOrigin.NAS_MEDIA);
  const cover: string = absolute(readText(item, 'cover_url'));
  video.mediaKey = key;
  video.poster = cover.length > 0 ? `${cover}&size=thumb` : '';
  video.title = readText(item, 'title', 500);
  video.author = readText(item, 'author', 80);
  video.sourceUrl = safeHttpUrl(readText(item, 'source_url'));
  video.provider = readText(item, 'source', 40);
  video.durationSec = readCount(item, 'duration', 0);
  video.sizeBytes = readCount(item, 'size', -1);
  return { key: key, video: video, size: video.sizeBytes, addedAt: readCount(item, 'added_at', 0) };
}

// ── 任务 ──

const TASK_STATUS: NasTaskStatus[] = [NasTaskStatus.PENDING, NasTaskStatus.RUNNING, NasTaskStatus.SUCCESS,
  NasTaskStatus.FAILED, NasTaskStatus.CANCELED];
const TASK_ORIGINS: NasTaskOrigin[] = [NasTaskOrigin.APP, NasTaskOrigin.WEB, NasTaskOrigin.SCHEDULE];

export function readTask(item: JsonObject, absolute: UrlResolver): NasTask | null {
  const id: string = readText(item, 'id', 200);
  const status: string = readText(item, 'status', 20);
  const found: NasTaskStatus | undefined = TASK_STATUS.find((value: NasTaskStatus): boolean => value === status);
  if (id.length === 0 || found === undefined) {
    return null;
  }
  const origin: string = readText(item, 'origin', 20);
  const cover: string = absolute(readText(item, 'cover_url'));
  const progress: number = readCount(item, 'progress', -1);
  return {
    id: id,
    title: readText(item, 'title', 500),
    source: readText(item, 'source', 40),
    author: readText(item, 'author', 80),
    status: found,
    error: readText(item, 'error', 300),
    playable: readFlag(item, 'playable', false),
    received: readCount(item, 'received', 0),
    total: readCount(item, 'total', -1),
    progress: progress > 1 ? 1 : progress,
    speed: readCount(item, 'speed', 0),
    createdAt: readCount(item, 'created_at', 0),
    updatedAt: readCount(item, 'updated_at', 0),
    mediaKey: readText(item, 'media_key', 80),
    coverUrl: cover.length > 0 ? `${cover}&size=thumb` : '',
    origin: TASK_ORIGINS.find((value: NasTaskOrigin): boolean => value === origin) ?? NasTaskOrigin.APP
  };
}

export function readTaskCounts(source: JsonObject | null, tasks: NasTask[]): NasTaskCounts {
  const count: (status: NasTaskStatus) => number = (status: NasTaskStatus): number =>
    tasks.filter((task: NasTask): boolean => task.status === status).length;
  const from: JsonObject = source ?? {};
  return {
    pending: readCount(from, 'pending', count(NasTaskStatus.PENDING)),
    running: readCount(from, 'running', count(NasTaskStatus.RUNNING)),
    success: readCount(from, 'success', count(NasTaskStatus.SUCCESS)),
    failed: readCount(from, 'failed', count(NasTaskStatus.FAILED)),
    canceled: readCount(from, 'canceled', count(NasTaskStatus.CANCELED))
  };
}

/** 空字符串换成 null，服务端据此区分「没有值」 */
function orNull(value: string): Object | null {
  return value.length > 0 ? value : null;
}

/** 第 3 节的视频对象，不含 request_id；同步的视频快照也用它 */
export function videoSnapshot(video: VideoItem): Record<string, Object | null> {
  const poster: string = video.originPoster.length > 0 ? video.originPoster : video.poster;
  const out: Record<string, Object | null> = {
    'source': orNull(video.provider),
    'video_id': video.id,
    'title': video.title.substring(0, 300),
    'url': video.origin === VideoOrigin.ONLINE ? video.src : '',
    'clip_id': orNull(video.clipId),
    'thumbnail': trustedHttps(poster, []) === null ? '' : poster,
    'author': video.author,
    'author_url': video.authorUrl,
    'source_url': video.sourceUrl,
    'url_cd': video.urlCd,
    'duration': video.durationSec > 0 ? Math.round(video.durationSec) : null,
    'posted_at': video.postedAt
  };
  if (video.mediaKey.length > 0) {
    out['media_key'] = video.mediaKey;
  }
  return out;
}

// ── 状态 ──

export function readStatus(root: JsonObject): NasStatus {
  const scheduler: JsonObject = asObject(root['scheduler']) ?? {};
  const progress: JsonObject = asObject(scheduler['progress']) ?? {};
  const disk: JsonObject = asObject(root['disk']) ?? {};
  const queue: JsonObject = asObject(root['queue']) ?? {};
  const files: JsonObject = asObject(root['library']) ?? {};
  return {
    schedulerEnabled: readFlag(scheduler, 'enabled', false),
    schedulerRunning: readFlag(scheduler, 'running', false),
    lastRunAt: readCount(scheduler, 'last_run_time', 0),
    lastResult: readText(scheduler, 'last_result', 300),
    nextRunAt: readCount(scheduler, 'next_run_time', 0),
    progressTotal: readCount(progress, 'total', 0),
    progressDone: readCount(progress, 'done', 0),
    diskFree: readCount(disk, 'free', -1),
    diskTotal: readCount(disk, 'total', -1),
    queuePending: readCount(queue, 'pending', 0),
    queueRunning: readCount(queue, 'running', 0),
    queueFailed: readCount(queue, 'failed', 0),
    libraryCount: readCount(files, 'count', 0),
    librarySize: readCount(files, 'size', 0)
  };
}
