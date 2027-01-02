import { NasEntry } from '../../model/Nas';
import { nasFiles } from '../../service/NasFiles';
import { DuoLoading } from '../motion/DuoLoading';
import { FADE } from '../motion/Motion';
import { COLOR_WHITE, COLOR_WHITE_30, COLOR_WHITE_82, FONT_LABEL } from '../Theme';
import { PlayerSession, PlayerSlot } from './PlayerSession';
import { VideoTextButton } from './PlayerStatus';

/** 指示条最多显示的段数，图片更多时按比例折算 */
const MAX_SEGMENTS: number = 24;
const SLIDE_MS: number = 3200;

/** 图片合集：左右滑动翻看，当前条时自动轮播，单击暂停 */
@ComponentV2
export struct AlbumView {
  @Param @Require session: PlayerSession;
  @Param @Require slot: PlayerSlot;
  /** 分段指示条离底边的距离 */
  @Param bottomGap: number = 0;
  @Local private index: number = 0;

  private playing(): boolean {
    return this.slot.isCurrent() && this.session.active && this.slot.wanted;
  }

  private segments(): number[] {
    const count: number = Math.min(MAX_SEGMENTS, this.slot.item.images.length);
    const out: number[] = [];
    for (let i = 0; i < count; i++) {
      out.push(i);
    }
    return out;
  }

  private lit(segment: number): boolean {
    const total: number = this.slot.item.images.length;
    const at: number = total <= MAX_SEGMENTS ? this.index : Math.floor(this.index * MAX_SEGMENTS / total);
    return segment <= at;
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Swiper() {
        ForEach(this.slot.item.images, (image: NasEntry) => {
          AlbumImage({ connectionKey: this.slot.item.connectionKey, image: image })
        }, (image: NasEntry) => image.path)
      }
      .width('100%')
      .height('100%')
      .loop(false)
      .indicator(false)
      .cachedCount(1)
      .autoPlay(this.playing())
      .interval(SLIDE_MS)
      .onChange((index: number) => {
        this.index = index;
      })

      if (this.slot.item.images.length > 1) {
        Row({ space: 3 }) {
          ForEach(this.segments(), (segment: number) => {
            Row()
              .layoutWeight(1)
              .height(2.5)
              .borderRadius(1.25)
              .backgroundColor(this.lit(segment) ? COLOR_WHITE : COLOR_WHITE_30)
              .animation({ duration: 200 })
          }, (segment: number) => `${segment}`)
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
        .margin({ bottom: this.bottomGap + 8 })
        .hitTestBehavior(HitTestMode.None)
        .accessibilityText(`第 ${this.index + 1} 张，共 ${this.slot.item.images.length} 张`)
      }
    }
    .width('100%')
    .height('100%')
  }
}

@ComponentV2
struct AlbumImage {
  @Param @Require connectionKey: string;
  @Param @Require image: NasEntry;
  @Local private uri: string = '';
  @Local private failed: boolean = false;
  private gone: boolean = false;

  aboutToAppear(): void {
    this.fetch();
  }

  aboutToDisappear(): void {
    this.gone = true;
  }

  private async fetch(): Promise<void> {
    this.failed = false;
    try {
      const uri: string = await nasFiles.imageFile(this.connectionKey, this.image);
      if (!this.gone) {
        this.uri = uri;
      }
    } catch (e) {
      if (!this.gone) {
        this.failed = true;
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.failed) {
        Column({ space: 6 }) {
          Text('图片加载失败')
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_WHITE_82)
          VideoTextButton({
            label: '重试',
            filled: true,
            onTap: () => {
              this.fetch();
            }
          })
        }
      } else if (this.uri.length === 0) {
        DuoLoading()
      } else {
        Image(this.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Contain)
          .draggable(false)
          .transition(FADE)
          .accessibilityText(this.image.name)
          .onError(() => {
            this.failed = true;
          })
      }
    }
    .width('100%')
    .height('100%')
  }
}
