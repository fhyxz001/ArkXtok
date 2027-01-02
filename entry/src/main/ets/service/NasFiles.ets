/**
 * WebDAV / OpenList 文件：浏览、播放、上传、离线缓存、索引与自动归档。
 * 连接由 nasHub 生成，这里不保存地址和密码。
 */
import { fileIo, hash } from '@kit.CoreFileKit';
import { AppError, ErrorKind, errorText, isCanceled } from '../common/AppError';
import { CancelToken, canceledError, Limiter, SerialQueue } from '../common/Async';
import { notices } from '../common/Notices';
import {
  cacheDir, dataDir, fileSize, listFiles, readTextOrNull, removeFile, requireSpace, toFileUri, writeTextAtomic
} from '../data/Files';
import { captureThumbnail } from '../data/Frames';
import { httpFetch, HttpOptions, httpOptions, HttpReply } from '../data/Http';
import { PrefStore } from '../data/Prefs';
import { LocalVideo } from '../model/Local';
import { NasConnection, NasEntry, NasEntryType } from '../model/Nas';
import {
  decodeIndexes, emptyIndex, encodeIndexes, mergeScan, NasIndex, OfflineCopy, removeRoot, scanFolders, withOffline
} from '../model/NasIndex';
import { baseName, entryKey, entryVideo, parentPath, validNasPath } from '../model/NasListing';
import { copyVideo, newVideo, RecordStatus, VideoItem, VideoOrigin } from '../model/Video';
import { textList } from '../common/Json';
import { localVideos } from './LocalVideos';
import { NasFileClient, NasLocation, openNasClient, WebDavClient } from './NasClients';
import { nasHub } from './NasHub';
import { nasServer } from './NasServer';
import { network } from './Network';
import { QueueItem } from './PlayQueue';
import { records } from './Records';

const MB: number = 1024 * 1024;
/** 为了截取封面，只读取文件头尾各这么多 */
const THUMB_PART: number = 2 * MB;
const MAX_PINS: number = 30;

/** 一个文件浏览页的状态。页面出现时创建，离开时调用 close() */
@ObservedV2
export class NasBrowser {
  readonly connectionKey: string;
  @Trace path: string = '';
  /** 文件夹在前，按名称排序；只包含文件夹、视频与图片 */
  @Trace entries: NasEntry[] = [];
  @Trace loading: boolean = false;
  @Trace error: string = '';
  /** 错误是账号密码问题，界面引导去填写 */
  @Trace needAccount: boolean = false;
  /** 返回上一级时先显示之前的内容 */
  private readonly visited: Map<string, NasEntry[]> = new Map<string, NasEntry[]>();
  private token: CancelToken = new CancelToken();

  constructor(connectionKey: string) {
    this.connectionKey = connectionKey;
  }

  /** 打开上次所在的文件夹；它已经不在时回到根目录 */
  async start(): Promise<void> {
    const last: string = nasFiles.lastPath(this.connectionKey);
    await this.open(last);
    if (last.length > 0 && this.error.length > 0 && !this.needAccount && this.path === last) {
      await this.open('');
    }
  }

  /** 失败写进 error，不抛错 */
  async open(path: string): Promise<void> {
    if (!validNasPath(path)) {
      return;
    }
    this.token.cancel();
    const token: CancelToken = new CancelToken();
    this.token = token;
    this.path = path;
    this.entries = this.visited.get(path) ?? [];
    this.loading = true;
    this.error = '';
    this.needAccount = false;
    try {
      const entries: NasEntry[] = await nasFiles.client(this.connectionKey).list(path, token);
      if (!token.canceled) {
        this.entries = entries;
        this.visited.set(path, entries);
        nasFiles.rememberPath(this.connectionKey, path);
      }
    } catch (e) {
      if (!token.canceled) {
        this.error = errorText(e as Object, '无法打开这个文件夹');
        this.needAccount = e instanceof AppError && e.kind === ErrorKind.AUTH;
      }
    } finally {
      if (!token.canceled) {
        this.loading = false;
      }
    }
  }

