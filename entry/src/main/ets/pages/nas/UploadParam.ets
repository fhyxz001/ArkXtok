import { LocalVideo } from '../../model/Local';

/** Routes.NAS_UPLOAD 的参数。都可以为空，进入页面后再选 */
export class UploadParam {
  readonly files: LocalVideo[];
  readonly connectionKey: string;
  readonly path: string;

  constructor(files: LocalVideo[], connectionKey: string = '', path: string = '') {
    this.files = files;
    this.connectionKey = connectionKey;
    this.path = path;
  }
}
