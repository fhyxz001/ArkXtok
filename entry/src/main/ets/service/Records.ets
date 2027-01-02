/**
 * 下载 / 删除 / 不感兴趣记录，以及作者关注与屏蔽。
 */
import { errorText } from '../common/AppError';
import { notices } from '../common/Notices';
import { database, DbRow, DbStatement, rowNumber, rowText } from '../data/Database';
import {
  AuthorRecord, AuthorRelation, RecordStatus, VideoFlags, VideoItem, VideoRecord
} from '../model/Video';
import { decodeVideo, encodeVideo } from '../model/VideoCodec';
import { SyncKind, syncLog } from './SyncLog';

const NO_FLAGS: VideoFlags = {
  downloaded: false,
  deletedBefore: false,
  ignored: false,
  relation: AuthorRelation.NONE
};

@ObservedV2
export class Records {
  @Trace follows: AuthorRecord[] = [];
  @Trace blocks: AuthorRecord[] = [];
  /** 已下载 / 已删除 / 不感兴趣，新的在前 */
  @Trace downloaded: VideoRecord[] = [];
  @Trace deleted: VideoRecord[] = [];
  @Trace ignored: VideoRecord[] = [];
  @Trace loaded: boolean = false;
  /** 每次变化加一；在 build() 里读到它就会随数据刷新 */
  @Trace private version: number = 0;
  private byId: Map<string, VideoRecord> = new Map<string, VideoRecord>();
  private byAlias: Map<string, VideoRecord> = new Map<string, VideoRecord>();
  private relations: Map<string, AuthorRecord> = new Map<string, AuthorRecord>();
  private readonly listeners: (() => void)[] = [];
  private readonly feedback: ((video: VideoItem, weight: number) => void)[] = [];

  async load(): Promise<void> {
    const rows: DbRow[] = await database.query('SELECT * FROM records ORDER BY updated_at DESC', []);
    const all: VideoRecord[] = [];
    for (const row of rows) {
      const record: VideoRecord | null = this.readRecord(row);
      if (record !== null) {
        all.push(record);
      }
    }
    const authors: AuthorRecord[] = (await database.query('SELECT * FROM authors ORDER BY updated_at DESC', []))
      .map((row: DbRow): AuthorRecord => ({
        handle: rowText(row, 'handle'),
        displayHandle: rowText(row, 'display'),
        relation: rowText(row, 'relation') === AuthorRelation.BLOCK ? AuthorRelation.BLOCK : AuthorRelation.FOLLOW,
        note: rowText(row, 'note'),
        updatedAt: rowNumber(row, 'updated_at')
      }));
    this.publishRecords(all);
    this.publishAuthors(authors);
    this.loaded = true;
  }

  /** 信息流据此重新筛选 */
  onChange(listener: () => void): void {
    this.listeners.push(listener);
  }

  /** 本机推荐据此学习，避免与 recommender 互相引用 */
  onFeedback(listener: (video: VideoItem, weight: number) => void): void {
    this.feedback.push(listener);
  }

  /** 可在 build() 中直接调用，状态变化时自动刷新 */
  flags(video: VideoItem): VideoFlags {
    if (this.version < 0) {
      return NO_FLAGS;
    }
    const record: VideoRecord | null = this.find(video);
    const status: RecordStatus | null = record === null ? null : record.status;
    return {
      downloaded: status === RecordStatus.DOWNLOADED,
      deletedBefore: status === RecordStatus.DELETED,
      ignored: status === RecordStatus.IGNORED,
      relation: this.relation(video.author)
    };
  }

  relation(handle: string): AuthorRelation {
    const found: AuthorRecord | undefined = this.version < 0 ? undefined :
      this.relations.get(normalizeHandle(handle));
    return found === undefined ? AuthorRelation.NONE : found.relation;
  }

