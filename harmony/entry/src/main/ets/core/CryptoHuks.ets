import { huks } from '@kit.UniversalKeystoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';

const DOMAIN = 0x0001;
const SESSION_KEY_ALIAS = 'domikia_session_p256_v1';
const ACTION_KEY_ALIAS = 'domikia_action_p256_v1';
const BIO_ACTION_KEY_ALIAS = 'domikia_action_p256_bio_v2';

export class P256JWK {
  kty: string = 'EC';
  crv: string = 'P-256';
  x: string = '';
  y: string = '';
}

export class ExportedKeyPairInfo {
  sessionPubBase64: string = '';
  actionPubBase64: string = '';
  actionKeyPolicy: string = 'legacy';
}

export class RotationSignatures {
  oldSignature: string = '';
  newSignature: string = '';
}

export function utf8Encode(text: string): Uint8Array {
  const helper = new util.TextEncoder();
  return helper.encodeInto(text);
}

export function base64Encode(bytes: Uint8Array): string {
  const helper = new util.Base64Helper();
  return helper.encodeToStringSync(bytes);
}

export function base64UrlEncode(bytes: Uint8Array): string {
  const std = base64Encode(bytes);
  let out = '';
  for (let i = 0; i < std.length; i++) {
    const ch = std.charAt(i);
    if (ch === '+') {
      out += '-';
    } else if (ch === '/') {
      out += '_';
    } else if (ch !== '=') {
      out += ch;
    }
  }
  return out;
}

export function sha256Bytes(data: Uint8Array): Uint8Array {
  const md = cryptoFramework.createMd('SHA256');
  const blob: cryptoFramework.DataBlob = { data: data };
  md.updateSync(blob);
  const digest = md.digestSync();
  return digest.data;
}

export function sha256Hex(data: Uint8Array): string {
  const digest = sha256Bytes(data);
  let hex = '';
  for (let i = 0; i < digest.length; i++) {
    hex += digest[i].toString(16).padStart(2, '0');
  }
  return hex;
}

export async function deleteDeviceKeys(): Promise<void> {
  const aliases: Array<string> = [SESSION_KEY_ALIAS, ACTION_KEY_ALIAS, BIO_ACTION_KEY_ALIAS];
  const emptyOpts: huks.HuksOptions = { properties: [] };
  for (let i = 0; i < aliases.length; i++) {
    try {
      await huks.deleteKeyItem(aliases[i], emptyOpts);
    } catch (_e) {
    }
  }
}

export function randomBase64Url(numBytes: number): string {
  const rng = cryptoFramework.createRandom();
  const blob = rng.generateRandomSync(numBytes);
  return base64UrlEncode(blob.data);
}

function buildKeyGenProperties(): Array<huks.HuksParam> {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 },
    {
      tag: huks.HuksTag.HUKS_TAG_PURPOSE,
      value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_VERIFY
    },
    { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 }
  ];
}

function buildBioKeyGenProperties(): Array<huks.HuksParam> {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 },
    {
      tag: huks.HuksTag.HUKS_TAG_PURPOSE,
      value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_VERIFY
    },
    { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 },
    {
      tag: huks.HuksTag.HUKS_TAG_USER_AUTH_TYPE,
      value: huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FINGERPRINT | huks.HuksUserAuthType.HUKS_USER_AUTH_TYPE_FACE
    },
    {
      tag: huks.HuksTag.HUKS_TAG_KEY_AUTH_ACCESS_TYPE,
      value: huks.HuksAuthAccessType.HUKS_AUTH_ACCESS_INVALID_NEW_BIO_ENROLL
    },
    {
      tag: huks.HuksTag.HUKS_TAG_CHALLENGE_TYPE,
      value: huks.HuksChallengeType.HUKS_CHALLENGE_TYPE_NORMAL
    }
  ];
}

function buildSignProperties(): Array<huks.HuksParam> {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN },
    { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 }
  ];
}

async function ensureKeyPair(alias: string, useBio: boolean = false): Promise<void> {
  const checkOpts: huks.HuksOptions = { properties: [] };
  const exists = await huks.hasKeyItem(alias, checkOpts);
  if (exists) {
    return;
  }
  const genOpts: huks.HuksOptions = {
    properties: useBio ? buildBioKeyGenProperties() : buildKeyGenProperties()
  };
  await huks.generateKeyItem(alias, genOpts);
}

