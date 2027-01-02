import { appNav, MainTab } from '../common/AppNav';
import { appUi } from '../common/AppUi';
import { DownloadStatus, DownloadTask } from '../model/Download';
import { downloads } from '../service/Downloads';
import { Haptics } from './motion/Haptics';
import { DUR_NORMAL, EASE_OUT, POP, PRESS_ICON, SPRING_POP } from './motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_BORDER,
  COLOR_CYAN,
  COLOR_HEART,
  COLOR_INK,
  COLOR_ON_ACCENT,
  COLOR_TAB_BAR,
  COLOR_WHITE,
  FONT_TINY,
  TAB_BAR_HEIGHT,
  VIDEO_BAR
} from './Theme';

interface TabSpec {
  tab: MainTab;
  label: string;
  icon: Resource;
  activeIcon: Resource;
}

const TABS: TabSpec[] = [
  { tab: MainTab.HOME, label: '首页', icon: $r('app.media.ic_home'), activeIcon: $r('app.media.ic_home_fill') },
  {
    tab: MainTab.DISCOVER,
    label: '发现',
    icon: $r('app.media.ic_compass'),
    activeIcon: $r('app.media.ic_compass_fill')
  },
  {
    tab: MainTab.DOWNLOADS,
    label: '下载',
    icon: $r('app.media.ic_download'),
    activeIcon: $r('app.media.ic_download_fill')
  },
  { tab: MainTab.LOCAL, label: '本地', icon: $r('app.media.ic_local'), activeIcon: $r('app.media.ic_local_fill') },
  { tab: MainTab.ME, label: '我', icon: $r('app.media.ic_me'), activeIcon: $r('app.media.ic_me_fill') }
];

/** 底部导航。首页下固定深色，与视频连成一片；其余页签跟随主题 */
@ComponentV2
export struct MainTabBar {
  /** 再次点击当前页签，例如在首页点「首页」换一批 */
  @Event onReselect: (tab: MainTab) => void = (_tab: MainTab) => {
  };

  private immersive(): boolean {
    return appNav.tab === MainTab.HOME;
  }

  build() {
    Row() {
      ForEach(TABS, (spec: TabSpec) => {
        TabButton({
          spec: spec,
          onVideo: this.immersive(),
          onTap: () => {
            if (appNav.tab === spec.tab) {
              this.onReselect(spec.tab);
            } else {
              Haptics.tick();
              appNav.switchTab(spec.tab);
            }
          }
        })
          .layoutWeight(1)
      }, (spec: TabSpec) => `${spec.tab}`)
    }
    .width('100%')
    .height(TAB_BAR_HEIGHT + appUi.bottomInset)
    .alignItems(VerticalAlign.Top)
    .padding({ left: appUi.leftInset, right: appUi.rightInset, bottom: appUi.bottomInset })
    .backgroundColor(this.immersive() ? VIDEO_BAR : COLOR_TAB_BAR)
    .border({ width: { top: this.immersive() ? 0 : 0.5 }, color: COLOR_BORDER })
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
  }
}

@ComponentV2
struct TabButton {
  @Param @Require spec: TabSpec;
  @Param onVideo: boolean = false;
  @Event onTap: () => void = () => {
  };
  /** 选中瞬间图标轻轻弹一下 */
  @Local private beat: number = 1;

  @Computed
  get chosen(): boolean {
    return appNav.tab === this.spec.tab;
  }

  @Monitor('chosen')
  onChosenChange(): void {
    if (this.chosen) {
      this.beat = 0.8;
      setTimeout(() => {
        this.beat = 1;
      }, 60);
    }
  }

  private isDownload(): boolean {
    return this.spec.tab === MainTab.DOWNLOADS;
  }

  private failures(): number {
    return this.isDownload() ?
      downloads.tasks.filter((task: DownloadTask): boolean => task.status === DownloadStatus.FAILED).length : 0;
  }

  /** 进行中任务的总进度 0 ~ 100；没有进行中的任务为 -1 */
  private percent(): number {
    if (!this.isDownload()) {
      return -1;
    }
    let received: number = 0;
    let total: number = 0;
    let running: boolean = false;
    for (const task of downloads.tasks) {
      if (task.status === DownloadStatus.RUNNING || task.status === DownloadStatus.WAITING) {
        running = true;
        if (task.total > 0) {
          received += task.received;
          total += task.total;
        }
      }
    }
    if (!running) {
      return -1;
    }
    return total > 0 ? Math.min(100, received * 100 / total) : 0;
  }

  private ink(): ResourceColor {
    return this.onVideo ? COLOR_WHITE : COLOR_INK;
  }

  private spoken(): string {
    const parts: string[] = [this.spec.label];
    if (this.chosen) {
      parts.push('已选中');
    }
    if (this.percent() >= 0) {
      parts.push(`下载进度 ${Math.floor(this.percent())}%`);
    }
    if (this.failures() > 0) {
      parts.push(`${this.failures()} 个失败任务`);
    }
    return parts.join('，');
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 2 }) {
        Image(this.chosen ? this.spec.activeIcon : this.spec.icon)
          .width(23)
          .height(23)
          .fillColor(this.ink())
          .draggable(false)
          .scale({ x: this.beat, y: this.beat })
          .animation({ curve: SPRING_POP })
        Text(this.spec.label)
          .fontSize(FONT_TINY)
          .fontWeight(this.chosen ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.ink())
          .maxLines(1)
          .maxFontScale(1.2)
      }
      .opacity(this.chosen ? 1 : 0.62)
      .animation({ duration: DUR_NORMAL, curve: EASE_OUT })

      if (this.failures() > 0) {
        Text(this.failures() > 99 ? '99+' : `${this.failures()}`)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_ON_ACCENT)
          .textAlign(TextAlign.Center)
          .maxFontScale(1)
          .constraintSize({ minWidth: 16, minHeight: 16 })
          .padding({ left: 4, right: 4 })
          .borderRadius(8)
          .backgroundColor(COLOR_ACCENT)
          .offset({ x: 15, y: -15 })
          .transition(POP)
      }
      if (this.percent() >= 0) {
        Progress({ value: this.percent(), total: 100, type: ProgressType.Linear })
          .width(34)
          .height(2)
          .color(this.onVideo ? COLOR_CYAN : COLOR_HEART)
          .backgroundColor(this.onVideo ? '#3DFFFFFF' : COLOR_BORDER)
          .offset({ y: 22 })
      }
    }
    .width('100%')
    .height(TAB_BAR_HEIGHT)
    .clickEffect(PRESS_ICON)
    .accessibilityGroup(true)
    .accessibilityText(this.spoken())
    .onClick(() => {
      this.onTap();
    })
  }
}
