/**
 * 密码与访问密钥，只存系统关键资产存储（Asset Store），由系统加密，不随备份或多设备同步。
 *
 * 每条密钥都绑定用途与地址：别名由 binding 计算，明文里也带上 binding，
 * 地址或账号变了就读不到，不会把密码发给别的主机。
 */
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppError, ErrorKind } from '../common/AppError';
import { md5Hex } from '../common/Hash';

/** Asset Store 单条明文上限为 1024 字节 */
const MAX_SECRET_BYTES: number = 900;

function bytesOf(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function aliasOf(name: string): Uint8Array {
  return bytesOf(`arkxtok.${name}`);
}

/** secret 为空表示删除 */
export async function saveSecret(name: string, binding: string, secret: string): Promise<void> {
  if (secret.length === 0) {
    await removeSecret(name);
    return;
  }
  const value: Uint8Array = bytesOf(`${md5Hex(binding)}\n${secret}`);
  if (value.length > MAX_SECRET_BYTES) {
    throw new AppError(ErrorKind.STORAGE, '密码过长，无法保存');
  }
  const attributes: asset.AssetMap = new Map<asset.Tag, asset.Value>();
  attributes.set(asset.Tag.ALIAS, aliasOf(name));
  attributes.set(asset.Tag.SECRET, value);
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  try {
    await asset.add(attributes);
  } catch (e) {
    throw new AppError(ErrorKind.STORAGE, '无法安全保存密码，请解锁手机后重试');
  }
}

/** 没有保存，或 binding 已变化时返回空字符串 */
export async function loadSecret(name: string, binding: string): Promise<string> {
  const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
  query.set(asset.Tag.ALIAS, aliasOf(name));
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  let found: Array<asset.AssetMap>;
  try {
    found = await asset.query(query);
  } catch (e) {
    if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return '';
    }
    throw new AppError(ErrorKind.STORAGE, '无法读取已保存的密码，请解锁手机后重试');
  }
  if (found.length === 0) {
    return '';
  }
  const value: asset.Value | undefined = found[0].get(asset.Tag.SECRET);
  if (!(value instanceof Uint8Array)) {
    return '';
  }
  const text: string = util.TextDecoder.create('utf-8').decodeToString(value);
  const split: number = text.indexOf('\n');
  return split > 0 && text.substring(0, split) === md5Hex(binding) ? text.substring(split + 1) : '';
}

export async function removeSecret(name: string): Promise<void> {
  const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
  query.set(asset.Tag.ALIAS, aliasOf(name));
  try {
    await asset.remove(query);
  } catch (e) {
    if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
      throw new AppError(ErrorKind.STORAGE, '无法删除已保存的密码，请解锁手机后重试');
    }
  }
}