async function exportPublicKeyBytes(alias: string, useBio: boolean = false): Promise<Uint8Array> {
  await ensureKeyPair(alias, useBio);
  const opts: huks.HuksOptions = { properties: [] };
  const res = await huks.exportKeyItem(alias, opts);
  if (res.outData === undefined || res.outData.length === 0) {
    throw new Error(`HUKS exportKeyItem empty for ${alias}`);
  }
  return res.outData;
}

function normalizeUncompressedForServer(raw: Uint8Array): Uint8Array {
  if (raw.length === 64) {
    const out = new Uint8Array(65);
    out[0] = 0x04;
    for (let i = 0; i < 64; i++) {
      out[i + 1] = raw[i];
    }
    return out;
  }
  if (raw.length === 65 && raw[0] === 0x04) {
    return raw;
  }
  if (raw.length >= 65 && raw[raw.length - 65] === 0x04) {
    return raw.slice(raw.length - 65);
  }
  return raw;
}

function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  const hex = '0123456789abcdef';
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i];
    out += hex.charAt((b >> 4) & 0x0f) + hex.charAt(b & 0x0f);
  }
  return out;
}

export async function deleteLegacyActionKey(): Promise<void> {
  const emptyOpts: huks.HuksOptions = { properties: [] };
  try {
    await huks.deleteKeyItem(ACTION_KEY_ALIAS, emptyOpts);
  } catch (_e) {
  }
}

export async function exportBioActionPublicKeyBase64(): Promise<string> {
  const actBytes = normalizeUncompressedForServer(await exportPublicKeyBytes(BIO_ACTION_KEY_ALIAS, true));
  return base64Encode(actBytes);
}

export async function getBioActionPubHashHex(): Promise<string> {
  const actBytes = normalizeUncompressedForServer(await exportPublicKeyBytes(BIO_ACTION_KEY_ALIAS, true));
  return bytesToHex(sha256Bytes(actBytes));
}

export async function existingBioActionPubHashHex(): Promise<string> {
  const checkOpts: huks.HuksOptions = { properties: [] };
  const exists = await huks.hasKeyItem(BIO_ACTION_KEY_ALIAS, checkOpts);
  if (!exists) {
    return '';
  }
  const res = await huks.exportKeyItem(BIO_ACTION_KEY_ALIAS, checkOpts);
  if (res.outData === undefined || res.outData.length === 0) {
    return '';
  }
  const actBytes = normalizeUncompressedForServer(res.outData);
  return bytesToHex(sha256Bytes(actBytes));
}

export async function ensureAndExportDeviceKeys(): Promise<ExportedKeyPairInfo> {
  const sessBytes = normalizeUncompressedForServer(await exportPublicKeyBytes(SESSION_KEY_ALIAS, false));
  const info = new ExportedKeyPairInfo();
  info.sessionPubBase64 = base64Encode(sessBytes);
  try {
    info.actionPubBase64 = await exportBioActionPublicKeyBase64();
    info.actionKeyPolicy = 'biometric_v2';
    await deleteLegacyActionKey();
  } catch (_e) {
    const legacyBytes = normalizeUncompressedForServer(await exportPublicKeyBytes(ACTION_KEY_ALIAS, false));
    info.actionPubBase64 = base64Encode(legacyBytes);
    info.actionKeyPolicy = 'legacy';
  }
  return info;
}

class BiometricAuthPlan {
  types: Array<userAuth.UserAuthType> = [];
  level: userAuth.AuthTrustLevel = userAuth.AuthTrustLevel.ATL2;
  fallbackTitle: string = '';

  constructor(types: Array<userAuth.UserAuthType>, level: userAuth.AuthTrustLevel, fallbackTitle: string = '') {
    this.types = types;
    this.level = level;
    this.fallbackTitle = fallbackTitle;
  }
}

class BiometricResultError extends Error {
  resultCode: number;

  constructor(message: string, resultCode: number) {
    super(message);
    this.resultCode = resultCode;
  }
}

function isAuthAvailable(authType: userAuth.UserAuthType, level: userAuth.AuthTrustLevel): boolean {
  try {
    userAuth.getAvailableStatus(authType, level);
    return true;
  } catch (_e) {
    return false;
  }
}