  /** 关注、屏蔽或取消；自动弹出带「撤销」的提示 */
  setRelation(handle: string, relation: AuthorRelation, note: string = ''): void {
    const key: string = normalizeHandle(handle);
    const display: string = handle.trim().replace(new RegExp('^@+'), '');
    const previous: AuthorRecord | undefined = this.relations.get(key);
    const old: AuthorRelation = previous === undefined ? AuthorRelation.NONE : previous.relation;
    if (key.length === 0 || old === relation) {
      return;
    }
    this.writeRelation(key, display, relation, note, nowSec()).then((): void => {
      let message: string = `已关注 @${display}`;
      if (relation === AuthorRelation.BLOCK) {
        message = `已屏蔽 @${display}`;
      } else if (relation === AuthorRelation.NONE) {
        message = old === AuthorRelation.BLOCK ? `已解除屏蔽 @${display}` : `已取消关注 @${display}`;
      }
      notices.showAction(message, '撤销', (): void => {
        this.writeRelation(key, previous === undefined ? display : previous.displayHandle, old,
          previous === undefined ? '' : previous.note, nowSec()).catch((e: Object): void => this.fail(e));
      });
    }).catch((e: Object): void => this.fail(e));
  }

  /** 供同步使用：不提示、不再次上传。relation 为 NONE 表示取消 */
  async applyRelations(authors: AuthorRecord[]): Promise<void> {
    let statements: DbStatement[] = [];
    for (const item of authors) {
      const key: string = normalizeHandle(item.handle);
      const known: AuthorRecord | undefined = this.relations.get(key);
      if (key.length > 0) {
        statements = statements.concat(this.relationStatements(key, item.displayHandle, item.relation,
          known === undefined ? '' : known.note, item.updatedAt));
      }
    }
    if (statements.length > 0) {
      await database.batch(statements);
      await this.load();
    }
  }

  /** 不感兴趣；自动弹出带「撤销」的提示，并从信息流中移除 */
  ignore(video: VideoItem): void {
    if (this.flags(video).ignored) {
      return;
    }
    this.mark(video, RecordStatus.IGNORED, '').then((): void => {
      this.emitFeedback(video, -10);
      notices.showAction('已隐藏此视频', '撤销', (): void => this.restoreIgnored(video));
    }).catch((e: Object): void => this.fail(e));
  }

  restoreIgnored(video: VideoItem): void {
    const record: VideoRecord | null = this.find(video);
    // 隐藏后又下载过的视频不能被撤销成「未下载」。
    if (record === null || record.status !== RecordStatus.IGNORED) {
      return;
    }
    this.delete(record.video.id).then((): void => {
      this.emitFeedback(video, 10);
      notices.show('已恢复显示');
    }).catch((e: Object): void => this.fail(e));
  }

  /** 只移除记录，不删除文件；之后可以重新下载 */
  removeRecord(videoId: string): void {
    this.delete(videoId).then((): void => notices.show('已移除记录，可再次下载'))
      .catch((e: Object): void => this.fail(e));
  }

  /** 供下载与本地视频服务使用 */
  async mark(video: VideoItem, status: RecordStatus, filePath: string): Promise<void> {
    const now: number = nowSec();
    const previous: VideoRecord | null = this.find(video);
    const record: VideoRecord = {
      video: video,
      status: status,
      filePath: filePath,
      createdAt: previous === null ? now : previous.createdAt,
      updatedAt: now
    };
    const statements: DbStatement[] = [];
    if (previous !== null && previous.video.id !== video.id) {
      // 同一视频换了 ID（按 url_cd 识别），旧记录要一并替换。
      statements.push({ sql: 'DELETE FROM records WHERE id = ?', args: [previous.video.id] });
    }
    statements.push({
      sql: 'INSERT OR REPLACE INTO records(id, url_cd, status, video, file_path, created_at, updated_at) ' +
        'VALUES(?,?,?,?,?,?,?)',
      args: [video.id, video.urlCd, status, encodeVideo(video), filePath, record.createdAt, now]
    });
    await database.batch(statements);
    const rest: VideoRecord[] = Array.from(this.byId.values()).filter((item: VideoRecord): boolean =>
      item.video.id !== video.id && (previous === null || item.video.id !== previous.video.id));
    this.publishRecords([record].concat(rest));
  }

  /** 已下载文件的路径；没有则为空字符串 */
  downloadedPath(video: VideoItem): string {
    const record: VideoRecord | null = this.find(video);
    return record !== null && record.status === RecordStatus.DOWNLOADED ? record.filePath : '';
  }

  find(video: VideoItem): VideoRecord | null {
    const direct: VideoRecord | undefined = this.byId.get(video.id);
    const alias: VideoRecord | undefined = video.urlCd.length > 0 ?
      this.byId.get(video.urlCd) ?? this.byAlias.get(video.urlCd) : undefined;
    // 旧记录可能用别名保存；只要有一条是已下载就以它为准。
    if (alias !== undefined && (direct === undefined || alias.status === RecordStatus.DOWNLOADED)) {
      return alias;
    }
    return direct === undefined ? null : direct;
  }

