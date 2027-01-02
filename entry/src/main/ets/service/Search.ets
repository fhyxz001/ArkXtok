/**
 * 全局搜索。只搜索已加载或已收录的内容，不向站点发送关键词；
 * 已配对时会让自己的 NAS 搜索它的媒体库。
 */
import { Debouncer } from '../common/Async';
import { JsonObject, objectList } from '../common/Json';
import { database, DbRow, DbStatement, rowText } from '../data/Database';
import { LikeRecord, WatchRecord } from '../model/Library';
import { LocalVideo } from '../model/Local';
import { NasFeature, NasMedia } from '../model/Nas';
import { readMedia } from '../model/NasCodec';
import { Choice } from '../model/Prefs';
import { matchesTerms, rankHits, searchTerms, SearchText } from '../model/SearchRules';
import { AuthorRecord, VideoItem, videoKey } from '../model/Video';
import { decodeVideo, encodeVideo } from '../model/VideoCodec';
import { likes } from './Likes';
import { localVideos } from './LocalVideos';
import { nasApi, nasGet } from './NasApi';
import { nasFiles } from './NasFiles';
import { nasServer } from './NasServer';
import { records } from './Records';
import { settings } from './Settings';
import { watchHistory } from './WatchHistory';

const MAX_HITS: number = 300;
const MAX_CATALOG: number = 20000;

export enum SearchScope {
  CURRENT = 'current',
  ALL = 'all',
  ONLINE = 'online',
  LOCAL = 'local',
  NAS = 'nas',
  LIKED = 'liked',
  HISTORY = 'history',
  AUTHOR = 'author'
}

export const SEARCH_SCOPES: Choice<SearchScope>[] = [
  { value: SearchScope.CURRENT, label: '当前列表' },
  { value: SearchScope.ALL, label: '全部' },
  { value: SearchScope.ONLINE, label: '在线索引' },
  { value: SearchScope.LOCAL, label: '本地' },
  { value: SearchScope.NAS, label: 'NAS' },
  { value: SearchScope.LIKED, label: '喜欢' },
  { value: SearchScope.HISTORY, label: '历史' },
  { value: SearchScope.AUTHOR, label: '作者' }
];

export interface SearchHit {
  video: VideoItem;
  /** 来源与文件名等补充说明 */
  detail: string;
}

/** 一个搜索页的状态。页面出现时创建 */
@ObservedV2
export class SearchSession {
  @Trace hits: SearchHit[] = [];
  /** 命中的已关注作者，只在 ALL 范围出现 */
  @Trace authors: string[] = [];
  @Trace searching: boolean = false;
  private serial: number = 0;
  private readonly timer: Debouncer = new Debouncer(180);

  /** current 是当前列表；输入变化时直接调用，内部已做防抖 */
  search(query: string, scope: SearchScope, current: VideoItem[]): void {
    const serial: number = ++this.serial;
    const terms: string[] = searchTerms(query);
    if (terms.length === 0) {
      this.timer.cancel();
      this.hits = [];
      this.authors = [];
      this.searching = false;
      return;
    }
    this.searching = true;
    this.timer.schedule((): void => {
      this.run(serial, query, terms, scope, current).catch((): void => {
        if (serial === this.serial) {
          this.searching = false;
        }
      });
    });
  }

  private async run(serial: number, query: string, terms: string[], scope: SearchScope,
    current: VideoItem[]): Promise<void> {
    let found: SearchHit[] = [];
    const all: boolean = scope === SearchScope.ALL;
    if (scope === SearchScope.CURRENT) {
      found = pick(current, terms, '当前列表');
    }
    if (all || scope === SearchScope.LIKED || scope === SearchScope.AUTHOR) {
      found = found.concat(pick(likes.records.map((item: LikeRecord): VideoItem => item.video), terms, '喜欢'));
    }
    if (all || scope === SearchScope.HISTORY || scope === SearchScope.AUTHOR) {
      found = found.concat(pick(watchHistory.records.map((item: WatchRecord): VideoItem => item.video), terms, '历史'));
    }
    if (all || scope === SearchScope.LOCAL || scope === SearchScope.AUTHOR) {
      for (const item of localVideos.items) {
        if (matchesTerms(textOf(item.video, item.fileName), terms)) {
          found.push({ video: item.video, detail: `本地 · ${item.fileName}` });
        }
      }
    }
    if (all || scope === SearchScope.NAS) {
      for (const video of nasFiles.allVideos()) {
        if (matchesTerms(textOf(video, video.nasPath), terms)) {
          found.push({ video: video, detail: `NAS · ${video.nasPath}` });
        }
      }
    }
    if (all || scope === SearchScope.ONLINE || scope === SearchScope.AUTHOR) {
      found = found.concat(pick(await catalog.find(terms), terms, '在线索引'));
    }
    if (serial !== this.serial) {
      return;
    }
    this.authors = all ? records.follows.map((item: AuthorRecord): string => item.displayHandle)
      .filter((handle: string): boolean => terms.some((term: string): boolean =>
        handle.toLowerCase().includes(term.toLowerCase()))).slice(0, 10) : [];
    this.publish(found, query, scope);
    if ((all || scope === SearchScope.NAS) && nasServer.has(NasFeature.LIBRARY)) {
      const remote: SearchHit[] = await searchLibrary(terms);
      if (serial !== this.serial) {
        return;
      }
      this.publish(found.concat(remote), query, scope);
    }
    this.searching = false;
  }

