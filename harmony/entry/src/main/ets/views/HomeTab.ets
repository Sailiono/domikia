import { promptAction, uiMaterial } from '@kit.ArkUI';
import { EnergyGauge } from '../components/EnergyGauge';
import { HoldButton } from '../components/HoldButton';
import { Vehicle3DOrbitStage } from '../components/Vehicle3DOrbitStage';
import { DomikiaStore } from '../core/DomikiaStore';
import { ModelCameraConfig, SnapshotData, VehicleState } from '../core/Models';
import {
  getPalette,
  interactiveSpring,
  stageSpring,
  ThemePalette
} from '../ui/Theme';

@Component
struct HomeControlOrb {
  @Prop label: string = '';
  @Prop sym: Resource = $r('sys.symbol.thermometer');
  @Prop active: boolean = false;
  @Prop pending: boolean = false;
  @Prop activeColor: string = '';
  @Prop isDark: boolean = true;
  onTap: () => void = () => {};

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.pending) {
          Column()
            .width(56)
            .height(56)
            .borderRadius(28)
            .border({ width: 1.5, color: this.activeColor })
            .opacity(0.75)
        }

        if (this.active || this.pending) {
          Column() {
            if (this.pending) {
              LoadingProgress()
                .width(20)
                .height(20)
                .color(this.activeColor)
            } else {
              SymbolGlyph(this.sym)
                .fontSize(20)
                .fontColor(['#FFFFFF'])
            }
          }
          .width(50)
          .height(50)
          .borderRadius(25)
          .backgroundColor(this.active ? this.activeColor : (this.isDark ? '#44161B22' : '#78FFFFFF'))
          .border({ width: 1.2, color: this.activeColor })
          .shadow({ radius: 14, color: this.pal().tealGlow, offsetY: 4 })
          .justifyContent(FlexAlign.Center)
          .scale({ x: this.pending ? 0.94 : 1.0, y: this.pending ? 0.94 : 1.0 })
          .animation({ curve: interactiveSpring() })
        } else {
          Column() {
            SymbolGlyph(this.sym)
              .fontSize(20)
              .fontColor([this.pal().inkPrimary])
          }
          .width(50)
          .height(50)
          .borderRadius(25)
          .backgroundColor(this.pal().cardFill)
          .border({
            width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
            color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
          })
          .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
          .justifyContent(FlexAlign.Center)
        }
      }
      .width(56)
      .height(56)

      Text(this.pending ? '同步中' : this.label)
        .fontSize(11)
        .fontWeight(this.active || this.pending ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(this.pending || this.active ? this.activeColor : this.pal().inkSecondary)
        .maxLines(1)
    }
    .layoutWeight(1)
    .onClick(() => {
      DomikiaStore.getInstance().triggerHaptic(16);
      this.onTap();
    })
  }
}

@Component
export struct HomeTab {
  @Prop @Watch('onSnapshotChanged') snapshot: SnapshotData = new SnapshotData();
  @Prop isWideLayout: boolean = false;
  @Prop foldRevealProgress: number = 1.0;
  @Prop foldCreaseWidthVp: number = 20;
  @Prop isDark: boolean = true;
  @Prop @Watch('onDemoModeChange') demoMode: boolean = false;
  @Prop topInsetVp: number = 90;
  @Prop bottomInsetVp: number = 148;
  @Prop activeHand: string = 'right';
  @Prop pendingActionKey: string = '';
  @Prop @Watch('onExternalClimateTick') climateOpenTick: number = 0;
  @Prop isTabActive: boolean = true;

  onJumpTab: (idx: number) => void = (_idx: number) => {};
  onRunCommand: (res: string, act: string, paramsJson?: string) => void = (_r: string, _a: string, _p?: string) => {};
  onConfirmL3: (title: string, desc: string, res: string, act: string, paramsJson: string) => void =
    (_t: string, _d: string, _r: string, _a: string, _p: string) => {};

