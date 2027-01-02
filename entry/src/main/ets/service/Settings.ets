/**
 * 用户设置。读取直接用字段，修改必须走方法（会立即落盘）。
 */
import {
  APP_THEMES, AppTheme, Choice, copyPlayerPrefs, defaultPlayerPrefs, HOLD_SPEEDS, PLAY_MODES, PLAYBACK_SPEEDS,
  PlayerPrefs, PREVIEW_POLICIES, PreviewPolicy, RESUME_POLICIES, SEEN_FILTERS, SEEN_PERIODS, VIDEO_FITS
} from '../model/Prefs';
import { copyFilters, defaultFilters, FeedFilters, LocalOrder } from '../model/Feed';
import { asObject, JsonObject, readChoice, readCount, readFlag, readNumber, textList } from '../common/Json';
import { PrefStore } from '../data/Prefs';

function values<T>(choices: Choice<T>[]): T[] {
  return choices.map((choice: Choice<T>): T => choice.value);
}

/** 读取播放偏好，非法值回到默认；备份恢复也用它校验 */
export function readPlayerPrefs(source: JsonObject): PlayerPrefs {
  const base: PlayerPrefs = defaultPlayerPrefs();
  const rate: number = readNumber(source, 'playbackRate', base.playbackRate);
  const hold: number = readNumber(source, 'holdSpeed', base.holdSpeed);
  return {
    muted: readFlag(source, 'muted', base.muted),
    mode: readChoice(source, 'mode', values(PLAY_MODES), base.mode),
    portraitFit: readChoice(source, 'portraitFit', values(VIDEO_FITS), base.portraitFit),
    landscapeFit: readChoice(source, 'landscapeFit', values(VIDEO_FITS), base.landscapeFit),
    seekGesture: readFlag(source, 'seekGesture', base.seekGesture),
    brightnessGesture: readFlag(source, 'brightnessGesture', base.brightnessGesture),
    volumeGesture: readFlag(source, 'volumeGesture', base.volumeGesture),
    zoomGesture: readFlag(source, 'zoomGesture', base.zoomGesture),
    sensitivity: Math.max(0.5, Math.min(2, readNumber(source, 'sensitivity', base.sensitivity))),
    playbackRate: PLAYBACK_SPEEDS.includes(rate) ? rate : base.playbackRate,
    resumePolicy: readChoice(source, 'resumePolicy', values(RESUME_POLICIES), base.resumePolicy),
    holdSpeed: HOLD_SPEEDS.includes(hold) ? hold : base.holdSpeed
  };
}

function readFilters(source: JsonObject): FeedFilters {
  const base: FeedFilters = defaultFilters();
  const orders: LocalOrder[] = [LocalOrder.DEFAULT, LocalOrder.PLAYS, LocalOrder.FAVORITES, LocalOrder.NEWEST,
    LocalOrder.LONGEST, LocalOrder.SHORTEST];
  return {
    minDuration: readCount(source, 'minDuration', 0),
    onlyUndownloaded: readFlag(source, 'onlyUndownloaded', false),
    onlyFollowed: readFlag(source, 'onlyFollowed', false),
    showHidden: false,
    seenFilter: readChoice(source, 'seenFilter', values(SEEN_FILTERS), base.seenFilter),
    seenPeriod: readChoice(source, 'seenPeriod', values(SEEN_PERIODS), base.seenPeriod),
    order: readChoice(source, 'order', orders, base.order),
    author: ''
  };
}

