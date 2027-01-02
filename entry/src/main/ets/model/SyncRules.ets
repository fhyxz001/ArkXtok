/**
 * 跨设备同步的格式与冲突规则（XTOK_API.md 第 6 节）。纯逻辑，不依赖系统 Kit。
 */
import { asObject, JsonObject, objectList, readCount, readFlag, readText } from '../common/Json';

export const SYNC_KINDS: string[] = ['like', 'progress', 'later', 'author'];

export interface SyncChange {
  kind: string;
  key: string;
  /** Unix 秒 */
  updatedAt: number;
  deleted: boolean;
  data: JsonObject;
}

/** 本机对同一条目的最后一次修改 */
export interface LocalStamp {
  updatedAt: number;
  pushed: boolean;
}

export function stampKey(kind: string, key: string): string {
  return `${kind}:${key}`;
}

/** 未知类型与格式不对的单条直接丢弃 */
export function readChanges(value: Object | undefined): SyncChange[] {
  const out: SyncChange[] = [];
  for (const item of objectList(value)) {
    const kind: string = readText(item, 'kind', 20);
    const key: string = readText(item, 'key', 100);
    const updatedAt: number = Math.floor(readCount(item, 'updated_at', 0));
    const valid: boolean = kind === 'author' ? new RegExp('^[a-z0-9_]{1,30}$').test(key) :
      new RegExp('^[A-Za-z0-9_-]{1,100}$').test(key);
    if (SYNC_KINDS.includes(kind) && valid && updatedAt > 0) {
      out.push({
        kind: kind, key: key, updatedAt: updatedAt, deleted: readFlag(item, 'deleted', false),
        data: asObject(item['data']) ?? {}
      });
    }
  }
  return out;
}

/** 严格更新的才生效，服务端返回自己刚上传的内容时什么也不做 */
export function acceptsChange(change: SyncChange, stamps: Map<string, LocalStamp>): boolean {
  const local: LocalStamp | undefined = stamps.get(stampKey(change.kind, change.key));
  return local === undefined || change.updatedAt > local.updatedAt;
}

export function encodeChange(change: SyncChange, data: Record<string, Object | null>): Object {
  const out: Record<string, Object> = {
    'kind': change.kind,
    'key': change.key,
    'updated_at': change.updatedAt,
    'deleted': change.deleted,
    'data': data
  };
  return out;
}
