/**
 * 手机本地视频：本应用下载的文件，以及用户从图库或文件管理器导入的视频。
 * 系统不允许普通应用直接扫描整个图库，所以用系统选择器导入。
 */
import { fileIo, hash, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind, errorText } from '../common/AppError';
import { CancelToken } from '../common/Async';
import { md5Hex } from '../common/Hash';
import {
  cacheDir, copyUriTo, dataDir, fileSize, freeSpace, listFiles, removeFile, toFileUri
} from '../data/Files';
import { captureFrame, captureThumbnail, readVideoInfo, VideoInfo } from '../data/Frames';
import { PrefStore } from '../data/Prefs';
import { DuplicateScan, LocalFilter, LocalSort, LocalVideo } from '../model/Local';
import { baseName, isVideoName } from '../model/NasListing';
import { selectLocal, sortLocal, uniqueName } from '../model/LocalRules';
import { copyVideo, newVideo, RecordStatus, VideoItem, VideoOrigin, VideoRecord } from '../model/Video';
import { likes } from './Likes';
import { records } from './Records';
import { watchHistory } from './WatchHistory';
import { asObject, JsonObject, readCount } from '../common/Json';

const MAX_IMPORT: number = 50;

@ObservedV2
export class LocalVideos {
  @Trace items: LocalVideo[] = [];
  @Trace loading: boolean = false;
  @Trace loaded: boolean = false;
  @Trace error: string = '';
  @Trace sort: LocalSort = LocalSort.TIME_DESC;
  /** 导入、删除或查重的进度文案；空字符串表示空闲 */
  @Trace busy: string = '';
  private scanning: Promise<void> | null = null;
  private again: boolean = false;
  private task: CancelToken = new CancelToken();
  /** 路径 → 时长（秒），避免每次扫描都解析文件 */
  private readonly durations: PrefStore = new PrefStore('arkxtok_local');
  private readonly noThumb: Set<string> = new Set<string>();
  /** 重新截取或选择封面后换一个地址，界面才会刷新 */
  private coverVersion: number = 0;

  /** 重新扫描应用目录。失败写进 error，不抛错 */
  scan(): Promise<void> {
    if (this.scanning !== null) {
      // 扫描期间文件又有变化，结束后再扫一次。
      this.again = true;
      return this.scanning;
    }
    const task: Promise<void> = this.scanAll();
    this.scanning = task;
    return task;
  }

  setSort(sort: LocalSort): void {
    this.sort = sort;
    this.durations.put('sort', sort);
    this.durations.save();
  }

  /** 搜索、筛选并排序后的列表，可在 build() 中直接调用 */
  visible(filter: LocalFilter, query: string): LocalVideo[] {
    const kept: LocalVideo[] = selectLocal(this.items, filter, query, Date.now(),
      (video: VideoItem): boolean => watchHistory.isUnfinished(video), (video: VideoItem): boolean => likes.isLiked(video));
    return sortLocal(kept, this.sort, (video: VideoItem): number => {
      const record = watchHistory.find(video);
      return record === null ? 0 : record.watchedAt;
    });
  }

  /** 打开系统图库选择器，把选中的视频复制进应用。返回导入数量 */
  async importFromGallery(): Promise<number> {
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE;
    options.maxSelectNumber = MAX_IMPORT;
    const result: photoAccessHelper.PhotoSelectResult = await new photoAccessHelper.PhotoViewPicker().select(options);
    return this.importAll(result.photoUris);
  }

  async importFromFiles(): Promise<number> {
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = MAX_IMPORT;
    options.fileSuffixFilters = ['.mp4,.mkv,.mov,.m4v,.webm,.avi,.ts,.flv,.mpg,.mpeg,.3gp'];
    return this.importAll(await new picker.DocumentViewPicker(appContext()).select(options));
  }