  private publish(found: SearchHit[], query: string, scope: SearchScope): void {
    const seen: Set<string> = new Set<string>();
    let unique: SearchHit[] = found.filter((hit: SearchHit): boolean => {
      const key: string = videoKey(hit.video);
      const fresh: boolean = !seen.has(key);
      seen.add(key);
      return fresh;
    });
    const handle: string = query.trim().replace(new RegExp('^@'), '').toLowerCase();
    if (scope === SearchScope.AUTHOR) {
      const exact: SearchHit[] = unique.filter((hit: SearchHit): boolean => hit.video.author.toLowerCase() === handle);
      // 带 @ 表示指定作者；否则没有完全相同的才显示相近的。
      unique = query.trim().startsWith('@') || exact.length > 0 ? exact :
        unique.filter((hit: SearchHit): boolean => hit.video.author.toLowerCase().includes(handle));
    }
    const order: number[] = rankHits(unique.map((hit: SearchHit): SearchText => textOf(hit.video, '')), query);
    this.hits = order.slice(0, MAX_HITS).map((index: number): SearchHit => unique[index]);
  }
}

function textOf(video: VideoItem, extra: string): SearchText {
  return { title: video.title, author: video.author, extra: `${video.id} ${extra}` };
}

function pick(videos: VideoItem[], terms: string[], detail: string): SearchHit[] {
  return videos.filter((video: VideoItem): boolean => matchesTerms(textOf(video, ''), terms))
    .map((video: VideoItem): SearchHit => ({ video: video, detail: detail }));
}

/** NAS 不在线时只显示本机结果 */
async function searchLibrary(terms: string[]): Promise<SearchHit[]> {
  const out: SearchHit[] = [];
  try {
    const query: string = encodeURIComponent(terms.join(' '));
    const root: JsonObject = await nasApi.call(nasGet(`/library?page=1&page_size=60&sort=added_desc&q=${query}`));
    for (const item of objectList(root['items'])) {
      const media: NasMedia | null = readMedia(item, (path: string): string => nasApi.absolute(path));
      if (media !== null) {
        out.push({ video: media.video, detail: 'NAS 媒体库' });
      }
    }
  } catch (e) {
    // 搜索不因为 NAS 离线而失败。
  }
  return out;
}

@ObservedV2
export class Catalog {
  /** 在线索引条数 */
  @Trace count: number = 0;
  /** 本次启动内已收录的，不再重复写库 */
  private readonly known: Set<string> = new Set<string>();

  async load(): Promise<void> {
    await this.measure();
  }

  /** 收录浏览过的在线视频（无痕时不收录），由 feeds 调用。不会抛错 */
  index(videos: VideoItem[]): void {
    if (settings.incognito) {
      return;
    }
    const statements: DbStatement[] = [];
    for (const video of videos) {
      const key: string = videoKey(video);
      if (!this.known.has(key)) {
        this.known.add(key);
        statements.push({
          sql: 'INSERT OR REPLACE INTO catalog(key, video, indexed_at) VALUES(?,?,?)',
          args: [key, encodeVideo(video), Date.now()]
        });
      }
    }
    if (statements.length > 0) {
      statements.push({
        sql: 'DELETE FROM catalog WHERE key IN (SELECT key FROM catalog ORDER BY indexed_at DESC LIMIT -1 OFFSET ?)',
        args: [MAX_CATALOG]
      });
      database.batch(statements).then((): Promise<void> => this.measure()).catch((): void => {
        // 收录失败只影响搜索，下次遇到时再写。
        this.known.clear();
      });
    }
  }

  async clear(): Promise<void> {
    await database.run('DELETE FROM catalog', []);
    this.known.clear();
    this.count = 0;
  }

  /** 先用数据库粗筛，再由调用方逐字段匹配 */
  async find(terms: string[]): Promise<VideoItem[]> {
    const where: string = terms.map((): string => `video LIKE ? ESCAPE '\\'`).join(' AND ');
    const args: string[] = terms.map((term: string): string =>
      `%${JSON.stringify(term).slice(1, -1).replace(new RegExp('[\\\\%_]', 'g'), '\\$&')}%`);
    const rows: DbRow[] = await database.query(
      `SELECT video FROM catalog WHERE ${where} ORDER BY indexed_at DESC LIMIT 1000`, args);
    const out: VideoItem[] = [];
    for (const row of rows) {
      const video: VideoItem | null = decodeVideo(rowText(row, 'video'));
      if (video !== null) {
        out.push(video);
      }
    }
    return out;
  }

  /** 从备份恢复的书签只有 key，用它找回视频信息 */
  async lookup(key: string): Promise<VideoItem | null> {
    const rows: DbRow[] = await database.query('SELECT video FROM catalog WHERE key = ?', [key]);
    return rows.length > 0 ? decodeVideo(rowText(rows[0], 'video')) : null;
  }

  private async measure(): Promise<void> {
    const rows: DbRow[] = await database.query('SELECT COUNT(*) AS total FROM catalog', []);
    const total: Object | null = rows.length > 0 ? rows[0]['total'] as Object | null : null;
    this.count = typeof total === 'number' ? total : 0;
  }
}

export const catalog: Catalog = new Catalog();

export { searchTerms };
