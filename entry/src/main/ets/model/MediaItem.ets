/**
 * 插件映射后的统一视频模型。App 本体只认这个结构，
 * 不知道也不关心数据来自哪个站点。
 */
export interface MediaItem {
  id: string;
  videoUrl: string;
  thumbnail: string;
  title: string;
  /** 时长，秒；0 表示未知 */
  duration: number;
  /** 播放数；-1 表示未知 */
  playCount: number;
  /** 收藏数；-1 表示未知 */
  favoriteCount: number;
  /** 评论数；-1 表示未知 */
  commentCount: number;
  author: string;
  sourceUrl: string;
  publishedAt: string;
}

export function formatCount(value: number): string {
  if (value < 0) {
    return '';
  }
  if (value >= 100000000) {
    return `${trimZero(value / 100000000)}亿`;
  }
  if (value >= 10000) {
    return `${trimZero(value / 10000)}万`;
  }
  return `${value}`;
}

function trimZero(value: number): string {
  const text: string = value.toFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

export function formatDuration(seconds: number): string {
  if (seconds <= 0) {
    return '';
  }
  const total: number = Math.round(seconds);
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  const ss: string = s < 10 ? `0${s}` : `${s}`;
  if (h > 0) {
    const mm: string = m < 10 ? `0${m}` : `${m}`;
    return `${h}:${mm}:${ss}`;
  }
  return `${m}:${ss}`;
}
