/**
 * 应用沙箱内的文件操作。
 */
import { fileIo, fileUri, statfs } from '@kit.CoreFileKit';
import { appContext } from '../common/AppContext';
import { AppError, ErrorKind } from '../common/AppError';

/** 沙箱子目录，不存在时创建。cache 下的内容可能被系统清理 */
export function dataDir(name: string): string {
  return ensureDir(`${appContext().filesDir}/${name}`);
}

export function cacheDir(name: string): string {
  return ensureDir(`${appContext().cacheDir}/${name}`);
}

/** 创建失败时照常返回路径，由随后的读写给出准确的错误 */
function ensureDir(path: string): string {
  try {
    if (!fileIo.accessSync(path)) {
      fileIo.mkdirSync(path, true);
    }
  } catch (e) {
    console.error('ArkXtok 无法创建目录');
  }
  return path;
}

/** 普通文件的大小；不存在或不是文件返回 -1 */
export function fileSize(path: string): number {
  if (path.length === 0) {
    return -1;
  }
  try {
    const stat: fileIo.Stat = fileIo.statSync(path);
    return stat.isFile() ? stat.size : -1;
  } catch (e) {
    return -1;
  }
}

/** 已不存在也算成功 */
export async function removeFile(path: string): Promise<boolean> {
  try {
    await fileIo.unlink(path);
    return true;
  } catch (e) {
    return fileSize(path) < 0;
  }
}

export function toFileUri(path: string): string {
  return fileUri.getUriFromPath(path);
}

/** 先写临时文件并落盘，再改名替换；中途失败不会破坏原文件 */
export async function writeTextAtomic(path: string, text: string): Promise<void> {
  const temp: string = `${path}.tmp`;
  const file: fileIo.File = await fileIo.open(temp,
    fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    await fileIo.write(file.fd, text);
    await fileIo.fsync(file.fd);
  } finally {
    fileIo.closeSync(file);
  }
  await fileIo.rename(temp, path);
}

/** 文件不存在返回 null；存在但读不出来会抛错，避免把损坏当成空数据覆盖掉 */
export async function readTextOrNull(path: string): Promise<string | null> {
  return fileSize(path) < 0 ? null : fileIo.readText(path);
}

/** 目录下普通文件的完整路径，不含子目录 */
export async function listFiles(dir: string): Promise<string[]> {
  const names: string[] = await fileIo.listFile(dir);
  return names.map((name: string): string => `${dir}/${name}`)
    .filter((path: string): boolean => fileSize(path) >= 0);
}

export async function directorySize(dir: string): Promise<number> {
  let total: number = 0;
  for (const path of await listFiles(dir)) {
    total += fileSize(path);
  }
  return total;
}

/** 剩余空间不足时抛错。needed 小于 0 表示大小未知，只要求保留基本余量 */
export async function requireSpace(needed: number): Promise<void> {
  const free: number = await statfs.getFreeSize(appContext().filesDir);
  if (free < Math.max(0, needed) + 64 * 1024 * 1024) {
    throw new AppError(ErrorKind.STORAGE, '手机剩余空间不足');
  }
}

export async function freeSpace(): Promise<number> {
  return statfs.getFreeSize(appContext().filesDir);
}

/** 复制系统选择器返回的文件到沙箱 */
export async function copyUriTo(uri: string, path: string): Promise<void> {
  const source: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
  try {
    await fileIo.copyFile(source.fd, path);
  } finally {
    fileIo.closeSync(source);
  }
}
