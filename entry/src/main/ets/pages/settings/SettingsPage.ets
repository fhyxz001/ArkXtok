import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import {
  APP_THEMES,
  AppTheme,
  Choice,
  choiceLabel,
  copyPlayerPrefs,
  HOLD_SPEEDS,
  PlayerPrefs,
  PREVIEW_POLICIES,
  PreviewPolicy,
  RESUME_POLICIES,
  ResumePolicy
} from '../../model/Prefs';
import { appLock } from '../../service/AppLock';
import { MediaCache, mediaCache } from '../../service/MediaCache';
import { nasFiles } from '../../service/NasFiles';
import { nasHub } from '../../service/NasHub';
import { nasServer } from '../../service/NasServer';
import { ProxyScheme, proxy } from '../../service/Proxy';
import { Settings, settings } from '../../service/Settings';
import { sources } from '../../service/Sources';
import { systemBridge } from '../../service/SystemBridge';
import { watchHistory } from '../../service/WatchHistory';
import { effectiveSpeed, supportsSpeed } from '../../components/player/VideoEngine';
import { COLOR_BG, COLOR_DANGER, PAGE_GUTTER } from '../../components/Theme';
import { ChipGroup, ChipOption } from '../../components/ui/Chips';
import { confirmAction } from '../../components/ui/Dialogs';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, ChoiceRow, NoteText, SettingsGroup, SwitchRow } from '../../components/ui/Rows';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_RESUME: string = 'resume';
const SHEET_THEME: string = 'theme';
const SHEET_PREVIEW: string = 'preview';
const SHEET_GESTURE: string = 'gesture';

const SENSITIVITY: ChipOption[] = [
  { id: '0.6', label: '低' },
  { id: '1', label: '标准' },
  { id: '1.5', label: '高' }
];

function holdOptions(): ChipOption[] {
  const options: ChipOption[] = [];
  for (const speed of HOLD_SPEEDS.filter((rate: number): boolean => supportsSpeed(rate))) {
    options.push({ id: `${speed}`, label: `${speed}×` });
  }
  return options;
}

const HOLDS: ChipOption[] = holdOptions();

@Builder
export function SettingsBuilder() {
  SettingsPage()
}

@ComponentV2
struct SettingsPage {
  @Local private store: Settings = settings;
  @Local private cache: MediaCache = mediaCache;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private offline: number = 0;

  aboutToAppear(): void {
    this.measure();
    this.offline = nasFiles.offlineVideos().length;
  }

  private async measure(): Promise<void> {
    try {
      await mediaCache.measure();
    } catch (e) {
      // 算不出大小时只是不显示数字。
    }
  }

  private edit(change: (next: PlayerPrefs) => void): void {
    const next: PlayerPrefs = copyPlayerPrefs(this.store.player);
    change(next);
    settings.updatePlayer(next);
  }

  private cacheText(): string {
    if (this.cache.clearing) {
      return '清理中';
    }
    if (this.cache.size < 0) {
      return '计算中';
    }
    const size: string = formatSize(this.cache.size);
    return size.length > 0 ? size : '0 B';
  }

  private proxyText(): string {
    const scheme: ProxyScheme | null = proxy.enabled ? proxy.current() : null;
    return scheme === null ? '直连' : scheme.name;
  }

  private nasText(): string {
    if (nasHub.profile === null) {
      return '未设置';
    }
    return nasServer.online ? '已连接' : nasHub.profile.host;
  }

  private clearCache(): void {
    confirmAction(this.getUIContext(), {
      title: '清除缓存？',
      message: '清理预加载的视频、封面和缩略图，不影响下载的视频、离线副本和喜欢。',
      actionLabel: '清除',
      danger: true
    }, () => {
      mediaCache.clear().then(() => {
        notices.show('缓存已清除');
        this.measure();
      }).catch((e: Error) => {
        notices.show(errorText(e, '清除失败，请重试'));
      });
    });
  }

  private clearOffline(): void {
    confirmAction(this.getUIContext(), {
      title: `移除 ${this.offline} 个离线视频？`,
      message: '只释放手机空间，不会删除 NAS 上的文件。',
      actionLabel: '移除',
      danger: true
    }, () => {
      nasFiles.removeOffline(nasFiles.offlineVideos()).then(() => {
        notices.show('离线视频已移除');
        this.offline = nasFiles.offlineVideos().length;
      }).catch((e: Error) => {
        notices.show(errorText(e, '移除失败，请重试'));
      });
    });
  }

