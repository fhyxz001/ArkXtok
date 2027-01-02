/**
 * 通过 NAS 在多台设备间同步喜欢、续播进度、稍后再看与作者关系。默认关闭。
 *
 * 关闭时仍会接收网页后台「发到手机」的视频（只接收，不上传任何内容）。无痕模式下两者都不执行。
 * 本机的每次修改由 SyncLog 记在 sync_state 表里；冲突时更新时间较晚的生效。
 */
import { errorText } from '../common/AppError';
import { JsonObject, readCount, readFlag, readText } from '../common/Json';
import { notices } from '../common/Notices';
import { appNav, Routes } from '../common/AppNav';
import { database, DbRow, DbStatement, rowNumber, rowText } from '../data/Database';
import { PrefStore } from '../data/Prefs';
import { LATER_ID, LikeRecord, WatchRecord } from '../model/Library';
import { NasFeature, NasProfile } from '../model/Nas';
import { readFeedVideo, videoSnapshot } from '../model/NasCodec';
import { acceptsChange, encodeChange, LocalStamp, readChanges, stampKey, SyncChange } from '../model/SyncRules';
import { AuthorRecord, AuthorRelation, VideoItem } from '../model/Video';
import { library } from './Library';
import { likes, syncKey } from './Likes';
import { nasApi, nasPost } from './NasApi';
import { nasHub } from './NasHub';
import { nasServer } from './NasServer';
import { records } from './Records';
import { settings } from './Settings';
import { SyncKind, syncLog } from './SyncLog';
import { watchHistory } from './WatchHistory';

const BATCH: number = 100;
/** 一次同步最多往返的次数，防止服务端异常时无限循环 */
const MAX_ROUNDS: number = 40;
const DELAY_MS: number = 15000;
/** 回到前台时，距上次同步超过这个时间才再次同步 */
const STALE_MS: number = 60000;

/** 一批准备上传的修改 */
interface Outgoing {
  change: SyncChange;
  body: Object;
}

@ObservedV2
export class Sync {
  @Trace enabled: boolean = false;
  @Trace running: boolean = false;
  /** Unix 秒；0 表示从未同步 */
  @Trace lastSyncAt: number = 0;
  @Trace error: string = '';
  private timer: number = -1;
  private checkedAt: number = 0;
  private wasOnline: boolean = false;
  private readonly store: PrefStore = new PrefStore('arkxtok_sync');

  /** 启动时调用一次 */
  start(): void {
    this.enabled = this.store.flag('enabled', false);
    this.lastSyncAt = this.store.number('lastSyncAt', 0);
    syncLog.onChange((): void => this.later());
    nasServer.onChange((): void => {
      if (nasServer.online && !this.wasOnline) {
        this.quietly();
      }
      this.wasOnline = nasServer.online;
    });
  }

  onForeground(): void {
    if (Date.now() - this.checkedAt > STALE_MS) {
      this.quietly();
    }
  }

  /** 服务端支持同步且已配对 */
  available(): boolean {
    return nasServer.has(NasFeature.SYNC);
  }

  setEnabled(value: boolean): void {
    this.enabled = value;
    this.error = '';
    this.store.put('enabled', value);
    this.store.save();
    if (value) {
      this.quietly();
    }
  }

  /** 立即同步一次；无痕时不执行。失败抛 AppError，原因同时写进 error */
  async syncNow(): Promise<void> {
    if (this.running || !this.available() || settings.incognito) {
      return;
    }
    this.running = true;
    this.checkedAt = Date.now();
    this.cancelTimer();
    try {
      await this.useLink();
      if (this.enabled) {
        await this.seed();
        await this.exchange(true, 'cursor');
        this.lastSyncAt = Math.floor(Date.now() / 1000);
        this.store.put('lastSyncAt', this.lastSyncAt);
      } else {
        await this.exchange(false, 'inboxCursor');
      }
      this.store.save();
      this.error = '';
    } catch (e) {
      this.error = errorText(e as Object, '同步失败，请稍后重试');
      throw e as Error;
    } finally {
      this.running = false;
    }
  }

  private quietly(): void {
    this.syncNow().catch((): void => {
    });
  }

