import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { webSocket } from '@kit.NetworkKit';
import { vibrator } from '@kit.SensorServiceKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import BuildProfile from 'BuildProfile';
import {
  canonicalParamsSha256Hex,
  deleteDeviceKeys,
  deleteLegacyActionKey,
  existingBioActionPubHashHex,
  exportBioActionPublicKeyBase64,
  getBioActionPubHashHex,
  hasControlNewline,
  randomBase64Url,
  sha256Hex,
  signActionKeyRotation,
  signL3Challenge
} from './CryptoHuks';
import { deleteSecureToken, readSecureToken, writeSecureToken } from './SecureTokenStore';
import {
  applyDemoCommand,
  buildDemoAutomationRuns,
  buildDemoAutomations,
  buildDemoChargerRows,
  buildDemoHomeRows,
  buildDemoProbes,
  buildDemoSnapshot,
  describePendingAction,
  executeDemoAutomation
} from './DemoMode';
import { EndpointManager } from './EndpointManager';
import { HuaweiFeatures } from './HuaweiFeatures';
import { ApiClient, ApiError, LiveFence, StreamListener } from './ApiClient';
import {
  asRecord,
  AutomationRule,
  AutomationRun,
  CommandResult,
  computeValleyTariffStatus,
  MeterMonthRow,
  ModelCameraConfig,
  numVal,
  parseAutomationsJson,
  parseMeterRowsJson,
  parseModelPacksJson,
  parseSnapshotJson,
  PathProbeResult,
  serializeAutomationRuleJson,
  SnapshotData,
  strVal
} from './Models';

const PREF_NAME = 'domikia_state_v1';
const SECURE_ACCESS_TOKEN_KEY = 'domikia_access_token_v1';
const SECURE_REFRESH_TOKEN_KEY = 'domikia_refresh_token_v1';

function isValidGlbMagic(bytes: Uint8Array): boolean {
  return bytes.length >= 4 && bytes[0] === 0x67 && bytes[1] === 0x6c && bytes[2] === 0x54 && bytes[3] === 0x46;
}

class GenStreamListener implements StreamListener {
  private readonly store: DomikiaStore;
  private readonly gen: number;

  constructor(store: DomikiaStore, gen: number) {
    this.store = store;
    this.gen = gen;
  }

  onFrame(frameText: string): void {
    this.store.handleStreamFrame(this.gen, frameText);
  }

  onStatusChange(connected: boolean): void {
    this.store.handleStreamStatus(this.gen, connected);
  }
}

export class DomikiaStore implements StreamListener {
  private static instance: DomikiaStore | undefined = undefined;

  private ctx: common.Context | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;
  private readonly endpoints: EndpointManager = new EndpointManager();
  private readonly api: ApiClient = new ApiClient();

  private deviceId: string = '';
  private deviceName: string = '';
  private actionKeyPolicy: string = 'legacy';
  private actionKeyVersion: number = 1;
  private accessToken: string = '';
  private refreshToken: string = '';
  private customBaseUrl: string = '';
  private pairedOrigin: string = '';
  private allowInsecureLanHttp: boolean = false;
  private formIds: Array<string> = [];

  private rawSnapshotObj: Record<string, Object> | undefined = undefined;
  private snapshot: SnapshotData = new SnapshotData();
  private chargerRows: Array<MeterMonthRow> = [];
  private homeRows: Array<MeterMonthRow> = [];
  private automations: Array<AutomationRule> = [];
  private automationRuns: Array<AutomationRun> = [];
  private probeResults: Array<PathProbeResult> = [];
  private wsConn: webSocket.WebSocket | undefined = undefined;
  private pingTimerId: number = -1;
  private reconnectTimerId: number = -1;
  private wsReconnectFailures: number = 0;
  private wsGen: number = 0;
  private pairGen: number = 0;
  private modeGen: number = 0;
  private wsWantConnected: boolean = false;
  private wsTaskPromise: Promise<void> | undefined = undefined;
  private refreshPromise: Promise<boolean> | undefined = undefined;
  private bootstrapPromise: Promise<void> | undefined = undefined;
  private mainInitialized: boolean = false;
  private widgetGen: number = 0;
  private widgetChain: Promise<void> = Promise.resolve();
  private widgetRetryTimerId: number = -1;
  private widgetRetryAttempts: number = 0;
  private widgetSanitizePending: boolean = false;
  private widgetReconciledForIsolation: boolean = false;

  private wsConnected: boolean = false;
  private loading: boolean = false;
  private busyAction: boolean = false;
  private statusBanner: string = '';
  private lastError: string = '';
  private toastSeq: number = 0;
  private version: number = 0;

  private demoMode: boolean = false;
  private demoSnapshot: SnapshotData = buildDemoSnapshot();
  private demoChargerRows: Array<MeterMonthRow> = buildDemoChargerRows();
  private demoHomeRows: Array<MeterMonthRow> = buildDemoHomeRows();
  private demoAutomations: Array<AutomationRule> = buildDemoAutomations();
  private demoAutomationRuns: Array<AutomationRun> = buildDemoAutomationRuns(this.demoAutomations);
  private demoProbes: Array<PathProbeResult> = buildDemoProbes();
  private pendingActionKey: string = '';
  private pendingActionLabel: string = '';
  private completedActionLabel: string = '';
  private completeTimerId: number = -1;
  private activeModelUri: string = '';
  private activeModelCamera: ModelCameraConfig = new ModelCameraConfig();
  private activeModelParts: Record<string, string> = {};

  private constructor() {
    this.api.setRefreshHandler(async () => {
      return await this.refreshSessionSingleFlight();
    });
  }

  static getInstance(): DomikiaStore {
    if (DomikiaStore.instance === undefined) {
      DomikiaStore.instance = new DomikiaStore();
    }
    return DomikiaStore.instance;
  }

  init(context: common.Context): void {
    if (this.mainInitialized) {
      return;
    }
    this.mainInitialized = true;
    this.ctx = context;
    const opts: preferences.Options = { name: PREF_NAME };
    this.prefs = preferences.getPreferencesSync(context, opts);
    this.demoMode = (this.prefs.getSync('demoMode', 'false') as string) === 'true';
    this.deviceId = this.prefs.getSync('deviceId', '') as string;
    this.deviceName = this.prefs.getSync('deviceName', '') as string;
    this.actionKeyPolicy = this.prefs.getSync('actionKeyPolicy', 'legacy') as string;
    this.actionKeyVersion = Number(this.prefs.getSync('actionKeyVersion', '1') as string) || 1;
    let secureAccess = readSecureToken(SECURE_ACCESS_TOKEN_KEY);
    let secureRefresh = readSecureToken(SECURE_REFRESH_TOKEN_KEY);
    const legacyAccess = this.prefs.getSync('accessToken', '') as string;
    const legacyRefresh = this.prefs.getSync('refreshToken', '') as string;
    if (legacyAccess.length > 0 || legacyRefresh.length > 0) {
      if (secureAccess.length === 0 && legacyAccess.length > 0 && writeSecureToken(SECURE_ACCESS_TOKEN_KEY, legacyAccess)) {
        secureAccess = legacyAccess;
      }
      if (secureRefresh.length === 0 && legacyRefresh.length > 0 && writeSecureToken(SECURE_REFRESH_TOKEN_KEY, legacyRefresh)) {
        secureRefresh = legacyRefresh;
      }
      if (legacyAccess.length > 0) {
        this.prefs.putSync('accessToken', '');
      }
      if (legacyRefresh.length > 0) {
        this.prefs.putSync('refreshToken', '');
      }
      this.flushPrefs().catch(() => {});
    }
    this.accessToken = secureAccess;
    this.refreshToken = secureRefresh;
    this.customBaseUrl = this.prefs.getSync('customBaseUrl', '') as string;
    this.pairedOrigin = this.prefs.getSync('pairedOrigin', '') as string;
    this.allowInsecureLanHttp = BuildProfile.DEBUG && ((this.prefs.getSync('allowInsecureLanHttp', 'false') as string) === 'true');
    const formRaw = this.prefs.getSync('formIds', '[]') as string;
    try {
      const parsedForms = JSON.parse(formRaw) as Array<string>;
      if (Array.isArray(parsedForms)) {
        this.formIds = parsedForms;
      }
    } catch (_e) {
      this.formIds = [];
    }

    if (!this.demoMode) {
      this.loadLiveCachesFromPrefs();
    }
    this.api.setTokens(this.accessToken, this.refreshToken);
    this.syncApiGate();
    AppStorage.setOrCreate('domikiaDemoMode', this.demoMode);
    AppStorage.setOrCreate('domikiaAllowInsecureLanHttp', this.allowInsecureLanHttp);
    this.bump();
    if (this.demoMode || !this.isPaired()) {
      this.widgetSanitizePending = true;
      this.widgetReconciledForIsolation = false;
      this.pushWidgetUpdate(true);
    }
  }

