/**
 * 备份文件的读写，格式与 Xtok 的 AppBackup.kt 完全一致，两端可以互相导入。
 *
 * Xtok 遇到不认识的字段会拒绝整个文件，所以这里不能写入任何额外字段；
 * 鸿蒙端特有的 NAS 媒体库条目借用 nasSourceKey 表示，Xtok 会把它当成未知连接跳过。
 * 纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, parseObject, readCount, readFlag, readNumber, readText, textList } from '../common/Json';
import { parseUrl, UrlParts } from '../common/Url';
import { Album, FAVORITES_ID, LATER_ID, LikeRecord, TimeMark, WatchRecord } from './Library';
import { LibraryState, MarkEntry, readMarks } from './LibraryState';
import { validNasPath } from './NasListing';
import { AppTheme, PlayerPrefs } from './Prefs';
import { distinctVideos, newVideo, VideoItem, VideoOrigin } from './Video';

const MEDIA_PREFIX: string = 'media:';
const MAX_RECENTS: number = 50;

export interface BackupData {
  library: LibraryState;
  likes: LikeRecord[];
  recents: WatchRecord[];
  player: JsonObject;
  theme: AppTheme;
  wifiOnly: boolean;
  /** 因找不到对应 NAS 连接或本地文件而不会恢复的条数 */
  skipped: number;
}

/** 手机本地文件换了设备就不存在，不写进备份；下载过的视频按在线视频保存 */
function encodeEntry(video: VideoItem): Object | null {
  const out: Record<string, Object> = { 'id': video.id };
  const poster: string = video.originPoster.length > 0 ? video.originPoster : video.poster;
  if (video.origin === VideoOrigin.ONLINE) {
    if (!isWebUrl(video.src)) {
      return null;
    }
    out['src'] = video.src;
    out['poster'] = poster.startsWith('https://') && isWebUrl(poster) ? poster : '';
  } else if (video.origin === VideoOrigin.NAS_FILE) {
    out['src'] = '';
    out['isNas'] = true;
    out['nasSourceKey'] = video.nasSourceKey;
    out['nasPath'] = video.nasPath;
  } else if (video.origin === VideoOrigin.NAS_MEDIA && video.mediaKey.length > 0) {
    out['src'] = '';
    out['isNas'] = true;
    out['nasSourceKey'] = `${MEDIA_PREFIX}${video.mediaKey}`;
  } else {
    return null;
  }
  const texts: string[][] = [['title', video.title], ['postedAt', video.postedAt], ['tweetUrl', video.sourceUrl],
    ['tweetAccount', video.author], ['authorUrl', video.authorUrl], ['urlCd', video.urlCd], ['provider', video.provider]];
  for (const pair of texts) {
    if (pair[1].length > 0) {
      out[pair[0]] = pair[1];
    }
  }
  const counts: number[] = [video.playCount, video.favoriteCount, video.commentCount,
    video.durationSec > 0 ? video.durationSec : -1];
  const names: string[] = ['pv', 'favorite', 'commentCount', 'durationSec'];
  for (let i = 0; i < counts.length; i++) {
    if (counts[i] >= 0) {
      out[names[i]] = Math.round(counts[i]);
    }
  }
  return out;
}

function encodeEntries(videos: VideoItem[]): Object[] {
  const out: Object[] = [];
  for (const video of videos) {
    const entry: Object | null = encodeEntry(video);
    if (entry !== null) {
      out.push(entry);
    }
  }
  return out;
}

