import { appUi } from '../../common/AppUi';
import { COLOR_ACCENT_INK, COLOR_DANGER, COLOR_MUTED, COLOR_RAISED, RADIUS_SHEET } from '../Theme';

/** 一次确认框的内容 */
export interface ConfirmContent {
  title: string;
  message: string;
  /** 写清楚动作，例如「删除」「合并恢复」，不要写「确定」 */
  actionLabel: string;
  /** 删除等不可撤销的操作用红色 */
  danger: boolean;
}

/** 需要用户二次确认时使用；取消不触发任何回调 */
export function confirmAction(context: UIContext, content: ConfirmContent, action: () => void): void {
  context.showAlertDialog({
    title: content.title,
    message: content.message,
    autoCancel: true,
    alignment: DialogAlignment.Center,
    cornerRadius: RADIUS_SHEET,
    backgroundColor: COLOR_RAISED,
    backgroundBlurStyle: BlurStyle.NONE,
    primaryButton: {
      value: '取消',
      fontColor: COLOR_MUTED,
      action: () => {
      }
    },
    secondaryButton: {
      value: content.actionLabel,
      fontColor: content.danger ? COLOR_DANGER : COLOR_ACCENT_INK,
      action: () => {
        // 弹窗会留在应用锁遮罩之上，上锁后不能再确认。
        if (!appUi.locked) {
          action();
        }
      }
    }
  });
}

/** 只有一个按钮的说明框 */
export function showMessage(context: UIContext, title: string, message: string): void {
  context.showAlertDialog({
    title: title,
    message: message,
    autoCancel: true,
    alignment: DialogAlignment.Center,
    cornerRadius: RADIUS_SHEET,
    backgroundColor: COLOR_RAISED,
    backgroundBlurStyle: BlurStyle.NONE,
    confirm: {
      value: '知道了',
      fontColor: COLOR_ACCENT_INK,
      action: () => {
      }
    }
  });
}
