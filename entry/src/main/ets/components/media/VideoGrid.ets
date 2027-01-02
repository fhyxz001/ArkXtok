import { appUi } from '../../common/AppUi';
import { VideoItem, videoKey } from '../../model/Video';
import { DuoLoading } from '../motion/DuoLoading';
import { DUR_NORMAL, EASE_OUT, POP, PRESS_ICON, staggerRise } from '../motion/Motion';
import { COLOR_FAINT, COLOR_FILL_HI, COLOR_INK, COLOR_MUTED, FONT_SMALL, TOUCH_SIZE } from '../Theme';
import { TextAction } from '../ui/Buttons';
import { Cell, CellSource } from '../ui/CellSource';
import { coverId, VideoCard } from './VideoCard';

/** 剩余不足这么多张时开始加载下一页 */
const NEAR_END: number = 6;
/** 滚过这么多张后显示「回到顶部」 */
const SHOW_TOP_AFTER: number = 8;

/** 列表末尾：加载中、失败重试、手动加载、已经到底 */
@ComponentV2
export struct ListFooter {
  @Param loading: boolean = false;
  @Param hasMore: boolean = false;
  @Param error: string = '';
  @Param endText: string = '没有更多了';
  /** 底部导航或操作栏占用的高度 */
  @Param gap: number = 0;
  @Event onMore: () => void = () => {
  };

  build() {
    Column({ space: 2 }) {
      if (this.loading) {
        Column() {
          DuoLoading({ ballSize: 9 })
        }
        .height(TOUCH_SIZE)
        .justifyContent(FlexAlign.Center)
      } else if (this.error.length > 0) {
        Text(this.error)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .textAlign(TextAlign.Center)
          .padding({ left: 24, right: 24, top: 10 })
        TextAction({
          label: '点击重试',
          onTap: () => {
            this.onMore();
          }
        })
      } else if (this.hasMore) {
        TextAction({
          label: '加载更多',
          onTap: () => {
            this.onMore();
          }
        })
      } else {
        Text(this.endText)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_FAINT)
          .padding(14)
      }
    }
    .width('100%')
    .padding({ bottom: this.gap })
  }
}

/** 双列瀑布流：下拉刷新、接近末尾自动翻页、回到顶部。首屏加载与空状态由页面处理 */
@ComponentV2
export struct VideoGrid {
  @Param @Require items: VideoItem[];
  /** 列表名称，用于封面共享元素 */
  @Param @Require list: string;
  @Param selecting: boolean = false;
  @Param selectedKeys: string[] = [];
  /** 条件变化时改成新的值，列表回到顶部（不带动画） */
  @Param resetToken: string = '';
  /** 每次加一，列表平滑回到顶部 */
  @Param topToken: number = 0;
  @Param refreshable: boolean = true;
  @Param gap: number = 0;
  @BuilderParam footer: () => void = this.noFooter;
  @Event captionOf: (video: VideoItem) => string = () => '';
  @Event onRefresh: () => Promise<void> = async () => {
  };
  @Event onNearEnd: () => void = () => {
  };
  @Event onPlay: (video: VideoItem, transitionId: string) => void = () => {
  };
  @Event onSelect: (video: VideoItem) => void = () => {
  };
  @Event onMore: (video: VideoItem) => void = () => {
  };
  /** 是否停在顶部附近，页面据此决定再次点页签时是回顶还是刷新 */
  @Event onTopChange: (atTop: boolean) => void = () => {
  };
  @Local private pulling: boolean = false;
  @Local private scrolled: boolean = false;
  private source: CellSource<VideoItem> = new CellSource<VideoItem>(videoKey);
  private scroller: Scroller = new Scroller();
  private first: number = 0;

  aboutToAppear(): void {
    this.source.update(this.items);
  }

  @Monitor('items')
  onItemsChange(): void {
    if (this.items.length > 0 && this.items.length < this.source.totalCount()) {
      // 隐藏或删除了几条：让其余卡片滑到新位置。
      this.getUIContext().animateTo({ duration: DUR_NORMAL, curve: EASE_OUT }, () => {
        this.source.update(this.items);
      });
    } else {
      this.source.update(this.items);
    }
  }

