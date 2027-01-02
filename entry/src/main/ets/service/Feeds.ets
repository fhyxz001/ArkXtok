/**
 * 首页与发现页的信息流。
 */
import { AppError, ErrorKind, isCanceled } from '../common/AppError';
import { asObject, JsonObject, parseObject, readText } from '../common/Json';
import { notices } from '../common/Notices';
import { PrefStore } from '../data/Prefs';
import {
  applyFilters, defaultFilters, FeedFilters, FeedPageResult, firstCursor, PageCursor, SourceInfo, SourceOption,
  SourceQuery
} from '../model/Feed';
import { SeenFilter, SeenPeriod } from '../model/Prefs';
import { copyVideo, distinctVideos, VideoFlags, VideoItem } from '../model/Video';
import { FeedPager, PageFetcher } from './FeedPager';
import { nasServer } from './NasServer';
import { recommender } from './Recommender';
import { records } from './Records';
import { catalog } from './Search';
import { settings } from './Settings';
import { sources } from './Sources';
import { watchHistory } from './WatchHistory';

const RECOMMEND_ID: string = 'recommend';

/** 离开首页再回来时恢复的播放位置，只保存在内存里 */
export interface HomeRestorePoint {
  videoKey: string;
  positionMs: number;
  playing: boolean;
}

function flagsOf(video: VideoItem): VideoFlags {
  return records.flags(video);
}

/** 新取得的条目：收录到搜索索引，并查询 NAS 是否已有 */
function onLoaded(items: VideoItem[]): void {
  catalog.index(items);
  nasServer.checkExists(items);
}

/** 每个榜单各自的翻页位置 */
interface MixPart {
  range: string;
  cursor: PageCursor;
  hasNext: boolean;
}

/** 「推荐」频道：同时取几个榜单，合并后按本机偏好排序。部分榜单失败时仍显示其余内容 */
class Mixer {
  private readonly source: SourceInfo;
  private parts: MixPart[] = [];

  constructor(source: SourceInfo) {
    this.source = source;
  }

  async fetch(cursor: PageCursor, fresh: boolean): Promise<FeedPageResult> {
    const parts: MixPart[] = cursor.page === 1 ?
      this.source.recommend.map((range: string): MixPart =>
        ({ range: range, cursor: firstCursor(cursor.seed), hasNext: true })) :
      this.parts.filter((part: MixPart): boolean => part.hasNext);
    let failure: Error | null = null;
    const loaded: VideoItem[][] = [];
    const next: MixPart[] = [];
    await Promise.all(parts.map(async (part: MixPart): Promise<void> => {
      try {
        const page: FeedPageResult = await sources.fetchPage(this.source,
          { range: part.range, sort: '', category: '' }, part.cursor, fresh);
        loaded.push(page.items);
        next.push({ range: part.range, cursor: page.next, hasNext: page.hasNext });
      } catch (e) {
        failure = e as Error;
        // 下次续页再试同一位置。
        next.push(part);
      }
    }));
    if (loaded.length === 0) {
      throw failure ?? new AppError(ErrorKind.NETWORK, '推荐内容加载失败', true);
    }
    this.parts = next;
    let all: VideoItem[] = [];
    for (const items of loaded) {
      all = all.concat(items);
    }
    return {
      items: recommender.rank(distinctVideos(all)),
      hasNext: next.some((part: MixPart): boolean => part.hasNext),
      next: { page: cursor.page + 1, cursor: '', offset: cursor.offset + all.length, seed: cursor.seed }
    };
  }
}

/** 首页的一个频道（推荐 / 日榜），各自独立保存列表、当前条与播放位置 */
@ObservedV2
export class HomeChannel {
  readonly id: string;
  readonly label: string;
  readonly pager: FeedPager = new FeedPager();
  /** 当前停留的视频 key；刷新后清空 */
  @Trace currentKey: string = '';
  /** 每次整批刷新加一，播放器据此回到第一条 */
  @Trace generation: number = 0;
  restore: HomeRestorePoint | null = null;
  /** 刷新时确定一次，正在看的视频不会因为「已看过」突然消失 */
  private hidden: Set<string> = new Set<string>();

  constructor(id: string, label: string, fetch: PageFetcher) {
    this.id = id;
    this.label = label;
    this.hidden = this.seen();
    this.pager.configure(fetch, (items: VideoItem[]): VideoItem[] =>
      applyFilters(items, defaultFilters(), this.hidden, flagsOf), (): void => {
      this.currentKey = '';
      this.restore = null;
      this.hidden = this.seen();
      this.generation++;
    }, onLoaded);
  }

  private seen(): Set<string> {
    return watchHistory.hiddenIds(SeenFilter.WATCHED, SeenPeriod.WEEK);
  }
}

@ObservedV2
export class HomeFeed {
  @Trace channels: HomeChannel[] = [];
  @Trace currentId: string = '';
  /** 首页正在使用的数据源；null 表示还没有任何数据源，显示引导 */
  @Trace source: SourceInfo | null = null;
  private opened: boolean = false;
  private readonly store: PrefStore = new PrefStore('arkxtok_feeds');

