/**
 * 播放与浏览偏好。枚举值与 Xtok 的枚举名一致，备份文件才能互通。
 * 纯逻辑，不依赖系统 Kit。
 */

export enum PlayMode {
  ONE = 'ONE',
  ORDERED = 'ORDERED',
  LIST = 'LIST',
  RANDOM = 'RANDOM'
}

export enum VideoFit {
  FIT = 'FIT',
  CROP = 'CROP',
  STRETCH = 'STRETCH',
  WIDE = 'WIDE',
  CLASSIC = 'CLASSIC'
}

export enum ResumePolicy {
  AUTO = 'AUTO',
  LONG_ONLY = 'LONG_ONLY',
  RESTART = 'RESTART'
}

export enum SeenFilter {
  ALL = 'ALL',
  FINISHED = 'FINISHED',
  WATCHED = 'WATCHED'
}

export enum SeenPeriod {
  SESSION = 'SESSION',
  DAY = 'DAY',
  WEEK = 'WEEK',
  MONTH = 'MONTH',
  ALWAYS = 'ALWAYS'
}

export enum AppTheme {
  NIGHT = 'NIGHT',
  LIGHT = 'LIGHT',
  SYSTEM = 'SYSTEM'
}

export enum PreviewPolicy {
  WIFI = 'WIFI',
  ALL = 'ALL',
  OFF = 'OFF'
}

/** 选项与界面文案，选择面板直接遍历 */
export interface Choice<T> {
  value: T;
  label: string;
}

export const PLAY_MODES: Choice<PlayMode>[] = [
  { value: PlayMode.ONE, label: '单个循环' },
  { value: PlayMode.ORDERED, label: '顺序播放' },
  { value: PlayMode.LIST, label: '列表循环' },
  { value: PlayMode.RANDOM, label: '随机播放' }
];

export const VIDEO_FITS: Choice<VideoFit>[] = [
  { value: VideoFit.FIT, label: '适应屏幕' },
  { value: VideoFit.CROP, label: '裁剪填满' },
  { value: VideoFit.STRETCH, label: '拉伸全屏' },
  { value: VideoFit.WIDE, label: '16:9' },
  { value: VideoFit.CLASSIC, label: '4:3' }
];

export const RESUME_POLICIES: Choice<ResumePolicy>[] = [
  { value: ResumePolicy.AUTO, label: '自动续播' },
  { value: ResumePolicy.LONG_ONLY, label: '仅 5 分钟以上' },
  { value: ResumePolicy.RESTART, label: '从头播放' }
];

export const SEEN_FILTERS: Choice<SeenFilter>[] = [
  { value: SeenFilter.ALL, label: '全部显示' },
  { value: SeenFilter.FINISHED, label: '隐藏已看完' },
  { value: SeenFilter.WATCHED, label: '隐藏已看过' }
];

export const SEEN_PERIODS: Choice<SeenPeriod>[] = [
  { value: SeenPeriod.SESSION, label: '本次使用' },
  { value: SeenPeriod.DAY, label: '24 小时' },
  { value: SeenPeriod.WEEK, label: '7 天' },
  { value: SeenPeriod.MONTH, label: '30 天' },
  { value: SeenPeriod.ALWAYS, label: '不限时间' }
];

export const APP_THEMES: Choice<AppTheme>[] = [
  { value: AppTheme.NIGHT, label: '深色' },
  { value: AppTheme.LIGHT, label: '浅色' },
  { value: AppTheme.SYSTEM, label: '跟随系统' }
];

export const PREVIEW_POLICIES: Choice<PreviewPolicy>[] = [
  { value: PreviewPolicy.WIFI, label: '仅 Wi-Fi 和本地' },
  { value: PreviewPolicy.ALL, label: '所有网络' },
  { value: PreviewPolicy.OFF, label: '关闭' }
];

export const PLAYBACK_SPEEDS: number[] = [0.5, 0.75, 1, 1.25, 1.5, 2];
export const HOLD_SPEEDS: number[] = [1.5, 2, 3];

export function choiceLabel<T>(choices: Choice<T>[], value: T): string {
  for (const choice of choices) {
    if (choice.value === value) {
      return choice.label;
    }
  }
  return '';
}

export interface PlayerPrefs {
  muted: boolean;
  mode: PlayMode;
  portraitFit: VideoFit;
  landscapeFit: VideoFit;
  seekGesture: boolean;
  brightnessGesture: boolean;
  volumeGesture: boolean;
  zoomGesture: boolean;
  /** 0.5 ~ 2 */
  sensitivity: number;
  playbackRate: number;
  resumePolicy: ResumePolicy;
  holdSpeed: number;
}

export function defaultPlayerPrefs(): PlayerPrefs {
  return {
    muted: false,
    mode: PlayMode.ONE,
    portraitFit: VideoFit.FIT,
    landscapeFit: VideoFit.FIT,
    seekGesture: true,
    brightnessGesture: true,
    volumeGesture: true,
    zoomGesture: true,
    sensitivity: 1,
    playbackRate: 1,
    resumePolicy: ResumePolicy.AUTO,
    holdSpeed: 2
  };
}

export function copyPlayerPrefs(p: PlayerPrefs): PlayerPrefs {
  return {
    muted: p.muted,
    mode: p.mode,
    portraitFit: p.portraitFit,
    landscapeFit: p.landscapeFit,
    seekGesture: p.seekGesture,
    brightnessGesture: p.brightnessGesture,
    volumeGesture: p.volumeGesture,
    zoomGesture: p.zoomGesture,
    sensitivity: p.sensitivity,
    playbackRate: p.playbackRate,
    resumePolicy: p.resumePolicy,
    holdSpeed: p.holdSpeed
  };
}

/** 播放结束后的下一个位置；-1 表示停下。random 取 [0, 1) */
export function nextPlayIndex(mode: PlayMode, index: number, size: number, random: number): number {
  if (index < 0 || index >= size) {
    return -1;
  }
  if (mode === PlayMode.ONE) {
    return index;
  }
  if (mode === PlayMode.ORDERED) {
    return index + 1 < size ? index + 1 : -1;
  }
  if (mode === PlayMode.LIST) {
    return (index + 1) % size;
  }
  if (size === 1) {
    return index;
  }
  return (index + 1 + Math.floor(random * (size - 1))) % size;
}
