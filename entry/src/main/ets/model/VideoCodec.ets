/**
 * VideoItem 与数据库 JSON 的互转。读取时按不可信数据处理。
 * 纯逻辑，不依赖系统 Kit。
 */
import { JsonObject, parseObject, readCount, readFlag, readText } from '../common/Json';
import { newVideo, VideoItem, VideoOrigin } from './Video';

const ORIGINS: VideoOrigin[] = [VideoOrigin.ONLINE, VideoOrigin.LOCAL, VideoOrigin.NAS_FILE, VideoOrigin.NAS_MEDIA];

/** 存储前去掉会过期的签名链接；NAS 媒体库条目只保留 mediaKey，播放前换取新链接 */
export function encodeVideo(v: VideoItem): string {
  const signed: boolean = v.origin === VideoOrigin.NAS_MEDIA;
  const out: Record<string, Object> = {
    'id': v.id,
    'src': signed ? '' : v.src,
    'poster': signed ? '' : (v.originPoster.length > 0 ? v.originPoster : v.poster),
    'title': v.title,
    'author': v.author,
    'authorUrl': v.authorUrl,
    'sourceUrl': v.sourceUrl,
    'provider': v.provider,
    'urlCd': v.urlCd,
    'clipId': v.clipId,
    'durationSec': v.durationSec,
    'playCount': v.playCount,
    'favoriteCount': v.favoriteCount,
    'commentCount': v.commentCount,
    'likesEstimated': v.likesEstimated,
    'postedAt': v.postedAt,
    'origin': v.origin as string,
    'nasSourceKey': v.nasSourceKey,
    'nasPath': v.nasPath,
    'mediaKey': v.mediaKey,
    'hasDownloadRecord': v.hasDownloadRecord,
    'sizeBytes': v.sizeBytes
  };
  return JSON.stringify(out);
}

/** 内容损坏返回 null */
export function decodeVideo(text: string): VideoItem | null {
  const source: JsonObject | null = parseObject(text);
  return source === null ? null : readVideo(source);
}

export function readVideo(source: JsonObject): VideoItem | null {
  const id: string = readText(source, 'id', 200);
  const name: string = readText(source, 'origin', 20);
  const origin: VideoOrigin | undefined = ORIGINS.find((item: VideoOrigin): boolean => item === name);
  if (id.length === 0 || origin === undefined) {
    return null;
  }
  const v: VideoItem = newVideo(id, readText(source, 'src'), origin);
  v.poster = readText(source, 'poster');
  v.title = readText(source, 'title', 500);
  v.author = readText(source, 'author', 80);
  v.authorUrl = readText(source, 'authorUrl');
  v.sourceUrl = readText(source, 'sourceUrl');
  v.provider = readText(source, 'provider', 40);
  v.urlCd = readText(source, 'urlCd', 64);
  v.clipId = readText(source, 'clipId', 128);
  v.durationSec = readCount(source, 'durationSec', 0);
  v.playCount = readCount(source, 'playCount', -1);
  v.favoriteCount = readCount(source, 'favoriteCount', -1);
  v.commentCount = readCount(source, 'commentCount', -1);
  v.likesEstimated = readFlag(source, 'likesEstimated', false);
  v.postedAt = readText(source, 'postedAt', 40);
  v.nasSourceKey = readText(source, 'nasSourceKey', 80);
  v.nasPath = readText(source, 'nasPath');
  v.mediaKey = readText(source, 'mediaKey', 80);
  v.hasDownloadRecord = readFlag(source, 'hasDownloadRecord', false);
  v.sizeBytes = readCount(source, 'sizeBytes', -1);
  return v;
}