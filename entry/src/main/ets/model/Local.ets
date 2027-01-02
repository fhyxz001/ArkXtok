/**
 * 手机本地视频的模型与筛选排序。纯逻辑，不依赖系统 Kit。
 */
import { Choice } from './Prefs';
import { VideoItem } from './Video';

export interface LocalVideo {
  /** origin 为 LOCAL，可直接放进播放队列 */
  video: VideoItem;
  fileName: string;
  /** 应用沙箱内的绝对路径 */
  path: string;
  sizeBytes: number;
  /** 毫秒 */
  modifiedMs: number;
}

export enum LocalFilter {
  ALL = 'all',
  DOWNLOADED = 'downloaded',
  UNFINISHED = 'unfinished',
  LIKED = 'liked',
  RECENT = 'recent',
  LARGE = 'large'
}

export const LOCAL_FILTERS: Choice<LocalFilter>[] = [
  { value: LocalFilter.ALL, label: '全部' },
  { value: LocalFilter.DOWNLOADED, label: '已下载' },
  { value: LocalFilter.UNFINISHED, label: '未看完' },
  { value: LocalFilter.LIKED, label: '喜欢' },
  { value: LocalFilter.RECENT, label: '近 7 天' },
  { value: LocalFilter.LARGE, label: '大于 100 MB' }
];

export enum LocalSort {
  TIME_DESC = 'TIME_DESC',
  TIME_ASC = 'TIME_ASC',
  NAME_ASC = 'NAME_ASC',
  NAME_DESC = 'NAME_DESC',
  SIZE_DESC = 'SIZE_DESC',
  SIZE_ASC = 'SIZE_ASC',
  LONGEST = 'LONGEST',
  SHORTEST = 'SHORTEST',
  LAST_PLAYED = 'LAST_PLAYED'
}

export const LOCAL_SORTS: Choice<LocalSort>[] = [
  { value: LocalSort.TIME_DESC, label: '最近更新' },
  { value: LocalSort.TIME_ASC, label: '最早更新' },
  { value: LocalSort.NAME_ASC, label: '名称 A-Z' },
  { value: LocalSort.NAME_DESC, label: '名称 Z-A' },
  { value: LocalSort.SIZE_DESC, label: '文件最大' },
  { value: LocalSort.SIZE_ASC, label: '文件最小' },
  { value: LocalSort.LONGEST, label: '时长从长到短' },
  { value: LocalSort.SHORTEST, label: '时长从短到长' },
  { value: LocalSort.LAST_PLAYED, label: '最近播放优先' }
];

export interface DuplicateScan {
  /** 每组至少两个内容完全相同的文件 */
  groups: LocalVideo[][];
  /** 因无法读取而跳过的文件数 */
  skipped: number;
}