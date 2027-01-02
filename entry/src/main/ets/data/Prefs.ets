/**
 * 轻量设置的存储。敏感内容不放这里，见 Secrets.ets。
 */
import { preferences } from '@kit.ArkData';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';

export class PrefStore {
  private readonly name: string;
  private store: preferences.Preferences | null = null;

  constructor(name: string) {
    this.name = name;
  }

  text(key: string, fallback: string): string {
    const value: preferences.ValueType = this.read(key, fallback);
    return typeof value === 'string' ? value : fallback;
  }

  flag(key: string, fallback: boolean): boolean {
    const value: preferences.ValueType = this.read(key, fallback);
    return typeof value === 'boolean' ? value : fallback;
  }

  number(key: string, fallback: number): number {
    const value: preferences.ValueType = this.read(key, fallback);
    return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
  }

  /** 读取 JSON；不存在或损坏返回 null */
  json(key: string): Object | null {
    const raw: string = this.text(key, '');
    if (raw.length === 0) {
      return null;
    }
    try {
      return JSON.parse(raw) as Object | null;
    } catch (e) {
      return null;
    }
  }

  put(key: string, value: string | number | boolean): void {
    try {
      this.open().putSync(key, value);
    } catch (e) {
      console.error(`ArkXtok 设置写入失败：${this.name}`);
    }
  }

  remove(key: string): void {
    try {
      this.open().deleteSync(key);
    } catch (e) {
      console.error(`ArkXtok 设置删除失败：${this.name}`);
    }
  }

  /** 普通设置：写入失败只影响下次启动，不打断用户 */
  save(): void {
    this.commit().catch((): void => {
      console.error(`ArkXtok 设置保存失败：${this.name}`);
    });
  }

  /** 重要设置：等待落盘，失败抛 AppError */
  async commit(): Promise<void> {
    try {
      await this.open().flush();
    } catch (e) {
      throw new AppError(ErrorKind.STORAGE, '保存失败，请检查手机存储空间');
    }
  }

  /** 设置文件损坏时按默认值继续，不能让应用打不开 */
  private read(key: string, fallback: string | number | boolean): preferences.ValueType {
    try {
      return this.open().getSync(key, fallback);
    } catch (e) {
      return fallback;
    }
  }

  private open(): preferences.Preferences {
    if (this.store === null) {
      this.store = preferences.getPreferencesSync(appContext(), { name: this.name });
    }
    return this.store;
  }
}
