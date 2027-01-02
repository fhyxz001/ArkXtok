import { EASE_OUT } from './Motion';

const HEART_SIZE: number = 108;
/** 同时存在的爱心上限，连续快速点击时丢弃最早的 */
const MAX_HEARTS: number = 12;

export interface HeartItem {
  id: number;
  x: number;
  y: number;
  /** 起始角度，随机倾斜 */
  angle: number;
  /** 上飘时的横向偏移 */
  drift: number;
}

/** 双击点赞的爱心。由手势层调用 add()，HeartBurstLayer 负责显示 */
@ObservedV2
export class HeartBursts {
  @Trace items: HeartItem[] = [];
  private nextId: number = 1;

  /** x、y 是相对 HeartBurstLayer 左上角的位置（vp） */
  add(x: number, y: number): void {
    const item: HeartItem = {
      id: this.nextId++,
      x: x,
      y: y,
      angle: Math.random() * 44 - 22,
      drift: Math.random() * 36 - 18
    };
    const kept: HeartItem[] = this.items.length >= MAX_HEARTS ? this.items.slice(1) : this.items.slice();
    kept.push(item);
    this.items = kept;
  }

  remove(id: number): void {
    this.items = this.items.filter((item: HeartItem): boolean => item.id !== id);
  }

  clear(): void {
    if (this.items.length > 0) {
      this.items = [];
    }
  }
}

/** 铺满画面的爱心层，不拦截触摸 */
@ComponentV2
export struct HeartBurstLayer {
  @Param @Require bursts: HeartBursts;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(this.bursts.items, (item: HeartItem) => {
        FlyingHeart({
          item: item,
          onDone: () => {
            this.bursts.remove(item.id);
          }
        })
      }, (item: HeartItem) => `${item.id}`)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
  }
}

@ComponentV2
struct FlyingHeart {
  @Param @Require item: HeartItem;
  @Event onDone: () => void = () => {
  };
  @Local private grow: number = 0.25;
  @Local private alpha: number = 0;
  @Local private lift: number = 0;
  @Local private slide: number = 0;
  @Local private tilt: number = 0;

  build() {
    Image($r('app.media.ic_heart_burst'))
      .width(HEART_SIZE)
      .height(HEART_SIZE)
      .draggable(false)
      .position({ x: this.item.x - HEART_SIZE / 2, y: this.item.y - HEART_SIZE / 2 })
      .translate({ x: this.slide, y: this.lift })
      .rotate({ angle: this.item.angle + this.tilt })
      .scale({ x: this.grow, y: this.grow })
      .opacity(this.alpha)
      .onAppear(() => {
        this.play();
      })
  }

  private play(): void {
    this.getUIContext().keyframeAnimateTo({
      iterations: 1,
      onFinish: () => {
        this.onDone();
      }
    }, [
      {
        duration: 130,
        curve: EASE_OUT,
        event: () => {
          this.grow = 1.28;
          this.alpha = 1;
        }
      },
      {
        duration: 110,
        curve: Curve.EaseInOut,
        event: () => {
          this.grow = 0.94;
        }
      },
      {
        duration: 260,
        curve: Curve.EaseOut,
        event: () => {
          this.grow = 1;
          this.lift = -12;
        }
      },
      {
        duration: 420,
        curve: Curve.EaseIn,
        event: () => {
          this.grow = 1.75;
          this.alpha = 0;
          this.lift = -128;
          this.slide = this.item.drift;
          this.tilt = -this.item.angle * 0.6;
        }
      }
    ]);
  }
}
