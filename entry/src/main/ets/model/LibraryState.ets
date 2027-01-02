/**
 * 合集、书签与搜索历史的状态与修改规则。每个函数都返回新状态，不修改传入的对象。
 * 纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, parseObject, readCount, readNumber, readText, textList } from '../common/Json';
import { Album, FAVORITES_ID, isBuiltInAlbum, LATER_ID, TimeMark } from './Library';
import { distinctVideos, VideoItem, videoKey } from './Video';
import { encodeVideo, readVideo } from './VideoCodec';

export const MAX_SEARCHES: number = 12;
export const MAX_NOTE: number = 60;

/** 一个视频的全部书签。video 为 null 表示从备份恢复、暂时找不到对应视频 */
export interface MarkEntry {
  key: string;
  video: VideoItem | null;
  /** 按时间点升序 */
  marks: TimeMark[];
  /** 毫秒 */
  updatedAt: number;
}

export interface LibraryState {
  albums: Album[];
  searches: string[];
  /** 最近修改的在前 */
  marks: MarkEntry[];
}

function builtIn(id: string): Album {
  return { id: id, name: id === LATER_ID ? '稍后再看' : '默认收藏夹', videos: [], coverKey: '' };
}

export function emptyLibrary(): LibraryState {
  return { albums: [builtIn(FAVORITES_ID), builtIn(LATER_ID)], searches: [], marks: [] };
}

export function albumHas(album: Album, key: string): boolean {
  return album.videos.some((video: VideoItem): boolean => videoKey(video) === key);
}

/** 名称不可用时返回原因，可用返回空字符串。id 是正在改名的合集，新建时为空 */
export function albumNameError(state: LibraryState, id: string, raw: string): string {
  const name: string = raw.trim();
  if (name.length === 0 || name.length > 40) {
    return '名称需为 1 至 40 个字符';
  }
  return state.albums.some((album: Album): boolean =>
    album.id !== id && album.name.toLowerCase() === name.toLowerCase()) ? '已存在同名合集' : '';
}

function withAlbum(state: LibraryState, id: string, change: (album: Album) => Album): LibraryState {
  return {
    albums: state.albums.map((album: Album): Album => album.id === id ? change(album) : album),
    searches: state.searches,
    marks: state.marks
  };
}

function withVideos(album: Album, videos: VideoItem[]): Album {
  const keys: string[] = videos.map((video: VideoItem): string => videoKey(video));
  return {
    id: album.id,
    name: album.name,
    videos: videos,
    coverKey: keys.includes(album.coverKey) ? album.coverKey : ''
  };
}

export function createAlbum(state: LibraryState, id: string, name: string, video: VideoItem | null): LibraryState {
  const album: Album = { id: id, name: name.trim(), videos: video === null ? [] : [video], coverKey: '' };
  return { albums: state.albums.concat([album]), searches: state.searches, marks: state.marks };
}

export function renameAlbum(state: LibraryState, id: string, name: string): LibraryState {
  return withAlbum(state, id, (album: Album): Album => isBuiltInAlbum(album) ? album :
    { id: album.id, name: name.trim(), videos: album.videos, coverKey: album.coverKey });
}

export function deleteAlbum(state: LibraryState, id: string): LibraryState {
  return {
    albums: state.albums.filter((album: Album): boolean => isBuiltInAlbum(album) || album.id !== id),
    searches: state.searches,
    marks: state.marks
  };
}

/** 新加入的排在最前 */
export function addVideos(state: LibraryState, id: string, videos: VideoItem[]): LibraryState {
  return withAlbum(state, id, (album: Album): Album => {
    const fresh: VideoItem[] = videos.filter((video: VideoItem): boolean => !albumHas(album, videoKey(video)));
    return withVideos(album, distinctVideos(fresh.concat(album.videos)));
  });
}

export function removeVideos(state: LibraryState, id: string, keys: string[]): LibraryState {
  return withAlbum(state, id, (album: Album): Album =>
    withVideos(album, album.videos.filter((video: VideoItem): boolean => !keys.includes(videoKey(video)))));
}

