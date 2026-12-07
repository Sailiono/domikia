import { DomikiaStore } from '../core/DomikiaStore';
import { getPalette, interactiveSpring, ThemePalette } from '../ui/Theme';

@Component
export struct HoldButton {
  @Prop label: string = '长按确认';
  @Prop accentColor: string = '#28C794';
  @Prop dimColor: string = '#1F28C794';
  @Prop textColor: string = '#F5F5F7';
  @Prop disabled: boolean = false;
  @Prop isDark: boolean = true;
  @Prop durationMs: number = 550;
  @Prop showPowerIcon: boolean = false;
  onConfirmed: () => void = () => {};

  @State private pressing: boolean = false;
  @State private progress: number = 0;
  private timerId: number = -1;
  private startMs: number = 0;
  private fired: boolean = false;

  aboutToDisappear(): void {
    this.stopTimer();
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private startHold(): void {
    if (this.disabled || this.timerId >= 0) {
      return;
    }
    this.fired = false;
    this.pressing = true;
    this.startMs = Date.now();
    DomikiaStore.getInstance().triggerHaptic(10);
    this.timerId = setInterval(() => {
      const elapsed = Date.now() - this.startMs;
      const ratio = Math.min(1, Math.max(0, elapsed / this.durationMs));
      this.progress = ratio;
      if (ratio >= 1 && !this.fired) {
        this.fired = true;
        this.stopTimer();
        DomikiaStore.getInstance().triggerHaptic(32);
        this.onConfirmed();
        this.resetVisual();
      }
    }, 24);
  }

  private resetVisual(): void {
    this.stopTimer();
    this.pressing = false;
    this.getUIContext().animateTo({ curve: interactiveSpring() }, () => {
      this.progress = 0;
    });
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.progress > 0.01) {
        Row()
          .width(`${Math.round(this.progress * 100)}%`)
          .height('100%')
          .backgroundColor(this.dimColor)
      }

      Row({ space: 6 }) {
        if (this.showPowerIcon) {
          SymbolGlyph($r('sys.symbol.power'))
            .fontSize(15)
            .fontColor([this.disabled ? this.pal().inkMuted : this.textColor])
        }
        Text(this.pressing ? `${this.label} ${Math.round(this.progress * 100)}%` : this.label)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.disabled ? this.pal().inkMuted : this.textColor)
          .maxLines(1)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height(42)
    .borderRadius(12)
    .backgroundColor(this.pal().surfaceElevated)
    .border({
      width: 0.5,
      color: this.pressing ? this.accentColor : this.pal().border
    })
    .clip(true)
    .scale({ x: this.pressing ? 0.985 : 1, y: this.pressing ? 0.985 : 1 })
    .onTouch((ev: TouchEvent) => {
      if (this.disabled) {
        return;
      }
      if (ev.type === TouchType.Down) {
        this.startHold();
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        if (!this.fired) {
          this.resetVisual();
        }
      }
    })
  }
}
