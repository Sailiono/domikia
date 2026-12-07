import { curves, SymbolGlyphModifier } from '@kit.ArkUI';
import { hdsMaterial, HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { HighRiskDialog } from '../components/HighRiskDialog';
import { DomikiaStore } from '../core/DomikiaStore';
import { AutomationRule, AutomationRun, MeterMonthRow, PathProbeResult, SnapshotData } from '../core/Models';
import {
  getPalette,
  interactiveSpring,
  layoutSpring,
  stageSpring,
  ThemePalette
} from '../ui/Theme';
import { AutomationTab } from '../views/AutomationTab';
import { EnergyTab } from '../views/EnergyTab';
import { HomeTab } from '../views/HomeTab';
import { PairingView } from '../views/PairingView';
import { RoomsTab } from '../views/RoomsTab';
import { SettingsSheet } from '../views/SettingsSheet';

@Entry
@Component
struct Index {
  @StorageProp('domikiaVersion') @Watch('onStoreChanged') domikiaVersion: number = 0;
  @StorageProp('isDarkMode') @Watch('onThemeChanged') propIsDark: boolean = true;
  @StorageProp('themeMode') @Watch('onThemeChanged') propThemeMode: string = 'auto';
  @StorageProp('safeTopVp') @Watch('onWindowMetricsChanged') propSafeTopVp: number = 36;
  @StorageProp('safeBottomVp') @Watch('onWindowMetricsChanged') propSafeBottomVp: number = 24;
  @StorageProp('windowWidthVp') @Watch('onWindowMetricsChanged') propWindowWidthVp: number = 680;
  @StorageProp('isWideLayout') @Watch('onWindowMetricsChanged') propIsWideLayout: boolean = false;
  @StorageProp('foldStatusLabel') @Watch('onWindowMetricsChanged') propFoldLabel: string = '外屏';
  @StorageProp('foldAngle') @Watch('onFoldAngleChanged') propFoldAngle: number = 180;
  @StorageProp('foldCreaseWidthVp') @Watch('onWindowMetricsChanged') propFoldCreaseWidthVp: number = 20;
  @StorageProp('activeHand') @Watch('onHuaweiStateChanged') propActiveHand: string = 'center';
  @StorageProp('handOverride') @Watch('onHuaweiStateChanged') propHandOverride: string = 'auto';
  @StorageProp('handStatusText') @Watch('onHuaweiStateChanged') propHandStatusText: string = '智感 · 待识别';
  @StorageProp('liveViewStatusText') @Watch('onHuaweiStateChanged') propLiveViewStatusText: string = '检测中';
  @StorageProp('pendingTargetTabSeq') @Watch('onWantTabChanged') propTargetTabSeq: number = 0;
  @StorageProp('foregroundTick') @Watch('onForegroundTick') propForegroundTick: number = 0;
  @StorageProp('appForeground') appForeground: boolean = true;

  @State private tabIdx: number = 0;
  @State private selectedMeterAlias: string = 'charger';
  @State private minuteTick: number = 0;
  @State private paired: boolean = false;
  @State private showSettings: boolean = false;
  @State private pathLabel: string = '探测中';
  @State private pathLatency: number = 0;
  @State private probes: Array<PathProbeResult> = [];
  @State private loading: boolean = false;
  @State private busyAction: boolean = false;
  @State private demoMode: boolean = false;
  @State private pendingActionKey: string = '';
  @State private pendingActionLabel: string = '';
  @State private completedActionLabel: string = '';
  @State private climateOpenTick: number = 0;
  @State private errMsg: string = '';
  @State private wsConnected: boolean = false;
  @State private deviceId: string = '';
  @State private deviceName: string = '';
  @State private snapshot: SnapshotData = new SnapshotData();
  @State private chargerRows: Array<MeterMonthRow> = [];
  @State private homeRows: Array<MeterMonthRow> = [];
  @State private automations: Array<AutomationRule> = [];
  @State private automationRuns: Array<AutomationRun> = [];

  @State private isDark: boolean = true;
  @State private themeMode: string = 'auto';
  @State private safeTopVp: number = 36;
  @State private safeBottomVp: number = 24;
  @State private windowWidthVp: number = 680;
  @State private isWideLayout: boolean = false;
  @State private foldLabel: string = '外屏';
  @State private foldCreaseWidthVp: number = 20;
  @State private foldRevealProgress: number = 0.0;
  @State private actionKeyPolicy: string = 'legacy';
  @State private actionKeyVersion: number = 1;
  @State private activeHand: string = 'center';
  @State private handOverride: string = 'auto';
  @State private handStatusText: string = '智感 · 待识别';
  @State private liveViewStatusText: string = '检测中';

  @State private showL3Modal: boolean = false;
  @State private l3Title: string = '';
  @State private l3Desc: string = '';
  @State private l3Resource: string = '';
  @State private l3Action: string = '';
  @State private l3Params: string = '{}';
  private l3ExpectedRev: number = 0;
  private l3PlugCycleId: string = '';

  @State private toastText: string = '';
  @State private toastIsError: boolean = false;
  @State private tabRevealOpacity: number = 1.0;
  @State private tabRevealOffsetY: number = 0;
  @State private tabRevealScale: number = 1.0;

  private readonly store: DomikiaStore = DomikiaStore.getInstance();
  private readonly hdsTabsController: HdsTabsController = new HdsTabsController();
  private lastProbesRef: Array<PathProbeResult> | undefined = undefined;
  private lastChargerRowsRef: Array<MeterMonthRow> | undefined = undefined;
  private lastHomeRowsRef: Array<MeterMonthRow> | undefined = undefined;
  private lastAutomationsRef: Array<AutomationRule> | undefined = undefined;
  private lastAutomationRunsRef: Array<AutomationRun> | undefined = undefined;
  private tariffTimerId: number = -1;
  private toastTimerId: number = -1;
  private lastToastSeq: number = -1;

  aboutToAppear(): void {
    this.syncViewState();
    this.isDark = this.propIsDark;
    this.themeMode = this.propThemeMode;
    this.safeTopVp = this.propSafeTopVp;
    this.safeBottomVp = this.propSafeBottomVp;
    this.windowWidthVp = this.propWindowWidthVp;
    this.isWideLayout = this.propIsWideLayout;
    this.foldLabel = this.propFoldLabel;
    this.foldCreaseWidthVp = this.propFoldCreaseWidthVp;
    this.foldRevealProgress = this.isWideLayout ? 1.0 : 0.0;
    this.onHuaweiStateChanged();
    this.onWantTabChanged();
    this.store.bootstrap().catch(() => {});
    this.tariffTimerId = setInterval(() => {
      this.minuteTick++;
    }, 60000);
  }

  aboutToDisappear(): void {
    if (this.tariffTimerId >= 0) {
      clearInterval(this.tariffTimerId);
      this.tariffTimerId = -1;
    }
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
      this.toastTimerId = -1;
    }
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private dismissToast(): void {
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
      this.toastTimerId = -1;
    }
    animateTo({ curve: interactiveSpring() }, () => {
      this.toastText = '';
    });
    this.store.clearToast();
  }

  onStoreChanged(): void {
    this.syncViewState();
    const seq = this.store.getToastSeq();
    const err = this.store.getLastError();
    const banner = this.store.getStatusBanner();
    const text = err.length > 0 ? err : banner;
    const isErr = err.length > 0;
    if (seq !== this.lastToastSeq && text.length > 0) {
      this.lastToastSeq = seq;
      if (this.toastTimerId >= 0) {
        clearTimeout(this.toastTimerId);
      }
      animateTo({ curve: interactiveSpring() }, () => {
        this.toastText = text;
        this.toastIsError = isErr;
      });
      this.toastTimerId = setTimeout(() => {
        this.toastTimerId = -1;
        animateTo({ curve: interactiveSpring() }, () => {
          this.toastText = '';
        });
        this.store.clearToast();
      }, isErr ? 4200 : 2600);
    } else if (text.length === 0 && this.toastText.length > 0) {
      this.toastText = '';
    }
  }

  onThemeChanged(): void {
    this.isDark = this.propIsDark;
    this.themeMode = this.propThemeMode;
  }

  onWindowMetricsChanged(): void {
    this.safeTopVp = this.propSafeTopVp;
    this.safeBottomVp = this.propSafeBottomVp;
    this.windowWidthVp = this.propWindowWidthVp;
    this.foldLabel = this.propFoldLabel;
    this.foldCreaseWidthVp = this.propFoldCreaseWidthVp > 0 ? this.propFoldCreaseWidthVp : 20;
    if (this.isWideLayout !== this.propIsWideLayout) {
      this.getUIContext().animateTo({ duration: 420, curve: curves.cubicBezierCurve(0.2, 0.0, 0.0, 1.0) }, () => {
        this.isWideLayout = this.propIsWideLayout;
        this.foldRevealProgress = this.propIsWideLayout ? 1.0 : 0.0;
      });
    }
  }

  onFoldAngleChanged(): void {
    if (!this.isWideLayout) {
      return;
    }
    const angle = this.propFoldAngle;
    if (angle >= 145 && angle <= 180) {
      const linear = Math.max(0, Math.min(1, (angle - 145) / 33.0));
      const eased = 1 - Math.pow(1 - linear, 3);
      this.foldRevealProgress = Math.max(0.25, eased);
    }
  }

  onHuaweiStateChanged(): void {
    this.activeHand = this.propActiveHand;
    this.handOverride = this.propHandOverride;
    this.handStatusText = this.propHandStatusText;
    this.liveViewStatusText = this.propLiveViewStatusText;
  }

  onForegroundTick(): void {
    this.minuteTick++;
  }

  onWantTabChanged(): void {
    const target = AppStorage.get<number>('pendingTargetTab');
    if (target !== undefined && target >= 0 && target <= 3) {
      this.switchTab(target);
      AppStorage.setOrCreate('pendingTargetTab', -1);
    }
  }

  private syncViewState(): void {
    const prevDemo = this.demoMode;
    const prevPaired = this.paired;
    this.paired = this.store.isPaired();
    this.pathLabel = this.store.getPathLabel();
    this.pathLatency = this.store.getPathLatencyMs();
    const nextProbes = this.store.getProbeResults();
    if (nextProbes !== this.lastProbesRef) {
      this.lastProbesRef = nextProbes;
      this.probes = nextProbes.slice();
    }
    this.loading = this.store.isLoading();
    this.busyAction = this.store.isBusyAction();
    this.demoMode = this.store.isDemoMode();
    if (this.demoMode !== prevDemo || this.paired !== prevPaired) {
      this.showL3Modal = false;
      this.l3Title = '';
      this.l3Desc = '';
      this.l3Resource = '';
      this.l3Action = '';
      this.l3Params = '{}';
      this.l3ExpectedRev = 0;
      this.l3PlugCycleId = '';
    }
    this.pendingActionKey = this.store.getPendingActionKey();
    this.pendingActionLabel = this.store.getPendingActionLabel();
    this.completedActionLabel = this.store.getCompletedActionLabel();
    this.errMsg = this.store.getLastError();
    this.wsConnected = this.store.isWsConnected();
    this.deviceId = this.store.getDeviceId();
    this.deviceName = this.store.getDeviceName();
    this.actionKeyPolicy = this.store.getActionKeyPolicy();
    this.actionKeyVersion = this.store.getActionKeyVersion();
    this.snapshot = this.store.getSnapshot();
    const nextChargerRows = this.store.getChargerRows();
    if (nextChargerRows !== this.lastChargerRowsRef) {
      this.lastChargerRowsRef = nextChargerRows;
      this.chargerRows = nextChargerRows.slice();
    }
    const nextHomeRows = this.store.getHomeRows();
    if (nextHomeRows !== this.lastHomeRowsRef) {
      this.lastHomeRowsRef = nextHomeRows;
      this.homeRows = nextHomeRows.slice();
    }
    const nextAutomations = this.store.getAutomations();
    if (nextAutomations !== this.lastAutomationsRef) {
      this.lastAutomationsRef = nextAutomations;
      this.automations = nextAutomations.slice();
    }
    const nextRuns = this.store.getAutomationRuns();
    if (nextRuns !== this.lastAutomationRunsRef) {
      this.lastAutomationRunsRef = nextRuns;
      this.automationRuns = nextRuns.slice();
    }
  }

  private switchTab(idx: number): void {
    if (this.tabIdx === idx) {
      return;
    }
    this.tabIdx = idx;
    this.hdsTabsController.changeIndex(idx);
    this.triggerTabRevealMotion();
  }

  private triggerTabRevealMotion(): void {
    this.tabRevealOpacity = 0.62;
    this.tabRevealOffsetY = 18;
    this.tabRevealScale = 0.98;
    this.getUIContext().animateTo({ curve: stageSpring() }, () => {
      this.tabRevealOpacity = 1.0;
      this.tabRevealOffsetY = 0;
      this.tabRevealScale = 1.0;
    });
  }

  private isChargingActive(): boolean {
    return this.snapshot.vehicle.charging || this.snapshot.charger.charging;
  }

  private miniPillAccent(): string {
    if (this.pendingActionLabel.length > 0 || this.completedActionLabel.length > 0 || this.isChargingActive()) {
      return this.pal().teal;
    }
    return this.snapshot.vehicle.rapidHeat ? this.pal().amber : this.pal().accent;
  }

  private miniPillPrimaryText(): string {
    if (this.pendingActionLabel.length > 0) {
      return this.pendingActionLabel;
    }
    if (this.completedActionLabel.length > 0) {
      return this.completedActionLabel;
    }
    if (this.isChargingActive()) {
      const kw = this.snapshot.charger.powerKw > 0.05 ? this.snapshot.charger.powerKw : this.snapshot.vehicle.chargePowerKw;
      return kw > 0.05 ? `正在充电 ${kw.toFixed(1)} kW` : '正在充电';
    }
    return `座舱空调运行中 · 设定 ${this.snapshot.vehicle.targetTempC.toFixed(1)}°C`;
  }

  private miniPillSecondaryText(): string {
    if (this.pendingActionLabel.length > 0) {
      return '车云同步中';
    }
    if (this.completedActionLabel.length > 0) {
      return '';
    }
    if (this.isChargingActive()) {
      const soc = Math.round(this.snapshot.vehicle.socPct);
      const tgt = Math.round(this.snapshot.charger.targetSocPct);
      return `${soc}% → ${tgt}%`;
    }
    return this.snapshot.vehicle.hasCabinTemp ? `车内 ${this.snapshot.vehicle.cabinTempC.toFixed(1)}°C` : '点击调温';
  }

  private makeTabBarStyle(sym: Resource, label: string): BottomTabBarStyle {
    const unselected = this.isDark ? '#B8C2CC' : '#3C4652';
    const symSpec: TabBarSymbol = {
      normal: new SymbolGlyphModifier(sym).fontColor([unselected]).fontSize(21),
      selected: new SymbolGlyphModifier(sym).fontColor([this.pal().accent]).fontSize(22)
    };
    return BottomTabBarStyle.of(symSpec, label).labelStyle({
      unselectedColor: unselected,
      selectedColor: this.pal().accent,
      font: { size: 10.5, weight: FontWeight.Medium }
    });
  }

  @Builder
  private buildFloatingStatusPill() {
    Row({ space: 9 }) {
      if (this.pendingActionLabel.length > 0) {
        LoadingProgress()
          .width(16)
          .height(16)
          .color(this.pal().teal)
      } else if (this.completedActionLabel.length > 0) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
          .fontSize(16)
          .fontColor([this.pal().teal])
      } else if (this.isChargingActive()) {
        SymbolGlyph($r('sys.symbol.bolt_fill'))
          .fontSize(15)
          .fontColor([this.pal().teal])
      } else {
        SymbolGlyph($r('sys.symbol.thermometer'))
          .fontSize(15)
          .fontColor([this.miniPillAccent()])
      }

      Text(this.miniPillPrimaryText())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pal().inkPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      if (this.miniPillSecondaryText().length > 0) {
        Text(this.miniPillSecondaryText())
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.miniPillAccent())
          .fontFeature("'tnum' 1")
      }
    }
    .width(this.isWideLayout ? 390 : '88%')
    .constraintSize({ maxWidth: 400 })
    .height(38)
    .padding({ left: 14, right: 14 })
    .borderRadius(19)
    .backgroundColor(this.isDark ? '#F2161B22' : '#F5F7F5F0')
    .border({ width: 0.6, color: this.pal().dockRimColor })
    .shadow({ radius: 12, color: this.pal().cardShadow, offsetY: 3 })
    .onClick(() => {
      if (this.pendingActionLabel.length > 0 || this.completedActionLabel.length > 0) {
        return;
      }
      this.store.triggerHaptic(10);
      if (this.isChargingActive()) {
        this.switchTab(1);
      } else if (this.snapshot.vehicle.acActive) {
        this.switchTab(0);
        this.climateOpenTick++;
      }
    })
  }

  private currentPageTitle(): string {
    if (this.tabIdx === 1) return '能源';
    if (this.tabIdx === 2) return '自动化';
    if (this.tabIdx === 3) return '房间';
    return this.snapshot.vehicle.name.length > 0 ? this.snapshot.vehicle.name : '我的座驾';
  }

  private hasMiniPill(): boolean {
    return (
      this.pendingActionLabel.length > 0 ||
      this.completedActionLabel.length > 0 ||
      this.snapshot.vehicle.charging ||
      this.snapshot.charger.charging ||
      this.snapshot.vehicle.acActive
    );
  }

  private effectiveBottomInsetVp(): number {
    return this.hasMiniPill()
      ? Math.max(158, this.safeBottomVp + 146)
      : Math.max(110, this.safeBottomVp + 98);
  }

  private runCommand(res: string, act: string, paramsJson: string, isL3: boolean): void {
    this.store.sendCommand(res, act, paramsJson, isL3).catch((_e: Error) => {});
  }

  private openL3Dialog(title: string, desc: string, res: string, act: string, paramsJson: string): void {
    this.l3Title = title;
    this.l3Desc = desc;
    this.l3Resource = res;
    this.l3Action = act;
    this.l3Params = paramsJson;
    this.l3ExpectedRev = this.store.getExpectedControlRev(res);
    this.l3PlugCycleId = res === 'charger.primary' ? this.snapshot.charger.plugCycleId : '';
    this.showL3Modal = true;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // Solid canvas background matching EntryAbility & 3D edge feathers with zero hue/luminance seam
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.pal().bg)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      if (!this.paired) {
        PairingView({
          pathLabel: this.pathLabel,
          pathLatency: this.pathLatency,
          probes: this.probes,
          busy: this.loading,
          errMsg: this.errMsg,
          isDark: this.isDark,
          safeTopVp: this.safeTopVp,
          safeBottomVp: this.safeBottomVp
        })
      } else {
        HdsTabs({ barPosition: BarPosition.End, index: this.tabIdx, controller: this.hdsTabsController }) {
          TabContent() {
            Column() {
              HomeTab({
                snapshot: this.snapshot,
                isWideLayout: this.isWideLayout,
                foldRevealProgress: this.foldRevealProgress,
                foldCreaseWidthVp: this.foldCreaseWidthVp,
                isDark: this.isDark,
                demoMode: this.demoMode,
                topInsetVp: this.safeTopVp + 50,
                bottomInsetVp: this.effectiveBottomInsetVp(),
                activeHand: this.activeHand,
                pendingActionKey: this.pendingActionKey,
                climateOpenTick: this.climateOpenTick,
                isTabActive: this.appForeground && this.tabIdx === 0 && !this.showSettings && !this.showL3Modal,
                onJumpTab: (idx: number) => {
                  this.switchTab(idx);
                },
                onRunCommand: (r: string, a: string, p?: string) => {
                  this.runCommand(r, a, p ?? '{}', false);
                },
                onConfirmL3: (t: string, d: string, r: string, a: string, p: string) => {
                  this.openL3Dialog(t, d, r, a, p);
                }
              })
            }
            .width('100%')
            .height('100%')
            .opacity(this.tabIdx === 0 ? this.tabRevealOpacity : 1.0)
            .translate({ y: this.tabIdx === 0 ? this.tabRevealOffsetY : 0 })
            .scale({
              x: this.tabIdx === 0 ? this.tabRevealScale : 1.0,
              y: this.tabIdx === 0 ? this.tabRevealScale : 1.0
            })
          }
          .tabBar(this.makeTabBarStyle($r('sys.symbol.house_fill'), '首页'))

          TabContent() {
            Column() {
              EnergyTab({
                snapshot: this.snapshot,
                chargerRows: this.chargerRows,
                homeRows: this.homeRows,
                selectedAlias: this.selectedMeterAlias,
                busyAction: this.busyAction,
                isWideLayout: this.isWideLayout,
                foldRevealProgress: this.foldRevealProgress,
                foldCreaseWidthVp: this.foldCreaseWidthVp,
                isDark: this.isDark,
                windowWidthVp: this.windowWidthVp,
                topInsetVp: this.safeTopVp + 50,
                bottomInsetVp: this.effectiveBottomInsetVp(),
                minuteTick: this.minuteTick,
                onSelectAlias: (alias: string) => {
                  this.selectedMeterAlias = alias;
                },
                onRunCommand: (r: string, a: string, p?: string) => {
                  this.runCommand(r, a, p ?? '{}', false);
                },
                onConfirmL3: (t: string, d: string, r: string, a: string, p: string) => {
                  this.openL3Dialog(t, d, r, a, p);
                }
              })
            }
            .width('100%')
            .height('100%')
            .opacity(this.tabIdx === 1 ? this.tabRevealOpacity : 1.0)
            .translate({ y: this.tabIdx === 1 ? this.tabRevealOffsetY : 0 })
            .scale({
              x: this.tabIdx === 1 ? this.tabRevealScale : 1.0,
              y: this.tabIdx === 1 ? this.tabRevealScale : 1.0
            })
          }
          .tabBar(this.makeTabBarStyle($r('sys.symbol.bolt_fill'), '能源'))

          TabContent() {
            Column() {
              AutomationTab({
                automations: this.automations,
                automationRuns: this.automationRuns,
                snapshot: this.snapshot,
                busyAction: this.busyAction,
                isWideLayout: this.isWideLayout,
                foldRevealProgress: this.foldRevealProgress,
                foldCreaseWidthVp: this.foldCreaseWidthVp,
                isDark: this.isDark,
                demoMode: this.demoMode,
                topInsetVp: this.safeTopVp + 50,
                bottomInsetVp: this.effectiveBottomInsetVp(),
                onToggleRule: (ruleId: string, enabled: boolean) => {
                  this.store.toggleAutomationRule(ruleId, enabled).catch(() => {});
                },
                onRunRule: (rule: AutomationRule, dryRun: boolean) => {
                  this.store.runAutomationRule(rule, dryRun).catch(() => {});
                },
                onSaveRule: (rule: AutomationRule, isCreate: boolean) => {
                  this.store.saveAutomationRule(rule, isCreate).catch(() => {});
                },
                onDeleteRule: (ruleId: string) => {
                  this.store.deleteAutomationRule(ruleId).catch(() => {});
                }
              })
            }
            .width('100%')
            .height('100%')
            .opacity(this.tabIdx === 2 ? this.tabRevealOpacity : 1.0)
            .translate({ y: this.tabIdx === 2 ? this.tabRevealOffsetY : 0 })
            .scale({
              x: this.tabIdx === 2 ? this.tabRevealScale : 1.0,
              y: this.tabIdx === 2 ? this.tabRevealScale : 1.0
            })
          }
          .tabBar(this.makeTabBarStyle($r('sys.symbol.wand_and_stars'), '自动化'))

          TabContent() {
            Column() {
              RoomsTab({
                snapshot: this.snapshot,
                busyAction: this.busyAction,
                isWideLayout: this.isWideLayout,
                foldRevealProgress: this.foldRevealProgress,
                foldCreaseWidthVp: this.foldCreaseWidthVp,
                isDark: this.isDark,
                topInsetVp: this.safeTopVp + 50,
                bottomInsetVp: this.effectiveBottomInsetVp(),
                activeHand: this.activeHand,
                onRunCommand: (r: string, a: string, p: string, l3: boolean) => {
                  this.runCommand(r, a, p, l3);
                }
              })
            }
            .width('100%')
            .height('100%')
            .opacity(this.tabIdx === 3 ? this.tabRevealOpacity : 1.0)
            .translate({ y: this.tabIdx === 3 ? this.tabRevealOffsetY : 0 })
            .scale({
              x: this.tabIdx === 3 ? this.tabRevealScale : 1.0,
              y: this.tabIdx === 3 ? this.tabRevealScale : 1.0
            })
          }
          .tabBar(this.makeTabBarStyle($r('sys.symbol.square_grid_2x2'), '房间'))
        }
        .barOverlap(true)
        .animationDuration(340)
        .scrollable(false)
        .barFloatingStyle({
          barSideMargin: this.isWideLayout ? '168vp' : '16vp',
          barBottomMargin: `${Math.max(10, Math.round(this.safeBottomVp - 4))}vp`,
          adaptToHandedness: true,
          barOpacity: (this.showSettings || this.showL3Modal) ? 0 : 1,
          systemMaterialEffect: {
            materialType: hdsMaterial.MaterialType.IMMERSIVE,
            materialLevel: hdsMaterial.MaterialLevel.EXQUISITE
          }
        })
        .onChange((idx: number) => {
          if (this.tabIdx !== idx) {
            this.tabIdx = idx;
            this.triggerTabRevealMotion();
          }
        })
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

        // Smooth top header fade scrim on Home so scrolled metrics stay legible without a hard edge
        if (this.tabIdx === 0) {
          Row()
            .width('100%')
            .height(this.safeTopVp + 78)
            .linearGradient({
              angle: 180,
              colors: [
                [this.pal().bg, 0.0],
                [this.pal().bg, 0.52],
                [this.isDark ? '#BA0C0E11' : '#BBEFECE6', 0.76],
                [this.isDark ? '#000C0E11' : '#00EFECE6', 1.0]
              ]
            })
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
            .hitTestBehavior(HitTestMode.Transparent)
        }

        // Floating Minimal Header Overlay (per-tab title + blurred sticky bar on non-Home scrollable tabs)
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Row({ space: 7 }) {
              Text(this.currentPageTitle())
                .fontSize(21)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.pal().inkPrimary)

              Row()
                .width(7)
                .height(7)
                .borderRadius(4)
                .backgroundColor(this.demoMode ? this.pal().teal : (this.wsConnected ? this.pal().teal : this.pal().amber))

              if (this.demoMode) {
                Text('展示')
                  .fontSize(10.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.pal().teal)
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(9)
                  .backgroundColor(this.pal().tealDim)
              } else if (this.pathLabel === '离线') {
                Text('离线')
                  .fontSize(11)
                  .fontColor(this.pal().coral)
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(9)
                  .backgroundColor(this.pal().coralDim)
              }
            }
            .gesture(
              LongPressGesture({ duration: 500 })
                .onAction(() => {
                  this.store.toggleDemoMode();
                })
            )

            Blank()

            Button() {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(16)
                .fontColor([this.loading ? this.pal().accent : this.pal().inkPrimary])
            }
            .width(36)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.isDark ? '#E8181E26' : '#F2FFFFFF')
            .border({ width: 0.6, color: this.pal().dockRimColor })
            .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 2 })
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(12);
              if (this.demoMode) {
                this.store.sendCommand('vehicle.primary', 'refresh', '{}', false).catch(() => {});
              } else {
                this.store.syncAll(true, true).catch(() => {});
              }
            })

            Button() {
              SymbolGlyph($r('sys.symbol.gearshape'))
                .fontSize(16)
                .fontColor([this.pal().inkPrimary])
            }
            .width(36)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.isDark ? '#E8181E26' : '#F2FFFFFF')
            .border({ width: 0.6, color: this.pal().dockRimColor })
            .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 2 })
            .onClick(() => {
              this.showSettings = true;
            })
          }
          .width('100%')
          .padding({ top: this.safeTopVp + 6, left: 20, right: 20, bottom: this.tabIdx === 0 ? 4 : 8 })
          .backgroundColor(this.tabIdx === 0 ? Color.Transparent : this.pal().bg)
          .border(this.tabIdx === 0 ? { width: 0 } : { width: { bottom: 0.5 }, color: this.pal().border })
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])

          if (this.toastText.length > 0) {
            Row({ space: 8 }) {
              Circle()
                .width(6)
                .height(6)
                .fill(this.toastIsError ? this.pal().coral : this.pal().teal)
              Text(this.toastText)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkPrimary)
                .maxLines(2)
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([this.pal().inkMuted])
            }
            .width('86%')
            .constraintSize({ maxWidth: 360 })
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(this.toastIsError ? (this.isDark ? '#F52D181C' : '#FAFDF2F2') : (this.isDark ? '#F5142B28' : '#FAF0FDF9'))
            .border({ width: 0.7, color: this.toastIsError ? this.pal().coral : this.pal().teal })
            .shadow({ radius: 14, color: this.pal().cardShadow, offsetY: 4 })
            .onClick(() => {
              this.dismissToast();
            })
            .transition(
              TransitionEffect.OPACITY
                .combine(TransitionEffect.translate({ y: -12 }))
                .animation({ curve: interactiveSpring() })
            )
          }
        }
        .width('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.paired && this.hasMiniPill() && !this.showSettings && !this.showL3Modal) {
        Row() {
          this.buildFloatingStatusPill()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .position({ bottom: Math.max(84, Math.round(this.safeBottomVp) + 74) })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.showL3Modal) {
        HighRiskDialog({
          title: this.l3Title,
          description: this.l3Desc,
          isDark: this.isDark,
          onCancel: () => {
            this.showL3Modal = false;
          },
          onConfirm: () => {
            this.showL3Modal = false;
            this.store.sendCommand(this.l3Resource, this.l3Action, this.l3Params, true, this.l3ExpectedRev, this.l3PlugCycleId).catch((_e: Error) => {});
          }
        })
      }

      if (this.showSettings) {
        SettingsSheet({
          pathLabel: this.pathLabel,
          pathLatency: this.pathLatency,
          probes: this.probes,
          deviceId: this.deviceId,
          deviceName: this.deviceName,
          actionKeyPolicy: this.actionKeyPolicy,
          actionKeyVersion: this.actionKeyVersion,
          foldLabel: this.foldLabel,
          isDark: this.isDark,
          demoMode: this.demoMode,
          themeMode: this.themeMode,
          handOverride: this.handOverride,
          handStatusText: this.handStatusText,
          liveViewStatusText: this.liveViewStatusText,
          snapshot: this.snapshot,
          onClose: () => {
            this.showSettings = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
