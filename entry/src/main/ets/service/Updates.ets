/**
 * 检查新版本。鸿蒙不允许应用自行安装，只提示并打开下载页。
 */
import { AppError, ErrorKind } from '../common/AppError';
import { JsonObject, parseObject, readFlag, readText } from '../common/Json';
import { isNewerVersion } from '../common/Format';
import { trustedHttps } from '../common/Url';
import { httpFetch, HttpOptions, httpOptions, HttpReply, replyText } from '../data/Http';
import { systemBridge } from './SystemBridge';

const API_HOST: string = 'api.github.com';
const LATEST_URL: string = `https://${API_HOST}/repos/fhyxz001/ArkXtok/releases/latest`;

export interface ReleaseInfo {
  version: string;
  notes: string;
  pageUrl: string;
}

@ObservedV2
export class Updates {
  @Trace checking: boolean = false;

  /** 已是最新返回 null；失败抛 AppError */
  async check(): Promise<ReleaseInfo | null> {
    this.checking = true;
    try {
      const options: HttpOptions = httpOptions((url: string): boolean => trustedHttps(url, [API_HOST]) !== null);
      options.headers['Accept'] = 'application/vnd.github+json';
      options.maxBytes = 1024 * 1024;
      options.maxRedirects = 2;
      const reply: HttpReply = await httpFetch(LATEST_URL, options);
      if (reply.status === 404) {
        return null;
      }
      const root: JsonObject | null = reply.status === 200 ? parseObject(replyText(reply)) : null;
      const version: string = root === null ? '' : readText(root, 'tag_name', 40).replace(new RegExp('^v', 'i'), '');
      if (root === null || !new RegExp('^\\d+(\\.\\d+){0,3}').test(version)) {
        throw new AppError(ErrorKind.NETWORK, '暂时无法检查更新，请稍后再试', true);
      }
      const page: string = readText(root, 'html_url');
      if (readFlag(root, 'draft', false) || readFlag(root, 'prerelease', false) ||
        !isNewerVersion(version, systemBridge.versionName()) || trustedHttps(page, []) === null) {
        return null;
      }
      return { version: version, notes: readText(root, 'body', 4000), pageUrl: page };
    } finally {
      this.checking = false;
    }
  }
}

export const updates: Updates = new Updates();
