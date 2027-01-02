/**
 * 系统能力的薄封装：打开外链、分享、复制、版本信息。失败时自动用 notices 提示。
 */
import { bundleManager } from '@kit.AbilityKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { systemShare } from '@kit.ShareKit';
import { appContext } from '../common/AppContext';
import { notices } from '../common/Notices';
import { safeHttpUrl } from '../common/Url';
import { toFileUri } from '../data/Files';
import { VideoItem, videoTitle } from '../model/Video';
import { localVideos } from './LocalVideos';

export class SystemBridge {
  /** 只打开 http(s) 链接 */
  openLink(url: string): void {
    const target: string = safeHttpUrl(url);
    if (target.length === 0) {
      notices.show('链接无效，无法打开');
      return;
    }
    appContext().openLink(target, { appLinkingOnly: false }).catch((): void => notices.show('没有可以打开链接的应用'));
  }

  copy(text: string, label: string): void {
    try {
      pasteboard.getSystemPasteboard()
        .setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      notices.show(`已复制${label}`);
    } catch (e) {
      notices.show('复制失败，请重试');
    }
  }

  /** 本地视频分享文件，在线视频分享原帖链接 */
  shareVideo(video: VideoItem): void {
    const path: string = localVideos.pathOf(video);
    const link: string = safeHttpUrl(video.sourceUrl);
    if (path.length === 0 && link.length === 0) {
      notices.show('这条视频没有可以分享的链接，下载后可以分享文件');
      return;
    }
    const title: string = videoTitle(video).substring(0, 100);
    try {
      const data: systemShare.SharedData = path.length > 0 ? new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.VIDEO, uri: toFileUri(path), title: title
      }) : new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.HYPERLINK, content: link, title: title
      });
      new systemShare.ShareController(data).show(appContext(), {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DEFAULT
      }).catch((): void => notices.show('无法打开分享'));
    } catch (e) {
      notices.show('无法打开分享');
    }
  }

  versionName(): string {
    try {
      return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    } catch (e) {
      return '';
    }
  }

  /** 设备名称，配对时上报给 NAS */
  deviceName(): string {
    const name: string = deviceInfo.marketName.length > 0 ? deviceInfo.marketName : deviceInfo.productModel;
    return name.length > 0 ? name.substring(0, 60) : 'HarmonyOS';
  }
}

export const systemBridge: SystemBridge = new SystemBridge();
