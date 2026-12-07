import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

function encodeUtf8(text: string): Uint8Array {
  const helper = new util.TextEncoder();
  return helper.encodeInto(text);
}

function decodeUtf8(bytes: Uint8Array): string {
  const decoder = util.TextDecoder.create('utf-8');
  return decoder.decodeToString(bytes);
}

export function deleteSecureToken(alias: string): boolean {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, encodeUtf8(alias));
  try {
    asset.removeSync(query);
    return true;
  } catch (err) {
    const code = (err as BusinessError)?.code;
    return code === asset.ErrorCode.NOT_FOUND;
  }
}

export function readSecureToken(alias: string): string {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, encodeUtf8(alias));
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const matches = asset.querySync(query);
    if (matches.length === 0) {
      return '';
    }
    const secretVal = matches[0].get(asset.Tag.SECRET);
    if (secretVal instanceof Uint8Array) {
      return decodeUtf8(secretVal);
    }
    return '';
  } catch (_err) {
    return '';
  }
}

export function writeSecureToken(alias: string, value: string): boolean {
  if (value.length === 0) {
    return deleteSecureToken(alias);
  }
  const attrs: asset.AssetMap = new Map();
  attrs.set(asset.Tag.ALIAS, encodeUtf8(alias));
  attrs.set(asset.Tag.SECRET, encodeUtf8(value));
  attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  attrs.set(asset.Tag.AUTH_TYPE, asset.AuthType.NONE);
  attrs.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  try {
    asset.addSync(attrs);
    return true;
  } catch (_err) {
    return false;
  }
}
