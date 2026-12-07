import { http } from '@kit.NetworkKit';
import { PathProbeResult } from './Models';

export class EndpointManager {
  static readonly DEFAULT_LAN_URL: string = 'http://domikia.local:8090';

  private currentBaseUrl: string = EndpointManager.DEFAULT_LAN_URL;
  private currentLabel: string = '探测中';
  private currentLatencyMs: number = 0;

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

  private async probeSingle(id: string, label: string, rawBaseUrl: string, timeoutMs: number): Promise<PathProbeResult> {
    const res = new PathProbeResult();
    res.id = id;
    res.label = label;
    const baseUrl = rawBaseUrl.endsWith('/') ? rawBaseUrl.slice(0, rawBaseUrl.length - 1) : rawBaseUrl;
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

  async selectBestEndpoint(customBaseUrl: string): Promise<Array<PathProbeResult>> {
    const probes: Array<Promise<PathProbeResult>> = [];
    const trimmedCustom = customBaseUrl.trim();
    if (trimmedCustom.length > 0) {
      probes.push(this.probeSingle('custom', '自定义网关', trimmedCustom, 3000));
    } else {
      // Only probe LAN default when no explicit gateway URL has been configured.
      probes.push(this.probeSingle('lan', '局域网默认', EndpointManager.DEFAULT_LAN_URL, 1800));
    }

    const results = await Promise.all(probes);
    let chosen: PathProbeResult | undefined = undefined;
    for (let i = 0; i < results.length; i++) {
      if (results[i].ok) {
        chosen = results[i];
        break;
      }
    }
    if (chosen !== undefined) {
      this.currentBaseUrl = chosen.baseUrl;
      this.currentLabel = chosen.label;
      this.currentLatencyMs = chosen.latencyMs;
    } else {
      if (trimmedCustom.length > 0) {
        this.currentBaseUrl = trimmedCustom.endsWith('/') ? trimmedCustom.slice(0, trimmedCustom.length - 1) : trimmedCustom;
      }
      this.currentLabel = '离线';
      this.currentLatencyMs = 0;
    }
    return results;
  }
}
