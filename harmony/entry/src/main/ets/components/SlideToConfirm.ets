import { DomikiaStore } from '../core/DomikiaStore';
import {
  buildPointLightReceiverEffect,
  buildPointLightSourceEffect,
  getPalette,
  interactiveSpring,
  OptionalVisualEffectModifier,
  ThemePalette
} from '../ui/Theme';

@Component
export struct SlideToConfirm {
  @Prop plugged: boolean = false;
  @Prop charging: boolean = false;
  @Prop stale: boolean = true;
  @Prop busy: boolean = false;
  @Prop isDark: boolean = true;
  @Prop idleLabel: string = '';
  @Prop @Watch('onLayoutWidthChanged') windowWidthVp: number = 680;
  onTriggered: () => void = () => {};

  @State private trackWidthVp: number = 0;
  @State private dragX: number = 0;
  @State private dragging: boolean = false;
  @State private fired: boolean = false;

  private readonly thumbSize: number = 44;
  private readonly trackHeight: number = 52;
  private readonly pad: number = 4;
  private readonly receiverMod: OptionalVisualEffectModifier =
    new OptionalVisualEffectModifier(buildPointLightReceiverEffect());

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  onLayoutWidthChanged(): void {
    if (this.dragX > 0 || this.dragging) {
      this.dragging = false;
      this.fired = false;
      this.dragX = 0;
    }
  }

  private maxTravel(): number {
    const m = this.trackWidthVp - this.thumbSize - this.pad * 2;
    return m > 0 ? m : 180;
  }

  private isInteractive(): boolean {
    return this.plugged && !this.stale && !this.busy;
  }

  private labelText(): string {
    if (this.busy) {
      return '执行中...';
    }
    if (this.stale) {
      return '同步中';
    }
    if (!this.plugged) {
      return '未插枪';
    }
    return this.charging ? '滑动停止' : (this.idleLabel.length > 0 ? this.idleLabel : '滑动充电');
  }

  private activeColor(): string {
    const p = this.pal();
    if (!this.isInteractive()) {
      return p.inkMuted;
    }
    return this.charging ? p.coral : p.teal;
  }

  private trackBg(): string {
    const p = this.pal();
    if (!this.isInteractive()) {
      return p.surfaceElevated;
    }
    return this.charging ? p.coralDim : p.tealDim;
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.dragX > 2 && this.isInteractive()) {
        Row()
          .width(this.dragX + this.thumbSize + this.pad)
          .height(this.trackHeight)
          .borderRadius(26)
          .backgroundColor(this.charging ? this.pal().coralDim : this.pal().tealDim)
      }

      Row({ space: 6 }) {
        Text(this.labelText())
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isInteractive() ? this.pal().inkPrimary : this.pal().inkMuted)
          .opacity(this.dragX > 32 ? 0.25 : 0.94)
        if (this.isInteractive() && this.dragX < 24) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(13)
            .fontColor([this.activeColor()])
            .opacity(0.85)
        }
      }
      .width('100%')
      .height(this.trackHeight)
      .justifyContent(FlexAlign.Center)
      .padding({ left: 28 })

      Row() {
        SymbolGlyph($r(this.charging ? 'sys.symbol.power' : 'sys.symbol.bolt_fill'))
          .fontSize(18)
          .fontColor([this.isDark ? '#000000' : '#FFFFFF'])
      }
      .width(this.thumbSize)
      .height(this.thumbSize)
      .borderRadius(22)
      .backgroundColor(this.activeColor())
      .justifyContent(FlexAlign.Center)
      .translate({ x: this.pad + this.dragX, y: 0 })
      .scale({ x: this.dragging ? 1.05 : 1, y: this.dragging ? 1.05 : 1 })
      .shadow({ radius: 10, color: this.dragging ? this.pal().tealGlow : this.pal().cardShadow, offsetY: 2 })
      .attributeModifier(new OptionalVisualEffectModifier(
        buildPointLightSourceEffect(this.activeColor(), this.dragging && this.isInteractive())
      ))
    }
    .width('100%')
    .height(this.trackHeight)
    .borderRadius(26)
    .backgroundColor(this.trackBg())
    .border({
      width: 0.5,
      color: this.isInteractive() ? this.activeColor() : this.pal().border
    })
    .clip(true)
    .attributeModifier(this.receiverMod)
    .onAreaChange((_oldVal, newVal) => {
      const w = Number(newVal.width);
      if (!Number.isNaN(w) && w > 0) {
        this.trackWidthVp = w;
      }
    })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 4 })
        .onActionStart(() => {
          if (!this.isInteractive()) {
            return;
          }
          this.fired = false;
          this.dragging = true;
          DomikiaStore.getInstance().triggerHaptic(12);
        })
        .onActionUpdate((ev: GestureEvent) => {
          if (!this.isInteractive() || this.fired) {
            return;
          }
          const maxT = this.maxTravel();
          const next = Math.max(0, Math.min(maxT, ev.offsetX));
          this.dragX = next;
          if (next >= maxT * 0.85 && !this.fired) {
            this.fired = true;
            this.dragX = maxT;
            DomikiaStore.getInstance().triggerHaptic(32);
            this.onTriggered();
          }
        })
        .onActionEnd(() => {
          this.dragging = false;
          this.getUIContext().animateTo({ curve: interactiveSpring() }, () => {
            this.dragX = 0;
          });
        })
        .onActionCancel(() => {
          this.dragging = false;
          this.getUIContext().animateTo({ curve: interactiveSpring() }, () => {
            this.dragX = 0;
          });
        })
    )
  }
}