@ObservedV2
export class Settings {
  @Trace player: PlayerPrefs = defaultPlayerPrefs();
  @Trace theme: AppTheme = AppTheme.NIGHT;
  /** 长按封面动态预览 */
  @Trace previews: PreviewPolicy = PreviewPolicy.WIFI;
  /** 启用应用锁。开关请调用 appLock.setEnabled() */
  @Trace appLock: boolean = false;
  /** 隐私窗口：禁止截屏，并在最近任务里隐藏画面 */
  @Trace privacyWindow: boolean = false;
  /** 仅 Wi-Fi 时下载和预加载，不影响手动播放 */
  @Trace wifiOnly: boolean = false;
  /** 无痕：不记录历史、搜索、推荐与同步。重启后自动关闭 */
  @Trace incognito: boolean = false;
  /** 关闭后观看记录只在本次使用有效 */
  @Trace keepHistory: boolean = true;
  /** 可派单的视频默认下载到 NAS */
  @Trace nasPreferred: boolean = false;
  /** 发现页筛选，跨启动保留 */
  @Trace filters: FeedFilters = defaultFilters();
  @Trace private flags: string[] = [];
  private readonly store: PrefStore = new PrefStore('arkxtok_settings');
  private readonly listeners: (() => void)[] = [];

  /** 启动时调用一次 */
  load(): void {
    const player: JsonObject | null = asObject(this.store.json('player'));
    const filters: JsonObject | null = asObject(this.store.json('filters'));
    const look: JsonObject = {};
    look['theme'] = this.store.text('theme', '');
    look['previews'] = this.store.text('previews', '');
    this.player = player === null ? defaultPlayerPrefs() : readPlayerPrefs(player);
    this.filters = filters === null ? defaultFilters() : readFilters(filters);
    this.theme = readChoice(look, 'theme', values(APP_THEMES), AppTheme.NIGHT);
    this.previews = readChoice(look, 'previews', values(PREVIEW_POLICIES), PreviewPolicy.WIFI);
    this.appLock = this.store.flag('appLock', false);
    this.privacyWindow = this.store.flag('privacyWindow', false);
    this.wifiOnly = this.store.flag('wifiOnly', false);
    this.keepHistory = this.store.flag('keepHistory', true);
    this.nasPreferred = this.store.flag('nasPreferred', false);
    this.flags = textList(this.store.json('flags'));
  }

  /** 服务之间联动用：任一设置变化后回调 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  updatePlayer(next: PlayerPrefs): void {
    this.player = copyPlayerPrefs(next);
    this.write('player', JSON.stringify(this.player));
  }

  setTheme(value: AppTheme): void {
    this.theme = value;
    this.write('theme', value);
  }

  setPreviews(value: PreviewPolicy): void {
    this.previews = value;
    this.write('previews', value);
  }

  setPrivacyWindow(value: boolean): void {
    this.privacyWindow = value;
    this.write('privacyWindow', value);
  }

  setWifiOnly(value: boolean): void {
    this.wifiOnly = value;
    this.write('wifiOnly', value);
  }

  /** 不落盘，重启后自动关闭 */
  setIncognito(value: boolean): void {
    this.incognito = value;
    this.notify();
  }

  /** 关闭时会清除已保存的观看记录，界面要先确认 */
  setKeepHistory(value: boolean): void {
    this.keepHistory = value;
    this.write('keepHistory', value);
  }

  setNasPreferred(value: boolean): void {
    this.nasPreferred = value;
    this.write('nasPreferred', value);
  }

  /** 供 feeds 与 appLock 使用，界面不要直接调用 */
  saveFilters(next: FeedFilters): void {
    this.filters = copyFilters(next);
    this.write('filters', JSON.stringify(this.filters));
  }

  saveAppLock(value: boolean): void {
    this.appLock = value;
    this.write('appLock', value);
  }

  /** 一次性提示是否已看过，例如手势引导。name 由界面自定 */
  isShown(name: string): boolean {
    return this.flags.includes(name);
  }

  markShown(name: string): void {
    if (!this.flags.includes(name)) {
      this.flags = this.flags.concat([name]);
      this.write('flags', JSON.stringify(this.flags));
    }
  }

  private write(key: string, value: string | boolean): void {
    this.store.put(key, value);
    this.store.save();
    this.notify();
  }

  private notify(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }
}

export const settings: Settings = new Settings();