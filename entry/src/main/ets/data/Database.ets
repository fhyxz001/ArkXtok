/**
 * 本机数据库：喜欢、下载记录、作者关系、观看进度与在线索引。
 * 写操作全部串行，避免并发事务互相提交。
 */
import { relationalStore } from '@kit.ArkData';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';
import { SerialQueue } from '../common/Async';

export type DbValue = relationalStore.ValueType;
export type DbRow = relationalStore.ValuesBucket;

export interface DbStatement {
  sql: string;
  args: DbValue[];
}

const SCHEMA: string[] = [
  'CREATE TABLE IF NOT EXISTS likes (key TEXT PRIMARY KEY, video TEXT NOT NULL, liked_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, url_cd TEXT NOT NULL, status TEXT NOT NULL, ' +
    'video TEXT NOT NULL, file_path TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)',
  'CREATE INDEX IF NOT EXISTS idx_records_status ON records(status, updated_at)',
  'CREATE TABLE IF NOT EXISTS authors (handle TEXT PRIMARY KEY, display TEXT NOT NULL, relation TEXT NOT NULL, ' +
    'note TEXT NOT NULL, updated_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS watches (key TEXT PRIMARY KEY, video TEXT NOT NULL, position_ms INTEGER NOT NULL, ' +
    'duration_ms INTEGER NOT NULL, watched_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS seen (id TEXT PRIMARY KEY, watched_at INTEGER NOT NULL, finished_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS catalog (key TEXT PRIMARY KEY, video TEXT NOT NULL, indexed_at INTEGER NOT NULL)',
  // 删除也要同步给其他设备，所以单独记录每个条目最后一次变化。
  'CREATE TABLE IF NOT EXISTS sync_state (kind TEXT NOT NULL, key TEXT NOT NULL, updated_at INTEGER NOT NULL, ' +
    'deleted INTEGER NOT NULL, pushed INTEGER NOT NULL, PRIMARY KEY (kind, key))'
];

class Database {
  private opening: Promise<relationalStore.RdbStore> | null = null;
  private readonly writes: SerialQueue = new SerialQueue();

  async query(sql: string, args: DbValue[]): Promise<DbRow[]> {
    const store: relationalStore.RdbStore = await this.open();
    const rows: DbRow[] = [];
    const result: relationalStore.ResultSet = await store.querySql(sql, args);
    try {
      while (result.goToNextRow()) {
        rows.push(result.getRow());
      }
    } finally {
      result.close();
    }
    return rows;
  }

  async run(sql: string, args: DbValue[]): Promise<void> {
    await this.batch([{ sql: sql, args: args }]);
  }

  /** 在一个事务里依次执行，任一失败全部回滚 */
  async batch(statements: DbStatement[]): Promise<void> {
    if (statements.length === 0) {
      return;
    }
    await this.writes.run(async (): Promise<void> => {
      const store: relationalStore.RdbStore = await this.open();
      try {
        store.beginTransaction();
        for (const statement of statements) {
          await store.executeSql(statement.sql, statement.args);
        }
        store.commit();
      } catch (e) {
        try {
          store.rollBack();
        } catch (ignored) {
          // 事务没有成功开始时无需回滚。
        }
        throw new AppError(ErrorKind.STORAGE, '本机数据写入失败，请检查存储空间');
      }
    });
  }

  private open(): Promise<relationalStore.RdbStore> {
    if (this.opening === null) {
      const opening: Promise<relationalStore.RdbStore> = this.create();
      this.opening = opening;
      // 打开失败时允许下次重试。
      opening.catch((): void => {
        this.opening = null;
      });
    }
    return this.opening;
  }

  private async create(): Promise<relationalStore.RdbStore> {
    try {
      const store: relationalStore.RdbStore = await relationalStore.getRdbStore(appContext(),
        { name: 'arkxtok.db', securityLevel: relationalStore.SecurityLevel.S2 });
      for (const sql of SCHEMA) {
        await store.executeSql(sql);
      }
      return store;
    } catch (e) {
      throw new AppError(ErrorKind.STORAGE, '本机数据库无法打开，请检查存储空间');
    }
  }
}

export const database: Database = new Database();

export function rowText(row: DbRow, name: string): string {
  const value: DbValue | undefined = row[name];
  return typeof value === 'string' ? value : '';
}

export function rowNumber(row: DbRow, name: string): number {
  const value: DbValue | undefined = row[name];
  return typeof value === 'number' ? value : 0;
}