  /** 供下载、NAS 保存使用：把沙箱里的临时文件移到视频目录，返回最终路径。不会覆盖同名文件 */
  async adopt(temp: string, fileName: string): Promise<string> {
    const dir: string = this.folder();
    const name: string = uniqueName(fileName, (candidate: string): boolean => fileIo.accessSync(`${dir}/${candidate}`));
    const path: string = `${dir}/${name}`;
    try {
      await fileIo.rename(temp, path);
      return path;
    } catch (e) {
      // 缓存与文件目录不在同一个分区时不能直接改名。
    }
    try {
      await fileIo.copyFile(temp, `${path}.part`);
      await fileIo.rename(`${path}.part`, path);
      await removeFile(temp);
      return path;
    } catch (e) {
      await removeFile(`${path}.part`);
      throw new AppError(ErrorKind.STORAGE, '无法保存到手机，请检查存储空间');
    }
  }

  /** 删除文件并记录为「已删除」。返回删除成功的数量 */
  async remove(videos: LocalVideo[]): Promise<number> {
    let count: number = 0;
    const removed: string[] = [];
    for (const item of videos) {
      if (!item.path.startsWith(`${this.folder()}/`) || !await removeFile(item.path)) {
        continue;
      }
      count++;
      removed.push(item.path);
      await removeFile(this.coverPath(item.path));
      await removeFile(this.thumbPath(item.path));
      this.durations.remove(baseName(item.path));
      const record: VideoRecord | undefined =
        records.downloaded.find((entry: VideoRecord): boolean => entry.filePath === item.path);
      if (record !== undefined) {
        await records.mark(record.video, RecordStatus.DELETED, '');
      }
    }
    this.durations.save();
    this.items = this.items.filter((item: LocalVideo): boolean => !removed.includes(item.path));
    return count;
  }

  /** 生成并缓存封面，返回可给 Image 的地址；失败返回空字符串 */
  async thumbnail(video: VideoItem): Promise<string> {
    const path: string = video.src;
    const custom: string = this.coverPath(path);
    if (fileSize(custom) > 0) {
      return this.coverUri(custom);
    }
    const target: string = this.thumbPath(path);
    if (fileSize(target) > 0) {
      return toFileUri(target);
    }
    if (this.noThumb.has(path) || fileSize(path) <= 0) {
      return '';
    }
    if (await captureThumbnail(path, target)) {
      return toFileUri(target);
    }
    this.noThumb.add(path);
    return '';
  }

  /** 把视频某一帧设为封面 */
  async captureCover(video: VideoItem, positionMs: number): Promise<void> {
    const path: string = this.pathOf(video);
    if (path.length === 0) {
      throw new AppError(ErrorKind.MISSING, '只有手机里的视频可以更换封面');
    }
    if (!await captureFrame(path, this.coverPath(path), Math.max(0, positionMs), 1280)) {
      throw new AppError(ErrorKind.FORMAT, '这一帧无法截取，请换个位置再试');
    }
    this.refreshCover(path);
  }

  /** 打开图库选一张图作为封面；用户取消返回 false */
  async pickCover(video: VideoItem): Promise<boolean> {
    const path: string = this.pathOf(video);
    if (path.length === 0) {
      throw new AppError(ErrorKind.MISSING, '只有手机里的视频可以更换封面');
    }
    const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    options.maxSelectNumber = 1;
    const result: photoAccessHelper.PhotoSelectResult = await new photoAccessHelper.PhotoViewPicker().select(options);
    if (result.photoUris.length === 0) {
      return false;
    }
    const temp: string = `${this.coverPath(path)}.part`;
    try {
      await copyUriTo(result.photoUris[0], temp);
      await fileIo.rename(temp, this.coverPath(path));
    } catch (e) {
      await removeFile(temp);
      throw new AppError(ErrorKind.STORAGE, '无法读取所选图片');
    }
    this.refreshCover(path);
    return true;
  }