export function logBiometricCapabilities(): void {
  const levels: Array<[string, userAuth.AuthTrustLevel]> = [
    ['ATL4', userAuth.AuthTrustLevel.ATL4],
    ['ATL3', userAuth.AuthTrustLevel.ATL3],
    ['ATL2', userAuth.AuthTrustLevel.ATL2],
    ['ATL1', userAuth.AuthTrustLevel.ATL1]
  ];
  const types: Array<[string, userAuth.UserAuthType]> = [
    ['FACE', userAuth.UserAuthType.FACE],
    ['FP', userAuth.UserAuthType.FINGERPRINT],
    ['PIN', userAuth.UserAuthType.PIN]
  ];
  const summary: Array<string> = [];
  for (let i = 0; i < types.length; i++) {
    const supported: Array<string> = [];
    for (let j = 0; j < levels.length; j++) {
      if (isAuthAvailable(types[i][1], levels[j][1])) {
        supported.push(levels[j][0]);
      }
    }
    summary.push(`${types[i][0]}=[${supported.join(',')}]`);
  }
  hilog.info(DOMAIN, 'Domikia', 'biometricCapabilities: %{public}s', summary.join(' '));
}

function probeAvailableTypes(level: userAuth.AuthTrustLevel, order: Array<userAuth.UserAuthType>): Array<userAuth.UserAuthType> {
  const out: Array<userAuth.UserAuthType> = [];
  for (let i = 0; i < order.length; i++) {
    if (isAuthAvailable(order[i], level)) {
      out.push(order[i]);
    }
  }
  return out;
}

function sameTypeList(a: Array<userAuth.UserAuthType>, b: Array<userAuth.UserAuthType>): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

function appendPlanUnique(plans: Array<BiometricAuthPlan>, candidate: BiometricAuthPlan): void {
  if (candidate.types.length === 0) {
    return;
  }
  for (let i = 0; i < plans.length; i++) {
    if (plans[i].level === candidate.level && sameTypeList(plans[i].types, candidate.types)) {
      return;
    }
  }
  plans.push(candidate);
}

function resolveBiometricCandidates(): Array<BiometricAuthPlan> {
  const atl4Types = probeAvailableTypes(userAuth.AuthTrustLevel.ATL4, [
    userAuth.UserAuthType.FACE,
    userAuth.UserAuthType.FINGERPRINT
  ]);
  const atl3Types = probeAvailableTypes(userAuth.AuthTrustLevel.ATL3, [
    userAuth.UserAuthType.FINGERPRINT,
    userAuth.UserAuthType.FACE
  ]);

  const plans: Array<BiometricAuthPlan> = [];
  if (atl4Types.length === 2) {
    appendPlanUnique(plans, new BiometricAuthPlan([
      userAuth.UserAuthType.FACE,
      userAuth.UserAuthType.FINGERPRINT
    ], userAuth.AuthTrustLevel.ATL4));
    appendPlanUnique(plans, new BiometricAuthPlan([userAuth.UserAuthType.FINGERPRINT], userAuth.AuthTrustLevel.ATL4, '请使用指纹完成硬件密钥确认'));
    appendPlanUnique(plans, new BiometricAuthPlan([userAuth.UserAuthType.FACE], userAuth.AuthTrustLevel.ATL4, '请使用人脸完成硬件密钥确认'));
  } else if (atl4Types.length === 1) {
    const onlyFp4 = atl4Types[0] === userAuth.UserAuthType.FINGERPRINT;
    appendPlanUnique(plans, new BiometricAuthPlan(atl4Types, userAuth.AuthTrustLevel.ATL4, onlyFp4 ? '请使用指纹完成硬件密钥确认' : '请使用人脸完成硬件密钥确认'));
  }

  if (atl3Types.length === 2) {
    appendPlanUnique(plans, new BiometricAuthPlan([
      userAuth.UserAuthType.FACE,
      userAuth.UserAuthType.FINGERPRINT
    ], userAuth.AuthTrustLevel.ATL3));
    appendPlanUnique(plans, new BiometricAuthPlan([userAuth.UserAuthType.FINGERPRINT], userAuth.AuthTrustLevel.ATL3, '请使用指纹完成硬件密钥确认'));
    appendPlanUnique(plans, new BiometricAuthPlan([userAuth.UserAuthType.FACE], userAuth.AuthTrustLevel.ATL3, '请使用人脸完成硬件密钥确认'));
  } else if (atl3Types.length === 1) {
    const onlyFp3 = atl3Types[0] === userAuth.UserAuthType.FINGERPRINT;
    appendPlanUnique(plans, new BiometricAuthPlan(atl3Types, userAuth.AuthTrustLevel.ATL3, onlyFp3 ? '请使用指纹完成硬件密钥确认' : '请使用人脸完成硬件密钥确认'));
  }
  return plans;
}

