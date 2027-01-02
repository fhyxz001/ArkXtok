/**
 * 全应用统一的视频模型。界面、播放器、下载、喜欢、历史都只认 VideoItem。
 * 对象视为不可变：要改字段时用 copyVideo() 得到新对象，再整体替换数组元素，界面才会刷新。
 * 本文件是纯逻辑，不依赖系统 Kit。
 */

/** 视频来自哪里，决定怎么解析播放地址 */
export enum VideoOrigin {
  /** 数据源抓到的在线视频（插件或 NAS 源） */
  ONLINE = 'online',
  /** 手机里的文件 */
  LOCAL = 'local',
  /** WebDAV / OpenList / SMB 连接里的文件 */
  NAS_FILE = 'nasFile',
  /** NAS 服务端媒体库里的文件（/api/xtok/library） */
  NAS_MEDIA = 'nasMedia'
}

export interface VideoItem {
  /** 三端一致的视频 ID；本地文件为 file-xxx，NAS 文件为 nas:xxx */
  id: string;
  /** 原始地址，不能直接交给播放器，播放前必须经过 playback.resolve() */
  src: string;
  /** 封面地址；空字符串表示没有。网络封面在应用代理开启时要先经过 posters.load() */
  poster: string;
  title: string;
  /** 作者账号，不带 @ */
  author: string;
  authorUrl: string;
  /** 原帖链接 */
  sourceUrl: string;
  /** 数据源 ID，例如 pektino */
  provider: string;
  /** Pektino 的别名 ID，用来识别同一视频 */
  urlCd: string;
  /** TwiClip 的条目 ID，用来懒查询原帖 */
  clipId: string;
  /** 秒；0 表示未知 */
  durationSec: number;
  /** -1 表示未知 */
  playCount: number;
  favoriteCount: number;
  commentCount: number;
  /** 点赞数是估算值，界面前面加「约」 */
  likesEstimated: boolean;
  postedAt: string;
  origin: VideoOrigin;
  /** origin 为 NAS_FILE 时有效：连接标识与相对路径 */
  nasSourceKey: string;
  nasPath: string;
  /** NAS 媒体库 key；在线视频非空表示「NAS 已有」 */
  mediaKey: string;
  /** NAS 中转的绝对地址，自带签名，几小时后过期 */
  relayUrl: string;
  /** 原站封面。poster 是 NAS 中转地址时，保存与分享改用它 */
  originPoster: string;
  /** 本地文件是本应用下载的，与在线视频共用喜欢与历史 */
  hasDownloadRecord: boolean;
  /** 字节；-1 表示未知 */
  sizeBytes: number;
}

/** 创建只有必要字段的视频，其余字段取「未知」值 */
export function newVideo(id: string, src: string, origin: VideoOrigin): VideoItem {
  return {
    id: id,
    src: src,
    poster: '',
    title: '',
    author: '',
    authorUrl: '',
    sourceUrl: '',
    provider: '',
    urlCd: '',
    clipId: '',
    durationSec: 0,
    playCount: -1,
    favoriteCount: -1,
    commentCount: -1,
    likesEstimated: false,
    postedAt: '',
    origin: origin,
    nasSourceKey: '',
    nasPath: '',
    mediaKey: '',
    relayUrl: '',
    originPoster: '',
    hasDownloadRecord: false,
    sizeBytes: -1
  };
}

export function copyVideo(v: VideoItem): VideoItem {
  return {
    id: v.id,
    src: v.src,
    poster: v.poster,
    title: v.title,
    author: v.author,
    authorUrl: v.authorUrl,
    sourceUrl: v.sourceUrl,
    provider: v.provider,
    urlCd: v.urlCd,
    clipId: v.clipId,
    durationSec: v.durationSec,
    playCount: v.playCount,
    favoriteCount: v.favoriteCount,
    commentCount: v.commentCount,
    likesEstimated: v.likesEstimated,
    postedAt: v.postedAt,
    origin: v.origin,
    nasSourceKey: v.nasSourceKey,
    nasPath: v.nasPath,
    mediaKey: v.mediaKey,
    relayUrl: v.relayUrl,
    originPoster: v.originPoster,
    hasDownloadRecord: v.hasDownloadRecord,
    sizeBytes: v.sizeBytes
  };
}

/**
 * 喜欢、历史、书签、合集和列表 key 共用的稳定标识，与 Xtok 的 likeKey 完全一致。
 * 下载到手机的视频与在线版本共用一个 key；无关的本地文件即使重名也不会混淆。
 */
export function videoKey(v: VideoItem): string {
  if (v.origin === VideoOrigin.NAS_FILE) {
    return v.id.length > 0 ? v.id : `nas:${v.src}`;
  }
  if (v.origin === VideoOrigin.LOCAL && !v.hasDownloadRecord) {
    return `local:${v.src}`;
  }
  if (v.urlCd.length > 0) {
    return `video:${v.urlCd}`;
  }
  return `video:${v.id.length > 0 ? v.id : v.src}`;
}

/** 界面上的标题：标题 → @作者 → 「视频」 */
export function videoTitle(v: VideoItem): string {
  if (v.title.length > 0) {
    return v.title;
  }
  return v.author.length > 0 ? `@${v.author}` : '视频';
}

export function isOnline(v: VideoItem): boolean {
  return v.origin === VideoOrigin.ONLINE;
}

/** 按 videoKey 去重，保留先出现的 */
export function distinctVideos(items: VideoItem[]): VideoItem[] {
  const seen: Set<string> = new Set<string>();
  const out: VideoItem[] = [];
  for (const item of items) {
    const key: string = videoKey(item);
    if (!seen.has(key)) {
      seen.add(key);
      out.push(item);
    }
  }
  return out;
}

export interface SourceLinks {
  sourceUrl: string;
  author: string;
  authorUrl: string;
}

export enum AuthorRelation {
  NONE = 'none',
  FOLLOW = 'follow',
  BLOCK = 'block'
}

export interface AuthorRecord {
  /** 小写账号，唯一键 */
  handle: string;
  displayHandle: string;
  relation: AuthorRelation;
  note: string;
  /** Unix 秒 */
  updatedAt: number;
}

export enum RecordStatus {
  DOWNLOADED = 'downloaded',
  DELETED = 'deleted',
  IGNORED = 'ignored'
}

/** 下载 / 删除 / 不感兴趣记录 */
export interface VideoRecord {
  video: VideoItem;
  status: RecordStatus;
  /** 下载到手机后的文件路径 */
  filePath: string;
  /** Unix 秒 */
  createdAt: number;
  updatedAt: number;
}

/** 视频在本机的标记，由 records.flags(video) 实时计算，不存进 VideoItem */
export interface VideoFlags {
  downloaded: boolean;
  deletedBefore: boolean;
  ignored: boolean;
  relation: AuthorRelation;
}
