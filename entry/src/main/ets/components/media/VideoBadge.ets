import { DownloadStage, DownloadState } from '../../model/Download';
import { NasTask, NasTaskStatus } from '../../model/Nas';
import { AuthorRelation, isOnline, VideoFlags, VideoItem } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { feeds } from '../../service/Feeds';
import { nasServer } from '../../service/NasServer';
import { records } from '../../service/Records';

/** 封面左上角的角标。一张封面只显示最重要的一个 */
export interface VideoBadge {
  text: string;
  /** 青色圆点，用于「NAS 已有」 */
  onNas: boolean;
}

function badge(text: string, onNas: boolean = false): VideoBadge {
  return { text: text, onNas: onNas };
}

/** 在 build() 里直接调用，状态变化时自动刷新；没有角标时 text 为空 */
export function badgeOf(video: VideoItem): VideoBadge {
  if (!isOnline(video)) {
    return badge('');
  }
  if (feeds.discover.missingIds.includes(video.id)) {
    return badge('链接失效');
  }
  const state: DownloadState = downloads.stateOf(video);
  if (state.stage === DownloadStage.RUNNING) {
    return badge(`下载 ${state.percent}%`);
  }
  if (state.stage === DownloadStage.FAILED) {
    return badge('下载失败');
  }
  if (state.stage === DownloadStage.PAUSED) {
    return badge('已暂停');
  }
  if (state.stage !== DownloadStage.NEW) {
    return badge(state.label);
  }
  if (nasServer.mediaKeyOf(video).length > 0) {
    return badge('NAS 已有', true);
  }
  const task: NasTask | null = nasServer.taskOf(video);
  if (task !== null && task.status === NasTaskStatus.RUNNING) {
    return badge(task.progress >= 0 ? `NAS 下载 ${Math.floor(task.progress * 100)}%` : 'NAS 下载中', true);
  }
  if (task !== null && task.status === NasTaskStatus.PENDING) {
    return badge('NAS 排队中', true);
  }
  const flags: VideoFlags = records.flags(video);
  if (flags.ignored) {
    return badge('已隐藏');
  }
  if (flags.relation === AuthorRelation.BLOCK) {
    return badge('已屏蔽');
  }
  return badge(flags.deletedBefore ? '曾删除' : '');
}
