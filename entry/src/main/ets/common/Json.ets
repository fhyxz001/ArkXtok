/**
 * 读取不可信 JSON 的小工具：类型不对一律当作没有值，不抛错。
 * 纯逻辑，不依赖系统 Kit。
 */
export type JsonObject = Record<string, Object>;

/** 解析失败、或不是对象时返回 null */
export function parseObject(text: string): JsonObject | null {
  try {
    return asObject(JSON.parse(text) as Object | null);
  } catch (e) {
    return null;
  }
}

export function asObject(value: Object | undefined | null): JsonObject | null {
  return value !== undefined && value !== null && typeof value === 'object' && !Array.isArray(value) ?
    value as JsonObject : null;
}

/** 数组里的对象元素，其余丢弃 */
export function objectList(value: Object | undefined | null): JsonObject[] {
  if (!Array.isArray(value)) {
    return [];
  }
  const out: JsonObject[] = [];
  for (const entry of value as Object[]) {
    const item: JsonObject | null = asObject(entry);
    if (item !== null) {
      out.push(item);
    }
  }
  return out;
}

export function textList(value: Object | undefined | null): string[] {
  return Array.isArray(value) ? (value as Object[])
    .filter((entry: Object): boolean => typeof entry === 'string')
    .map((entry: Object): string => entry as string) : [];
}

/** 数字也会转成文本；超长截断 */
export function readText(source: JsonObject, key: string, max: number = 4096): string {
  const value: Object | undefined | null = source[key];
  if (typeof value === 'string') {
    return value.substring(0, max);
  }
  return typeof value === 'number' && Number.isFinite(value) ? `${value}` : '';
}

export function readNumber(source: JsonObject, key: string, fallback: number): number {
  const value: Object | undefined | null = source[key];
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

/** 非负数，否则返回 fallback */
export function readCount(source: JsonObject, key: string, fallback: number): number {
  const value: number = readNumber(source, key, -1);
  return value >= 0 ? value : fallback;
}

export function readFlag(source: JsonObject, key: string, fallback: boolean): boolean {
  const value: Object | undefined | null = source[key];
  return typeof value === 'boolean' ? value : fallback;
}

/** 枚举值必须在 allowed 里 */
export function readChoice<T>(source: JsonObject, key: string, allowed: T[], fallback: T): T {
  const value: string = readText(source, key, 60);
  for (const item of allowed) {
    if (`${item}` === value) {
      return item;
    }
  }
  return fallback;
}