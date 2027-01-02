import { NasServiceKind, NasServiceState, ProbeStatus } from '../../model/Nas';
import { nasHub } from '../../service/NasHub';
import { DUR_NORMAL, EASE_OUT, POP, PRESS_CARD, staggerRise } from '../motion/Motion';
import {
  COLOR_ACCENT_INK,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_FEEDBACK,
  COLOR_FILL,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_SMALL
} from '../Theme';

function kindIcon(kind: NasServiceKind): Resource {
  if (kind === NasServiceKind.XTOK) {
    return $r('app.media.ic_nas');
  }
  return kind === NasServiceKind.OPENLIST ? $r('app.media.ic_cloud') : $r('app.media.ic_folder');
}

function kindHint(kind: NasServiceKind): string {
  return kind === NasServiceKind.XTOK ? '代下载、媒体库与发现' : '浏览和播放文件';
}

function statusLabel(status: ProbeStatus): string {
  if (status === ProbeStatus.OK) {
    return '可用';
  }
  if (status === ProbeStatus.NEED_AUTH) {
    return '需要登录';
  }
  if (status === ProbeStatus.AUTH_FAILED) {
    return '登录失败';
  }
  if (status === ProbeStatus.OFFLINE) {
    return '未开启';
  }
  return status === ProbeStatus.MISMATCH ? '不兼容' : '';
}

/** 当前版本能用的服务；系统不支持的协议不显示 */
export function shownServices(): NasServiceState[] {
  return nasHub.services.filter((item: NasServiceState): boolean => item.status !== ProbeStatus.UNSUPPORTED);
}

export function serviceOf(kind: NasServiceKind): NasServiceState | null {
  const found: NasServiceState | undefined =
    nasHub.services.find((item: NasServiceState): boolean => item.kind === kind);
  return found === undefined ? null : found;
}

@ComponentV2
struct ServiceRow {
  /** 只传种类，状态从服务里取，这样探测结果到了只换图标，不会重建整行 */
  @Param @Require kind: NasServiceKind;
  @Param tappable: boolean = false;
  @Event onTap: () => void = () => {
  };

  @Computed
  get status(): ProbeStatus {
    const state: NasServiceState | null = serviceOf(this.kind);
    return state === null ? ProbeStatus.IDLE : state.status;
  }

  @Computed
  get label(): string {
    const state: NasServiceState | null = serviceOf(this.kind);
    return state === null ? '' : state.label;
  }

  @Computed
  get detail(): string {
    const state: NasServiceState | null = serviceOf(this.kind);
    return state === null || state.detail.length === 0 ? kindHint(this.kind) : state.detail;
  }

  private tone(): ResourceColor {
    if (this.status === ProbeStatus.OK) {
      return COLOR_FEEDBACK;
    }
    if (this.status === ProbeStatus.AUTH_FAILED || this.status === ProbeStatus.MISMATCH) {
      return COLOR_DANGER;
    }
    return this.status === ProbeStatus.NEED_AUTH ? COLOR_ACCENT_INK : COLOR_FAINT;
  }

  private alive(): boolean {
    return this.status === ProbeStatus.OK || this.status === ProbeStatus.NEED_AUTH ||
      this.status === ProbeStatus.AUTH_FAILED;
  }

  @Builder
  mark() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.status === ProbeStatus.PROBING) {
        LoadingProgress()
          .width(22)
          .height(22)
          .color(COLOR_MUTED)
      } else if (this.status === ProbeStatus.OK) {
        Image($r('app.media.ic_check_circle'))
          .width(22)
          .height(22)
          .fillColor(COLOR_FEEDBACK)
          .transition(POP)
      } else if (this.status === ProbeStatus.NEED_AUTH || this.status === ProbeStatus.AUTH_FAILED) {
        Image($r('app.media.ic_key'))
          .width(20)
          .height(20)
          .fillColor(this.tone())
          .transition(POP)
      } else if (this.status === ProbeStatus.MISMATCH) {
        Image($r('app.media.ic_warning'))
          .width(20)
          .height(20)
          .fillColor(COLOR_DANGER)
          .transition(POP)
      } else {
        Image($r('app.media.ic_circle'))
          .width(20)
          .height(20)
          .fillColor(COLOR_FAINT)
      }
    }
    .width(26)
    .height(26)
  }

  build() {
    Row({ space: 12 }) {
      Column() {
        Image(kindIcon(this.kind))
          .width(20)
          .height(20)
          .fillColor(this.alive() ? COLOR_INK : COLOR_FAINT)
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(COLOR_FILL)
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Row({ space: 8 }) {
          Text(this.label)
            .fontSize(FONT_BODY)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_INK)
            .maxLines(1)
          Text(statusLabel(this.status))
            .fontSize(FONT_SMALL)
            .fontColor(this.tone())
            .maxLines(1)
        }
        Text(this.detail)
          .fontSize(FONT_SMALL)
          .lineHeight(17)
          .fontColor(COLOR_MUTED)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      this.mark()
      if (this.tappable) {
        Image($r('app.media.ic_chevron_right'))
          .width(14)
          .height(14)
          .fillColor(COLOR_FAINT)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 16, right: 14, top: 10, bottom: 10 })
    .opacity(this.status === ProbeStatus.PROBING || this.status === ProbeStatus.IDLE ? 0.66 : 1)
    .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
    .clickEffect(this.tappable ? PRESS_CARD : null)
    .accessibilityGroup(true)
    .accessibilityText(`${this.label}，${this.status === ProbeStatus.PROBING ? '正在检测' :
      statusLabel(this.status)}，${this.detail}`)
    .onClick(() => {
      if (this.tappable) {
        this.onTap();
      }
    })
  }
}

/** 服务探测结果。一项一项浮现，探测到哪项，哪项就从转圈变成结果 */
@ComponentV2
export struct ServiceList {
  /** 点一行进入该服务的单独设置 */
  @Param tappable: boolean = false;
  @Event onPick: (kind: NasServiceKind) => void = () => {
  };

  build() {
    Column() {
      ForEach(shownServices(), (state: NasServiceState, index: number) => {
        Column() {
          ServiceRow({
            kind: state.kind,
            tappable: this.tappable,
            onTap: () => {
              this.onPick(state.kind);
            }
          })
        }
        .width('100%')
        .transition(staggerRise(index * 3))
      }, (state: NasServiceState) => state.kind)
    }
    .width('100%')
  }
}
