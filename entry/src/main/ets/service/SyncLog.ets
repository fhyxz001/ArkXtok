/**
 * 记录本机对「喜欢 / 进度 / 稍后再看 / 作者」的每次修改，供 Sync.ets 上传。
 * 无痕模式下不产生任何记录。
 */
import { database, DbStatement } from '../data/Database';
import { settings } from './Settings';

export enum SyncKind {
  LIKE = 'like',
  PROGRESS = 'progress',
  LATER = 'later',
  AUTHOR = 'author'
}

class SyncLog {
  private listener: () => void = (): void => {
  };

  onChange(listener: () => void): void {
    this.listener = listener;
  }

  /** 与业务写入放进同一个事务，保证不会只成功一半；无痕时返回空数组 */
  statements(kind: SyncKind, key: string, deleted: boolean, updatedAtSec: number): DbStatement[] {
    if (settings.incognito || key.length === 0) {
      return [];
    }
    return [{
      sql: 'INSERT OR REPLACE INTO sync_state(kind, key, updated_at, deleted, pushed) VALUES(?,?,?,?,0)',
      args: [kind, key, updatedAtSec, deleted ? 1 : 0]
    }];
  }

  /** 单独记录一次修改（业务数据不在数据库里时使用） */
  async note(kind: SyncKind, key: string, deleted: boolean): Promise<void> {
    await database.batch(this.statements(kind, key, deleted, Math.floor(Date.now() / 1000)));
    this.changed();
  }

  changed(): void {
    if (!settings.incognito) {
      this.listener();
    }
  }
}

export const syncLog: SyncLog = new SyncLog();