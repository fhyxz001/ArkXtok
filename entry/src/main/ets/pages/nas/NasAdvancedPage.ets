import { IdParam } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { NasServiceConfig, NasServiceKind, NasServiceState } from '../../model/Nas';
import { nasHub } from '../../service/NasHub';
import { serviceOf, shownServices } from '../../components/nas/ServiceList';
import { FADE } from '../../components/motion/Motion';
import { SlideTabs } from '../../components/motion/SlideTabs';
import { COLOR_BG, COLOR_MUTED, FONT_LABEL, PAGE_GUTTER } from '../../components/Theme';
import { PrimaryButton, TextAction } from '../../components/ui/Buttons';
import { EmptyView } from '../../components/ui/EmptyView';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { SwitchRow } from '../../components/ui/Rows';

@Builder
export function NasAdvancedBuilder(_name: string, param: Object | null) {
  NasAdvancedPage({ kind: param instanceof IdParam ? param.id : '' })
}

/** 一个服务的表单。切换服务时用 key 重建，不会把上一个服务的输入带过来 */
@ComponentV2
struct ServiceForm {
  @Param @Require kind: NasServiceKind;
  @Local private enabledNow: boolean = true;
  @Local private port: string = '';
  @Local private tls: boolean = false;
  @Local private basePath: string = '';
  @Local private ownAccount: boolean = false;
  @Local private username: string = '';
  @Local private password: string = '';
  @Local private token: string = '';
  @Local private custom: boolean = false;
  @Local private error: string = '';
  @Local private busy: boolean = false;
  @Local private tokenBusy: boolean = false;
  @Local private tokenError: string = '';

  aboutToAppear(): void {
    this.load();
  }

  private load(): void {
    const state: NasServiceState | null = serviceOf(this.kind);
    if (state === null) {
      return;
    }
    const config: NasServiceConfig = state.config;
    this.enabledNow = config.enabled;
    this.port = config.port > 0 ? `${config.port}` : '';
    this.tls = config.tls;
    this.basePath = config.basePath;
    this.ownAccount = config.ownAccount;
    this.username = config.username;
    this.custom = config.custom;
    this.password = '';
    this.error = '';
  }

  private isXtok(): boolean {
    return this.kind === NasServiceKind.XTOK;
  }

  private async save(): Promise<void> {
    const port: number = Number(this.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) {
      this.error = '端口要在 1 到 65535 之间';
      return;
    }
    if (this.ownAccount && !this.isXtok() && this.username.trim().length === 0) {
      this.error = '请填写这个服务的用户名，或改用共用账号';
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const config: NasServiceConfig = {
        kind: this.kind,
        enabled: this.enabledNow,
        port: port,
        tls: this.tls,
        basePath: this.basePath.trim(),
        ownAccount: this.ownAccount && !this.isXtok(),
        username: this.username.trim(),
        custom: true
      };
      await nasHub.setService(config, this.password);
      this.load();
      notices.show('已保存，正在重新检测');
    } catch (e) {
      this.error = errorText(e, '保存失败，请检查填写的内容');
    } finally {
      this.busy = false;
    }
  }

  private async reset(): Promise<void> {
    this.busy = true;
    try {
      await nasHub.resetService(this.kind);
      this.load();
      notices.show('已恢复自动设置');
    } catch (e) {
      this.error = errorText(e, '恢复失败，请重试');
    } finally {
      this.busy = false;
    }
  }

