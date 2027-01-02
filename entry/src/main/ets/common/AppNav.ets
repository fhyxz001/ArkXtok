/**
 * 全局导航。Index.ets 用 Navigation(appNav.stack) 承载二级页面，
 * 页面由 resources/base/profile/route_map.json 的系统路由表注册，名称取自 Routes。
 */
import { PlayQueue } from '../service/PlayQueue';

/** Index.ets 里 Navigation 组件的 id；画中画靠它恢复到原来的页面 */
export const NAVIGATION_ID: string = 'arkxtok-navigation';

export enum MainTab {
  HOME = 0,
  DISCOVER = 1,
  DOWNLOADS = 2,
  LOCAL = 3,
  ME = 4
}

export class Routes {
  static readonly PLAYER: string = 'Player';
  static readonly SEARCH: string = 'Search';
  static readonly SETTINGS: string = 'Settings';
  static readonly PREFERENCES: string = 'Preferences';
  static readonly PROXY: string = 'Proxy';
  static readonly BACKUP: string = 'Backup';
  static readonly ABOUT: string = 'About';
  static readonly PLUGINS: string = 'Plugins';
  static readonly ALBUM: string = 'Album';
  static readonly AUTHOR: string = 'Author';
  static readonly RECORDS: string = 'Records';
  static readonly DUPLICATES: string = 'Duplicates';
  static readonly NAS: string = 'Nas';
  static readonly NAS_SETUP: string = 'NasSetup';
  static readonly NAS_ADVANCED: string = 'NasAdvanced';
  static readonly NAS_LIBRARY: string = 'NasLibrary';
  static readonly NAS_FILES: string = 'NasFiles';
  static readonly NAS_TASKS: string = 'NasTasks';
  static readonly NAS_UPLOAD: string = 'NasUpload';
}

/** Routes.PLAYER 的参数。打开播放器只需要传队列 */
export class PlayerParam {
  readonly queue: PlayQueue;
  /** 共享元素过渡用的封面标识；没有则为空字符串 */
  readonly transitionId: string;
  /** 第一条的起播毫秒数，例如从书签打开；-1 表示按续播策略 */
  readonly startMs: number;
  /** 封面宽高比，共享元素过渡按它落位；0 表示未知 */
  readonly coverRatio: number;

  constructor(queue: PlayQueue, transitionId: string = '', startMs: number = -1, coverRatio: number = 0) {
    this.queue = queue;
    this.transitionId = transitionId;
    this.startMs = startMs;
    this.coverRatio = coverRatio;
  }
}

/** Routes.SEARCH 的参数 */
export class SearchParam {
  readonly query: string;
  /** 从发现页进入时优先搜索当前列表 */
  readonly fromDiscovery: boolean;

  constructor(query: string = '', fromDiscovery: boolean = false) {
    this.query = query;
    this.fromDiscovery = fromDiscovery;
  }
}

/** 只需要一个标识的页面（Routes.ALBUM / AUTHOR / RECORDS 等） */
export class IdParam {
  readonly id: string;

  constructor(id: string) {
    this.id = id;
  }
}

@ObservedV2
export class AppNav {
  @Trace tab: MainTab = MainTab.HOME;
  /** 非首页页签要定位到的条目，例如下载中心里的某个任务；页面用完后清空 */
  @Trace focusId: string = '';
  /** 多选时隐藏底栏；切换页签会复位 */
  @Trace tabBarHidden: boolean = false;
  /** 首页清屏或横屏时收起底栏，由播放器写入 */
  @Trace immersive: boolean = false;
  /** 共享元素过渡需要在动画闭包里改路由栈；Index.ets 会注入 UIContext.animateTo */
  animate: (action: () => void) => void = (action: () => void): void => action();
  readonly stack: NavPathStack = new NavPathStack();

  /** 回到主页并切换底部页签 */
  switchTab(tab: MainTab, focusId: string = ''): void {
    this.focusId = focusId;
    this.tabBarHidden = false;
    this.stack.clear();
    this.tab = tab;
  }

  openPlayer(queue: PlayQueue, transitionId: string = '', startMs: number = -1, coverRatio: number = 0): void {
    const param: PlayerParam = new PlayerParam(queue, transitionId, startMs, coverRatio);
    if (transitionId.length === 0) {
      this.stack.pushPathByName(Routes.PLAYER, param);
    } else {
      this.animate((): void => this.stack.pushPathByName(Routes.PLAYER, param, false));
    }
  }

  /** shared 表示以共享元素过渡返回 */
  closePlayer(shared: boolean): void {
    if (shared) {
      this.animate((): void => {
        this.stack.pop(false);
      });
    } else {
      this.stack.pop();
    }
  }

  openSearch(param: SearchParam): void {
    this.stack.pushPathByName(Routes.SEARCH, param);
  }

  open(route: string): void {
    this.stack.pushPathByName(route, null);
  }

  openWithId(route: string, id: string): void {
    this.stack.pushPathByName(route, new IdParam(id));
  }

  /** 返回上一页；已在主页返回 false */
  back(): boolean {
    if (this.stack.size() === 0) {
      return false;
    }
    this.stack.pop();
    return true;
  }
}

export const appNav: AppNav = new AppNav();