  /** 打开上一级；已在根目录返回 false */
  up(): boolean {
    if (this.path.length === 0) {
      return false;
    }
    this.open(parentPath(this.path));
    return true;
  }

  async refresh(): Promise<void> {
    await this.open(this.path);
  }

  /** 当前文件夹里的视频 */
  videos(): VideoItem[] {
    const out: VideoItem[] = [];
    for (const entry of this.entries) {
      const video: VideoItem | null = nasFiles.video(this.connectionKey, entry);
      if (video !== null) {
        out.push(video);
      }
    }
    return out;
  }

  /** 短视频流：视频逐条，图片合并成一个合集 */
  queueItems(): QueueItem[] {
    const conn: NasConnection | null = nasFiles.connection(this.connectionKey);
    const images: NasEntry[] = this.entries.filter((entry: NasEntry): boolean => entry.type === NasEntryType.IMAGE);
    const out: QueueItem[] = [];
    for (const entry of this.entries) {
      if (conn !== null && entry.type === NasEntryType.VIDEO) {
        const video: VideoItem = entryVideo(conn, entry);
        out.push({ key: video.id, video: video, images: [], connectionKey: conn.key });
      } else if (conn !== null && images.length > 0 && entry === images[0]) {
        const album: VideoItem = newVideo(`nas:album:${conn.key}:${this.path}`, '', VideoOrigin.NAS_FILE);
        album.title = this.path.length > 0 ? baseName(this.path) : conn.label;
        album.nasSourceKey = conn.key;
        out.push({ key: album.id, video: album, images: images, connectionKey: conn.key });
      }
    }
    return out;
  }

  close(): void {
    this.token.cancel();
    this.loading = false;
  }
}

/** 连接对应的视频列表，随索引一起重新计算，界面可以反复读取 */
interface IndexView {
  index: NasIndex;
  videos: VideoItem[];
}

@ObservedV2
export class NasFiles {
  /** 可用的文件连接（已启用且不支持的协议已排除） */
  @Trace connections: NasConnection[] = [];
  /** 扫描、上传、缓存等长任务的进度文案；空字符串表示空闲 */
  @Trace busy: string = '';
  /** 最近一次长任务的结果文案 */
  @Trace result: string = '';
  /** 自动归档目标：新下载完成后上传到这里；key 为空表示关闭 */
  @Trace archiveKey: string = '';
  @Trace archivePath: string = '';
  /** 等待归档的文件数 */
  @Trace archivePending: number = 0;
  @Trace private views: IndexView[] = [];
  @Trace private pinned: Map<string, string[]> = new Map<string, string[]>();
  private indexes: NasIndex[] = [];
  private indexReady: boolean = false;
  private outbox: string[] = [];
  private archiving: boolean = false;
  private archiveAgain: boolean = false;
  private task: CancelToken = new CancelToken();
  /** 当前长任务的名称，传输进度接在后面 */
  private label: string = '';
  private readonly saves: SerialQueue = new SerialQueue();
  private readonly imageLoads: Limiter = new Limiter(4);
  private readonly thumbLoads: Limiter = new Limiter(2);
  /** 本次启动内截不到封面的文件，不再反复下载 */
  private readonly noThumb: Set<string> = new Set<string>();
  private readonly store: PrefStore = new PrefStore('arkxtok_nasfiles');

  /** 启动时调用一次 */
  async start(): Promise<void> {
    this.archiveKey = this.store.text('archiveKey', '');
    this.archivePath = this.store.text('archivePath', '');
    this.outbox = textList(this.store.json('outbox'));
    this.archivePending = this.outbox.length;
    nasHub.onChange((): void => this.updateConnections());
    this.updateConnections();
    try {
      const text: string | null = await readTextOrNull(this.indexPath());
      const saved: NasIndex[] | null = text === null ? [] : decodeIndexes(text);
      if (saved === null) {
        throw new Error('内容损坏');
      }
      this.indexes = saved.map((item: NasIndex): NasIndex => withOffline(item, item.offline.filter(offlineValid)));
      this.indexReady = true;
      this.publish();
      for (const path of await listFiles(dataDir('nas-offline'))) {
        if (path.endsWith('.part')) {
          await removeFile(path);
        }
      }
    } catch (e) {
      // 保留原文件，不用空索引覆盖。
      notices.show('NAS 索引读取失败，原内容已保留');
    }
  }

