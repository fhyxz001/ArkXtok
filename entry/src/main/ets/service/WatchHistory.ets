/**
 * 观看历史、续播位置与「已看过」去重。规则与 Xtok 的 PlaybackHistory.kt 一致。
 */
import { SerialQueue } from '../common/Async';
import { database, DbRow, DbStatement, rowNumber, rowText } from '../data/Database';
import { WatchRecord } from '../model/Library';
import { ResumePolicy, SeenFilter, SeenPeriod } from '../model/Prefs';
import { VideoItem, videoKey, VideoOrigin } from '../model/Video';
import { decodeVideo, encodeVideo } from '../model/VideoCodec';
import { syncKey } from './Likes';
import { recommender } from './Recommender';
import { settings } from './Settings';
import { SyncKind, syncLog } from './SyncLog';

const MAX_RECORDS: number = 50;
const MAX_SEEN: number = 5000;

/** 真实播放时长，不受拖动、倍速、续播与缓冲影响。每个视频一个实例 */
export class WatchClock {
  private startedAt: number = -1;
  private accumulated: number = 0;

  /** nowMs 传 Date.now() */
  setPlaying(playing: boolean, nowMs: number): void {
    if (playing && this.startedAt < 0) {
      this.startedAt = nowMs;
    } else if (!playing && this.startedAt >= 0) {
      this.accumulated = this.elapsed(nowMs);
      this.startedAt = -1;
    }
  }

  elapsed(nowMs: number): number {
    return this.accumulated + (this.startedAt >= 0 ? Math.max(0, nowMs - this.startedAt) : 0);
  }
}

/** 片头几秒、片尾与很短的视频都从头播放 */
export function resumeMs(record: WatchRecord): number {
  const position: number = record.positionMs;
  const duration: number = record.durationMs;
  return duration >= 30000 && position >= 5000 && duration - position >= 5000 && position < duration * 0.95 ?
    position : 0;
}

interface SeenMark {
  watchedAt: number;
  finishedAt: number;
}

@ObservedV2
export class WatchHistory {
  /** 最近播放，最多 50 条，新的在前 */
  @Trace records: WatchRecord[] = [];
  /** 存储读写失败时为 true，设置页要提示 */
  @Trace storageError: boolean = false;
  /** 按插入顺序，最早的在前 */
  private seen: Map<string, SeenMark> = new Map<string, SeenMark>();
  private readonly startedAt: number = Date.now();
  private readonly queue: SerialQueue = new SerialQueue();
  /** 本次播放已计为看完的视频，避免重复反馈 */
  private finishedKey: string = '';

  async load(): Promise<void> {
    if (!settings.keepHistory) {
      return;
    }
    try {
      const rows: DbRow[] = await database.query('SELECT * FROM watches ORDER BY watched_at DESC LIMIT ?',
        [MAX_RECORDS]);
      const stored: WatchRecord[] = [];
      for (const row of rows) {
        const video: VideoItem | null = decodeVideo(rowText(row, 'video'));
        if (video !== null) {
          stored.push({
            video: video,
            positionMs: rowNumber(row, 'position_ms'),
            durationMs: rowNumber(row, 'duration_ms'),
            watchedAt: rowNumber(row, 'watched_at')
          });
        }
      }
      const marks: Map<string, SeenMark> = new Map<string, SeenMark>();
      for (const row of await database.query('SELECT * FROM seen ORDER BY watched_at', [])) {
        marks.set(rowText(row, 'id'),
          { watchedAt: rowNumber(row, 'watched_at'), finishedAt: rowNumber(row, 'finished_at') });
      }
      // 读取期间可能已经开始播放，本次的记录优先。
      this.seen.forEach((value: SeenMark, key: string): void => {
        marks.set(key, value);
      });
      this.seen = marks;
      this.records = this.merged(this.records, stored);
    } catch (e) {
      this.storageError = true;
    }
  }

  find(video: VideoItem): WatchRecord | null {
    const key: string = videoKey(video);
    const all: WatchRecord[] = this.records;
    if (settings.incognito) {
      return null;
    }
    return all.find((item: WatchRecord): boolean => videoKey(item.video) === key) ?? null;
  }

  /** 0 ~ 1，封面底部进度条用 */
  progress(video: VideoItem): number {
    const record: WatchRecord | null = this.find(video);
    return record === null || record.durationMs <= 0 ? 0 :
      Math.max(0, Math.min(1, record.positionMs / record.durationMs));
  }

