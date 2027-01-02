/**
 * 本地视频的筛选、排序与命名。纯逻辑，不依赖系统 Kit。
 */
import { LocalFilter, LocalSort, LocalVideo } from './Local';
import { naturalCompare } from './NasListing';
import { VideoItem } from './Video';

const RECENT_MS: number = 7 * 24 * 60 * 60 * 1000;
const LARGE_BYTES: number = 100 * 1024 * 1024;
const MAX_NAME: number = 120;

export function selectLocal(items: LocalVideo[], filter: LocalFilter, query: string, nowMs: number,
  isUnfinished: (video: VideoItem) => boolean, isLiked: (video: VideoItem) => boolean): LocalVideo[] {
  const words: string[] = query.toLowerCase().split(new RegExp('\\s+')).filter((word: string): boolean => word.length > 0);
  return items.filter((item: LocalVideo): boolean => {
    const text: string = `${item.video.title} ${item.video.author} ${item.fileName}`.toLowerCase();
    if (!words.every((word: string): boolean => text.includes(word.replace(new RegExp('^@'), '')))) {
      return false;
    }
    if (filter === LocalFilter.DOWNLOADED) {
      return item.video.hasDownloadRecord;
    }
    if (filter === LocalFilter.UNFINISHED) {
      return isUnfinished(item.video);
    }
    if (filter === LocalFilter.LIKED) {
      return isLiked(item.video);
    }
    if (filter === LocalFilter.RECENT) {
      return nowMs - item.modifiedMs <= RECENT_MS;
    }
    return filter !== LocalFilter.LARGE || item.sizeBytes > LARGE_BYTES;
  });
}

/** 返回新数组；时长未知的排在最后 */
export function sortLocal(items: LocalVideo[], sort: LocalSort, playedAt: (video: VideoItem) => number): LocalVideo[] {
  const out: LocalVideo[] = items.slice();
  const title: (item: LocalVideo) => string = (item: LocalVideo): string =>
    item.video.title.length > 0 ? item.video.title : item.fileName;
  if (sort === LocalSort.TIME_ASC) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => a.modifiedMs - b.modifiedMs);
  }
  if (sort === LocalSort.NAME_ASC) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => naturalCompare(title(a), title(b)));
  }
  if (sort === LocalSort.NAME_DESC) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => naturalCompare(title(b), title(a)));
  }
  if (sort === LocalSort.SIZE_DESC) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => b.sizeBytes - a.sizeBytes);
  }
  if (sort === LocalSort.SIZE_ASC) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => a.sizeBytes - b.sizeBytes);
  }
  if (sort === LocalSort.LONGEST) {
    return out.sort((a: LocalVideo, b: LocalVideo): number => b.video.durationSec - a.video.durationSec);
  }
  if (sort === LocalSort.SHORTEST) {
    const length: (item: LocalVideo) => number = (item: LocalVideo): number =>
      item.video.durationSec > 0 ? item.video.durationSec : Number.MAX_SAFE_INTEGER;
    return out.sort((a: LocalVideo, b: LocalVideo): number => length(a) - length(b));
  }
  if (sort === LocalSort.LAST_PLAYED) {
    return out.sort((a: LocalVideo, b: LocalVideo): number =>
      playedAt(b.video) - playedAt(a.video) || b.modifiedMs - a.modifiedMs);
  }
  return out.sort((a: LocalVideo, b: LocalVideo): number => b.modifiedMs - a.modifiedMs);
}

/** 去掉路径与控制字符，重名时追加「 (2)」 */
export function uniqueName(raw: string, exists: (name: string) => boolean): string {
  const clean: string = raw.replace(new RegExp('[\\\\/:*?"<>|\\u0000-\\u001f\\u007f]', 'g'), '_')
    .replace(new RegExp('^[.\\s]+'), '').trim();
  const dot: number = clean.lastIndexOf('.');
  const stem: string = (dot > 0 ? clean.substring(0, dot) : clean).substring(0, MAX_NAME).trim();
  const extension: string = dot > 0 ? clean.substring(dot).toLowerCase() : '.mp4';
  const base: string = stem.length > 0 ? stem : 'video';
  let name: string = `${base}${extension}`;
  for (let i = 2; exists(name); i++) {
    name = `${base} (${i})${extension}`;
  }
  return name;
}
