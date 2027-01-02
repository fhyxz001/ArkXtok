/**
 * 把播放器错误码翻译成用户能看懂、知道下一步做什么的说明。
 * 纯逻辑，不依赖系统 Kit，可以直接用 Node 测试。
 */
import { VideoOrigin } from '../../../model/Video';

export interface PlayFailure {
  message: string;
  /** 文件确实不存在，标记失效并跳到下一条 */
  missing: boolean;
  /** 网络抖动或签名过期，值得自动重试一次 */
  transient: boolean;
}

function isNas(origin: VideoOrigin): boolean {
  return origin === VideoOrigin.NAS_FILE || origin === VideoOrigin.NAS_MEDIA;
}

function pick(origin: VideoOrigin, online: string, local: string, nas: string): string {
  if (origin === VideoOrigin.LOCAL) {
    return local;
  }
  return isNas(origin) ? nas : online;
}

/** 错误码含义见官方文档的 AVErrorCode；5411001 起的细分网络错误从 API 14 开始提供 */
export function describeFailure(code: number, origin: VideoOrigin): PlayFailure {
  if (code === 5411007) {
    return {
      message: pick(origin, '视频已下架或链接失效', '文件已移动或删除，请重新扫描本地视频', '找不到 NAS 文件，可能已被移动或删除'),
      missing: true,
      transient: false
    };
  }
  if (code === 5411005 || code === 5411006 || code === 201) {
    return {
      message: pick(origin, '播放链接已失效或无权访问', '没有读取权限，请重新导入视频', '无权访问，请检查 NAS 账号和目录权限'),
      missing: false,
      transient: origin !== VideoOrigin.LOCAL
    };
  }
  if ((code >= 5411001 && code <= 5411004) || code === 5400104) {
    return {
      message: pick(origin, '网络连接失败，请检查网络或代理', '读取文件超时，请重试', '无法连接 NAS，请检查网络或服务器'),
      missing: false,
      transient: true
    };
  }
  if (code >= 5411008 && code <= 5411010) {
    return { message: '无法建立安全连接，请检查系统时间或网络', missing: false, transient: false };
  }
  if (code === 5411012) {
    return { message: '系统不允许播放未加密的链接', missing: false, transient: false };
  }
  if (code === 5400106) {
    return { message: '设备不支持此视频格式', missing: false, transient: false };
  }
  if (code === 5400101) {
    return { message: '系统播放资源不足，请稍后重试', missing: false, transient: true };
  }
  if (code === 5400105) {
    return { message: '系统播放服务已重启，请重新加载', missing: false, transient: true };
  }
  if (code === 5400103) {
    // API 12、13 没有细分网络错误，断网、404 和链接过期都归在这里。
    return {
      message: pick(origin, '视频读取失败，链接可能已失效', '无法读取本地文件', '读取 NAS 文件失败，请检查网络'),
      missing: false,
      transient: origin !== VideoOrigin.LOCAL
    };
  }
  return { message: code > 0 ? `无法播放此视频（${code}）` : '无法播放此视频', missing: false, transient: false };
}