function mapUserAuthErrorMessage(code: number): string {
  if (code === 401) {
    return '系统生物识别参数不受支持 (401)';
  }
  if (code === userAuth.UserAuthResultCode.FAIL) {
    return '人脸或指纹比对未通过，请重试';
  }
  if (code === userAuth.UserAuthResultCode.CANCELED || code === userAuth.UserAuthResultCode.CANCELED_FROM_WIDGET) {
    return '已取消系统生物识别确认';
  }
  if (code === userAuth.UserAuthResultCode.TIMEOUT) {
    return '生物识别超时，请重试';
  }
  if (code === userAuth.UserAuthResultCode.TYPE_NOT_SUPPORT) {
    return '当前设备不支持所选生物识别方式';
  }
  if (code === userAuth.UserAuthResultCode.TRUST_LEVEL_NOT_SUPPORT) {
    return '当前生物识别安全等级不满足要求';
  }
  if (code === userAuth.UserAuthResultCode.BUSY) {
    return '系统生物识别正忙，请稍后重试';
  }
  if (code === userAuth.UserAuthResultCode.LOCKED) {
    return '生物识别已锁定，请先用锁屏密码解锁后再试';
  }
  if (code === userAuth.UserAuthResultCode.NOT_ENROLLED) {
    return '设备未录入系统人脸或指纹，已拒绝高危签名';
  }
  if (code === userAuth.UserAuthResultCode.GENERAL_ERROR) {
    return '系统生物识别服务异常，请稍后重试';
  }
  return `系统生物识别未通过 (${code})`;
}

async function requestBiometricToken(
  challenge: Uint8Array,
  title: string,
  authTypes: Array<userAuth.UserAuthType>,
  trustLevel: userAuth.AuthTrustLevel
): Promise<Uint8Array> {
  hilog.info(DOMAIN, 'Domikia', 'userAuth start: types=[%{public}s] atl=%{public}d', authTypes.join(','), trustLevel);
  const authParam: userAuth.AuthParam = {
    challenge: challenge,
    authType: authTypes,
    authTrustLevel: trustLevel
  };
  const widgetParam: userAuth.WidgetParam = {
    title: title.length > 0 ? title : '系统人脸/指纹高危操作确认'
  };
  const authInstance = userAuth.getUserAuthInstance(authParam, widgetParam);
  return await new Promise<Uint8Array>((resolve, reject) => {
    let settled = false;
    const cb: userAuth.IAuthCallback = {
      onResult: (result: userAuth.UserAuthResult) => {
        if (settled) {
          return;
        }
        settled = true;
        try {
          authInstance.off('result', cb);
        } catch (_e) {
        }
        hilog.info(
          DOMAIN,
          'Domikia',
          'userAuth result=%{public}d authType=%{public}d tokenLen=%{public}d',
          result.result,
          result.authType ?? -1,
          result.token !== undefined ? result.token.length : 0
        );
        if (result.result === userAuth.UserAuthResultCode.SUCCESS && result.token !== undefined && result.token.length > 0) {
          if (result.authType === userAuth.UserAuthType.PIN) {
            reject(new BiometricResultError('高危硬件密钥需使用人脸或指纹确认，请勿仅使用锁屏密码', userAuth.UserAuthResultCode.FAIL));
            return;
          }
          resolve(result.token);
          return;
        }
        reject(new BiometricResultError(mapUserAuthErrorMessage(result.result), result.result));
      }
    };
    try {
      authInstance.on('result', cb);
      authInstance.start();
    } catch (err) {
      if (!settled) {
        settled = true;
        try {
          authInstance.off('result', cb);
        } catch (_e) {
        }
        reject(err as Error);
      }
    }
  });
}

