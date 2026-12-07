import { DomikiaStore } from '../core/DomikiaStore';
import { SnapshotData } from '../core/Models';
import {
  followSpring,
  getPalette,
  interactiveSpring,
  liquidSnapSpring,
  ThemePalette
} from '../ui/Theme';

export class DockTabSpec {
  label: string = '';
  symbol: Resource;

  constructor(label: string, symbol: Resource) {
    this.label = label;
    this.symbol = symbol;
  }
}

const DOCK_TABS: Array<DockTabSpec> = [
  new DockTabSpec('首页', $r('sys.symbol.house_fill')),
  new DockTabSpec('能源', $r('sys.symbol.bolt_fill')),
  new DockTabSpec('账单', $r('sys.symbol.doc_text_fill')),
  new DockTabSpec('房间', $r('sys.symbol.square_grid_2x2'))
];

@Component
export struct LiquidGlassDock {
  @Prop @Watch('onTabIdxPropChanged') tabIdx: number = 0;
  @Prop snapshot: SnapshotData = new SnapshotData();
  @Prop isDark: boolean = true;
  @Prop safeBottomVp: number = 0;
  @Prop activeHand: string = 'right';
  @Prop isWideLayout: boolean = false;
  @Prop pendingActionLabel: string = '';
  @Prop completedActionLabel: string = '';

  onSelect: (idx: number) => void = (_idx: number) => {};
  onOpenClimate: () => void = () => {};

  @State private lensPos: number = 0;
  @State private isInteracting: boolean = false;
  @State private lensVisible: boolean = false;
  @State private dragStretchX: number = 1.0;
  @State private glintPct: number = 32;
  @State private capsuleWidthVp: number = 340;
  @State private shimmerRatio: number = 0.0;

  private dragStartPos: number = 0;
  private lastDetentIdx: number = 0;
  private hideLensTimerId: number = -1;
  private shimmerTimerId: number = -1;

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  aboutToAppear(): void {
    this.lensPos = this.tabIdx;
    this.lastDetentIdx = this.tabIdx;
    this.shimmerTimerId = setInterval(() => {
      if (this.pendingActionLabel.length > 0 || this.isChargingActive()) {
        this.shimmerRatio = (this.shimmerRatio + 0.04) % 1.4;
      }
    }, 36);
  }

  aboutToDisappear(): void {
    if (this.hideLensTimerId >= 0) {
      clearTimeout(this.hideLensTimerId);
    }
    if (this.shimmerTimerId >= 0) {
      clearInterval(this.shimmerTimerId);
    }
  }

  private onTabIdxPropChanged(): void {
    if (!this.isInteracting) {
      this.flashLensMomentarily(this.tabIdx);
    }
  }

  private flashLensMomentarily(targetIdx: number): void {
    if (this.hideLensTimerId >= 0) {
      clearTimeout(this.hideLensTimerId);
      this.hideLensTimerId = -1;
    }
    this.lensVisible = true;
    animateTo({ curve: interactiveSpring() }, () => {
      this.lensPos = targetIdx;
      this.dragStretchX = 1.18;
    });
    setTimeout(() => {
      animateTo({ curve: liquidSnapSpring() }, () => {
        this.dragStretchX = 1.0;
      });
    }, 110);
    this.hideLensTimerId = setTimeout(() => {
      this.hideLensTimerId = -1;
      if (!this.isInteracting) {
        animateTo({ curve: interactiveSpring() }, () => {
          this.lensVisible = false;
        });
      }
    }, 380);
  }

  private dockHorizontalOffset(): number {
    return 0;
  }

  private commitIndex(targetIdx: number): void {
    const clamped = Math.max(0, Math.min(DOCK_TABS.length - 1, Math.round(targetIdx)));
    animateTo({ curve: liquidSnapSpring() }, () => {
      this.lensPos = clamped;
      this.isInteracting = false;
      this.dragStretchX = 1.0;
      this.glintPct = 32;
    });
    if (this.hideLensTimerId >= 0) {
      clearTimeout(this.hideLensTimerId);
    }
    this.hideLensTimerId = setTimeout(() => {
      this.hideLensTimerId = -1;
      if (!this.isInteracting) {
        animateTo({ curve: interactiveSpring() }, () => {
          this.lensVisible = false;
        });
      }
    }, 260);
    if (clamped !== this.tabIdx) {
      DomikiaStore.getInstance().triggerHaptic(14);
      this.onSelect(clamped);
    }
  }

