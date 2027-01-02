import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { formatRelativeSeconds, formatSize } from '../../common/Format';
import { notices } from '../../common/Notices';
import { NasConnection, NasFeature, NasServiceKind, ProbeStatus } from '../../model/Nas';
import { NasFiles, nasFiles } from '../../service/NasFiles';
import { NasHub, nasHub } from '../../service/NasHub';
import { NasServer, nasServer } from '../../service/NasServer';
import { settings } from '../../service/Settings';
import { Sync, sync } from '../../service/Sync';
import { AccountForm } from '../../components/nas/AccountForm';
import { PairCode } from '../../components/nas/PairCode';
import { scanText } from '../../components/nas/ScanCode';
import { serviceOf, ServiceList } from '../../components/nas/ServiceList';
import { DuoLoading } from '../../components/motion/DuoLoading';
import { Haptics } from '../../components/motion/Haptics';
import { PRESS_CARD, RISE, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_BG,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_FEEDBACK,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TITLE,
  FONT_TITLE_LARGE,
  PAGE_GUTTER,
  RADIUS_CARD
} from '../../components/Theme';
import { PrimaryButton, TextAction, ToolButton } from '../../components/ui/Buttons';
import { confirmAction } from '../../components/ui/Dialogs';
import { EmptyView } from '../../components/ui/EmptyView';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ProgressLine } from '../../components/ui/ProgressLine';
import { ActionRow, NoteText, SettingsGroup, SwitchRow } from '../../components/ui/Rows';
import { SheetBody, SheetHost, sheetOptions } from '../../components/ui/Sheets';

const SHEET_MENU: string = 'menu';
const SHEET_ACCOUNT: string = 'account';
const SHEET_PAIR: string = 'pair';
const SHEET_RENAME: string = 'rename';

@Builder
export function NasBuilder() {
  NasPage()
}

