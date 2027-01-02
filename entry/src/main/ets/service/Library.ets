/**
 * 合集、稍后再看、书签与搜索历史。所有修改先写盘再更新界面，失败时用 notices 提示。
 */
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { SerialQueue } from '../common/Async';
import { randomUuid } from '../common/Hash';
import { notices } from '../common/Notices';
import { dataDir, readTextOrNull, writeTextAtomic } from '../data/Files';
import { Album, FAVORITES_ID, LATER_ID, MarkedVideo, TimeMark } from '../model/Library';
import {
  addMark, addVideos, albumHas, albumNameError, createAlbum, decodeLibrary, deleteAlbum, emptyLibrary, encodeLibrary,
  LibraryState, MarkEntry, mergeLibrary, moveVideo, rememberSearch, removeMark, removeVideos, renameAlbum,
  setAlbumCover, transferVideos, withSearches
} from '../model/LibraryState';
import { VideoItem, videoKey } from '../model/Video';
import { syncKey } from './Likes';
import { recommender } from './Recommender';
import { settings } from './Settings';
import { SyncKind, syncLog } from './SyncLog';

@ObservedV2
export class Library {
  /** 前两个固定是默认收藏夹与稍后再看 */
  @Trace albums: Album[] = emptyLibrary().albums;
  @Trace recentSearches: string[] = [];
  @Trace loaded: boolean = false;
  @Trace private entries: MarkEntry[] = [];
  private state: LibraryState = emptyLibrary();
  private readonly queue: SerialQueue = new SerialQueue();
  /** 从备份恢复的书签没有视频信息，用它到其他记录里查找 */
  private lookup: (key: string) => VideoItem | null = (_key: string): VideoItem | null => null;

  async load(): Promise<void> {
    await this.queue.run((): Promise<void> => this.ensureLoaded());
  }

  setLookup(lookup: (key: string) => VideoItem | null): void {
    this.lookup = lookup;
  }

  album(id: string): Album | null {
    return this.albums.find((album: Album): boolean => album.id === id) ?? null;
  }

  cover(album: Album): VideoItem | null {
    const chosen: VideoItem | undefined = album.coverKey.length === 0 ? undefined :
      album.videos.find((video: VideoItem): boolean => videoKey(video) === album.coverKey);
    return chosen ?? (album.videos.length > 0 ? album.videos[0] : null);
  }

  contains(albumId: string, video: VideoItem): boolean {
    const album: Album | null = this.album(albumId);
    return album !== null && albumHas(album, videoKey(video));
  }

  /** 视频在任意合集里（不含稍后再看），用来点亮收藏图标 */
  isCollected(video: VideoItem): boolean {
    const key: string = videoKey(video);
    return this.albums.some((album: Album): boolean => album.id !== LATER_ID && albumHas(album, key));
  }

  isLater(video: VideoItem): boolean {
    return this.contains(LATER_ID, video);
  }

  toggle(albumId: string, video: VideoItem): void {
    const key: string = videoKey(video);
    this.edit((state: LibraryState): LibraryState => {
      const album: Album | undefined = state.albums.find((item: Album): boolean => item.id === albumId);
      return album !== undefined && albumHas(album, key) ? removeVideos(state, albumId, [key]) :
        addVideos(state, albumId, [video]);
    });
  }

  toggleLater(video: VideoItem): void {
    const adding: boolean = !this.isLater(video);
    this.toggle(LATER_ID, video);
    notices.show(adding ? '已加入稍后再看' : '已移出稍后再看');
  }

  /** 成功返回空字符串，否则返回原因（重名、长度）。videos 一并加入新合集 */
  createAlbum(name: string, videos: VideoItem[]): string {
    const error: string = albumNameError(this.state, '', name);
    if (error.length === 0) {
      const id: string = randomUuid();
      this.edit((state: LibraryState): LibraryState =>
        addVideos(createAlbum(state, id, name, null), id, videos));
    }
    return error;
  }

  renameAlbum(id: string, name: string): string {
    const error: string = albumNameError(this.state, id, name);
    if (error.length === 0) {
      this.edit((state: LibraryState): LibraryState => renameAlbum(state, id, name));
    }
    return error;
  }

  deleteAlbum(id: string): void {
    this.edit((state: LibraryState): LibraryState => deleteAlbum(state, id));
  }

  setCover(id: string, key: string): void {
    this.edit((state: LibraryState): LibraryState => setAlbumCover(state, id, key));
  }

  /** 拖动排序 */
  move(albumId: string, from: number, to: number): void {
    this.edit((state: LibraryState): LibraryState => moveVideo(state, albumId, from, to));
  }

  /** 移出合集；to 非空时移动到另一个合集 */
  transfer(from: string, videoKeys: string[], to: string): void {
    this.edit((state: LibraryState): LibraryState => transferVideos(state, from, videoKeys, to));
  }

  /** 批量加入合集 */
  addAll(albumId: string, videos: VideoItem[]): void {
    this.edit((state: LibraryState): LibraryState => addVideos(state, albumId, videos));
  }

  marks(video: VideoItem): TimeMark[] {
    const key: string = videoKey(video);
    const entry: MarkEntry | undefined = this.entries.find((item: MarkEntry): boolean => item.key === key);
    return entry === undefined ? [] : entry.marks;
  }

