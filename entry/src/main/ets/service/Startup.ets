/**
 * 服务启动与前后台切换。EntryAbility 是唯一的调用者。
 */
import { common } from '@kit.AbilityKit';
import { initAppContext } from '../common/AppContext';
import { errorText } from '../common/AppError';
import { appUi } from '../common/AppUi';
import { notices } from '../common/Notices';
import { cacheDir, listFiles, removeFile } from '../data/Files';
import { PairRequest } from '../model/Nas';
import { AuthorRelation, VideoItem, videoKey, VideoRecord } from '../model/Video';
import { LikeRecord, WatchRecord } from '../model/Library';
import { appLock } from './AppLock';
import { downloads } from './Downloads';
import { feeds } from './Feeds';
import { library } from './Library';
import { likes } from './Likes';
import { localVideos } from './LocalVideos';
import { mediaCache } from './MediaCache';
import { nasFiles } from './NasFiles';
import { nasHub } from './NasHub';
import { nasServer } from './NasServer';
import { network } from './Network';
import { playback } from './Playback';
import { plugins } from './Plugins';
import { proxy } from './Proxy';
import { recommender } from './Recommender';
import { records } from './Records';
import { catalog } from './Search';
import { settings } from './Settings';
import { sources } from './Sources';
import { sync } from './Sync';
import { watchHistory } from './WatchHistory';

/** onCreate 中调用，不等待加载完成。同步部分只读偏好，保证首帧就有正确的主题与应用锁状态 */
export function startServices(context: common.UIAbilityContext): void {
  initAppContext(context);
  settings.load();
  appLock.start();
  proxy.load();
  recommender.load();
  network.start();
  connectServices();
  loadAll().catch((e: Object): void => notices.show(errorText(e, '部分数据没有读取成功，请重启应用')));
}

/** 先调应用锁再恢复前台状态，否则遮罩出现前会漏出一小段声音 */
export function servicesToForeground(): void {
  appLock.onForeground();
  appUi.foreground = true;
  network.refresh();
  nasHub.onForeground();
  nasServer.onForeground(true);
  sync.onForeground();
}

export function servicesToBackground(): void {
  appUi.foreground = false;
  appLock.onBackground();
  playback.stopPrefetch();
  nasServer.onForeground(false);
}

/** 扫码或外部打开的 xtok:// 链接。只记录请求，由界面弹出确认页 */
export function openPairLink(link: string): void {
  if (!link.toLowerCase().startsWith('xtok://')) {
    return;
  }
  const request: PairRequest | null = nasHub.parsePairLink(link);
  if (request === null) {
    notices.show('配对链接无效，请在网页后台重新生成');
  } else {
    nasHub.pendingPair = request;
  }
}

/** 服务之间的联动集中在这里，避免互相引用 */
function connectServices(): void {
  sources.start();
  feeds.start();
  records.onFeedback((video: VideoItem, weight: number): void => recommender.signal(video, weight, false));
  proxy.onChange((): void => sources.resetGates());
  library.setLookup((key: string): VideoItem | null => findVideo(key));
  let keepHistory: boolean = settings.keepHistory;
  settings.onChange((): void => {
    if (keepHistory && !settings.keepHistory) {
      watchHistory.forgetSaved();
    }
    keepHistory = settings.keepHistory;
  });
}

/** 互不依赖的部分并行读取；一项失败不影响其他项 */
async function loadAll(): Promise<void> {
  const failures: Error[] = [];
  const guard: (task: Promise<void>) => Promise<void> = async (task: Promise<void>): Promise<void> => {
    try {
      await task;
    } catch (e) {
      failures.push(e as Error);
    }
  };
  // 已看记录、下载记录与作者关系决定首屏要隐藏哪些视频，要在数据源之前就绪。
  await Promise.all([guard(records.load()), guard(watchHistory.load()), guard(likes.load()), guard(library.load())]);
  await Promise.all([guard(plugins.load()), guard(nasHub.start())]);
  sources.ready();
  await guard(nasFiles.start());
  await guard(downloads.start());
  sync.start();
  await guard(localVideos.scan());
  await guard(catalog.load());
  await guard(cleanTransfers());
  await guard(mediaCache.cleanup());
  if (failures.length > 0) {
    throw failures[0];
  }
}

/** 上次异常退出留下的临时文件 */
async function cleanTransfers(): Promise<void> {
  for (const path of await listFiles(cacheDir('transfer'))) {
    await removeFile(path);
  }
}

/** 从备份恢复的书签只有 key，到已有记录里找对应的视频 */
function findVideo(key: string): VideoItem | null {
  for (const item of likes.records) {
    if (videoKey(item.video) === key) {
      return item.video;
    }
  }
  const watched: WatchRecord | undefined =
    watchHistory.records.find((item: WatchRecord): boolean => videoKey(item.video) === key);
  if (watched !== undefined) {
    return watched.video;
  }
  const downloaded: VideoRecord | undefined =
    records.downloaded.find((item: VideoRecord): boolean => videoKey(item.video) === key);
  if (downloaded !== undefined) {
    return downloaded.video;
  }
  for (const album of library.albums) {
    const video: VideoItem | undefined = album.videos.find((item: VideoItem): boolean => videoKey(item) === key);
    if (video !== undefined) {
      return video;
    }
  }
  return null;
}