  initForFormExtension(context: common.Context): void {
    if (this.mainInitialized) {
      return;
    }
    this.ctx = context;
    const opts: preferences.Options = { name: PREF_NAME };
    try {
      preferences.removePreferencesFromCacheSync(context, opts);
    } catch (_e) {
    }
    this.prefs = preferences.getPreferencesSync(context, opts);
    this.demoMode = (this.prefs.getSync('demoMode', 'false') as string) === 'true';
    this.deviceId = this.prefs.getSync('deviceId', '') as string;
    this.refreshToken = readSecureToken(SECURE_REFRESH_TOKEN_KEY);
    const formRaw = this.prefs.getSync('formIds', '[]') as string;
    try {
      const parsedForms = JSON.parse(formRaw) as Array<string>;
      if (Array.isArray(parsedForms)) {
        this.formIds = parsedForms;
      }
    } catch (_e) {
      this.formIds = [];
    }
    if (this.demoMode) {
      this.rawSnapshotObj = undefined;
      this.snapshot = new SnapshotData();
      this.demoSnapshot = buildDemoSnapshot();
      return;
    }
    if (!this.isPaired()) {
      this.rawSnapshotObj = undefined;
      this.snapshot = new SnapshotData();
      return;
    }
    const cachedSnap = this.prefs.getSync('cachedSnapshotJson', '') as string;
    if (cachedSnap.length > 0) {
      try {
        this.rawSnapshotObj = JSON.parse(cachedSnap) as Record<string, Object>;
        this.snapshot = parseSnapshotJson(cachedSnap);
      } catch (_e) {
        this.rawSnapshotObj = undefined;
        this.snapshot = new SnapshotData();
      }
    } else {
      this.rawSnapshotObj = undefined;
      this.snapshot = new SnapshotData();
    }
  }

  requestFormUpdate(context: common.Context, formId: string): void {
    this.initForFormExtension(context);
    if (formId.length > 0 && this.formIds.indexOf(formId) < 0) {
      this.formIds.push(formId);
      this.savePref('formIds', JSON.stringify(this.formIds));
    }
    this.pushWidgetUpdate(false);
  }

  private loadLiveCachesFromPrefs(): void {
    if (this.prefs === undefined || this.rawSnapshotObj !== undefined) {
      return;
    }
    const cachedSnap = this.prefs.getSync('cachedSnapshotJson', '') as string;
    if (cachedSnap.length > 0) {
      try {
        this.rawSnapshotObj = JSON.parse(cachedSnap) as Record<string, Object>;
        this.snapshot = parseSnapshotJson(cachedSnap);
      } catch (_e) {
        this.rawSnapshotObj = undefined;
      }
    }
    const cachedChg = this.prefs.getSync('cachedChargerRowsJson', '') as string;
    if (cachedChg.length > 0) {
      try {
        this.chargerRows = parseMeterRowsJson(cachedChg);
      } catch (_e) {
        this.chargerRows = [];
      }
    }
    const cachedHome = this.prefs.getSync('cachedHomeRowsJson', '') as string;
    if (cachedHome.length > 0) {
      try {
        this.homeRows = parseMeterRowsJson(cachedHome);
      } catch (_e) {
        this.homeRows = [];
      }
    }
    const cachedAuto = this.prefs.getSync('cachedAutomationsJson', '') as string;
    if (cachedAuto.length > 0) {
      try {
        const parsedAuto = parseAutomationsJson(cachedAuto);
        this.automations = parsedAuto.rules;
        this.automationRuns = parsedAuto.runs;
      } catch (_e) {
        this.automations = [];
        this.automationRuns = [];
      }
    }
  }

  private bump(): void {
    this.version++;
    AppStorage.setOrCreate('domikiaVersion', this.version);
  }

  private formatErr(e: Object, fallback: string): string {
    let out = fallback;
    let codeNum = 0;
    let rawMsg = '';
    if (e instanceof Error && e.message.length > 0) {
      rawMsg = e.message;
      out = rawMsg;
    } else if (typeof e === 'string' && e.length > 0) {
      rawMsg = e;
      out = rawMsg;
    } else {
      const rec = asRecord(e);
      if (rec !== undefined) {
        rawMsg = strVal(rec, 'message', '');
        codeNum = numVal(rec, 'code', 0);
        if (rawMsg.length > 0) {
          out = rawMsg;
        }
      }
    }
    const low = rawMsg.toLowerCase();
    if (codeNum === 2300028 || low.indexOf('timed out') >= 0 || low.indexOf('operation timeout') >= 0) {
      out = '暂时连不上家庭网关（当前展示缓存）';
    } else if (
      codeNum === 2300006 ||
      codeNum === 2300007 ||
      low.indexOf("couldn't connect") >= 0 ||
      low.indexOf('could not resolve') >= 0
    ) {
      out = '家庭网关暂不可达（当前展示缓存）';
    } else if (codeNum >= 2300000 && codeNum < 2400000) {
      out = '网络连接异常，请确认当前网络后再试';
    }
    hilog.error(0x0001, 'Domikia', '%{private}s (%d: %{private}s)', out, codeNum, rawMsg);
    return out;
  }

  private savePref(key: string, val: string): void {
    if (this.prefs === undefined) {
      return;
    }
    this.prefs.putSync(key, val);
    this.prefs.flush();
  }

  private async flushPrefs(): Promise<void> {
    if (this.prefs === undefined) {
      return;
    }
    try {
      await this.prefs.flush();
    } catch (e) {
      hilog.error(0x0001, 'Domikia', 'prefs flush failed: %{private}s', `${(e as Error).message ?? e}`);
      throw new Error('偏好持久化失败，请重试');
    }
  }

  isPaired(): boolean {
    return this.deviceId.length > 0 && this.refreshToken.length > 0;
  }

  isDemoMode(): boolean {
    return this.demoMode;
  }

  private syncApiGate(): void {
    this.api.syncTransportGate(this.demoMode, this.modeGen, this.pairGen, this.pairedOrigin, this.allowInsecureLanHttp);
  }

  private canShowLiveError(entryModeGen: number, entryPairGen: number): boolean {
    return !this.demoMode && this.modeGen === entryModeGen && this.pairGen === entryPairGen;
  }

  setDemoMode(enabled: boolean): void {
    if (this.demoMode === enabled) {
      return;
    }
    this.modeGen++;
    this.demoMode = enabled;
    this.syncApiGate();
    this.savePref('demoMode', enabled ? 'true' : 'false');
    AppStorage.setOrCreate('domikiaDemoMode', enabled);
    if (this.completeTimerId >= 0) {
      clearTimeout(this.completeTimerId);
      this.completeTimerId = -1;
    }
    if (enabled) {
      this.closeStream();
      this.busyAction = false;
      this.pendingActionKey = '';
      this.pendingActionLabel = '';
      this.completedActionLabel = '';
      this.demoSnapshot = buildDemoSnapshot();
      this.statusBanner = '已开启演示模式（已拦截真实控制）';
      this.widgetSanitizePending = true;
      this.widgetReconciledForIsolation = false;
      this.widgetRetryAttempts = 0;
      this.pushWidgetUpdate(true);
      HuaweiFeatures.getInstance().stopAllLiveViews(new SnapshotData()).catch(() => {});
    } else {
      this.widgetSanitizePending = false;
      this.widgetRetryAttempts = 0;
      this.clearWidgetRetryTimer();
      this.loadLiveCachesFromPrefs();
      this.pushWidgetUpdate(true);
      HuaweiFeatures.getInstance().stopAllLiveViews(new SnapshotData()).catch(() => {});
      this.statusBanner = '已恢复实时车辆数据';
    }
    this.lastError = '';
    this.toastSeq++;
    this.triggerHaptic(18);
    this.bump();
    if (!enabled) {
      this.bootstrap().catch(() => {});
    }
  }

  toggleDemoMode(): boolean {
    this.setDemoMode(!this.demoMode);
    return this.demoMode;
  }

  getDeviceId(): string {
    return this.demoMode ? 'demo-harmony-phone' : this.deviceId;
  }

  getDeviceName(): string {
    return this.demoMode ? 'HarmonyOS 设备 · 演示' : this.deviceName;
  }

  getActionKeyPolicy(): string {
    return this.demoMode ? 'biometric_v2' : this.actionKeyPolicy;
  }

  getActionKeyVersion(): number {
    return this.actionKeyVersion;
  }

  isBiometricActionKeyReady(): boolean {
    return this.demoMode || this.actionKeyPolicy === 'biometric_v2';
  }

  getCustomBaseUrl(): string {
    return this.demoMode ? 'https://demo.domikia.local' : this.customBaseUrl;
  }

  getSnapshot(): SnapshotData {
    return this.demoMode ? this.demoSnapshot : this.snapshot;
  }

  getChargerRows(): Array<MeterMonthRow> {
    return this.demoMode ? this.demoChargerRows : this.chargerRows;
  }

