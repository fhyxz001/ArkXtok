/**
 * 数据备份与恢复，文件与 Xtok 互通。明文 JSON，不包含密码、NAS 连接、代理与下载任务。
 */
import { fileIo, picker } from '@kit.CoreFileKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';
import { cacheDir, copyUriTo, fileSize, readTextOrNull, removeFile, writeTextAtomic } from '../data/Files';
import { BackupData, decodeBackup, encodeBackup } from '../model/BackupCodec';
import { Album, TimeMark } from '../model/Library';
import { LibraryState, MarkEntry } from '../model/LibraryState';
import { NasConnection } from '../model/Nas';
import { library } from './Library';
import { likes } from './Likes';
import { nasHub } from './NasHub';
import { readPlayerPrefs, settings } from './Settings';
import { watchHistory } from './WatchHistory';

/** 与 Xtok 的上限一致，超过时它也无法导入 */
const MAX_BYTES: number = 16 * 1024 * 1024;

/** 恢复前给用户确认的内容 */
export interface BackupSummary {
  albums: number;
  likes: number;
  marks: number;
  recents: number;
  /** 因找不到对应 NAS 连接或本地文件而不会恢复的条数 */
  skipped: number;
}

export class Backup {
  private picked: BackupData | null = null;

  /** 打开系统保存对话框；用户取消返回 false */
  async exportToFile(): Promise<boolean> {
    if (!library.loaded || !likes.loaded) {
      throw new AppError(ErrorKind.STORAGE, '数据还没有读取完成，请稍后再试');
    }
    const state: LibraryState = library.snapshot();
    const shared: LibraryState = {
      albums: state.albums, searches: settings.incognito ? [] : state.searches, marks: state.marks
    };
    const keepHistory: boolean = settings.keepHistory && !settings.incognito;
    const text: string = encodeBackup(shared, likes.records, keepHistory ? watchHistory.records : [],
      settings.player, settings.wifiOnly, settings.theme);
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = [`xtok-backup-${dateText(new Date())}.json`];
    const uris: string[] = await new picker.DocumentViewPicker(appContext()).save(options);
    if (uris.length === 0) {
      return false;
    }
    const temp: string = `${cacheDir('transfer')}/backup.json`;
    try {
      await writeTextAtomic(temp, text);
      if (fileSize(temp) > MAX_BYTES) {
        throw new AppError(ErrorKind.STORAGE, '数据超过 16 MB，无法导出');
      }
      const target: fileIo.File = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.copyFile(temp, target.fd);
        await fileIo.fsync(target.fd);
      } finally {
        fileIo.closeSync(target);
      }
      return true;
    } catch (e) {
      throw e instanceof AppError ? e : new AppError(ErrorKind.STORAGE, '备份没有保存成功，请换个位置再试');
    } finally {
      await removeFile(temp);
    }
  }

  /** 选择并校验备份文件；用户取消返回 null，内容无效抛 AppError */
  async pick(): Promise<BackupSummary | null> {
    this.picked = null;
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.json'];
    const uris: string[] = await new picker.DocumentViewPicker(appContext()).select(options);
    if (uris.length === 0) {
      return null;
    }
    const temp: string = `${cacheDir('transfer')}/restore.json`;
    let data: BackupData | null = null;
    try {
      await copyUriTo(uris[0], temp);
      if (fileSize(temp) > MAX_BYTES) {
        throw new AppError(ErrorKind.FORMAT, '文件过大，不是有效的备份');
      }
      const connections: string[] = nasHub.connections().map((item: NasConnection): string => item.key);
      data = decodeBackup(await readTextOrNull(temp) ?? '', connections, Date.now());
    } catch (e) {
      throw e instanceof AppError ? e : new AppError(ErrorKind.STORAGE, '无法读取所选文件');
    } finally {
      await removeFile(temp);
    }
    if (data === null) {
      throw new AppError(ErrorKind.FORMAT, '这不是 Xtok 或 ArkXtok 的备份文件');
    }
    this.picked = data;
    return {
      albums: data.library.albums.filter((album: Album): boolean => album.videos.length > 0).length,
      likes: data.likes.length,
      marks: data.library.marks.reduce((sum: number, entry: MarkEntry): number =>
        sum + entry.marks.filter((mark: TimeMark): boolean => mark.positionMs >= 0).length, 0),
      recents: data.recents.length,
      skipped: data.skipped
    };
  }

  /** 合并最近一次 pick() 的内容：保留本机已有记录，主题与播放设置按备份恢复 */
  async apply(): Promise<void> {
    const data: BackupData | null = this.picked;
    if (data === null) {
      throw new AppError(ErrorKind.MISSING, '请先选择备份文件');
    }
    await library.merge(data.library);
    await likes.merge(data.likes);
    await watchHistory.merge(data.recents);
    settings.updatePlayer(readPlayerPrefs(data.player));
    settings.setWifiOnly(data.wifiOnly);
    settings.setTheme(data.theme);
    this.picked = null;
  }
}

function dateText(date: Date): string {
  const two: (value: number) => string = (value: number): string => value < 10 ? `0${value}` : `${value}`;
  return `${date.getFullYear()}${two(date.getMonth() + 1)}${two(date.getDate())}`;
}

export const backup: Backup = new Backup();
