/**
 * 合集、书签、喜欢与观看记录的模型。字段与 Xtok 的备份结构对应。
 * 纯逻辑，不依赖系统 Kit。
 */
import { VideoItem } from './Video';

/** 默认收藏夹与稍后再看是内置合集，不能改名或删除 */
export const FAVORITES_ID: string = 'favorites';
export const LATER_ID: string = 'later';

export interface Album {
  id: string;
  name: string;
  videos: VideoItem[];
  /** 作为封面的视频 key；为空则用第一个视频 */
  coverKey: string;
}

export interface TimeMark {
  positionMs: number;
  /** 最多 60 字 */
  note: string;
}

/** 「我的书签」列表的一项 */
export interface MarkedVideo {
  video: VideoItem;
  marks: TimeMark[];
}

export interface LikeRecord {
  video: VideoItem;
  /** 毫秒 */
  likedAt: number;
}

export interface WatchRecord {
  video: VideoItem;
  positionMs: number;
  durationMs: number;
  /** 毫秒 */
  watchedAt: number;
}

export function isBuiltInAlbum(album: Album): boolean {
  return album.id === FAVORITES_ID || album.id === LATER_ID;
}