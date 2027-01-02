import { errorText } from '../../common/AppError';
import { nasHub } from '../../service/NasHub';
import { PrimaryButton } from '../ui/Buttons';
import { FormField } from '../ui/Fields';
import { SwitchRow } from '../ui/Rows';

/** NAS 共用账号：填一次，WebDAV 与 OpenList 都用它 */
@ComponentV2
export struct AccountForm {
  @Event onSaved: () => void = () => {
  };
  @Local private username: string = '';
  @Local private password: string = '';
  @Local private remember: boolean = true;
  @Local private busy: boolean = false;
  @Local private error: string = '';

  aboutToAppear(): void {
    if (nasHub.profile !== null) {
      this.username = nasHub.profile.username;
      this.remember = nasHub.profile.username.length === 0 || nasHub.profile.rememberPassword;
    }
  }

  private ready(): boolean {
    return this.username.trim().length > 0 && (this.password.length > 0 || nasHub.hasPassword);
  }

  private async save(): Promise<void> {
    if (!this.ready() || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await nasHub.setAccount(this.username.trim(), this.password, this.remember);
      this.password = '';
      this.onSaved();
    } catch (e) {
      this.error = errorText(e, '无法保存账号，请重试');
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 14 }) {
      FormField({
        label: '用户名',
        value: this.username,
        limit: 128,
        kind: InputType.USER_NAME,
        enterKey: EnterKeyType.Next,
        onInput: (value: string) => {
          this.username = value;
          this.error = '';
        }
      })
      FormField({
        label: '密码',
        value: this.password,
        placeholder: nasHub.hasPassword ? '已保存，留空表示不修改' : '',
        limit: 256,
        kind: InputType.Password,
        error: this.error,
        onInput: (value: string) => {
          this.password = value;
          this.error = '';
        },
        onDone: () => {
          this.save();
        }
      })
      SwitchRow({
        label: '记住密码',
        note: '加密保存在这台手机，只发给这台 NAS',
        inset: 0,
        checked: this.remember,
        onToggle: (next: boolean) => {
          this.remember = next;
        }
      })
      PrimaryButton({
        label: '保存并检测',
        busy: this.busy,
        usable: this.ready(),
        onTap: () => {
          this.save();
        }
      })
    }
    .width('100%')
  }
}