  /** 按文件内容查找重复；先比大小，再算 SHA-256 */
  async findDuplicates(): Promise<DuplicateScan> {
    const token: CancelToken = this.begin('正在比对');
    try {
      const sizes: Map<number, LocalVideo[]> = new Map<number, LocalVideo[]>();
      for (const item of this.items) {
        sizes.set(item.sizeBytes, (sizes.get(item.sizeBytes) ?? []).concat([item]));
      }
      const suspects: LocalVideo[] = [];
      sizes.forEach((group: LocalVideo[]): void => {
        if (group.length > 1) {
          group.forEach((item: LocalVideo): void => {
            suspects.push(item);
          });
        }
      });
      const byHash: Map<string, LocalVideo[]> = new Map<string, LocalVideo[]>();
      let skipped: number = 0;
      for (let i = 0; i < suspects.length; i++) {
        token.check();
        this.busy = `正在比对 ${i + 1} / ${suspects.length}`;
        try {
          const digest: string = await hash.hash(suspects[i].path, 'sha256');
          byHash.set(digest, (byHash.get(digest) ?? []).concat([suspects[i]]));
        } catch (e) {
          skipped++;
        }
      }
      token.check();
      return {
        groups: Array.from(byHash.values()).filter((group: LocalVideo[]): boolean => group.length > 1),
        skipped: skipped
      };
    } finally {
      this.busy = '';
    }
  }

  /** 中止导入或查重 */
  cancelBusy(): void {
    this.task.cancel();
  }

  /** 供 records 与播放使用：这条视频在手机里的文件路径；没有则为空字符串 */
  pathOf(video: VideoItem): string {
    const path: string = video.origin === VideoOrigin.LOCAL ? video.src : records.downloadedPath(video);
    return fileSize(path) > 0 ? path : '';
  }

  // ── 内部实现 ──

