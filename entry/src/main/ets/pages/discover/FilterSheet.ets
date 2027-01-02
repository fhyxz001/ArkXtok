import { copyFilters, defaultFilters, FeedFilters, LocalOrder } from '../../model/Feed';
import { Choice, SEEN_FILTERS, SEEN_PERIODS, SeenFilter, SeenPeriod } from '../../model/Prefs';
import { PAGE_GUTTER } from '../../components/Theme';
import { PlainButton, PrimaryButton } from '../../components/ui/Buttons';
import { ChipGroup, ChipOption } from '../../components/ui/Chips';
import { SheetBody } from '../../components/ui/Sheets';
import { ORDERS } from './FilterTags';

const DURATIONS: ChipOption[] = [
  { id: '0', label: '不限' },
  { id: '10', label: '10 秒' },
  { id: '30', label: '30 秒' },
  { id: '60', label: '1 分钟' },
  { id: '180', label: '3 分钟' }
];

const ONLY_NEW: string = 'undownloaded';
const ONLY_FOLLOWED: string = 'followed';
const WITH_HIDDEN: string = 'hidden';
const SCOPES: ChipOption[] = [
  { id: ONLY_NEW, label: '仅未下载' },
  { id: ONLY_FOLLOWED, label: '仅关注' },
  { id: WITH_HIDDEN, label: '包含已隐藏' }
];

function toOptions<T extends string>(choices: Choice<T>[]): ChipOption[] {
  const options: ChipOption[] = [];
  for (const choice of choices) {
    options.push({ id: choice.value, label: choice.label });
  }
  return options;
}

const ORDER_OPTIONS: ChipOption[] = toOptions<LocalOrder>(ORDERS);
const SEEN_OPTIONS: ChipOption[] = toOptions<SeenFilter>(SEEN_FILTERS);
const PERIOD_OPTIONS: ChipOption[] = toOptions<SeenPeriod>(SEEN_PERIODS);

/** 先改草稿，点「应用」再一次生效，避免每点一下就重排列表 */
@ComponentV2
export struct FilterSheet {
  @Param @Require initial: FeedFilters;
  @Event onApply: (filters: FeedFilters) => void = () => {
  };
  @Local private draft: FeedFilters = defaultFilters();

  aboutToAppear(): void {
    this.draft = copyFilters(this.initial);
  }

  private edit(change: (next: FeedFilters) => void): void {
    const next: FeedFilters = copyFilters(this.draft);
    change(next);
    this.draft = next;
  }

  private scopes(): string[] {
    const ids: string[] = [];
    if (this.draft.onlyUndownloaded) {
      ids.push(ONLY_NEW);
    }
    if (this.draft.onlyFollowed) {
      ids.push(ONLY_FOLLOWED);
    }
    if (this.draft.showHidden) {
      ids.push(WITH_HIDDEN);
    }
    return ids;
  }

  private toggleScope(id: string): void {
    this.edit((next: FeedFilters) => {
      if (id === ONLY_NEW) {
        next.onlyUndownloaded = !next.onlyUndownloaded;
      } else if (id === ONLY_FOLLOWED) {
        next.onlyFollowed = !next.onlyFollowed;
      } else {
        next.showHidden = !next.showHidden;
      }
    });
  }

  build() {
    Column() {
      SheetBody({ title: '筛选' }) {
        Column() {
          ChipGroup({
            title: '已加载内容的排序',
            options: ORDER_OPTIONS,
            activeIds: [this.draft.order],
            onPick: (id: string) => {
              this.edit((next: FeedFilters) => {
                next.order = id as LocalOrder;
              });
            }
          })
          ChipGroup({
            title: '最短时长',
            options: DURATIONS,
            activeIds: [`${this.draft.minDuration}`],
            onPick: (id: string) => {
              this.edit((next: FeedFilters) => {
                next.minDuration = Number(id);
              });
            }
          })
          ChipGroup({
            title: '看过的视频 · 播放满 2 秒算看过，满 90% 算看完',
            options: SEEN_OPTIONS,
            activeIds: [this.draft.seenFilter],
            onPick: (id: string) => {
              this.edit((next: FeedFilters) => {
                next.seenFilter = id as SeenFilter;
              });
            }
          })
          if (this.draft.seenFilter !== SeenFilter.ALL) {
            ChipGroup({
              title: '只隐藏多久以内看过的',
              options: PERIOD_OPTIONS,
              activeIds: [this.draft.seenPeriod],
              onPick: (id: string) => {
                this.edit((next: FeedFilters) => {
                  next.seenPeriod = id as SeenPeriod;
                });
              }
            })
          }
          ChipGroup({
            title: '显示范围',
            options: SCOPES,
            activeIds: this.scopes(),
            onPick: (id: string) => {
              this.toggleScope(id);
            }
          })
          if (this.draft.author.length > 0) {
            ChipGroup({
              title: '只看作者 · 点一下移除',
              options: [{ id: this.draft.author, label: `@${this.draft.author}` }],
              activeIds: [this.draft.author],
              onPick: () => {
                this.edit((next: FeedFilters) => {
                  next.author = '';
                });
              }
            })
          }
          Row({ space: 12 }) {
            Column() {
              PlainButton({
                label: '重置',
                onTap: () => {
                  this.draft = defaultFilters();
                }
              })
            }
            .layoutWeight(1)

            Column() {
              PrimaryButton({
                label: '应用',
                onTap: () => {
                  this.onApply(this.draft);
                }
              })
            }
            .layoutWeight(2)
          }
          .width('100%')
          .margin({ top: 18 })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      }
    }
    .width('100%')
  }
}
