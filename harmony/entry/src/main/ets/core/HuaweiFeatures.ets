import { common, ConfigurationConstant, Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Callback } from '@kit.BasicServicesKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { asRecord, numVal, SnapshotData, strVal } from './Models';

const DOMAIN = 0x0001;
const PREF_FEATURES = 'domikia_features_v1';
const LIVE_VIEW_ID = 202607;

export class HuaweiFeatures {
  private static instance: HuaweiFeatures | undefined = undefined;

  private ctx: common.Context | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;

  private handOverride: string = 'auto';
  private detectedOperating: motion.OperatingHandStatus = motion.OperatingHandStatus.UNKNOWN_STATUS;
  private detectedHolding: motion.HoldingHandStatus = motion.HoldingHandStatus.UNKNOWN_STATUS;
  private activeHand: string = 'center';
  private handStatusText: string = '居中（自动）';
  private motionSubscribed: boolean = false;
  private handSensorSupported: boolean = true;
  private lastOperatingTs: number = 0;
  private lastHoldingTs: number = 0;
  private lastCommittedHand: string = '';
  private lastCommittedLabel: string = '';
  private lastCommittedOverride: string = '';

  private themeMode: string = 'auto';
  private isDarkMode: boolean = true;
  private lastSystemColorMode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  private themeChangedCb: ((isDark: boolean) => void) | undefined = undefined;

  private liveViewActive: boolean = false;
  private liveViewBlockedByEntitlement: boolean = false;
  private liveViewStatusText: string = '检测中';
  private liveViewGen: number = 0;
  private liveViewQueue: Promise<void> = Promise.resolve();
  private sequence: number = 1;
  private liveViewStopPending: boolean = false;
  private liveViewReconciledForIsolation: boolean = false;
  private liveViewStopRetryTimerId: number = -1;
  private liveViewStopRetryAttempts: number = 0;
  private pendingStopSnap: SnapshotData | undefined = undefined;

  private readonly operatingCb: Callback<motion.OperatingHandStatus> = (status: motion.OperatingHandStatus) => {
    this.detectedOperating = status;
    this.lastOperatingTs = Date.now();
    if (this.handOverride === 'auto') {
      this.commitHandState();
    }
  };

  private readonly holdingCb: Callback<motion.HoldingHandStatus> = (status: motion.HoldingHandStatus) => {
    this.detectedHolding = status;
    this.lastHoldingTs = Date.now();
    if (this.handOverride === 'auto') {
      this.commitHandState();
    }
  };

  private constructor() {}

  static getInstance(): HuaweiFeatures {
    if (HuaweiFeatures.instance === undefined) {
      HuaweiFeatures.instance = new HuaweiFeatures();
    }
    return HuaweiFeatures.instance;
  }

  init(context: common.Context): void {
    if (this.prefs !== undefined) {
      return;
    }
    this.ctx = context;
    const opts: preferences.Options = { name: PREF_FEATURES };
    this.prefs = preferences.getPreferencesSync(context, opts);
    const saved = this.prefs.getSync('handOverride', 'auto') as string;
    if (saved === 'left' || saved === 'center' || saved === 'right' || saved === 'auto') {
      this.handOverride = saved;
    }
    const savedTheme = this.prefs.getSync('themeMode', 'auto') as string;
    if (savedTheme === 'auto' || savedTheme === 'light' || savedTheme === 'dark') {
      this.themeMode = savedTheme;
    }
    this.applyAppColorMode();
    this.commitHandState();
    this.checkLiveViewCapability().catch(() => {});
  }

  setThemeChangeListener(cb: (isDark: boolean) => void): void {
    this.themeChangedCb = cb;
  }

  getThemeMode(): string {
    return this.themeMode;
  }

  isDarkTheme(): boolean {
    return this.isDarkMode;
  }

  setThemeMode(mode: string): void {
    if (mode !== 'auto' && mode !== 'light' && mode !== 'dark') {
      return;
    }
    this.themeMode = mode;
    if (this.prefs !== undefined) {
      this.prefs.putSync('themeMode', mode);
      this.prefs.flush();
    }
    this.applyAppColorMode();
    this.recomputeDarkState();
  }

