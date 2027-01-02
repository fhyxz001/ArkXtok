import { COLOR_HEART, COLOR_WHITE } from '../Theme';
import { EASE_OUT } from './Motion';

const DOT_ANGLES: number[] = [0, 45, 90, 135, 180, 225, 270, 315];

/**
 * 点赞图标：变为喜欢时弹跳，并向外散开光环与小点。只负责显示，点击由外层处理。
 * 动画由 liked 的变化触发，所以双击画面点赞时按钮也会一起动。
 */
@ComponentV2
export struct LikeIcon {
  @Param liked: boolean = false;
  @Param iconSize: number = 36;
  @Param idleColor: ResourceColor = COLOR_WHITE;
  /** 未喜欢时用空心图标；视频上的操作栏用实心 */
  @Param outlined: boolean = false;
  /** 压在视频画面上时垫一层暗影，浅色画面也看得清 */
  @Param shaded: boolean = false;
  @Local private beat: number = 1;
  @Local private ring: number = 0.3;
  @Local private ringOpacity: number = 0;
  @Local private spread: number = 0;
  @Local private dotOpacity: number = 0;

  @Monitor('liked')
  onLikedChange(): void {
    if (this.liked) {
      this.burst();
    } else {
      this.shrink();
    }
  }

  private burst(): void {
    // 第一帧时长为 0，用来把上一次动画留下的数值复位。
    this.getUIContext().keyframeAnimateTo({ iterations: 1 }, [
      {
        duration: 0,
        event: () => {
          this.beat = 0.4;
          this.ring = 0.3;
          this.ringOpacity = 0.9;
          this.spread = 0.2;
          this.dotOpacity = 0;
        }
      },
      {
        duration: 170,
        curve: EASE_OUT,
        event: () => {
          this.beat = 1.3;
          this.ring = 1.15;
          this.ringOpacity = 0.35;
          this.spread = 0.75;
          this.dotOpacity = 1;
        }
      },
      {
        duration: 130,
        curve: Curve.EaseInOut,
        event: () => {
          this.beat = 0.92;
          this.ring = 1.4;
          this.ringOpacity = 0;
          this.spread = 1;
          this.dotOpacity = 0.8;
        }
      },
      {
        duration: 180,
        curve: Curve.EaseOut,
        event: () => {
          this.beat = 1;
          this.spread = 1.15;
          this.dotOpacity = 0;
        }
      }
    ]);
  }

  private shrink(): void {
    this.getUIContext().keyframeAnimateTo({ iterations: 1 }, [
      {
        duration: 90,
        curve: Curve.EaseOut,
        event: () => {
          this.beat = 0.78;
          this.ringOpacity = 0;
          this.dotOpacity = 0;
        }
      },
      {
        duration: 160,
        curve: Curve.EaseOut,
        event: () => {
          this.beat = 1;
        }
      }
    ]);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Row()
        .width(this.iconSize)
        .height(this.iconSize)
        .borderRadius(this.iconSize / 2)
        .border({ width: 2, color: COLOR_HEART })
        .scale({ x: this.ring, y: this.ring })
        .opacity(this.ringOpacity)
      ForEach(DOT_ANGLES, (angle: number, index: number) => {
        Row()
          .width(index % 2 === 0 ? 4 : 3)
          .height(index % 2 === 0 ? 4 : 3)
          .borderRadius(2)
          .backgroundColor(index % 2 === 0 ? COLOR_HEART : '#FFC83D')
          .translate({
            x: Math.cos(angle * Math.PI / 180) * this.iconSize * 0.72 * this.spread,
            y: Math.sin(angle * Math.PI / 180) * this.iconSize * 0.72 * this.spread
          })
          .opacity(this.dotOpacity)
      }, (angle: number) => `${angle}`)
      if (this.shaded) {
        Image($r('app.media.ic_heart'))
          .width(this.iconSize)
          .height(this.iconSize)
          .fillColor('#47000000')
          .scale({ x: this.beat * 1.06, y: this.beat * 1.06 })
          .offset({ x: 0, y: 1 })
          .draggable(false)
      }
      Image(this.outlined && !this.liked ? $r('app.media.ic_heart_line') : $r('app.media.ic_heart'))
        .width(this.iconSize)
        .height(this.iconSize)
        .fillColor(this.liked ? COLOR_HEART : this.idleColor)
        .scale({ x: this.beat, y: this.beat })
        .draggable(false)
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .clip(false)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }
}
