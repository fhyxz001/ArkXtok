/**
 * 播放队列。所有来源（信息流、本地、合集、WebDAV / OpenList、NAS 媒体库）都用它打开播放器。
 * 每个队列只有一个来源，播放到末尾不会混入别处的内容。
 */
import { nextPlayIndex, PlayMode } from '../model/Prefs';
import { NasEntry } from '../model/Nas';
import { VideoItem, videoKey } from '../model/Video';
import { FeedPager } from './FeedPager';

/** 队列里的一条：视频，或 NAS 文件夹里的图片合集 */
export interface QueueItem {
  /** ForEach / LazyForEach 的稳定 key */
  key: string;
  video: VideoItem;
  /** 非空表示图片合集；用 nasFiles.imageFile() 取得可显示的图片 */
  images: NasEntry[];
  /** images 所属连接 */
  connectionKey: string;
}

/** 队列需要更多内容时的来源 */
export interface QueueSource {
  videos(): VideoItem[];
  hasMore(): boolean;
  loadMore(): Promise<void>;
}

@ObservedV2
export class PlayQueue {
  @Trace items: QueueItem[] = [];
  /** 当前条，由播放器在翻页落定后写入 */
  @Trace index: number = 0;
  @Trace loadingMore: boolean = false;
  @Trace hasMore: boolean = false;
  @Trace moreError: string = '';
  /** 已经打乱的队列按顺序播放，不再套用随机模式 */
  readonly shuffled: boolean;
  /** 标题栏文案，如「喜欢」「日榜」 */
  readonly title: string;
  private source: QueueSource | null = null;

  private constructor(title: string, items: QueueItem[], start: number, shuffled: boolean) {
    this.title = title;
    this.items = items;
    this.index = Math.max(0, Math.min(start, items.length - 1));
    this.shuffled = shuffled;
  }

  /** 固定列表：喜欢、合集、历史、本地、搜索结果、NAS 文件 */
  static ofVideos(title: string, videos: VideoItem[], start: number): PlayQueue {
    return new PlayQueue(title, PlayQueue.wrap(videos), start, false);
  }

  /** 打乱一次后按顺序播放 */
  static ofShuffled(title: string, videos: VideoItem[]): PlayQueue {
    const items: QueueItem[] = PlayQueue.wrap(videos);
    for (let i = items.length - 1; i > 0; i--) {
      const j: number = Math.floor(Math.random() * (i + 1));
      const picked: QueueItem = items[i];
      items[i] = items[j];
      items[j] = picked;
    }
    return new PlayQueue(title, items, 0, true);
  }

  /** 视频与图片合集混排 */
  static ofItems(title: string, items: QueueItem[], start: number): PlayQueue {
    return new PlayQueue(title, items, start, false);
  }

  /** 跟随信息流续页；已有条目的顺序固定，新内容只会追加到末尾 */
  static ofPager(title: string, pager: FeedPager, start: number): PlayQueue {
    return PlayQueue.ofSource(title, new PagerSource(pager), start);
  }

  /** NAS 媒体库等其他可续页来源 */
  static ofSource(title: string, source: QueueSource, start: number): PlayQueue {
    const queue: PlayQueue = new PlayQueue(title, PlayQueue.wrap(source.videos()), start, false);
    queue.source = source;
    queue.hasMore = source.hasMore();
    return queue;
  }

  current(): QueueItem | null {
    return this.index >= 0 && this.index < this.items.length ? this.items[this.index] : null;
  }

  /** 剩余不足 5 条时由播放器调用 */
  async loadMore(): Promise<void> {
    const source: QueueSource | null = this.source;
    if (source === null || this.loadingMore) {
      return;
    }
    this.loadingMore = true;
    this.moreError = '';
    try {
      await source.loadMore();
      this.append(source.videos());
      this.hasMore = source.hasMore();
    } catch (e) {
      this.moreError = (e as Error).message;
    } finally {
      this.loadingMore = false;
    }
  }

  /** 播完当前条后的下一个位置；-1 表示停下 */
  next(mode: PlayMode): number {
    return nextPlayIndex(this.shuffled ? PlayMode.ORDERED : mode, this.index, this.items.length, Math.random());
  }

  /** 移除不感兴趣、已屏蔽或已删除的视频 */
  remove(videoKeys: string[]): void {
    const before: number = this.items.slice(0, this.index)
      .filter((item: QueueItem): boolean => videoKeys.includes(item.key)).length;
    this.items = this.items.filter((item: QueueItem): boolean => !videoKeys.includes(item.key));
    // 当前条也被移除时，下一条会顶上来。
    this.index = Math.max(0, Math.min(this.index - before, this.items.length - 1));
  }

  /** 替换同一视频的字段 */
  update(video: VideoItem): void {
    const key: string = videoKey(video);
    this.items = this.items.map((item: QueueItem): QueueItem => item.key !== key ? item :
      { key: key, video: video, images: item.images, connectionKey: item.connectionKey });
  }

  private append(videos: VideoItem[]): void {
    const known: Set<string> = new Set<string>();
    for (const item of this.items) {
      known.add(item.key);
    }
    const extra: QueueItem[] = PlayQueue.wrap(videos).filter((item: QueueItem): boolean => !known.has(item.key));
    if (extra.length > 0) {
      this.items = this.items.concat(extra);
    }
  }

  private static wrap(videos: VideoItem[]): QueueItem[] {
    const seen: Set<string> = new Set<string>();
    const out: QueueItem[] = [];
    for (const video of videos) {
      const key: string = videoKey(video);
      if (!seen.has(key)) {
        seen.add(key);
        out.push({ key: key, video: video, images: [], connectionKey: '' });
      }
    }
    return out;
  }
}

class PagerSource implements QueueSource {
  private readonly pager: FeedPager;

  constructor(pager: FeedPager) {
    this.pager = pager;
  }

  videos(): VideoItem[] {
    return this.pager.items;
  }

  hasMore(): boolean {
    return this.pager.hasNext;
  }

  async loadMore(): Promise<void> {
    await this.pager.more(true);
    if (this.pager.moreError.length > 0) {
      throw new Error(this.pager.moreError);
    }
  }
}