  getHomeRows(): Array<MeterMonthRow> {
    return this.demoMode ? this.demoHomeRows : this.homeRows;
  }

  getAutomations(): Array<AutomationRule> {
    return this.demoMode ? this.demoAutomations : this.automations;
  }

  getAutomationRuns(): Array<AutomationRun> {
    return this.demoMode ? this.demoAutomationRuns : this.automationRuns;
  }

  getPathLabel(): string {
    return this.demoMode ? '演示模式' : this.endpoints.getLabel();
  }

  getActiveModelUri(): string {
    return this.activeModelUri;
  }

  getActiveModelCamera(): ModelCameraConfig {
    return this.activeModelCamera;
  }

  getActiveModelParts(): Record<string, string> {
    return this.activeModelParts;
  }

  getPathLatencyMs(): number {
    return this.demoMode ? 12 : this.endpoints.getLatencyMs();
  }

  getProbeResults(): Array<PathProbeResult> {
    return this.demoMode ? this.demoProbes : this.probeResults;
  }

  getPendingActionKey(): string {
    return this.pendingActionKey;
  }

  getPendingActionLabel(): string {
    return this.pendingActionLabel;
  }

  getCompletedActionLabel(): string {
    return this.completedActionLabel;
  }

  isWsConnected(): boolean {
    return this.wsConnected;
  }

  isLoading(): boolean {
    return this.loading;
  }

  isBusyAction(): boolean {
    return this.busyAction;
  }

  getStatusBanner(): string {
    return this.statusBanner;
  }

  getLastError(): string {
    return this.lastError;
  }

  getToastSeq(): number {
    return this.toastSeq;
  }

  clearToast(): void {
    this.statusBanner = '';
    this.lastError = '';
    this.bump();
  }

  setCustomBaseUrl(url: string): void {
    if (this.demoMode) {
      return;
    }
    this.customBaseUrl = url.trim();
    this.savePref('customBaseUrl', this.customBaseUrl);
    this.bump();
  }

  isAllowInsecureLanHttp(): boolean {
    return this.allowInsecureLanHttp;
  }

  setAllowInsecureLanHttp(enabled: boolean): void {
    if (!BuildProfile.DEBUG || this.demoMode || this.allowInsecureLanHttp === enabled) {
      return;
    }
    this.allowInsecureLanHttp = enabled;
    this.savePref('allowInsecureLanHttp', enabled ? 'true' : 'false');
    AppStorage.setOrCreate('domikiaAllowInsecureLanHttp', enabled);
    this.syncApiGate();
    this.bump();
  }

  registerFormId(formId: string): void {
    if (this.formIds.indexOf(formId) < 0) {
      this.formIds.push(formId);
      this.savePref('formIds', JSON.stringify(this.formIds));
    }
    this.pushWidgetUpdate();
  }

  unregisterFormId(formId: string): void {
    const idx = this.formIds.indexOf(formId);
    if (idx >= 0) {
      this.formIds.splice(idx, 1);
      this.savePref('formIds', JSON.stringify(this.formIds));
    }
  }

  buildWidgetPayload(): Record<string, Object> {
    const snap = this.demoMode ? this.demoSnapshot : (this.isPaired() ? this.snapshot : new SnapshotData());
    const v = snap.vehicle;
    const c = snap.charger;
    const e = snap.energy;
    const ent = snap.entertainment;
    const now = new Date();
    const valley = computeValleyTariffStatus(now);
    const bjH = now.getHours().toString().padStart(2, '0');
    const bjM = now.getMinutes().toString().padStart(2, '0');
    const widgetObj: Record<string, Object> = {
      'socPct': Math.round(v.socPct),
      'limitSocPct': c.effectiveMaxSocPct,
      'rangeKm': Math.round(v.hasPersonalizedRange ? v.personalizedRangeKm : v.cltcRangeKm),
      'plugged': c.plugged,
      'charging': c.charging,
      'statusDesc': c.statusDesc,
      'mode': c.mode.length > 0 ? c.mode : '谷电定时(22:00)',
      'powerW': c.hasPower ? c.powerW : 0,
      'tariffLabel': valley.tierLabel,
      'tariffPrice': valley.priceText,
      'inValley': valley.inValley,
      'monthKwh': Number(c.monthKwh.toFixed(1)),
      'chargerYearCost': Number(e.chargerMeterYearCost.toFixed(2)),
      'savedRmb': Math.round(e.estimatedSavedRmb),
      'pcOnline': ent.pcOnline,
      'lightOn': ent.lightOn,
      'updatedText': `${bjH}:${bjM}`
    };
    return widgetObj;
  }

  private clearWidgetRetryTimer(): void {
    if (this.widgetRetryTimerId >= 0) {
      clearTimeout(this.widgetRetryTimerId);
      this.widgetRetryTimerId = -1;
    }
  }

  cleanupWidgetTimers(): void {
    this.clearWidgetRetryTimer();
  }

  private scheduleWidgetSanitizeRetry(gen: number): void {
    const delays = [1500, 3000, 6000, 12000];
    if (this.widgetRetryAttempts >= delays.length) {
      return;
    }
    const waitMs = delays[this.widgetRetryAttempts];
    this.widgetRetryAttempts++;
    this.clearWidgetRetryTimer();
    this.widgetRetryTimerId = setTimeout(() => {
      this.widgetRetryTimerId = -1;
      if (gen !== this.widgetGen || (!this.demoMode && this.isPaired()) || !this.widgetSanitizePending) {
        return;
      }
      this.pushWidgetUpdate(true);
    }, waitMs);
  }

  retryPendingWidgetSanitize(): void {
    if ((!this.demoMode && this.isPaired()) || (!this.widgetSanitizePending && this.widgetReconciledForIsolation)) {
      return;
    }
    this.widgetRetryAttempts = 0;
    this.clearWidgetRetryTimer();
    this.pushWidgetUpdate(true);
  }

  private reloadFormIdsFromDisk(): boolean {
    if (this.ctx === undefined) {
      return false;
    }
    try {
      const opts: preferences.Options = { name: PREF_NAME };
      preferences.removePreferencesFromCacheSync(this.ctx, opts);
      this.prefs = preferences.getPreferencesSync(this.ctx, opts);
      const formRaw = this.prefs.getSync('formIds', '[]') as string;
      const parsedForms = JSON.parse(formRaw) as Array<string>;
      if (Array.isArray(parsedForms)) {
        for (let i = 0; i < parsedForms.length; i++) {
          const fid = parsedForms[i];
          if (typeof fid === 'string' && fid.length > 0 && this.formIds.indexOf(fid) < 0) {
            this.formIds.push(fid);
          }
        }
      }
      return true;
    } catch (_e) {
      return false;
    }
  }

  private async updateOneFormWithRetry(formId: string, binding: formBindingData.FormBindingData, gen: number): Promise<boolean> {
    if (gen !== this.widgetGen) {
      return true;
    }
    try {
      await formProvider.updateForm(formId, binding);
      return true;
    } catch (_firstErr) {
      if (gen !== this.widgetGen) {
        return true;
      }
      try {
        await formProvider.updateForm(formId, binding);
        return true;
      } catch (e) {
        hilog.error(0x0001, 'Domikia', 'updateForm failed: %{private}s', `${(e as Error).message ?? e}`);
        return false;
      }
    }
  }

  private pushWidgetUpdate(flushPrefsFirst: boolean = false): void {
    const gen = ++this.widgetGen;
    this.clearWidgetRetryTimer();
    this.widgetChain = this.widgetChain.then(async () => {
      if (gen !== this.widgetGen) {
        return;
      }
      let anyFailed = false;
      if (flushPrefsFirst) {
        try {
          await this.flushPrefs();
        } catch (_flushErr) {
          anyFailed = true;
        }
        if (gen !== this.widgetGen) {
          return;
        }
        if (this.mainInitialized && !this.reloadFormIdsFromDisk()) {
          anyFailed = true;
        }
      }
      if (!this.mainInitialized && this.ctx !== undefined) {
        this.initForFormExtension(this.ctx);
      }
      const ids = this.formIds.slice();
      if (ids.length === 0) {
        if (!anyFailed && (this.demoMode || !this.isPaired())) {
          this.widgetSanitizePending = false;
          this.widgetReconciledForIsolation = true;
          this.widgetRetryAttempts = 0;
        } else if (anyFailed && (this.demoMode || !this.isPaired())) {
          this.widgetSanitizePending = true;
          this.widgetReconciledForIsolation = false;
          this.scheduleWidgetSanitizeRetry(gen);
        }
        return;
      }
      const binding = formBindingData.createFormBindingData(this.buildWidgetPayload());
      for (let i = 0; i < ids.length; i++) {
        if (gen !== this.widgetGen) {
          return;
        }
        const ok = await this.updateOneFormWithRetry(ids[i], binding, gen);
        if (!ok) {
          anyFailed = true;
        }
      }
      if (gen !== this.widgetGen) {
        return;
      }
      if (!anyFailed) {
        this.widgetRetryAttempts = 0;
        if (this.demoMode || !this.isPaired()) {
          this.widgetSanitizePending = false;
          this.widgetReconciledForIsolation = true;
        }
      } else if (this.demoMode || !this.isPaired()) {
        this.widgetSanitizePending = true;
        this.widgetReconciledForIsolation = false;
        this.scheduleWidgetSanitizeRetry(gen);
      }
    }).catch(() => {});
  }