  connection(key: string): NasConnection | null {
    for (const item of this.connections) {
      if (item.key === key) {
        return item;
      }
    }
    return null;
  }

  video(connectionKey: string, entry: NasEntry): VideoItem | null {
    const conn: NasConnection | null = this.connection(connectionKey);
    return conn === null || entry.type !== NasEntryType.VIDEO ? null : entryVideo(conn, entry);
  }

  /** 供 NasBrowser 使用 */
  client(connectionKey: string): NasFileClient {
    return openNasClient(this.requireConnection(connectionKey));
  }

  lastPath(connectionKey: string): string {
    const path: string = this.store.text(`last:${connectionKey}`, '');
    return validNasPath(path) ? path : '';
  }

  rememberPath(connectionKey: string, path: string): void {
    this.store.put(`last:${connectionKey}`, path);
    this.store.save();
  }

  /** 播放、缓存前取得最终地址，已校验每一跳重定向 */
  async locate(video: VideoItem, token: CancelToken | null): Promise<NasLocation> {
    return this.client(video.nasSourceKey).locate(video.nasPath, '', token);
  }

  /** 离线副本的路径；没有则为空字符串 */
  offlinePath(video: VideoItem): string {
    const key: string = offlineKey(video);
    const copy: OfflineCopy | null = key.length > 0 ? this.findOffline(key) : null;
    return copy !== null && offlineValid(copy) ? offlineFile(copy.key) : '';
  }

  /** 图片合集里的图片：下载到缓存后返回可给 Image 的地址 */
  imageFile(connectionKey: string, entry: NasEntry): Promise<string> {
    return this.imageLoads.run(async (): Promise<string> => {
      const conn: NasConnection = this.requireConnection(connectionKey);
      const extension: string = entry.path.substring(entry.path.lastIndexOf('.') + 1).toLowerCase();
      const path: string = `${cacheDir('images')}/${entryKey(conn, entry)}.${extension}`;
      if (fileSize(path) <= 0) {
        if (entry.size > 60 * MB) {
          throw new AppError(ErrorKind.FORMAT, '图片过大，无法显示');
        }
        await this.fetchFile(conn.key, entry.path, entry.sign, path, entry.size, new CancelToken());
      }
      return toFileUri(path);
    });
  }

  /** 视频封面：截取一帧并缓存；失败返回空字符串 */
  async thumbnail(video: VideoItem): Promise<string> {
    const key: string = offlineKey(video);
    if (key.length === 0) {
      return '';
    }
    const target: string = `${cacheDir('thumbs')}/${key}.jpg`;
    if (fileSize(target) > 0) {
      return toFileUri(target);
    }
    // 每张封面要读几兆内容，不在移动网络下进行；已离线的不受影响。
    if (this.noThumb.has(key) || (!network.wifi && this.offlinePath(video).length === 0)) {
      return '';
    }
    const made: boolean = await this.thumbLoads.run((): Promise<boolean> => this.makeThumbnail(video, key, target));
    if (!made) {
      this.noThumb.add(key);
    }
    return made ? toFileUri(target) : '';
  }

  // ── 常用文件夹 ──

  pins(connectionKey: string): string[] {
    return this.pinned.get(connectionKey) ?? [];
  }

