import { errorText } from '../../common/AppError';
import { nasHub } from '../../service/NasHub';
import { Haptics } from '../motion/Haptics';
import { DUR_FAST, EASE_OUT } from '../motion/Motion';
import {
  COLOR_ACCENT,
  COLOR_BORDER,
  COLOR_BORDER_STRONG,
  COLOR_DANGER,
  COLOR_FILL,
  COLOR_INK,
  COLOR_MUTED,
  FONT_HEADLINE,
  FONT_SMALL,
  RADIUS_COVER
} from '../Theme';

const LENGTH: number = 6;
const CELLS: number[] = [0, 1, 2, 3, 4, 5];

/**
 * 6 位配对码：填满自动提交。
 * 六个格子只负责显示，真正的输入框透明地盖在上面，所以键盘、粘贴和读屏都能正常使用。
 */
@ComponentV2
export struct PairCode {
  @Event onPaired: () => void = () => {
  };
  @Local private code: string = '';
  @Local private focused: boolean = false;
  @Local private busy: boolean = false;
  @Local private error: string = '';
  @Local private shake: number = 0;

  private input(value: string): void {
    const digits: string = value.replace(new RegExp('\\D', 'g'), '').substring(0, LENGTH);
    if (digits === this.code) {
      return;
    }
    this.code = digits;
    this.error = '';
    if (digits.length === LENGTH) {
      this.submit();
    }
  }

  private async submit(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await nasHub.pair(this.code);
      Haptics.pop();
      this.onPaired();
    } catch (e) {
      this.error = errorText(e, '配对失败，请重试');
      this.code = '';
      this.reject();
    } finally {
      this.busy = false;
    }
  }

  /** 左右抖动，提示配对码不对 */
  private reject(): void {
    Haptics.heavy();
    this.getUIContext().keyframeAnimateTo({ iterations: 1 }, [
      {
        duration: 60,
        event: () => {
          this.shake = -9;
        }
      },
      {
        duration: 80,
        event: () => {
          this.shake = 8;
        }
      },
      {
        duration: 70,
        event: () => {
          this.shake = -4;
        }
      },
      {
        duration: 70,
        event: () => {
          this.shake = 0;
        }
      }
    ]);
  }

  private edge(index: number): ResourceColor {
    if (this.error.length > 0) {
      return COLOR_DANGER;
    }
    if (this.focused && index === Math.min(this.code.length, LENGTH - 1)) {
      return COLOR_ACCENT;
    }
    return index < this.code.length ? COLOR_BORDER_STRONG : COLOR_BORDER;
  }

  build() {
    Column({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        Row({ space: 8 }) {
          ForEach(CELLS, (index: number) => {
            Column() {
              Text(index < this.code.length ? this.code.charAt(index) : '')
                .fontSize(FONT_HEADLINE)
                .fontWeight(FontWeight.Bold)
                .fontColor(COLOR_INK)
                .maxFontScale(1.3)
            }
            .layoutWeight(1)
            .height(54)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(COLOR_FILL)
            .borderRadius(RADIUS_COVER)
            .borderWidth(1.5)
            .borderColor(this.edge(index))
            .animation({ duration: DUR_FAST, curve: EASE_OUT })
          }, (index: number) => `${index}`)
        }
        .width('100%')
        .translate({ x: this.shake })
        .opacity(this.busy ? 0.5 : 1)
        .accessibilityLevel('no-hide-descendants')

        TextInput({ text: this.code })
          .type(InputType.Number)
          .maxLength(LENGTH)
          .width('100%')
          .height(54)
          .padding(0)
          .fontColor(Color.Transparent)
          .caretColor(Color.Transparent)
          .selectedBackgroundColor(Color.Transparent)
          .backgroundColor(Color.Transparent)
          .enabled(!this.busy)
          .accessibilityText('6 位配对码')
          .onFocus(() => {
            this.focused = true;
          })
          .onBlur(() => {
            this.focused = false;
          })
          .onChange((value: string) => {
            this.input(value);
          })

        if (this.busy) {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(COLOR_ACCENT)
        }
      }
      .width('100%')

      Text(this.error.length > 0 ? this.error : '在 NAS 网页后台打开「设备与配对」，输入显示的 6 位数字')
        .fontSize(FONT_SMALL)
        .lineHeight(18)
        .fontColor(this.error.length > 0 ? COLOR_DANGER : COLOR_MUTED)
        .width('100%')
    }
    .width('100%')
  }
}