  @State private expandedPanel: string = ''; // '' | 'climate' | 'comfort' | 'status'
  @State private pendingConfirmAct: string = ''; // '' | 'prepare' | 'sentry_on'
  @State private topDownActive: boolean = false;
  @State private selectedTargetTemp: number = 24.0;
  @State private previewSunshadePct: number = -1;
  @State private fridgeCoolTempC: number = 4;
  @State private fridgeWarmTempC: number = 45;
  private syncedTargetTemp: number = -1;

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.onSnapshotChanged();
  }

  private onSnapshotChanged(): void {
    if (this.snapshot.vehicle.hasTargetTemp && this.syncedTargetTemp !== this.snapshot.vehicle.targetTempC) {
      this.selectedTargetTemp = this.snapshot.vehicle.targetTempC;
      this.syncedTargetTemp = this.selectedTargetTemp;
    }
  }

  private onDemoModeChange(): void {
    this.pendingConfirmAct = '';
    this.expandedPanel = '';
  }

  private onExternalClimateTick(): void {
    if (this.climateOpenTick > 0) {
      animateTo({ curve: interactiveSpring() }, () => {
        this.expandedPanel = 'climate';
      });
    }
  }

  private effectiveSunshadePct(): number {
    if (this.previewSunshadePct >= 0) {
      return this.previewSunshadePct;
    }
    return this.snapshot.vehicle.sunshadePosPct;
  }

  private primaryRangeKm(v: VehicleState): number {
    if (v.personalizedRangeKm > 0) {
      return Math.round(v.personalizedRangeKm);
    }
    if (v.comprehensiveRangeKm > 0) {
      return Math.round(v.comprehensiveRangeKm);
    }
    return Math.round(v.cltcRangeKm);
  }

  private adjustTemp(delta: number): void {
    if (this.snapshot.vehicle.hasTargetTemp && this.syncedTargetTemp < 0) {
      this.selectedTargetTemp = this.snapshot.vehicle.targetTempC;
      this.syncedTargetTemp = this.selectedTargetTemp;
    }
    const next = Math.max(16, Math.min(31, Math.round((this.selectedTargetTemp + delta) * 2) / 2));
    this.selectedTargetTemp = next;
    DomikiaStore.getInstance().triggerHaptic(12);
    if (this.snapshot.vehicle.acActive) {
      this.onRunCommand('vehicle.primary', 'ac_on', JSON.stringify({ tempC: next }));
    }
  }

  private triggerBoolToggle(actionId: string, currentVal: boolean): void {
    if (!this.demoMode && (this.snapshot.vehicle.stale || !this.snapshot.vehicle.hvacKnown)) {
      this.onRunCommand('vehicle.primary', 'refresh');
      return;
    }
    this.onRunCommand('vehicle.primary', actionId, JSON.stringify({ enabled: !currentVal }));
  }

  private triggerComfortOrLock(actionId: string, paramsObj: Record<string, Object>): void {
    if (!this.demoMode) {
      DomikiaStore.getInstance().triggerHaptic(10);
      promptAction.showToast({
        message: '已同步实时遥测，当前控制为只读状态',
        duration: 2000
      });
      return;
    }
    DomikiaStore.getInstance().triggerHaptic(14);
    this.onRunCommand('vehicle.primary', actionId, JSON.stringify(paramsObj));
  }

  private fridgeModeNormalized(): string {
    return this.snapshot.vehicle.fridgeMode === 'cool' ? 'cool' : 'warm';
  }

  private fridgeMinTempC(): number {
    return this.fridgeModeNormalized() === 'cool' ? 3 : 35;
  }

  private fridgeMaxTempC(): number {
    return this.fridgeModeNormalized() === 'cool' ? 15 : 50;
  }

  private currentFridgeTargetC(): number {
    const mode = this.fridgeModeNormalized();
    const minT = mode === 'cool' ? 3 : 35;
    const maxT = mode === 'cool' ? 15 : 50;
    const raw = this.snapshot.vehicle.hasFridgeTargetTemp
      ? Math.round(this.snapshot.vehicle.fridgeTargetTempC)
      : (mode === 'cool' ? this.fridgeCoolTempC : this.fridgeWarmTempC);
    if (raw >= minT && raw <= maxT) {
      return raw;
    }
    return mode === 'cool' ? this.fridgeCoolTempC : this.fridgeWarmTempC;
  }

  private applyFridge(active: boolean, mode: string, tempC: number): void {
    const minT = mode === 'cool' ? 3 : 35;
    const maxT = mode === 'cool' ? 15 : 50;
    const clamped = Math.max(minT, Math.min(maxT, Math.round(tempC)));
    if (mode === 'cool') {
      this.fridgeCoolTempC = clamped;
    } else if (mode === 'warm') {
      this.fridgeWarmTempC = clamped;
    }
    if (!active) {
      this.triggerComfortOrLock('fridge_set', { 'active': false });
      return;
    }
    this.triggerComfortOrLock('fridge_set', { 'active': true, 'mode': mode, 'targetTempC': clamped });
  }

  private openDoorSummary(v: VehicleState): string {
    const openParts: Array<string> = [];
    if (v.doorsFlOpen) openParts.push('左前门');
    if (v.doorsFrOpen) openParts.push('右前门');
    if (v.doorsRlOpen) openParts.push('左后门');
    if (v.doorsRrOpen) openParts.push('右后门');
    if (v.trunkOpen) openParts.push('后备箱');
    if (openParts.length === 0) {
      return v.hasLocked ? (v.locked ? '全车已关好锁止' : '全门已关 · 未锁车') : '四门及尾门已关';
    }
    return `未关闭：${openParts.join('、')}`;
  }

  private openWindowSummary(v: VehicleState): string {
    const wins: Array<string> = [];
    if (v.windowsFlOpen) wins.push('左前窗');
    if (v.windowsFrOpen) wins.push('右前窗');
    if (v.windowsRlOpen) wins.push('左后窗');
    if (v.windowsRrOpen) wins.push('右后窗');
    return wins.length === 0 ? '四窗已全关' : `未关闭：${wins.join('、')}`;
  }

  private modeLabel(mode: string): string {
    if (mode === 'auto') return '自动';
    if (mode === 'daily') return '日常';
    if (mode === 'computer' || mode === 'pc') return '电脑';
    if (mode === 'gaming' || mode === 'game') return '游戏';
    if (mode === 'cinema' || mode === 'movie') return '观影';
    if (mode === 'music') return '音乐';
    if (mode === 'night') return '夜灯';
    return mode;
  }

  private singleLineStatus(v: VehicleState): string {
    const parts: Array<string> = [];
    if (v.charging) {
      parts.push(v.chargePowerKw > 0.05 ? `充电中 ${v.chargePowerKw.toFixed(1)} kW` : '正在充电');
    } else if (v.moving) {
      parts.push(v.speedKmh > 0.5 ? `行驶中 ${Math.round(v.speedKmh)} km/h` : '行驶中');
    } else if (v.hasLocked) {
      parts.push(v.locked ? '已锁车' : '未锁车');
    } else {
      parts.push(v.online ? '在线待命' : '休眠待命');
    }
    if (v.home) {
      parts.push('停泊家中');
    }
    if (!this.demoMode && v.stale) {
      parts.push('缓存');
    } else if ((v.source === 'provider' || v.source === 'direct') && !this.demoMode) {
      parts.push('外部插件直连');
    }
    if (v.hasPm25 && v.insidePm25 >= 0) {
      parts.push(`PM2.5 ${v.insidePm25}`);
    }
    return parts.join(' · ');
  }

  private heroTempText(v: VehicleState): string {
    const parts: Array<string> = [];
    if (v.hasCabinTemp) {
      parts.push(`车内 ${v.cabinTempC.toFixed(1)}°C`);
    }
    if (v.hasOutsideTemp) {
      parts.push(`车外 ${v.outsideTempC.toFixed(1)}°C`);
    }
    return parts.join(' · ');
  }

  private unifiedChargeSubtitle(): string {
    const v = this.snapshot.vehicle;
    const ch = this.snapshot.charger;
    const tgt = ch.targetSocPct > 0 ? ch.targetSocPct : v.limitSocPct;
    if (v.charging || ch.charging) {
      const kw = ch.powerKw > 0.05 ? ch.powerKw : v.chargePowerKw;
      const tail = `${Math.round(v.socPct)}% → ${tgt}%`;
      return kw > 0.05 ? `正在充电 ${kw.toFixed(1)} kW · ${tail}` : `正在充电 · ${tail}`;
    }
    return `${ch.statusDesc} · 目标 ${tgt}% · ${ch.mode}`;
  }

  @Builder
  private buildHeroHeader() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Row({ space: 5 }) {
            Text(`${this.primaryRangeKm(this.snapshot.vehicle)}`)
              .fontSize(this.isWideLayout ? 48 : 44)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .letterSpacing(-1.4)
              .lineHeight(48)
              .fontFeature("'tnum' 1")

            Text('km')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkSecondary)
              .margin({ bottom: 5 })
          }
          .alignItems(VerticalAlign.Bottom)

          if (this.snapshot.vehicle.cltcRangeKm > 0 && Math.abs(this.snapshot.vehicle.cltcRangeKm - this.primaryRangeKm(this.snapshot.vehicle)) >= 2) {
            Text(`CLTC 剩余 ${Math.round(this.snapshot.vehicle.cltcRangeKm)} km`)
              .fontSize(11)
              .fontColor(this.pal().inkMuted)
              .fontFeature("'tnum' 1")
          }
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        // Inner pill badge (pure translucent tint over canvas, NO nested backgroundEffect)
        Column({ space: 3 }) {
          if (this.snapshot.vehicle.hasCabinTemp || this.snapshot.vehicle.hasOutsideTemp) {
            Text(this.heroTempText(this.snapshot.vehicle))
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.snapshot.vehicle.acActive ? this.pal().accent : this.pal().inkPrimary)
              .fontFeature("'tnum' 1")
          }
          Text(this.snapshot.vehicle.hasLocked ? (this.snapshot.vehicle.locked ? '已落锁安防' : '未锁车') : (this.snapshot.vehicle.online ? '车云在线' : '低功耗待命'))
            .fontSize(10.5)
            .fontColor(this.snapshot.vehicle.locked ? this.pal().teal : this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.End)
        .padding({ left: 11, right: 11, top: 7, bottom: 7 })
        .borderRadius(14)
        .backgroundColor(this.pal().glassInnerPillBg)
        .border({ width: 0.5, color: this.pal().border })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      EnergyGauge({
        socPct: this.snapshot.vehicle.socPct,
        limitSocPct: this.snapshot.charger.effectiveMaxSocPct > 0 ? this.snapshot.charger.effectiveMaxSocPct : this.snapshot.vehicle.limitSocPct,
        charging: this.snapshot.vehicle.charging || this.snapshot.charger.charging,
        chargePowerKw: this.snapshot.charger.powerKw > 0.05 ? this.snapshot.charger.powerKw : this.snapshot.vehicle.chargePowerKw,
        plugged: this.snapshot.charger.plugged || this.snapshot.vehicle.acPlugged || this.snapshot.vehicle.dcPlugged,
        remainChargeMin: this.snapshot.vehicle.remainChargeMin,
        isDark: this.isDark
      })
    }
    .width('100%')
  }

  @Builder
  private buildCarControlRow() {
    Row({ space: 8 }) {
      HomeControlOrb({
        label: '空调',
        sym: $r('sys.symbol.thermometer'),
        active: this.expandedPanel === 'climate' || this.snapshot.vehicle.acActive,
        pending: this.pendingActionKey === 'vehicle.primary:ac_on' ||
          this.pendingActionKey === 'vehicle.primary:ac_off' ||
          this.pendingActionKey === 'vehicle.primary:ac_rapid_cool' ||
          this.pendingActionKey === 'vehicle.primary:ac_rapid_heat' ||
          this.pendingActionKey === 'vehicle.primary:defrost_set',
        activeColor: this.snapshot.vehicle.rapidHeat ? this.pal().amber : this.pal().accent,
        isDark: this.isDark,
        onTap: () => {
          animateTo({ curve: stageSpring() }, () => {
            this.pendingConfirmAct = '';
            this.expandedPanel = this.expandedPanel === 'climate' ? '' : 'climate';
          });
        }
      })

      HomeControlOrb({
        label: '舒适',
        sym: $r('sys.symbol.carseat_left_fan_fill'),
        active: this.expandedPanel === 'comfort' ||
          this.snapshot.vehicle.seatHeatDriver > 0 ||
          this.snapshot.vehicle.seatVentDriver > 0 ||
          this.snapshot.vehicle.steeringHeat,
        pending: false,
        activeColor: this.pal().teal,
        isDark: this.isDark,
        onTap: () => {
          animateTo({ curve: stageSpring() }, () => {
            this.pendingConfirmAct = '';
            this.expandedPanel = this.expandedPanel === 'comfort' ? '' : 'comfort';
          });
        }
      })

      HomeControlOrb({
        label: this.snapshot.vehicle.prepareActive ? '取消备车' : '备车',
        sym: $r('sys.symbol.car_fill'),
        active: this.snapshot.vehicle.prepareActive || this.pendingConfirmAct === 'prepare',
        pending: this.pendingActionKey === 'vehicle.primary:prepare_on' || this.pendingActionKey === 'vehicle.primary:prepare_off',
        activeColor: this.pal().teal,
        isDark: this.isDark,
        onTap: () => {
          animateTo({ curve: stageSpring() }, () => {
            this.pendingConfirmAct = this.pendingConfirmAct === 'prepare' ? '' : 'prepare';
          });
        }
      })

      HomeControlOrb({
        label: this.snapshot.vehicle.sentryActive ? '守护中' : '哨兵',
        sym: $r('sys.symbol.lock_shield_fill'),
        active: this.snapshot.vehicle.sentryActive || this.pendingConfirmAct === 'sentry_on',
        pending: this.pendingActionKey === 'vehicle.primary:sentry_on' || this.pendingActionKey === 'vehicle.primary:sentry_off',
        activeColor: this.pal().amber,
        isDark: this.isDark,
        onTap: () => {
          if (this.snapshot.vehicle.sentryActive) {
            this.pendingConfirmAct = '';
            this.onConfirmL3(
              '关闭哨兵守护',
              '关闭后车辆将停止驻车安防监控，需通过系统人脸/指纹硬件密钥确认。',
              'vehicle.primary',
              'sentry_off',
              '{}'
            );
          } else {
            animateTo({ curve: stageSpring() }, () => {
              this.pendingConfirmAct = this.pendingConfirmAct === 'sentry_on' ? '' : 'sentry_on';
            });
          }
        }
      })
    }
    .width('100%')
  }

  @Builder
  private buildQuickConfirmCard() {
    if (this.pendingConfirmAct === 'prepare') {
      Column({ space: 10 }) {
        Column({ space: 3 }) {
          Text(this.snapshot.vehicle.prepareActive ? '取消一键备车' : '启动一键备车')
            .fontSize(14.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text(this.snapshot.vehicle.prepareActive ? '将停止当前座舱预调温任务' : '将唤醒车辆并开启座舱预调温')
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')

        Row({ space: 10 }) {
          Button('取消')
            .width(76)
            .height(42)
            .fontSize(13)
            .fontColor(this.pal().inkSecondary)
            .backgroundColor(this.pal().glassInnerPillBg)
            .borderRadius(12)
            .onClick(() => {
              animateTo({ curve: interactiveSpring() }, () => {
                this.pendingConfirmAct = '';
              });
            })

          Column() {
            HoldButton({
              label: this.snapshot.vehicle.prepareActive ? '长按取消备车' : '长按确认备车',
              accentColor: this.pal().teal,
              dimColor: this.pal().tealDim,
              textColor: this.pal().teal,
              isDark: this.isDark,
              durationMs: 550,
              onConfirmed: () => {
                const act = this.snapshot.vehicle.prepareActive ? 'prepare_off' : 'prepare_on';
                this.pendingConfirmAct = '';
                this.onRunCommand('vehicle.primary', act);
              }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .borderRadius(20)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().teal, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 })).animation({ curve: stageSpring() }))
    } else if (this.pendingConfirmAct === 'sentry_on') {
      Column({ space: 10 }) {
        Column({ space: 3 }) {
          Text('开启哨兵守护')
            .fontSize(14.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text('驻车期间监测周边异动，会轻微增加待机耗电')
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')

        Row({ space: 10 }) {
          Button('取消')
            .width(76)
            .height(42)
            .fontSize(13)
            .fontColor(this.pal().inkSecondary)
            .backgroundColor(this.pal().glassInnerPillBg)
            .borderRadius(12)
            .onClick(() => {
              animateTo({ curve: interactiveSpring() }, () => {
                this.pendingConfirmAct = '';
              });
            })

          Column() {
            HoldButton({
              label: '长按开启哨兵',
              accentColor: this.pal().amber,
              dimColor: this.pal().amberDim,
              textColor: this.pal().amber,
              isDark: this.isDark,
              durationMs: 550,
              onConfirmed: () => {
                this.pendingConfirmAct = '';
                this.onRunCommand('vehicle.primary', 'sentry_on');
              }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .borderRadius(20)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().amber, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 })).animation({ curve: stageSpring() }))
    }
  }

  @Builder
  private buildClimatePanel() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('座舱温控')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text(
            this.snapshot.vehicle.hasCabinTemp
              ? `车内 ${this.snapshot.vehicle.cabinTempC.toFixed(1)}°C${this.snapshot.vehicle.hasOutsideTemp ? ` · 车外 ${this.snapshot.vehicle.outsideTempC.toFixed(1)}°C` : ''}`
              : '外部插件直连控温'
          )
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Button(this.snapshot.vehicle.acActive ? '关闭空调' : '开启空调')
          .height(34)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(this.snapshot.vehicle.acActive ? this.pal().coral : this.pal().accent)
          .borderRadius(17)
          .onClick(() => {
            DomikiaStore.getInstance().triggerHaptic(18);
            if (!this.demoMode && (this.snapshot.vehicle.stale || !this.snapshot.vehicle.hvacKnown)) {
              this.onRunCommand('vehicle.primary', 'refresh');
              return;
            }
            if (this.snapshot.vehicle.acActive) {
              this.onRunCommand('vehicle.primary', 'ac_off');
            } else {
              this.onRunCommand('vehicle.primary', 'ac_on', JSON.stringify({ tempC: this.selectedTargetTemp }));
            }
          })
      }
      .width('100%')

      Row({ space: 12 }) {
        Button('−')
          .width(42)
          .height(36)
          .fontSize(18)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(18)
          .onClick(() => {
            this.adjustTemp(-0.5);
          })

        Column() {
          Text(`${this.selectedTargetTemp.toFixed(1)}°C`)
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
          Text('设定温度')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
        }
        .layoutWeight(1)

        Button('+')
          .width(42)
          .height(36)
          .fontSize(18)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(18)
          .onClick(() => {
            this.adjustTemp(0.5);
          })
      }
      .width('100%')
      .padding({ left: 6, right: 6, top: 6, bottom: 6 })
      .borderRadius(16)
      .backgroundColor(this.pal().glassInnerPillBg)

      Row({ space: 8 }) {
        Button('极速制冷')
          .layoutWeight(1)
          .height(36)
          .fontSize(12.5)
          .fontColor(this.snapshot.vehicle.rapidCool ? '#FFFFFF' : this.pal().inkPrimary)
          .backgroundColor(this.snapshot.vehicle.rapidCool ? this.pal().accent : this.pal().glassInnerPillBg)
          .borderRadius(12)
          .onClick(() => {
            this.triggerBoolToggle('ac_rapid_cool', this.snapshot.vehicle.rapidCool);
          })

        Button('极速制热')
          .layoutWeight(1)
          .height(36)
          .fontSize(12.5)
          .fontColor(this.snapshot.vehicle.rapidHeat ? '#FFFFFF' : this.pal().inkPrimary)
          .backgroundColor(this.snapshot.vehicle.rapidHeat ? this.pal().coral : this.pal().glassInnerPillBg)
          .borderRadius(12)
          .onClick(() => {
            this.triggerBoolToggle('ac_rapid_heat', this.snapshot.vehicle.rapidHeat);
          })

        Button(this.snapshot.vehicle.defrostActive ? '关闭除霜' : '前窗除霜')
          .layoutWeight(1)
          .height(36)
          .fontSize(12.5)
          .fontColor(this.snapshot.vehicle.defrostActive ? '#FFFFFF' : this.pal().inkPrimary)
          .backgroundColor(this.snapshot.vehicle.defrostActive ? this.pal().amber : this.pal().glassInnerPillBg)
          .borderRadius(12)
          .onClick(() => {
            this.triggerBoolToggle('defrost_set', this.snapshot.vehicle.defrostActive);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(22)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 12 })).animation({ curve: stageSpring() }))
  }

  @Builder
  private buildLevelChips(currentLevel: number, isHeat: boolean, onSelect: (lvl: number) => void) {
    Row({ space: 4 }) {
      ForEach([0, 1, 2, 3], (lvl: number) => {
        Button(lvl === 0 ? '关' : `${lvl}`)
          .layoutWeight(1)
          .height(26)
          .fontSize(11)
          .fontWeight(currentLevel === lvl ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(currentLevel === lvl ? '#FFFFFF' : this.pal().inkSecondary)
          .backgroundColor(
            currentLevel === lvl
              ? (lvl === 0 ? this.pal().inkMuted : (isHeat ? this.pal().coral : this.pal().teal))
              : this.pal().glassInnerPillBg
          )
          .borderRadius(8)
          .padding(0)
          .onClick(() => {
            onSelect(lvl);
          })
      }, (lvl: number) => `lv_${lvl}`)
    }
    .width('100%')
  }

  private seatStatusText(heatLvl: number, ventLvl: number): string {
    if (heatLvl > 0) {
      return `加热 ${heatLvl} 挡`;
    }
    if (ventLvl > 0) {
      return `通风 ${ventLvl} 挡`;
    }
    return '暂未回传实车数据';
  }

  @Builder
  private buildComfortSeatsCard() {
    Column({ space: 12 }) {
      Row() {
        Text('座椅与方向盘')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        if (!this.demoMode) {
          Row({ space: 4 }) {
            SymbolGlyph($r('sys.symbol.lock_fill'))
              .fontSize(11)
              .fontColor([this.pal().inkMuted])
            Text('状态同步 · 控车待接入')
              .fontSize(10.5)
              .fontColor(this.pal().inkMuted)
          }
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(9)
          .backgroundColor(this.pal().glassInnerPillBg)
        } else {
          Text('演示实时交互')
            .fontSize(10.5)
            .fontColor(this.pal().teal)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(9)
            .backgroundColor(this.pal().tealDim)
        }
      }
      .width('100%')

      if (!this.demoMode) {
        Column({ space: 8 }) {
          Row() {
            Text('方向盘加热').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(
              this.snapshot.vehicle.steeringHeat
                ? `已开启 ${Math.max(1, this.snapshot.vehicle.steeringHeatLevel)} 挡`
                : '已关闭'
            )
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.snapshot.vehicle.steeringHeat ? this.pal().amber : this.pal().inkPrimary)
          }.width('100%')

          Row() {
            Text('主驾座椅').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(this.seatStatusText(this.snapshot.vehicle.seatHeatDriver, this.snapshot.vehicle.seatVentDriver))
              .fontSize(12.5)
              .fontColor(
                (this.snapshot.vehicle.seatHeatDriver > 0 || this.snapshot.vehicle.seatVentDriver > 0)
                  ? this.pal().teal
                  : this.pal().inkMuted
              )
          }.width('100%')

          Row() {
            Text('副驾座椅').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(this.seatStatusText(this.snapshot.vehicle.seatHeatPassenger, this.snapshot.vehicle.seatVentPassenger))
              .fontSize(12.5)
              .fontColor(
                (this.snapshot.vehicle.seatHeatPassenger > 0 || this.snapshot.vehicle.seatVentPassenger > 0)
                  ? this.pal().teal
                  : this.pal().inkMuted
              )
          }.width('100%')
        }
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor(this.pal().glassInnerPillBg)

        Text('当前仅开放状态监测，待车云写接口验证后解锁远程调节')
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
          .width('100%')
      } else {
        Row({ space: 10 }) {
          Column({ space: 6 }) {
            Text('主驾座椅')
              .fontSize(12.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')
            Text('通风').fontSize(10.5).fontColor(this.pal().inkSecondary).width('100%')
            this.buildLevelChips(this.snapshot.vehicle.seatVentDriver, false, (lvl: number) => {
              this.triggerComfortOrLock('seat_vent', { 'seat': 'fl', 'level': lvl });
            })
            Text('加热').fontSize(10.5).fontColor(this.pal().inkSecondary).width('100%')
            this.buildLevelChips(this.snapshot.vehicle.seatHeatDriver, true, (lvl: number) => {
              this.triggerComfortOrLock('seat_heat', { 'seat': 'fl', 'level': lvl });
            })
          }
          .layoutWeight(1)
          .padding(10)
          .borderRadius(14)
          .backgroundColor(this.pal().glassInnerPillBg)

          Column({ space: 6 }) {
            Text('副驾座椅')
              .fontSize(12.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')
            Text('通风').fontSize(10.5).fontColor(this.pal().inkSecondary).width('100%')
            this.buildLevelChips(this.snapshot.vehicle.seatVentPassenger, false, (lvl: number) => {
              this.triggerComfortOrLock('seat_vent', { 'seat': 'fr', 'level': lvl });
            })
            Text('加热').fontSize(10.5).fontColor(this.pal().inkSecondary).width('100%')
            this.buildLevelChips(this.snapshot.vehicle.seatHeatPassenger, true, (lvl: number) => {
              this.triggerComfortOrLock('seat_heat', { 'seat': 'fr', 'level': lvl });
            })
          }
          .layoutWeight(1)
          .padding(10)
          .borderRadius(14)
          .backgroundColor(this.pal().glassInnerPillBg)
        }
        .width('100%')

        Row({ space: 10 }) {
          Text('方向盘加热')
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().inkPrimary)
            .width(76)
          Column() {
            this.buildLevelChips(this.snapshot.vehicle.steeringHeatLevel, true, (lvl: number) => {
              this.triggerComfortOrLock('steering_heat', { 'level': lvl });
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(22)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 14 })).animation({ delay: 55, curve: stageSpring() }))
  }

  @Builder
  private buildSunshadeAndFridgeCard() {
    Column({ space: 12 }) {
      Row() {
        Text('遮阳帘与冷暖箱')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        if (!this.demoMode) {
          Text('只读状态')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
            .borderRadius(9)
            .backgroundColor(this.pal().glassInnerPillBg)
        } else {
          Text(`天幕帘 ${Math.round(this.effectiveSunshadePct())}%`)
            .fontSize(11.5)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.effectiveSunshadePct() > 0 ? this.pal().teal : this.pal().inkSecondary)
            .fontFeature("'tnum' 1")
        }
      }
      .width('100%')

      if (!this.demoMode) {
        Column({ space: 8 }) {
          Row() {
            Text('天幕遮阳帘').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(
              this.snapshot.vehicle.hasSunshade
                ? (this.snapshot.vehicle.sunshadeOpen ? '已开启' : '已闭合')
                : '暂未回传'
            )
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.snapshot.vehicle.sunshadeOpen ? this.pal().teal : this.pal().inkPrimary)
          }.width('100%')

          Row() {
            Text('车载冷暖箱').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(
              this.snapshot.vehicle.fridgeActive
                ? `${this.fridgeModeNormalized() === 'warm' ? '制热中' : '制冷中'} · 设定 ${this.currentFridgeTargetC()}°C`
                : `已关闭${this.snapshot.vehicle.hasFridgeTargetTemp ? ` · 预设 ${Math.round(this.snapshot.vehicle.fridgeTargetTempC)}°C` : ''}`
            )
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.snapshot.vehicle.fridgeActive ? this.pal().accent : this.pal().inkPrimary)
          }.width('100%')
        }
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor(this.pal().glassInnerPillBg)

        Text('暂未接入实车写入接口（演示模式下可预览交互）')
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
          .width('100%')
      } else {
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('全闭')
              .fontSize(10.5)
              .fontColor(this.pal().inkMuted)
            Slider({ value: this.effectiveSunshadePct(), min: 0, max: 100, step: 5 })
              .layoutWeight(1)
              .selectedColor(this.pal().teal)
              .onChange((val: number, mode: SliderChangeMode) => {
                const pct = Math.round(val);
                this.previewSunshadePct = pct;
                if (mode === SliderChangeMode.End) {
                  this.onRunCommand('vehicle.primary', 'sunshade_set', JSON.stringify({ 'posPct': pct }));
                  this.previewSunshadePct = -1;
                }
              })
            Text('全开')
              .fontSize(10.5)
              .fontColor(this.pal().inkMuted)
          }
          .width('100%')

          Row({ space: 6 }) {
            ForEach([0, 35, 70, 100], (pct: number) => {
              Button(pct === 0 ? '关闭' : `${pct}%`)
                .layoutWeight(1)
                .height(26)
                .fontSize(11)
                .fontColor(Math.round(this.effectiveSunshadePct()) === pct ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(Math.round(this.effectiveSunshadePct()) === pct ? this.pal().teal : this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  this.triggerComfortOrLock('sunshade_set', { 'posPct': pct });
                })
            }, (pct: number) => `sh_${pct}`)
          }
          .width('100%')
        }
        .width('100%')

        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text('车载冷暖箱')
                .fontSize(13.5)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.pal().inkPrimary)
              Text(
                this.snapshot.vehicle.fridgeActive
                  ? `${this.fridgeModeNormalized() === 'warm' ? '制热保温' : '极速制冷'} · 设定 ${this.currentFridgeTargetC()}°C`
                  : (this.snapshot.vehicle.hasFridgeTargetTemp ? `已关闭 · 预设 ${Math.round(this.snapshot.vehicle.fridgeTargetTempC)}°C` : '已关闭 · 支持 3~15°C / 35~50°C')
              )
                .fontSize(11)
                .fontColor(
                  this.snapshot.vehicle.fridgeActive
                    ? (this.fridgeModeNormalized() === 'warm' ? this.pal().amber : this.pal().accent)
                    : this.pal().inkSecondary
                )
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 5 }) {
              Button('制冷')
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .fontColor(this.snapshot.vehicle.fridgeActive && this.fridgeModeNormalized() === 'cool' ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.snapshot.vehicle.fridgeActive && this.fridgeModeNormalized() === 'cool' ? this.pal().accent : this.pal().glassCardBg)
                .borderRadius(10)
                .onClick(() => {
                  this.applyFridge(true, 'cool', this.fridgeCoolTempC);
                })

              Button('制热')
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .fontColor(this.snapshot.vehicle.fridgeActive && this.fridgeModeNormalized() === 'warm' ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.snapshot.vehicle.fridgeActive && this.fridgeModeNormalized() === 'warm' ? this.pal().amber : this.pal().glassCardBg)
                .borderRadius(10)
                .onClick(() => {
                  this.applyFridge(true, 'warm', this.fridgeWarmTempC);
                })

              Button('关')
                .height(28)
                .fontSize(11)
                .padding({ left: 10, right: 10 })
                .fontColor(!this.snapshot.vehicle.fridgeActive ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(!this.snapshot.vehicle.fridgeActive ? this.pal().inkMuted : this.pal().glassCardBg)
                .borderRadius(10)
                .onClick(() => {
                  this.applyFridge(false, this.fridgeModeNormalized(), this.currentFridgeTargetC());
                })
            }
          }
          .width('100%')

          if (this.snapshot.vehicle.fridgeActive) {
            Row({ space: 10 }) {
              Button() {
                Text('−')
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.currentFridgeTargetC() <= this.fridgeMinTempC() ? this.pal().inkMuted : this.pal().inkPrimary)
              }
              .width(42)
              .height(34)
              .padding(0)
              .backgroundColor(this.pal().glassCardBg)
              .borderRadius(17)
              .border({ width: 0.8, color: this.fridgeModeNormalized() === 'warm' ? this.pal().amber : this.pal().accent })
              .enabled(this.currentFridgeTargetC() > this.fridgeMinTempC())
              .onClick(() => {
                this.applyFridge(true, this.fridgeModeNormalized(), this.currentFridgeTargetC() - 1);
              })

              Column({ space: 1 }) {
                Text(`${this.currentFridgeTargetC()}°C`)
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.pal().inkPrimary)
                  .fontFeature("'tnum' 1")
                Text(this.fridgeModeNormalized() === 'cool' ? '制冷区间 3~15°C' : '制热区间 35~50°C')
                  .fontSize(10)
                  .fontColor(this.pal().inkMuted)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Center)

              Button() {
                Text('+')
                  .fontSize(20)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.currentFridgeTargetC() >= this.fridgeMaxTempC() ? this.pal().inkMuted : this.pal().inkPrimary)
              }
              .width(42)
              .height(34)
              .padding(0)
              .backgroundColor(this.pal().glassCardBg)
              .borderRadius(17)
              .border({ width: 0.8, color: this.fridgeModeNormalized() === 'warm' ? this.pal().amber : this.pal().accent })
              .enabled(this.currentFridgeTargetC() < this.fridgeMaxTempC())
              .onClick(() => {
                this.applyFridge(true, this.fridgeModeNormalized(), this.currentFridgeTargetC() + 1);
              })
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach(
                this.fridgeModeNormalized() === 'cool' ? [4, 8, 12] : [40, 45, 50],
                (presetC: number) => {
                  Button(
                    this.fridgeModeNormalized() === 'cool'
                      ? (presetC === 4 ? '4°C 冰饮' : (presetC === 8 ? '8°C 冷藏' : '12°C 果蔬'))
                      : (presetC === 40 ? '40°C 温奶' : (presetC === 45 ? '45°C 热饮' : '50°C 保温'))
                  )
                    .layoutWeight(1)
                    .height(27)
                    .fontSize(10.5)
                    .fontWeight(this.currentFridgeTargetC() === presetC ? FontWeight.Bold : FontWeight.Medium)
                    .fontColor(this.currentFridgeTargetC() === presetC ? '#FFFFFF' : this.pal().inkSecondary)
                    .backgroundColor(
                      this.currentFridgeTargetC() === presetC
                        ? (this.fridgeModeNormalized() === 'warm' ? this.pal().amber : this.pal().accent)
                        : this.pal().glassCardBg
                    )
                    .borderRadius(9)
                    .onClick(() => {
                      this.applyFridge(true, this.fridgeModeNormalized(), presetC);
                    })
                },
                (presetC: number) => `fr_${this.fridgeModeNormalized()}_${presetC}`
              )
            }
            .width('100%')
          } else {
            Text('选择「制冷 (3~15°C)」或「制热 (35~50°C)」即可精细设定箱内温度')
              .fontSize(11)
              .fontColor(this.pal().inkMuted)
              .width('100%')
          }
        }
        .width('100%')
        .padding(11)
        .borderRadius(14)
        .backgroundColor(this.pal().glassInnerPillBg)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(22)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 14 })).animation({ delay: 110, curve: stageSpring() }))
  }

  @Builder
  private buildTireChip(label: string, bar: number, tempC: number) {
    Column({ space: 2 }) {
      Text(label).fontSize(10.5).fontColor(this.pal().inkMuted)
      Text(bar > 0 ? `${bar.toFixed(1)}` : '--')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(bar > 0 && bar < 2.2 ? this.pal().coral : this.pal().inkPrimary)
        .fontFeature("'tnum' 1")
      Text(tempC > -40 ? `${Math.round(tempC)}°C` : 'bar')
        .fontSize(10)
        .fontColor(this.pal().inkSecondary)
        .fontFeature("'tnum' 1")
    }
    .layoutWeight(1)
    .padding({ top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor(this.pal().glassInnerPillBg)
  }

  @Builder
  private buildVehicleStatusSheet() {
    Column({ space: 10 }) {
      Row() {
        Text('实时车况遥测')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Text('只读监测 · L4 已禁用')
          .fontSize(10.5)
          .fontColor(this.pal().inkMuted)
      }
      .width('100%')

      Column({ space: 8 }) {
        Row() {
          Text('车门锁止').fontSize(12.5).fontColor(this.pal().inkSecondary)
          Blank()
          Text(this.openDoorSummary(this.snapshot.vehicle))
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.snapshot.vehicle.trunkOpen ? this.pal().amber : this.pal().inkPrimary)
        }.width('100%')

        Row() {
          Text('车窗与天幕帘').fontSize(12.5).fontColor(this.pal().inkSecondary)
          Blank()
          Text(`${this.openWindowSummary(this.snapshot.vehicle)}${this.snapshot.vehicle.hasSunshade ? ` · 遮阳帘 ${Math.round(this.snapshot.vehicle.sunshadePosPct)}%` : ''}`)
            .fontSize(12.5)
            .fontColor(this.pal().inkPrimary)
        }.width('100%')

        Row() {
          Text('空气质量').fontSize(12.5).fontColor(this.pal().inkSecondary)
          Blank()
          Text(
            `PM2.5 ${this.snapshot.vehicle.hasPm25 ? this.snapshot.vehicle.insidePm25 : '--'}${this.snapshot.vehicle.hasHumidity ? ` · 湿度 ${this.snapshot.vehicle.insideHumidity}%` : ''}${this.snapshot.vehicle.hasCo2 ? ` · CO₂ ${this.snapshot.vehicle.insideCo2}` : ''}`
          )
            .fontSize(12.5)
            .fontColor(this.pal().inkPrimary)
        }.width('100%')

        if (this.snapshot.vehicle.odometerKm > 0) {
          Row() {
            Text('累计总里程').fontSize(12.5).fontColor(this.pal().inkSecondary)
            Blank()
            Text(`${this.snapshot.vehicle.odometerKm.toFixed(1)} km`)
              .fontSize(12.5)
              .fontColor(this.pal().inkPrimary)
              .fontFeature("'tnum' 1")
          }.width('100%')
        }
      }
      .width('100%')
      .padding(12)
      .borderRadius(14)
      .backgroundColor(this.pal().glassInnerPillBg)

      Row({ space: 8 }) {
        this.buildTireChip('左前', this.snapshot.vehicle.tires.fl, this.snapshot.vehicle.tireTempsC.fl)
        this.buildTireChip('右前', this.snapshot.vehicle.tires.fr, this.snapshot.vehicle.tireTempsC.fr)
        this.buildTireChip('左后', this.snapshot.vehicle.tires.rl, this.snapshot.vehicle.tireTempsC.rl)
        this.buildTireChip('右后', this.snapshot.vehicle.tires.rr, this.snapshot.vehicle.tireTempsC.rr)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(22)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 14 })).animation({ delay: 165, curve: stageSpring() }))
  }

  @Builder
  private buildQuickSummaryCards() {
    Column({ space: 10 }) {
      Column({ space: 8 }) {
        Row({ space: 12 }) {
          Column() {
            SymbolGlyph($r('sys.symbol.bolt_fill'))
              .fontSize(18)
              .fontColor([(this.snapshot.vehicle.charging || this.snapshot.charger.charging) ? this.pal().teal : this.pal().accent])
          }
          .width(36)
          .height(36)
          .borderRadius(18)
          .backgroundColor((this.snapshot.vehicle.charging || this.snapshot.charger.charging) ? this.pal().tealDim : this.pal().accentDim)
          .justifyContent(FlexAlign.Center)

          Column({ space: 2 }) {
            Text('车辆充电')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
            Text(this.unifiedChargeSubtitle())
              .fontSize(12)
              .fontColor(this.pal().inkSecondary)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if ((this.snapshot.charger.hasPower && this.snapshot.charger.powerKw > 0.05) || this.snapshot.vehicle.chargePowerKw > 0.05) {
            Text(`${(this.snapshot.charger.powerKw > 0.05 ? this.snapshot.charger.powerKw : this.snapshot.vehicle.chargePowerKw).toFixed(1)} kW`)
              .fontSize(14.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().teal)
          } else {
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(15)
              .fontColor([this.pal().inkMuted])
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 11, bottom: 11 })
      .borderRadius(20)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
      .onClick(() => {
        DomikiaStore.getInstance().triggerHaptic(12);
        this.onJumpTab(1);
      })

      Row({ space: 12 }) {
        Column() {
          SymbolGlyph($r('sys.symbol.lightbulb_fill'))
            .fontSize(18)
            .fontColor([this.snapshot.entertainment.pcOnline ? this.pal().accent : this.pal().inkSecondary])
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor(this.snapshot.entertainment.pcOnline ? this.pal().accentDim : this.pal().glassInnerPillBg)
        .justifyContent(FlexAlign.Center)

        Column({ space: 2 }) {
          Text('居家空间')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text(`灯光 ${this.modeLabel(this.snapshot.entertainment.activeMode)} · 电脑 ${this.snapshot.entertainment.pcOnline ? '在线' : '休眠'}`)
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(15)
          .fontColor([this.pal().inkMuted])
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 11, bottom: 11 })
      .borderRadius(20)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
      .onClick(() => {
        DomikiaStore.getInstance().triggerHaptic(12);
        this.onJumpTab(3);
      })
    }
    .width('100%')
  }

  @Builder
  private buildLeftPrimaryShowcase(padded: boolean) {
    Column({ space: 10 }) {
      Column() {
        this.buildHeroHeader()
      }
      .width('100%')
      .padding(padded ? { left: 16, right: 16 } : {})

      Vehicle3DOrbitStage({
        vehicle: this.snapshot.vehicle,
        charger: this.snapshot.charger,
        isDark: this.isDark,
        demoMode: this.demoMode,
        isWideLayout: this.isWideLayout,
        sunshadePosPct: this.effectiveSunshadePct(),
        stageHeight: 244,
        sentryActive: this.snapshot.vehicle.sentryActive,
        pendingActionKey: this.pendingActionKey,
        isTabActive: this.isTabActive,
        modelUri: this.demoMode ? '' : DomikiaStore.getInstance().getActiveModelUri(),
        cameraConfig: this.demoMode ? new ModelCameraConfig() : DomikiaStore.getInstance().getActiveModelCamera(),
        partMappings: this.demoMode ? {} : DomikiaStore.getInstance().getActiveModelParts(),
        onToggleTopDown: (wantTop: boolean) => {
          this.topDownActive = wantTop;
        },
        onTapClimate: () => {
          animateTo({ curve: stageSpring() }, () => {
            this.expandedPanel = 'climate';
          });
        },
        onTapCharge: () => {
          this.onJumpTab(1);
        },
        onTapStatus: () => {
          animateTo({ curve: stageSpring() }, () => {
            this.expandedPanel = 'status';
          });
        }
      })

      Text(this.singleLineStatus(this.snapshot.vehicle))
        .fontSize(11.5)
        .fontColor(this.pal().inkSecondary)
        .width('100%')
        .padding(padded ? { left: 16, right: 16 } : {})
        .textAlign(TextAlign.Center)

      Column({ space: 10 }) {
        this.buildCarControlRow()

        if (!this.isWideLayout) {
          if (this.expandedPanel === 'climate') {
            this.buildClimatePanel()
          } else if (this.expandedPanel === 'comfort') {
            this.buildComfortSeatsCard()
            this.buildSunshadeAndFridgeCard()
          } else if (this.expandedPanel === 'status') {
            this.buildVehicleStatusSheet()
          }
        }

        this.buildQuickSummaryCards()
      }
      .width('100%')
      .padding(padded ? { left: 16, right: 16 } : {})
    }
    .width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column({ space: 10 }) {
          if (this.isWideLayout) {
            Row({ space: 0 }) {
              // Left Pane: 1:1 anchored outer-screen showcase (zero reshuffle)
              Column() {
                this.buildLeftPrimaryShowcase(false)
              }
              .layoutWeight(1)

              // Center Hinge Gutter aligned with physical crease
              Row()
                .width(this.foldCreaseWidthVp)

              // Right Expansion Pane: Liquid Glass & Unfold Companion Cockpit
              Column({ space: 12 }) {
                this.buildClimatePanel()
                this.buildComfortSeatsCard()
                this.buildSunshadeAndFridgeCard()
                this.buildVehicleStatusSheet()
              }
              .layoutWeight(1)
              .blur(this.foldRevealProgress < 0.99 ? 16 * (1 - this.foldRevealProgress) : 0)
              .translate({ x: -28 * (1 - this.foldRevealProgress) })
              .scale({ x: 0.94 + 0.06 * this.foldRevealProgress, y: 1.0, centerX: '0%', centerY: '50%' })
              .opacity(this.foldRevealProgress)
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
            .alignItems(VerticalAlign.Top)
          } else {
            this.buildLeftPrimaryShowcase(true)
          }
        }
        .width('100%')
        .padding({
          top: Math.max(96, this.topInsetVp + 20),
          bottom: this.bottomInsetVp + 44
        })
      }
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row()
        .width('100%')
        .height(126)
        .linearGradient({
          angle: 180,
          colors: [
            [this.isDark ? '#000C0E11' : '#00EFECE6', 0.0],
            [this.isDark ? '#CC0C0E11' : '#CCEFECE6', 0.28],
            [this.isDark ? '#FA0C0E11' : '#FAEFECE6', 0.46],
            [this.isDark ? '#FF0C0E11' : '#FFEFECE6', 1.0]
          ]
        })
        .hitTestBehavior(HitTestMode.Transparent)

      if (this.pendingConfirmAct !== '') {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width('100%')
            .height('100%')
            .backgroundColor('#88000000')
            .onClick(() => {
              this.pendingConfirmAct = '';
            })

          Column() {
            this.buildQuickConfirmCard()
          }
          .width('86%')
          .constraintSize({ maxWidth: 390 })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}