  current(): HomeChannel | null {
    for (const channel of this.channels) {
      if (channel.id === this.currentId) {
        return channel;
      }
    }
    return null;
  }

  /** 切换频道；首次进入会自动加载 */
  select(channelId: string): void {
    if (this.channels.some((channel: HomeChannel): boolean => channel.id === channelId)) {
      this.currentId = channelId;
      this.loadCurrent();
    }
  }

  /** 首页出现时调用，可重复调用 */
  ensureLoaded(): void {
    this.opened = true;
    this.syncSource();
    this.loadCurrent();
  }

  /** 换一批；失败时保留原来的列表并提示 */
  async refresh(): Promise<void> {
    const channel: HomeChannel | null = this.current();
    if (channel === null) {
      return;
    }
    await channel.pager.refresh();
    if (channel.pager.error.length > 0 && channel.pager.items.length > 0) {
      notices.show(`刷新失败，保留原列表：${channel.pager.error}`);
    }
  }

  setSource(sourceKey: string): void {
    const next: SourceInfo | null = sources.find(sourceKey);
    if (next === null || (this.source !== null && this.source.key === sourceKey)) {
      return;
    }
    this.store.put('homeSource', sourceKey);
    this.store.save();
    this.use(next);
    this.loadCurrent();
  }

  /** 供 feeds 使用：数据源增删或更新后校正当前选择 */
  syncSource(): void {
    const key: string = this.source === null ? this.store.text('homeSource', '') : this.source.key;
    const found: SourceInfo | null = sources.find(key);
    const next: SourceInfo | null = found ?? (sources.list.length > 0 ? sources.list[0] : null);
    if (next === null) {
      if (this.source !== null) {
        this.source = null;
        this.channels = [];
        this.currentId = '';
      }
      return;
    }
    const current: SourceInfo | null = this.source;
    if (current === null || current.key !== next.key || !sameChannels(current, next)) {
      this.use(next);
      if (this.opened) {
        this.loadCurrent();
      }
    }
  }

  private use(source: SourceInfo): void {
    const channels: HomeChannel[] = [];
    const mixer: Mixer = new Mixer(source);
    const daily: SourceOption | undefined = source.ranges.find((range: SourceOption): boolean => range.id === 'daily');
    const single: SourceOption = daily ?? source.ranges[0];
    channels.push(new HomeChannel(single.id, single.label, (cursor: PageCursor, fresh: boolean): Promise<FeedPageResult> =>
      sources.fetchPage(source, { range: single.id, sort: '', category: '' }, cursor, fresh)));
    if (source.recommend.length > 1 || source.recommend[0] !== single.id) {
      channels.push(new HomeChannel(RECOMMEND_ID, '推荐', (cursor: PageCursor, fresh: boolean): Promise<FeedPageResult> =>
        mixer.fetch(cursor, fresh)));
    }
    this.source = source;
    this.channels = channels;
    // 与 Xtok 一致：榜单在左，推荐在右并默认选中。
    this.currentId = channels[channels.length - 1].id;
  }

  private loadCurrent(): void {
    const channel: HomeChannel | null = this.current();
    if (channel !== null && !channel.pager.ready && !channel.pager.loading) {
      channel.pager.open();
    }
  }
}

function sameChannels(a: SourceInfo, b: SourceInfo): boolean {
  return JSON.stringify(a.ranges) === JSON.stringify(b.ranges) &&
    JSON.stringify(a.recommend) === JSON.stringify(b.recommend);
}

/** 发现页的当前选择与列表 */
@ObservedV2
export class DiscoverFeed {
  @Trace source: SourceInfo | null = null;
  @Trace range: string = '';
  @Trace sort: string = '';
  @Trace category: string = '';
  /** 播放时确认已失效的视频 ID */
  @Trace missingIds: string[] = [];
  readonly pager: FeedPager = new FeedPager();
  private opened: boolean = false;
  private hidden: Set<string> = new Set<string>();
  private readonly store: PrefStore = new PrefStore('arkxtok_feeds');

  /** 供 feeds 使用 */
  start(): void {
    this.pager.configure((cursor: PageCursor, fresh: boolean): Promise<FeedPageResult> => this.fetch(cursor, fresh),
      (items: VideoItem[]): VideoItem[] => applyFilters(items, settings.filters, this.hidden, flagsOf),
      (): void => this.captureSeen(), onLoaded);
  }

  /** 发现页出现时调用，可重复调用；恢复上次的来源与榜单 */
  ensureLoaded(): void {
    this.opened = true;
    this.syncSource();
    if (this.source !== null && !this.pager.ready && !this.pager.loading) {
      this.pager.open();
    }
  }

  selectSource(sourceKey: string): void {
    const next: SourceInfo | null = sources.find(sourceKey);
    if (next !== null && (this.source === null || this.source.key !== sourceKey)) {
      this.use(next);
      this.reload();
    }
  }

  selectRange(id: string): void {
    if (this.source !== null && id !== this.range &&
      this.source.ranges.some((item: SourceOption): boolean => item.id === id)) {
      this.range = id;
      this.reload();
    }
  }