/** to 为空字符串表示只移出；目标不存在时不做任何修改 */
export function transferVideos(state: LibraryState, from: string, keys: string[], to: string): LibraryState {
  const source: Album | undefined = state.albums.find((album: Album): boolean => album.id === from);
  if (source === undefined || from === to ||
    (to.length > 0 && !state.albums.some((album: Album): boolean => album.id === to))) {
    return state;
  }
  const moved: VideoItem[] = source.videos.filter((video: VideoItem): boolean => keys.includes(videoKey(video)));
  const next: LibraryState = removeVideos(state, from, keys);
  return to.length === 0 ? next : addVideos(next, to, moved);
}

export function moveVideo(state: LibraryState, id: string, from: number, to: number): LibraryState {
  return withAlbum(state, id, (album: Album): Album => {
    if (from < 0 || to < 0 || from >= album.videos.length || to >= album.videos.length || from === to) {
      return album;
    }
    const videos: VideoItem[] = album.videos.slice();
    const moved: VideoItem = videos.splice(from, 1)[0];
    videos.splice(to, 0, moved);
    return withVideos(album, videos);
  });
}

export function setAlbumCover(state: LibraryState, id: string, key: string): LibraryState {
  return withAlbum(state, id, (album: Album): Album => albumHas(album, key) ?
    { id: album.id, name: album.name, videos: album.videos, coverKey: key } : album);
}

export function rememberSearch(state: LibraryState, raw: string): LibraryState {
  const query: string = raw.trim().substring(0, 120);
  if (query.length === 0) {
    return state;
  }
  const rest: string[] = state.searches.filter((item: string): boolean => item.toLowerCase() !== query.toLowerCase());
  return { albums: state.albums, searches: [query].concat(rest).slice(0, MAX_SEARCHES), marks: state.marks };
}

export function withSearches(state: LibraryState, searches: string[]): LibraryState {
  return { albums: state.albums, searches: searches, marks: state.marks };
}

/** 同一时间点只保留一个书签，重复添加视为改备注 */
export function addMark(state: LibraryState, video: VideoItem, positionMs: number, rawNote: string,
  nowMs: number): LibraryState {
  const key: string = videoKey(video);
  const previous: MarkEntry | undefined = state.marks.find((item: MarkEntry): boolean => item.key === key);
  const existing: TimeMark[] = previous === undefined ? [] : previous.marks;
  const note: string = rawNote.trim().substring(0, MAX_NOTE);
  const mark: TimeMark = {
    positionMs: Math.max(0, Math.floor(positionMs)),
    note: note.length > 0 ? note : `片段 ${existing.length + 1}`
  };
  const marks: TimeMark[] = existing.filter((item: TimeMark): boolean => item.positionMs !== mark.positionMs)
    .concat([mark]);
  return withMarks(state, { key: key, video: video, marks: sorted(marks), updatedAt: nowMs });
}

export function removeMark(state: LibraryState, key: string, positionMs: number): LibraryState {
  const entry: MarkEntry | undefined = state.marks.find((item: MarkEntry): boolean => item.key === key);
  if (entry === undefined) {
    return state;
  }
  const marks: TimeMark[] = entry.marks.filter((item: TimeMark): boolean => item.positionMs !== positionMs);
  return withMarks(state, { key: key, video: entry.video, marks: marks, updatedAt: entry.updatedAt });
}

function withMarks(state: LibraryState, entry: MarkEntry): LibraryState {
  const rest: MarkEntry[] = state.marks.filter((item: MarkEntry): boolean => item.key !== entry.key);
  const marks: MarkEntry[] = entry.marks.length === 0 ? rest : [entry].concat(rest);
  return {
    albums: state.albums,
    searches: state.searches,
    marks: marks.sort((a: MarkEntry, b: MarkEntry): number => b.updatedAt - a.updatedAt)
  };
}

function sorted(marks: TimeMark[]): TimeMark[] {
  return marks.sort((a: TimeMark, b: TimeMark): number => a.positionMs - b.positionMs);
}

