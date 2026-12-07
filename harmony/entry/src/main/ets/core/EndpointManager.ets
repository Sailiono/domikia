import { http } from '@kit.NetworkKit';
import BuildProfile from 'BuildProfile';
import { PathProbeResult } from './Models';

export class GatewayValidationResult {
  ok: boolean = false;
  url: string = '';
  origin: string = '';
  error: string = '';
}

export class EndpointManager {
  static readonly DEFAULT_LAN_URL: string = 'https://domikia.local:8090';

  private currentBaseUrl: string = EndpointManager.DEFAULT_LAN_URL;
  private currentLabel: string = '探测中';
  private currentLatencyMs: number = 0;

  static isLoopbackHost(rawHost: string): boolean {
    const h = rawHost.toLowerCase();
    return h === 'localhost' || h === '127.0.0.1' || h === '::1';
  }

  static isPrivateLanHost(rawHost: string): boolean {
    const h = rawHost.toLowerCase();
    if (EndpointManager.isLoopbackHost(h)) {
      return true;
    }
    const parts = h.split('.');
    if (parts.length !== 4) {
      return false;
    }
    const nums: Array<number> = [];
    for (let i = 0; i < 4; i++) {
      if (!/^(0|[1-9]\d{0,2})$/.test(parts[i])) {
        return false;
      }
      const n = Number(parts[i]);
      if (n < 0 || n > 255) {
        return false;
      }
      nums.push(n);
    }
    if (nums[0] === 10) {
      return true;
    }
    if (nums[0] === 172 && nums[1] >= 16 && nums[1] <= 31) {
      return true;
    }
    if (nums[0] === 192 && nums[1] === 168) {
      return true;
    }
    if (nums[0] === 169 && nums[1] === 254) {
      return true;
    }
    return false;
  }

  private static parseAuthorityAndRest(raw: string, baseOnly: boolean, allowWs: boolean, allowInsecureLanHttp: boolean): GatewayValidationResult {
    const out = new GatewayValidationResult();
    const trimmed = raw.trim();
    if (trimmed.length === 0 || /[\s\x00-\x1f]/.test(trimmed)) {
      out.error = '无效网关地址';
      return out;
    }
    const schemeSep = trimmed.indexOf('://');
    if (schemeSep <= 0) {
      out.error = '无效网关地址';
      return out;
    }
    const rawScheme = trimmed.slice(0, schemeSep).toLowerCase();
    const afterScheme = trimmed.slice(schemeSep + 3);
    if (afterScheme.indexOf('#') >= 0) {
      out.error = '网关地址不能包含锚点';
      return out;
    }
    const slashIdx = afterScheme.indexOf('/');
    const queryIdx = afterScheme.indexOf('?');
    let authEnd = afterScheme.length;
    if (slashIdx >= 0 && slashIdx < authEnd) {
      authEnd = slashIdx;
    }
    if (queryIdx >= 0 && queryIdx < authEnd) {
      authEnd = queryIdx;
    }
    const authority = afterScheme.slice(0, authEnd);
    const rest = afterScheme.slice(authEnd);
    if (authority.length === 0 || authority.indexOf('@') >= 0) {
      out.error = '网关地址不能包含凭据';
      return out;
    }
    if (baseOnly) {
      if (queryIdx >= 0 || (rest.length > 0 && rest !== '/')) {
        out.error = '网关地址不能包含子路径或查询参数';
        return out;
      }
    }

    let host = '';
    let portStr = '';
    if (authority.startsWith('[')) {
      const closeBracket = authority.indexOf(']');
      if (closeBracket <= 1) {
        out.error = '无效 IPv6 主机格式';
        return out;
      }
      host = authority.slice(1, closeBracket).toLowerCase();
      const tail = authority.slice(closeBracket + 1);
      if (tail.length > 0) {
        if (!tail.startsWith(':')) {
          out.error = '无效端口格式';
          return out;
        }
        portStr = tail.slice(1);
      }
    } else {
      const colonIdx = authority.indexOf(':');
      if (colonIdx >= 0) {
        if (authority.indexOf(':', colonIdx + 1) >= 0) {
          out.error = '无效主机端口格式';
          return out;
        }
        host = authority.slice(0, colonIdx).toLowerCase();
        portStr = authority.slice(colonIdx + 1);
      } else {
        host = authority.toLowerCase();
      }
    }
    if (host.length === 0) {
      out.error = '无效主机名';
      return out;
    }
    if (authority.startsWith('[')) {
      if (!/^[0-9a-f:.]+$/.test(host)) {
        out.error = '无效 IPv6 主机字符';
        return out;
      }
    } else if (!/^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$/.test(host)) {
      out.error = '无效主机名格式';
      return out;
    }
    let portNum = 0;
    if (portStr.length > 0) {
      if (!/^\d{1,5}$/.test(portStr)) {
        out.error = '无效端口号';
        return out;
      }
      portNum = Number(portStr);
      if (portNum < 1 || portNum > 65535) {
        out.error = '端口号超出范围';
        return out;
      }
    }

    const effectiveAllowLan = BuildProfile.DEBUG && allowInsecureLanHttp;
    let normScheme = '';
    if (rawScheme === 'https' || (allowWs && rawScheme === 'wss')) {
      normScheme = 'https';
    } else if (rawScheme === 'http' || (allowWs && rawScheme === 'ws')) {
      if (!EndpointManager.isLoopbackHost(host) && !(effectiveAllowLan && EndpointManager.isPrivateLanHost(host))) {
        out.error = '已禁用非回环明文 HTTP；请使用 HTTPS';
        return out;
      }
      normScheme = 'http';
    } else {
      out.error = allowWs ? '仅支持 HTTPS / WSS 传输协议' : '仅支持 HTTPS 网关地址';
      return out;
    }

    const hostFmt = host.indexOf(':') >= 0 ? `[${host}]` : host;
    const isDefault = (normScheme === 'https' && portNum === 443) || (normScheme === 'http' && portNum === 80);
    const origin = (portNum > 0 && !isDefault) ? `${normScheme}://${hostFmt}:${portNum}` : `${normScheme}://${hostFmt}`;
    out.ok = true;
    out.origin = origin;
    out.url = origin;
    return out;
  }

