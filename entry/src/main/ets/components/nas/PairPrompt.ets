import { appNav, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { AppUi, appUi } from '../../common/AppUi';
import { PairRequest } from '../../model/Nas';
import { NasHub, nasHub } from '../../service/NasHub';
import { Haptics } from '../motion/Haptics';
import { POP, RISE } from '../motion/Motion';
import {
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FEEDBACK,
  COLOR_INK,
  COLOR_MUTED,
  FONT_HEADLINE,
  FONT_LABEL,
  FONT_SMALL,
  PAGE_GUTTER,
  RADIUS_CARD
} from '../Theme';
import { PlainButton, PrimaryButton } from '../ui/Buttons';
import { SheetBody, SheetHost, sheetOptions } from '../ui/Sheets';

/**
 * 扫码或 xtok://pair 链接的确认页，放在 Index 最上层。
 * 链接可能来自任何应用，所以先把目标地址亮出来，用户点了「连接」才会发出请求。
 */
@ComponentV2
export struct PairPrompt {
  @Local private hub: NasHub = nasHub;
  @Local private ui: AppUi = appUi;
  @Local private sheet: SheetHost = new SheetHost();
  @Local private request: PairRequest | null = null;
  @Local private busy: boolean = false;
  @Local private done: boolean = false;
  @Local private error: string = '';

  /** 上锁时先不弹，解锁后再确认 */
  @Monitor('hub.pendingPair', 'ui.locked')
  onRequest(): void {
    const next: PairRequest | null = this.hub.pendingPair;
    if (next !== null && !this.ui.locked) {
      this.request = next;
      this.error = '';
      this.done = false;
      this.sheet.show('pair');
    }
  }

  /** 下拉关闭等同于取消 */
  @Monitor('sheet.open')
  onSheet(): void {
    if (!this.sheet.open && !this.ui.locked && this.hub.pendingPair !== null) {
      this.hub.pendingPair = null;
    }
  }

  private address(): string {
    return this.request === null ? '' : `${this.request.host}:${this.request.port}`;
  }

  private replacing(): string {
    const host: string = this.hub.profile === null ? '' : this.hub.profile.host;
    return this.request !== null && host.length > 0 && host !== this.request.host ? host : '';
  }

  private async accept(): Promise<void> {
    if (this.request === null || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await nasHub.acceptPair(this.request);
      Haptics.pop();
      this.done = true;
    } catch (e) {
      this.error = errorText(e, '配对失败，请在 NAS 上重新生成配对码');
    } finally {
      this.busy = false;
    }
  }

  @Builder
  ask() {
    Column({ space: 14 }) {
      Column({ space: 6 }) {
        Text('目标地址')
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
        Text(this.address())
          .fontSize(FONT_HEADLINE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .textAlign(TextAlign.Center)
          .wordBreak(WordBreak.BREAK_ALL)
        Text(this.request !== null && this.request.tls ? 'HTTPS 加密连接' : '局域网 HTTP 连接')
          .fontSize(FONT_SMALL)
          .fontColor(COLOR_MUTED)
      }
      .width('100%')
      .padding(18)
      .backgroundColor(COLOR_CARD)
      .borderRadius(RADIUS_CARD)

      Text(this.replacing().length > 0 ?
        `会替换当前的 ${this.replacing()}。观看历史和离线缓存会保留。` :
        '请确认这是你自己的 NAS。配对后，它可以接收你派发的下载，并为手机提供视频。')
        .fontSize(FONT_LABEL)
        .lineHeight(21)
        .fontColor(COLOR_MUTED)
        .textAlign(TextAlign.Center)
        .width('100%')
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(FONT_LABEL)
          .lineHeight(20)
          .fontColor(COLOR_DANGER)
          .textAlign(TextAlign.Center)
          .width('100%')
          .transition(RISE)
      }
      Row({ space: 12 }) {
        Column() {
          PlainButton({
            label: '取消',
            onTap: () => {
              this.sheet.hide();
            }
          })
        }
        .layoutWeight(1)

        Column() {
          PrimaryButton({
            label: this.error.length > 0 ? '重试' : '连接',
            busy: this.busy,
            onTap: () => {
              this.accept();
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER })
  }

  @Builder
  success() {
    Column({ space: 14 }) {
      Image($r('app.media.ic_check_circle'))
        .width(64)
        .height(64)
        .fillColor(COLOR_FEEDBACK)
        .transition(POP)
      Text(`已连接 ${this.hub.profile === null ? 'NAS' : this.hub.profile.name}`)
        .fontSize(FONT_LABEL)
        .fontColor(COLOR_MUTED)
        .textAlign(TextAlign.Center)
      PrimaryButton({
        label: '打开我的 NAS',
        onTap: () => {
          this.sheet.hide();
          appNav.stack.removeByName(Routes.NAS_SETUP);
          if (appNav.stack.getIndexByName(Routes.NAS).length === 0) {
            appNav.open(Routes.NAS);
          }
        }
      })
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8 })
  }

  @Builder
  sheetContent() {
    SheetBody({ title: this.done ? '配对成功' : '连接这台 NAS？' }) {
      if (this.done) {
        this.success()
      } else {
        this.ask()
      }
    }
  }

  build() {
    Column()
      .width(0)
      .height(0)
      .hitTestBehavior(HitTestMode.None)
      // 从链接冷启动时请求早于界面，要等节点上树后才能弹出面板。
      .onAppear(() => {
        this.onRequest();
      })
      .bindSheet(this.sheet.open, this.sheetContent(), sheetOptions(this.sheet))
  }
}