  togglePin(connectionKey: string, path: string): void {
    const current: string[] = this.pins(connectionKey);
    const next: string[] = current.includes(path) ? current.filter((item: string): boolean => item !== path) :
      current.concat([path]).slice(-MAX_PINS);
    const all: Map<string, string[]> = new Map<string, string[]>(this.pinned);
    all.set(connectionKey, next);
    this.pinned = all;
    this.store.put(`pins:${connectionKey}`, JSON.stringify(next));
    this.store.save();
  }

  // ── 索引：把文件夹加入「混播」媒体库 ──

  indexedFolders(connectionKey: string): string[] {
    const view: IndexView | null = this.view(connectionKey);
    return view === null ? [] : view.index.roots;
  }

  indexedVideos(connectionKey: string): VideoItem[] {
    const view: IndexView | null = this.view(connectionKey);
    return view === null ? [] : view.videos;
  }

  /** 全部连接里已索引和已离线的视频，供搜索与书签查找 */
  allVideos(): VideoItem[] {
    let out: VideoItem[] = this.offlineVideos();
    for (const view of this.views) {
      out = out.concat(view.videos.filter((video: VideoItem): boolean => !this.isOffline(video)));
    }
    return out;
  }

  /** 扫描并加入索引。中途断网会保留旧索引 */
  async addToIndex(connectionKey: string, path: string): Promise<void> {
    await this.run('正在扫描', async (token: CancelToken): Promise<string> => {
      const videos: NasEntry[] = await this.scan(connectionKey, [path], token);
      await this.commit(mergeScan(this.indexOf(connectionKey), path, videos));
      return `已加入混播 · ${videos.length} 个视频`;
    });
  }

  async removeFromIndex(connectionKey: string, path: string): Promise<void> {
    await this.run('正在移除', async (_token: CancelToken): Promise<string> => {
      await this.commit(removeRoot(this.indexOf(connectionKey), path));
      return '已移出混播，NAS 上的文件不受影响';
    });
  }

  async rescan(connectionKey: string): Promise<void> {
    await this.run('正在扫描', async (token: CancelToken): Promise<string> => {
      const index: NasIndex = this.indexOf(connectionKey);
      const videos: NasEntry[] = await this.scan(connectionKey, index.roots, token);
      await this.commit({
        connectionKey: connectionKey, roots: index.roots, videos: videos, offline: this.indexOf(connectionKey).offline
      });
      return `索引已更新 · ${videos.length} 个视频`;
    });
  }

  // ── 离线缓存 ──

  isOffline(video: VideoItem): boolean {
    const key: string = offlineKey(video);
    return key.length > 0 && this.findOffline(key) !== null;
  }

  offlineVideos(): VideoItem[] {
    const out: VideoItem[] = [];
    for (const view of this.views) {
      for (const copy of view.index.offline) {
        const video: VideoItem = newVideo(`nas:${copy.key}`, '', VideoOrigin.NAS_FILE);
        video.title = copy.entry.name;
        video.nasSourceKey = view.index.connectionKey;
        video.nasPath = copy.entry.path;
        video.sizeBytes = copy.entry.size;
        out.push(video);
      }
    }
    return out;
  }

  /** 离线副本占用的字节数 */
  offlineBytes(): number {
    return this.offlineVideos().reduce((sum: number, video: VideoItem): number =>
      sum + Math.max(0, fileSize(offlineFile(offlineKey(video)))), 0);
  }

  async cacheOffline(videos: VideoItem[]): Promise<void> {
    const wanted: VideoItem[] = videos.filter((video: VideoItem): boolean =>
      video.origin === VideoOrigin.NAS_FILE && !this.isOffline(video));
    await this.batch('离线缓存', wanted, async (video: VideoItem, token: CancelToken): Promise<void> => {
      const key: string = offlineKey(video);
      const temp: string = `${dataDir('nas-offline')}/${key}.part`;
      await this.fetchVideo(video, temp, token);
      const entry: NasEntry = {
        path: video.nasPath, name: video.title, type: NasEntryType.VIDEO, size: fileSize(temp), modifiedMs: 0, sign: ''
      };
      await fileIo.rename(temp, offlineFile(key));
      try {
        const index: NasIndex = this.indexOf(video.nasSourceKey);
        await this.commit(withOffline(index, [{ key: key, entry: entry } as OfflineCopy].concat(index.offline)));
      } catch (e) {
        await removeFile(offlineFile(key));
        throw e as Error;
      }
    });
  }

