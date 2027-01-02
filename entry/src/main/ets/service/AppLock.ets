/**
 * 应用锁：使用系统人脸、指纹或锁屏密码。锁定状态在 appUi.locked。
 */
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { AppError, ErrorKind } from '../common/AppError';
import { appUi } from '../common/AppUi';
import { settings } from './Settings';

/** 离开应用不超过这个时间，回来时不用再次验证 */
const GRACE_MS: number = 30000;
/** 系统错误码：没有录入这种凭据 */
const NOT_ENROLLED: number = 12500010;

@ObservedV2
export class AppLock {
  @Trace authenticating: boolean = false;
  @Trace error: string = '';
  private leftAt: number = 0;
  private current: userAuth.UserAuthInstance | null = null;

  /** 启动时调用一次 */
  start(): void {
    appUi.locked = settings.appLock;
  }

  onBackground(): void {
    this.leftAt = Date.now();
  }

  onForeground(): void {
    if (settings.appLock && this.leftAt > 0 && Date.now() - this.leftAt >= GRACE_MS) {
      appUi.locked = true;
    }
    this.leftAt = 0;
  }

  /** 设备设置了锁屏密码才能使用 */
  available(): boolean {
    return supports(userAuth.UserAuthType.PIN);
  }

  /** 开关前都要先通过验证；返回是否成功 */
  async setEnabled(value: boolean): Promise<boolean> {
    if (value === settings.appLock) {
      return true;
    }
    if (!this.available()) {
      throw new AppError(ErrorKind.UNSUPPORTED, '请先在系统设置里设置锁屏密码');
    }
    if (!await this.verify(value ? '验证身份以开启应用锁' : '验证身份以关闭应用锁')) {
      return false;
    }
    settings.saveAppLock(value);
    return true;
  }

  /** 锁定遮罩出现时调用。失败原因写进 error，不抛错 */
  async unlock(): Promise<void> {
    if (!appUi.locked) {
      return;
    }
    if (pinRemoved()) {
      // 用户关闭了系统锁屏密码，继续锁住只会让人永远进不来；此时设备本身也没有保护。
      settings.saveAppLock(false);
      appUi.locked = false;
      return;
    }
    if (await this.verify('解锁 ArkXtok')) {
      appUi.locked = false;
    }
  }

  private async verify(title: string): Promise<boolean> {
    if (this.authenticating) {
      return false;
    }
    this.authenticating = true;
    this.error = '';
    try {
      const code: number = await this.ask(title);
      if (code === userAuth.UserAuthResultCode.SUCCESS) {
        return true;
      }
      if (code === userAuth.UserAuthResultCode.LOCKED) {
        this.error = '尝试次数过多，请稍后再试';
      } else if (code !== userAuth.UserAuthResultCode.CANCELED) {
        this.error = '验证没有通过，请重试';
      }
      return false;
    } catch (e) {
      this.error = '无法打开系统验证，请重试';
      return false;
    } finally {
      this.current = null;
      this.authenticating = false;
    }
  }

  private ask(title: string): Promise<number> {
    return new Promise<number>((resolve: (value: number) => void, reject: (reason: Error) => void): void => {
      try {
        const types: userAuth.UserAuthType[] = [userAuth.UserAuthType.FACE, userAuth.UserAuthType.FINGERPRINT,
          userAuth.UserAuthType.PIN].filter((type: userAuth.UserAuthType): boolean => supports(type));
        const param: userAuth.AuthParam = {
          challenge: cryptoFramework.createRandom().generateRandomSync(16).data,
          authType: types,
          authTrustLevel: userAuth.AuthTrustLevel.ATL1
        };
        const auth: userAuth.UserAuthInstance = userAuth.getUserAuthInstance(param, { title: title });
        // 保留引用，验证期间不会被回收。
        this.current = auth;
        auth.on('result', {
          onResult: (result: userAuth.UserAuthResult): void => {
            auth.off('result');
            resolve(result.result);
          }
        });
        auth.start();
      } catch (e) {
        reject(new Error('系统验证不可用'));
      }
    });
  }
}

function supports(type: userAuth.UserAuthType): boolean {
  try {
    userAuth.getAvailableStatus(type, userAuth.AuthTrustLevel.ATL1);
    return true;
  } catch (e) {
    return false;
  }
}

/** 系统繁忙等其他错误不算，否则一次偶发错误就会让应用锁失效 */
function pinRemoved(): boolean {
  try {
    userAuth.getAvailableStatus(userAuth.UserAuthType.PIN, userAuth.AuthTrustLevel.ATL1);
    return false;
  } catch (e) {
    return (e as BusinessError).code === NOT_ENROLLED;
  }
}

export const appLock: AppLock = new AppLock();
