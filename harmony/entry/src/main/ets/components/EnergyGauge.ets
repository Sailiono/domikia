import { getPalette, interactiveSpring, layoutSpring, ThemePalette } from '../ui/Theme';

@Component
export struct EnergyGauge {
  @Prop socPct: number = 0;
  @Prop limitSocPct: number = 90;
  @Prop charging: boolean = false;
  @Prop chargePowerKw: number = 0;
  @Prop plugged: boolean = false;
  @Prop remainChargeMin: number = 0;
  @Prop isDark: boolean = true;

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private clampedSoc(): number {
    return Math.min(100, Math.max(0, Math.round(this.socPct)));
  }

  private clampedLimit(): number {
    if (this.limitSocPct >= 50 && this.limitSocPct <= 100) {
      return Math.round(this.limitSocPct);
    }
    return 90;
  }

  private statusCaption(): string {
    if (this.charging) {
      const kw = this.chargePowerKw > 0.05 ? `${this.chargePowerKw.toFixed(1)} kW` : '充电中';
      const rem = this.remainChargeMin > 0 ? ` · 约 ${this.remainChargeMin}m` : '';
      return `${kw}${rem}`;
    }
    if (this.plugged) {
      return '已插枪待充';
    }
    return '未插枪待命';
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Row({ space: 6 }) {
          Text(`${this.clampedSoc()}%`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.charging ? this.pal().teal : this.pal().inkPrimary)
            .fontFeature("'tnum' 1")

          Text(`上限 ${this.clampedLimit()}%`)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().inkSecondary)
            .fontFeature("'tnum' 1")
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(this.pal().glassInnerPillBg)
        }

        Blank()

        Row({ space: 5 }) {
          if (this.charging) {
            Circle()
              .width(6)
              .height(6)
              .fill(this.pal().teal)
          }
          Text(this.statusCaption())
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.charging ? this.pal().teal : this.pal().inkSecondary)
            .fontFeature("'tnum' 1")
        }
      }
      .width('100%')

      // Liquid Glass 14vp track with Aurora Emerald fluid fill, specular rim, and aligned physical SOC limit detent tick
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(14)
          .borderRadius(7)
          .backgroundColor(this.isDark ? '#24FFFFFF' : '#18000000')
          .border({ width: 0.5, color: this.isDark ? '#26FFFFFF' : '#16000000' })

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width(`${Math.max(5, this.clampedSoc())}%`)
            .height(12)
            .borderRadius(6)
            .linearGradient({
              angle: 90,
              colors: this.isDark
                ? [['#10B981', 0.0], ['#2DD4BF', 1.0]]
                : [['#0A7E6A', 0.0], ['#0D9488', 1.0]]
            })
            .animation({ curve: layoutSpring() })

          // Limit SOC physical detent notch inside the exact same inset coordinate space as the fill bar
          if (this.clampedLimit() < 100) {
            Row()
              .width(2)
              .height(12)
              .borderRadius(1)
              .backgroundColor(this.isDark ? '#D0FFFFFF' : '#80171C20')
              .position({ left: `${this.clampedLimit()}%`, top: 0 })
              .animation({ curve: interactiveSpring() })
          }
        }
        .width('100%')
        .height(12)
        .padding({ left: 1, right: 1 })
      }
      .width('100%')
      .height(14)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .borderRadius(18)
    .backgroundColor(this.pal().cardFill)
    .border({
      width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
      color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
    })
    .shadow({ radius: 8, color: this.pal().cardShadow, offsetY: 2 })
  }
}