  async removeOffline(videos: VideoItem[]): Promise<void> {
    await this.run('正在移除', async (_token: CancelToken): Promise<string> => {
      let count: number = 0;
      for (const video of videos) {
        const key: string = offlineKey(video);
        const index: NasIndex = this.indexOf(video.nasSourceKey);
        if (index.offline.some((copy: OfflineCopy): boolean => copy.key === key) && await removeFile(offlineFile(key))) {
          await this.commit(withOffline(index, index.offline.filter((copy: OfflineCopy): boolean => copy.key !== key)));
          count++;
        }
      }
      return `已移除 ${count} 个离线副本`;
    });
  }

  // ── 保存与上传 ──

  /** 保存到手机本地视频；支持文件连接与 NAS 媒体库里的视频 */
  async saveToPhone(videos: VideoItem[]): Promise<void> {
    const wanted: VideoItem[] = videos.filter((video: VideoItem): boolean =>
      video.origin === VideoOrigin.NAS_FILE || video.origin === VideoOrigin.NAS_MEDIA);
    await this.batch('保存到手机', wanted, async (video: VideoItem, token: CancelToken): Promise<void> => {
      const temp: string = `${cacheDir('transfer')}/${Date.now()}-${Math.floor(Math.random() * 1000000)}.part`;
      try {
        if (video.origin === VideoOrigin.NAS_FILE) {
          const offline: string = this.offlinePath(video);
          if (offline.length > 0) {
            await fileIo.copyFile(offline, temp);
          } else {
            await this.fetchVideo(video, temp, token);
          }
          await localVideos.adopt(temp, baseName(video.nasPath));
        } else {
          await this.fetchMedia(video, temp, token);
          const path: string = await localVideos.adopt(temp, `${video.id}.mp4`);
          await records.mark(onlineCopy(video), RecordStatus.DOWNLOADED, path);
        }
      } finally {
        await removeFile(temp);
      }
    });
    await localVideos.scan();
  }

  /** 上传后回读校验，再以禁止覆盖的方式改名 */
  async upload(connectionKey: string, path: string, files: LocalVideo[]): Promise<void> {
    const conn: NasConnection = this.requireConnection(connectionKey);
    if (!conn.canUpload) {
      throw new AppError(ErrorKind.UNSUPPORTED, `${conn.label} 不支持上传，请改用 WebDAV`);
    }
    await this.batch('上传', files, (file: LocalVideo, token: CancelToken): Promise<void> =>
      this.uploadFile(conn, path, file.path, file.fileName, token));
  }

  /** 停止当前长任务；已完成的文件保留 */
  cancelBusy(): void {
    this.task.cancel();
  }

  // ── 自动归档 ──

  /** key 为空表示关闭归档 */
  async setArchive(connectionKey: string, path: string): Promise<void> {
    if (connectionKey.length > 0) {
      const conn: NasConnection = this.requireConnection(connectionKey);
      if (!conn.canUpload) {
        throw new AppError(ErrorKind.UNSUPPORTED, `${conn.label} 不支持上传，请改用 WebDAV`);
      }
    }
    if (connectionKey === this.archiveKey && path === this.archivePath) {
      return;
    }
    this.archiveKey = connectionKey;
    this.archivePath = connectionKey.length > 0 ? path : '';
    // 排队中的文件属于原来的目标，不能改传到别处。
    this.saveOutbox([]);
    this.store.put('archiveKey', this.archiveKey);
    this.store.put('archivePath', this.archivePath);
    await this.store.commit();
  }