async function signOnceWithPlan(
  msgBytes: Uint8Array,
  authTitle: string,
  plan: BiometricAuthPlan
): Promise<Uint8Array> {
  const signProps = buildSignProperties();
  const initOpts: huks.HuksOptions = { properties: signProps };
  const sess = await huks.initSession(BIO_ACTION_KEY_ALIAS, initOpts);
  let finished = false;
  try {
    if (sess.challenge === undefined || sess.challenge.length === 0) {
      throw new Error('HUKS 未返回生物识别会话挑战');
    }
    const effectiveTitle = plan.fallbackTitle.length > 0 ? plan.fallbackTitle : authTitle;
    const authToken = await requestBiometricToken(sess.challenge, effectiveTitle, plan.types, plan.level);
    const finishProps: Array<huks.HuksParam> = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_ECC },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_ECC_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_SIGN },
      { tag: huks.HuksTag.HUKS_TAG_DIGEST, value: huks.HuksKeyDigest.HUKS_DIGEST_SHA256 },
      { tag: huks.HuksTag.HUKS_TAG_AUTH_TOKEN, value: authToken }
    ];
    const finishOpts: huks.HuksOptions = { properties: finishProps, inData: msgBytes };
    const fin = await huks.finishSession(sess.handle, finishOpts);
    finished = true;
    if (fin.outData === undefined || fin.outData.length === 0) {
      throw new Error('HUKS 生物识别签名输出为空');
    }
    return fin.outData;
  } catch (err) {
    if (!finished) {
      const abortOpts: huks.HuksOptions = { properties: [] };
      await huks.abortSession(sess.handle, abortOpts).catch(() => {});
    }
    throw err as Error;
  }
}

export async function signWithBioActionKey(
  msgBytes: Uint8Array,
  authTitle: string,
  allowCreate: boolean = false
): Promise<Uint8Array> {
  if (allowCreate) {
    await ensureKeyPair(BIO_ACTION_KEY_ALIAS, true);
  } else {
    const exists = await huks.hasKeyItem(BIO_ACTION_KEY_ALIAS, { properties: [] });
    if (!exists) {
      throw new Error('人脸/指纹高危密钥已失效或变更，请前往设置取消配对后重新配对');
    }
  }
  const plans = resolveBiometricCandidates();
  if (plans.length === 0) {
    throw new Error('设备未启用或未录入可用的人脸或指纹生物识别');
  }
  let lastErr: Error | undefined = undefined;
  for (let i = 0; i < plans.length; i++) {
    try {
      return await signOnceWithPlan(msgBytes, authTitle, plans[i]);
    } catch (err) {
      lastErr = err as Error;
      if (err instanceof BiometricResultError) {
        const stopCodes = [
          userAuth.UserAuthResultCode.CANCELED,
          userAuth.UserAuthResultCode.CANCELED_FROM_WIDGET,
          userAuth.UserAuthResultCode.LOCKED,
          userAuth.UserAuthResultCode.TIMEOUT,
          userAuth.UserAuthResultCode.FAIL,
          userAuth.UserAuthResultCode.NOT_ENROLLED
        ];
        if (stopCodes.indexOf(err.resultCode) >= 0) {
          throw err;
        }
      }
      hilog.warn(DOMAIN, 'Domikia', 'signWithBioActionKey plan %{public}d failed: %{public}s', i, lastErr.message);
    }
  }
  throw lastErr ?? new Error('系统生物识别签名失败');
}

export async function signWithHuks(alias: string, msgBytes: Uint8Array): Promise<Uint8Array> {
  await ensureKeyPair(alias);
  const signProps = buildSignProperties();
  const initOpts: huks.HuksOptions = { properties: signProps };
  const sess = await huks.initSession(alias, initOpts);
  try {
    const finishOpts: huks.HuksOptions = { properties: signProps, inData: msgBytes };
    const fin = await huks.finishSession(sess.handle, finishOpts);
    if (fin.outData === undefined || fin.outData.length === 0) {
      throw new Error(`HUKS finishSession empty for ${alias}`);
    }
    return fin.outData;
  } catch (err) {
    const abortOpts: huks.HuksOptions = { properties: [] };
    await huks.abortSession(sess.handle, abortOpts).catch(() => {});
    throw err as Error;
  }
}