  private proximity(idx: number): number {
    const d = Math.abs(this.lensPos - idx);
    return Math.max(0, 1.0 - d);
  }

  private itemColor(idx: number): string {
    const p = this.proximity(idx);
    if (p > 0.52) {
      return this.pal().accent;
    }
    return this.isDark ? '#B8C2CC' : '#3C4652';
  }

  private lensOffsetVp(): number {
    const count = DOCK_TABS.length;
    const innerW = Math.max(200, this.capsuleWidthVp - 12);
    const slotW = innerW / count;
    return 6 + this.lensPos * slotW;
  }

  private lensWidthVp(): number {
    const count = DOCK_TABS.length;
    const innerW = Math.max(200, this.capsuleWidthVp - 12);
    return innerW / count;
  }

  private isChargingActive(): boolean {
    return this.snapshot.vehicle.charging || this.snapshot.charger.charging;
  }

  private showMiniPill(): boolean {
    return (
      this.pendingActionLabel.length > 0 ||
      this.completedActionLabel.length > 0 ||
      this.isChargingActive() ||
      this.snapshot.vehicle.acActive
    );
  }

  private miniPillAccent(): string {
    if (this.pendingActionLabel.length > 0 || this.completedActionLabel.length > 0 || this.isChargingActive()) {
      return this.pal().teal;
    }
    return this.snapshot.vehicle.rapidHeat ? this.pal().amber : this.pal().accent;
  }

