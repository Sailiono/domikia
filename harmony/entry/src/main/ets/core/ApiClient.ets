import { http, webSocket } from '@kit.NetworkKit';
import { buildDPoPProof, ensureAndExportDeviceKeys } from './CryptoHuks';
import { EndpointManager } from './EndpointManager';
import {
  asRecord,
  boolVal,
  ChallengeResult,
  CommandResult,
  numVal,
  strVal
} from './Models';

export class HttpResp {
  status: number = 0;
  body: string = '';
}

export class PairOutcome {
  deviceId: string = '';
  accessToken: string = '';
  refreshToken: string = '';
  actionKeyPolicy: string = 'legacy';
  actionKeyVersion: number = 1;
}

export class ActionKeyStatus {
  deviceId: string = '';
  actionKeyVersion: number = 1;
  actionKeyPolicy: string = 'legacy';
  actionPubHash: string = '';
}

export class ActionKeyChallengeResult {
  challengeId: string = '';
  nonce: string = '';
  expiresAt: number = 0;
  oldKeyVersion: number = 1;
  newPubHash: string = '';
}

export class RefreshOutcome {
  accessToken: string = '';
  refreshToken: string = '';
}

export class ApiError extends Error {
  status: number;
  code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export interface StreamListener {
  onFrame(frameText: string): void;
  onStatusChange(connected: boolean): void;
}

export class LiveFence {
  modeEpoch: number = 0;
  pairEpoch: number = 0;

  constructor(modeEpoch: number, pairEpoch: number) {
    this.modeEpoch = modeEpoch;
    this.pairEpoch = pairEpoch;
  }
}

export class ApiClient {
  private accessToken: string = '';
  private refreshToken: string = '';
  private demoBlocked: boolean = false;
  private modeEpoch: number = 0;
  private pairEpoch: number = 0;
  private pairedOrigin: string = '';
  private allowInsecureLanHttp: boolean = false;
  private refreshHandler: (() => Promise<boolean>) | undefined = undefined;

  setTokens(access: string, refresh: string): void {
    this.accessToken = access;
    this.refreshToken = refresh;
  }

  syncTransportGate(
    demoBlocked: boolean,
    modeEpoch: number,
    pairEpoch: number,
    pairedOrigin: string = '',
    allowInsecureLanHttp: boolean = false
  ): void {
    this.demoBlocked = demoBlocked;
    this.modeEpoch = modeEpoch;
    this.pairEpoch = pairEpoch;
    this.pairedOrigin = pairedOrigin;
    this.allowInsecureLanHttp = allowInsecureLanHttp;
  }

  private assertTransportPolicy(fullUrl: string, requirePairedOrigin: boolean, pairingStrict: boolean = false): void {
    const res = pairingStrict
      ? EndpointManager.validatePairingTransport(fullUrl)
      : EndpointManager.validateRequestTransport(fullUrl, this.allowInsecureLanHttp);
    if (!res.ok) {
      throw new ApiError(0, 'insecure_transport', res.error.length > 0 ? res.error : '不安全的网关传输协议');
    }
    if (requirePairedOrigin && (this.pairedOrigin.length === 0 || res.origin !== this.pairedOrigin)) {
      throw new ApiError(0, 'origin_mismatch', '当前网关来源未绑定或与已配对来源不一致，请重新配对');
    }
  }

  currentLiveFence(): LiveFence {
    return new LiveFence(this.modeEpoch, this.pairEpoch);
  }

  private assertLiveFence(fence?: LiveFence): void {
    if (this.demoBlocked || this.accessToken.length === 0) {
      throw new ApiError(0, 'demo_mode_aborted', '已切换为演示模式或未配对，已取消本次请求');
    }
    if (fence !== undefined && (this.modeEpoch !== fence.modeEpoch || this.pairEpoch !== fence.pairEpoch)) {
      throw new ApiError(0, 'demo_mode_aborted', '会话状态已变更，已取消本次请求');
    }
  }