function parseP256Jwk(pubBytes: Uint8Array): P256JWK {
  let xBytes: Uint8Array | undefined = undefined;
  let yBytes: Uint8Array | undefined = undefined;

  if (pubBytes.length === 64) {
    xBytes = pubBytes.slice(0, 32);
    yBytes = pubBytes.slice(32, 64);
  } else if (pubBytes.length === 65 && pubBytes[0] === 0x04) {
    xBytes = pubBytes.slice(1, 33);
    yBytes = pubBytes.slice(33, 65);
  } else if (pubBytes.length >= 91 && pubBytes[pubBytes.length - 65] === 0x04) {
    const start = pubBytes.length - 64;
    xBytes = pubBytes.slice(start, start + 32);
    yBytes = pubBytes.slice(start + 32, start + 64);
  } else {
    throw new Error(`Unsupported EC P-256 public key length: ${pubBytes.length}`);
  }

  const jwk = new P256JWK();
  jwk.x = base64UrlEncode(xBytes);
  jwk.y = base64UrlEncode(yBytes);
  return jwk;
}

function copyTrimmedIntTo32(src: Uint8Array, dst: Uint8Array, dstOffset: number): void {
  let start = 0;
  while (start < src.length && src[start] === 0x00) {
    start++;
  }
  const sigBytes = src.slice(start);
  if (sigBytes.length > 32) {
    throw new Error('ECDSA integer component exceeds 32 bytes');
  }
  const pad = 32 - sigBytes.length;
  for (let i = 0; i < sigBytes.length; i++) {
    dst[dstOffset + pad + i] = sigBytes[i];
  }
}

export function derToP1363(sig: Uint8Array): Uint8Array {
  if (sig.length === 64) {
    return sig;
  }
  if (sig.length < 8 || sig[0] !== 0x30) {
    throw new Error('Unexpected ECDSA signature format');
  }
  let idx = 2;
  if ((sig[1] & 0x80) !== 0) {
    const lenBytes = sig[1] & 0x7f;
    idx = 2 + lenBytes;
  }
  if (sig[idx] !== 0x02) {
    throw new Error('Invalid ASN.1 integer tag for R');
  }
  const rLen = sig[idx + 1];
  const rStart = idx + 2;
  const rSlice = sig.slice(rStart, rStart + rLen);
  const sTagIdx = rStart + rLen;
  if (sig[sTagIdx] !== 0x02) {
    throw new Error('Invalid ASN.1 integer tag for S');
  }
  const sLen = sig[sTagIdx + 1];
  const sStart = sTagIdx + 2;
  const sSlice = sig.slice(sStart, sStart + sLen);

  const out = new Uint8Array(64);
  copyTrimmedIntTo32(rSlice, out, 0);
  copyTrimmedIntTo32(sSlice, out, 32);
  return out;
}

export async function buildDPoPProof(method: string, fullUrl: string, accessToken: string): Promise<string> {
  const pubBytes = await exportPublicKeyBytes(SESSION_KEY_ALIAS);
  const jwk = parseP256Jwk(pubBytes);
  const jwkObj: Record<string, string> = {
    'kty': jwk.kty,
    'crv': jwk.crv,
    'x': jwk.x,
    'y': jwk.y
  };
  const hdrJson = JSON.stringify({
    'typ': 'dpop+jwt',
    'alg': 'ES256',
    'jwk': jwkObj
  });
  const jti = randomBase64Url(12);
  const iat = Math.floor(Date.now() / 1000);
  const htu = fullUrl.split('#')[0].split('?')[0];
  const pldObj: Record<string, string | number> = {
    'jti': jti,
    'htm': method.toUpperCase(),
    'htu': htu,
    'iat': iat
  };
  if (accessToken.length > 0) {
    pldObj['ath'] = base64UrlEncode(sha256Bytes(utf8Encode(accessToken)));
  }
  const pldJson = JSON.stringify(pldObj);

  const signingInput = `${base64UrlEncode(utf8Encode(hdrJson))}.${base64UrlEncode(utf8Encode(pldJson))}`;
  const rawSig = await signWithHuks(SESSION_KEY_ALIAS, utf8Encode(signingInput));
  const p1363Sig = derToP1363(rawSig);
  return `${signingInput}.${base64UrlEncode(p1363Sig)}`;
}