  /** 供下载服务在文件保存成功后调用；归档失败不影响下载 */
  archive(path: string): void {
    if (this.archiveKey.length > 0 && !this.outbox.includes(path)) {
      this.saveOutbox(this.outbox.concat([path]));
      this.retryArchive();
    }
  }

  retryArchive(): void {
    if (this.archiving) {
      this.archiveAgain = true;
      return;
    }
    if (this.outbox.length > 0 && this.archiveKey.length > 0) {
      this.drainArchive().catch((): void => {
      });
    }
  }

  private async drainArchive(): Promise<void> {
    this.archiving = true;
    const key: string = this.archiveKey;
    const folder: string = this.archivePath;
    const tried: Set<string> = new Set<string>();
    let done: number = 0;
    let failure: string = '';
    try {
      while (key === this.archiveKey && folder === this.archivePath) {
        const path: string | undefined = this.outbox.find((item: string): boolean => !tried.has(item));
        if (path === undefined) {
          break;
        }
        tried.add(path);
        try {
          if (fileSize(path) > 0) {
            await this.uploadFile(this.requireConnection(key), folder, path, baseName(path), new CancelToken());
            done++;
          }
          this.saveOutbox(this.outbox.filter((item: string): boolean => item !== path));
        } catch (e) {
          failure = errorText(e as Object, '无法上传');
        }
      }
    } finally {
      this.archiving = false;
    }
    if (failure.length > 0) {
      notices.show(`自动归档失败：${failure}`);
    } else if (done > 0) {
      notices.show(`已归档 ${done} 个视频到 NAS`);
    }
    if (this.archiveAgain) {
      this.archiveAgain = false;
      this.retryArchive();
    }
  }

  private saveOutbox(next: string[]): void {
    this.outbox = next;
    this.archivePending = next.length;
    this.store.put('outbox', JSON.stringify(next));
    this.store.save();
  }

  // ── 传输 ──

  private async uploadFile(conn: NasConnection, folder: string, path: string, name: string,
    token: CancelToken): Promise<void> {
    const size: number = fileSize(path);
    if (size <= 0) {
      throw new AppError(ErrorKind.MISSING, '手机上的文件已不存在');
    }
    const digest: string = (await hash.hash(path, 'sha256')).toLowerCase();
    token.check();
    await new WebDavClient(conn).upload(path, digest, size, folder, name, token);
  }

  private fetchVideo(video: VideoItem, target: string, token: CancelToken): Promise<void> {
    return this.fetchFile(video.nasSourceKey, video.nasPath, '', target, video.sizeBytes, token);
  }

  /** 失败或大小不符时删除文件 */
  private async fetchFile(connectionKey: string, path: string, sign: string, target: string, size: number,
    token: CancelToken): Promise<void> {
    await requireSpace(size);
    const temp: string = target.endsWith('.part') ? target : `${target}.part`;
    try {
      await this.client(connectionKey).download(path, sign, temp, token, (received: number, total: number): void => {
        this.showTransfer(received, total > 0 ? total : size);
      });
      if (size >= 0 && fileSize(temp) !== size) {
        throw new AppError(ErrorKind.NETWORK, '文件没有传输完整，请重试', true);
      }
      if (temp !== target) {
        await fileIo.rename(temp, target);
      }
    } catch (e) {
      await removeFile(temp);
      throw e as Error;
    }
  }

  private async fetchMedia(video: VideoItem, target: string, token: CancelToken): Promise<void> {
    await requireSpace(video.sizeBytes);
    await nasServer.download(video.mediaKey, target, token, (received: number, total: number): void =>
      this.showTransfer(received, total > 0 ? total : video.sizeBytes));
  }