export function encodeBackup(library: LibraryState, likes: LikeRecord[], recents: WatchRecord[], player: PlayerPrefs,
  wifiOnly: boolean, theme: AppTheme): string {
  const albums: Object[] = library.albums.map((album: Album): Object => {
    const out: Record<string, Object> = {
      'id': album.id, 'name': album.name, 'videos': encodeEntries(album.videos), 'coverKey': album.coverKey
    };
    return out;
  });
  const marks: Record<string, Object> = {};
  for (const entry of library.marks) {
    // 本地文件的书签换了设备就对不上。
    if (!entry.key.startsWith('local:')) {
      marks[entry.key] = entry.marks.map((mark: TimeMark): TimeMark => ({
        positionMs: Math.floor(mark.positionMs), note: mark.note.substring(0, 60)
      }));
    }
  }
  const savedLikes: Object[] = [];
  for (const record of likes) {
    const video: Object | null = encodeEntry(record.video);
    if (video !== null) {
      const out: Record<string, Object> = { 'video': video, 'likedAt': Math.floor(record.likedAt) };
      savedLikes.push(out);
    }
  }
  const savedRecents: Object[] = [];
  for (const record of recents.slice(0, MAX_RECENTS)) {
    const video: Object | null = encodeEntry(record.video);
    if (video !== null) {
      const out: Record<string, Object> = {
        'video': video, 'positionMs': Math.floor(record.positionMs), 'durationMs': Math.floor(record.durationMs)
      };
      savedRecents.push(out);
    }
  }
  const prefs: Record<string, Object> = {
    'muted': player.muted,
    'mode': player.mode as string,
    'portraitFit': player.portraitFit as string,
    'landscapeFit': player.landscapeFit as string,
    'seekGesture': player.seekGesture,
    'brightnessGesture': player.brightnessGesture,
    'volumeGesture': player.volumeGesture,
    'zoomGesture': player.zoomGesture,
    'sensitivity': player.sensitivity,
    'wifiOnly': wifiOnly,
    'playbackRate': player.playbackRate,
    'resumePolicy': player.resumePolicy as string,
    'holdSpeed': player.holdSpeed
  };
  const saved: Record<string, Object> = {
    'albums': albums,
    'recent': library.searches.slice(0, 12).map((item: string): string => item.substring(0, 120)),
    'marks': marks
  };
  const root: Record<string, Object> = {
    'version': 1, 'library': saved, 'likes': savedLikes, 'recents': savedRecents, 'player': prefs,
    'theme': theme as string
  };
  return JSON.stringify(root);
}

// ── 读取 ──

/** 逐条校验。knownConnections 是本机现有的 NAS 连接标识；备份里的 NAS 地址一律不使用 */
class BackupReader {
  skipped: number = 0;
  private readonly connections: string[];

  constructor(connections: string[]) {
    this.connections = connections;
  }

  video(value: Object | undefined): VideoItem | null {
    const source: JsonObject | null = asObject(value);
    const video: VideoItem | null = source === null ? null : this.entry(source);
    if (video === null) {
      this.skipped++;
      return null;
    }
    const entry: JsonObject = source as JsonObject;
    video.title = readText(entry, 'title', 500);
    video.postedAt = readText(entry, 'postedAt', 40);
    video.sourceUrl = webUrl(readText(entry, 'tweetUrl'));
    video.author = readText(entry, 'tweetAccount', 80);
    video.authorUrl = webUrl(readText(entry, 'authorUrl'));
    video.urlCd = readText(entry, 'urlCd', 64);
    video.provider = readText(entry, 'provider', 40);
    video.playCount = readCount(entry, 'pv', -1);
    video.favoriteCount = readCount(entry, 'favorite', -1);
    video.commentCount = readCount(entry, 'commentCount', -1);
    video.durationSec = readCount(entry, 'durationSec', 0);
    return video;
  }

  private entry(source: JsonObject): VideoItem | null {
    const id: string = readText(source, 'id', 200);
    if (readFlag(source, 'isNas', false)) {
      const key: string = readText(source, 'nasSourceKey', 120);
      if (key.startsWith(MEDIA_PREFIX) && id.length > 0) {
        const media: VideoItem = newVideo(id, '', VideoOrigin.NAS_MEDIA);
        media.mediaKey = key.substring(MEDIA_PREFIX.length);
        return new RegExp('^[A-Za-z0-9_-]{8,80}$').test(media.mediaKey) ? media : null;
      }
      const path: string = readText(source, 'nasPath');
      if (!this.connections.includes(key) || path.length === 0 || !validNasPath(path) ||
        !new RegExp('^nas:[0-9a-f]{32}$').test(id)) {
        return null;
      }
      const file: VideoItem = newVideo(id, '', VideoOrigin.NAS_FILE);
      file.nasSourceKey = key;
      file.nasPath = path;
      return file;
    }
    const src: string = readText(source, 'src');
    if (readFlag(source, 'isLocal', false) || !isWebUrl(src)) {
      return null;
    }
    const video: VideoItem = newVideo(id.length > 0 ? id : src.substring(0, 200), src, VideoOrigin.ONLINE);
    video.poster = webUrl(readText(source, 'poster'));
    return video;
  }
}

