/**
 * 本机推荐的打分与排序，规则与 Xtok 的 Recommendations.kt 一致。
 * 纯逻辑，不依赖系统 Kit。
 */
import { parseTimestampMs } from '../common/Format';
import { AuthorRelation, VideoFlags, VideoItem, videoKey, VideoOrigin } from './Video';

export interface AuthorScore {
  /** 小写账号 */
  handle: string;
  /** -24 ~ 24 */
  score: number;
}

export interface Interests {
  /** 最近有反馈的在后，最多 500 个 */
  authors: AuthorScore[];
  /** 看完的视频 key，新的在前，最多 500 个 */
  finished: string[];
}

const MAX_ENTRIES: number = 500;

export function signalInterest(current: Interests, video: VideoItem, weight: number, completed: boolean): Interests {
  if (video.origin === VideoOrigin.NAS_FILE || (video.origin === VideoOrigin.LOCAL && !video.hasDownloadRecord)) {
    return current;
  }
  const key: string = videoKey(video);
  const handle: string = video.author.toLowerCase();
  const repeated: boolean = completed && current.finished.includes(key);
  let authors: AuthorScore[] = current.authors;
  if (handle.length > 0) {
    const previous: AuthorScore | undefined = authors.find((item: AuthorScore): boolean => item.handle === handle);
    const total: number = (previous === undefined ? 0 : previous.score) + weight + (repeated ? 4 : 0);
    const score: number = Math.max(-24, Math.min(24, total));
    authors = authors.filter((item: AuthorScore): boolean => item.handle !== handle);
    if (score !== 0) {
      authors.push({ handle: handle, score: score });
    }
    authors = authors.slice(Math.max(0, authors.length - MAX_ENTRIES));
  }
  const finished: string[] = completed ?
    [key].concat(current.finished.filter((item: string): boolean => item !== key)).slice(0, MAX_ENTRIES) :
    current.finished;
  return { authors: authors, finished: finished };
}

interface Ranked {
  video: VideoItem;
  author: string;
  score: number;
}

/** 热度、新鲜度、少量随机与学到的偏好相加；同一作者尽量不连续出现 */
export function rankVideos(items: VideoItem[], interests: Interests, seed: number, nowMs: number,
  flagsOf: (v: VideoItem) => VideoFlags): VideoItem[] {
  const finished: Set<string> = new Set<string>(interests.finished);
  const learned: Map<string, number> = new Map<string, number>();
  for (const item of interests.authors) {
    learned.set(item.handle, item.score);
  }
  const ranked: Ranked[] = [];
  for (const video of items) {
    const flags: VideoFlags = flagsOf(video);
    if (flags.ignored || flags.relation === AuthorRelation.BLOCK) {
      continue;
    }
    const author: string = video.author.toLowerCase();
    const posted: number = parseTimestampMs(video.postedAt);
    const days: number = posted > 0 ? Math.max(0, nowMs - posted) / 86400000 : -1;
    const score: number = Math.log(1 + Math.max(0, video.playCount)) * 0.45 +
      (days < 0 ? 0 : 4 / (1 + days / 7)) + explore(seed, video.id) + (learned.get(author) ?? 0) +
      (flags.relation === AuthorRelation.FOLLOW ? 8 : 0) - (finished.has(videoKey(video)) ? 32 : 0);
    ranked.push({ video: video, author: author, score: score });
  }
  ranked.sort((a: Ranked, b: Ranked): number => b.score - a.score);
  return spread(ranked);
}

/** 0 ~ 3.1 的稳定随机量 */
function explore(seed: number, id: string): number {
  let hash: number = seed | 0;
  for (let i = 0; i < id.length; i++) {
    hash = (Math.imul(hash, 31) + id.charCodeAt(i)) | 0;
  }
  return (hash >>> 0) % 101 / 32;
}

/** 依次取分数最高的，但跳过与上一条相同的作者，除非只剩这一位 */
function spread(ranked: Ranked[]): VideoItem[] {
  const out: VideoItem[] = [];
  const waiting: Ranked[] = ranked.slice();
  let last: string = '';
  while (waiting.length > 0) {
    let index: number = 0;
    if (last.length > 0) {
      index = waiting.findIndex((item: Ranked): boolean => item.author !== last);
      if (index < 0) {
        index = 0;
      }
    }
    const picked: Ranked = waiting.splice(index, 1)[0];
    out.push(picked.video);
    last = picked.author;
  }
  return out;
}