  /** 有书签的视频，最近添加的在前。从备份恢复且找不到对应视频的不列出 */
  markedVideos(): MarkedVideo[] {
    const out: MarkedVideo[] = [];
    for (const entry of this.entries) {
      const video: VideoItem | null = entry.video ?? this.lookup(entry.key);
      if (video !== null) {
        out.push({ video: video, marks: entry.marks });
      }
    }
    return out;
  }

  /** note 为空时自动命名为「片段 N」 */
  addMark(video: VideoItem, positionMs: number, note: string): void {
    this.edit((state: LibraryState): LibraryState => addMark(state, video, positionMs, note, Date.now()));
  }

  removeMark(video: VideoItem, positionMs: number): void {
    this.edit((state: LibraryState): LibraryState => removeMark(state, videoKey(video), positionMs));
  }

  /** 无痕时不记录 */
  rememberSearch(query: string): void {
    if (!settings.incognito) {
      this.edit((state: LibraryState): LibraryState => rememberSearch(state, query));
    }
  }

  removeSearch(query: string): void {
    this.edit((state: LibraryState): LibraryState =>
      withSearches(state, state.searches.filter((item: string): boolean => item !== query)));
  }

  clearSearches(): void {
    this.edit((state: LibraryState): LibraryState => withSearches(state, []));
  }

  /** 供备份使用 */
  snapshot(): LibraryState {
    return this.state;
  }

  async merge(incoming: LibraryState): Promise<void> {
    await this.apply((state: LibraryState): LibraryState => mergeLibrary(state, incoming), true);
  }

  /** 其他设备对「稍后再看」的修改；不学习偏好、不再次上传 */
  async applyLater(added: VideoItem[], removedIds: string[]): Promise<void> {
    await this.apply((state: LibraryState): LibraryState => {
      const later: Album | undefined = state.albums.find((album: Album): boolean => album.id === LATER_ID);
      const keys: string[] = later === undefined ? [] : later.videos
        .filter((video: VideoItem): boolean => removedIds.includes(syncKey(video)))
        .map((video: VideoItem): string => videoKey(video));
      return addVideos(removeVideos(state, LATER_ID, keys), LATER_ID, added);
    }, false);
  }

  private edit(change: (state: LibraryState) => LibraryState): void {
    this.apply(change, true).catch((e: Object): void => notices.show(errorText(e, '收藏与书签保存失败，请重试')));
  }

  private apply(change: (state: LibraryState) => LibraryState, local: boolean): Promise<void> {
    return this.queue.run(async (): Promise<void> => {
      await this.ensureLoaded();
      const before: LibraryState = this.state;
      const next: LibraryState = change(before);
      if (next === before) {
        return;
      }
      try {
        await writeTextAtomic(this.path(), encodeLibrary(next));
      } catch (e) {
        throw new AppError(ErrorKind.STORAGE, '收藏与书签保存失败，请检查手机存储空间');
      }
      this.publish(next);
      if (local) {
        await this.afterEdit(before, next);
      }
    });
  }

  private async ensureLoaded(): Promise<void> {
    if (this.loaded) {
      return;
    }
    const text: string | null = await readTextOrNull(this.path());
    const state: LibraryState | null = text === null ? emptyLibrary() : decodeLibrary(text);
    if (state === null) {
      // 不覆盖损坏的文件，避免彻底丢失用户数据。
      throw new AppError(ErrorKind.STORAGE, '收藏数据无法读取');
    }
    this.publish(state);
    this.loaded = true;
  }

  private publish(state: LibraryState): void {
    this.state = state;
    this.albums = state.albums;
    this.recentSearches = state.searches;
    this.entries = state.marks;
  }

  /** 收藏变化反馈给本机推荐，稍后再看的变化交给同步 */
  private async afterEdit(before: LibraryState, next: LibraryState): Promise<void> {
    const old: Map<string, VideoItem> = this.collect(before, FAVORITES_ID);
    const now: Map<string, VideoItem> = this.collect(next, FAVORITES_ID);
    now.forEach((video: VideoItem, key: string): void => {
      if (!old.has(key)) {
        recommender.signal(video, 8, false);
      }
    });
    old.forEach((video: VideoItem, key: string): void => {
      if (!now.has(key)) {
        recommender.signal(video, -8, false);
      }
    });
    const oldLater: Map<string, VideoItem> = this.collect(before, LATER_ID);
    const newLater: Map<string, VideoItem> = this.collect(next, LATER_ID);
    for (const key of Array.from(newLater.keys())) {
      if (!oldLater.has(key)) {
        await syncLog.note(SyncKind.LATER, syncKey(newLater.get(key) as VideoItem), false);
      }
    }
    for (const key of Array.from(oldLater.keys())) {
      if (!newLater.has(key)) {
        await syncLog.note(SyncKind.LATER, syncKey(oldLater.get(key) as VideoItem), true);
      }
    }
  }

  /** FAVORITES_ID 代表除稍后再看以外的全部合集 */
  private collect(state: LibraryState, id: string): Map<string, VideoItem> {
    const out: Map<string, VideoItem> = new Map<string, VideoItem>();
    for (const album of state.albums) {
      if ((album.id === LATER_ID) === (id === LATER_ID)) {
        for (const video of album.videos) {
          out.set(videoKey(video), video);
        }
      }
    }
    return out;
  }

  private path(): string {
    return `${dataDir('state')}/library.json`;
  }
}

export const library: Library = new Library();