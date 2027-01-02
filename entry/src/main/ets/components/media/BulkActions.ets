import { appNav, MainTab, Routes } from '../../common/AppNav';
import { errorText } from '../../common/AppError';
import { notices } from '../../common/Notices';
import { NasBatchResult } from '../../model/Nas';
import { VideoItem } from '../../model/Video';
import { downloads } from '../../service/Downloads';
import { nasServer } from '../../service/NasServer';
import { settings } from '../../service/Settings';

/** 批量下载到手机。已下载、已排队以及没有有效链接的会跳过 */
export async function bulkToPhone(videos: VideoItem[]): Promise<void> {
  try {
    const added: number = await downloads.enqueue(videos);
    const skipped: number = videos.length - added;
    if (added === 0) {
      notices.show(videos.length === 1 ? '这个视频不需要下载' : '这些视频都不需要下载');
      return;
    }
    const parts: string[] = [`已加入下载 ${added} 个`];
    if (skipped > 0) {
      parts.push(`跳过 ${skipped} 个`);
    }
    if (!downloads.online) {
      parts.push(settings.wifiOnly ? '连上 Wi-Fi 后开始' : '联网后开始');
    }
    notices.showAction(parts.join('，'), '查看', () => {
      appNav.switchTab(MainTab.DOWNLOADS);
    });
  } catch (e) {
    notices.show(errorText(e, '无法加入下载，请重试'));
  }
}

/** 批量交给 NAS 下载。全部提交成功或部分成功返回 true，可以退出多选 */
export async function bulkToNas(videos: VideoItem[]): Promise<boolean> {
  const fresh: VideoItem[] = videos.filter((video: VideoItem): boolean =>
    nasServer.mediaKeyOf(video).length === 0 && nasServer.canSend(video));
  if (fresh.length === 0) {
    notices.show('选中的视频 NAS 都已有，或来源不支持');
    return false;
  }
  try {
    const results: NasBatchResult[] = await nasServer.sendAll(fresh);
    const failed: NasBatchResult[] = results.filter((item: NasBatchResult): boolean => !item.ok);
    const skipped: number = videos.length - fresh.length;
    const parts: string[] = [`已交给 NAS ${results.length - failed.length} 个`];
    if (skipped > 0) {
      parts.push(`跳过 ${skipped} 个`);
    }
    if (failed.length > 0) {
      parts.push(`${failed.length} 个未提交${failed[0].error.length > 0 ? `（${failed[0].error}）` : ''}`);
    }
    notices.showAction(parts.join('，'), '查看任务', () => {
      appNav.open(Routes.NAS_TASKS);
    });
    return failed.length < results.length;
  } catch (e) {
    notices.show(errorText(e, '提交失败，请检查 NAS 连接'));
    return false;
  }
}