  /** 按用户的续播策略返回起播毫秒数；0 表示从头播放 */
  resumePosition(video: VideoItem): number {
    const record: WatchRecord | null = this.find(video);
    const policy: ResumePolicy = settings.player.resumePolicy;
    if (record === null || policy === ResumePolicy.RESTART ||
      (policy === ResumePolicy.LONG_ONLY && record.durationMs < 300000)) {
      return 0;
    }
    return resumeMs(record);
  }

  /** 有可续播的进度，本地视频「未看完」筛选用 */
  isUnfinished(video: VideoItem): boolean {
    const record: WatchRecord | null = this.find(video);
    return record !== null && resumeMs(record) > 0;
  }

  /**
   * 播放器每 5 秒以及切换、暂停、退出时调用。playedMs 来自 WatchClock，不足 2 秒不记录。
   * 看完 90% 会自动计为看完并反馈给本机推荐。
   */
  report(video: VideoItem, positionMs: number, durationMs: number, playedMs: number): void {
    if (settings.incognito || playedMs < 2000) {
      return;
    }
    const now: number = Date.now();
    const record: WatchRecord = {
      video: video,
      positionMs: Math.max(0, Math.floor(positionMs)),
      durationMs: Math.max(0, Math.floor(durationMs)),
      watchedAt: now
    };
    const key: string = videoKey(video);
    this.records = this.merged([record], this.records);
    const finished: boolean = record.durationMs > 0 && record.positionMs >= record.durationMs * 0.9;
    const marks: string[] = this.markSeen(video, now, finished);
    if (finished && this.finishedKey !== key) {
      this.finishedKey = key;
      recommender.signal(video, 4, true);
    } else if (!finished && this.finishedKey === key) {
      this.finishedKey = '';
    }
    this.persist(record, marks);
  }

  /** 按筛选规则应隐藏的视频 ID；feeds 内部使用 */
  hiddenIds(filter: SeenFilter, period: SeenPeriod): Set<string> {
    const out: Set<string> = new Set<string>();
    if (filter === SeenFilter.ALL) {
      return out;
    }
    const cutoff: number = this.cutoff(period);
    this.seen.forEach((mark: SeenMark, id: string): void => {
      const time: number = filter === SeenFilter.FINISHED ? mark.finishedAt : mark.watchedAt;
      if (time > 0 && time >= cutoff) {
        out.add(id);
      }
    });
    return out;
  }

  remove(videoKeys: string[]): void {
    const removed: WatchRecord[] = this.records.filter((item: WatchRecord): boolean =>
      videoKeys.includes(videoKey(item.video)));
    this.records = this.records.filter((item: WatchRecord): boolean => !videoKeys.includes(videoKey(item.video)));
    let statements: DbStatement[] = [];
    for (const item of removed) {
      statements.push({ sql: 'DELETE FROM watches WHERE key = ?', args: [videoKey(item.video)] });
      statements = statements.concat(syncLog.statements(SyncKind.PROGRESS, syncKey(item.video), true,
        Math.floor(Date.now() / 1000)));
    }
    this.write(statements);
  }

  /** 同时清除续播进度与已看记录 */
  clear(): void {
    const keys: string[] = this.records.map((item: WatchRecord): string => videoKey(item.video));
    this.remove(keys);
    this.seen = new Map<string, SeenMark>();
    this.write([{ sql: 'DELETE FROM watches', args: [] }, { sql: 'DELETE FROM seen', args: [] }]);
  }

  /** 关闭「保留播放历史」时清空已保存的内容，本次使用的记录仍可查看 */
  forgetSaved(): void {
    this.write([{ sql: 'DELETE FROM watches', args: [] }, { sql: 'DELETE FROM seen', args: [] }]);
  }

  /** 备份恢复与同步：同一视频保留较新的记录 */
  async merge(incoming: WatchRecord[]): Promise<void> {
    const known: Map<string, WatchRecord> = new Map<string, WatchRecord>();
    for (const item of this.records) {
      known.set(videoKey(item.video), item);
    }
    const fresh: WatchRecord[] = incoming.filter((item: WatchRecord): boolean => {
      const current: WatchRecord | undefined = known.get(videoKey(item.video));
      return current === undefined || current.watchedAt < item.watchedAt;
    });
    this.records = this.merged(fresh, this.records)
      .sort((a: WatchRecord, b: WatchRecord): number => b.watchedAt - a.watchedAt);
    if (settings.keepHistory) {
      await database.batch(fresh.map((item: WatchRecord): DbStatement => this.insert(item)));
    }
  }