/** 大图标入口 */
@ComponentV2
struct EntryCard {
  @Param @Require icon: Resource;
  @Param label: string = '';
  @Param detail: string = '';
  @Param order: number = 0;
  @Event onTap: () => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Image(this.icon)
        .width(26)
        .height(26)
        .fillColor(COLOR_ACCENT_INK)
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_INK)
          .maxLines(1)
        Text(this.detail)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 70 })
    .padding({ left: 14, right: 10, top: 12, bottom: 12 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .transition(staggerRise(this.order))
    .accessibilityGroup(true)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 我的 NAS：状态、入口与设置 */
@ComponentV2
struct NasPage {
  @Local private hub: NasHub = nasHub;
  @Local private server: NasServer = nasServer;
  @Local private files: NasFiles = nasFiles;
  @Local private syncer: Sync = sync;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private pulling: boolean = false;
  @Local private starting: boolean = false;
  @Local private name: string = '';

  aboutToAppear(): void {
    this.refreshStatus();
  }

  @Monitor('server.paired')
  onPaired(): void {
    this.refreshStatus();
  }

  private async refreshStatus(): Promise<void> {
    if (!nasServer.paired) {
      return;
    }
    try {
      await nasServer.loadStatus();
      await nasServer.refreshTasks();
    } catch (e) {
      // 失败原因由 statusError / tasksError 显示。
    }
  }

  private async pull(): Promise<void> {
    this.pulling = true;
    try {
      await nasHub.probe();
      await this.refreshStatus();
    } catch (e) {
      notices.show(errorText(e, '检测失败，请检查 Wi-Fi'));
    } finally {
      this.pulling = false;
    }
  }

  private async runNow(): Promise<void> {
    this.starting = true;
    try {
      await nasServer.runNow();
      notices.show('NAS 已开始执行定时下载');
      await nasServer.loadStatus();
    } catch (e) {
      notices.show(errorText(e, '无法启动，请稍后再试'));
    } finally {
      this.starting = false;
    }
  }

  private async scanCode(): Promise<void> {
    const text: string = await scanText(this.getUIContext().getHostContext());
    if (text.length > 0) {
      const request = nasHub.parsePairLink(text);
      if (request === null) {
        notices.show('这不是 NAS 的配对二维码');
      } else {
        nasHub.pendingPair = request;
      }
    }
  }

  private async rename(): Promise<void> {
    try {
      await nasHub.rename(this.name.trim());
      this.sheet.hide();
    } catch (e) {
      notices.show(errorText(e, '保存失败，请重试'));
    }
  }

  private unpair(): void {
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: '解除配对？',
      message: '手机将不能再派发下载和浏览媒体库。地址和文件账号会保留。',
      actionLabel: '解除配对',
      danger: true
    }, () => {
      nasHub.unpair().catch((e: Error) => {
        notices.show(errorText(e, '解除失败，请重试'));
      });
    });
  }

  private forget(): void {
    this.sheet.hide();
    confirmAction(this.getUIContext(), {
      title: '移除这台 NAS？',
      message: '会删除地址、账号、密码和配对信息。NAS 上的文件不受影响，离线副本可在存储设置里清理。',
      actionLabel: '移除',
      danger: true
    }, () => {
      nasHub.forget().then(() => {
        appNav.back();
      }).catch((e: Error) => {
        notices.show(errorText(e, '移除失败，请重试'));
      });
    });
  }

  private runText(): string {
    if (this.server.status === null) {
      return '';
    }
    if (this.server.status.schedulerRunning) {
      return this.server.status.progressTotal > 0 ?
        `正在执行定时下载 ${this.server.status.progressDone} / ${this.server.status.progressTotal}` : '正在执行定时下载';
    }
    const last: string = formatRelativeSeconds(this.server.status.lastRunAt, Date.now());
    const parts: string[] = [this.server.status.schedulerEnabled ? '定时下载已开启' : '定时下载已关闭'];
    if (last.length > 0) {
      parts.push(`上次 ${last}`);
    }
    return parts.join(' · ');
  }

  private diskUsed(): number {
    return this.server.status !== null && this.server.status.diskTotal > 0 && this.server.status.diskFree >= 0 ?
      1 - this.server.status.diskFree / this.server.status.diskTotal : -1;
  }

  private libraryText(): string {
    if (this.server.status === null || this.server.status.libraryCount < 0) {
      return '在手机上直接看';
    }
    const size: string = formatSize(this.server.status.librarySize);
    return `${this.server.status.libraryCount} 个${size.length > 0 ? ` · ${size}` : ''}`;
  }

  private taskText(): string {
    const active: number = this.server.counts.pending + this.server.counts.running;
    if (active > 0) {
      return `${active} 个进行中`;
    }
    return this.server.counts.failed > 0 ? `${this.server.counts.failed} 个失败` : '没有进行中的任务';
  }

  private fileText(): string {
    return this.files.connections.map((item: NasConnection): string => item.label).join(' / ');
  }

  private canUpload(): boolean {
    return this.files.connections.some((item: NasConnection): boolean => item.canUpload);
  }

  private archiveText(): string {
    if (this.files.archiveKey.length === 0) {
      return '未开启';
    }
    return this.files.archivePending > 0 ? `${this.files.archivePending} 个待传` : '已开启';
  }

  private accountNeeded(): boolean {
    const dav = serviceOf(NasServiceKind.WEBDAV);
    const list = serviceOf(NasServiceKind.OPENLIST);
    return (dav !== null && (dav.status === ProbeStatus.NEED_AUTH || dav.status === ProbeStatus.AUTH_FAILED)) ||
      (list !== null && (list.status === ProbeStatus.NEED_AUTH || list.status === ProbeStatus.AUTH_FAILED));
  }

  // —— 界面 ——

  @Builder
  head() {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(this.hub.profile === null ? '' : this.hub.profile.name)
          .fontSize(FONT_TITLE_LARGE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Row()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.server.online ? COLOR_FEEDBACK : COLOR_FAINT)
          Text(`${this.hub.profile === null ? '' : this.hub.profile.host} · ${this.hub.probing ? '正在检测' :
            (this.server.online ? '在线' : (this.server.paired ? '连接不上' : '未配对'))}`)
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      TextAction({
        label: this.hub.probing ? '检测中' : '重新检测',
        usable: !this.hub.probing && !this.pulling,
        onTap: () => {
          this.pull();
        }
      })
    }
    .width('100%')
    .padding({ left: 4, top: 4 })
  }

  @Builder
  statusCard() {
    Column({ space: 12 }) {
      Row() {
        Text(this.runText())
          .fontSize(FONT_LABEL)
          .lineHeight(20)
          .fontColor(COLOR_INK)
          .layoutWeight(1)
        if (this.server.has(NasFeature.RUN_NOW) && this.server.status !== null &&
          !this.server.status.schedulerRunning) {
          TextAction({
            label: this.starting ? '启动中' : '立即执行',
            usable: !this.starting,
            onTap: () => {
              this.runNow();
            }
          })
        }
      }
      .width('100%')

      if (this.server.status !== null && this.server.status.schedulerRunning &&
        this.server.status.progressTotal > 0) {
        ProgressLine({ value: this.server.status.progressDone / this.server.status.progressTotal })
      }
      if (this.diskUsed() >= 0 && this.server.status !== null) {
        ProgressLine({ value: this.diskUsed(), ink: this.diskUsed() > 0.92 ? COLOR_DANGER : COLOR_FEEDBACK, thickness: 5 })
        Text(`剩余 ${formatSize(this.server.status.diskFree)}，共 ${formatSize(this.server.status.diskTotal)}`)
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 8, top: 10, bottom: 14 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .transition(RISE)
  }

  @Builder
  entries() {
    Column({ space: 8 }) {
      if (this.server.paired) {
        Row({ space: 8 }) {
          if (this.server.has(NasFeature.LIBRARY)) {
            EntryCard({
              icon: $r('app.media.ic_film'),
              label: '媒体库',
              detail: this.libraryText(),
              order: 0,
              onTap: () => {
                appNav.open(Routes.NAS_LIBRARY);
              }
            })
              .layoutWeight(1)
          }
          EntryCard({
            icon: $r('app.media.ic_cloud_down'),
            label: '下载任务',
            detail: this.taskText(),
            order: 1,
            onTap: () => {
              appNav.open(Routes.NAS_TASKS);
            }
          })
            .layoutWeight(1)
        }
        .width('100%')
      }
      if (this.files.connections.length > 0) {
        Row({ space: 8 }) {
          EntryCard({
            icon: $r('app.media.ic_folder'),
            label: '文件',
            detail: this.fileText(),
            order: 2,
            onTap: () => {
              appNav.open(Routes.NAS_FILES);
            }
          })
            .layoutWeight(1)
          if (this.canUpload()) {
            EntryCard({
              icon: $r('app.media.ic_cloud_up'),
              label: '上传',
              detail: '手机视频传到 NAS',
              order: 3,
              onTap: () => {
                appNav.open(Routes.NAS_UPLOAD);
              }
            })
              .layoutWeight(1)
          }
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  pairCard() {
    Column({ space: 14 }) {
      Row() {
        Text('配对后才能代下载')
          .fontSize(FONT_TITLE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .layoutWeight(1)
        ToolButton({
          icon: $r('app.media.ic_scan'),
          label: '扫码配对',
          onTap: () => {
            this.scanCode();
          }
        })
      }
      .width('100%')

      PairCode({
        onPaired: () => {
          notices.show('配对成功');
        }
      })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 16 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .transition(RISE)
  }

  @Builder
  options() {
    SettingsGroup({ title: '服务' }) {
      ServiceList({
        tappable: true,
        onPick: (kind: NasServiceKind) => {
          appNav.openWithId(Routes.NAS_ADVANCED, kind);
        }
      })
    }
    SettingsGroup({ title: '使用方式' }) {
      if (this.server.paired) {
        SwitchRow({
          icon: $r('app.media.ic_cloud_down'),
          label: '默认下载到 NAS',
          note: '点下载时优先交给 NAS，菜单里仍可选到手机',
          checked: settings.nasPreferred,
          onToggle: (next: boolean) => {
            settings.setNasPreferred(next);
          }
        })
      }
      if (this.syncer.available()) {
        SwitchRow({
          icon: $r('app.media.ic_sync'),
          label: '多设备同步',
          note: this.syncNote(),
          checked: this.syncer.enabled,
          onToggle: (next: boolean) => {
            sync.setEnabled(next);
          }
        })
        if (this.syncer.enabled) {
          ActionRow({
            icon: $r('app.media.ic_refresh'),
            label: '立即同步',
            busy: this.syncer.running,
            onTap: () => {
              this.syncNow();
            }
          })
        }
      }
      if (this.canUpload()) {
        ActionRow({
          icon: $r('app.media.ic_archive'),
          label: '自动归档',
          note: '下载到手机的视频自动传一份到 NAS 文件夹',
          detail: this.archiveText(),
          arrow: true,
          onTap: () => {
            appNav.open(Routes.NAS_FILES);
          }
        })
      }
      ActionRow({
        icon: $r('app.media.ic_key'),
        label: 'NAS 账号',
        note: 'WebDAV 与 OpenList 共用',
        detail: this.hub.profile === null || this.hub.profile.username.length === 0 ? '未填写' :
          this.hub.profile.username,
        arrow: true,
        onTap: () => {
          this.sheet.show(SHEET_ACCOUNT);
        }
      })
    }
  }

  private syncNote(): string {
    if (this.syncer.error.length > 0) {
      return this.syncer.error;
    }
    if (settings.incognito) {
      return '无痕模式下暂停同步';
    }
    const last: string = formatRelativeSeconds(this.syncer.lastSyncAt, Date.now());
    if (!this.syncer.enabled) {
      return '喜欢、续播、稍后再看和关注，经你的 NAS 同步。关闭时仍会接收网页后台发来的视频，但不会上传';
    }
    return last.length > 0 ? `上次同步 ${last}` : '开启后会自动同步';
  }

  private async syncNow(): Promise<void> {
    if (settings.incognito) {
      notices.show('无痕模式下不会同步');
      return;
    }
    try {
      await sync.syncNow();
      notices.show('同步完成');
    } catch (e) {
      notices.show(errorText(e, '同步失败，请重试'));
    }
  }

  @Builder
  sheetContent() {
    if (this.sheet.kind === SHEET_MENU) {
      SheetBody({ title: this.hub.profile === null ? '' : this.hub.profile.name }) {
        ActionRow({
          icon: $r('app.media.ic_wifi'),
          label: '更换地址',
          note: '改 IP 后，全部服务一起更新，历史和离线缓存保留',
          onTap: () => {
            this.sheet.hide();
            appNav.open(Routes.NAS_SETUP);
          }
        })
        ActionRow({
          icon: $r('app.media.ic_edit'),
          label: '重命名',
          onTap: () => {
            this.name = this.hub.profile === null ? '' : this.hub.profile.name;
            this.sheet.show(SHEET_RENAME);
          }
        })
        ActionRow({
          icon: $r('app.media.ic_tune'),
          label: '高级设置',
          note: '单独修改端口、HTTPS、路径和账号',
          onTap: () => {
            this.sheet.hide();
            appNav.open(Routes.NAS_ADVANCED);
          }
        })
        if (this.server.paired) {
          ActionRow({
            icon: $r('app.media.ic_eject'),
            label: '解除配对',
            ink: COLOR_DANGER,
            onTap: () => {
              this.unpair();
            }
          })
        }
        ActionRow({
          icon: $r('app.media.ic_trash'),
          label: '移除这台 NAS',
          ink: COLOR_DANGER,
          onTap: () => {
            this.forget();
          }
        })
      }
    } else if (this.sheet.kind === SHEET_ACCOUNT) {
      SheetBody({ title: 'NAS 账号', note: 'WebDAV 与 OpenList 共用，填一次就好' }) {
        Column() {
          AccountForm({
            onSaved: () => {
              this.sheet.hide();
              notices.show('账号已保存');
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
        if (this.hub.hasPassword) {
          ActionRow({
            icon: $r('app.media.ic_clean'),
            label: '忘记密码',
            note: '只清除保存在手机里的密码',
            onTap: () => {
              nasHub.clearPassword().then(() => {
                notices.show('已清除保存的密码');
              }).catch((e: Error) => {
                notices.show(errorText(e, '清除失败，请重试'));
              });
            }
          })
        }
      }
    } else if (this.sheet.kind === SHEET_RENAME) {
      SheetBody({ title: '重命名' }) {
        Column({ space: 16 }) {
          FormField({
            label: 'NAS 名称',
            value: this.name,
            limit: 40,
            onInput: (value: string) => {
              this.name = value;
            },
            onDone: () => {
              this.rename();
            }
          })
          PrimaryButton({
            label: '保存',
            usable: this.name.trim().length > 0,
            onTap: () => {
              this.rename();
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      }
    } else if (this.sheet.kind === SHEET_PAIR) {
      SheetBody({ title: '重新配对' }) {
        Column() {
          PairCode({
            onPaired: () => {
              this.sheet.hide();
              notices.show('配对成功');
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
      }
    }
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

  @Builder
  body() {
    Refresh({ refreshing: this.pulling, builder: this.pullHead() }) {
      Scroll() {
        Column({ space: 12 }) {
          this.head()
          if (this.server.paired && this.server.statusError.length > 0) {
            Column() {
              ActionRow({
                icon: $r('app.media.ic_warning'),
                label: this.server.statusError,
                note: '如果配对已失效，请重新配对',
                ink: COLOR_DANGER,
                detail: '重新配对',
                onTap: () => {
                  this.sheet.show(SHEET_PAIR);
                }
              })
            }
            .width('100%')
            .backgroundColor(COLOR_CARD)
            .borderRadius(RADIUS_CARD)
            .clip(true)
          } else if (this.server.paired && this.server.status !== null) {
            this.statusCard()
          }
          this.entries()
          if (!this.server.paired && !this.hub.probing) {
            this.pairCard()
          }
          if (this.accountNeeded() && !this.hub.probing) {
            Column() {
              ActionRow({
                icon: $r('app.media.ic_key'),
                label: '填写 NAS 账号',
                note: '浏览 WebDAV / OpenList 文件需要登录',
                ink: COLOR_ACCENT_INK,
                arrow: true,
                onTap: () => {
                  Haptics.tick();
                  this.sheet.show(SHEET_ACCOUNT);
                }
              })
            }
            .width('100%')
            .backgroundColor(COLOR_CARD)
            .borderRadius(RADIUS_CARD)
            .clip(true)
            .transition(RISE)
          }
          this.options()
          NoteText({ text: '密码和配对密钥加密保存在这台手机，只发给这台 NAS，不会进入备份。' })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: appUi.bottomInset + 24 })
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }
    .width('100%')
    .height('100%')
    .onRefreshing(() => {
      this.pull();
    })
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '我的 NAS' }) {
          if (this.hub.profile !== null) {
            ToolButton({
              icon: $r('app.media.ic_more'),
              label: 'NAS 设置',
              onTap: () => {
                this.sheet.show(SHEET_MENU);
              }
            })
          }
        }
        Column() {
          if (this.hub.profile !== null) {
            this.body()
          } else {
            EmptyView({
              icon: $r('app.media.ic_nas'),
              title: '还没有连接 NAS',
              message: '只需要填一个局域网 IP。连接后可以让 NAS 代下载，也可以直接播放里面的视频。',
              actionLabel: '连接 NAS',
              onAction: () => {
                appNav.open(Routes.NAS_SETUP);
              }
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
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
