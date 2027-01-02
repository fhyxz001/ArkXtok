import {
  COLOR_ACCENT,
  COLOR_BORDER,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_FILL,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  RADIUS_COVER,
  TOUCH_SIZE
} from '../Theme';
import { TextAction, ToolButton } from './Buttons';

class InputCounter {
  static count: number = 0;
}

function nextInputId(): string {
  InputCounter.count++;
  return `search-input-${InputCounter.count}`;
}

/** 表单输入框：标签在上，说明或错误在下 */
@ComponentV2
export struct FormField {
  @Param @Require label: string;
  @Param value: string = '';
  @Param placeholder: string = '';
  @Param help: string = '';
  @Param error: string = '';
  @Param kind: InputType = InputType.Normal;
  @Param limit: number = 200;
  @Param usable: boolean = true;
  @Param enterKey: EnterKeyType = EnterKeyType.Done;
  @Event onInput: (value: string) => void = () => {
  };
  @Event onDone: () => void = () => {
  };
  @Local focused: boolean = false;

  build() {
    Column({ space: 6 }) {
      if (this.label.length > 0) {
        Text(this.label)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_MUTED)
      }
      TextInput({ text: this.value, placeholder: this.placeholder })
        .type(this.kind)
        .maxLength(this.limit)
        .enterKeyType(this.enterKey)
        .showPasswordIcon(this.kind === InputType.Password)
        .fontSize(FONT_BODY)
        .fontColor(COLOR_INK)
        .placeholderColor(COLOR_FAINT)
        .placeholderFont({ size: FONT_BODY })
        .caretColor(COLOR_ACCENT)
        .backgroundColor(COLOR_CARD)
        .borderRadius(RADIUS_COVER)
        .borderWidth(1)
        .borderColor(this.error.length > 0 ? COLOR_DANGER : (this.focused ? COLOR_ACCENT : COLOR_BORDER))
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .constraintSize({ minHeight: TOUCH_SIZE })
        .enabled(this.usable)
        .opacity(this.usable ? 1 : 0.5)
        .accessibilityText(this.label)
        .onFocus(() => {
          this.focused = true;
        })
        .onBlur(() => {
          this.focused = false;
        })
        .onChange((value: string) => {
          // 父组件回写同一个值时也会触发，避免来回刷新。
          if (value !== this.value) {
            this.onInput(value);
          }
        })
        .onSubmit(() => {
          this.onDone();
        })
      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(FONT_SMALL)
          .lineHeight(17)
          .fontColor(COLOR_DANGER)
      } else if (this.help.length > 0) {
        Text(this.help)
          .fontSize(FONT_SMALL)
          .lineHeight(17)
          .fontColor(COLOR_MUTED)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

/** 搜索栏：返回 + 输入框 + 搜索 */
@ComponentV2
export struct SearchHeader {
  @Param value: string = '';
  @Param placeholder: string = '';
  /** 出现时自动弹出键盘 */
  @Param autoFocus: boolean = true;
  @Event onInput: (value: string) => void = () => {
  };
  @Event onSearch: () => void = () => {
  };
  @Event onBack: () => void = () => {
  };
  private controller: TextInputController = new TextInputController();
  private inputId: string = nextInputId();

  /** 搜索栏可能是页面中途换出来的，默认焦点不会生效，所以主动申请 */
  private focusInput(): void {
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(this.inputId);
      } catch (e) {
        // 页面已经离开时申请不到焦点。
      }
    }, 120);
  }

  build() {
    Row() {
      ToolButton({
        icon: $r('app.media.ic_back'),
        label: '返回',
        onTap: () => {
          this.onBack();
        }
      })
      Row() {
        Image($r('app.media.ic_search'))
          .width(18)
          .height(18)
          .fillColor(COLOR_MUTED)
          .margin({ left: 12 })
        TextInput({ text: this.value, placeholder: this.placeholder, controller: this.controller })
          .type(InputType.Normal)
          .maxLength(120)
          .enterKeyType(EnterKeyType.Search)
          .fontSize(FONT_BODY)
          .fontColor(COLOR_INK)
          .placeholderColor(COLOR_FAINT)
          .placeholderFont({ size: FONT_LABEL })
          .caretColor(COLOR_ACCENT)
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .padding({ left: 8, right: 4, top: 8, bottom: 8 })
          .id(this.inputId)
          .layoutWeight(1)
          .onChange((value: string) => {
            if (value !== this.value) {
              this.onInput(value);
            }
          })
          .onSubmit(() => {
            this.onSearch();
          })
        if (this.value.length > 0) {
          ToolButton({
            icon: $r('app.media.ic_close'),
            label: '清空',
            tint: COLOR_MUTED,
            iconSize: 14,
            onTap: () => {
              this.onInput('');
            }
          })
        }
      }
      .layoutWeight(1)
      .constraintSize({ minHeight: 40 })
      .backgroundColor(COLOR_FILL)
      .borderRadius(RADIUS_COVER)

      TextAction({
        label: '搜索',
        onTap: () => {
          this.controller.stopEditing();
          this.onSearch();
        }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 4 })
    .onAppear(() => {
      if (this.autoFocus) {
        this.focusInput();
      }
    })
  }
}