  private async useToken(): Promise<void> {
    if (this.token.trim().length === 0 || this.tokenBusy) {
      return;
    }
    this.tokenBusy = true;
    this.tokenError = '';
    try {
      await nasHub.useToken(this.token.trim());
      this.token = '';
      notices.show('密钥有效，已连接');
    } catch (e) {
      this.tokenError = errorText(e, '密钥无效或服务没有响应');
    } finally {
      this.tokenBusy = false;
    }
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        SwitchRow({
          label: '启用这个服务',
          note: this.custom ? '正在使用手动设置，自动识别不会覆盖' : '端口和路径由自动识别得到',
          inset: 0,
          checked: this.enabledNow,
          onToggle: (next: boolean) => {
            this.enabledNow = next;
          }
        })
        FormField({
          label: '端口',
          value: this.port,
          kind: InputType.Number,
          limit: 5,
          onInput: (value: string) => {
            this.port = value;
            this.error = '';
          }
        })
        SwitchRow({
          label: '使用 HTTPS',
          note: '局域网一般不需要；证书必须受系统信任',
          inset: 0,
          checked: this.tls,
          onToggle: (next: boolean) => {
            this.tls = next;
          }
        })
        if (!this.isXtok()) {
          FormField({
            label: '根路径',
            value: this.basePath,
            placeholder: '例如 /dav，留空表示根目录',
            limit: 300,
            onInput: (value: string) => {
              this.basePath = value;
              this.error = '';
            }
          })
          SwitchRow({
            label: '单独的账号',
            note: '关闭时使用 NAS 共用账号',
            inset: 0,
            checked: this.ownAccount,
            onToggle: (next: boolean) => {
              this.ownAccount = next;
            }
          })
          if (this.ownAccount) {
            Column({ space: 14 }) {
              FormField({
                label: '用户名',
                value: this.username,
                kind: InputType.USER_NAME,
                limit: 128,
                onInput: (value: string) => {
                  this.username = value;
                  this.error = '';
                }
              })
              FormField({
                label: '密码',
                value: this.password,
                placeholder: '留空表示不修改',
                kind: InputType.Password,
                limit: 256,
                onInput: (value: string) => {
                  this.password = value;
                  this.error = '';
                }
              })
            }
            .width('100%')
            .transition(FADE)
          }
        }
        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(FONT_LABEL)
            .lineHeight(20)
            .fontColor($r('app.color.danger'))
            .width('100%')
            .transition(FADE)
        }
        PrimaryButton({
          label: '保存',
          busy: this.busy,
          onTap: () => {
            this.save();
          }
        })
        if (this.custom) {
          TextAction({
            label: '恢复自动设置',
            ink: COLOR_MUTED,
            usable: !this.busy,
            onTap: () => {
              this.reset();
            }
          })
        }
        if (this.isXtok()) {
          Column({ space: 14 }) {
            FormField({
              label: '访问密钥（旧版服务端）',
              value: this.token,
              kind: InputType.Password,
              limit: 512,
              help: '服务端没有配对码功能时使用，就是环境变量里设置的 XTOK_API_TOKEN。',
              error: this.tokenError,
              onInput: (value: string) => {
                this.token = value;
                this.tokenError = '';
              },
              onDone: () => {
                this.useToken();
              }
            })
            PrimaryButton({
              label: '用密钥连接',
              busy: this.tokenBusy,
              usable: this.token.trim().length > 0,
              onTap: () => {
                this.useToken();
              }
            })
          }
          .width('100%')
          .margin({ top: 14 })
        }
      }
      .width('100%')
      .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 10, bottom: appUi.bottomInset + 28 })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
  }
}

/** 高级设置：端口、HTTPS、根路径、单独账号与访问密钥 */
@ComponentV2
struct NasAdvancedPage {
  @Param kind: string = '';
  @Local private index: number = 0;

  aboutToAppear(): void {
    this.index = Math.max(0, this.kinds.findIndex((item: NasServiceKind): boolean => item === this.kind));
  }

  @Computed
  get kinds(): NasServiceKind[] {
    return shownServices().map((item: NasServiceState): NasServiceKind => item.kind);
  }

  @Computed
  get labels(): string[] {
    return shownServices().map((item: NasServiceState): string => item.label);
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '高级设置' })
        if (this.kinds.length > 0) {
          SlideTabs({
            labels: this.labels,
            active: this.index,
            centered: true,
            onPick: (index: number) => {
              this.index = index;
            }
          })
          Column() {
            ForEach(this.kinds.slice(this.index, this.index + 1), (item: NasServiceKind) => {
              ServiceForm({ kind: item })
            }, (item: NasServiceKind) => item)
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          Column() {
            EmptyView({
              icon: $r('app.media.ic_nas'),
              title: '还没有设置 NAS',
              message: '先填写 NAS 的局域网 IP，再来修改单个服务。'
            })
          }
          .width('100%')
          .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