  syncSystemColorMode(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    if (colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT ||
      colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      this.lastSystemColorMode = colorMode;
    }
    this.recomputeDarkState();
  }

  private applyAppColorMode(): void {
    if (this.ctx === undefined) {
      return;
    }
    let target = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    if (this.themeMode === 'light') {
      target = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    } else if (this.themeMode === 'dark') {
      target = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    try {
      this.ctx.getApplicationContext().setColorMode(target);
    } catch (_e) {
    }
  }

  private recomputeDarkState(): void {
    let dark = this.lastSystemColorMode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    if (this.themeMode === 'light') {
      dark = false;
    } else if (this.themeMode === 'dark') {
      dark = true;
    }
    this.isDarkMode = dark;
    AppStorage.setOrCreate('themeMode', this.themeMode);
    AppStorage.setOrCreate('isDarkMode', dark);
    if (this.themeChangedCb !== undefined) {
      this.themeChangedCb(dark);
    }
  }

  getHandOverride(): string {
    return this.handOverride;
  }

  setHandOverride(mode: string): void {
    if (mode !== 'auto' && mode !== 'left' && mode !== 'center' && mode !== 'right') {
      return;
    }
    this.handOverride = mode;
    if (this.prefs !== undefined) {
      this.prefs.putSync('handOverride', mode);
      this.prefs.flush();
    }
    this.commitHandState();
  }

  startMotionAwareness(): void {
    if (this.motionSubscribed) {
      return;
    }
    let opOk = false;
    let holdOk = false;
    try {
      this.detectedOperating = motion.getRecentOperatingHandStatus();
    } catch (e) {
      this.logErr('getRecentOperatingHandStatus', e as Object);
    }
    try {
      motion.on('operatingHandChanged', this.operatingCb);
      opOk = true;
    } catch (e) {
      const code = this.extractErrCode(e as Object);
      if (code === 801) {
        this.handSensorSupported = false;
      }
      this.logErr('motion.on operatingHandChanged', e as Object);
    }
    try {
      motion.on('holdingHandChanged', this.holdingCb);
      holdOk = true;
    } catch (e) {
      const code = this.extractErrCode(e as Object);
      if (code === 801 && !opOk) {
        this.handSensorSupported = false;
      }
      this.logErr('motion.on holdingHandChanged', e as Object);
    }
    this.motionSubscribed = opOk || holdOk;
    if (!this.handSensorSupported && this.handOverride === 'auto') {
      this.handStatusText = '设备不支持感知 · 居中';
    }
    this.commitHandState();
  }

  stopMotionAwareness(): void {
    if (!this.motionSubscribed) {
      return;
    }
    try {
      motion.off('operatingHandChanged', this.operatingCb);
    } catch (_e) {
    }
    try {
      motion.off('holdingHandChanged', this.holdingCb);
    } catch (_e) {
    }
    this.motionSubscribed = false;
  }

  private resolveOperating(): [string, string] {
    if (this.detectedOperating === motion.OperatingHandStatus.LEFT_HAND_OPERATED) {
      return ['left', '智感 · 左手操作'];
    }
    if (this.detectedOperating === motion.OperatingHandStatus.RIGHT_HAND_OPERATED) {
      return ['right', '智感 · 右手操作'];
    }
    return ['', ''];
  }

  private resolveHolding(): [string, string] {
    if (this.detectedHolding === motion.HoldingHandStatus.LEFT_HAND_HELD) {
      return ['left', '智感 · 左手握持'];
    }
    if (this.detectedHolding === motion.HoldingHandStatus.RIGHT_HAND_HELD) {
      return ['right', '智感 · 右手握持'];
    }
    if (this.detectedHolding === motion.HoldingHandStatus.BOTH_HANDS_HELD) {
      return ['center', '智感 · 双手握持'];
    }
    return ['', ''];
  }

  private commitHandState(): void {
    let next = 'center';
    let label = '居中';
    if (this.handOverride !== 'auto') {
      next = this.handOverride;
      const modeName = next === 'left' ? '左手' : (next === 'right' ? '右手' : '居中');
      label = `手动 · ${modeName}`;
    } else if (!this.handSensorSupported) {
      next = 'center';
      label = '居中（无传感器）';
    } else {
      const holdPair = this.resolveHolding();
      const opPair = this.resolveOperating();
      if (this.lastHoldingTs >= this.lastOperatingTs && holdPair[0] !== '') {
        next = holdPair[0];
        label = holdPair[1];
      } else if (opPair[0] !== '') {
        next = opPair[0];
        label = opPair[1];
      } else if (holdPair[0] !== '') {
        next = holdPair[0];
        label = holdPair[1];
      } else {
        next = 'center';
        label = this.motionSubscribed ? '智感 · 待识别' : '居中';
      }
    }
    if (next === this.lastCommittedHand &&
      label === this.lastCommittedLabel &&
      this.handOverride === this.lastCommittedOverride) {
      return;
    }
    this.lastCommittedHand = next;
    this.lastCommittedLabel = label;
    this.lastCommittedOverride = this.handOverride;
    this.activeHand = next;
    this.handStatusText = label;
    AppStorage.setOrCreate('activeHand', this.activeHand);
    AppStorage.setOrCreate('handOverride', this.handOverride);
    AppStorage.setOrCreate('handStatusText', this.handStatusText);
  }

  async checkLiveViewCapability(): Promise<void> {
    try {
      const enabled = await liveViewManager.isLiveViewEnabled();
      hilog.info(DOMAIN, 'Domikia', 'LiveView isLiveViewEnabled=%{public}s', `${enabled}`);
      if (this.liveViewBlockedByEntitlement) {
        return;
      }
      this.liveViewStatusText = enabled ? '系统已开启（充电时激活）' : '系统实况窗未开启';
      AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
    } catch (e) {
      const desc = this.logErr('isLiveViewEnabled', e as Object);
      this.liveViewStatusText = desc;
      AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
    }
  }

  private async buildClickWantAgent(): Promise<WantAgent | undefined> {
    if (this.ctx === undefined) {
      return undefined;
    }
    const want: Want = {
      bundleName: 'org.domikia.app',
      abilityName: 'EntryAbility',
      parameters: {
        'targetTab': 1
      }
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    try {
      return await wantAgent.getWantAgent(info);
    } catch (_e) {
      return undefined;
    }
  }

  private buildChargingLiveView(snap: SnapshotData, clickAction: WantAgent | undefined, previewOnly: boolean, forStop: boolean = false): liveViewManager.LiveView {
    const soc = forStop ? 0 : Math.max(0, Math.min(100, Math.round(snap.vehicle.socPct)));
    const kw = snap.charger.hasPower ? (snap.charger.powerW / 1000).toFixed(1) : '0.0';
    const target = snap.charger.effectiveMaxSocPct;
    const vehName = snap.vehicle.name.length > 0 ? snap.vehicle.name : '我的座驾';
    const titleText = forStop ? '我的座驾' : (previewOnly && !snap.charger.charging ? `${vehName} · 实况预览` : `${vehName} 充电中`);
    const subText = forStop
      ? '已结束'
      : (snap.charger.charging ? `${soc}% → ${target}% · ${kw} kW` : `${soc}% · ${snap.charger.statusDesc}`);
    const bgColor = forStop ? '#FF151C2B' : (snap.charger.charging ? '#FF0F2B23' : '#FF151C2B');
    const accentColor = forStop ? '#FF5B7CFA' : (snap.charger.charging ? '#FF28C794' : '#FF5B7CFA');

    const richLine: liveViewManager.RichText = {
      text: subText,
      textColor: accentColor
    };
    const layout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: soc,
      color: accentColor,
      backgroundColor: '#33FFFFFF',
      indicatorType: liveViewManager.IndicatorType.INDICATOR_TYPE_UP,
      indicatorIcon: 'lv_bolt.png',
      lineType: liveViewManager.LineType.LINE_TYPE_THICK_SOLID_LINE,
      nodeIcons: ['lv_dot.png', 'lv_dot.png']
    };
    const primary: liveViewManager.PrimaryData = {
      title: titleText,
      content: [richLine],
      keepTime: forStop ? 0 : (previewOnly ? 1 : 15),
      clickAction: clickAction,
      layoutData: layout
    };
    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: 1,
      icon: 'lv_bolt.png',
      title: '⚡',
      content: `${soc}%`,
      backgroundColor: bgColor
    };
    const data: liveViewManager.LiveViewData = {
      primary: primary,
      capsule: capsule
    };
    this.sequence++;
    const lv: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: 'PROGRESS',
      sequence: this.sequence,
      liveViewData: data
    };
    return lv;
  }

  private enqueueLiveViewOp(op: () => Promise<void>): Promise<void> {
    const next = this.liveViewQueue.then(op, op);
    this.liveViewQueue = next.catch(() => {});
    return next;
  }

  private enqueueLiveViewString(op: () => Promise<string>): Promise<string> {
    const next = this.liveViewQueue.then(op, op);
    this.liveViewQueue = next.then(() => {}, () => {});
    return next;
  }

  private isLiveViewAlreadyGone(code: number): boolean {
    return code === 1003500004 || code === 1003500005 || code === 1003500009 || code === 1003500010;
  }

  private async syncSequenceFromActiveLiveView(): Promise<boolean> {
    try {
      const active = await liveViewManager.getActiveLiveView(LIVE_VIEW_ID);
      if (active.sequence !== undefined && active.sequence >= 0 && active.sequence < 2147483647 && active.sequence >= this.sequence) {
        this.sequence = active.sequence;
      }
      return false;
    } catch (e) {
      const code = this.extractErrCode(e as Object);
      if (code === 1003500005) {
        this.liveViewBlockedByEntitlement = true;
      }
      if (this.isLiveViewAlreadyGone(code)) {
        return true;
      }
      this.logErr('getActiveLiveView', e as Object);
      return false;
    }
  }

  private async performStopLiveView(snap: SnapshotData): Promise<boolean> {
    const wa = await this.buildClickWantAgent();
    const lv = this.buildChargingLiveView(snap, wa, false, true);
    try {
      await liveViewManager.stopLiveView(lv);
      return true;
    } catch (e) {
      const code = this.extractErrCode(e as Object);
      if (code === 1003500005) {
        this.liveViewBlockedByEntitlement = true;
      }
      if (this.isLiveViewAlreadyGone(code)) {
        return true;
      }
      if (code === 1003500011) {
        const gone = await this.syncSequenceFromActiveLiveView();
        if (gone) {
          return true;
        }
        const lvRetry = this.buildChargingLiveView(snap, wa, false, true);
        try {
          await liveViewManager.stopLiveView(lvRetry);
          return true;
        } catch (retryErr) {
          const retryCode = this.extractErrCode(retryErr as Object);
          if (retryCode === 1003500005) {
            this.liveViewBlockedByEntitlement = true;
          }
          if (this.isLiveViewAlreadyGone(retryCode)) {
            return true;
          }
          this.logErr('stopLiveView.retry', retryErr as Object);
          return false;
        }
      }
      this.logErr('stopLiveView', e as Object);
      return false;
    }
  }

  private clearStopRetryTimer(): void {
    if (this.liveViewStopRetryTimerId >= 0) {
      clearTimeout(this.liveViewStopRetryTimerId);
      this.liveViewStopRetryTimerId = -1;
    }
  }

  cleanupLiveViewTimers(): void {
    this.clearStopRetryTimer();
  }

  private scheduleStopRetry(gen: number): void {
    const delays = [1500, 3000, 6000, 12000, 20000];
    if (this.liveViewStopRetryAttempts >= delays.length) {
      return;
    }
    const waitMs = delays[this.liveViewStopRetryAttempts];
    this.liveViewStopRetryAttempts++;
    this.clearStopRetryTimer();
    this.liveViewStopRetryTimerId = setTimeout(() => {
      this.liveViewStopRetryTimerId = -1;
      if (gen !== this.liveViewGen || !this.liveViewStopPending) {
        return;
      }
      const snap = this.pendingStopSnap !== undefined ? this.pendingStopSnap : new SnapshotData();
      this.enqueueLiveViewOp(async () => {
        await this.executePendingStopLocked(gen, snap);
      }).catch(() => {});
    }, waitMs);
  }

  private async executePendingStopLocked(gen: number, snap: SnapshotData): Promise<void> {
    if (gen !== this.liveViewGen) {
      return;
    }
    const stopped = await this.performStopLiveView(snap);
    if (gen !== this.liveViewGen) {
      return;
    }
    if (stopped) {
      this.liveViewActive = false;
      this.liveViewStopPending = false;
      this.liveViewReconciledForIsolation = true;
      this.liveViewStopRetryAttempts = 0;
      this.pendingStopSnap = undefined;
      this.clearStopRetryTimer();
      if (!this.liveViewBlockedByEntitlement) {
        this.liveViewStatusText = '系统已开启（充电时激活）';
        AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
      }
      return;
    }
    this.liveViewActive = true;
    this.liveViewStopPending = true;
    this.liveViewStatusText = '实况窗关闭待重试';
    AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
    this.scheduleStopRetry(gen);
  }

  retryPendingLiveViewStop(): void {
    if (!this.liveViewStopPending) {
      return;
    }
    const gen = this.liveViewGen;
    const snap = this.pendingStopSnap !== undefined ? this.pendingStopSnap : new SnapshotData();
    this.liveViewStopRetryAttempts = 0;
    this.clearStopRetryTimer();
    this.enqueueLiveViewOp(async () => {
      await this.executePendingStopLocked(gen, snap);
    }).catch(() => {});
  }

  reconcileIsolationIfNeeded(shouldClear: boolean): void {
    if (shouldClear) {
      if (this.liveViewStopPending || this.liveViewActive || !this.liveViewReconciledForIsolation) {
        this.stopAllLiveViews(new SnapshotData()).catch(() => {});
      }
      return;
    }
    if (this.liveViewStopPending) {
      this.retryPendingLiveViewStop();
    }
  }

  async syncChargingLiveView(snap: SnapshotData): Promise<void> {
    if (this.liveViewBlockedByEntitlement) {
      return;
    }
    const gen = this.liveViewGen;
    await this.enqueueLiveViewOp(async () => {
      if (gen !== this.liveViewGen || this.liveViewBlockedByEntitlement) {
        return;
      }
      if (snap.charger.charging) {
        const wa = await this.buildClickWantAgent();
        if (gen !== this.liveViewGen) {
          return;
        }
        const lv = this.buildChargingLiveView(snap, wa, false, false);
        try {
          if (this.liveViewActive) {
            await liveViewManager.updateLiveView(lv);
          } else {
            await liveViewManager.startLiveView(lv);
          }
          this.liveViewActive = true;
          this.liveViewReconciledForIsolation = false;
          if (gen !== this.liveViewGen) {
            const stopped = await this.performStopLiveView(new SnapshotData());
            if (stopped) {
              this.liveViewActive = false;
              this.liveViewStopPending = false;
              this.liveViewStopRetryAttempts = 0;
              this.pendingStopSnap = undefined;
              this.clearStopRetryTimer();
            } else {
              this.liveViewStopPending = true;
              this.pendingStopSnap = new SnapshotData();
              this.scheduleStopRetry(this.liveViewGen);
            }
            return;
          }
          this.liveViewStopPending = false;
          this.liveViewStopRetryAttempts = 0;
          this.pendingStopSnap = undefined;
          this.clearStopRetryTimer();
          this.liveViewStatusText = '实况窗运行中';
          AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
        } catch (e) {
          if (gen !== this.liveViewGen) {
            return;
          }
          this.handleLiveViewError('syncChargingLiveView', e as Object);
        }
        return;
      }

      if (this.liveViewActive || this.liveViewStopPending) {
        this.liveViewStopPending = true;
        this.pendingStopSnap = snap;
        await this.executePendingStopLocked(gen, snap);
      }
    });
  }

  async stopAllLiveViews(snap: SnapshotData): Promise<void> {
    const gen = ++this.liveViewGen;
    this.liveViewStopPending = true;
    this.liveViewReconciledForIsolation = false;
    this.pendingStopSnap = snap;
    this.liveViewStopRetryAttempts = 0;
    this.clearStopRetryTimer();
    await this.enqueueLiveViewOp(async () => {
      await this.executePendingStopLocked(gen, snap);
    });
  }

  async triggerTestLiveView(snap: SnapshotData): Promise<string> {
    const gen = this.liveViewGen;
    return await this.enqueueLiveViewString(async () => {
      if (gen !== this.liveViewGen) {
        return '已取消实况窗预览';
      }
      try {
        const enabled = await liveViewManager.isLiveViewEnabled();
        if (gen !== this.liveViewGen) {
          return '已取消实况窗预览';
        }
        if (!enabled) {
          this.liveViewStatusText = '系统设置中未开启实况窗';
          AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
          return this.liveViewStatusText;
        }
        const wa = await this.buildClickWantAgent();
        if (gen !== this.liveViewGen) {
          return '已取消实况窗预览';
        }
        const lv = this.buildChargingLiveView(snap, wa, true, false);
        if (this.liveViewActive) {
          await liveViewManager.updateLiveView(lv);
        } else {
          await liveViewManager.startLiveView(lv);
        }
        this.liveViewActive = true;
        this.liveViewReconciledForIsolation = false;
        if (gen !== this.liveViewGen) {
          const stopped = await this.performStopLiveView(new SnapshotData());
          if (stopped) {
            this.liveViewActive = false;
            this.liveViewStopPending = false;
            this.liveViewStopRetryAttempts = 0;
            this.pendingStopSnap = undefined;
            this.clearStopRetryTimer();
          } else {
            this.liveViewStopPending = true;
            this.pendingStopSnap = new SnapshotData();
            this.scheduleStopRetry(this.liveViewGen);
          }
          return '已取消实况窗预览';
        }
        this.liveViewStopPending = false;
        this.liveViewStopRetryAttempts = 0;
        this.pendingStopSnap = undefined;
        this.clearStopRetryTimer();
        this.liveViewBlockedByEntitlement = false;
        this.liveViewStatusText = '预览已发送至实况窗';
        AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
        return this.liveViewStatusText;
      } catch (e) {
        if (gen !== this.liveViewGen) {
          return '已取消实况窗预览';
        }
        return this.handleLiveViewError('triggerTestLiveView', e as Object);
      }
    });
  }

  private handleLiveViewError(op: string, e: Object): string {
    const code = this.extractErrCode(e);
    if (code === 1003500005) {
      this.liveViewBlockedByEntitlement = true;
      this.liveViewActive = false;
      this.liveViewStatusText = '需 AGC 实况窗权益 (1003500005)';
    } else {
      const msg = this.logErr(op, e);
      this.liveViewStatusText = msg;
    }
    AppStorage.setOrCreate('liveViewStatusText', this.liveViewStatusText);
    return this.liveViewStatusText;
  }

  private extractErrCode(e: Object): number {
    const rec = asRecord(e);
    return numVal(rec, 'code', 0);
  }

  private logErr(op: string, e: Object): string {
    const rec = asRecord(e);
    const code = numVal(rec, 'code', 0);
    const msg = strVal(rec, 'message', e instanceof Error ? e.message : '未知错误');
    const summary = code !== 0 ? `${op} [${code}] ${msg}` : `${op}: ${msg}`;
    hilog.warn(DOMAIN, 'Domikia', '%{private}s', summary);
    return code !== 0 ? `[${code}] ${msg}` : msg;
  }
}
