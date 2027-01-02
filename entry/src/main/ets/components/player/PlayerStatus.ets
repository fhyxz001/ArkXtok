import { appUi } from '../../common/AppUi';
import { copyPlayerPrefs, PlayerPrefs } from '../../model/Prefs';
import { cast } from '../../service/Cast';
import { settings } from '../../service/Settings';
import { DuoLoading } from '../motion/DuoLoading';
import { Haptics } from '../motion/Haptics';
import { DROP, FADE_FAST, POP, PRESS_BUTTON, PRESS_ICON } from '../motion/Motion';
import {
  COLOR_CYAN,
  COLOR_SCRIM,
  COLOR_SCRIM_DEEP,
  COLOR_WHITE,
  COLOR_WHITE_30,
  COLOR_WHITE_82,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  RADIUS_CARD,
  RADIUS_PILL,
  VIDEO_TEXT_SHADOW
} from '../Theme';
import { WaitHint } from './logic/PlayerLayout';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { ShadedIcon } from './ShadedIcon';
import { effectiveSpeed } from './VideoEngine';

export function rateLabel(rate: number): string {
  return `${rate}×`;
}

/** 视频画面上的文字按钮 */
@ComponentV2
export struct VideoTextButton {
  @Param @Require label: string;
  @Param ink: ResourceColor = COLOR_WHITE;
  @Param filled: boolean = false;
  @Event onTap: () => void = () => {
  };

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Text(this.label)
        .fontSize(FONT_LABEL)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.ink)
        .maxLines(1)
        .padding({ left: 16, right: 16 })
    }
    .constraintSize({ minWidth: 48, minHeight: 40 })
    .padding(0)
    .borderRadius(RADIUS_PILL)
    .backgroundColor(this.filled ? COLOR_WHITE_30 : Color.Transparent)
    .clickEffect(PRESS_BUTTON)
    .accessibilityText(this.label)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 画面中央：暂停图标、等待过久的说明、错误与重试。不拦截按钮以外的触摸 */
@ComponentV2
export struct CenterStatus {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  /** 没有下一条时，错误面板给出的出路 */
  @Param exitLabel: string = '返回';
  @Event onExit: () => void = () => {
  };

  private slow(): boolean {
    return this.slot.wait === WaitHint.STARTING_SLOW || this.slot.wait === WaitHint.BUFFERING_SLOW;
  }

  private message(): string {
    if (this.slot.failure.length > 0) {
      return this.slot.failure;
    }
    return this.slot.wait === WaitHint.BUFFERING_SLOW ? '缓冲时间较长，请检查网络' : '加载时间较长，请检查网络';
  }

