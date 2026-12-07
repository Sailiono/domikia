import { BillingCharts } from '../components/BillingCharts';
import { SlideToConfirm } from '../components/SlideToConfirm';
import { SocTargetPicker } from '../components/SocTargetPicker';
import { DomikiaStore } from '../core/DomikiaStore';
import { MeterMonthRow, SnapshotData } from '../core/Models';
import { getPalette, interactiveSpring, layoutSpring, ThemePalette } from '../ui/Theme';

@Component
export struct EnergyTab {
  @Prop snapshot: SnapshotData = new SnapshotData();
  @Prop chargerRows: Array<MeterMonthRow> = [];
  @Prop homeRows: Array<MeterMonthRow> = [];
  @Prop selectedAlias: string = 'charger';
  @Prop busyAction: boolean = false;
  @Prop isWideLayout: boolean = false;
  @Prop foldRevealProgress: number = 1.0;
  @Prop foldCreaseWidthVp: number = 20;
  @Prop isDark: boolean = true;
  @Prop windowWidthVp: number = 360;
  @Prop topInsetVp: number = 90;
  @Prop bottomInsetVp: number = 120;
  @Prop minuteTick: number = 0;
  onSelectAlias: (alias: string) => void = (_a: string) => {};
  onRunCommand: (res: string, act: string, paramsJson?: string) => void = (_r: string, _a: string, _p?: string) => {};
  onConfirmL3: (title: string, desc: string, res: string, act: string, paramsJson: string) => void =
    (_t: string, _d: string, _r: string, _a: string, _p: string) => {};

  @State private selectedGuestKwh: number = 20;
  @State private guestExpanded: boolean = false;
  @State private sectionTab: number = 0; // outer screen: 0=充电控制, 1=账单对账