  static validateAndNormalizeGatewayUrl(raw: string, allowInsecureLanHttp: boolean): GatewayValidationResult {
    return EndpointManager.parseAuthorityAndRest(raw, true, false, allowInsecureLanHttp);
  }

  static validateRequestTransport(fullUrl: string, allowInsecureLanHttp: boolean): GatewayValidationResult {
    return EndpointManager.parseAuthorityAndRest(fullUrl, false, true, allowInsecureLanHttp);
  }

  static validatePairingTransport(fullUrl: string): GatewayValidationResult {
    const res = EndpointManager.parseAuthorityAndRest(fullUrl, false, false, false);
    if (!res.ok) {
      return res;
    }
    if (res.origin.startsWith('http://')) {
      const after = res.origin.slice(7);
      const host = after.startsWith('[')
        ? after.slice(1, Math.max(1, after.indexOf(']'))).toLowerCase()
        : after.split(':')[0].toLowerCase();
      if (!BuildProfile.DEBUG || !EndpointManager.isLoopbackHost(host)) {
        const denied = new GatewayValidationResult();
        denied.error = BuildProfile.DEBUG
          ? '设备配对仅允许 HTTPS 或本机回环调试地址'
          : '设备配对仅允许 HTTPS 传输';
        return denied;
      }
    }
    return res;
  }

  getBaseUrl(): string {
    return this.currentBaseUrl;
  }

  getLabel(): string {
    return this.currentLabel;
  }

  getLatencyMs(): number {
    return this.currentLatencyMs;
  }

  buildWsUrl(baseUrl: string, query: string): string {
    const clean = baseUrl.endsWith('/') ? baseUrl.slice(0, baseUrl.length - 1) : baseUrl;
    if (clean.startsWith('https://')) {
      return `wss://${clean.slice(8)}/v1/stream${query}`;
    }
    if (clean.startsWith('http://')) {
      return `ws://${clean.slice(7)}/v1/stream${query}`;
    }
    return `wss://${clean}/v1/stream${query}`;
  }

  private async probeSingle(
    id: string,
    label: string,
    rawBaseUrl: string,
    timeoutMs: number,
    allowInsecureLanHttp: boolean
  ): Promise<PathProbeResult> {
    const res = new PathProbeResult();
    res.id = id;
    res.label = label;
    const validation = EndpointManager.validateAndNormalizeGatewayUrl(rawBaseUrl, allowInsecureLanHttp);
    if (!validation.ok) {
      res.baseUrl = rawBaseUrl.endsWith('/') ? rawBaseUrl.slice(0, rawBaseUrl.length - 1) : rawBaseUrl;
      res.ok = false;
      res.latencyMs = 0;
      return res;
    }
    const baseUrl = validation.url;
    res.baseUrl = baseUrl;

    const client = http.createHttp();
    const startMs = Date.now();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        maxRedirects: 0,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await client.request(`${baseUrl}/v1/healthz`, opts);
      res.latencyMs = Math.max(1, Date.now() - startMs);
      if (resp.responseCode === 200) {
        res.ok = true;
      }
    } catch (_err) {
      res.ok = false;
      res.latencyMs = Date.now() - startMs;
    } finally {
      client.destroy();
    }
    return res;
  }

  async selectBestEndpoint(customBaseUrl: string, allowInsecureLanHttp: boolean = false): Promise<Array<PathProbeResult>> {
    const probes: Array<Promise<PathProbeResult>> = [];
    const trimmedCustom = customBaseUrl.trim();
    if (trimmedCustom.length > 0) {
      probes.push(this.probeSingle('custom', '自定义网关', trimmedCustom, 3000, allowInsecureLanHttp));
    } else {
      // Only probe LAN default when no explicit gateway URL has been configured.
      probes.push(this.probeSingle('lan', '局域网默认', EndpointManager.DEFAULT_LAN_URL, 1800, allowInsecureLanHttp));
    }

    const results = await Promise.all(probes);
    let chosen: PathProbeResult | undefined = undefined;
    for (let i = 0; i < results.length; i++) {
      if (results[i].ok) {
        chosen = results[i];
        break;
      }
    }
    const validatedCustom = trimmedCustom.length > 0
      ? EndpointManager.validateAndNormalizeGatewayUrl(trimmedCustom, allowInsecureLanHttp)
      : undefined;
    if (chosen !== undefined) {
      this.currentBaseUrl = chosen.baseUrl;
      this.currentLabel = chosen.label;
      this.currentLatencyMs = chosen.latencyMs;
    } else {
      if (validatedCustom !== undefined && validatedCustom.ok) {
        this.currentBaseUrl = validatedCustom.url;
      }
      this.currentLabel = '离线';
      this.currentLatencyMs = 0;
    }
    return results;
  }
}
