import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { notices } from '../../common/Notices';

/** 用户在扫码界面点了返回 */
const USER_CANCELED: number = 1000500002;

interface CodedError {
  code: number;
}

/** 打开系统扫码界面，返回二维码里的文字；取消或失败返回空字符串。不需要相机权限 */
export async function scanText(context: common.Context | undefined): Promise<string> {
  if (context === undefined) {
    return '';
  }
  try {
    const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    });
    return result.originalValue.trim();
  } catch (e) {
    if ((e as CodedError).code !== USER_CANCELED) {
      notices.show('无法打开扫码，请改用手动输入');
    }
    return '';
  }
}
