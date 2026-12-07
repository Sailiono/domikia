import { DomikiaStore } from '../core/DomikiaStore';
import { getPalette, interactiveSpring, ThemePalette } from '../ui/Theme';

@Component
export struct SocTargetPicker {
  @Prop currentSoc: number = 0;
  @Prop targetSoc: number = 90;
  @Prop effectiveMaxSoc: number = 92;
  @Prop disabled: boolean = false;
  @Prop isDark: boolean = true;
  onSelectSoc: (soc: number) => void = (_s: number) => {};

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private buildPresets(): Array<number> {
    const base = [70, 80, 85, 90, 95, 100];
    const out: Array<number> = [];
    for (let i = 0; i < base.length; i++) {
      if (base[i] <= this.effectiveMaxSoc) {
        out.push(base[i]);
      }
    }
    if (out.indexOf(this.effectiveMaxSoc) < 0 && this.effectiveMaxSoc >= 50 && this.effectiveMaxSoc <= 100) {
      out.push(this.effectiveMaxSoc);
    }
    // Guarantee clean single-row fit (at most 5 presets, preserving effectiveMaxSoc at the end)
    while (out.length > 5) {
      out.shift();
    }
    return out;
  }

  private clampTarget(val: number): number {
    return Math.min(this.effectiveMaxSoc, Math.max(50, Math.round(val)));
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Row({ space: 8 }) {
          Text(`目标 ${Math.round(this.targetSoc)}%`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().teal)
          if (Math.round(this.targetSoc) < this.effectiveMaxSoc) {
            Text(`上限 ${this.effectiveMaxSoc}%`)
              .fontSize(11)
              .fontColor(this.pal().amber)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(10)
              .backgroundColor(this.pal().amberDim)
          }
        }

        Blank()

        Row({ space: 6 }) {
          Button('−1%')
            .height(32)
            .fontSize(12)
            .fontColor(this.pal().inkPrimary)
            .backgroundColor(this.pal().surfaceElevated)
            .border({ width: 0.5, color: this.pal().border })
            .borderRadius(10)
            .enabled(!this.disabled && this.targetSoc > 50)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(14);
              this.onSelectSoc(this.clampTarget(this.targetSoc - 1));
            })

          Button('+1%')
            .height(32)
            .fontSize(12)
            .fontColor(this.pal().inkPrimary)
            .backgroundColor(this.pal().surfaceElevated)
            .border({ width: 0.5, color: this.pal().border })
            .borderRadius(10)
            .enabled(!this.disabled && this.targetSoc < this.effectiveMaxSoc)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(14);
              this.onSelectSoc(this.clampTarget(this.targetSoc + 1));
            })
        }
      }
      .width('100%')

      Row() {
        Row()
          .width(`${Math.min(100, Math.max(0, this.currentSoc))}%`)
          .height('100%')
          .backgroundColor(this.pal().accent)
          .animation({ curve: interactiveSpring() })
        Row()
          .width(`${Math.max(0, Math.min(this.effectiveMaxSoc, this.targetSoc) - Math.min(100, this.currentSoc))}%`)
          .height('100%')
          .backgroundColor(this.pal().teal)
          .animation({ curve: interactiveSpring() })
        Blank()
        if (this.effectiveMaxSoc < 100) {
          Row()
            .width(`${100 - this.effectiveMaxSoc}%`)
            .height('100%')
            .backgroundColor(this.pal().borderStrong)
        }
      }
      .width('100%')
      .height(8)
      .borderRadius(4)
      .backgroundColor(this.pal().trackBg)
      .clip(true)

      // Single-row equal-width presets (no orphan wrapping onto second line!)
      Row({ space: 6 }) {
        ForEach(this.buildPresets(), (preset: number) => {
          Button(`${preset}%`)
            .layoutWeight(1)
            .height(32)
            .fontSize(12)
            .fontWeight(Math.round(this.targetSoc) === preset ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(Math.round(this.targetSoc) === preset ? this.pal().onAccent : this.pal().inkPrimary)
            .backgroundColor(Math.round(this.targetSoc) === preset ? this.pal().accent : this.pal().surfaceElevated)
            .border({
              width: 0.5,
              color: Math.round(this.targetSoc) === preset ? this.pal().accent : this.pal().border
            })
            .borderRadius(16)
            .padding({ left: 4, right: 4 })
            .enabled(!this.disabled)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(14);
              this.onSelectSoc(preset);
            })
        }, (item: number) => `${item}`)
      }
      .width('100%')
    }
    .width('100%')
  }
}