  triggerHaptic(durationMs: number = 22): void {
    try {
      vibrator.startVibration({ type: 'time', duration: durationMs }, { id: 0, usage: 'touch' }).catch(() => {});
    } catch (_e) {
    }
  }

  async bootstrap(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    this.wsWantConnected = true;
    if (this.bootstrapPromise !== undefined) {
      await this.bootstrapPromise;
      if (!this.demoMode && this.isPaired() && this.wsWantConnected && !this.wsConnected && this.reconnectTimerId < 0) {
        await this.connectStream();
      }
      return;
    }
    this.bootstrapPromise = this.doBootstrap();
    try {
      await this.bootstrapPromise;
    } finally {
      this.bootstrapPromise = undefined;
    }
  }

  private async doBootstrap(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    await this.probeNetwork();
    if (!this.demoMode && this.isPaired() && this.wsWantConnected) {
      await this.syncAll(true);
      if (!this.demoMode && this.wsWantConnected) {
        await this.connectStream();
      }
    }
  }

  async probeNetwork(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    const entryModeGen = this.modeGen;
    const results = await this.endpoints.selectBestEndpoint(this.customBaseUrl, this.allowInsecureLanHttp);
    if (this.demoMode || entryModeGen !== this.modeGen) {
      return;
    }
    this.probeResults = results;
    this.bump();
  }

  async reprobeAndReconnect(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    this.wsWantConnected = true;
    while (this.wsTaskPromise !== undefined) {
      await this.wsTaskPromise;
    }
    await this.runStreamTransition(async () => {
      const prevBase = this.endpoints.getBaseUrl();
      await this.probeNetwork();
      if (!this.isPaired() || !this.wsWantConnected) {
        return;
      }
      if (this.endpoints.getLabel() === '离线') {
        this.scheduleReconnect();
        return;
      }
      if (!this.wsConnected || this.endpoints.getBaseUrl() !== prevBase) {
        this.wsReconnectFailures = 0;
        await this.syncAll(false, true);
        if (!this.wsWantConnected) {
          return;
        }
        await this.connectStream();
      }
    });
  }

  async pairDevice(code: string, deviceName: string): Promise<void> {
    if (this.demoMode) {
      throw new Error('演示模式下已禁止真实设备配对');
    }
    const entryModeGen = this.modeGen;
    const entryPairGen = this.pairGen;
    const targetUrl = this.customBaseUrl.length > 0 ? this.customBaseUrl : EndpointManager.DEFAULT_LAN_URL;
    const urlCheck = EndpointManager.validateAndNormalizeGatewayUrl(targetUrl, this.allowInsecureLanHttp);
    if (!urlCheck.ok) {
      throw new Error(urlCheck.error.length > 0 ? urlCheck.error : '不安全的网关地址');
    }

    this.wsWantConnected = true;
    this.loading = true;
    this.lastError = '';
    this.bump();
    try {
      await this.probeNetwork();
      if (this.demoMode || this.modeGen !== entryModeGen || this.pairGen !== entryPairGen) {
        throw new Error('已切换至演示模式或状态已变更，已取消配对');
      }
      if (this.endpoints.getLabel() === '离线') {
        throw new Error('暂未探测到 Domikia 服务端，请确认网络或填写隧道地址');
      }
      const baseUrl = this.endpoints.getBaseUrl();
      const originCheck = EndpointManager.validateRequestTransport(baseUrl, this.allowInsecureLanHttp);
      if (!originCheck.ok || originCheck.origin.length === 0) {
        throw new Error('无法解析有效网关来源');
      }
      const outcome = await this.api.pair(baseUrl, code, deviceName, new LiveFence(entryModeGen, entryPairGen));
      if (this.demoMode || this.modeGen !== entryModeGen || this.pairGen !== entryPairGen) {
        throw new Error('已切换至演示模式或状态已变更，已取消配对');
      }
      const savedPairedRefresh = writeSecureToken(SECURE_REFRESH_TOKEN_KEY, outcome.refreshToken);
      const savedPairedAccess = writeSecureToken(SECURE_ACCESS_TOKEN_KEY, outcome.accessToken);
      if (!savedPairedRefresh || !savedPairedAccess) {
        deleteSecureToken(SECURE_ACCESS_TOKEN_KEY);
        deleteSecureToken(SECURE_REFRESH_TOKEN_KEY);
        throw new Error('系统密钥资产库写入失败，无法保存配对凭据');
      }
      this.pairGen++;
      this.deviceId = outcome.deviceId;
      this.deviceName = deviceName.trim();
      this.actionKeyPolicy = outcome.actionKeyPolicy;
      this.actionKeyVersion = outcome.actionKeyVersion;
      if (outcome.actionKeyPolicy === 'biometric_v2') {
        deleteLegacyActionKey().catch(() => {});
      }
      this.accessToken = outcome.accessToken;
      this.refreshToken = outcome.refreshToken;
      this.pairedOrigin = originCheck.origin;
      this.api.setTokens(this.accessToken, this.refreshToken);
      this.syncApiGate();
      this.savePref('deviceId', this.deviceId);
      this.savePref('deviceName', this.deviceName);
      this.savePref('actionKeyPolicy', this.actionKeyPolicy);
      this.savePref('actionKeyVersion', `${this.actionKeyVersion}`);
      this.savePref('pairedOrigin', this.pairedOrigin);
      this.savePref('accessToken', '');
      this.savePref('refreshToken', '');
      await this.flushPrefs();

      this.triggerHaptic(35);
      await this.syncAll(true);
      if (this.wsWantConnected && !this.demoMode && this.modeGen === entryModeGen) {
        await this.connectStream();
      }
      if (!this.demoMode && this.modeGen === entryModeGen) {
        this.statusBanner = '硬件密钥配对成功';
        this.toastSeq++;
      }
    } catch (e) {
      const msg = this.formatErr(e as Object, '配对失败');
      if (!this.demoMode && this.modeGen === entryModeGen) {
        this.lastError = msg;
        this.toastSeq++;
      }
      throw new Error(msg);
    } finally {
      this.loading = false;
      this.bump();
    }
  }

  unpairLocal(): void {
    this.pairGen++;
    this.modeGen++;
    this.closeStream();
    this.wsReconnectFailures = 0;
    this.deviceId = '';
    this.actionKeyPolicy = 'legacy';
    this.actionKeyVersion = 1;
    this.accessToken = '';
    this.refreshToken = '';
    this.pairedOrigin = '';
    this.allowInsecureLanHttp = false;
    AppStorage.setOrCreate('domikiaAllowInsecureLanHttp', false);
    this.rawSnapshotObj = undefined;
    this.snapshot = new SnapshotData();
    this.chargerRows = [];
    this.homeRows = [];
    this.automations = [];
    this.automationRuns = [];
    if (this.completeTimerId >= 0) {
      clearTimeout(this.completeTimerId);
      this.completeTimerId = -1;
    }
    this.busyAction = false;
    this.pendingActionKey = '';
    this.pendingActionLabel = '';
    this.completedActionLabel = '';
    this.api.setTokens('', '');
    this.syncApiGate();
    deleteSecureToken(SECURE_ACCESS_TOKEN_KEY);
    deleteSecureToken(SECURE_REFRESH_TOKEN_KEY);
    deleteDeviceKeys().catch(() => {});
    this.savePref('deviceId', '');
    this.savePref('actionKeyPolicy', 'legacy');
    this.savePref('actionKeyVersion', '1');
    this.savePref('pairedOrigin', '');
    this.savePref('allowInsecureLanHttp', 'false');
    this.savePref('accessToken', '');
    this.savePref('refreshToken', '');
    this.savePref('cachedSnapshotJson', '');
    this.savePref('cachedChargerRowsJson', '');
    this.savePref('cachedHomeRowsJson', '');
    this.savePref('cachedAutomationsJson', '');
    this.flushPrefs().catch(() => {});
    this.activeModelUri = '';
    if (this.ctx !== undefined) {
      try {
        fileIo.rmdirSync(`${this.ctx.filesDir}/domikia_models`);
      } catch (_e) {
      }
    }
    this.widgetSanitizePending = true;
    this.widgetReconciledForIsolation = false;
    this.widgetRetryAttempts = 0;
    this.pushWidgetUpdate(true);
    HuaweiFeatures.getInstance().stopAllLiveViews(new SnapshotData()).catch(() => {});
    this.bump();
  }