  aboutToAppear(): void {
    const cur = Math.round(this.snapshot.charger.guestLimitKwh);
    if (cur > 0) {
      this.selectedGuestKwh = cur;
    }
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private nowMinutesShanghai(): number {
    // Include minuteTick dependency so periodic updates refresh countdown cleanly.
    const _tick = this.minuteTick;
    const utcMin = Math.floor(Date.now() / 60000) + 480 + (_tick >= 0 ? 0 : 0);
    return ((utcMin % 1440) + 1440) % 1440;
  }

  private isValleyNow(): boolean {
    const mins = this.nowMinutesShanghai();
    return mins >= 22 * 60 || mins < 8 * 60;
  }

  private periodCountdown(): string {
    const mins = this.nowMinutesShanghai();
    let remMin = 0;
    if (mins >= 22 * 60) {
      remMin = 24 * 60 - mins + 8 * 60;
    } else if (mins < 8 * 60) {
      remMin = 8 * 60 - mins;
    } else {
      remMin = 22 * 60 - mins;
    }
    const h = Math.floor(remMin / 60);
    const m = remMin % 60;
    const suffix = this.isValleyNow() ? '转峰' : '转谷';
    return h > 0 ? `${h}h${m}m${suffix}` : `${m}m${suffix}`;
  }

  private chargerModes(): Array<string> {
    return ['谷电定时(22:00)', '踩点充满(08:00)', '插枪立即充', '仅手动'];
  }

  private shortModeLabel(mode: string): string {
    if (mode.startsWith('谷电')) return '谷电定时';
    if (mode.startsWith('踩点')) return '出发充满';
    if (mode.startsWith('插枪')) return '插枪即充';
    return '手动控制';
  }

  private estimateTopUpText(): string {
    const cur = this.snapshot.vehicle.socPct;
    const tgt = this.snapshot.charger.targetSocPct > 0 ? this.snapshot.charger.targetSocPct : this.snapshot.vehicle.limitSocPct;
    if (cur >= tgt) {
      return '已达目标';
    }
    const rate = this.isValleyNow() ? 0.3353 : 0.5653;
    const eff = this.snapshot.charger.efficiencyPct > 50 ? this.snapshot.charger.efficiencyPct / 100.0 : 0.914;
    const estRmb = Math.max(0.5, ((tgt - cur) * 0.82 / eff) * rate);
    return `补至 ${tgt}% 约 ¥${estRmb.toFixed(1)}`;
  }

  private wallboxSubtitle(): string {
    const ch = this.snapshot.charger;
    const v = this.snapshot.vehicle;
    const maxSoc = ch.effectiveMaxSocPct > 0 ? ch.effectiveMaxSocPct : v.limitSocPct;
    return `车端 ${Math.round(v.socPct)}% · 上限 ${maxSoc}%`;
  }

  @Builder
  private buildTariffAndStatsCard() {
    Column({ space: 12 }) {
      Row() {
        Text('峰谷时段 · 分时电价')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Text(this.isValleyNow() ? '当前谷电' : '当前峰电')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isValleyNow() ? this.pal().teal : this.pal().amber)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(this.isValleyNow() ? this.pal().tealDim : this.pal().amberDim)
      }
      .width('100%')

      Column({ space: 6 }) {
        Stack({ alignContent: Alignment.Start }) {
          Row() {
            Row()
              .width('33.3%')
              .height(6)
              .backgroundColor(this.pal().teal)
            Row()
              .width('58.3%')
              .height(6)
              .backgroundColor(this.pal().amberDim)
            Row()
              .width('8.4%')
              .height(6)
              .backgroundColor(this.pal().teal)
          }
          .width('100%')
          .height(6)
          .borderRadius(3)
          .clip(true)

          Row()
            .width(10)
            .height(10)
            .borderRadius(5)
            .backgroundColor('#FFFFFF')
            .border({ width: 2.2, color: this.isValleyNow() ? this.pal().teal : this.pal().amber })
            .shadow({ radius: 6, color: this.pal().cardShadow })
            .margin({ left: `${Math.min(96, Math.max(1, Math.round((this.nowMinutesShanghai() / 1440) * 100)))}%` })
        }
        .width('100%')
        .height(12)

        Stack() {
          Text('00:00')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
            .fontFeature("'tnum' 1")
            .position({ left: 0, top: 0 })

          Text('08:00 峰段')
            .fontSize(10.5)
            .fontColor(this.pal().inkMuted)
            .fontFeature("'tnum' 1")
            .position({ left: '33%', top: 0 })

          Text('22:00 谷段')
            .fontSize(10.5)
            .fontColor(this.pal().teal)
            .fontFeature("'tnum' 1")
            .position({ right: 0, top: 0 })
        }
        .width('100%')
        .height(16)
      }
      .width('100%')

      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('本月家充')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(`${this.snapshot.charger.monthKwh.toFixed(1)} kWh`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Column({ space: 2 }) {
          Text('累计家充')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(`${Math.round(this.snapshot.charger.totalKwh)} kWh`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)

        Column({ space: 2 }) {
          Text('较外充已省')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(`¥${Math.round(this.snapshot.energy.estimatedSavedRmb)}`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().teal)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .padding({ top: 4 })
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildVehicleBatteryCard() {
    Column({ space: 10 }) {
      Row() {
        Text('车端电池与能耗')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Text(this.snapshot.vehicle.hasSoh ? `健康度 ${this.snapshot.vehicle.sohPct.toFixed(1)}%` : '车云同步')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().teal)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(this.pal().tealDim)
      }
      .width('100%')

      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text('百公里电耗').fontSize(11).fontColor(this.pal().inkSecondary)
          Text(this.snapshot.vehicle.hasAvgConsumption ? `${this.snapshot.vehicle.avgConsumptionKwh.toFixed(1)} kWh` : '--')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.pal().glassInnerPillBg)

        Column({ space: 3 }) {
          Text('累计均耗').fontSize(11).fontColor(this.pal().inkSecondary)
          Text(this.snapshot.vehicle.totalAvgConsumptionKwh > 0 ? `${this.snapshot.vehicle.totalAvgConsumptionKwh.toFixed(1)} kWh` : '--')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.pal().glassInnerPillBg)

        Column({ space: 3 }) {
          Text(this.snapshot.vehicle.hasBatteryTemp ? '电池温度' : '充电上限').fontSize(11).fontColor(this.pal().inkSecondary)
          Text(this.snapshot.vehicle.hasBatteryTemp ? `${Math.round(this.snapshot.vehicle.batteryTempC)}°C` : `${this.snapshot.vehicle.limitSocPct}%`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().teal)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.pal().glassInnerPillBg)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildWallboxCard() {
    Column({ space: 14 }) {
      // Status + Big Power Readout
      Row({ space: 12 }) {
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Circle()
              .width(8)
              .height(8)
              .fill(
                this.snapshot.charger.charging
                  ? this.pal().teal
                  : (this.snapshot.charger.plugged ? this.pal().amber : this.pal().inkMuted)
              )
            Text('车辆充电')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
            Text(`· ${this.snapshot.charger.charging ? '充电中' : this.snapshot.charger.statusDesc}`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.pal().inkSecondary)
            if (this.snapshot.charger.stale) {
              Text('离线')
                .fontSize(10.5)
                .fontColor(this.pal().coral)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(this.pal().coralDim)
            }
          }
          Text(this.wallboxSubtitle())
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          if (this.snapshot.charger.charging || (this.snapshot.charger.hasPower && this.snapshot.charger.powerKw > 0.05)) {
            Row({ space: 4 }) {
              Text(this.snapshot.charger.powerKw.toFixed(1))
                .fontSize(34)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.snapshot.charger.charging ? this.pal().teal : this.pal().inkPrimary)
                .letterSpacing(-1)
                .fontFeature("'tnum' 1")
              Text('kW')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkSecondary)
            }
            .alignItems(VerticalAlign.Bottom)
          } else {
            Text(this.snapshot.charger.plugged ? '已插枪待充' : '空闲待机')
              .fontSize(12.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.snapshot.charger.plugged ? this.pal().amber : this.pal().inkMuted)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(12)
              .backgroundColor(this.snapshot.charger.plugged ? this.pal().amberDim : this.pal().surfaceElevated)
          }

          if (this.snapshot.charger.sessionKwh > 0.05) {
            Text(`本次 ${this.snapshot.charger.sessionKwh.toFixed(1)} kWh`)
              .fontSize(11.5)
              .fontColor(this.pal().teal)
          }
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      // Integrated inline tariff & estimated top-up row
      Row({ space: 6 }) {
        Circle()
          .width(7)
          .height(7)
          .fill(this.isValleyNow() ? this.pal().teal : this.pal().amber)
          .flexShrink(0)
        Text(`${this.isValleyNow() ? '谷电 ¥0.3353/度' : '峰电 ¥0.5653/度'} · ${this.periodCountdown()}`)
          .fontSize(11.5)
          .minFontSize(9.5)
          .maxFontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().inkSecondary)
          .fontFeature("'tnum' 1")
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.estimateTopUpText())
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.isValleyNow() ? this.pal().teal : this.pal().inkPrimary)
          .fontFeature("'tnum' 1")
          .maxLines(1)
          .flexShrink(0)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(12)
      .backgroundColor(this.pal().glassInnerPillBg)

      // Slide start/stop control
      SlideToConfirm({
        plugged: this.snapshot.charger.plugged,
        charging: this.snapshot.charger.charging,
        stale: this.snapshot.charger.stale,
        busy: this.busyAction,
        isDark: this.isDark,
        idleLabel: (!this.isValleyNow() && this.snapshot.charger.mode.startsWith('谷电'))
          ? '滑动立即充电（跳过谷电）'
          : '滑动开始充电',
        windowWidthVp: this.windowWidthVp,
        onTriggered: () => {
          this.onRunCommand(
            'charger.primary',
            this.snapshot.charger.charging ? 'stop' : 'start'
          );
        }
      })

      // Target SOC Slider & Presets
      SocTargetPicker({
        currentSoc: this.snapshot.vehicle.socPct,
        targetSoc: this.snapshot.charger.targetSocPct,
        effectiveMaxSoc: this.snapshot.charger.effectiveMaxSocPct,
        disabled: this.snapshot.charger.stale,
        isDark: this.isDark,
        onSelectSoc: (soc: number) => {
          this.onRunCommand('charger.primary', 'set_target_soc', JSON.stringify({ soc: soc }));
        }
      })

      // 4 Mode chips (compact grid)
      Row({ space: 6 }) {
        ForEach(this.chargerModes(), (m: string) => {
          Button(this.shortModeLabel(m))
            .layoutWeight(1)
            .height(34)
            .fontSize(11.5)
            .fontWeight(this.snapshot.charger.mode === m ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.snapshot.charger.mode === m ? '#FFFFFF' : this.pal().inkSecondary)
            .backgroundColor(this.snapshot.charger.mode === m ? this.pal().accent : this.pal().glassInnerPillBg)
            .borderRadius(12)
            .padding({ left: 4, right: 4 })
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(14);
              this.onRunCommand('charger.primary', 'set_mode', JSON.stringify({ mode: m }));
            })
        }, (m: string) => m)
      }
      .width('100%')
    }
    .width('100%')
    .padding(18)
    .borderRadius(22)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildGuestRow() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text('访客借桩')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
            if (this.snapshot.charger.guestAllow) {
              Text('已放行')
                .fontSize(10.5)
                .fontColor(this.pal().amber)
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(8)
                .backgroundColor(this.pal().amberDim)
            }
          }
          Text(
            this.snapshot.charger.guestAlert
              ? '检测到异常/陌生车辆待核验'
              : `限额 ${Math.round(this.snapshot.charger.guestLimitKwh)} kWh · 硬件私钥签发`
          )
            .fontSize(12)
            .fontColor(this.snapshot.charger.guestAlert ? this.pal().coral : this.pal().inkSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.snapshot.charger.guestAllow) {
          Button('收回')
            .height(32)
            .fontSize(12)
            .fontColor('#FFFFFF')
            .backgroundColor(this.pal().coral)
            .borderRadius(16)
            .onClick(() => {
              this.onRunCommand('charger.primary', 'guest_deny');
            })
        } else {
          Button(this.guestExpanded ? '收起' : '授权借用')
            .height(32)
            .fontSize(12)
            .fontColor(this.pal().inkPrimary)
            .backgroundColor(this.pal().surfaceElevated)
            .border({ width: 0.5, color: this.pal().border })
            .borderRadius(16)
            .onClick(() => {
              animateTo({ curve: interactiveSpring() }, () => {
                this.guestExpanded = !this.guestExpanded;
              });
            })
        }
      }
      .width('100%')

      if (this.guestExpanded && !this.snapshot.charger.guestAllow) {
        Row({ space: 8 }) {
          ForEach([10, 20, 40], (k: number) => {
            Button(`${k} kWh`)
              .height(32)
              .fontSize(11.5)
              .fontColor(this.selectedGuestKwh === k ? '#FFFFFF' : this.pal().inkSecondary)
              .backgroundColor(this.selectedGuestKwh === k ? this.pal().accent : this.pal().surfaceElevated)
              .borderRadius(12)
              .onClick(() => {
                this.selectedGuestKwh = k;
              })
          }, (k: number) => `gk_${k}`)

          Blank()

          Button('硬件签名放行')
            .height(34)
            .fontSize(12.5)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .backgroundColor(this.pal().amber)
            .borderRadius(17)
            .enabled(this.snapshot.charger.plugged && this.snapshot.charger.plugCycleId !== '')
            .onClick(() => {
              this.onConfirmL3(
                '授权访客充电',
                `当前插枪周期将放行本次充电，限额 ${this.selectedGuestKwh} kWh（自动锁止）。`,
                'charger.primary',
                'guest_allow',
                JSON.stringify({ kwh: this.selectedGuestKwh })
              );
            })
        }
        .width('100%')
        .padding({ top: 4 })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: {
        top: this.snapshot.charger.guestAlert ? this.pal().coral : this.pal().glassRimTop,
        left: this.pal().border,
        right: this.pal().border,
        bottom: this.snapshot.charger.guestAlert ? this.pal().coral : this.pal().glassRimBottom
      }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  private displayRows(): Array<MeterMonthRow> {
    const src = this.selectedAlias === 'charger' ? this.chargerRows : this.homeRows;
    const out: Array<MeterMonthRow> = [];
    for (let i = src.length - 1; i >= 0; i--) {
      out.push(src[i]);
    }
    return out;
  }

  @Builder
  private buildKpiRow() {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Text(`车库 · ${this.chargerRows.length > 0 && this.chargerRows.length < 12 ? `近${this.chargerRows.length}月` : '年'}`)
          .fontSize(11)
          .fontColor(this.pal().inkSecondary)
        Text(`¥${this.snapshot.energy.chargerMeterYearCost.toFixed(2)}`)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().teal)
          .fontFeature("'tnum' 1")
        Text(`${this.snapshot.energy.chargerMeterYearKwh.toFixed(0)} kWh`)
          .fontSize(12)
          .fontColor(this.pal().inkMuted)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding(14)
      .borderRadius(18)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })

      Column({ space: 4 }) {
        Text(`住宅 · ${this.homeRows.length > 0 && this.homeRows.length < 12 ? `近${this.homeRows.length}月` : '年'}`)
          .fontSize(11)
          .fontColor(this.pal().inkSecondary)
        Text(`¥${this.snapshot.energy.homeMeterYearCostRmb.toFixed(2)}`)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().accent)
          .fontFeature("'tnum' 1")
        Text(`${this.snapshot.energy.homeMeterYearKwh.toFixed(0)} kWh`)
          .fontSize(12)
          .fontColor(this.pal().inkMuted)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding(14)
      .borderRadius(18)
      .backgroundColor(this.pal().cardFill)
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
        color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
      })
      .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
    }
    .width('100%')
  }

  @Builder
  private buildReconciliationCard() {
    Column({ space: 10 }) {
      Row() {
        Text('表桩对账核验')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        if (this.snapshot.energy.hasEfficiency) {
          Text(`充电效率 ${this.snapshot.energy.efficiencyPct.toFixed(1)}%`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().teal)
        }
      }
      .width('100%')

      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('电网表计已结').fontSize(11).fontColor(this.pal().inkSecondary)
          Text(`${this.snapshot.energy.settledMeterKwh.toFixed(0)} kWh`)
            .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(this.pal().inkPrimary).fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.pal().glassInnerPillBg)

        Column({ space: 2 }) {
          Text('家充桩统计').fontSize(11).fontColor(this.pal().inkSecondary)
          Text(`${this.snapshot.energy.settledChargerKwh.toFixed(0)} kWh`)
            .fontSize(14.5).fontWeight(FontWeight.Bold).fontColor(this.pal().teal).fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.pal().glassInnerPillBg)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  @Builder
  private buildLedgerCard() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text('月度账单')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Button('车库')
          .height(28)
          .fontSize(12)
          .fontColor(this.selectedAlias === 'charger' ? this.pal().onAccent : this.pal().inkSecondary)
          .backgroundColor(this.selectedAlias === 'charger' ? this.pal().teal : this.pal().glassInnerPillBg)
          .borderRadius(14)
          .onClick(() => {
            this.onSelectAlias('charger');
          })

        Button('住宅')
          .height(28)
          .fontSize(12)
          .fontColor(this.selectedAlias === 'home' ? this.pal().onAccent : this.pal().inkSecondary)
          .backgroundColor(this.selectedAlias === 'home' ? this.pal().accent : this.pal().glassInnerPillBg)
          .borderRadius(14)
          .onClick(() => {
            this.onSelectAlias('home');
          })
      }
      .width('100%')

      if (this.snapshot.energy.lastedDate.length > 0) {
        Text(`更新 ${this.snapshot.energy.lastedDate}`)
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
          .width('100%')
      }

      ForEach(this.displayRows(), (row: MeterMonthRow) => {
        Row() {
          Column({ space: 2 }) {
            Row({ space: 6 }) {
              Text(row.month)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkPrimary)
              if (row.adjusted) {
                Text('跨月')
                  .fontSize(10)
                  .fontColor(this.pal().amber)
                  .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                  .borderRadius(5)
                  .backgroundColor(this.pal().amberDim)
              }
            }
            if (this.selectedAlias === 'charger') {
              Text(`桩 ${(row.chargerWh / 1000).toFixed(0)} kWh · 外 ${(row.externalWh / 1000).toFixed(0)} kWh`)
                .fontSize(11)
                .fontColor(this.pal().inkMuted)
            }
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Column({ space: 2 }) {
            Text(`¥${(row.costCents / 100).toFixed(2)}`)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.selectedAlias === 'charger' ? this.pal().teal : this.pal().accent)
              .fontFeature("'tnum' 1")
            Text(`${this.selectedAlias === 'charger' ? '表 ' : ''}${(row.meterWh / 1000).toFixed(1)} kWh`)
              .fontSize(11)
              .fontColor(this.pal().inkMuted)
          }
          .alignItems(HorizontalAlign.End)
        }
        .width('100%')
        .padding({ top: 7, bottom: 7 })
        .border({ width: { bottom: 0.5 }, color: this.pal().border })
      }, (row: MeterMonthRow) => `${row.alias}_${row.month}`)
    }
    .width('100%')
    .padding(16)
    .borderRadius(20)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column({ space: 12 }) {
          if (this.isWideLayout) {
            Row({ space: 0 }) {
              // Left Pane: 1:1 anchored outer-screen wallbox cockpit + tariff + battery + guest
              Column({ space: 12 }) {
                this.buildWallboxCard()
                this.buildTariffAndStatsCard()
                this.buildVehicleBatteryCard()
                this.buildGuestRow()
              }
              .layoutWeight(1)

              Row().width(this.foldCreaseWidthVp)

              // Right Expansion Pane: Merged Billing KPI + Charts + Reconciliation + Ledger
              Column({ space: 12 }) {
                this.buildKpiRow()
                BillingCharts({
                  energy: this.snapshot.energy,
                  chargerRows: this.chargerRows,
                  isDark: this.isDark
                })
                this.buildReconciliationCard()
                this.buildLedgerCard()
              }
              .layoutWeight(1)
              .blur(this.foldRevealProgress < 0.99 ? 16 * (1 - this.foldRevealProgress) : 0)
              .translate({ x: -28 * (1 - this.foldRevealProgress) })
              .scale({ x: 0.94 + 0.06 * this.foldRevealProgress, y: 1.0, centerX: '0%', centerY: '50%' })
              .opacity(this.foldRevealProgress)
              .transition(
                TransitionEffect.OPACITY
                  .combine(TransitionEffect.translate({ y: 14 }))
                  .animation({ duration: 300, curve: layoutSpring() })
              )
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          } else {
            // Outer screen compact Liquid Glass switcher: Charging vs Billing/Reconciliation
            Row({ space: 6 }) {
              Button('充电与电价')
                .layoutWeight(1)
                .height(34)
                .fontSize(12.5)
                .fontWeight(this.sectionTab === 0 ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.sectionTab === 0 ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.sectionTab === 0 ? this.pal().accent : Color.Transparent)
                .borderRadius(14)
                .onClick(() => {
                  DomikiaStore.getInstance().triggerHaptic(10);
                  animateTo({ curve: interactiveSpring() }, () => {
                    this.sectionTab = 0;
                  });
                })

              Button('账单与对账')
                .layoutWeight(1)
                .height(34)
                .fontSize(12.5)
                .fontWeight(this.sectionTab === 1 ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.sectionTab === 1 ? '#FFFFFF' : this.pal().inkSecondary)
                .backgroundColor(this.sectionTab === 1 ? this.pal().teal : Color.Transparent)
                .borderRadius(14)
                .onClick(() => {
                  DomikiaStore.getInstance().triggerHaptic(10);
                  animateTo({ curve: interactiveSpring() }, () => {
                    this.sectionTab = 1;
                  });
                })
            }
            .width('100%')
            .padding(4)
            .borderRadius(18)
            .backgroundColor(this.pal().cardFill)
            .border({ width: 0.5, color: this.pal().border })

            if (this.sectionTab === 0) {
              this.buildWallboxCard()
              this.buildTariffAndStatsCard()
              this.buildVehicleBatteryCard()
              this.buildGuestRow()
            } else {
              this.buildKpiRow()
              BillingCharts({
                energy: this.snapshot.energy,
                chargerRows: this.chargerRows,
                isDark: this.isDark
              })
              this.buildReconciliationCard()
              this.buildLedgerCard()
            }
          }
        }
        .width('100%')
        .padding({
          left: 16,
          right: 16,
          top: this.topInsetVp + 4,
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
    }
    .width('100%')
    .height('100%')
  }
}