  private paused(): boolean {
    return this.slot.isCurrent() && !this.slot.wanted && !this.session.scrubbing && !cast.active;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (cast.active && this.slot.isCurrent()) {
        Column({ space: 10 }) {
          Image($r('app.media.ic_cast'))
            .width(40)
            .height(40)
            .fillColor(COLOR_WHITE)
          Text(`正在投屏到 ${cast.deviceName}`)
            .fontSize(FONT_BODY)
            .fontColor(COLOR_WHITE)
          if (cast.error.length > 0) {
            Text(cast.error)
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_WHITE_82)
          }
        }
        .transition(FADE_FAST)
        .hitTestBehavior(HitTestMode.None)
      } else if (this.slot.failure.length > 0 || this.slow()) {
        Column({ space: 6 }) {
          Image($r('app.media.ic_warning'))
            .width(30)
            .height(30)
            .fillColor(COLOR_WHITE_82)
          Text(this.message())
            .fontSize(FONT_BODY)
            .lineHeight(22)
            .fontColor(COLOR_WHITE)
            .textAlign(TextAlign.Center)
          if (this.slot.failureNote.length > 0) {
            Text(this.slot.failureNote)
              .fontSize(FONT_SMALL)
              .fontColor(COLOR_WHITE_82)
          }
          Row({ space: 8 }) {
            VideoTextButton({
              label: '重新加载',
              ink: COLOR_CYAN,
              onTap: () => {
                this.slot.retry();
              }
            })
            VideoTextButton({
              label: this.session.hasNext() ? '下一条' : this.exitLabel,
              onTap: () => {
                if (this.session.hasNext()) {
                  this.session.next();
                } else {
                  this.onExit();
                }
              }
            })
          }
          .margin({ top: 4 })
        }
        .constraintSize({ maxWidth: 300 })
        .padding({ left: 20, right: 20, top: 18, bottom: 10 })
        .borderRadius(RADIUS_CARD)
        .backgroundColor(COLOR_SCRIM_DEEP)
        .transition(FADE_FAST)
      } else if (this.slot.finished) {
        Column({ space: 8 }) {
          Image($r('app.media.ic_replay'))
            .width(46)
            .height(46)
            .fillColor(COLOR_WHITE)
          Text('重播')
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_WHITE)
        }
        .padding(16)
        .clickEffect(PRESS_ICON)
        .transition(POP)
        .accessibilityGroup(true)
        .accessibilityText('重播')
        .onClick(() => {
          this.slot.replay();
        })
      } else if (this.paused() && !this.slot.isAlbum()) {
        ShadedIcon({ icon: $r('app.media.ic_play_fill'), extent: 70 })
          .opacity(0.78)
          .transition(POP)
      } else if (appUi.landscape && (this.slot.wait === WaitHint.STARTING || this.slot.wait === WaitHint.BUFFERING)) {
        DuoLoading({ ballSize: 13 })
          .transition(FADE_FAST)
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

/** 顶部气泡：倍速、续播、静音、续页失败。同一时间只显示最重要的一条 */
@ComponentV2
export struct TopHint {
  @Param @Require session: PlayerSession;
  /** 长按倍速时，手指向下滑动到锁定的进度 */
  @Param lockProgress: number = 0;
  @Param topGap: number = 64;

  private current(): PlayerSlot | null {
    return this.session.current;
  }

  private boosted(): boolean {
    return this.session.boosting || this.session.boostLocked;
  }

  private atEnd(): boolean {
    return this.session.queue.index >= this.session.queue.items.length - 1;
  }

  /** 拖动进度、清屏或锁定时不打扰 */
  private quiet(): boolean {
    return this.session.scrubbing || this.session.clean || this.session.locked;
  }

  private hint(): string {
    const slot: PlayerSlot | null = this.current();
    return slot === null ? '' : slot.hint;
  }

  private canRestart(): boolean {
    const slot: PlayerSlot | null = this.current();
    return slot !== null && slot.canRestart;
  }

  private showsHint(): boolean {
    return !this.quiet() && this.hint().length > 0;
  }

  private showsLoading(): boolean {
    return !this.quiet() && this.atEnd() && this.session.queue.loadingMore;
  }

  private showsLoadError(): boolean {
    return !this.quiet() && this.atEnd() && this.session.queue.moreError.length > 0;
  }

  private showsMuted(): boolean {
    const slot: PlayerSlot | null = this.current();
    return !this.quiet() && settings.player.muted && slot !== null && !slot.isAlbum();
  }

  private unmute(): void {
    const next: PlayerPrefs = copyPlayerPrefs(settings.player);
    next.muted = false;
    settings.updatePlayer(next);
    Haptics.tick();
  }

  build() {
    Column() {
      if (this.boosted()) {
        this.boostPill()
      } else if (this.showsHint()) {
        Row() {
          Text(this.hint())
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_WHITE)
            .maxLines(1)
            .padding({ left: 16, right: this.canRestart() ? 0 : 16 })
          if (this.canRestart()) {
            VideoTextButton({
              label: '从头播放',
              ink: COLOR_CYAN,
              onTap: () => {
                this.current()?.restart();
              }
            })
          }
        }
        .constraintSize({ minHeight: 40 })
        .borderRadius(RADIUS_PILL)
        .backgroundColor(COLOR_SCRIM_DEEP)
        .transition(DROP)
      } else if (this.showsLoading()) {
        Row() {
          DuoLoading({ ballSize: 9, label: '正在加载更多' })
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .borderRadius(RADIUS_PILL)
        .backgroundColor(COLOR_SCRIM)
        .transition(DROP)
      } else if (this.showsLoadError()) {
        Row() {
          VideoTextButton({
            label: '加载更多失败，点击重试',
            filled: true,
            onTap: () => {
              this.session.queue.loadMore();
            }
          })
        }
        .transition(DROP)
      } else if (this.showsMuted()) {
        Row({ space: 6 }) {
          Image($r('app.media.ic_muted'))
            .width(16)
            .height(16)
            .fillColor(COLOR_WHITE)
          Text('已静音')
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_WHITE)
        }
        .padding({ left: 12, right: 14 })
        .height(32)
        .borderRadius(RADIUS_PILL)
        .backgroundColor(COLOR_SCRIM)
        .clickEffect(PRESS_BUTTON)
        .transition(DROP)
        .accessibilityGroup(true)
        .accessibilityText('已静音，点按打开声音')
        .onClick(() => {
          this.unmute();
        })
      }
    }
    .width('100%')
    .padding({ top: appUi.topInset + this.topGap })
    .alignItems(HorizontalAlign.Center)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  boostPill() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        BoostArrows()
        Text(`${rateLabel(effectiveSpeed(settings.player.holdSpeed))} 倍速中`)
          .fontSize(FONT_LABEL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_WHITE)
        if (this.session.boostLocked && !this.session.boosting) {
          Text('点按恢复')
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_CYAN)
        }
      }
      .padding({ left: 16, right: 16 })
      .height(38)
      .borderRadius(RADIUS_PILL)
      .backgroundColor(COLOR_SCRIM_DEEP)

      if (this.session.boosting) {
        Row({ space: 4 }) {
          Image(this.session.boostLocked ? $r('app.media.ic_lock') : $r('app.media.ic_chevron_down'))
            .width(12)
            .height(12)
            .fillColor(COLOR_WHITE_82)
            .translate({ y: this.session.boostLocked ? 0 : this.lockProgress * 6 })
          Text(this.session.boostLocked ? '已锁定，松手后继续' : '下滑锁定倍速')
            .fontSize(FONT_SMALL)
            .fontColor(COLOR_WHITE_82)
            .textShadow(VIDEO_TEXT_SHADOW)
        }
        .opacity(0.7 + this.lockProgress * 0.3)
      }
    }
    .transition(DROP)
    .enabled(this.session.boostLocked && !this.session.boosting)
    .accessibilityGroup(true)
    .onClick(() => {
      Haptics.tick();
      this.session.endBoost();
    })
  }
}

/** 倍速图标：三个三角依次点亮 */
@ComponentV2
struct BoostArrows {
  @Local private lit: boolean = false;

  build() {
    Row({ space: 0 }) {
      ForEach([0, 1, 2], (index: number) => {
        Image($r('app.media.ic_play_fill'))
          .width(10)
          .height(10)
          .fillColor(COLOR_WHITE)
          .opacity(this.lit ? 1 : 0.25)
          .animation({
            duration: 420,
            delay: index * 130,
            curve: Curve.EaseInOut,
            iterations: -1,
            playMode: PlayMode.Alternate
          })
      }, (index: number) => `${index}`)
    }
    .accessibilityLevel('no-hide-descendants')
    .onAppear(() => {
      this.lit = true;
    })
  }
}