/** 合并备份：同 ID 或同名的合集合并内容，书签按时间点去重，本机内容优先 */
export function mergeLibrary(state: LibraryState, incoming: LibraryState): LibraryState {
  const albums: Album[] = state.albums.slice();
  for (const album of incoming.albums) {
    const index: number = albums.findIndex((item: Album): boolean => item.id === album.id ||
      (!isBuiltInAlbum(item) && !isBuiltInAlbum(album) && item.name.toLowerCase() === album.name.toLowerCase()));
    if (index < 0) {
      albums.push(withVideos(album, distinctVideos(album.videos)));
    } else {
      albums[index] = withVideos(albums[index], distinctVideos(albums[index].videos.concat(album.videos)));
    }
  }
  let searches: string[] = state.searches.slice();
  for (const item of incoming.searches) {
    if (!searches.includes(item)) {
      searches.push(item);
    }
  }
  searches = searches.slice(0, MAX_SEARCHES);
  const marks: MarkEntry[] = state.marks.slice();
  for (const entry of incoming.marks) {
    const index: number = marks.findIndex((item: MarkEntry): boolean => item.key === entry.key);
    if (index < 0) {
      marks.push(entry);
      continue;
    }
    const current: MarkEntry = marks[index];
    const known: number[] = current.marks.map((mark: TimeMark): number => mark.positionMs);
    const extra: TimeMark[] = entry.marks.filter((mark: TimeMark): boolean => !known.includes(mark.positionMs));
    marks[index] = {
      key: current.key,
      video: current.video ?? entry.video,
      marks: sorted(current.marks.concat(extra)),
      updatedAt: current.updatedAt
    };
  }
  return { albums: albums, searches: searches, marks: marks };
}

// ── 存储格式 ──

function videoObject(video: VideoItem): Object {
  return JSON.parse(encodeVideo(video)) as Object;
}

export function encodeLibrary(state: LibraryState): string {
  const albums: Object[] = state.albums.map((album: Album): Object => {
    const out: Record<string, Object> = {
      'id': album.id,
      'name': album.name,
      'coverKey': album.coverKey,
      'videos': album.videos.map((video: VideoItem): Object => videoObject(video))
    };
    return out;
  });
  const marks: Object[] = state.marks.map((entry: MarkEntry): Object => {
    const out: Record<string, Object> = { 'key': entry.key, 'marks': entry.marks, 'updatedAt': entry.updatedAt };
    if (entry.video !== null) {
      out['video'] = videoObject(entry.video);
    }
    return out;
  });
  const root: Record<string, Object> = {
    'version': 1,
    'albums': albums,
    'searches': state.searches,
    'marks': marks
  };
  return JSON.stringify(root);
}

/** 内容损坏返回 null，调用方不能把它当成空数据覆盖 */
export function decodeLibrary(text: string): LibraryState | null {
  const root: JsonObject | null = parseObject(text);
  if (root === null || !Array.isArray(root['albums'])) {
    return null;
  }
  const albums: Album[] = [];
  for (const item of objectList(root['albums'])) {
    const id: string = readText(item, 'id', 80);
    if (id.length > 0 && !albums.some((album: Album): boolean => album.id === id)) {
      const videos: VideoItem[] = [];
      for (const entry of objectList(item['videos'])) {
        const video: VideoItem | null = readVideo(entry);
        if (video !== null) {
          videos.push(video);
        }
      }
      albums.push({
        id: id,
        name: readText(item, 'name', 40),
        videos: distinctVideos(videos),
        coverKey: readText(item, 'coverKey')
      });
    }
  }
  for (const id of [LATER_ID, FAVORITES_ID]) {
    const index: number = albums.findIndex((album: Album): boolean => album.id === id);
    const album: Album = index < 0 ? builtIn(id) : albums.splice(index, 1)[0];
    albums.unshift(album);
  }
  const marks: MarkEntry[] = [];
  for (const item of objectList(root['marks'])) {
    const key: string = readText(item, 'key');
    const points: TimeMark[] = readMarks(item['marks']);
    const source: JsonObject | null = asObject(item['video']);
    if (key.length > 0 && points.length > 0) {
      marks.push({
        key: key,
        video: source === null ? null : readVideo(source),
        marks: points,
        updatedAt: readCount(item, 'updatedAt', 0)
      });
    }
  }
  return { albums: albums, searches: textList(root['searches']).slice(0, MAX_SEARCHES), marks: marks };
}

export function readMarks(value: Object | undefined): TimeMark[] {
  const out: TimeMark[] = [];
  for (const item of objectList(value)) {
    const position: number = readNumber(item, 'positionMs', -1);
    if (position >= 0 && !out.some((mark: TimeMark): boolean => mark.positionMs === position)) {
      out.push({ positionMs: position, note: readText(item, 'note', MAX_NOTE) });
    }
  }
  return sorted(out);
}