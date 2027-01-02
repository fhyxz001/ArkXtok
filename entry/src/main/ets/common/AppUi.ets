/**
 * 窗口与前后台状态，由 EntryAbility 更新，界面只读。长度单位都是 vp。
 */
@ObservedV2
export class AppUi {
  @Trace foreground: boolean = true;
  /** 当前应使用深色外观（已结合主题设置与系统深浅色） */
  @Trace dark: boolean = true;
  @Trace windowWidth: number = 360;
  @Trace windowHeight: number = 780;
  @Trace landscape: boolean = false;
  /** 状态栏、挖孔与底部导航条的避让距离；隐藏系统栏后仍保留挖孔部分 */
  @Trace topInset: number = 0;
  @Trace bottomInset: number = 0;
  @Trace leftInset: number = 0;
  @Trace rightInset: number = 0;
  /** 应用锁遮罩是否应当显示；由 appLock 更新 */
  @Trace locked: boolean = false;
}

export const appUi: AppUi = new AppUi();