  private async scanAll(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      if (!this.loaded) {
        const saved: string = this.durations.text('sort', '');
        this.sort = [LocalSort.TIME_DESC, LocalSort.TIME_ASC, LocalSort.NAME_ASC, LocalSort.NAME_DESC,
          LocalSort.SIZE_DESC, LocalSort.SIZE_ASC, LocalSort.LONGEST, LocalSort.SHORTEST, LocalSort.LAST_PLAYED]
          .find((item: LocalSort): boolean => item === saved) ?? LocalSort.TIME_DESC;
      }
      do {
        this.again = false;
        this.items = await this.read();
        this.loaded = true;
      } while (this.again);
    } catch (e) {
      this.error = errorText(e as Object, '无法读取本地视频，请重试');
    } finally {
      this.loading = false;
      this.scanning = null;
    }
    this.fillDurations();
  }

  private async read(): Promise<LocalVideo[]> {
    const byPath: Map<string, VideoRecord> = new Map<string, VideoRecord>();
    for (const record of records.downloaded) {
      byPath.set(record.filePath, record);
    }
    const out: LocalVideo[] = [];
    for (const path of await listFiles(this.folder())) {
      const name: string = baseName(path);
      if (!isVideoName(name) || name.startsWith('.')) {
        continue;
      }
      try {
        const stat: fileIo.Stat = fileIo.statSync(path);
        const record: VideoRecord | undefined = byPath.get(path);
        const video: VideoItem = localItem(path, name, record === undefined ? null : record.video);
        video.sizeBytes = stat.size;
        const seconds: number = this.durations.number(name, 0);
        video.durationSec = seconds > 0 ? seconds : video.durationSec;
        out.push({ video: video, fileName: name, path: path, sizeBytes: stat.size, modifiedMs: stat.mtime * 1000 });
      } catch (e) {
        // 扫描期间被删除的文件。
      }
    }
    return out;
  }

  /** 时长要解析文件才知道，逐个补全，不挡住列表显示 */
  private async fillDurations(): Promise<void> {
    let found: Map<string, number> = new Map<string, number>();
    for (const item of this.items.slice()) {
      if (item.video.durationSec > 0 || this.durations.number(item.fileName, 0) !== 0) {
        continue;
      }
      const info: VideoInfo | null = await readVideoInfo(item.path);
      const seconds: number = info === null ? 0 : Math.round(info.durationMs / 1000);
      this.durations.put(item.fileName, seconds > 0 ? seconds : -1);
      if (seconds > 0) {
        found.set(item.path, seconds);
      }
      // 文件很多时分批刷新，避免列表反复重算。
      if (found.size >= 12) {
        this.showDurations(found);
        found = new Map<string, number>();
      }
    }
    if (found.size > 0) {
      this.showDurations(found);
    }
  }

  private showDurations(found: Map<string, number>): void {
    this.items = this.items.map((entry: LocalVideo): LocalVideo => {
      const seconds: number | undefined = found.get(entry.path);
      if (seconds === undefined) {
        return entry;
      }
      const video: VideoItem = copyVideo(entry.video);
      video.durationSec = seconds;
      return replaced(entry, video);
    });
    this.durations.save();
  }

  private async importAll(uris: string[]): Promise<number> {
    if (uris.length === 0) {
      return 0;
    }
    const token: CancelToken = this.begin('正在导入');
    let count: number = 0;
    let failure: string = '';
    try {
      for (let i = 0; i < uris.length && !token.canceled; i++) {
        this.busy = `正在导入 ${i + 1} / ${uris.length}`;
        const temp: string = `${cacheDir('transfer')}/import-${Date.now()}-${i}.part`;
        try {
          await this.importOne(uris[i], temp);
          count++;
        } catch (e) {
          failure = errorText(e as Object, '无法读取所选视频');
        } finally {
          await removeFile(temp);
        }
      }
    } finally {
      this.busy = '';
    }
    await this.scan();
    if (count === 0 && failure.length > 0) {
      throw new AppError(ErrorKind.STORAGE, failure);
    }
    return count;
  }

  private async importOne(uri: string, temp: string): Promise<void> {
    const source: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    let name: string = '';
    try {
      const size: number = fileIo.statSync(source.fd).size;
      if (size + 64 * 1024 * 1024 > await freeSpace()) {
        throw new AppError(ErrorKind.STORAGE, '手机剩余空间不足');
      }
      name = source.name;
      await fileIo.copyFile(source.fd, temp);
    } finally {
      fileIo.closeSync(source);
    }
    await this.adopt(temp, isVideoName(name) ? name : `${name.length > 0 ? name : 'video'}.mp4`);
  }

  private begin(label: string): CancelToken {
    if (this.busy.length > 0) {
      throw new AppError(ErrorKind.OTHER, '请等当前任务完成，或先停止它');
    }
    this.task = new CancelToken();
    this.busy = label;
    return this.task;
  }

  private refreshCover(path: string): void {
    this.coverVersion++;
    this.items = this.items.map((item: LocalVideo): LocalVideo => {
      if (item.path !== path) {
        return item;
      }
      const video: VideoItem = copyVideo(item.video);
      video.poster = this.coverUri(this.coverPath(path));
      return replaced(item, video);
    });
  }

  private coverUri(path: string): string {
    return this.coverVersion === 0 ? toFileUri(path) : `${toFileUri(path)}?v=${this.coverVersion}`;
  }

  /** 自选封面不放缓存目录，清理缓存后仍然保留 */
  private coverPath(path: string): string {
    return `${dataDir('covers')}/${md5Hex(baseName(path))}.jpg`;
  }

  private thumbPath(path: string): string {
    return `${cacheDir('thumbs')}/local-${md5Hex(baseName(path))}.jpg`;
  }

  private folder(): string {
    return dataDir('videos');
  }
}

/** 下载得到的文件沿用在线视频的信息，喜欢与历史才能共用 */
function localItem(path: string, name: string, source: VideoItem | null): VideoItem {
  if (source === null) {
    const video: VideoItem = newVideo(`file-${md5Hex(name)}`, path, VideoOrigin.LOCAL);
    video.title = name.substring(0, name.lastIndexOf('.'));
    return video;
  }
  const video: VideoItem = copyVideo(source);
  video.src = path;
  video.origin = VideoOrigin.LOCAL;
  video.hasDownloadRecord = true;
  video.poster = '';
  video.relayUrl = '';
  return video;
}

function replaced(item: LocalVideo, video: VideoItem): LocalVideo {
  return {
    video: video, fileName: item.fileName, path: item.path, sizeBytes: item.sizeBytes, modifiedMs: item.modifiedMs
  };
}

export const localVideos: LocalVideos = new LocalVideos();