  selectSort(id: string): void {
    if (id !== this.sort) {
      this.sort = id;
      this.reload();
    }
  }

  /** 空字符串表示全部 */
  selectCategory(id: string): void {
    if (id !== this.category) {
      this.category = id;
      this.reload();
    }
  }

  /** 当前榜单是否允许排序 */
  sortable(): boolean {
    return this.source !== null && this.source.sorts.length > 0 && !this.source.rangesWithoutSort.includes(this.range);
  }

  applyFilters(filters: FeedFilters): void {
    settings.saveFilters(filters);
    this.captureSeen();
    this.pager.refilter();
  }

  /** 供 feeds 使用：数据源增删或更新后校正当前选择 */
  syncSource(): void {
    const key: string = this.source === null ? this.store.text('source', '') : this.source.key;
    const next: SourceInfo | null = sources.find(key) ?? (sources.list.length > 0 ? sources.list[0] : null);
    if (next === null) {
      if (this.source !== null) {
        this.source = null;
        this.pager.reset();
      }
      return;
    }
    if (this.source === null || this.source.key !== next.key) {
      this.use(next);
      this.pager.reset();
      if (this.opened) {
        this.pager.open();
      }
    } else if (this.source !== next) {
      this.source = next;
      if (!next.ranges.some((item: SourceOption): boolean => item.id === this.range)) {
        this.range = next.ranges[0].id;
        this.reload();
      }
    }
  }

  private fetch(cursor: PageCursor, fresh: boolean): Promise<FeedPageResult> {
    if (this.source === null) {
      return Promise.reject(new AppError(ErrorKind.MISSING, '请先添加数据源'));
    }
    const query: SourceQuery = { range: this.range, sort: this.sortable() ? this.sort : '', category: this.category };
    return sources.fetchPage(this.source, query, cursor, fresh);
  }

  /** 切换来源时恢复该来源上次的榜单、排序与分类 */
  private use(source: SourceInfo): void {
    const saved: JsonObject = asObject(parseObject(this.store.text('selections', ''))?.[source.key]) ?? {};
    const pick: (options: SourceOption[], key: string, fallback: string) => string =
      (options: SourceOption[], key: string, fallback: string): string => {
        const id: string = readText(saved, key, 60);
        return options.some((item: SourceOption): boolean => item.id === id) ? id : fallback;
      };
    this.source = source;
    this.range = pick(source.ranges, 'range', source.ranges[0].id);
    this.sort = pick(source.sorts, 'sort', source.sorts.length > 0 ? source.sorts[0].id : '');
    this.category = pick(source.categories, 'category', '');
  }

  private reload(): void {
    this.save();
    this.pager.reset();
    this.captureSeen();
    this.pager.open();
  }

  private save(): void {
    if (this.source === null || settings.incognito) {
      return;
    }
    const all: JsonObject = parseObject(this.store.text('selections', '')) ?? {};
    const mine: Record<string, Object> = { 'range': this.range, 'sort': this.sort, 'category': this.category };
    all[this.source.key] = mine;
    this.store.put('source', this.source.key);
    this.store.put('selections', JSON.stringify(all));
    this.store.save();
  }

  private captureSeen(): void {
    this.hidden = watchHistory.hiddenIds(settings.filters.seenFilter, settings.filters.seenPeriod);
  }
}

export class Feeds {
  readonly home: HomeFeed = new HomeFeed();
  readonly discover: DiscoverFeed = new DiscoverFeed();

  /** 启动时调用一次 */
  start(): void {
    this.discover.start();
    sources.onChange((): void => {
      this.home.syncSource();
      this.discover.syncSource();
    });
    sources.onResolved((video: VideoItem): void => this.update(video));
    records.onChange((): void => {
      for (const channel of this.home.channels) {
        channel.pager.refilter();
      }
      this.discover.pager.refilter();
    });
  }

  /** 播放器出首帧后回填真实时长，并清除失效标记 */
  videoReady(video: VideoItem, durationMs: number): void {
    if (this.discover.missingIds.includes(video.id)) {
      this.discover.missingIds = this.discover.missingIds.filter((id: string): boolean => id !== video.id);
    }
    const seconds: number = Math.round(durationMs / 1000);
    if (video.durationSec <= 0 && seconds > 0) {
      const next: VideoItem = copyVideo(video);
      next.durationSec = seconds;
      this.update(next);
    }
  }

  /** 视频返回 404 / 410 时标记失效，列表显示「链接失效」并自动跳过 */
  videoMissing(video: VideoItem): void {
    if (!this.discover.missingIds.includes(video.id)) {
      this.discover.missingIds = [video.id].concat(this.discover.missingIds).slice(0, 500);
    }
  }

  private update(video: VideoItem): void {
    for (const channel of this.home.channels) {
      channel.pager.update(video);
    }
    this.discover.pager.update(video);
  }
}

/** 网络请求被新的选择取代时不需要提示 */
export function isReplaced(error: Object): boolean {
  return isCanceled(error);
}

export const feeds: Feeds = new Feeds();
