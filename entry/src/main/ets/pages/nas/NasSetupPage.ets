import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { NasCandidate, NasServiceKind, NasServiceState, PairRequest, ProbeStatus } from '../../model/Nas';
import { NasHub, nasHub } from '../../service/NasHub';
import { nasServer } from '../../service/NasServer';
import { AccountForm } from '../../components/nas/AccountForm';
import { PairCode } from '../../components/nas/PairCode';
import { scanText } from '../../components/nas/ScanCode';
import { serviceOf, ServiceList } from '../../components/nas/ServiceList';
import { Haptics } from '../../components/motion/Haptics';
import { EASE_IN_OUT, FADE, PRESS_CARD, RISE, staggerRise } from '../../components/motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_ACCENT_INK,
  COLOR_ACCENT_TINT,
  COLOR_BG,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_FEEDBACK,
  COLOR_INK,
  COLOR_MUTED,
  COLOR_ON_ACCENT,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  FONT_TITLE,
  FONT_TITLE_LARGE,
  PAGE_GUTTER,
  RADIUS_CARD,
  RADIUS_TAG
} from '../../components/Theme';
import { PlainButton, PrimaryButton, TextAction } from '../../components/ui/Buttons';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { ProgressLine } from '../../components/ui/ProgressLine';

@Builder
export function NasSetupBuilder() {
  NasSetupPage()
}

/** 一圈向外扩散的圆环，出现后循环播放 */
@ComponentV2
struct RadarRing {
  @Param wait: number = 0;
  @Local private grown: boolean = false;

  build() {
    Row()
      .width(76)
      .height(76)
      .borderRadius(38)
      .border({ width: 1.5, color: COLOR_ACCENT })
      .scale({ x: this.grown ? 2 : 1, y: this.grown ? 2 : 1 })
      .opacity(this.grown ? 0 : 0.6)
      .animation({ duration: 1800, curve: EASE_IN_OUT, iterations: -1, delay: this.wait })
      .onAppear(() => {
        this.grown = true;
      })
  }
}

/** 顶部的 NAS 图标，查找和检测时向外扩散圆环 */
@ComponentV2
struct Radar {
  @Param running: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.running) {
        RadarRing({ wait: 0 })
        RadarRing({ wait: 600 })
      }
      Column() {
        Image($r('app.media.ic_nas'))
          .width(34)
          .height(34)
          .fillColor(COLOR_ACCENT_INK)
      }
      .width(76)
      .height(76)
      .borderRadius(38)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(COLOR_ACCENT_TINT)
    }
    .width('100%')
    .height(150)
    .accessibilityLevel('no-hide-descendants')
  }
}

/** 连接 NAS：填一个局域网 IP，其余自动完成 */
@ComponentV2
struct NasSetupPage {
  @Local private hub: NasHub = nasHub;
  @Local private host: string = '';
  @Local private error: string = '';
  @Local private connecting: boolean = false;
  /** 本次已经连过一次，显示检测结果和后续步骤 */
  @Local private connected: boolean = false;

  aboutToAppear(): void {
    if (this.hub.profile !== null) {
      this.host = this.hub.profile.host;
    }
  }

  aboutToDisappear(): void {
    if (this.hub.scanning) {
      nasHub.cancelScan();
    }
  }

  private needs(kind: NasServiceKind): boolean {
    const state: NasServiceState | null = serviceOf(kind);
    return state !== null && (state.status === ProbeStatus.NEED_AUTH || state.status === ProbeStatus.AUTH_FAILED);
  }

  private needsPair(): boolean {
    return !nasServer.paired && this.needs(NasServiceKind.XTOK);
  }

  private needsAccount(): boolean {
    return this.needs(NasServiceKind.WEBDAV) || this.needs(NasServiceKind.OPENLIST);
  }

  private foundAny(): boolean {
    return this.hub.services.some((item: NasServiceState): boolean =>
      item.status === ProbeStatus.OK || item.status === ProbeStatus.NEED_AUTH ||
        item.status === ProbeStatus.AUTH_FAILED);
  }