function isWebUrl(raw: string): boolean {
  const url: UrlParts | null = parseUrl(raw);
  return url !== null && !url.hasUser;
}

function webUrl(raw: string): string {
  return isWebUrl(raw) ? raw : '';
}

/** 结构不对返回 null；单条不合法只跳过该条 */
export function decodeBackup(text: string, connections: string[], nowMs: number): BackupData | null {
  const root: JsonObject | null = parseObject(text);
  const saved: JsonObject | null = root === null ? null : asObject(root['library']);
  if (root === null || saved === null || readNumber(root, 'version', 0) !== 1 || !Array.isArray(root['likes'])) {
    return null;
  }
  const reader: BackupReader = new BackupReader(connections);
  const albums: Album[] = [];
  for (const item of objectList(saved['albums'])) {
    const id: string = readText(item, 'id', 80);
    const name: string = readText(item, 'name', 40).trim();
    const builtIn: boolean = id === FAVORITES_ID || id === LATER_ID;
    if (!builtIn && (!new RegExp('^[0-9a-fA-F-]{36}$').test(id) || name.length === 0)) {
      continue;
    }
    const videos: VideoItem[] = [];
    for (const entry of objectList(item['videos'])) {
      const video: VideoItem | null = reader.video(entry);
      if (video !== null) {
        videos.push(video);
      }
    }
    albums.push({ id: id, name: name, videos: distinctVideos(videos), coverKey: readText(item, 'coverKey') });
  }
  const marks: MarkEntry[] = [];
  const savedMarks: JsonObject = asObject(saved['marks']) ?? {};
  for (const key of Object.keys(savedMarks)) {
    const points: TimeMark[] = readMarks(savedMarks[key]);
    if (points.length > 0 && !key.startsWith('local:')) {
      marks.push({ key: key, video: null, marks: points, updatedAt: 0 });
    }
  }
  const likes: LikeRecord[] = [];
  for (const item of objectList(root['likes'])) {
    const video: VideoItem | null = reader.video(item['video']);
    if (video !== null) {
      likes.push({ video: video, likedAt: readCount(item, 'likedAt', nowMs) });
    }
  }
  const recents: WatchRecord[] = [];
  for (const item of objectList(root['recents']).slice(0, MAX_RECENTS)) {
    const video: VideoItem | null = reader.video(item['video']);
    if (video !== null) {
      recents.push({
        video: video,
        positionMs: readCount(item, 'positionMs', 0),
        durationMs: readCount(item, 'durationMs', 0),
        // 备份里没有观看时间：用很小的值保持原有顺序，并排在本机记录之后。
        watchedAt: MAX_RECENTS - recents.length
      });
    }
  }
  const player: JsonObject = asObject(root['player']) ?? {};
  const theme: string = readText(root, 'theme', 20);
  return {
    library: {
      albums: albums,
      searches: textList(saved['recent']).map((item: string): string => item.substring(0, 120)).slice(0, 12),
      marks: marks
    },
    likes: likes,
    recents: recents,
    player: player,
    // 旧版的其他主题名都是深色。
    theme: theme === AppTheme.LIGHT ? AppTheme.LIGHT : theme === AppTheme.SYSTEM ? AppTheme.SYSTEM : AppTheme.NIGHT,
    wifiOnly: readFlag(player, 'wifiOnly', false),
    skipped: reader.skipped
  };
}