  private async delete(videoId: string): Promise<void> {
    await database.run('DELETE FROM records WHERE id = ?', [videoId]);
    this.publishRecords(Array.from(this.byId.values())
      .filter((item: VideoRecord): boolean => item.video.id !== videoId));
  }

  private async writeRelation(key: string, display: string, relation: AuthorRelation, note: string,
    updatedAt: number): Promise<void> {
    await database.batch(this.relationStatements(key, display, relation, note, updatedAt)
      .concat(syncLog.statements(SyncKind.AUTHOR, key, relation === AuthorRelation.NONE, updatedAt)));
    const rest: AuthorRecord[] = Array.from(this.relations.values())
      .filter((item: AuthorRecord): boolean => item.handle !== key);
    this.publishAuthors(relation === AuthorRelation.NONE ? rest :
      [{ handle: key, displayHandle: display, relation: relation, note: note, updatedAt: updatedAt } as AuthorRecord]
        .concat(rest));
    syncLog.changed();
  }

  private relationStatements(key: string, display: string, relation: AuthorRelation, note: string,
    updatedAt: number): DbStatement[] {
    if (relation === AuthorRelation.NONE) {
      return [{ sql: 'DELETE FROM authors WHERE handle = ?', args: [key] }];
    }
    return [{
      sql: 'INSERT OR REPLACE INTO authors(handle, display, relation, note, updated_at) VALUES(?,?,?,?,?)',
      args: [key, display.replace(new RegExp('^@+'), ''), relation, note, updatedAt]
    }];
  }

  private publishRecords(all: VideoRecord[]): void {
    const byId: Map<string, VideoRecord> = new Map<string, VideoRecord>();
    const byAlias: Map<string, VideoRecord> = new Map<string, VideoRecord>();
    for (const item of all) {
      byId.set(item.video.id, item);
      const alias: string = item.video.urlCd;
      if (alias.length > 0 && (!byAlias.has(alias) || item.status === RecordStatus.DOWNLOADED)) {
        byAlias.set(alias, item);
      }
    }
    this.byId = byId;
    this.byAlias = byAlias;
    this.downloaded = all.filter((item: VideoRecord): boolean => item.status === RecordStatus.DOWNLOADED);
    this.deleted = all.filter((item: VideoRecord): boolean => item.status === RecordStatus.DELETED);
    this.ignored = all.filter((item: VideoRecord): boolean => item.status === RecordStatus.IGNORED);
    this.changed();
  }

  private publishAuthors(all: AuthorRecord[]): void {
    const relations: Map<string, AuthorRecord> = new Map<string, AuthorRecord>();
    for (const item of all) {
      relations.set(item.handle, item);
    }
    this.relations = relations;
    this.follows = all.filter((item: AuthorRecord): boolean => item.relation === AuthorRelation.FOLLOW);
    this.blocks = all.filter((item: AuthorRecord): boolean => item.relation === AuthorRelation.BLOCK);
    this.changed();
  }

  private changed(): void {
    this.version++;
    for (const listener of this.listeners) {
      listener();
    }
  }

  private emitFeedback(video: VideoItem, weight: number): void {
    for (const listener of this.feedback) {
      listener(video, weight);
    }
  }

  private readRecord(row: DbRow): VideoRecord | null {
    const video: VideoItem | null = decodeVideo(rowText(row, 'video'));
    const status: string = rowText(row, 'status');
    const found: RecordStatus | undefined = [RecordStatus.DOWNLOADED, RecordStatus.DELETED, RecordStatus.IGNORED]
      .find((item: RecordStatus): boolean => item === status);
    return video === null || found === undefined ? null : {
      video: video,
      status: found,
      filePath: rowText(row, 'file_path'),
      createdAt: rowNumber(row, 'created_at'),
      updatedAt: rowNumber(row, 'updated_at')
    };
  }

  private fail(e: Object): void {
    notices.show(errorText(e, '记录更新失败，请重试'));
  }
}

export function normalizeHandle(handle: string): string {
  return handle.trim().replace(new RegExp('^@+'), '').toLowerCase();
}

function nowSec(): number {
  return Math.floor(Date.now() / 1000);
}

export const records: Records = new Records();