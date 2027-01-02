import { Haptics } from '../motion/Haptics';
import {
  COLOR_ACCENT,
  COLOR_ACCENT_INK,
  COLOR_BORDER_STRONG,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_FILL_PRESS,
  COLOR_INK,
  COLOR_MUTED,
  FONT_BODY,
  FONT_LABEL,
  FONT_SMALL,
  RADIUS_CARD
} from '../Theme';

const ROW_MIN_HEIGHT: number = 54;

/** 菜单、设置里的一行操作：图标 + 文字 + 右侧说明 */
@ComponentV2
export struct ActionRow {
  @Param icon: Resource | null = null;
  @Param @Require label: string;
  /** 第二行小字说明 */
  @Param note: string = '';
  /** 右侧的当前值 */
  @Param detail: string = '';
  @Param ink: ResourceColor = COLOR_INK;
  /** 显示右箭头，表示会进入下一页 */
  @Param arrow: boolean = false;
  @Param usable: boolean = true;
  @Param busy: boolean = false;
  /** 只展示信息，没有点击反馈 */
  @Param inert: boolean = false;
  @Event onTap: () => void = () => {
  };

  build() {
    Row({ space: 14 }) {
      if (this.icon !== null) {
        Image(this.icon)
          .width(22)
          .height(22)
          .fillColor(this.ink)
          .draggable(false)
      }
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(FONT_BODY)
          .fontColor(this.ink)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.note.length > 0) {
          Text(this.note)
            .fontSize(FONT_SMALL)
            .lineHeight(17)
            .fontColor(COLOR_MUTED)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.busy) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(COLOR_MUTED)
      } else if (this.detail.length > 0) {
        Text(this.detail)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '44%' })
      }
      if (this.arrow) {
        Image($r('app.media.ic_chevron_right'))
          .width(14)
          .height(14)
          .fillColor(COLOR_FAINT)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: 20, right: 18, top: 10, bottom: 10 })
    .opacity(this.usable ? 1 : 0.4)
    .enabled(this.usable && !this.busy && !this.inert)
    .stateStyles({
      normal: {
        .backgroundColor(Color.Transparent)
      },
      pressed: {
        .backgroundColor(COLOR_FILL_PRESS)
      }
    })
    .accessibilityGroup(true)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** 开关行：整行可点，右侧开关只负责显示 */
@ComponentV2
export struct SwitchRow {
  @Param icon: Resource | null = null;
  @Param @Require label: string;
  @Param note: string = '';
  @Param checked: boolean = false;
  @Param usable: boolean = true;
  /** 左右留白；放在已有留白的表单里时传 0 */
  @Param inset: number = 20;
  @Event onToggle: (next: boolean) => void = () => {
  };

  build() {
    Row({ space: 14 }) {
      if (this.icon !== null) {
        Image(this.icon)
          .width(22)
          .height(22)
          .fillColor(COLOR_INK)
          .draggable(false)
      }
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(FONT_BODY)
          .fontColor(COLOR_INK)
        if (this.note.length > 0) {
          Text(this.note)
            .fontSize(FONT_SMALL)
            .lineHeight(17)
            .fontColor(COLOR_MUTED)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.checked })
        .selectedColor(COLOR_ACCENT)
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: this.inset, right: Math.max(0, this.inset - 4), top: 10, bottom: 10 })
    .opacity(this.usable ? 1 : 0.4)
    .enabled(this.usable)
    .stateStyles({
      normal: {
        .backgroundColor(Color.Transparent)
      },
      pressed: {
        .backgroundColor(COLOR_FILL_PRESS)
      }
    })
    .accessibilityGroup(true)
    .accessibilityText(`${this.label}，${this.checked ? '已开启' : '已关闭'}${this.note.length > 0 ? '，' : ''}${this.note}`)
    .onClick(() => {
      Haptics.tick();
      this.onToggle(!this.checked);
    })
  }
}

/** 单选行，选中项显示勾 */
@ComponentV2
export struct ChoiceRow {
  @Param @Require label: string;
  @Param note: string = '';
  @Param chosen: boolean = false;
  @Event onPick: () => void = () => {
  };

  build() {
    Row({ space: 14 }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(FONT_BODY)
          .fontWeight(this.chosen ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.chosen ? COLOR_ACCENT_INK : COLOR_INK)
        if (this.note.length > 0) {
          Text(this.note)
            .fontSize(FONT_SMALL)
            .lineHeight(17)
            .fontColor(COLOR_MUTED)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Image(this.chosen ? $r('app.media.ic_check_circle') : $r('app.media.ic_circle'))
        .width(22)
        .height(22)
        .fillColor(this.chosen ? COLOR_ACCENT_INK : COLOR_BORDER_STRONG)
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: 20, right: 20, top: 10, bottom: 10 })
    .stateStyles({
      normal: {
        .backgroundColor(Color.Transparent)
      },
      pressed: {
        .backgroundColor(COLOR_FILL_PRESS)
      }
    })
    .accessibilityGroup(true)
    .accessibilityText(`${this.label}${this.chosen ? '，已选中' : ''}`)
    .onClick(() => {
      Haptics.tick();
      this.onPick();
    })
  }
}

/** 一组设置行的卡片外框 */
@ComponentV2
export struct SettingsGroup {
  @Param title: string = '';
  @BuilderParam rows: () => void = this.noRows;

  @Builder
  noRows() {
  }

  build() {
    Column() {
      if (this.title.length > 0) {
        Text(this.title)
          .fontSize(FONT_LABEL)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_MUTED)
          .width('100%')
          .padding({ left: 20, right: 20, top: 12, bottom: 2 })
      }
      this.rows()
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .backgroundColor(COLOR_CARD)
    .borderRadius(RADIUS_CARD)
    .clip(true)
  }
}

/** 卡片或面板里的说明文字 */
@ComponentV2
export struct NoteText {
  @Param @Require text: string;
  @Param ink: ResourceColor = COLOR_MUTED;

  build() {
    Text(this.text)
      .fontSize(FONT_SMALL)
      .lineHeight(18)
      .fontColor(this.ink)
      .width('100%')
      .padding({ left: 20, right: 20, top: 6, bottom: 8 })
  }
}