  @Monitor('resetToken')
  onReset(): void {
    this.scroller.scrollToIndex(0, false);
    this.setScrolled(false);
  }

  @Monitor('topToken')
  onTop(): void {
    this.toTop();
  }

  /** 平滑滚动会逐个布局经过的卡片，离得远时先跳到附近 */
  private toTop(): void {
    if (this.first > SHOW_TOP_AFTER * 3) {
      this.scroller.scrollToIndex(SHOW_TOP_AFTER, false);
    }
    this.scroller.scrollToIndex(0, true);
  }

  private setScrolled(value: boolean): void {
    if (value !== this.scrolled) {
      this.scrolled = value;
      this.onTopChange(!value);
    }
  }

  private columns(): string {
    const count: number = appUi.windowWidth < 540 ? 2 : Math.max(3, Math.floor(appUi.windowWidth / 190));
    return new Array<string>(count).fill('1fr').join(' ');
  }

  private async pull(): Promise<void> {
    this.pulling = true;
    try {
      await this.onRefresh();
    } finally {
      this.pulling = false;
    }
  }

  @Builder
  noFooter() {
  }

  /** 系统组件的 footer 参数只认 @Builder 方法，所以转一道 */
  @Builder
  tail() {
    Column() {
      this.footer()
    }
    .width('100%')
  }

  @Builder
  pullHead() {
    Column() {
      DuoLoading({ ballSize: 10 })
    }
    .width('100%')
    .constraintSize({ minHeight: 32 })
    .justifyContent(FlexAlign.Center)
    .clip(true)
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Refresh({ refreshing: this.pulling, builder: this.pullHead() }) {
        WaterFlow({ scroller: this.scroller, footer: this.tail() }) {
          LazyForEach(this.source, (cell: Cell<VideoItem>, index: number) => {
            FlowItem() {
              VideoCard({
                video: cell.value,
                list: this.list,
                caption: this.captionOf(cell.value),
                selecting: this.selecting,
                checked: this.selectedKeys.includes(videoKey(cell.value)),
                onPlay: () => {
                  this.onPlay(cell.value, coverId(this.list, cell.value));
                },
                onSelect: () => {
                  this.onSelect(cell.value);
                },
                onMore: () => {
                  this.onMore(cell.value);
                }
              })
            }
            .width('100%')
            .transition(index < SHOW_TOP_AFTER ? staggerRise(index) : TransitionEffect.IDENTITY)
          }, (cell: Cell<VideoItem>) => cell.key)
        }
        .columnsTemplate(this.columns())
        .columnsGap(6)
        .rowsGap(4)
        .cachedCount(6)
        .width('100%')
        .height('100%')
        .padding({ left: 8, right: 8 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .onScrollIndex((first: number, last: number) => {
          this.first = first;
          this.setScrolled(first > SHOW_TOP_AFTER);
          if (this.source.totalCount() > 0 && last >= this.source.totalCount() - NEAR_END && !this.selecting) {
            this.onNearEnd();
          }
        })
      }
      .width('100%')
      .height('100%')
      .pullToRefresh(this.refreshable && !this.selecting)
      .onRefreshing(() => {
        this.pull();
      })

      if (this.scrolled && !this.selecting) {
        Button({ type: ButtonType.Circle, stateEffect: false }) {
          Image($r('app.media.ic_top'))
            .width(20)
            .height(20)
            .fillColor(COLOR_INK)
        }
        .width(TOUCH_SIZE)
        .height(TOUCH_SIZE)
        .backgroundColor(COLOR_FILL_HI)
        // shadow 的长度单位是 px，约合 12vp 与 3vp。
        .shadow({ radius: 36, color: '#33000000', offsetY: 9 })
        .margin({ right: 14, bottom: this.gap + 14 })
        .clickEffect(PRESS_ICON)
        .transition(POP)
        .accessibilityText('回到顶部')
        .onClick(() => {
          this.toTop();
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
