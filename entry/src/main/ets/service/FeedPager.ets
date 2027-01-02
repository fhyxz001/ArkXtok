/**
 * 一个列表的分页状态机。切换条件后旧请求的结果会被丢弃；筛选后内容太少会自动续页（最多连续 4 页）。
 * 界面直接渲染 items，滚动接近末尾时调用 more()。方法不会抛错，失败写进 error / moreError。
 */
import { errorText, isCanceled } from '../common/AppError';
import { FeedPageResult, firstCursor, PageCursor } from '../model/Feed';
import { VideoItem, videoKey } from '../model/Video';

/** 取一页。fresh 表示用户要求重新加载，不要用缓存 */
export type PageFetcher = (cursor: PageCursor, fresh: boolean) => Promise<FeedPageResult>;
/** 从已加载的全部条目得到要显示的条目 */
export type ItemFilter = (items: VideoItem[]) => VideoItem[];

/** 单次操作最多连续请求的页数 */
const MAX_PAGES: number = 4;
/** 首屏至少要有的条目数，以及每次续页至少新增的条目数 */
const FIRST_TARGET: number = 12;
const MORE_TARGET: number = 8;

@ObservedV2
export class FeedPager {
  /** 已去重、筛选和排序，可直接渲染。key 用 videoKey(item) */
  @Trace items: VideoItem[] = [];
  /** 首次加载或刷新中。已有内容时继续显示旧内容 */
  @Trace loading: boolean = false;
  @Trace loadingMore: boolean = false;
  @Trace hasNext: boolean = false;
  /** 首页加载失败；items 不为空时只需提示，不要清屏 */
  @Trace error: string = '';
  /** 续页失败；点重试调用 more(true) */
  @Trace moreError: string = '';
  /** 至少成功加载过一次 */
  @Trace ready: boolean = false;
  private all: VideoItem[] = [];
  private cursor: PageCursor = firstCursor('1');
  private generation: number = 0;
  private active: Promise<void> | null = null;
  private fetch: PageFetcher | null = null;
  private filter: ItemFilter = (items: VideoItem[]): VideoItem[] => items;
  private onReplaced: () => void = (): void => {
  };
  private onLoaded: (items: VideoItem[]) => void = (_items: VideoItem[]): void => {
  };

  /** 供 feeds 使用。onReplaced 在整批替换前回调，onLoaded 在取得新条目后回调 */
  configure(fetch: PageFetcher, filter: ItemFilter, onReplaced: () => void,
    onLoaded: (items: VideoItem[]) => void): void {
    this.reset();
    this.fetch = fetch;
    this.filter = filter;
    this.onReplaced = onReplaced;
    this.onLoaded = onLoaded;
  }

  /** 首次打开；允许使用缓存 */
  open(): Promise<void> {
    return this.start(true, false);
  }

  /** 从头加载；成功前保留旧内容 */
  refresh(): Promise<void> {
    return this.start(true, true);
  }

  /** manual 表示用户点了重试 */
  more(manual: boolean = false): Promise<void> {
    if (this.active !== null) {
      // 已经在加载，等同一次结果，播放队列不会误以为没有新内容。
      return this.active;
    }
    if (!this.hasNext || (!manual && this.moreError.length > 0)) {
      return Promise.resolve();
    }
    return this.start(false, false);
  }

  /** 筛选条件、历史或作者关系变化后重新计算 items */
  refilter(): void {
    if (!this.ready) {
      return;
    }
    this.items = this.filter(this.all);
    if (this.items.length < MORE_TARGET && this.hasNext && this.active === null) {
      this.more(false);
    }
  }

  /** 替换同一视频的字段，例如补全原帖或时长 */
  update(video: VideoItem): void {
    const key: string = videoKey(video);
    const replace: (item: VideoItem) => VideoItem = (item: VideoItem): VideoItem =>
      videoKey(item) === key ? video : item;
    if (this.all.some((item: VideoItem): boolean => videoKey(item) === key)) {
      this.all = this.all.map(replace);
      this.items = this.items.map(replace);
    }
  }

  find(key: string): VideoItem | null {
    return this.all.find((item: VideoItem): boolean => videoKey(item) === key) ?? null;
  }

  /** 清空并丢弃进行中的请求 */
  reset(): void {
    this.generation++;
    this.active = null;
    this.all = [];
    this.items = [];
    this.loading = false;
    this.loadingMore = false;
    this.hasNext = false;
    this.error = '';
    this.moreError = '';
    this.ready = false;
  }

  private start(first: boolean, fresh: boolean): Promise<void> {
    const fetch: PageFetcher | null = this.fetch;
    if (fetch === null) {
      return Promise.resolve();
    }
    const generation: number = ++this.generation;
    this.loading = first;
    this.loadingMore = !first;
    this.error = '';
    this.moreError = '';
    const task: Promise<void> = this.load(fetch, generation, first, fresh);
    this.active = task;
    return task;
  }

  private async load(fetch: PageFetcher, generation: number, first: boolean, fresh: boolean): Promise<void> {
    let collected: VideoItem[] = first ? [] : this.all;
    let cursor: PageCursor = first ? firstCursor(`${Date.now()}`) : this.cursor;
    const target: number = first ? FIRST_TARGET : this.items.length + MORE_TARGET;
    let replaced: boolean = !first;
    try {
      for (let pages = 1; ; pages++) {
        const result: FeedPageResult = await fetch(cursor, fresh);
        if (generation !== this.generation) {
          return;
        }
        const added: VideoItem[] = this.fresh(collected, result.items);
        collected = collected.concat(added);
        cursor = result.next;
        if (!replaced) {
          replaced = true;
          this.onReplaced();
        }
        this.all = collected;
        this.items = this.filter(collected);
        this.cursor = cursor;
        this.hasNext = result.hasNext;
        this.ready = true;
        this.onLoaded(added);
        if (!result.hasNext || this.items.length >= target) {
          break;
        }
        if (pages >= MAX_PAGES) {
          this.moreError = '符合条件的视频较少，点此继续查找';
          break;
        }
      }
    } catch (e) {
      if (generation !== this.generation || isCanceled(e as Object)) {
        return;
      }
      if (replaced) {
        this.moreError = errorText(e as Object, '加载更多失败');
      } else {
        this.error = errorText(e as Object, '加载失败，请稍后重试');
      }
    } finally {
      if (generation === this.generation) {
        this.loading = false;
        this.loadingMore = false;
        this.active = null;
      }
    }
  }

  /** 去掉已有的视频；同一视频可能只有别名 ID 相同 */
  private fresh(known: VideoItem[], incoming: VideoItem[]): VideoItem[] {
    const ids: Set<string> = new Set<string>();
    for (const item of known) {
      this.remember(ids, item);
    }
    const out: VideoItem[] = [];
    for (const item of incoming) {
      if (!ids.has(item.id) && (item.urlCd.length === 0 || !ids.has(item.urlCd))) {
        out.push(item);
      }
      this.remember(ids, item);
    }
    return out;
  }

  private remember(ids: Set<string>, item: VideoItem): void {
    ids.add(item.id);
    if (item.urlCd.length > 0) {
      ids.add(item.urlCd);
    }
  }
}