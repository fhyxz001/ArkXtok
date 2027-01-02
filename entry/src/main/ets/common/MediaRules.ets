/**
 * 视频 ID 与媒体地址规则，与 XTOK_API.md 第 3 节、Xtok 和 NAS 服务端逐条一致。
 * 三端对同一视频必须得到相同的 ID，「NAS 已有」与跨设备同步才能对上。
 * 纯逻辑，不依赖系统 Kit。
 */
import { VideoItem, VideoOrigin } from '../model/Video';
import { md5Hex } from './Hash';
import { trustedHttps, UrlParts } from './Url';

const PEKTINO_HOSTS: string[] = ['pektino.com', 'www.pektino.com'];
const X_VIDEO_HOST: string = 'video.twimg.com';
const TWICLIP_HOST: string = 'twiclip.app';
const SFMCOMPILE_HOST: string = 'sfmcompile.club';
const CLIP_VIDEO_PREFIX: string = '/media/video/';

const X_HOSTS: string[] = ['x.com', 'www.x.com', 'mobile.x.com', 'twitter.com', 'www.twitter.com',
  'mobile.twitter.com'];
const RESERVED_X_PATHS: string[] = ['i', 'intent', 'home', 'share', 'search', 'hashtag', 'explore', 'messages',
  'settings', 'notifications', 'compose', 'login', 'signup'];

export function isVideoId(id: string): boolean {
  return new RegExp('^[A-Za-z0-9_-]{1,100}$').test(id);
}

export function isClipId(id: string): boolean {
  return new RegExp('^[A-Za-z0-9_-]{4,128}$').test(id);
}

/** 逐个替换非法字符，不合并、不去首尾，最后截到 100 位 */
export function safeId(text: string): string {
  return text.replace(new RegExp('[^A-Za-z0-9_-]', 'g'), '_').substring(0, 100);
}

/** 从视频地址生成 ID：路径里的长数字 → 文件名 → 原始地址 MD5 的前 16 位（含中文、空格等不合规的文件名也用它） */
export function idFromUrl(url: string): string {
  const name: string = nameFromUrl(url);
  return isVideoId(name) ? name : md5Hex(url).substring(0, 16);
}

function nameFromUrl(url: string): string {
  if (!new RegExp('[\\s"<>\\\\^`{|}]|%(?![0-9A-Fa-f]{2})').test(url)) {
    const mark: number = url.indexOf('://');
    const slash: number = mark < 0 ? -1 : url.indexOf('/', mark + 3);
    const raw: string = slash < 0 ? '' : url.substring(slash).split('#')[0].split('?')[0];
    let path: string = raw;
    try {
      path = decodeURIComponent(raw);
    } catch (e) {
      path = raw;
    }
    path = path.replace(new RegExp('^/+|/+$', 'g'), '');
    for (const part of path.split('/')) {
      if (new RegExp('^\\d{15,}$').test(part)) {
        return part;
      }
    }
    const file: string = path.substring(path.lastIndexOf('/') + 1);
    const dot: number = file.lastIndexOf('.');
    const stem: string = dot < 0 ? file : file.substring(0, dot);
    return stem;
  }
  return '';
}

/** X 账号：去掉 @，排除保留路径与非法字符；不合法返回空字符串 */
export function cleanHandle(raw: string): string {
  const text: string = raw.trim().replace(new RegExp('^@+'), '').trim();
  return new RegExp('^[A-Za-z0-9_]{1,30}$').test(text) && !RESERVED_X_PATHS.includes(text.toLowerCase()) ? text : '';
}

export function xProfile(handle: string): string {
  return handle.length > 0 ? `https://x.com/${handle}` : '';
}

/** X 原帖地址里的账号；不是 X 原帖返回 null，是原帖但没有账号返回空字符串 */
export function xPostHandle(raw: string): string | null {
  const url: UrlParts | null = trustedHttps(raw.split('#')[0], X_HOSTS);
  if (url === null || !new RegExp('^/(?:i/web|i|[A-Za-z0-9_]{1,15})/status/\\d{1,25}(?:/.*)?$').test(url.path)) {
    return null;
  }
  return cleanHandle(url.path.split('/')[1]);
}

/** NAS 服务端接受的首跳视频地址 */
export function isSendableUrl(source: string, raw: string): boolean {
  const url: UrlParts | null = trustedHttps(raw, [X_VIDEO_HOST, TWICLIP_HOST, SFMCOMPILE_HOST].concat(PEKTINO_HOSTS));
  if (url === null) {
    return false;
  }
  const mp4: boolean = url.path.toLowerCase().endsWith('.mp4');
  if (source === 'pektino') {
    return mp4 && (url.host === X_VIDEO_HOST || PEKTINO_HOSTS.includes(url.host));
  }
  if (source === 'twiidol') {
    return mp4 && url.host === X_VIDEO_HOST;
  }
  if (source === 'twiclip') {
    return url.host === TWICLIP_HOST && url.path.startsWith(CLIP_VIDEO_PREFIX) &&
      isClipId(url.path.substring(CLIP_VIDEO_PREFIX.length));
  }
  return source === 'sfmcompile' && mp4 && url.host === SFMCOMPILE_HOST && url.path.startsWith('/wp-content/uploads/');
}

/** 可以交给 NAS 下载；sources 是服务端声明支持的数据源 */
export function canSendToNas(video: VideoItem, sources: string[]): boolean {
  return video.origin === VideoOrigin.ONLINE && isVideoId(video.id) && sources.includes(video.provider) &&
    isSendableUrl(video.provider, video.src);
}
