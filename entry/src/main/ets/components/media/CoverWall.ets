import { appNav } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { VideoItem, videoKey } from '../../model/Video';
import { DUR_NORMAL, EASE_OUT } from '../motion/Motion';
import { Cell, CellSource } from '../ui/CellSource';
import { CoverCell } from './CoverCell';
import { coverId } from './VideoCard';

/** 一面封面墙的多选状态。底部操作栏与列表共用同一个对象 */
@ObservedV2
export class WallSelection {
  @Trace active: boolean = false;
  @Trace keys: string[] = [];
  /** 页签页多选时要收起底部导航，二级页面没有导航 */
  private readonly hidesTabBar: boolean;

  constructor(hidesTabBar: boolean) {
    this.hidesTabBar = hidesTabBar;
  }

  enter(first: string): void {
    this.active = true;
    this.keys = first.length > 0 ? [first] : [];
    if (this.hidesTabBar) {
      appNav.tabBarHidden = true;
    }
  }

  leave(): void {
    if (!this.active) {
      return;
    }
    this.active = false;
    this.keys = [];
    if (this.hidesTabBar) {
      appNav.tabBarHidden = false;
    }
  }

  toggle(key: string): void {
    this.keys = this.keys.includes(key) ? this.keys.filter((item: string): boolean => item !== key) :
      this.keys.concat([key]);
  }

  /** 列表变化后去掉已经不存在的选择 */
  keep(videos: VideoItem[]): void {
    if (this.active) {
      const left: string[] = videos.map((video: VideoItem): string => videoKey(video));
      this.keys = this.keys.filter((key: string): boolean => left.includes(key));
    }
  }

  pick(videos: VideoItem[]): VideoItem[] {
    return videos.filter((video: VideoItem): boolean => this.keys.includes(videoKey(video)));
  }

  allOf(videos: VideoItem[]): boolean {
    return videos.length > 0 && this.keys.length === videos.length;
  }

  toggleAll(videos: VideoItem[]): void {
    this.keys = this.allOf(videos) ? [] : videos.map((video: VideoItem): string => videoKey(video));
  }
}

/** 三列封面墙 */
@ComponentV2
export struct CoverWall {
  @Param @Require videos: VideoItem[];
  @Param @Require list: string;
  @Param @Require selection: WallSelection;
  /** 外层还有滚动容器（「我」页）时，先让外层滚完 */
  @Param nested: boolean = false;
  @Param gap: number = 0;
  @Event onPlay: (video: VideoItem, transitionId: string) => void = () => {
  };
  private source: CellSource<VideoItem> = new CellSource<VideoItem>(videoKey);

  aboutToAppear(): void {
    this.source.update(this.videos);
  }

  @Monitor('videos')
  onVideos(): void {
    this.selection.keep(this.videos);
    if (this.videos.length > 0 && this.videos.length < this.source.totalCount()) {
      this.getUIContext().animateTo({ duration: DUR_NORMAL, curve: EASE_OUT }, () => {
        this.source.update(this.videos);
      });
    } else {
      this.source.update(this.videos);
    }
  }

  private columns(): string {
    const count: number = appUi.windowWidth < 600 ? 3 : Math.max(4, Math.floor(appUi.windowWidth / 150));
    return new Array<string>(count).fill('1fr').join(' ');
  }

  @Builder
  tail() {
    Column()
      .width('100%')
      .height(this.gap)
  }

  build() {
    WaterFlow({ footer: this.tail() }) {
      LazyForEach(this.source, (cell: Cell<VideoItem>) => {
        FlowItem() {
          CoverCell({
            video: cell.value,
            list: this.list,
            selecting: this.selection.active,
            checked: this.selection.keys.includes(videoKey(cell.value)),
            onPlay: () => {
              this.onPlay(cell.value, coverId(this.list, cell.value));
            },
            onHold: () => {
              this.selection.enter(videoKey(cell.value));
            },
            onSelect: () => {
              this.selection.toggle(videoKey(cell.value));
            }
          })
        }
        .width('100%')
      }, (cell: Cell<VideoItem>) => cell.key)
    }
    .columnsTemplate(this.columns())
    .columnsGap(2)
    .rowsGap(2)
    .width('100%')
    .height('100%')
    .cachedCount(6)
    .scrollBar(BarState.Off)
    .edgeEffect(this.nested ? EdgeEffect.None : EdgeEffect.Spring, { alwaysEnabled: !this.nested })
    .nestedScroll({
      scrollForward: this.nested ? NestedScrollMode.PARENT_FIRST : NestedScrollMode.SELF_ONLY,
      scrollBackward: this.nested ? NestedScrollMode.SELF_FIRST : NestedScrollMode.SELF_ONLY
    })
  }
}
