import { appNav } from '../../common/AppNav';
import { PlayQueue, QueueItem } from '../../service/PlayQueue';
import { posterAddress, posterRatio } from './VideoPoster';

/**
 * 从封面打开播放器，封面放大成画面。
 * transitionId 用 coverId() 生成，必须与被点封面的 geometryTransition 一致；传空字符串表示普通转场。
 */
export function openPlayerFrom(queue: PlayQueue, transitionId: string): void {
  const first: QueueItem | null = queue.current();
  if (first !== null) {
    // 封面没加载出来就没有图可以放大，改用普通转场。
    const hasCover: boolean = first.video.poster.length > 0 || posterAddress(first.video).length > 0;
    appNav.openPlayer(queue, hasCover ? transitionId : '', -1, posterRatio(first.video));
  }
}
