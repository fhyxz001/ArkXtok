/**
 * 数据源、榜单与信息流筛选的模型。纯逻辑，不依赖系统 Kit。
 */
import { AuthorRelation, VideoFlags, VideoItem } from './Video';
import { SeenFilter, SeenPeriod } from './Prefs';
import { parseTimestampMs } from '../common/Format';

/** 榜单 / 排序 / 分类的一个选项 */
export interface SourceOption {
  id: string;
  label: string;
}

export enum SourceKind {
  /** 用户导入的插件，手机直接请求站点 */
  PLUGIN = 'plugin',
  /** 与 NAS 配对后由服务端代取 */
  NAS = 'nas'
}

/** 一个可选的数据源。插件与 NAS 源对界面完全一样 */
export interface SourceInfo {
  /** 全局唯一：plugin:<插件 id> 或 nas:<源 id> */
  key: string;
  /** 站点 ID，如 pektino；同时是 VideoItem.provider */
  id: string;
  label: string;
  /** 来源说明，可为空 */
  note: string;
  kind: SourceKind;
  ranges: SourceOption[];
  sorts: SourceOption[];
  categories: SourceOption[];
  /** 不支持排序的榜单 ID；选中时隐藏排序 */
  rangesWithoutSort: string[];
  /** 首页推荐混合的榜单 ID */
  recommend: string[];
  /** 使用条款链接，可为空 */
  termsUrl: string;
}

export interface SourceQuery {
  range: string;
  sort: string;
  category: string;
}

/** 翻页位置。界面不需要关心，由 FeedPager 保管 */
export interface PageCursor {
  page: number;
  /** 下一页游标；没有则为空字符串 */
  cursor: string;
  /** 已取得的原始条目数，用于 offset 分页 */
  offset: number;
  /** 同一轮随机列表保持不变 */
  seed: string;
}

export interface FeedPageResult {
  items: VideoItem[];
  hasNext: boolean;
  next: PageCursor;
}

export function firstCursor(seed: string): PageCursor {
  return { page: 1, cursor: '', offset: 0, seed: seed };
}

/** 本地排序，只作用于已加载的列表 */
export enum LocalOrder {
  DEFAULT = 'default',
  PLAYS = 'pv',
  FAVORITES = 'favorite',
  NEWEST = 'newest',
  LONGEST = 'duration_desc',
  SHORTEST = 'duration_asc'
}

export interface FeedFilters {
  /** 秒；0 不限 */
  minDuration: number;
  onlyUndownloaded: boolean;
  onlyFollowed: boolean;
  /** 显示已隐藏的视频与已屏蔽的作者 */
  showHidden: boolean;
  seenFilter: SeenFilter;
  seenPeriod: SeenPeriod;
  order: LocalOrder;
  /** 只看某个作者；空字符串不限 */
  author: string;
}

export function defaultFilters(): FeedFilters {
  return {
    minDuration: 0,
    onlyUndownloaded: false,
    onlyFollowed: false,
    showHidden: false,
    seenFilter: SeenFilter.WATCHED,
    seenPeriod: SeenPeriod.WEEK,
    order: LocalOrder.DEFAULT,
    author: ''
  };
}

export function copyFilters(f: FeedFilters): FeedFilters {
  return {
    minDuration: f.minDuration,
    onlyUndownloaded: f.onlyUndownloaded,
    onlyFollowed: f.onlyFollowed,
    showHidden: f.showHidden,
    seenFilter: f.seenFilter,
    seenPeriod: f.seenPeriod,
    order: f.order,
    author: f.author
  };
}

/** 已启用的筛选条数，用来在筛选按钮上显示角标 */
export function activeFilterCount(f: FeedFilters): number {
  let count: number = 0;
  if (f.minDuration > 0) {
    count++;
  }
  if (f.onlyUndownloaded) {
    count++;
  }
  if (f.onlyFollowed) {
    count++;
  }
  if (f.showHidden) {
    count++;
  }
  if (f.order !== LocalOrder.DEFAULT) {
    count++;
  }
  if (f.author.length > 0) {
    count++;
  }
  return count;
}

/**
 * 应用筛选和本地排序。排序稳定，未知值始终排在最后。
 * hiddenIds 是按「已看过」规则要隐藏的 ID。
 */
export function applyFilters(items: VideoItem[], f: FeedFilters, hiddenIds: Set<string>,
  flagsOf: (v: VideoItem) => VideoFlags): VideoItem[] {
  const author: string = f.author.toLowerCase();
  const kept: VideoItem[] = items.filter((v: VideoItem): boolean => {
    if (f.seenFilter !== SeenFilter.ALL && (hiddenIds.has(v.id) || (v.urlCd.length > 0 && hiddenIds.has(v.urlCd)))) {
      return false;
    }
    if (f.minDuration > 0 && v.durationSec < f.minDuration) {
      return false;
    }
    if (author.length > 0 && v.author.toLowerCase() !== author) {
      return false;
    }
    const flags: VideoFlags = flagsOf(v);
    if (!f.showHidden && (flags.ignored || flags.relation === AuthorRelation.BLOCK)) {
      return false;
    }
    if (f.onlyUndownloaded && flags.downloaded) {
      return false;
    }
    return !f.onlyFollowed || flags.relation === AuthorRelation.FOLLOW;
  });
  if (f.order === LocalOrder.PLAYS) {
    return kept.sort((a: VideoItem, b: VideoItem): number => b.playCount - a.playCount);
  }
  if (f.order === LocalOrder.FAVORITES) {
    return kept.sort((a: VideoItem, b: VideoItem): number => b.favoriteCount - a.favoriteCount);
  }
  if (f.order === LocalOrder.NEWEST) {
    return kept.sort((a: VideoItem, b: VideoItem): number =>
      parseTimestampMs(b.postedAt) - parseTimestampMs(a.postedAt));
  }
  if (f.order === LocalOrder.LONGEST) {
    return kept.sort((a: VideoItem, b: VideoItem): number => b.durationSec - a.durationSec);
  }
  if (f.order === LocalOrder.SHORTEST) {
    return kept.sort((a: VideoItem, b: VideoItem): number => shortest(a) - shortest(b));
  }
  return kept;
}

function shortest(v: VideoItem): number {
  return v.durationSec > 0 ? v.durationSec : Number.MAX_SAFE_INTEGER;
}
