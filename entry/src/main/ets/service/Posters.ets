/**
 * 网络封面。系统 Image 组件不走应用内代理，所以开启代理后先经代理取到缓存，再把本地地址交给 Image。
 */
import { fileIo } from '@kit.CoreFileKit';
import { AppError, ErrorKind } from '../common/AppError';
import { Limiter } from '../common/Async';
import { md5Hex } from '../common/Hash';
import { isLanHost, parseUrl, UrlParts } from '../common/Url';
import { cacheDir, fileSize, removeFile, toFileUri } from '../data/Files';
import { httpDownload, HttpOptions, httpOptions, HttpReply } from '../data/Http';
import { proxy } from './Proxy';

const MAX_BYTES: number = 8 * 1024 * 1024;

export class Posters {
  private readonly loads: Limiter = new Limiter(6);
  private readonly active: Map<string, Promise<string>> = new Map<string, Promise<string>>();

  /** 为 false 时可以把地址直接交给 Image；可在 build() 中调用 */
  needsFetch(url: string): boolean {
    if (!proxy.enabled) {
      return false;
    }
    const target: UrlParts | null = parseUrl(url);
    return target !== null && target.scheme === 'https' && !isLanHost(target.host);
  }

  /** 返回可以直接交给 Image 的地址；取不到返回空字符串，不抛错 */
  async load(url: string): Promise<string> {
    if (!this.needsFetch(url)) {
      return url;
    }
    const path: string = `${cacheDir('posters')}/${md5Hex(url)}`;
    if (fileSize(path) > 0) {
      return toFileUri(path);
    }
    const known: Promise<string> | undefined = this.active.get(path);
    if (known !== undefined) {
      return known;
    }
    const task: Promise<string> = this.loads.run((): Promise<string> => this.fetch(url, path));
    this.active.set(path, task);
    const result: string = await task;
    this.active.delete(path);
    return result;
  }

  private async fetch(url: string, path: string): Promise<string> {
    const temp: string = `${path}.part`;
    try {
      const options: HttpOptions = httpOptions((address: string): boolean => {
        const target: UrlParts | null = parseUrl(address);
        return target !== null && target.scheme === 'https' && !target.hasUser && !isLanHost(target.host);
      });
      options.maxRedirects = 3;
      options.maxBytes = MAX_BYTES;
      const reply: HttpReply = await httpDownload(url, temp, options, (): void => {
      });
      const type: string = reply.headers['content-type'] ?? '';
      if (reply.status !== 200 || reply.bytes <= 0 || !type.startsWith('image/')) {
        throw new AppError(ErrorKind.FORMAT, '封面无效');
      }
      await fileIo.rename(temp, path);
      return toFileUri(path);
    } catch (e) {
      await removeFile(temp);
      return '';
    }
  }
}

export const posters: Posters = new Posters();