  private keepHistory(next: boolean): void {
    if (next) {
      settings.setKeepHistory(true);
      return;
    }
    confirmAction(this.getUIContext(), {
      title: '改为仅本次使用？',
      message: '会清除已保存的观看历史、续播进度和已看记录，重启后不再保留。喜欢和下载的视频不受影响。',
      actionLabel: '确认清除',
      danger: true
    }, () => {
      settings.setKeepHistory(false);
    });
  }

  private async setLock(next: boolean): Promise<void> {
    try {
      if (await appLock.setEnabled(next)) {
        notices.show(next ? '应用锁已开启' : '应用锁已关闭');
      } else {
        // 用户自己取消时 error 为空，不提示。
        notices.show(appLock.error);
      }
    } catch (e) {
      notices.show(errorText(e, '无法更改应用锁'));
    }
  }

  @Builder
  gestureSheet() {
    SheetBody({ title: '播放手势' }) {
      SwitchRow({
        label: '左右滑动快进、快退',
        checked: this.store.player.seekGesture,
        onToggle: (next: boolean) => {
          this.edit((prefs: PlayerPrefs) => {
            prefs.seekGesture = next;
          });
        }
      })
      SwitchRow({
        label: '左侧上下滑动调亮度',
        note: '全屏播放时可用',
        checked: this.store.player.brightnessGesture,
        onToggle: (next: boolean) => {
          this.edit((prefs: PlayerPrefs) => {
            prefs.brightnessGesture = next;
          });
        }
      })
      SwitchRow({
        label: '右侧上下滑动调音量',
        note: '全屏播放时可用',
        checked: this.store.player.volumeGesture,
        onToggle: (next: boolean) => {
          this.edit((prefs: PlayerPrefs) => {
            prefs.volumeGesture = next;
          });
        }
      })
      SwitchRow({
        label: '双指缩放画面',
        checked: this.store.player.zoomGesture,
        onToggle: (next: boolean) => {
          this.edit((prefs: PlayerPrefs) => {
            prefs.zoomGesture = next;
          });
        }
      })
      Column() {
        ChipGroup({
          title: '滑动灵敏度',
          options: SENSITIVITY,
          activeIds: [`${this.store.player.sensitivity}`],
          onPick: (id: string) => {
            this.edit((prefs: PlayerPrefs) => {
              prefs.sensitivity = Number(id);
            });
          }
        })
        ChipGroup({
          title: '长按倍速',
          options: HOLDS,
          activeIds: [`${effectiveSpeed(this.store.player.holdSpeed)}`],
          onPick: (id: string) => {
            this.edit((prefs: PlayerPrefs) => {
              prefs.holdSpeed = Number(id);
            });
          }
        })
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      NoteText({ text: '单击暂停，双击点赞，上下滑动切换视频。' })
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_RESUME) {
      SheetBody({ title: '再次打开视频时' }) {
        ForEach(RESUME_POLICIES, (choice: Choice<ResumePolicy>) => {
          ChoiceRow({
            label: choice.label,
            chosen: this.store.player.resumePolicy === choice.value,
            onPick: () => {
              this.sheet.hide();
              this.edit((prefs: PlayerPrefs) => {
                prefs.resumePolicy = choice.value;
              });
            }
          })
        }, (choice: Choice<ResumePolicy>) => choice.value)
      }
    } else if (this.sheet.kind === SHEET_THEME) {
      SheetBody({ title: '主题' }) {
        ForEach(APP_THEMES, (choice: Choice<AppTheme>) => {
          ChoiceRow({
            label: choice.label,
            chosen: this.store.theme === choice.value,
            onPick: () => {
              this.sheet.hide();
              settings.setTheme(choice.value);
            }
          })
        }, (choice: Choice<AppTheme>) => choice.value)
      }
    } else if (this.sheet.kind === SHEET_PREVIEW) {
      SheetBody({ title: '封面动态预览', note: '长按封面静音预览，左右滑动可以快进' }) {
        ForEach(PREVIEW_POLICIES, (choice: Choice<PreviewPolicy>) => {
          ChoiceRow({
            label: choice.label,
            chosen: this.store.previews === choice.value,
            onPick: () => {
              this.sheet.hide();
              settings.setPreviews(choice.value);
            }
          })
        }, (choice: Choice<PreviewPolicy>) => choice.value)
      }
    } else if (this.sheet.kind === SHEET_GESTURE) {
      this.gestureSheet()
    }
  }

  @Builder
  groups() {
    SettingsGroup({ title: '播放' }) {
      ActionRow({
        icon: $r('app.media.ic_replay'),
        label: '再次打开视频时',
        detail: choiceLabel(RESUME_POLICIES, this.store.player.resumePolicy),
        arrow: true,
        onTap: () => {
          this.sheet.show(SHEET_RESUME);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_speed'),
        label: '手势与倍速',
        detail: `长按 ${effectiveSpeed(this.store.player.holdSpeed)}×`,
        arrow: true,
        onTap: () => {
          this.sheet.show(SHEET_GESTURE);
        }
      })
    }
    SettingsGroup({ title: '内容' }) {
      ActionRow({
        icon: $r('app.media.ic_plugin'),
        label: '数据源',
        detail: `${sources.list.length} 个`,
        arrow: true,
        onTap: () => {
          appNav.open(Routes.PLUGINS);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_sparkle'),
        label: '推荐偏好',
        arrow: true,
        onTap: () => {
          appNav.open(Routes.PREFERENCES);
        }
      })
    }
    SettingsGroup({ title: '外观' }) {
      ActionRow({
        icon: $r('app.media.ic_palette'),
        label: '主题',
        detail: choiceLabel(APP_THEMES, this.store.theme),
        arrow: true,
        onTap: () => {
          this.sheet.show(SHEET_THEME);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_slides'),
        label: '封面动态预览',
        detail: choiceLabel(PREVIEW_POLICIES, this.store.previews),
        arrow: true,
        onTap: () => {
          this.sheet.show(SHEET_PREVIEW);
        }
      })
    }
    SettingsGroup({ title: '隐私' }) {
      SwitchRow({
        icon: $r('app.media.ic_incognito'),
        label: '无痕模式',
        note: '不记录历史、搜索、推荐和同步，重启后自动关闭',
        checked: this.store.incognito,
        onToggle: (next: boolean) => {
          settings.setIncognito(next);
        }
      })
      SwitchRow({
        icon: $r('app.media.ic_history'),
        label: '保留观看历史',
        note: this.store.keepHistory ? '保存在这台手机，下次接着看' : '仅本次使用，重启后清空',
        checked: this.store.keepHistory,
        onToggle: (next: boolean) => {
          this.keepHistory(next);
        }
      })
      if (watchHistory.storageError) {
        NoteText({ text: '观看记录读写失败，请检查手机存储空间。', ink: COLOR_DANGER })
      }
      if (appLock.available() || this.store.appLock) {
        SwitchRow({
          icon: $r('app.media.ic_lock'),
          label: '应用锁',
          note: '打开应用时验证指纹、人脸或锁屏密码',
          checked: this.store.appLock,
          onToggle: (next: boolean) => {
            this.setLock(next);
          }
        })
      }
      SwitchRow({
        icon: $r('app.media.ic_shield'),
        label: '隐私窗口',
        note: '禁止截屏，并在最近任务里隐藏画面',
        checked: this.store.privacyWindow,
        onToggle: (next: boolean) => {
          settings.setPrivacyWindow(next);
        }
      })
    }
    SettingsGroup({ title: '网络与 NAS' }) {
      SwitchRow({
        icon: $r('app.media.ic_wifi'),
        label: '仅 Wi-Fi 时下载和预加载',
        note: '不影响手动播放',
        checked: this.store.wifiOnly,
        onToggle: (next: boolean) => {
          settings.setWifiOnly(next);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_globe'),
        label: '代理',
        detail: this.proxyText(),
        arrow: true,
        onTap: () => {
          appNav.open(Routes.PROXY);
        }
      })
      ActionRow({
        icon: $r('app.media.ic_nas'),
        label: '我的 NAS',
        detail: this.nasText(),
        arrow: true,
        onTap: () => {
          appNav.open(nasHub.profile === null ? Routes.NAS_SETUP : Routes.NAS);
        }
      })
    }
    SettingsGroup({ title: '存储' }) {
      ActionRow({
        icon: $r('app.media.ic_clean'),
        label: '清除缓存',
        detail: this.cacheText(),
        usable: !this.cache.clearing,
        onTap: () => {
          this.clearCache();
        }
      })
      if (this.offline > 0) {
        ActionRow({
          icon: $r('app.media.ic_offline'),
          label: '移除 NAS 离线视频',
          detail: `${this.offline} 个`,
          onTap: () => {
            this.clearOffline();
          }
        })
      }
      ActionRow({
        icon: $r('app.media.ic_database'),
        label: '备份与恢复',
        arrow: true,
        onTap: () => {
          appNav.open(Routes.BACKUP);
        }
      })
    }
    SettingsGroup({}) {
      ActionRow({
        icon: $r('app.media.ic_info'),
        label: '关于',
        detail: systemBridge.versionName(),
        arrow: true,
        onTap: () => {
          appNav.open(Routes.ABOUT);
        }
      })
    }
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '设置' })
        Scroll() {
          Column({ space: 12 }) {
            this.groups()
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 6, bottom: appUi.bottomInset + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