  private assertFenceForMode(mode: string, fence?: LiveFence): void {
    if (mode === 'auth') {
      this.assertLiveFence(fence);
      return;
    }
    if (mode === 'pair') {
      if (this.demoBlocked) {
        throw new ApiError(0, 'demo_mode_aborted', '已切换为演示模式，已取消配对');
      }
      if (fence !== undefined && (this.modeEpoch !== fence.modeEpoch || this.pairEpoch !== fence.pairEpoch)) {
        throw new ApiError(0, 'demo_mode_aborted', '会话状态已变更，已取消配对');
      }
      return;
    }
    if (mode === 'refresh') {
      if (this.demoBlocked) {
        throw new ApiError(0, 'demo_mode_aborted', '已切换为演示模式，已取消令牌刷新');
      }
      if (fence !== undefined && (this.modeEpoch !== fence.modeEpoch || this.pairEpoch !== fence.pairEpoch)) {
        throw new ApiError(0, 'demo_mode_aborted', '配对状态已变更，已取消令牌刷新');
      }
    }
  }

  setRefreshHandler(handler: () => Promise<boolean>): void {
    this.refreshHandler = handler;
  }

  private async requestRaw(
    method: http.RequestMethod,
    methodName: string,
    fullUrl: string,
    bodyStr: string,
    withAuth: boolean,
    timeoutMs: number,
    liveFence?: LiveFence,
    requirePairedOrigin: boolean = false,
    fenceMode: string = 'none',
    pairingStrict: boolean = false
  ): Promise<HttpResp> {
    const effMode = withAuth ? 'auth' : fenceMode;
    this.assertTransportPolicy(fullUrl, withAuth || requirePairedOrigin, pairingStrict);
    this.assertFenceForMode(effMode, liveFence);
    const tok = withAuth ? this.accessToken : '';
    const proof = await buildDPoPProof(methodName, fullUrl, tok);
    this.assertTransportPolicy(fullUrl, withAuth || requirePairedOrigin, pairingStrict);
    this.assertFenceForMode(effMode, liveFence);
    const client = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json',
        'DPoP': proof
      };
      if (bodyStr.length > 0) {
        headers['Content-Type'] = 'application/json';
      }
      if (withAuth && tok.length > 0) {
        headers['Authorization'] = `DPoP ${tok}`;
      }
      const opts: http.HttpRequestOptions = {
        method: method,
        header: headers,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        maxRedirects: 0,
        expectDataType: http.HttpDataType.STRING
      };
      if (bodyStr.length > 0) {
        opts.extraData = bodyStr;
      }
      const resp = await client.request(fullUrl, opts);
      const out = new HttpResp();
      out.status = resp.responseCode;
      out.body = typeof resp.result === 'string' ? resp.result : `${resp.result}`;
      return out;
    } finally {
      client.destroy();
    }
  }

  private parseApiError(status: number, body: string): ApiError {
    try {
      const rec = asRecord(JSON.parse(body) as Object);
      const code = strVal(rec, 'code', `http_${status}`);
      const msg = strVal(rec, 'error', `请求失败 (${status})`);
      return new ApiError(status, code, msg);
    } catch (_e) {
      return new ApiError(status, `http_${status}`, `请求失败 (${status})`);
    }
  }

  async authedRequest(
    method: http.RequestMethod,
    methodName: string,
    fullUrl: string,
    bodyStr: string = '',
    timeoutMs: number = 8000,
    liveFence?: LiveFence
  ): Promise<string> {
    const fence = liveFence ?? this.currentLiveFence();
    let resp = await this.requestRaw(method, methodName, fullUrl, bodyStr, true, timeoutMs, fence);
    if (resp.status === 401 && this.refreshHandler !== undefined) {
      const authErr = this.parseApiError(resp.status, resp.body);
      if (authErr.code === 'invalid_token' || authErr.code === 'unauthorized') {
        this.assertLiveFence(fence);
        const ok = await this.refreshHandler();
        this.assertLiveFence(fence);
        if (ok) {
          resp = await this.requestRaw(method, methodName, fullUrl, bodyStr, true, timeoutMs, fence);
        }
      }
    }
    if (resp.status < 200 || resp.status >= 300) {
      throw this.parseApiError(resp.status, resp.body);
    }
    return resp.body;
  }

  async pair(baseUrl: string, code: string, deviceName: string, liveFence?: LiveFence): Promise<PairOutcome> {
    const fence = liveFence ?? this.currentLiveFence();
    this.assertTransportPolicy(`${baseUrl}/v1/pair`, false, true);
    this.assertFenceForMode('pair', fence);
    const keys = await ensureAndExportDeviceKeys();
    const pairBody: Record<string, string> = {
      'code': code.trim(),
      'name': deviceName.trim(),
      'platform': 'harmony',
      'sessionPub': keys.sessionPubBase64,
      'actionPub': keys.actionPubBase64,
      'actionKeyPolicy': keys.actionKeyPolicy
    };
    const payload = JSON.stringify(pairBody);
    const resp = await this.requestRaw(
      http.RequestMethod.POST,
      'POST',
      `${baseUrl}/v1/pair`,
      payload,
      false,
      8000,
      fence,
      false,
      'pair',
      true
    );
    if (resp.status < 200 || resp.status >= 300) {
      throw this.parseApiError(resp.status, resp.body);
    }
    const rec = asRecord(JSON.parse(resp.body) as Object);
    const dev = asRecord(rec !== undefined ? rec['device'] : undefined);
    const out = new PairOutcome();
    out.deviceId = strVal(dev, 'deviceId', '');
    out.accessToken = strVal(rec, 'accessToken', '');
    out.refreshToken = strVal(rec, 'refreshToken', '');
    out.actionKeyPolicy = strVal(dev, 'actionKeyPolicy', keys.actionKeyPolicy);
    out.actionKeyVersion = numVal(dev, 'actionKeyVersion', 1);
    if (out.deviceId.length === 0 || out.accessToken.length === 0) {
      throw new ApiError(500, 'bad_pair_response', '服务端返回配对信息不完整');
    }
    return out;
  }

  async fetchActionKeyStatus(baseUrl: string, liveFence?: LiveFence): Promise<ActionKeyStatus> {
    const raw = await this.authedRequest(http.RequestMethod.GET, 'GET', `${baseUrl}/v1/device/action-key`, '', 6000, liveFence);
    const rec = asRecord(JSON.parse(raw) as Object);
    const out = new ActionKeyStatus();
    out.deviceId = strVal(rec, 'deviceId', '');
    out.actionKeyVersion = numVal(rec, 'actionKeyVersion', 1);
    out.actionKeyPolicy = strVal(rec, 'actionKeyPolicy', 'legacy');
    out.actionPubHash = strVal(rec, 'actionPubHash', '');
    return out;
  }

  async requestActionKeyChallenge(baseUrl: string, newActionPub: string, liveFence?: LiveFence): Promise<ActionKeyChallengeResult> {
    const body = JSON.stringify({ 'newActionPub': newActionPub });
    const raw = await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/device/action-key/challenge`, body, 8000, liveFence);
    const rec = asRecord(JSON.parse(raw) as Object);
    const out = new ActionKeyChallengeResult();
    out.challengeId = strVal(rec, 'challengeId', '');
    out.nonce = strVal(rec, 'nonce', '');
    out.expiresAt = numVal(rec, 'expiresAt', 0);
    out.oldKeyVersion = numVal(rec, 'oldKeyVersion', 1);
    out.newPubHash = strVal(rec, 'newPubHash', '');
    return out;
  }

  async commitActionKeyRotation(
    baseUrl: string,
    challengeId: string,
    newActionPub: string,
    oldSignature: string,
    newSignature: string,
    liveFence?: LiveFence
  ): Promise<ActionKeyStatus> {
    const body = JSON.stringify({
      'challengeId': challengeId,
      'newActionPub': newActionPub,
      'actionKeyPolicy': 'biometric_v2',
      'oldSignature': oldSignature,
      'newSignature': newSignature
    });
    const raw = await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/device/action-key`, body, 10000, liveFence);
    const rec = asRecord(JSON.parse(raw) as Object);
    const out = new ActionKeyStatus();
    out.deviceId = strVal(rec, 'deviceId', '');
    out.actionKeyVersion = numVal(rec, 'actionKeyVersion', 2);
    out.actionKeyPolicy = strVal(rec, 'actionKeyPolicy', 'biometric_v2');
    out.actionPubHash = strVal(rec, 'actionPubHash', '');
    return out;
  }

  async refresh(baseUrl: string, currentRefreshToken: string, liveFence?: LiveFence): Promise<RefreshOutcome> {
    const refBody: Record<string, string> = { 'refreshToken': currentRefreshToken };
    const payload = JSON.stringify(refBody);
    const fence = liveFence ?? this.currentLiveFence();
    const resp = await this.requestRaw(
      http.RequestMethod.POST,
      'POST',
      `${baseUrl}/v1/session/refresh`,
      payload,
      false,
      6000,
      fence,
      true,
      'refresh'
    );
    if (resp.status < 200 || resp.status >= 300) {
      throw this.parseApiError(resp.status, resp.body);
    }
    const rec = asRecord(JSON.parse(resp.body) as Object);
    const out = new RefreshOutcome();
    out.accessToken = strVal(rec, 'accessToken', '');
    out.refreshToken = strVal(rec, 'refreshToken', '');
    return out;
  }

  async fetchSnapshotRaw(baseUrl: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.GET, 'GET', `${baseUrl}/v1/snapshot`, '', 8000, liveFence);
  }

  async fetchMeterRaw(baseUrl: string, alias: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.GET, 'GET', `${baseUrl}/v1/meters/${alias}/series`, '', 8000, liveFence);
  }

  async fetchAutomationsRaw(baseUrl: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.GET, 'GET', `${baseUrl}/v1/automations`, '', 8000, liveFence);
  }

  async createAutomationRaw(baseUrl: string, payloadJson: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/automations`, payloadJson, 8000, liveFence);
  }

  async updateAutomationRaw(baseUrl: string, ruleId: string, payloadJson: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.PUT, 'PUT', `${baseUrl}/v1/automations/${encodeURIComponent(ruleId)}`, payloadJson, 8000, liveFence);
  }

  async deleteAutomationRaw(baseUrl: string, ruleId: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.DELETE, 'DELETE', `${baseUrl}/v1/automations/${encodeURIComponent(ruleId)}`, '', 8000, liveFence);
  }

  async toggleAutomationRaw(baseUrl: string, ruleId: string, enabled: boolean, liveFence?: LiveFence): Promise<string> {
    const body = JSON.stringify({ 'enabled': enabled });
    return await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/automations/${encodeURIComponent(ruleId)}/toggle`, body, 8000, liveFence);
  }

  async runAutomationRaw(baseUrl: string, ruleId: string, dryRun: boolean, liveFence?: LiveFence): Promise<string> {
    const body = JSON.stringify({ 'dryRun': dryRun });
    return await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/automations/${encodeURIComponent(ruleId)}/run`, body, 15000, liveFence);
  }

  private parseParamsObject(paramsJson: string): Record<string, Object> {
    const trimmed = paramsJson.trim();
    if (trimmed.length === 0 || trimmed === '{}') {
      return {};
    }
    try {
      const parsed = JSON.parse(trimmed) as Object;
      const rec = asRecord(parsed);
      if (rec === undefined) {
        throw new ApiError(0, 'invalid_params', '指令参数必须为 JSON 对象');
      }
      return rec;
    } catch (_e) {
      throw new ApiError(0, 'invalid_params', '指令参数格式无效');
    }
  }

  async requestChallenge(
    baseUrl: string,
    resourceId: string,
    actionId: string,
    paramsJson: string,
    expectedControlRev: number,
    plugCycleId: string,
    idemKey: string,
    liveFence?: LiveFence
  ): Promise<ChallengeResult> {
    const paramsObj = this.parseParamsObject(paramsJson);
    const reqObj: Record<string, Object> = {
      'resourceId': resourceId,
      'actionId': actionId,
      'params': paramsObj,
      'expectedControlRev': expectedControlRev,
      'plugCycleId': plugCycleId,
      'idempotencyKey': idemKey
    };
    const body = JSON.stringify(reqObj);
    const raw = await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/commands/challenge`, body, 8000, liveFence);
    const rec = asRecord(JSON.parse(raw) as Object);
    const out = new ChallengeResult();
    out.challengeId = strVal(rec, 'challengeId', '');
    out.nonce = strVal(rec, 'nonce', '');
    out.expiresAt = numVal(rec, 'expiresAt', 0);
    out.expectedControlRev = numVal(rec, 'expectedControlRev', 0);
    out.plugCycleId = strVal(rec, 'plugCycleId', '');
    out.paramsHash = strVal(rec, 'paramsHash', '');
    return out;
  }

  async executeCommand(
    baseUrl: string,
    resourceId: string,
    actionId: string,
    paramsJson: string,
    expectedControlRev: number,
    plugCycleId: string,
    idemKey: string,
    challengeId: string,
    actionSignature: string,
    requireSignature: boolean = false,
    liveFence?: LiveFence
  ): Promise<CommandResult> {
    if (requireSignature && (challengeId.length === 0 || actionSignature.length === 0)) {
      throw new ApiError(0, 'l3_signature_missing', '高危操作缺少有效生物识别签名');
    }
    const paramsObj = this.parseParamsObject(paramsJson);
    const reqObj: Record<string, Object> = {
      'resourceId': resourceId,
      'actionId': actionId,
      'params': paramsObj,
      'expectedControlRev': expectedControlRev,
      'plugCycleId': plugCycleId,
      'idempotencyKey': idemKey
    };
    if (challengeId.length > 0 && actionSignature.length > 0) {
      reqObj['challengeId'] = challengeId;
      reqObj['signature'] = actionSignature;
    }
    const body = JSON.stringify(reqObj);
    const raw = await this.authedRequest(http.RequestMethod.POST, 'POST', `${baseUrl}/v1/commands`, body, 15000, liveFence);
    const rec = asRecord(JSON.parse(raw) as Object);
    const out = new CommandResult();
    out.commandId = strVal(rec, 'commandId', '');
    out.resourceId = strVal(rec, 'resourceId', resourceId);
    out.actionId = strVal(rec, 'actionId', actionId);
    out.securityLevel = strVal(rec, 'securityLevel', 'L1');
    out.status = strVal(rec, 'status', '');
    out.message = strVal(rec, 'message', '');
    out.controlRev = numVal(rec, 'controlRev', expectedControlRev);
    return out;
  }

  async fetchModelsRaw(baseUrl: string, liveFence?: LiveFence): Promise<string> {
    return await this.authedRequest(http.RequestMethod.GET, 'GET', `${baseUrl}/v1/models`, '', 8000, liveFence);
  }

  async downloadModelAssetBytes(
    baseUrl: string,
    modelId: string,
    platform: string = 'harmony',
    liveFence?: LiveFence
  ): Promise<ArrayBuffer> {
    const fence = liveFence ?? this.currentLiveFence();
    this.assertLiveFence(fence);
    const fullUrl = `${baseUrl}/v1/models/${encodeURIComponent(modelId)}/asset?platform=${encodeURIComponent(platform)}`;
    let tok = this.accessToken;
    let proof = await buildDPoPProof('GET', fullUrl, tok);
    let resp = await this.requestBytesOnce(fullUrl, tok, proof, fence);
    if (resp.responseCode === 401 && this.refreshHandler !== undefined) {
      this.assertLiveFence(fence);
      const ok = await this.refreshHandler();
      this.assertLiveFence(fence);
      if (ok) {
        tok = this.accessToken;
        proof = await buildDPoPProof('GET', fullUrl, tok);
        resp = await this.requestBytesOnce(fullUrl, tok, proof, fence);
      }
    }
    if (resp.responseCode < 200 || resp.responseCode >= 300 || !(resp.result instanceof ArrayBuffer)) {
      throw new ApiError(resp.responseCode, `http_${resp.responseCode}`, `模型下载失败 (${resp.responseCode})`);
    }
    return resp.result as ArrayBuffer;
  }

  private async requestBytesOnce(fullUrl: string, tok: string, proof: string, liveFence?: LiveFence): Promise<http.HttpResponse> {
    const maxAssetBytes = 64 * 1024 * 1024;
    this.assertTransportPolicy(fullUrl, true);
    this.assertLiveFence(liveFence);
    const client = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'DPoP': proof,
        'Authorization': `DPoP ${tok}`
      };
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 30000,
        maxRedirects: 0,
        maxLimit: maxAssetBytes,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      const resp = await client.request(fullUrl, opts);
      const hdrRec = asRecord(resp.header);
      if (hdrRec !== undefined) {
        const hdrKeys = Object.keys(hdrRec);
        for (let i = 0; i < hdrKeys.length; i++) {
          if (hdrKeys[i].toLowerCase() === 'content-length') {
            const len = Number(hdrRec[hdrKeys[i]]);
            if (Number.isFinite(len) && len > maxAssetBytes) {
              throw new ApiError(413, 'asset_too_large', '模型文件超过 64MB 安全限制');
            }
          }
        }
      }
      if (resp.result instanceof ArrayBuffer && resp.result.byteLength > maxAssetBytes) {
        throw new ApiError(413, 'asset_too_large', '模型文件超过 64MB 安全限制');
      }
      return resp;
    } finally {
      client.destroy();
    }
  }

  async openStream(wsUrl: string, httpAuthUrl: string, listener: StreamListener, liveFence?: LiveFence): Promise<webSocket.WebSocket> {
    const fence = liveFence ?? this.currentLiveFence();
    this.assertLiveFence(fence);
    this.assertTransportPolicy(wsUrl, true);
    this.assertTransportPolicy(httpAuthUrl, true);
    const tok = this.accessToken;
    const proof = await buildDPoPProof('GET', httpAuthUrl, tok);
    this.assertLiveFence(fence);
    this.assertTransportPolicy(wsUrl, true);
    this.assertTransportPolicy(httpAuthUrl, true);
    const ws = webSocket.createWebSocket();
    ws.on('open', (_err, _val) => {
      listener.onStatusChange(true);
    });
    ws.on('message', (err, value) => {
      if (err === undefined && typeof value === 'string') {
        listener.onFrame(value);
      }
    });
    ws.on('close', (_err, _val) => {
      listener.onStatusChange(false);
    });
    ws.on('error', (_err) => {
      listener.onStatusChange(false);
    });
    const hdr: Record<string, string> = {
      'Authorization': `DPoP ${tok}`,
      'DPoP': proof
    };
    const wsOpts: webSocket.WebSocketRequestOptions = { header: hdr };
    await ws.connect(wsUrl, wsOpts);
    if (this.demoBlocked || this.modeEpoch !== fence.modeEpoch || this.pairEpoch !== fence.pairEpoch) {
      ws.close().catch(() => {});
      throw new ApiError(0, 'demo_mode_aborted', '会话状态已变更，已关闭实时连接');
    }
    return ws;
  }

  isSessionRevokedCode(code: string): boolean {
    return code === 'device_revoked' || code === 'token_reuse_revoked' || code === 'session_revoked' || code === 'refresh_failed';
  }

  parseOkBool(rec: Record<string, Object> | undefined): boolean {
    return boolVal(rec, 'ok', false);
  }
}