  /** 播放进度每几秒就会变化一次，合并后再上传 */
  private later(): void {
    if (this.enabled && this.timer === -1) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.quietly();
      }, DELAY_MS);
    }
  }

  private cancelTimer(): void {
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  /** 换了一台 NAS 后从头同步 */
  private async useLink(): Promise<void> {
    const profile: NasProfile | null = nasHub.profile;
    const link: string = profile === null ? '' : `${profile.id}/${profile.deviceId}`;
    if (link !== this.store.text('link', '')) {
      await database.run('UPDATE sync_state SET pushed = 0', []);
      this.store.put('link', link);
      this.store.put('cursor', 0);
      this.store.put('inboxCursor', 0);
      this.store.put('seeded', false);
      await this.store.commit();
    }
  }

  /** 首次开启时，把已有的内容也加入待上传列表，时间沿用它们原来的时间 */
  private async seed(): Promise<void> {
    if (this.store.flag('seeded', false)) {
      return;
    }
    let statements: DbStatement[] = [];
    const add: (kind: SyncKind, key: string, updatedAt: number) => void =
      (kind: SyncKind, key: string, updatedAt: number): void => {
        if (key.length > 0) {
          statements.push({
            sql: 'INSERT OR IGNORE INTO sync_state(kind, key, updated_at, deleted, pushed) VALUES(?,?,?,0,0)',
            args: [kind, key, Math.max(1, Math.floor(updatedAt))]
          });
        }
      };
    for (const item of likes.records) {
      add(SyncKind.LIKE, syncKey(item.video), item.likedAt / 1000);
    }
    // 关闭「保留播放历史」后只剩本次使用的记录，不上传。
    if (settings.keepHistory) {
      for (const item of watchHistory.records) {
        add(SyncKind.PROGRESS, syncKey(item.video), item.watchedAt / 1000);
      }
    }
    // 稍后再看没有记录加入时间；用最早的时间，其他设备上的删除仍然有效。
    for (const video of library.album(LATER_ID)?.videos ?? []) {
      add(SyncKind.LATER, syncKey(video), 1);
    }
    for (const item of records.follows.concat(records.blocks)) {
      add(SyncKind.AUTHOR, item.handle, item.updatedAt);
    }
    for (let i = 0; i < statements.length; i += 200) {
      await database.batch(statements.slice(i, i + 200));
    }
    statements = [];
    this.store.put('seeded', true);
    await this.store.commit();
  }

  /** push 为 false 时只接收「稍后再看」 */
  private async exchange(push: boolean, cursorName: string): Promise<void> {
    let received: number = 0;
    for (let round = 0; round < MAX_ROUNDS; round++) {
      const outgoing: Outgoing[] = push ? await this.pending() : [];
      const cursor: number = this.store.number(cursorName, 0);
      const body: Record<string, Object> = {
        'cursor': cursor, 'changes': outgoing.map((item: Outgoing): Object => item.body)
      };
      const reply: JsonObject = await nasApi.call(nasPost('/sync', body));
      if (settings.incognito) {
        // 等待期间开启了无痕：不写入任何内容，下次从同一位置继续。
        return;
      }
      // 列在 rejected 里的条目也算已处理，重发仍然会被拒绝。
      await this.markPushed(outgoing);
      const incoming: SyncChange[] = readChanges(reply['changes'])
        .filter((change: SyncChange): boolean => push || change.kind === SyncKind.LATER);
      received += await this.apply(incoming);
      this.store.put(cursorName, readCount(reply, 'cursor', cursor));
      if (!readFlag(reply, 'has_more', false) && outgoing.length < BATCH) {
        break;
      }
    }
    if (received > 0) {
      notices.showAction(`收到 ${received} 个稍后再看`, '查看', (): void => appNav.openWithId(Routes.ALBUM, LATER_ID));
    }
  }

  // ── 上传 ──

  private async pending(): Promise<Outgoing[]> {
    const rows: DbRow[] = await database.query(
      'SELECT kind, key, updated_at, deleted FROM sync_state WHERE pushed = 0 ORDER BY updated_at LIMIT ?', [BATCH]);
    const out: Outgoing[] = [];
    for (const row of rows) {
      const change: SyncChange = {
        kind: rowText(row, 'kind'), key: rowText(row, 'key'), updatedAt: rowNumber(row, 'updated_at'),
        deleted: rowNumber(row, 'deleted') === 1, data: {}
      };
      const data: Record<string, Object | null> | null = change.deleted ? {} : this.dataOf(change);
      if (data === null) {
        // 内容已不存在（例如历史超过上限被淘汰），不需要告诉其他设备。
        await this.markRows([change]);
      } else {
        out.push({ change: change, body: encodeChange(change, data) });
      }
    }
    return out;
  }

  private dataOf(change: SyncChange): Record<string, Object | null> | null {
    if (change.kind === SyncKind.LIKE) {
      const like: LikeRecord | undefined =
        likes.records.find((item: LikeRecord): boolean => syncKey(item.video) === change.key);
      return like === undefined ? null : videoSnapshot(like.video);
    }
    if (change.kind === SyncKind.PROGRESS) {
      const record: WatchRecord | undefined =
        watchHistory.records.find((item: WatchRecord): boolean => syncKey(item.video) === change.key);
      if (record === undefined || !settings.keepHistory) {
        return null;
      }
      const data: Record<string, Object | null> = videoSnapshot(record.video);
      data['position_ms'] = record.positionMs;
      data['duration_ms'] = record.durationMs;
      data['finished'] = record.durationMs > 0 && record.positionMs >= record.durationMs * 0.9;
      return data;
    }
    if (change.kind === SyncKind.LATER) {
      const video: VideoItem | undefined = (library.album(LATER_ID)?.videos ?? [])
        .find((item: VideoItem): boolean => syncKey(item) === change.key);
      return video === undefined ? null : videoSnapshot(video);
    }
    const author: AuthorRecord | undefined = records.follows.concat(records.blocks)
      .find((item: AuthorRecord): boolean => item.handle === change.key);
    return author === undefined ? null :
      { 'handle': author.displayHandle, 'relation': author.relation as string } as Record<string, Object | null>;
  }

  private async markPushed(outgoing: Outgoing[]): Promise<void> {
    await this.markRows(outgoing.map((item: Outgoing): SyncChange => item.change));
  }

  /** 上传期间又被修改的条目时间不同，仍留在待上传列表 */
  private async markRows(changes: SyncChange[]): Promise<void> {
    await database.batch(changes.map((change: SyncChange): DbStatement => ({
      sql: 'UPDATE sync_state SET pushed = 1 WHERE kind = ? AND key = ? AND updated_at = ?',
      args: [change.kind, change.key, change.updatedAt]
    })));
  }

  // ── 接收 ──

  /** 返回新收到的「稍后再看」条数 */
  private async apply(changes: SyncChange[]): Promise<number> {
    if (changes.length === 0) {
      return 0;
    }
    const stamps: Map<string, LocalStamp> = await this.stamps(changes);
    const accepted: SyncChange[] = changes.filter((change: SyncChange): boolean => acceptsChange(change, stamps));
    const likeAdds: LikeRecord[] = [];
    const watchAdds: WatchRecord[] = [];
    const laterAdds: VideoItem[] = [];
    const authors: AuthorRecord[] = [];
    const removed: Map<string, string[]> = new Map<string, string[]>();
    for (const change of accepted) {
      if (change.kind === SyncKind.AUTHOR) {
        const relation: string = readText(change.data, 'relation', 20);
        const handle: string = readText(change.data, 'handle', 60);
        authors.push({
          handle: change.key,
          displayHandle: handle.length > 0 ? handle : change.key,
          relation: change.deleted ? AuthorRelation.NONE :
            relation === AuthorRelation.BLOCK ? AuthorRelation.BLOCK : AuthorRelation.FOLLOW,
          note: '',
          updatedAt: change.updatedAt
        });
        continue;
      }
      if (change.deleted) {
        removed.set(change.kind, (removed.get(change.kind) ?? []).concat([change.key]));
        continue;
      }
      const video: VideoItem | null = readFeedVideo(change.data, (path: string): string => nasApi.absolute(path));
      if (video === null || video.id !== change.key) {
        continue;
      }
      if (change.kind === SyncKind.LIKE) {
        likeAdds.push({ video: video, likedAt: change.updatedAt * 1000 });
      } else if (change.kind === SyncKind.LATER) {
        laterAdds.push(video);
      } else {
        watchAdds.push({
          video: video, positionMs: readCount(change.data, 'position_ms', 0),
          durationMs: readCount(change.data, 'duration_ms', 0), watchedAt: change.updatedAt * 1000
        });
      }
    }
    await likes.applyRemote(likeAdds, removed.get(SyncKind.LIKE) ?? []);
    await records.applyRelations(authors);
    await watchHistory.merge(watchAdds);
    await watchHistory.applyRemoval(removed.get(SyncKind.PROGRESS) ?? []);
    const fresh: number = laterAdds.filter((video: VideoItem): boolean => !library.isLater(video)).length;
    await library.applyLater(laterAdds, removed.get(SyncKind.LATER) ?? []);
    await database.batch(accepted.map((change: SyncChange): DbStatement => ({
      sql: 'INSERT OR REPLACE INTO sync_state(kind, key, updated_at, deleted, pushed) VALUES(?,?,?,?,1)',
      args: [change.kind, change.key, change.updatedAt, change.deleted ? 1 : 0]
    })));
    return fresh;
  }

  private async stamps(changes: SyncChange[]): Promise<Map<string, LocalStamp>> {
    const out: Map<string, LocalStamp> = new Map<string, LocalStamp>();
    for (let i = 0; i < changes.length; i += 200) {
      const keys: string[] = changes.slice(i, i + 200).map((change: SyncChange): string => change.key);
      const marks: string = keys.map((): string => '?').join(',');
      for (const row of await database.query(
        `SELECT kind, key, updated_at, pushed FROM sync_state WHERE key IN (${marks})`, keys)) {
        out.set(stampKey(rowText(row, 'kind'), rowText(row, 'key')),
          { updatedAt: rowNumber(row, 'updated_at'), pushed: rowNumber(row, 'pushed') === 1 });
      }
    }
    return out;
  }
}

export const sync: Sync = new Sync();
