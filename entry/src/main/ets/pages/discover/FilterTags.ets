/**
 * 发现页的筛选标签：把当前筛选拆成一个个可以单独移除的条件。纯逻辑，不依赖系统 Kit。
 */
import { copyFilters, FeedFilters, LocalOrder } from '../../model/Feed';
import { Choice, SEEN_FILTERS, SeenFilter, SeenPeriod } from '../../model/Prefs';

export const ORDERS: Choice<LocalOrder>[] = [
  { value: LocalOrder.DEFAULT, label: '默认' },
  { value: LocalOrder.PLAYS, label: '播放最多' },
  { value: LocalOrder.FAVORITES, label: '收藏最多' },
  { value: LocalOrder.NEWEST, label: '最新发布' },
  { value: LocalOrder.LONGEST, label: '时长最长' },
  { value: LocalOrder.SHORTEST, label: '时长最短' }
];

/** 已启用的一个筛选条件，点一下就移除 */
export interface FilterTag {
  label: string;
  /** 移除这一项之后的筛选 */
  reset: FeedFilters;
}

function labelOf<T>(choices: Choice<T>[], value: T, fallback: string): string {
  for (const choice of choices) {
    if (choice.value === value) {
      return choice.label;
    }
  }
  return fallback;
}

function tagOf(filters: FeedFilters, label: string, change: (next: FeedFilters) => void): FilterTag {
  const reset: FeedFilters = copyFilters(filters);
  change(reset);
  return { label: label, reset: reset };
}

/** 「隐藏 7 天内看过的」是默认值，不算筛选 */
function seenChanged(filters: FeedFilters): boolean {
  return filters.seenFilter !== SeenFilter.WATCHED ||
    filters.seenPeriod !== SeenPeriod.WEEK;
}

export function filterTags(filters: FeedFilters): FilterTag[] {
  const tags: FilterTag[] = [];
  if (filters.author.length > 0) {
    tags.push(tagOf(filters, `@${filters.author}`, (next: FeedFilters) => {
      next.author = '';
    }));
  }
  if (filters.order !== LocalOrder.DEFAULT) {
    tags.push(tagOf(filters, labelOf(ORDERS, filters.order, '排序'), (next: FeedFilters) => {
      next.order = LocalOrder.DEFAULT;
    }));
  }
  if (filters.minDuration > 0) {
    tags.push(tagOf(filters, `≥ ${filters.minDuration} 秒`, (next: FeedFilters) => {
      next.minDuration = 0;
    }));
  }
  if (seenChanged(filters)) {
    tags.push(tagOf(filters, labelOf(SEEN_FILTERS, filters.seenFilter, '观看状态'), (next: FeedFilters) => {
      next.seenFilter = SeenFilter.WATCHED;
      next.seenPeriod = SeenPeriod.WEEK;
    }));
  }
  if (filters.onlyUndownloaded) {
    tags.push(tagOf(filters, '仅未下载', (next: FeedFilters) => {
      next.onlyUndownloaded = false;
    }));
  }
  if (filters.onlyFollowed) {
    tags.push(tagOf(filters, '仅关注', (next: FeedFilters) => {
      next.onlyFollowed = false;
    }));
  }
  if (filters.showHidden) {
    tags.push(tagOf(filters, '包含已隐藏', (next: FeedFilters) => {
      next.showHidden = false;
    }));
  }
  return tags;
}