  private async refreshSessionSingleFlight(): Promise<boolean> {
    if (this.refreshPromise !== undefined) {
      return await this.refreshPromise;
    }
    this.refreshPromise = this.doRefresh();
    try {
      return await this.refreshPromise;
    } finally {
      this.refreshPromise = undefined;
    }
  }

  private async doRefresh(): Promise<boolean> {
    if (this.demoMode) {
      return false;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const rt = this.refreshToken;
    if (rt.length === 0) {
      return false;
    }
    try {
      const next = await this.api.refresh(this.endpoints.getBaseUrl(), rt, new LiveFence(mGen, pGen));
      if (pGen !== this.pairGen || next.accessToken.length === 0 || next.refreshToken.length === 0) {
        return false;
      }
      this.accessToken = next.accessToken;
      this.refreshToken = next.refreshToken;
      this.api.setTokens(this.accessToken, this.refreshToken);
      const savedRefresh = writeSecureToken(SECURE_REFRESH_TOKEN_KEY, this.refreshToken);
      const savedAccess = writeSecureToken(SECURE_ACCESS_TOKEN_KEY, this.accessToken);
      if (!savedRefresh || !savedAccess) {
        if (this.canShowLiveError(mGen, pGen)) {
          this.lastError = '令牌持久化失败，重启后可能需重新配对';
          this.toastSeq++;
          this.bump();
        }
        return false;
      }
      return this.canShowLiveError(mGen, pGen);
    } catch (e) {
      if (pGen !== this.pairGen) {
        return false;
      }
      if (e instanceof ApiError && this.api.isSessionRevokedCode(e.code)) {
        const showUI = this.canShowLiveError(mGen, pGen);
        this.unpairLocal();
        if (showUI) {
          this.lastError = '设备会话已被撤销，请重新配对';
          this.toastSeq++;
          this.bump();
        }
      }
      return false;
    }
  }

  async syncAll(includeMeters: boolean = false, userInitiated: boolean = false): Promise<void> {
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    if (!this.isPaired() || this.demoMode) {
      return;
    }
    if (!userInitiated && this.endpoints.getLabel() === '离线' && this.rawSnapshotObj !== undefined) {
      return;
    }
    this.loading = true;
    this.bump();
    try {
      const base = this.endpoints.getBaseUrl();
      const snapRaw = await this.api.fetchSnapshotRaw(base, fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return;
      }
      this.rawSnapshotObj = JSON.parse(snapRaw) as Record<string, Object>;
      this.snapshot = parseSnapshotJson(snapRaw);
      this.savePref('cachedSnapshotJson', snapRaw);
      this.pushWidgetUpdate();
      HuaweiFeatures.getInstance().syncChargingLiveView(this.snapshot).catch(() => {});

      if (includeMeters || this.chargerRows.length === 0) {
        const chgRaw = await this.api.fetchMeterRaw(base, 'charger', fence);
        if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
          return;
        }
        this.chargerRows = parseMeterRowsJson(chgRaw);
        this.savePref('cachedChargerRowsJson', chgRaw);
        const homeRaw = await this.api.fetchMeterRaw(base, 'home', fence);
        if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
          return;
        }
        this.homeRows = parseMeterRowsJson(homeRaw);
        this.savePref('cachedHomeRowsJson', homeRaw);
      }
      this.api.fetchAutomationsRaw(base, fence).then((autoRaw) => {
        if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
          return;
        }
        const parsedAuto = parseAutomationsJson(autoRaw);
        this.automations = parsedAuto.rules;
        this.automationRuns = parsedAuto.runs;
        this.savePref('cachedAutomationsJson', autoRaw);
        this.bump();
      }).catch(() => {});
      this.api.fetchActionKeyStatus(base, fence).then((st) => {
        if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
          return;
        }
        if (st.actionKeyPolicy.length > 0) {
          this.actionKeyPolicy = st.actionKeyPolicy;
          this.actionKeyVersion = st.actionKeyVersion;
          this.savePref('actionKeyPolicy', this.actionKeyPolicy);
          this.savePref('actionKeyVersion', `${this.actionKeyVersion}`);
          this.bump();
        }
      }).catch(() => {});
      if (!this.demoMode) {
        this.syncActiveModelPack(base, pGen, mGen, fence).catch(() => {});
      }
      this.lastError = '';
    } catch (e) {
      if (pGen !== this.pairGen) {
        return;
      }
      if (e instanceof ApiError && this.api.isSessionRevokedCode(e.code)) {
        const showUI = this.canShowLiveError(mGen, pGen);
        this.unpairLocal();
        if (showUI) {
          this.lastError = '设备未授权或已被撤销，请重新配对';
          this.toastSeq++;
        }
      } else if (this.canShowLiveError(mGen, pGen)) {
        if (userInitiated || this.rawSnapshotObj === undefined) {
          this.lastError = this.formatErr(e as Object, '同步失败');
          this.toastSeq++;
        } else {
          this.formatErr(e as Object, '后台同步失败');
        }
      }
    } finally {
      this.loading = false;
      this.bump();
    }
  }

  private async syncActiveModelPack(base: string, pGen: number, mGen: number, fence: LiveFence): Promise<void> {
    if (this.ctx === undefined || this.demoMode || pGen !== this.pairGen || mGen !== this.modeGen) {
      return;
    }
    const raw = await this.api.fetchModelsRaw(base, fence);
    if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
      return;
    }
    const packs = parseModelPacksJson(raw);
    const chosen = packs.find((p) => {
      const hasHarmony = p.availablePlatforms.indexOf('harmony') >= 0;
      const isMobility = p.category.length === 0 || p.category === 'mobility';
      return hasHarmony && isMobility;
    });
    if (chosen === undefined) {
      return;
    }
    const tokenSafe = (s: string): boolean => {
      return s.length > 0 && s.indexOf('..') < 0 && /^[A-Za-z0-9._-]+$/.test(s);
    };
    if (!tokenSafe(chosen.id) || !tokenSafe(chosen.version)) {
      return;
    }
    const expectedSha = (chosen.assetSha256['glb'] ?? '').toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(expectedSha)) {
      return;
    }
    const dir = `${this.ctx.filesDir}/domikia_models`;
    try {
      fileIo.mkdirSync(dir);
    } catch (_e) {
    }
    const localPath = `${dir}/${chosen.id}-${chosen.version}.glb`;
    let hasValidLocal = false;
    try {
      if (fileIo.accessSync(localPath)) {
        const st = fileIo.statSync(localPath);
        if (st.size >= 4 && st.size <= 64 * 1024 * 1024) {
          const rf = fileIo.openSync(localPath, fileIo.OpenMode.READ_ONLY);
          try {
            const cachedAb = new ArrayBuffer(st.size);
            const readLen = fileIo.readSync(rf.fd, cachedAb);
            if (readLen === st.size) {
              const cachedBytes = new Uint8Array(cachedAb);
              if (isValidGlbMagic(cachedBytes) && sha256Hex(cachedBytes) === expectedSha) {
                hasValidLocal = true;
              }
            }
          } finally {
            fileIo.closeSync(rf);
          }
        }
      }
    } catch (_e) {
      hasValidLocal = false;
    }
    if (!hasValidLocal) {
      try {
        fileIo.unlinkSync(localPath);
      } catch (_e) {
      }
      const buf = await this.api.downloadModelAssetBytes(base, chosen.id, 'harmony', fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode || buf.byteLength < 4 || buf.byteLength > 64 * 1024 * 1024) {
        return;
      }
      const dlBytes = new Uint8Array(buf);
      if (!isValidGlbMagic(dlBytes) || sha256Hex(dlBytes) !== expectedSha) {
        return;
      }
      const tmpPath = `${localPath}.tmp`;
      const f = fileIo.openSync(tmpPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, buf);
      } finally {
        fileIo.closeSync(f);
      }
      fileIo.renameSync(tmpPath, localPath);
    }
    if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
      return;
    }
    this.activeModelUri = `file://${localPath}`;
    this.activeModelCamera = chosen.camera;
    this.activeModelParts = chosen.parts;
    this.bump();
  }

  private buildStreamQuery(): string {
    if (this.rawSnapshotObj === undefined) {
      return '';
    }
    const mods = asRecord(this.rawSnapshotObj['modules']);
    if (mods === undefined) {
      return '';
    }
    const parts: Array<string> = [];
    const keys = ['vehicle.primary', 'charger.primary', 'energy.summary', 'room.entertainment', 'room.living_room'];
    for (let i = 0; i < keys.length; i++) {
      const m = asRecord(mods[keys[i]]);
      if (m !== undefined) {
        const rev = numVal(m, 'rev', 0);
        if (rev > 0) {
          parts.push(`${keys[i]}:${rev}`);
        }
      }
    }
    if (parts.length === 0) {
      return '';
    }
    return `?cursors=${encodeURIComponent(parts.join(','))}`;
  }

  private disposeSocket(): void {
    this.wsGen++;
    if (this.pingTimerId >= 0) {
      clearInterval(this.pingTimerId);
      this.pingTimerId = -1;
    }
    if (this.reconnectTimerId >= 0) {
      clearTimeout(this.reconnectTimerId);
      this.reconnectTimerId = -1;
    }
    if (this.wsConn !== undefined) {
      const old = this.wsConn;
      this.wsConn = undefined;
      old.close().catch(() => {});
    }
    this.wsConnected = false;
  }

  private async runStreamTransition(fn: () => Promise<void>): Promise<void> {
    if (this.wsTaskPromise !== undefined) {
      await this.wsTaskPromise;
      return;
    }
    this.wsTaskPromise = fn();
    try {
      await this.wsTaskPromise;
    } finally {
      this.wsTaskPromise = undefined;
    }
  }

  async connectStream(): Promise<void> {
    if (this.demoMode || !this.isPaired() || !this.wsWantConnected) {
      return;
    }
    if (this.endpoints.getLabel() === '离线') {
      this.scheduleReconnect();
      return;
    }
    this.disposeSocket();
    const gen = this.wsGen;
    const base = this.endpoints.getBaseUrl();
    const query = this.buildStreamQuery();
    const wsUrl = this.endpoints.buildWsUrl(base, query);
    const httpAuthUrl = `${base}/v1/stream`;
    try {
      const conn = await this.api.openStream(wsUrl, httpAuthUrl, new GenStreamListener(this, gen), new LiveFence(this.modeGen, this.pairGen));
      if (gen !== this.wsGen || !this.wsWantConnected) {
        conn.close().catch(() => {});
        return;
      }
      this.wsConn = conn;
      this.pingTimerId = setInterval(() => {
        if (gen === this.wsGen && this.wsConn === conn && this.wsConnected) {
          conn.send('{"type":"ping"}').catch(() => {});
        }
      }, 25000);
    } catch (_e) {
      if (gen === this.wsGen && this.wsWantConnected) {
        this.scheduleReconnect();
      }
    }
  }

  closeStream(): void {
    this.wsWantConnected = false;
    this.disposeSocket();
  }

  private async reconnectStreamWithProbe(): Promise<void> {
    try {
      await this.runStreamTransition(async () => {
        if (!this.isPaired() || !this.wsWantConnected || this.wsConnected) {
          return;
        }
        this.wsReconnectFailures++;
        const prevBase = this.endpoints.getBaseUrl();
        await this.probeNetwork();
        if (!this.isPaired() || !this.wsWantConnected) {
          return;
        }
        if (this.endpoints.getLabel() === '离线') {
          this.scheduleReconnect();
          return;
        }
        if (this.endpoints.getBaseUrl() !== prevBase || this.wsReconnectFailures >= 2) {
          await this.syncAll(false);
          if (!this.isPaired() || !this.wsWantConnected) {
            return;
          }
        }
        await this.connectStream();
      });
    } finally {
      if (this.isPaired() && this.wsWantConnected && !this.wsConnected && this.reconnectTimerId < 0) {
        this.scheduleReconnect();
      }
    }
  }

  private scheduleReconnect(): void {
    if (this.demoMode || !this.isPaired() || !this.wsWantConnected || this.reconnectTimerId >= 0) {
      return;
    }
    const delays = [5000, 15000, 30000, 60000];
    const delayMs = delays[Math.min(this.wsReconnectFailures, delays.length - 1)];
    this.reconnectTimerId = setTimeout(() => {
      this.reconnectTimerId = -1;
      this.reconnectStreamWithProbe().catch(() => {});
    }, delayMs);
  }

  handleStreamStatus(gen: number, connected: boolean): void {
    if (gen !== this.wsGen) {
      return;
    }
    this.onStatusChange(connected);
  }

  handleStreamFrame(gen: number, frameText: string): void {
    if (gen !== this.wsGen) {
      return;
    }
    this.onFrame(frameText);
  }

  onStatusChange(connected: boolean): void {
    const changed = this.wsConnected !== connected;
    this.wsConnected = connected;
    if (connected) {
      this.wsReconnectFailures = 0;
    }
    if (changed) {
      this.bump();
    }
    if (!connected && this.wsWantConnected && !this.demoMode) {
      this.scheduleReconnect();
    }
  }

  onFrame(frameText: string): void {
    try {
      const rec = asRecord(JSON.parse(frameText) as Object);
      if (rec === undefined) {
        return;
      }
      const ftype = strVal(rec, 'type', '');
      if (ftype === 'pong') {
        return;
      }
      if (ftype === 'resync_required') {
        this.syncAll(false);
        return;
      }
      if (ftype === 'command_update') {
        const cmd = asRecord(rec['command']);
        const msg = strVal(cmd, 'message', '');
        if (msg.length > 0) {
          this.statusBanner = msg;
          this.lastError = '';
          this.toastSeq++;
          this.bump();
        }
        return;
      }
      if (ftype === 'patch') {
        this.applyPatchFrame(rec);
      }
    } catch (_e) {
    }
  }

  private applyPatchFrame(frame: Record<string, Object>): void {
    if (this.rawSnapshotObj === undefined) {
      this.syncAll(false);
      return;
    }
    const modId = strVal(frame, 'module', '');
    const allowedMods = ['vehicle.primary', 'charger.primary', 'energy.summary', 'room.entertainment', 'room.living_room'];
    const mods = asRecord(this.rawSnapshotObj['modules']);
    if (mods === undefined || allowedMods.indexOf(modId) < 0) {
      return;
    }
    const modObj = asRecord(mods[modId]);
    if (modObj === undefined) {
      this.syncAll(false);
      return;
    }
    const dataObj = asRecord(modObj['data']);
    if (dataObj === undefined) {
      return;
    }
    modObj['rev'] = numVal(frame, 'rev', numVal(modObj, 'rev', 0));
    modObj['controlRev'] = numVal(frame, 'controlRev', numVal(frame, 'ctrlRev', numVal(modObj, 'controlRev', 0)));
    const changed = asRecord(frame['changed']);
    if (changed !== undefined) {
      const keys = Object.keys(changed);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k === '__proto__' || k === 'prototype' || k === 'constructor') {
          continue;
        }
        if (k === 'stale') {
          modObj['stale'] = changed[k];
        } else {
          dataObj[k] = changed[k];
        }
      }
    }
    const removedObj = frame['removed'];
    if (Array.isArray(removedObj) && removedObj.length > 0) {
      this.syncAll(false);
      return;
    }
    const serialized = JSON.stringify(this.rawSnapshotObj);
    this.snapshot = parseSnapshotJson(serialized);
    this.savePref('cachedSnapshotJson', serialized);
    this.pushWidgetUpdate();
    HuaweiFeatures.getInstance().syncChargingLiveView(this.snapshot).catch(() => {});
    this.bump();
  }

  getExpectedControlRev(resourceId: string): number {
    if (resourceId === 'vehicle.primary') {
      return this.snapshot.vehicle.controlRev;
    }
    if (resourceId === 'charger.primary') {
      return this.snapshot.charger.controlRev;
    }
    if (resourceId === 'room.entertainment') {
      return this.snapshot.entertainment.controlRev;
    }
    if (resourceId === 'room.living_room') {
      return this.snapshot.livingRoom.controlRev;
    }
    return 0;
  }

  private scheduleCompleteClear(): void {
    if (this.completeTimerId >= 0) {
      clearTimeout(this.completeTimerId);
    }
    this.completeTimerId = setTimeout(() => {
      this.completeTimerId = -1;
      this.completedActionLabel = '';
      this.bump();
    }, 2400);
  }

  private isL3Action(resourceId: string, actionId: string): boolean {
    if (resourceId === 'charger.primary' && actionId === 'guest_allow') {
      return true;
    }
    if (resourceId === 'vehicle.primary' && actionId === 'sentry_off') {
      return true;
    }
    return false;
  }

  private authTitleForAction(resourceId: string, actionId: string): string {
    if (resourceId === 'vehicle.primary' && actionId === 'sentry_off') {
      return '确认关闭哨兵守护';
    }
    if (resourceId === 'charger.primary' && actionId === 'guest_allow') {
      return '确认放行访客充电';
    }
    return '系统人脸/指纹高危确认';
  }

  async upgradeActionKeyToBiometric(authTitle: string = '激活系统人脸/指纹高危控车密钥'): Promise<boolean> {
    if (!this.isPaired() || this.demoMode) {
      return false;
    }
    const entryModeGen = this.modeGen;
    const entryPairGen = this.pairGen;
    const fence = new LiveFence(entryModeGen, entryPairGen);
    const ensureActive = (): void => {
      if (this.demoMode || entryModeGen !== this.modeGen || entryPairGen !== this.pairGen || !this.isPaired()) {
        throw new Error('已切换为演示模式或未配对，已取消密钥升级');
      }
    };
    const base = this.endpoints.getBaseUrl();
    const remote = await this.api.fetchActionKeyStatus(base, fence);
    ensureActive();
    if (remote.actionKeyPolicy === 'biometric_v2') {
      const existingBioHash = await existingBioActionPubHashHex();
      ensureActive();
      if (existingBioHash.length > 0 && existingBioHash === remote.actionPubHash) {
        await deleteLegacyActionKey();
        ensureActive();
        this.actionKeyPolicy = remote.actionKeyPolicy;
        this.actionKeyVersion = remote.actionKeyVersion;
        this.savePref('actionKeyPolicy', this.actionKeyPolicy);
        this.savePref('actionKeyVersion', `${this.actionKeyVersion}`);
        this.bump();
        return true;
      }
      throw new Error('人脸/指纹高危密钥已失效或变更，请前往设置取消配对后重新配对');
    }
    if (remote.actionKeyPolicy !== 'legacy') {
      throw new Error('当前密钥策略不支持升级，请重新配对');
    }

    const bioPub = await exportBioActionPublicKeyBase64();
    const bioHash = await getBioActionPubHashHex();
    ensureActive();

    const ch = await this.api.requestActionKeyChallenge(base, bioPub, fence);
    ensureActive();
    const nowSec = Math.floor(Date.now() / 1000);
    if (
      ch.challengeId.length === 0 ||
      ch.nonce.length === 0 ||
      ch.newPubHash !== bioHash ||
      ch.oldKeyVersion !== remote.actionKeyVersion ||
      ch.expiresAt <= nowSec ||
      hasControlNewline([ch.challengeId, this.deviceId, ch.newPubHash, ch.nonce])
    ) {
      throw new Error('换键挑战校验失败，已拒绝签名');
    }
    const sigs = await signActionKeyRotation(
      ch.challengeId,
      this.deviceId,
      ch.newPubHash,
      ch.oldKeyVersion,
      ch.nonce,
      ch.expiresAt,
      remote.actionPubHash,
      true,
      authTitle
    );
    ensureActive();
    const updated = await this.api.commitActionKeyRotation(
      base,
      ch.challengeId,
      bioPub,
      sigs.oldSignature,
      sigs.newSignature,
      fence
    );
    await deleteLegacyActionKey();
    ensureActive();
    this.actionKeyPolicy = updated.actionKeyPolicy;
    this.actionKeyVersion = updated.actionKeyVersion;
    this.savePref('actionKeyPolicy', this.actionKeyPolicy);
    this.savePref('actionKeyVersion', `${this.actionKeyVersion}`);
    this.statusBanner = '已升级至系统人脸/指纹硬件高危密钥';
    this.toastSeq++;
    this.bump();
    return true;
  }

  async triggerActionKeyUpgradeManual(): Promise<void> {
    if (this.demoMode) {
      return;
    }
    const mGen = this.modeGen;
    const pGen = this.pairGen;
    this.busyAction = true;
    this.lastError = '';
    this.bump();
    try {
      await this.upgradeActionKeyToBiometric('升级系统人脸/指纹高危密钥');
    } catch (e) {
      const msg = this.formatErr(e as Object, '硬件密钥升级失败');
      if (this.canShowLiveError(mGen, pGen)) {
        this.lastError = msg;
        this.toastSeq++;
      }
    } finally {
      this.busyAction = false;
      this.bump();
    }
  }

  async sendCommand(
    resourceId: string,
    actionId: string,
    paramsJson: string = '{}',
    isL3HighRisk: boolean = false,
    pinnedRev?: number,
    pinnedCycleId?: string
  ): Promise<CommandResult> {
    if (this.completeTimerId >= 0) {
      clearTimeout(this.completeTimerId);
      this.completeTimerId = -1;
    }
    const requireL3 = isL3HighRisk || this.isL3Action(resourceId, actionId);
    this.pendingActionKey = `${resourceId}:${actionId}`;
    this.pendingActionLabel = describePendingAction(resourceId, actionId);
    this.completedActionLabel = '';
    this.busyAction = true;
    this.lastError = '';
    this.bump();

    if (this.demoMode) {
      const demoEntryGen = this.modeGen;
      try {
        await new Promise<void>((resolve) => {
          setTimeout(() => {
            resolve();
          }, 680);
        });
        if (!this.demoMode || demoEntryGen !== this.modeGen) {
          this.pendingActionKey = '';
          this.pendingActionLabel = '';
          throw new Error('演示模式状态已变化，已取消本次控制');
        }
        const demoMsg = applyDemoCommand(this.demoSnapshot, resourceId, actionId, paramsJson);
        const refreshed = new SnapshotData();
        refreshed.epoch = `demo_${Date.now()}`;
        refreshed.generatedAt = Math.floor(Date.now() / 1000);
        refreshed.upstreamConnected = this.demoSnapshot.upstreamConnected;
        refreshed.vehicle = this.demoSnapshot.vehicle;
        refreshed.charger = this.demoSnapshot.charger;
        refreshed.energy = this.demoSnapshot.energy;
        refreshed.entertainment = this.demoSnapshot.entertainment;
        refreshed.livingRoom = this.demoSnapshot.livingRoom;
        this.demoSnapshot = refreshed;
        this.triggerHaptic(22);
        this.pendingActionKey = '';
        this.pendingActionLabel = '';
        this.completedActionLabel = demoMsg;
        this.scheduleCompleteClear();
        const out = new CommandResult();
        out.commandId = `demo_${Date.now()}`;
        out.resourceId = resourceId;
        out.actionId = actionId;
        out.status = 'ok';
        out.message = demoMsg;
        return out;
      } finally {
        this.busyAction = false;
        this.bump();
      }
    }

    const entryModeGen = this.modeGen;
    const entryPairGen = this.pairGen;
    const fence = new LiveFence(entryModeGen, entryPairGen);
    const ensureLiveAllowed = (): void => {
      if (this.demoMode || entryModeGen !== this.modeGen || entryPairGen !== this.pairGen || !this.isPaired()) {
        throw new Error('已切换为演示模式或未配对，已取消本次控制');
      }
    };

    const base = this.endpoints.getBaseUrl();
    const idemKey = `hm_${randomBase64Url(12)}`;
    const expectedRev = this.getExpectedControlRev(resourceId);
    const plugCycleId = resourceId === 'charger.primary' ? this.snapshot.charger.plugCycleId : '';
    if (
      (pinnedRev !== undefined && pinnedRev !== expectedRev) ||
      (pinnedCycleId !== undefined && pinnedCycleId !== plugCycleId)
    ) {
      this.triggerHaptic(45);
      this.pendingActionKey = '';
      this.pendingActionLabel = '';
      this.completedActionLabel = '';
      this.lastError = '设备或插枪状态在确认期间已变化，请重新确认';
      this.toastSeq++;
      this.busyAction = false;
      this.bump();
      throw new Error(this.lastError);
    }

    const runOnce = async (): Promise<CommandResult> => {
      ensureLiveAllowed();
      let challengeId = '';
      let actionSig = '';
      if (requireL3) {
        if (this.actionKeyPolicy !== 'biometric_v2') {
          await this.upgradeActionKeyToBiometric('激活系统人脸/指纹高危密钥');
          ensureLiveAllowed();
        }
        const ch = await this.api.requestChallenge(
          base,
          resourceId,
          actionId,
          paramsJson,
          expectedRev,
          plugCycleId,
          idemKey,
          fence
        );
        ensureLiveAllowed();
        const localHash = canonicalParamsSha256Hex(paramsJson);
        const nowSec = Math.floor(Date.now() / 1000);
        if (
          ch.challengeId.length === 0 ||
          ch.nonce.length === 0 ||
          ch.paramsHash !== localHash ||
          ch.expectedControlRev !== expectedRev ||
          ch.plugCycleId !== plugCycleId ||
          ch.expiresAt <= nowSec ||
          hasControlNewline([ch.challengeId, this.deviceId, resourceId, actionId, ch.paramsHash, ch.plugCycleId, idemKey, ch.nonce])
        ) {
          throw new Error('服务端高危挑战与本地操作不一致，已拒绝签名');
        }
        challengeId = ch.challengeId;
        actionSig = await signL3Challenge(
          ch.challengeId,
          this.deviceId,
          resourceId,
          actionId,
          ch.paramsHash,
          ch.expectedControlRev,
          ch.plugCycleId,
          idemKey,
          ch.nonce,
          this.authTitleForAction(resourceId, actionId)
        );
      }

      ensureLiveAllowed();
      return await this.api.executeCommand(
        base,
        resourceId,
        actionId,
        paramsJson,
        expectedRev,
        plugCycleId,
        idemKey,
        challengeId,
        actionSig,
        requireL3,
        fence
      );
    };

    try {
      let res: CommandResult;
      try {
        res = await runOnce();
      } catch (innerErr) {
        if (innerErr instanceof ApiError && innerErr.code === 'action_key_upgrade_required' && requireL3) {
          ensureLiveAllowed();
          await this.upgradeActionKeyToBiometric('升级人脸/指纹密钥后重试');
          ensureLiveAllowed();
          res = await runOnce();
        } else {
          throw innerErr as Error;
        }
      }
      if (this.demoMode || entryModeGen !== this.modeGen || entryPairGen !== this.pairGen) {
        this.pendingActionKey = '';
        this.pendingActionLabel = '';
        this.completedActionLabel = '';
        return res;
      }
      const hapticMs = (res.status === 'confirmed' || res.status === 'ok')
        ? 28
        : ((res.status === 'rejected' || res.status === 'uncertain') ? 45 : 14);
      this.triggerHaptic(hapticMs);
      const doneText = res.message.length > 0 ? res.message : '指令已执行';
      this.pendingActionKey = '';
      this.pendingActionLabel = '';
      this.completedActionLabel = doneText;
      this.scheduleCompleteClear();
      this.lastError = '';
      this.syncAll(false);
      return res;
    } catch (e) {
      this.triggerHaptic(45);
      this.pendingActionKey = '';
      this.pendingActionLabel = '';
      this.completedActionLabel = '';
      const msg = this.formatErr(e as Object, '执行失败');
      if (!this.demoMode && entryModeGen === this.modeGen && entryPairGen === this.pairGen) {
        this.lastError = msg;
        this.toastSeq++;
      }
      throw new Error(msg);
    } finally {
      this.busyAction = false;
      this.bump();
    }
  }

  async syncAutomations(showToastOnErr: boolean = false): Promise<void> {
    if (this.demoMode) {
      this.bump();
      return;
    }
    if (!this.isPaired()) {
      return;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    try {
      const raw = await this.api.fetchAutomationsRaw(this.endpoints.getBaseUrl(), fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode || !this.isPaired()) {
        return;
      }
      const parsed = parseAutomationsJson(raw);
      this.automations = parsed.rules;
      this.automationRuns = parsed.runs;
      this.savePref('cachedAutomationsJson', raw);
      this.bump();
    } catch (e) {
      if (showToastOnErr && pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.lastError = this.formatErr(e as Object, '读取自动化规则失败');
        this.toastSeq++;
        this.bump();
      }
    }
  }

  async saveAutomationRule(rule: AutomationRule, isCreate: boolean): Promise<boolean> {
    if (this.demoMode) {
      const next = this.demoAutomations.slice();
      if (isCreate || rule.id.length === 0) {
        rule.id = `demo_${Date.now()}`;
        next.unshift(rule);
      } else {
        let replaced = false;
        for (let i = 0; i < next.length; i++) {
          if (next[i].id === rule.id) {
            next[i] = rule;
            replaced = true;
            break;
          }
        }
        if (!replaced) {
          next.unshift(rule);
        }
      }
      this.demoAutomations = next;
      this.statusBanner = isCreate ? `演示模式：已创建规则「${rule.name}」` : `演示模式：已更新规则「${rule.name}」`;
      this.toastSeq++;
      this.triggerHaptic(18);
      this.bump();
      return true;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    try {
      const payload = serializeAutomationRuleJson(rule);
      const base = this.endpoints.getBaseUrl();
      if (isCreate || rule.id.length === 0) {
        await this.api.createAutomationRaw(base, payload, fence);
      } else {
        await this.api.updateAutomationRaw(base, rule.id, payload, fence);
      }
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return false;
      }
      await this.syncAutomations(false);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return false;
      }
      this.statusBanner = isCreate ? `已创建规则「${rule.name}」` : `已保存规则「${rule.name}」`;
      this.toastSeq++;
      this.triggerHaptic(18);
      this.bump();
      return true;
    } catch (e) {
      if (pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.lastError = this.formatErr(e as Object, '保存规则失败');
        this.toastSeq++;
        this.bump();
      }
      return false;
    }
  }

  async toggleAutomationRule(ruleId: string, enabled: boolean): Promise<void> {
    if (this.demoMode) {
      const next = this.demoAutomations.slice();
      for (let i = 0; i < next.length; i++) {
        if (next[i].id === ruleId) {
          next[i].enabled = enabled;
        }
      }
      this.demoAutomations = next;
      this.triggerHaptic(12);
      this.bump();
      return;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    try {
      await this.api.toggleAutomationRaw(this.endpoints.getBaseUrl(), ruleId, enabled, fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return;
      }
      await this.syncAutomations(false);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return;
      }
      this.triggerHaptic(12);
    } catch (e) {
      if (pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.lastError = this.formatErr(e as Object, '切换规则状态失败');
        this.toastSeq++;
        this.bump();
      }
    }
  }

  async deleteAutomationRule(ruleId: string): Promise<boolean> {
    if (this.demoMode) {
      const next: Array<AutomationRule> = [];
      for (let i = 0; i < this.demoAutomations.length; i++) {
        if (this.demoAutomations[i].id !== ruleId) {
          next.push(this.demoAutomations[i]);
        }
      }
      this.demoAutomations = next;
      this.statusBanner = '演示模式：已删除规则';
      this.toastSeq++;
      this.triggerHaptic(18);
      this.bump();
      return true;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    try {
      await this.api.deleteAutomationRaw(this.endpoints.getBaseUrl(), ruleId, fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return false;
      }
      await this.syncAutomations(false);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return false;
      }
      this.statusBanner = '已删除自动化规则';
      this.toastSeq++;
      this.triggerHaptic(18);
      this.bump();
      return true;
    } catch (e) {
      if (pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.lastError = this.formatErr(e as Object, '删除规则失败');
        this.toastSeq++;
        this.bump();
      }
      return false;
    }
  }

  async runAutomationRule(rule: AutomationRule, dryRun: boolean): Promise<void> {
    if (this.demoMode) {
      const summary = executeDemoAutomation(this.demoSnapshot, rule, dryRun);
      const nowSec = Math.floor(Date.now() / 1000);
      if (!dryRun) {
        const refreshed = new SnapshotData();
        refreshed.epoch = `demo_${Date.now()}`;
        refreshed.generatedAt = nowSec;
        refreshed.upstreamConnected = this.demoSnapshot.upstreamConnected;
        refreshed.vehicle = this.demoSnapshot.vehicle;
        refreshed.charger = this.demoSnapshot.charger;
        refreshed.energy = this.demoSnapshot.energy;
        refreshed.entertainment = this.demoSnapshot.entertainment;
        refreshed.livingRoom = this.demoSnapshot.livingRoom;
        this.demoSnapshot = refreshed;
      }
      const run = new AutomationRun();
      run.id = Date.now();
      run.ruleId = rule.id;
      run.ruleName = rule.name;
      run.triggerSource = dryRun ? 'dry_run' : 'manual';
      run.status = dryRun ? 'dry_ok' : 'ok';
      run.summary = summary;
      run.executedAt = nowSec;
      const runsNext = [run].concat(this.demoAutomationRuns.slice(0, 29));
      this.demoAutomationRuns = runsNext;
      const nextRules = this.demoAutomations.slice();
      for (let i = 0; i < nextRules.length; i++) {
        if (nextRules[i].id === rule.id) {
          nextRules[i].lastStatus = run.status;
          nextRules[i].lastMessage = summary;
          if (!dryRun) {
            nextRules[i].lastTriggeredAt = nowSec;
          }
        }
      }
      this.demoAutomations = nextRules;
      this.statusBanner = dryRun ? `演练完成：${summary}` : `已执行「${rule.name}」`;
      this.toastSeq++;
      this.triggerHaptic(24);
      this.bump();
      return;
    }
    const pGen = this.pairGen;
    const mGen = this.modeGen;
    const fence = new LiveFence(mGen, pGen);
    this.busyAction = true;
    this.bump();
    try {
      const raw = await this.api.runAutomationRaw(this.endpoints.getBaseUrl(), rule.id, dryRun, fence);
      if (pGen !== this.pairGen || mGen !== this.modeGen || this.demoMode) {
        return;
      }
      const rec = asRecord(JSON.parse(raw) as Object);
      const summary = strVal(rec, 'summary', dryRun ? '演练完成' : '规则已执行');
      this.statusBanner = summary;
      this.toastSeq++;
      this.triggerHaptic(24);
      await this.syncAutomations(false);
      if (!dryRun && pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.syncAll(false);
      }
    } catch (e) {
      if (pGen === this.pairGen && mGen === this.modeGen && !this.demoMode) {
        this.lastError = this.formatErr(e as Object, dryRun ? '演练失败' : '执行规则失败');
        this.toastSeq++;
        this.triggerHaptic(40);
      }
    } finally {
      this.busyAction = false;
      this.bump();
    }
  }
}