  private async connect(host: string): Promise<void> {
    const text: string = host.trim();
    if (this.connecting || text.length === 0) {
      return;
    }
    const reason: string = nasHub.checkHost(text);
    if (reason.length > 0) {
      this.error = reason;
      Haptics.heavy();
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.error = '';
    this.host = text;
    this.connecting = true;
    this.connected = true;
    if (this.hub.scanning) {
      nasHub.cancelScan();
    }
    try {
      await nasHub.connect(text);
      if (this.foundAny()) {
        Haptics.pop();
      }
    } catch (e) {
      this.error = errorText(e, '连接失败，请检查地址和 Wi-Fi');
    } finally {
      this.connecting = false;
    }
  }

  private async find(): Promise<void> {
    if (this.hub.scanning) {
      nasHub.cancelScan();
      return;
    }
    this.connected = false;
    this.error = '';
    try {
      await nasHub.scan();
      // 用户自己停下来的不算没找到。
      if (this.hub.candidates.length === 0 && this.hub.scanDone >= this.hub.scanTotal) {
        this.error = '没有找到 NAS。请确认手机和 NAS 在同一个 Wi-Fi，或直接输入 IP。';
      }
    } catch (e) {
      this.error = errorText(e, '无法查找，请直接输入 IP');
    }
  }

  private async scanCode(): Promise<void> {
    const text: string = await scanText(this.getUIContext().getHostContext());
    if (text.length === 0) {
      return;
    }
    const request: PairRequest | null = nasHub.parsePairLink(text);
    if (request === null) {
      notices.show('这不是 NAS 的配对二维码');
      return;
    }
    // 统一由 PairPrompt 确认目标地址后再连接。
    nasHub.pendingPair = request;
  }

  private finish(): void {
    if (appNav.stack.getIndexByName(Routes.NAS).length > 0) {
      appNav.back();
    } else {
      appNav.stack.replacePath(new NavPathInfo(Routes.NAS, null));
    }
  }

  private services(candidate: NasCandidate): string {
    const names: string[] = [];
    if (candidate.kinds.includes(NasServiceKind.XTOK)) {
      names.push('Xtok 服务');
    }
    if (candidate.kinds.includes(NasServiceKind.WEBDAV)) {
      names.push('WebDAV');
    }
    if (candidate.kinds.includes(NasServiceKind.OPENLIST)) {
      names.push('OpenList');
    }
    return names.join(' · ');
  }

  @Builder
  candidateRow(candidate: NasCandidate) {
    Row({ space: 12 }) {
      Image($r('app.media.ic_nas'))
        .width(24)
        .height(24)
        .fillColor(candidate.kinds.includes(NasServiceKind.XTOK) ? COLOR_ACCENT_INK : COLOR_MUTED)
      Column({ space: 3 }) {
        Row({ space: 8 }) {
          Text(candidate.name)
            .fontSize(FONT_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (candidate.pairing) {
            Text('等待配对')
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_ON_ACCENT)
              .backgroundColor(COLOR_ACCENT)
              .borderRadius(RADIUS_TAG)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          }
        }
        Text([candidate.name === candidate.host ? '' : candidate.host, this.services(candidate)]
          .filter((part: string): boolean => part.length > 0).join(' · '))
          .fontSize(FONT_SMALL)
          .lineHeight(17)
          .fontColor(COLOR_MUTED)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Image($r('app.media.ic_chevron_right'))
        .width(14)
        .height(14)
        .fillColor(COLOR_FAINT)
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 16, right: 14, top: 10, bottom: 10 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clickEffect(PRESS_CARD)
    .accessibilityGroup(true)
    .onClick(() => {
      this.connect(candidate.host);
    })
  }

  @Builder
  step(title: string) {
    Text(title)
      .fontSize(FONT_TITLE)
      .fontWeight(FontWeight.Bold)
      .fontColor(COLOR_INK)
      .width('100%')
  }

  @Builder
  addressForm() {
    Column({ space: 14 }) {
      FormField({
        label: '局域网 IP',
        value: this.host,
        placeholder: '例如 192.168.1.10',
        limit: 120,
        kind: InputType.URL,
        enterKey: EnterKeyType.Go,
        error: this.error,
        help: '只填一次，代下载、媒体库、WebDAV 和 OpenList 都用它，端口会自动识别。',
        usable: !this.connecting,
        onInput: (value: string) => {
          this.host = value;
          this.error = '';
        },
        onDone: () => {
          this.connect(this.host);
        }
      })
      PrimaryButton({
        label: this.connecting ? '正在检测' : (this.connected ? '重新检测' : '连接'),
        busy: this.connecting,
        usable: this.host.trim().length > 0,
        onTap: () => {
          this.connect(this.host);
        }
      })
      Row({ space: 10 }) {
        Column() {
          PlainButton({
            label: this.hub.scanning ? '停止查找' : '自动查找',
            usable: !this.connecting,
            onTap: () => {
              this.find();
            }
          })
        }
        .layoutWeight(1)

        Column() {
          PlainButton({
            label: '扫码连接',
            usable: !this.connecting,
            onTap: () => {
              this.scanCode();
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  scanResult() {
    Column({ space: 8 }) {
      if (this.hub.scanning) {
        Text(this.hub.scanTotal > 0 ? `正在查找 ${this.hub.scanDone} / ${this.hub.scanTotal}` : '正在查找')
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
          .width('100%')
        ProgressLine({ value: this.hub.scanTotal > 0 ? this.hub.scanDone / this.hub.scanTotal : -1 })
      }
      ForEach(this.hub.candidates, (candidate: NasCandidate) => {
        Column() {
          this.candidateRow(candidate)
        }
        .width('100%')
        .transition(RISE)
      }, (candidate: NasCandidate) =>
        `${candidate.host}:${candidate.name}:${candidate.kinds.join(',')}:${candidate.pairing}`)
    }
    .width('100%')
  }

  @Builder
  outcome() {
    Column({ space: 18 }) {
      Column() {
        ServiceList({})
      }
      .width('100%')
      .backgroundColor(COLOR_CARD)
      .borderRadius(RADIUS_CARD)
      .clip(true)

      if (!this.connecting && !this.hub.probing) {
        if (this.needsPair()) {
          Column({ space: 12 }) {
            this.step('输入配对码')
            PairCode({
              onPaired: () => {
                notices.show('配对成功');
              }
            })
          }
          .width('100%')
          .transition(staggerRise(1))
        }
        if (this.needsAccount()) {
          Column({ space: 12 }) {
            this.step('NAS 账号')
            Text('WebDAV 和 OpenList 共用，填一次就好。不需要浏览文件时可以跳过。')
              .fontSize(FONT_SMALL)
              .lineHeight(18)
              .fontColor(COLOR_MUTED)
              .width('100%')
            AccountForm({
              onSaved: () => {
                notices.show('账号已保存');
              }
            })
          }
          .width('100%')
          .transition(staggerRise(2))
        }
        if (!this.foundAny() && this.error.length === 0) {
          Text('这个地址没有发现可用的服务。请确认 NAS 已开机、服务已启动，并与手机在同一个局域网。')
            .fontSize(FONT_LABEL)
            .lineHeight(21)
            .fontColor(COLOR_MUTED)
            .width('100%')
            .transition(FADE)
          TextAction({
            label: '端口不是默认的？去高级设置',
            onTap: () => {
              appNav.open(Routes.NAS_ADVANCED);
            }
          })
        } else if (this.foundAny()) {
          if (this.needsPair() || this.needsAccount()) {
            PlainButton({
              label: '稍后再说，先进入',
              onTap: () => {
                this.finish();
              }
            })
          } else {
            Column({ space: 14 }) {
              Row({ space: 8 }) {
                Image($r('app.media.ic_check_circle'))
                  .width(20)
                  .height(20)
                  .fillColor(COLOR_FEEDBACK)
                Text('都准备好了')
                  .fontSize(FONT_BODY)
                  .fontColor(COLOR_INK)
              }
              PrimaryButton({
                label: '进入我的 NAS',
                onTap: () => {
                  this.finish();
                }
              })
            }
            .width('100%')
            .transition(RISE)
          }
        }
      }
    }
    .width('100%')
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '连接 NAS' })
        Scroll() {
          Column({ space: 20 }) {
            Column({ space: 4 }) {
              Radar({ running: this.hub.scanning || this.connecting || this.hub.probing })
              Text('把手机连到家里的 NAS')
                .fontSize(FONT_TITLE_LARGE)
                .fontWeight(FontWeight.Bold)
                .fontColor(COLOR_INK)
                .textAlign(TextAlign.Center)
            }
            .width('100%')

            this.addressForm()
            if (this.connected) {
              this.outcome()
            } else {
              this.scanResult()
            }
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: appUi.bottomInset + 28 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
