/**
 * 喜欢。与 Xtok 一样按 videoKey 识别，在线视频与它的本地下载共用一个喜欢。
 * 先写数据库再更新界面；连续点击按顺序执行，不会互相覆盖。
 */
import { errorText } from '../common/AppError';
import { SerialQueue } from '../common/Async';
import { notices } from '../common/Notices';
import { database, DbRow, DbStatement, rowNumber, rowText } from '../data/Database';
import { LikeRecord } from '../model/Library';
import { VideoItem, videoKey } from '../model/Video';
import { decodeVideo, encodeVideo } from '../model/VideoCodec';
import { recommender } from './Recommender';
import { SyncKind, syncLog } from './SyncLog';

@ObservedV2
export class Likes {
  /** 按时间倒序 */
  @Trace records: LikeRecord[] = [];
  @Trace loaded: boolean = false;
  @Trace private version: number = 0;
  private keys: Map<string, LikeRecord> = new Map<string, LikeRecord>();
  private readonly queue: SerialQueue = new SerialQueue();

  async load(): Promise<void> {
    const rows: DbRow[] = await database.query('SELECT video, liked_at FROM likes ORDER BY liked_at DESC', []);
    const all: LikeRecord[] = [];
    for (const row of rows) {
      const video: VideoItem | null = decodeVideo(rowText(row, 'video'));
      if (video !== null) {
        all.push({ video: video, likedAt: rowNumber(row, 'liked_at') });
      }
    }
    this.publish(all);
    this.loaded = true;
  }

  /** 可在 build() 中直接调用，状态变化时自动刷新 */
  isLiked(video: VideoItem): boolean {
    return this.version >= 0 && this.keys.has(videoKey(video));
  }

  /** 点按钮：切换。取消喜欢会自动弹出「撤销」 */
  toggle(video: VideoItem): void {
    this.update(async (): Promise<void> => {
      const current: LikeRecord | undefined = this.keys.get(videoKey(video));
      if (current === undefined) {
        await this.add({ video: video, likedAt: Date.now() });
        recommender.signal(video, 5, false);
        return;
      }
      await this.drop(current);
      recommender.signal(video, -5, false);
      notices.showAction('已取消喜欢', '撤销', (): void => this.update((): Promise<void> => this.add(current)));
    });
  }

  /** 批量取消喜欢，只弹出一次「撤销」 */
  removeAll(videos: VideoItem[]): void {
    this.update(async (): Promise<void> => {
      const dropped: LikeRecord[] = [];
      for (const video of videos) {
        const current: LikeRecord | undefined = this.keys.get(videoKey(video));
        if (current !== undefined) {
          await this.drop(current);
          recommender.signal(video, -5, false);
          dropped.push(current);
        }
      }
      if (dropped.length > 0) {
        notices.showAction(`已取消喜欢 ${dropped.length} 个`, '撤销', (): void => this.update(async (): Promise<void> => {
          for (const record of dropped) {
            await this.add(record);
          }
        }));
      }
    });
  }

  /** 双击画面：只会点赞，不会取消 */
  like(video: VideoItem): void {
    this.update(async (): Promise<void> => {
      if (!this.keys.has(videoKey(video))) {
        await this.add({ video: video, likedAt: Date.now() });
        recommender.signal(video, 5, false);
      }
    });
  }

  /** 可播放的喜欢列表 */
  videos(): VideoItem[] {
    return this.records.map((item: LikeRecord): VideoItem => item.video);
  }

  /** 恢复备份：已有的喜欢保留本机时间 */
  async merge(incoming: LikeRecord[]): Promise<void> {
    await this.queue.run(async (): Promise<void> => {
      const fresh: LikeRecord[] = incoming.filter((item: LikeRecord): boolean => !this.keys.has(videoKey(item.video)));
      let statements: DbStatement[] = [];
      for (const item of fresh) {
        statements = statements.concat(this.insert(item))
          .concat(syncLog.statements(SyncKind.LIKE, syncKey(item.video), false, Math.floor(item.likedAt / 1000)));
      }
      await database.batch(statements);
      await this.load();
      syncLog.changed();
    });
  }

  /** 同步下来的修改：不提示、不再次上传 */
  async applyRemote(added: LikeRecord[], removedKeys: string[]): Promise<void> {
    await this.queue.run(async (): Promise<void> => {
      let statements: DbStatement[] = [];
      for (const item of added) {
        const known: LikeRecord | undefined = this.keys.get(videoKey(item.video));
        // 本机内容更完整（例如有别名 ID），只在没有时写入。
        statements = statements.concat(known === undefined ? this.insert(item) : []);
      }
      for (const item of this.records) {
        if (removedKeys.includes(syncKey(item.video))) {
          statements.push({ sql: 'DELETE FROM likes WHERE key = ?', args: [videoKey(item.video)] });
        }
      }
      await database.batch(statements);
      await this.load();
    });
  }

  private async add(record: LikeRecord): Promise<void> {
    if (this.keys.has(videoKey(record.video))) {
      return;
    }
    await database.batch(this.insert(record)
      .concat(syncLog.statements(SyncKind.LIKE, syncKey(record.video), false, Math.floor(Date.now() / 1000))));
    this.publish([record].concat(this.records)
      .sort((a: LikeRecord, b: LikeRecord): number => b.likedAt - a.likedAt));
    syncLog.changed();
  }

  private async drop(record: LikeRecord): Promise<void> {
    const key: string = videoKey(record.video);
    const removal: DbStatement[] = [{ sql: 'DELETE FROM likes WHERE key = ?', args: [key] }];
    await database.batch(removal
      .concat(syncLog.statements(SyncKind.LIKE, syncKey(record.video), true, Math.floor(Date.now() / 1000))));
    this.publish(this.records.filter((item: LikeRecord): boolean => videoKey(item.video) !== key));
    syncLog.changed();
  }

  private insert(record: LikeRecord): DbStatement[] {
    return [{
      sql: 'INSERT OR REPLACE INTO likes(key, video, liked_at) VALUES(?,?,?)',
      args: [videoKey(record.video), encodeVideo(record.video), record.likedAt]
    }];
  }

  private publish(all: LikeRecord[]): void {
    const keys: Map<string, LikeRecord> = new Map<string, LikeRecord>();
    for (const item of all) {
      keys.set(videoKey(item.video), item);
    }
    this.keys = keys;
    this.records = all;
    this.version++;
  }

  private update(task: () => Promise<void>): void {
    this.queue.run(task).catch((e: Object): void => notices.show(errorText(e, '操作失败，请重试')));
  }
}

/** 只有带跨设备 ID 的视频才同步；本地文件与 NAS 连接里的文件没有共同标识 */
export function syncKey(video: VideoItem): string {
  const shared: boolean = video.provider.length > 0 || video.mediaKey.length > 0;
  return shared && new RegExp('^[A-Za-z0-9_-]{1,100}$').test(video.id) ? video.id : '';
}

export const likes: Likes = new Likes();