  /** 其他设备删除了进度 */
  async applyRemoval(ids: string[]): Promise<void> {
    const removed: string[] = this.records.filter((item: WatchRecord): boolean => ids.includes(syncKey(item.video)))
      .map((item: WatchRecord): string => videoKey(item.video));
    this.records = this.records.filter((item: WatchRecord): boolean => !removed.includes(videoKey(item.video)));
    await database.batch(removed.map((key: string): DbStatement =>
      ({ sql: 'DELETE FROM watches WHERE key = ?', args: [key] })));
  }

  private cutoff(period: SeenPeriod): number {
    const day: number = 86400000;
    if (period === SeenPeriod.SESSION) {
      return this.startedAt;
    }
    if (period === SeenPeriod.ALWAYS) {
      return 0;
    }
    const days: number = period === SeenPeriod.DAY ? 1 : period === SeenPeriod.WEEK ? 7 : 30;
    return Date.now() - days * day;
  }

  /** first 优先，合并后最多保留 50 条 */
  private merged(first: WatchRecord[], second: WatchRecord[]): WatchRecord[] {
    const keys: Set<string> = new Set<string>();
    const out: WatchRecord[] = [];
    for (const item of first.concat(second)) {
      const key: string = videoKey(item.video);
      if (!keys.has(key) && out.length < MAX_RECORDS) {
        keys.add(key);
        out.push(item);
      }
    }
    return out;
  }

  private markSeen(video: VideoItem, now: number, finished: boolean): string[] {
    if (video.origin === VideoOrigin.NAS_FILE || (video.origin === VideoOrigin.LOCAL && !video.hasDownloadRecord)) {
      return [];
    }
    const ids: string[] = video.urlCd.length > 0 && video.urlCd !== video.id ? [video.id, video.urlCd] : [video.id];
    for (const id of ids) {
      const previous: SeenMark | undefined = this.seen.get(id);
      // 重新插入，让最近看过的排在最后，淘汰时先去掉最早的。
      this.seen.delete(id);
      this.seen.set(id, {
        watchedAt: now,
        finishedAt: finished ? now : previous === undefined ? 0 : previous.finishedAt
      });
    }
    return ids;
  }

  private insert(record: WatchRecord): DbStatement {
    return {
      sql: 'INSERT OR REPLACE INTO watches(key, video, position_ms, duration_ms, watched_at) VALUES(?,?,?,?,?)',
      args: [videoKey(record.video), encodeVideo(record.video), record.positionMs, record.durationMs, record.watchedAt]
    };
  }

  private persist(record: WatchRecord, seenIds: string[]): void {
    if (!settings.keepHistory) {
      return;
    }
    let statements: DbStatement[] = [this.insert(record)];
    for (const id of seenIds) {
      const mark: SeenMark = this.seen.get(id) as SeenMark;
      statements.push({
        sql: 'INSERT OR REPLACE INTO seen(id, watched_at, finished_at) VALUES(?,?,?)',
        args: [id, mark.watchedAt, mark.finishedAt]
      });
    }
    statements.push({
      sql: 'DELETE FROM watches WHERE key NOT IN (SELECT key FROM watches ORDER BY watched_at DESC LIMIT ?)',
      args: [MAX_RECORDS]
    });
    if (this.seen.size > MAX_SEEN) {
      const oldest: string = this.seen.keys().next().value as string;
      this.seen.delete(oldest);
      statements.push({ sql: 'DELETE FROM seen WHERE id = ?', args: [oldest] });
    }
    statements = statements.concat(syncLog.statements(SyncKind.PROGRESS, syncKey(record.video), false,
      Math.floor(record.watchedAt / 1000)));
    this.write(statements);
  }

  private write(statements: DbStatement[]): void {
    this.queue.run(async (): Promise<void> => {
      await database.batch(statements);
      this.storageError = false;
      syncLog.changed();
    }).catch((): void => {
      this.storageError = true;
    });
  }
}

export const watchHistory: WatchHistory = new WatchHistory();