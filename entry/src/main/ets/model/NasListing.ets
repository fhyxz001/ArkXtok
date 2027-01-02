/**
 * WebDAV / OpenList 的路径规则与目录解析，与 Xtok 的 NasUrls.kt / NasSessions.kt 一致。
 * 服务器返回的路径一律不可信：越出所请求目录的条目会被丢弃。
 * 纯逻辑，不依赖系统 Kit。
 */
import { md5Hex } from '../common/Hash';
import { asObject, JsonObject, objectList, readFlag, readText } from '../common/Json';
import { parseUrl, UrlParts } from '../common/Url';
import { NasConnection, NasEntry, NasEntryType } from './Nas';
import { serviceOrigin } from './NasSetup';
import { newVideo, VideoItem, VideoOrigin } from './Video';

const VIDEO_EXTENSIONS: string[] = ['mp4', 'mkv', 'mov', 'm4v', 'webm', 'avi', 'ts', 'flv', 'wmv', 'mpg', 'mpeg', '3gp'];
const IMAGE_EXTENSIONS: string[] = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'avif'];
/** 单个文件夹最多读取的条目数 */
const MAX_ENTRIES: number = 20000;

function extensionOf(name: string): string {
  const dot: number = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

export function isVideoName(name: string): boolean {
  return VIDEO_EXTENSIONS.includes(extensionOf(name));
}

export function isImageName(name: string): boolean {
  return IMAGE_EXTENSIONS.includes(extensionOf(name));
}

/** 相对路径：不含 . 与 ..，也不含反斜杠、冒号和控制字符；空字符串表示根目录 */
export function validNasPath(path: string): boolean {
  if (path.length === 0) {
    return true;
  }
  if (path.length > 4096) {
    return false;
  }
  return path.split('/').every((part: string): boolean => part.trim().length > 0 && part !== '.' && part !== '..' &&
    !new RegExp('[\\\\:\\u0000-\\u001f\\u007f-\\u009f]').test(part));
}

export function baseName(path: string): string {
  return path.substring(path.lastIndexOf('/') + 1);
}

export function parentPath(path: string): string {
  const slash: number = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

export function joinPath(folder: string, name: string): string {
  return folder.length === 0 ? name : `${folder}/${name}`;
}

/** path 就是 root，或在它下面；root 为空表示根目录 */
export function isUnder(path: string, root: string): boolean {
  return root.length === 0 || path === root || path.startsWith(`${root}/`);
}

/** 上传目标：只接受视频文件名，且不能是隐藏文件 */
export function uploadPath(folder: string, name: string): string {
  const valid: boolean = validNasPath(folder) && name.length > 0 && validNasPath(name) && !name.includes('/') &&
    !name.startsWith('.') && isVideoName(name);
  return valid ? joinPath(folder, name) : '';
}

export function encodePath(path: string): string {
  return path.split('/').filter((part: string): boolean => part.length > 0)
    .map((part: string): string => encodeURIComponent(part)).join('/');
}

export function connectionOrigin(conn: NasConnection): string {
  return serviceOrigin(conn.host, conn.port, conn.tls);
}

/** WebDAV 地址；文件夹以斜杠结尾 */
export function webDavUrl(conn: NasConnection, path: string, folder: boolean): string {
  const encoded: string = encodePath(joinPath(conn.basePath, path));
  return `${connectionOrigin(conn)}/${encoded}${folder && encoded.length > 0 ? '/' : ''}`;
}

/** OpenList 接口使用的绝对路径 */
export function openListPath(conn: NasConnection, path: string): string {
  return `/${[conn.basePath, path].filter((part: string): boolean => part.length > 0).join('/')}`;
}

export function openListDirectUrl(conn: NasConnection, path: string, sign: string): string {
  const url: string = `${connectionOrigin(conn)}/d/${encodePath(openListPath(conn, path))}`;
  return sign.length > 0 ? `${url}?sign=${encodeURIComponent(sign)}` : url;
}

/** 文件夹在前，名称里的数字按大小排序 */
export function sortEntries(entries: NasEntry[]): NasEntry[] {
  return entries.sort((a: NasEntry, b: NasEntry): number => {
    const folders: number = (a.type === NasEntryType.FOLDER ? 0 : 1) - (b.type === NasEntryType.FOLDER ? 0 : 1);
    return folders !== 0 ? folders : naturalCompare(a.name, b.name);
  });
}

/** 「第 2 集」排在「第 10 集」前面 */
export function naturalCompare(a: string, b: string): number {
  const left: string = a.toLowerCase();
  const right: string = b.toLowerCase();
  let i: number = 0;
  let j: number = 0;
  while (i < left.length && j < right.length) {
    if (isDigit(left, i) && isDigit(right, j)) {
      const endLeft: number = digitsEnd(left, i);
      const endRight: number = digitsEnd(right, j);
      const first: string = left.substring(i, endLeft).replace(new RegExp('^0+(?=\\d)'), '');
      const second: string = right.substring(j, endRight).replace(new RegExp('^0+(?=\\d)'), '');
      if (first.length !== second.length) {
        return first.length - second.length;
      }
      if (first !== second) {
        return first < second ? -1 : 1;
      }
      i = endLeft;
      j = endRight;
    } else {
      if (left.charCodeAt(i) !== right.charCodeAt(j)) {
        return left.charCodeAt(i) - right.charCodeAt(j);
      }
      i++;
      j++;
    }
  }
  return (left.length - i) - (right.length - j);
}

function isDigit(text: string, index: number): boolean {
  const code: number = text.charCodeAt(index);
  return code >= 48 && code <= 57;
}

function digitsEnd(text: string, start: number): number {
  let end: number = start;
  while (end < text.length && isDigit(text, end)) {
    end++;
  }
  return end;
}

/** 名称决定类型；不是视频或图片的文件返回 null */
function entryType(name: string, folder: boolean): NasEntryType | null {
  if (folder) {
    return NasEntryType.FOLDER;
  }
  return isVideoName(name) ? NasEntryType.VIDEO : isImageName(name) ? NasEntryType.IMAGE : null;
}

// ── WebDAV ──

interface DavItem {
  href: string;
  name: string;
  size: number;
  modifiedMs: number;
  folder: boolean;
}

/** 解析 207 响应，只返回 requested 的直接子项 */
export function parseMultiStatus(xml: string, basePath: string, requested: string): NasEntry[] {
  const out: NasEntry[] = [];
  let item: DavItem | null = null;
  let field: string = '';
  let text: string = '';
  let at: number = 0;
  while (at < xml.length && out.length < MAX_ENTRIES) {
    const open: number = xml.indexOf('<', at);
    if (open < 0) {
      break;
    }
    if (field.length > 0) {
      text += decodeEntities(xml.substring(at, open));
    }
    if (xml.startsWith('<![CDATA[', open)) {
      const end: number = xml.indexOf(']]>', open);
      if (end < 0) {
        break;
      }
      text += field.length > 0 ? xml.substring(open + 9, end) : '';
      at = end + 3;
      continue;
    }
    if (xml.startsWith('<!--', open)) {
      const end: number = xml.indexOf('-->', open);
      if (end < 0) {
        break;
      }
      at = end + 3;
      continue;
    }
    const close: number = tagEnd(xml, open);
    if (close < 0) {
      break;
    }
    const closing: boolean = xml.charAt(open + 1) === '/';
    const name: string = tagName(xml.substring(open + (closing ? 2 : 1), close));
    const empty: boolean = xml.charAt(close - 1) === '/';
    at = close + 1;
    if (!closing) {
      if (name === 'response') {
        item = { href: '', name: '', size: -1, modifiedMs: 0, folder: false };
      } else if (name === 'collection' && item !== null) {
        item.folder = true;
      } else if (!empty && item !== null && ['href', 'displayname', 'getcontentlength', 'getlastmodified'].includes(name)) {
        field = name;
        text = '';
      }
      continue;
    }
    if (name === field && item !== null) {
      assignField(item, field, text.trim());
      field = '';
    } else if (name === 'response' && item !== null) {
      const entry: NasEntry | null = davEntry(item, basePath, requested);
      if (entry !== null) {
        out.push(entry);
      }
      item = null;
      field = '';
    }
  }
  return sortEntries(out);
}

/** 标签的结束位置，忽略属性引号里的 > */
function tagEnd(xml: string, open: number): number {
  let quote: string = '';
  for (let i = open + 1; i < xml.length; i++) {
    const char: string = xml.charAt(i);
    if (quote.length > 0) {
      quote = char === quote ? '' : quote;
    } else if (char === '"' || char === '\'') {
      quote = char;
    } else if (char === '>') {
      return i;
    }
  }
  return -1;
}

/** 去掉命名空间前缀与属性，统一小写 */
function tagName(tag: string): string {
  const match: RegExpExecArray | null = new RegExp('^(?:[^\\s/:>]+:)?([^\\s/>]+)').exec(tag);
  return match === null ? '' : match[1].toLowerCase();
}

function assignField(item: DavItem, field: string, text: string): void {
  if (field === 'href' && item.href.length === 0) {
    item.href = text;
  } else if (field === 'displayname') {
    item.name = text;
  } else if (field === 'getcontentlength') {
    item.size = new RegExp('^\\d{1,15}$').test(text) ? Number(text) : -1;
  } else if (field === 'getlastmodified') {
    item.modifiedMs = parseHttpDate(text);
  }
}

function decodeEntities(text: string): string {
  if (!text.includes('&')) {
    return text;
  }
  return text.replace(new RegExp('&(#x[0-9a-fA-F]{1,6}|#\\d{1,7}|amp|lt|gt|quot|apos);', 'g'),
    (all: string, body: string): string => {
      if (body.startsWith('#')) {
        const code: number = body.startsWith('#x') ? parseInt(body.substring(2), 16) : Number(body.substring(1));
        return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : '';
      }
      return body === 'amp' ? '&' : body === 'lt' ? '<' : body === 'gt' ? '>' : body === 'quot' ? '"' : '\'';
    });
}

function davEntry(item: DavItem, basePath: string, requested: string): NasEntry | null {
  const full: string = decodeHref(item.href);
  if (full.length === 0) {
    return null;
  }
  let path: string = full;
  if (basePath.length > 0) {
    if (!full.startsWith(`${basePath}/`)) {
      return null;
    }
    path = full.substring(basePath.length + 1);
  }
  if (path === requested || !validNasPath(path) || parentPath(path) !== requested) {
    return null;
  }
  // 显示名可能与真实文件名不同，只用来显示；类型按真实文件名判断。
  const fileName: string = baseName(path);
  const label: string = item.name.length > 0 ? item.name.substring(0, 300) : fileName;
  const type: NasEntryType | null = entryType(fileName, item.folder);
  return type === null || fileName.startsWith('.') ? null :
    { path: path, name: label, type: type, size: item.folder ? -1 : item.size, modifiedMs: item.modifiedMs, sign: '' };
}

/** href 可能是完整地址，也可能是路径；返回解码后不带首尾斜杠的路径 */
function decodeHref(href: string): string {
  let raw: string = href;
  if (new RegExp('^https?://', 'i').test(href)) {
    const url: UrlParts | null = parseUrl(href);
    if (url === null) {
      return '';
    }
    raw = url.path;
  }
  raw = raw.split('?')[0].split('#')[0];
  try {
    raw = decodeURIComponent(raw);
  } catch (e) {
    // 少数服务器不编码百分号，按原文使用。
  }
  return raw.replace(new RegExp('^/+|/+$', 'g'), '');
}

const MONTHS: string[] = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

/** 「Mon, 12 Jan 2026 10:00:00 GMT」→ 毫秒；无法识别返回 0 */
export function parseHttpDate(text: string): number {
  const match: RegExpExecArray | null =
    new RegExp('^[A-Za-z]+,\\s*(\\d{1,2})[ -]([A-Za-z]{3})[ -](\\d{2,4})\\s+(\\d{2}):(\\d{2}):(\\d{2})').exec(text);
  if (match === null) {
    return 0;
  }
  const month: number = MONTHS.indexOf(match[2].toLowerCase());
  const short: number = Number(match[3]);
  const year: number = match[3].length > 2 ? short : short < 70 ? 2000 + short : 1900 + short;
  return month < 0 ? 0 : Date.UTC(year, month, Number(match[1]), Number(match[4]), Number(match[5]), Number(match[6]));
}

// ── OpenList ──

/** 解析 /api/fs/list 的 data.content */
export function parseOpenList(data: JsonObject | null, requested: string): NasEntry[] {
  const out: NasEntry[] = [];
  const items: JsonObject[] = data === null ? [] : objectList(data['content']);
  for (const item of items.slice(0, MAX_ENTRIES)) {
    const name: string = readText(item, 'name', 1000);
    const folder: boolean = readFlag(item, 'is_dir', false);
    const type: NasEntryType | null = entryType(name, folder);
    if (name.length === 0 || name.includes('/') || name.startsWith('.') || !validNasPath(name) || type === null) {
      continue;
    }
    const size: Object | undefined = item['size'];
    const modified: number = Date.parse(readText(item, 'modified', 60));
    out.push({
      path: joinPath(requested, name),
      name: name,
      type: type,
      size: !folder && typeof size === 'number' && size >= 0 ? size : -1,
      modifiedMs: Number.isFinite(modified) && modified > 0 ? modified : 0,
      sign: readText(item, 'sign', 500)
    });
  }
  return sortEntries(out);
}

/** OpenList 接口统一的外壳：code 为 200 时返回 data */
export function openListCode(root: JsonObject | null): number {
  const code: Object | undefined = root === null ? undefined : root['code'];
  return typeof code === 'number' ? code : 0;
}

export function openListData(root: JsonObject | null): JsonObject | null {
  return root === null ? null : asObject(root['data']);
}

// ── 条目与视频 ──

/** 文件内容变化（大小或修改时间不同）后不会误用旧缓存 */
export function entryKey(conn: NasConnection, entry: NasEntry): string {
  return md5Hex([conn.key, entry.path, `${entry.size}`, `${entry.modifiedMs}`].join('\n'));
}

export function entryVideo(conn: NasConnection, entry: NasEntry): VideoItem {
  const video: VideoItem = newVideo(`nas:${entryKey(conn, entry)}`, '', VideoOrigin.NAS_FILE);
  video.title = entry.name;
  video.nasSourceKey = conn.key;
  video.nasPath = entry.path;
  video.sizeBytes = entry.size;
  return video;
}
