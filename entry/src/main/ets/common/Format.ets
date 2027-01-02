/**
 * 展示用的格式化。纯逻辑，不依赖系统 Kit。
 */

function trimZero(value: number): string {
  const text: string = value.toFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

function pad(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

/** 1234 → 1234，12345 → 1.2万；未知（负数）返回空字符串 */
export function formatCount(value: number): string {
  if (!(value >= 0)) {
    return '';
  }
  // 按显示的一位小数判断，避免 99999999 显示成「10000万」。
  if (Number((value / 10000).toFixed(1)) >= 10000) {
    return `${trimZero(value / 100000000)}亿`;
  }
  if (value >= 10000) {
    return `${trimZero(value / 10000)}万`;
  }
  return `${Math.floor(value)}`;
}

/** 65 → 01:05，3661 → 1:01:01；0 或未知返回空字符串 */
export function formatDuration(seconds: number): string {
  if (!(seconds > 0)) {
    return '';
  }
  const total: number = Math.max(1, Math.floor(seconds));
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`;
}

/** 播放进度用，0 显示 00:00 */
export function formatPosition(ms: number): string {
  const text: string = ms >= 1000 ? formatDuration(ms / 1000) : '';
  return text.length > 0 ? text : '00:00';
}

/** 1536 → 2 KB，1048576 → 1.0 MB；未知返回空字符串 */
export function formatSize(bytes: number): string {
  if (!(bytes > 0)) {
    return '';
  }
  const kb: number = bytes / 1024;
  const mb: number = kb / 1024;
  const gb: number = mb / 1024;
  if (gb >= 1) {
    return `${gb.toFixed(2)} GB`;
  }
  if (mb >= 1) {
    return `${mb.toFixed(1)} MB`;
  }
  return kb >= 1 ? `${kb.toFixed(0)} KB` : `${Math.floor(bytes)} B`;
}

export function formatSpeed(bytesPerSec: number): string {
  const text: string = formatSize(bytesPerSec);
  return `${text.length > 0 ? text : '0 B'}/s`;
}

/**
 * 解析接口返回的时间：ISO 8601、「yyyy-MM-dd HH:mm:ss」、「yyyy-MM-dd」或 Unix 秒 / 毫秒。
 * 不带时区的按本地时间。无法识别返回 0。
 */
export function parseTimestampMs(raw: string): number {
  const text: string = raw.trim();
  if (text.length === 0 || text.length > 40) {
    return 0;
  }
  if (new RegExp('^\\d{9,13}$').test(text)) {
    const value: number = Number(text);
    return value > 100000000000 ? value : value * 1000;
  }
  const match: RegExpExecArray | null =
    new RegExp('^(\\d{4})-(\\d{2})-(\\d{2})(?:[T ](\\d{2}):(\\d{2})(?::(\\d{2})(?:\\.\\d{1,9})?)?)?(Z|[+-]\\d{2}:?\\d{2})?$')
      .exec(text);
  if (match === null) {
    return 0;
  }
  const year: number = Number(match[1]);
  const month: number = Number(match[2]);
  const day: number = Number(match[3]);
  const hour: number = match[4] === undefined ? 0 : Number(match[4]);
  const minute: number = match[5] === undefined ? 0 : Number(match[5]);
  const second: number = match[6] === undefined ? 0 : Number(match[6]);
  if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 60) {
    return 0;
  }
  const zone: string = match[7] === undefined ? '' : match[7];
  if (zone.length === 0) {
    return new Date(year, month - 1, day, hour, minute, second).getTime();
  }
  const utc: number = Date.UTC(year, month - 1, day, hour, minute, second);
  if (zone === 'Z') {
    return utc;
  }
  const digits: string = zone.substring(1).split(':').join('');
  const offset: number = Number(digits.substring(0, 2)) * 60 + Number(digits.substring(2, 4));
  return utc - (zone.startsWith('-') ? -offset : offset) * 60000;
}

/** 刚刚 / 5分钟前 / 3小时前 / 2天前 / 2026-12-01 */
export function formatRelativeTime(raw: string, nowMs: number): string {
  return relativeTime(parseTimestampMs(raw), nowMs);
}

/** 同上，参数是 Unix 秒 */
export function formatRelativeSeconds(epochSec: number, nowMs: number): string {
  return relativeTime(epochSec * 1000, nowMs);
}

function relativeTime(ts: number, nowMs: number): string {
  if (!(ts > 0)) {
    return '';
  }
  const diff: number = Math.floor((nowMs - ts) / 1000);
  if (diff < 0) {
    return '';
  }
  if (diff < 60) {
    return '刚刚';
  }
  if (diff < 3600) {
    return `${Math.floor(diff / 60)}分钟前`;
  }
  if (diff < 86400) {
    return `${Math.floor(diff / 3600)}小时前`;
  }
  if (diff < 86400 * 30) {
    return `${Math.floor(diff / 86400)}天前`;
  }
  const date: Date = new Date(ts);
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** 下载按钮上的进度；总大小未知时显示「下载中」 */
export function formatPercentLabel(percent: number, total: number): string {
  return total > 0 ? `${percent}%` : '下载中';
}

/** 逐段比较版本号，1.10.0 比 1.9.9 新；后缀忽略 */
export function isNewerVersion(candidate: string, current: string): boolean {
  const parts: (text: string) => number[] = (text: string): number[] =>
    text.split(new RegExp('[-+]'))[0].split('.').map((part: string): number => Number(part) || 0);
  const a: number[] = parts(candidate);
  const b: number[] = parts(current);
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    const left: number = i < a.length ? a[i] : 0;
    const right: number = i < b.length ? b[i] : 0;
    if (left !== right) {
      return left > right;
    }
  }
  return false;
}

/** 文件名只保留安全字符 */
export function safeFileName(raw: string): string {
  const cleaned: string = raw.trim().replace(new RegExp('[^A-Za-z0-9._-]', 'g'), '_').substring(0, 80);
  return cleaned.length > 0 && !cleaned.startsWith('.') ? cleaned : `video_${cleaned.length}`;
}