export async function signL3Challenge(
  challengeId: string,
  deviceId: string,
  resourceId: string,
  actionId: string,
  paramsHash: string,
  expectedControlRev: number,
  plugCycleId: string,
  idemKey: string,
  nonce: string,
  authTitle: string = '系统人脸/指纹高危控车确认'
): Promise<string> {
  const canonical = `domikia-l3-v1\n${challengeId}\n${deviceId}\n${resourceId}\n${actionId}\n${paramsHash}\n${expectedControlRev}\n${plugCycleId}\n${idemKey}\n${nonce}`;
  const rawSig = await signWithBioActionKey(utf8Encode(canonical), authTitle, false);
  return base64UrlEncode(derToP1363(rawSig));
}

export async function signActionKeyRotation(
  challengeId: string,
  deviceId: string,
  newPubHash: string,
  oldKeyVersion: number,
  nonce: string,
  expiresAt: number,
  enrolledPubHash: string = '',
  allowLegacyOldKey: boolean = false,
  authTitle: string = '激活人脸/指纹高危控车密钥'
): Promise<RotationSignatures> {
  const canonical = `domikia-action-key-rotate-v1\nrotate\n${challengeId}\n${deviceId}\n${newPubHash}\n${oldKeyVersion}\n${nonce}\n${expiresAt}`;
  const msgBytes = utf8Encode(canonical);
  let oldRaw: Uint8Array;
  let newRaw: Uint8Array;
  const existingBioHash = await existingBioActionPubHashHex();
  if (enrolledPubHash.length > 0 && existingBioHash.length > 0 && enrolledPubHash === existingBioHash) {
    newRaw = await signWithBioActionKey(msgBytes, authTitle, false);
    oldRaw = newRaw;
  } else if (allowLegacyOldKey) {
    const hasLegacy = await huks.hasKeyItem(ACTION_KEY_ALIAS, { properties: [] });
    if (!hasLegacy) {
      throw new Error('未找到原确认密钥，请前往设置取消配对后重新配对');
    }
    newRaw = await signWithBioActionKey(msgBytes, authTitle, true);
    oldRaw = await signWithHuks(ACTION_KEY_ALIAS, msgBytes);
  } else {
    throw new Error('已绑定的人脸/指纹高危密钥已失效或变更，禁止降级替换，请重新配对设备');
  }
  const out = new RotationSignatures();
  out.oldSignature = base64UrlEncode(derToP1363(oldRaw));
  out.newSignature = base64UrlEncode(derToP1363(newRaw));
  return out;
}

function canonicalizeJsonValue(val: Object): Object {
  if (Array.isArray(val)) {
    const arr = val as Array<Object>;
    const out: Array<Object> = [];
    for (let i = 0; i < arr.length; i++) {
      out.push(arr[i] !== null && typeof arr[i] === 'object' ? canonicalizeJsonValue(arr[i]) : arr[i]);
    }
    return out;
  }
  if (typeof val === 'object' && val !== null) {
    const src = val as Record<string, Object>;
    const keys = Object.keys(src).sort();
    const out: Record<string, Object> = {};
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const child = src[k];
      out[k] = child !== null && typeof child === 'object' ? canonicalizeJsonValue(child) : child;
    }
    return out;
  }
  return val;
}

export function canonicalParamsSha256Hex(paramsJson: string): string {
  const trimmed = paramsJson.trim();
  let canonical = trimmed.length === 0 || trimmed === '{}' ? '{}' : trimmed;
  if (canonical !== '{}') {
    try {
      const parsed = JSON.parse(trimmed) as Object;
      if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed) && Object.keys(parsed as Record<string, Object>).length === 0) {
        canonical = '{}';
      } else {
        canonical = JSON.stringify(canonicalizeJsonValue(parsed));
      }
    } catch (_e) {
      canonical = trimmed;
    }
  }
  const digest = sha256Bytes(utf8Encode(canonical));
  let hex = '';
  for (let i = 0; i < digest.length; i++) {
    hex += digest[i].toString(16).padStart(2, '0');
  }
  return hex;
}

export function hasControlNewline(values: Array<string>): boolean {
  for (let i = 0; i < values.length; i++) {
    if (values[i].indexOf('\n') >= 0 || values[i].indexOf('\r') >= 0) {
      return true;
    }
  }
  return false;
}