  /** 只下载文件头尾就能截到首帧：索引通常在开头或结尾 */
  private async makeThumbnail(video: VideoItem, key: string, target: string): Promise<boolean> {
    const offline: string = this.offlinePath(video);
    if (offline.length > 0) {
      return captureThumbnail(offline, target);
    }
    const temp: string = `${cacheDir('transfer')}/thumb-${key}.part`;
    let file: fileIo.File | null = null;
    try {
      const location: NasLocation = await this.locate(video, null);
      const size: number = location.size > 0 ? location.size : video.sizeBytes;
      if (size <= 0) {
        return false;
      }
      file = await fileIo.open(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const head: ArrayBuffer = await fetchRange(location, 0, Math.min(size, THUMB_PART) - 1);
      await fileIo.write(file.fd, head, { offset: 0 });
      if (size > head.byteLength) {
        const from: number = Math.max(head.byteLength, size - THUMB_PART);
        const tail: ArrayBuffer = await fetchRange(location, from, size - 1);
        // 中间留空，文件总长与原文件一致，解析器才能按偏移找到结尾的索引。
        await fileIo.write(file.fd, tail, { offset: from });
      }
      fileIo.closeSync(file);
      file = null;
      return await captureThumbnail(temp, target);
    } catch (e) {
      return false;
    } finally {
      if (file !== null) {
        fileIo.closeSync(file);
      }
      await removeFile(temp);
    }
  }

  // ── 长任务 ──

  private showTransfer(received: number, total: number): void {
    if (this.label.length > 0 && total > 0) {
      const text: string = `${this.label} · ${Math.min(99, Math.floor(received * 100 / total))}%`;
      if (text !== this.busy) {
        this.busy = text;
      }
    }
  }

  /** 同时只执行一个长任务。用户停止时正常返回并写入 result，其他失败抛出 */
  private async run(label: string, action: (token: CancelToken) => Promise<string>): Promise<void> {
    if (this.busy.length > 0) {
      throw new AppError(ErrorKind.OTHER, '请等当前任务完成，或先停止它');
    }
    if (!this.indexReady) {
      throw new AppError(ErrorKind.STORAGE, 'NAS 索引没有读取成功，请重启应用');
    }
    const token: CancelToken = new CancelToken();
    this.task = token;
    this.busy = label;
    this.result = '';
    try {
      const message: string = await action(token);
      this.result = message;
    } catch (e) {
      if (!isCanceled(e as Object)) {
        throw e as Error;
      }
      this.result = '已停止，已完成的内容仍保留';
    } finally {
      this.label = '';
      this.busy = '';
    }
  }

  private batch<T>(label: string, items: T[], transfer: (item: T, token: CancelToken) => Promise<void>): Promise<void> {
    return this.run(label, async (token: CancelToken): Promise<string> => {
      let done: number = 0;
      let reason: string = '';
      for (let i = 0; i < items.length; i++) {
        token.check();
        this.label = items.length > 1 ? `${label} ${i + 1} / ${items.length}` : label;
        this.busy = this.label;
        try {
          await transfer(items[i], token);
          done++;
        } catch (e) {
          if (token.canceled) {
            throw canceledError();
          }
          reason = errorText(e as Object, '请检查连接与存储空间');
        }
      }
      if (items.length > 0 && done === 0) {
        throw new AppError(ErrorKind.OTHER, `${label}失败：${reason}`);
      }
      const failed: number = items.length - done;
      return `${label}完成 ${done} 个${failed > 0 ? `，${failed} 个失败：${reason}` : ''}`;
    });
  }

  private scan(connectionKey: string, roots: string[], token: CancelToken): Promise<NasEntry[]> {
    const client: NasFileClient = this.client(connectionKey);
    return scanFolders(roots, (path: string): Promise<NasEntry[]> => {
      token.check();
      return client.list(path, token);
    }, (folders: number, videos: number): void => {
      this.busy = `已扫描 ${folders} 个文件夹 · ${videos} 个视频`;
    });
  }

  // ── 索引存储 ──

  private indexOf(connectionKey: string): NasIndex {
    return this.indexes.find((item: NasIndex): boolean => item.connectionKey === connectionKey) ??
      emptyIndex(connectionKey);
  }

  private commit(next: NasIndex): Promise<void> {
    return this.saves.run(async (): Promise<void> => {
      const all: NasIndex[] = this.indexes
        .filter((item: NasIndex): boolean => item.connectionKey !== next.connectionKey).concat([next])
        .filter((item: NasIndex): boolean => item.roots.length > 0 || item.offline.length > 0);
      try {
        await writeTextAtomic(this.indexPath(), encodeIndexes(all));
      } catch (e) {
        throw new AppError(ErrorKind.STORAGE, '索引保存失败，请检查手机存储空间');
      }
      this.indexes = all;
      this.publish();
    });
  }

  private publish(): void {
    this.views = this.indexes.map((index: NasIndex): IndexView => {
      const conn: NasConnection | null = this.connection(index.connectionKey);
      return {
        index: index,
        videos: conn === null ? [] : index.videos.map((entry: NasEntry): VideoItem => entryVideo(conn, entry))
      };
    });
  }

  private view(connectionKey: string): IndexView | null {
    return this.views.find((item: IndexView): boolean => item.index.connectionKey === connectionKey) ?? null;
  }

  private findOffline(key: string): OfflineCopy | null {
    for (const view of this.views) {
      const copy: OfflineCopy | undefined = view.index.offline.find((item: OfflineCopy): boolean => item.key === key);
      if (copy !== undefined) {
        return copy;
      }
    }
    return null;
  }

  private updateConnections(): void {
    const next: NasConnection[] = nasHub.connections();
    if (JSON.stringify(next) === JSON.stringify(this.connections)) {
      return;
    }
    this.connections = next;
    const pinned: Map<string, string[]> = new Map<string, string[]>();
    for (const conn of next) {
      pinned.set(conn.key, textList(this.store.json(`pins:${conn.key}`)).filter((path: string): boolean =>
        validNasPath(path)));
    }
    this.pinned = pinned;
    this.noThumb.clear();
    this.publish();
    this.retryArchive();
  }

  private requireConnection(key: string): NasConnection {
    const conn: NasConnection | null = this.connection(key);
    if (conn === null) {
      throw new AppError(ErrorKind.MISSING, '这个 NAS 连接已停用或还没有连上，请在「我的 NAS」里检查');
    }
    return conn;
  }

  private indexPath(): string {
    return `${dataDir('state')}/nas-library.json`;
  }
}

function offlineKey(video: VideoItem): string {
  const key: string = video.origin === VideoOrigin.NAS_FILE ? video.id.substring(4) : '';
  return new RegExp('^[0-9a-f]{32}$').test(key) ? key : '';
}

function offlineFile(key: string): string {
  return `${dataDir('nas-offline')}/${key}`;
}

/** 文件被系统或用户清理后，清单里的记录不再有效 */
function offlineValid(copy: OfflineCopy): boolean {
  const size: number = fileSize(offlineFile(copy.key));
  return size > 0 && (copy.entry.size < 0 || copy.entry.size === size);
}

/** 保存到手机后与在线视频共用一条下载记录 */
function onlineCopy(video: VideoItem): VideoItem {
  const copy: VideoItem = copyVideo(video);
  copy.relayUrl = '';
  return copy;
}

async function fetchRange(location: NasLocation, from: number, to: number): Promise<ArrayBuffer> {
  const options: HttpOptions = httpOptions((url: string): boolean => url === location.url);
  options.direct = Object.keys(location.headers).length > 0 || location.url.startsWith('http://');
  options.maxBytes = to - from + 1;
  options.totalMs = 30000;
  for (const name of Object.keys(location.headers)) {
    options.headers[name] = location.headers[name];
  }
  options.headers['Range'] = `bytes=${from}-${to}`;
  const reply: HttpReply = await httpFetch(location.url, options);
  // 不支持 Range 的服务器会返回整个文件，超过上限时已经中断。
  if (reply.status !== 206 && !(reply.status === 200 && from === 0)) {
    throw new AppError(ErrorKind.UNSUPPORTED, '服务器不支持分段读取');
  }
  return reply.body;
}

export const nasFiles: NasFiles = new NasFiles();
