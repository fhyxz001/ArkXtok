/**
 * 视频预取、封面与缩略图缓存。不包含下载和离线副本。
 */
import { fileIo } from '@kit.CoreFileKit';
import { md5Hex } from '../common/Hash';
import { cacheDir, directorySize, fileSize, freeSpace, listFiles, removeFile } from '../data/Files';
import { VideoItem, videoKey } from '../model/Video';

const MB: number = 1024 * 1024;
/** 可以随时删除的目录 */
const FOLDERS: string[] = ['video', 'thumbs', 'images', 'posters'];

@ObservedV2
export class MediaCache {
  /** 字节；-1 表示还没有计算 */
  @Trace size: number = -1;
  @Trace clearing: boolean = false;
  /** 正在播放的缓存文件，清理时跳过 */
  private readonly inUse: Map<string, number> = new Map<string, number>();

  /** 启动时清理上次中断留下的半个文件，并压回上限 */
  async cleanup(): Promise<void> {
    for (const folder of FOLDERS) {
      for (const path of await listFiles(cacheDir(folder))) {
        if (path.endsWith('.part') || path.endsWith('.tmp')) {
          await removeFile(path);
        }
      }
    }
    await this.trimVideos();
  }

  async measure(): Promise<void> {
    let total: number = 0;
    for (const folder of FOLDERS) {
      try {
        total += await directorySize(cacheDir(folder));
      } catch (e) {
        // 目录读取失败时按空处理。
      }
    }
    this.size = total;
  }

  async clear(): Promise<void> {
    if (this.clearing) {
      return;
    }
    this.clearing = true;
    try {
      for (const folder of FOLDERS) {
        for (const path of await listFiles(cacheDir(folder))) {
          if (!this.inUse.has(path)) {
            await removeFile(path);
          }
        }
      }
      await this.measure();
    } finally {
      this.clearing = false;
    }
  }

  /** 预取文件应保存的位置 */
  target(video: VideoItem): string {
    return `${cacheDir('video')}/${md5Hex(videoKey(video))}`;
  }

  /** 已完整预取的文件；没有则为空字符串 */
  find(video: VideoItem): string {
    const path: string = this.target(video);
    return fileSize(path) > 0 ? path : '';
  }

  /** 播放期间保留文件 */
  hold(path: string): void {
    this.inUse.set(path, (this.inUse.get(path) ?? 0) + 1);
  }

  unhold(path: string): void {
    const count: number = (this.inUse.get(path) ?? 1) - 1;
    if (count > 0) {
      this.inUse.set(path, count);
    } else {
      this.inUse.delete(path);
    }
  }

  /** 视频缓存上限：剩余空间的十分之一，64 MB 到 1 GB 之间 */
  async trimVideos(): Promise<void> {
    const limit: number = Math.max(64 * MB, Math.min(1024 * MB, await freeSpace() / 10));
    await this.trim('video', limit);
    await this.trim('thumbs', 200 * MB);
    await this.trim('images', 300 * MB);
    await this.trim('posters', 200 * MB);
  }

  /** 超过上限时先删最早的文件 */
  private async trim(folder: string, limit: number): Promise<void> {
    const paths: string[] = await listFiles(cacheDir(folder));
    const files: CachedFile[] = [];
    let total: number = 0;
    for (const path of paths) {
      try {
        const stat: fileIo.Stat = fileIo.statSync(path);
        files.push({ path: path, size: stat.size, time: stat.mtime });
        total += stat.size;
      } catch (e) {
        // 刚刚被删除的文件。
      }
    }
    files.sort((a: CachedFile, b: CachedFile): number => a.time - b.time);
    for (const file of files) {
      if (total <= limit) {
        return;
      }
      if (!this.inUse.has(file.path) && await removeFile(file.path)) {
        total -= file.size;
      }
    }
  }
}

interface CachedFile {
  path: string;
  size: number;
  time: number;
}

export const mediaCache: MediaCache = new MediaCache();
