/**
 * NAS 文件夹索引与离线副本的清单，规则与 Xtok 的 NasIndex.kt 一致。
 * 纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, parseObject, readCount, readText, textList } from '../common/Json';
import { NasEntry, NasEntryType } from './Nas';
import { baseName, isUnder, isVideoName, parentPath, validNasPath } from './NasListing';

const MAX_FOLDERS: number = 50000;

export interface OfflineCopy {
  /** entryKey()，同时是离线文件名 */
  key: string;
  entry: NasEntry;
}

/** 一个连接的索引 */
export interface NasIndex {
  connectionKey: string;
  roots: string[];
  /** 新的在前 */
  videos: NasEntry[];
  offline: OfflineCopy[];
}

export function emptyIndex(connectionKey: string): NasIndex {
  return { connectionKey: connectionKey, roots: [], videos: [], offline: [] };
}

/** 只发布完整的扫描结果：中途断网不能当成空文件夹 */
export async function scanFolders(roots: string[], list: (path: string) => Promise<NasEntry[]>,
  onProgress: (folders: number, videos: number) => void): Promise<NasEntry[]> {
  const pending: string[] = roots.slice();
  const visited: Set<string> = new Set<string>();
  const videos: Map<string, NasEntry> = new Map<string, NasEntry>();
  let next: number = 0;
  while (next < pending.length) {
    const folder: string = pending[next++];
    if (visited.has(folder)) {
      continue;
    }
    visited.add(folder);
    if (visited.size > MAX_FOLDERS) {
      throw new Error('文件夹过多');
    }
    for (const entry of await list(folder)) {
      if (entry.path.length === 0 || !validNasPath(entry.path) || parentPath(entry.path) !== folder) {
        continue;
      }
      if (entry.type === NasEntryType.FOLDER) {
        pending.push(entry.path);
      } else if (entry.type === NasEntryType.VIDEO) {
        videos.set(entry.path, entry);
      }
    }
    onProgress(visited.size, videos.size);
  }
  return Array.from(videos.values()).sort((a: NasEntry, b: NasEntry): number => b.modifiedMs - a.modifiedMs);
}

/** 新目录包含旧目录时，旧目录不再单独保留 */
export function addRoot(roots: string[], path: string): string[] {
  if (roots.some((root: string): boolean => isUnder(path, root))) {
    return roots;
  }
  return roots.filter((root: string): boolean => !isUnder(root, path)).concat([path]);
}

/** 用一个目录的最新扫描结果替换它原来的内容 */
export function mergeScan(index: NasIndex, path: string, scanned: NasEntry[]): NasIndex {
  const kept: NasEntry[] = index.videos.filter((entry: NasEntry): boolean => !isUnder(entry.path, path));
  return {
    connectionKey: index.connectionKey,
    roots: addRoot(index.roots, path),
    videos: kept.concat(scanned).sort((a: NasEntry, b: NasEntry): number => b.modifiedMs - a.modifiedMs),
    offline: index.offline
  };
}

export function removeRoot(index: NasIndex, root: string): NasIndex {
  const roots: string[] = index.roots.filter((item: string): boolean => item !== root);
  return {
    connectionKey: index.connectionKey,
    roots: roots,
    videos: index.videos.filter((entry: NasEntry): boolean =>
      roots.some((item: string): boolean => isUnder(entry.path, item))),
    offline: index.offline
  };
}

export function withOffline(index: NasIndex, offline: OfflineCopy[]): NasIndex {
  return { connectionKey: index.connectionKey, roots: index.roots, videos: index.videos, offline: offline };
}

// ── 存储格式 ──

export function encodeIndexes(all: NasIndex[]): string {
  const root: Record<string, Object> = { 'version': 1, 'connections': all };
  return JSON.stringify(root);
}

/** 内容损坏返回 null */
export function decodeIndexes(text: string): NasIndex[] | null {
  const root: JsonObject | null = parseObject(text);
  if (root === null || !Array.isArray(root['connections'])) {
    return null;
  }
  const out: NasIndex[] = [];
  for (const item of objectList(root['connections'])) {
    const key: string = readText(item, 'connectionKey', 80);
    if (key.length === 0) {
      continue;
    }
    const offline: OfflineCopy[] = [];
    for (const copy of objectList(item['offline'])) {
      const entry: NasEntry | null = readEntry(asObject(copy['entry']));
      const name: string = readText(copy, 'key', 80);
      // 离线文件名会拼进路径，只接受自己生成的格式。
      if (entry !== null && new RegExp('^[0-9a-f]{32}$').test(name)) {
        offline.push({ key: name, entry: entry });
      }
    }
    const videos: NasEntry[] = [];
    for (const source of objectList(item['videos'])) {
      const entry: NasEntry | null = readEntry(source);
      if (entry !== null) {
        videos.push(entry);
      }
    }
    out.push({
      connectionKey: key,
      roots: textList(item['roots']).filter((path: string): boolean => validNasPath(path)),
      videos: videos,
      offline: offline
    });
  }
  return out;
}

function readEntry(source: JsonObject | null): NasEntry | null {
  const path: string = source === null ? '' : readText(source, 'path');
  if (source === null || path.length === 0 || !validNasPath(path) || !isVideoName(path)) {
    return null;
  }
  const name: string = readText(source, 'name', 1000);
  return {
    path: path,
    name: name.length > 0 ? name : baseName(path),
    type: NasEntryType.VIDEO,
    size: readCount(source, 'size', -1),
    modifiedMs: readCount(source, 'modifiedMs', 0),
    // 签名会过期，播放时重新获取。
    sign: ''
  };
}