  private miniPillProgressRatio(): number {
    if (this.pendingActionLabel.length > 0) {
      return 0.25 + 0.55 * Math.abs(Math.sin(this.shimmerRatio * 2.2));
    }
    if (this.completedActionLabel.length > 0) {
      return 1.0;
    }
    if (this.isChargingActive()) {
      const tgt = Math.max(50, this.snapshot.charger.targetSocPct);
      return Math.min(1.0, Math.max(0.08, this.snapshot.vehicle.socPct / tgt));
    }
    return 0.0;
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
      const soc = Math.round(this.snapshot.vehicle.socPct);
      const tgt = Math.round(this.snapshot.charger.targetSocPct);
      return kw > 0.05 ? `正在充电 ${kw.toFixed(1)} kW` : '正在充电';
    }
    return `座舱空调运行中 · 设定 ${this.snapshot.vehicle.targetTempC.toFixed(1)}°C`;
  }

  private miniPillSecondaryText(): string {
    if (this.pendingActionLabel.length > 0) {
      return '车云同步中';
    }
    if (this.completedActionLabel.length > 0) {
      return '已完成';
    }
    if (this.isChargingActive()) {
      const soc = Math.round(this.snapshot.vehicle.socPct);
      const tgt = Math.round(this.snapshot.charger.targetSocPct);
      return `${soc}% → ${tgt}%`;
    }
    return this.snapshot.vehicle.hasCabinTemp ? `车内 ${this.snapshot.vehicle.cabinTempC.toFixed(1)}°C` : '点击调温';
  }

  @Builder
  private buildMiniStatusCapsule() {
    Stack({ alignContent: Alignment.Start }) {
      // Crystalline Liquid Glass base pill
      Row()
        .width('100%')
        .height('100%')
        .borderRadius(22)
        .backgroundEffect({
          radius: 28,
          saturation: 1.55,
          brightness: this.isDark ? 1.06 : 1.04,
          color: this.pal().dockGlassColor
        })
        .border({ width: 0.65, color: this.pal().dockRimColor })
        .shadow({ radius: 18, color: this.isDark ? '#4D000000' : '#14141E28', offsetY: 5 })

      // Fused translucent progress fill bar (live SOC charging / async sync sweep / complete flash)
      if (this.miniPillProgressRatio() > 0.01) {
        Row()
          .width(`${Math.round(this.miniPillProgressRatio() * 100)}%`)
          .height('100%')
          .linearGradient({
            angle: 90,
            colors: [
              [this.isDark ? '#322DD4BF' : '#240A7A68', 0.0],
              [this.isDark ? '#4D2DD4BF' : '#360D9F72', 1.0]
            ]
          })
          .animation({ curve: interactiveSpring() })
          .hitTestBehavior(HitTestMode.Transparent)
      }

      // Soft sweeping progress shimmer while awaiting async action or active charging
      if (this.pendingActionLabel.length > 0 || this.isChargingActive()) {
        Row()
          .width('100%')
          .height('100%')
          .linearGradient({
            angle: 90,
            colors: [
              ['#002DD4BF', 0.0],
              ['#002DD4BF', Math.max(0, this.shimmerRatio - 0.25)],
              [this.isDark ? '#36FFFFFF' : '#55FFFFFF', Math.min(1, Math.max(0, this.shimmerRatio))],
              ['#002DD4BF', Math.min(1, this.shimmerRatio + 0.25)],
              ['#002DD4BF', 1.0]
            ]
          })
          .hitTestBehavior(HitTestMode.Transparent)
      }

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
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().inkPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Text(this.miniPillSecondaryText())
          .fontSize(11.5)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.miniPillAccent())
      }
      .width('100%')
      .height('100%')
      .padding({ left: 14, right: 14 })
    }
    .width('100%')
    .height(44)
    .constraintSize({ maxWidth: 420 })
    .borderRadius(22)
    .clip(true)
    .translate({ x: this.dockHorizontalOffset() })
    .animation({ curve: interactiveSpring() })
    .transition(
      TransitionEffect.OPACITY
        .combine(TransitionEffect.translate({ y: 14 }))
        .combine(TransitionEffect.scale({ x: 0.95, y: 0.95 }))
        .animation({ curve: interactiveSpring() })
    )
    .onClick(() => {
      if (this.pendingActionLabel.length > 0 || this.completedActionLabel.length > 0) {
        return;
      }
      DomikiaStore.getInstance().triggerHaptic(10);
      if (this.isChargingActive()) {
        this.onSelect(1);
      } else if (this.snapshot.vehicle.acActive) {
        this.onOpenClimate();
      }
    })
  }

  build() {
    Column({ space: 8 }) {
      if (this.showMiniPill()) {
        this.buildMiniStatusCapsule()
      }

      // True Refractive Liquid Glass Bottom Navigation Bar
      Stack({ alignContent: Alignment.Start }) {
        // 1. High-translucency crystalline glass substrate
        Row()
          .width('100%')
          .height('100%')
          .borderRadius(32)
          .backgroundEffect({
            radius: 30,
            saturation: 1.5,
            brightness: this.isDark ? 1.06 : 1.04,
            color: this.pal().dockGlassColor
          })
          .border({ width: 0.75, color: this.pal().dockRimColor })
          .shadow({
            radius: 22,
            color: this.isDark ? '#4D000000' : '#14141E2E',
            offsetY: 8
          })

        // 2. Top inner specular thickness highlight
        Row()
          .width('100%')
          .height('100%')
          .borderRadius(32)
          .linearGradient({
            angle: 180,
            colors: [
              [this.isDark ? '#24FFFFFF' : '#70FFFFFF', 0.0],
              ['#00FFFFFF', 0.42]
            ]
          })
          .hitTestBehavior(HitTestMode.Transparent)

        // 3. Soft ambient tint under resting active icon (NO box border, NO solid white card!)
        Row()
          .width(this.lensWidthVp())
          .height(50)
          .margin({ left: this.lensOffsetVp() })
          .borderRadius(25)
          .radialGradient({
            center: ['50%', '50%'],
            radius: 34,
            colors: [
              [this.isDark ? '#2B2DD4BF' : '#240A7A68', 0.0],
              ['#002DD4BF', 1.0]
            ]
          })
          .hitTestBehavior(HitTestMode.Transparent)

        // 4. High-refraction Liquid Droplet Lens (visible on press, drag & snap motion!)
        if (this.lensVisible || this.isInteracting) {
          Row()
            .width(this.lensWidthVp() - 4)
            .height(54)
            .margin({ left: this.lensOffsetVp() + 2 })
            .borderRadius(27)
            .scale({ x: this.dragStretchX, y: Math.max(0.76, 2.0 - this.dragStretchX) })
            .backgroundEffect({
              radius: 18,
              saturation: 2.35,
              brightness: 1.16,
              color: this.isDark ? '#38FFFFFF' : '#40FFFFFF'
            })
            .radialGradient({
              center: [`${Math.round(this.glintPct)}%`, '18%'],
              radius: 48,
              colors: [['#99FFFFFF', 0.0], ['#00FFFFFF', 1.0]]
            })
            .border({ width: 0.55, color: this.isDark ? '#59FFFFFF' : '#B3FFFFFF' })
            .hitTestBehavior(HitTestMode.Transparent)
            .transition(TransitionEffect.OPACITY.animation({ duration: 150, curve: Curve.EaseOut }))
        }

        // 5. Crisp Tab Icons + Labels (magnifying 1.12x under lens)
        Row() {
          ForEach(DOCK_TABS, (item: DockTabSpec, idx: number) => {
            Column({ space: 2 }) {
              SymbolGlyph(item.symbol)
                .fontSize(20)
                .fontColor([this.itemColor(idx)])
                .scale({
                  x: 0.96 + 0.14 * this.proximity(idx),
                  y: 0.96 + 0.14 * this.proximity(idx)
                })
              Text(item.label)
                .fontSize(10.5)
                .fontWeight(this.proximity(idx) > 0.52 ? FontWeight.Bold : FontWeight.Medium)
                .fontColor(this.itemColor(idx))
                .maxLines(1)
            }
            .layoutWeight(1)
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .borderRadius(26)
            .onClick(() => {
              this.commitIndex(idx);
            })
          }, (_item: DockTabSpec, idx: number) => `dock_${idx}`)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 6, right: 6 })
      }
      .width('100%')
      .height(64)
      .constraintSize({ maxWidth: 420 })
      .borderRadius(32)
      .clip(true)
      .translate({ x: this.dockHorizontalOffset() })
      .animation({ curve: interactiveSpring() })
      .onAreaChange((_oldA: Area, newA: Area) => {
        const w = Number(newA.width);
        if (w > 120) {
          this.capsuleWidthVp = w;
        }
      })
      .gesture(
        PanGesture({ fingers: 1, distance: 3, direction: PanDirection.Horizontal })
          .onActionStart((ev: GestureEvent) => {
            if (this.hideLensTimerId >= 0) {
              clearTimeout(this.hideLensTimerId);
              this.hideLensTimerId = -1;
            }
            this.isInteracting = true;
            this.lensVisible = true;
            this.dragStartPos = this.lensPos;
            if (ev.fingerList !== undefined && ev.fingerList.length > 0) {
              const localX = ev.fingerList[0].localX;
              const innerW = Math.max(200, this.capsuleWidthVp - 12);
              const touchPos = Math.max(0, Math.min(DOCK_TABS.length - 1, ((localX - 6) / innerW) * DOCK_TABS.length - 0.5));
              this.dragStartPos = touchPos;
              this.lensPos = touchPos;
            }
            this.lastDetentIdx = Math.round(this.lensPos);
          })
          .onActionUpdate((ev: GestureEvent) => {
            const slotW = Math.max(48, (this.capsuleWidthVp - 12) / DOCK_TABS.length);
            const raw = this.dragStartPos + ev.offsetX / slotW;
            const clamped = Math.max(0, Math.min(DOCK_TABS.length - 1, raw));
            const stretch = 1.0 + Math.min(0.28, Math.abs(ev.velocityX) / 3600);
            const glint = 50 - Math.max(-32, Math.min(32, ev.velocityX / 55));
            animateTo({ curve: followSpring() }, () => {
              this.lensPos = clamped;
              this.dragStretchX = stretch;
              this.glintPct = glint;
            });
            const det = Math.round(clamped);
            if (det !== this.lastDetentIdx) {
              this.lastDetentIdx = det;
              DomikiaStore.getInstance().triggerHaptic(10);
            }
          })
          .onActionEnd(() => {
            this.commitIndex(this.lensPos);
          })
          .onActionCancel(() => {
            this.commitIndex(this.tabIdx);
          })
      )
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({
      left: 16,
      right: 16,
      bottom: Math.max(10, this.safeBottomVp - 6)
    })
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
