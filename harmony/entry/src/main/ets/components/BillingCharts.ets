import { EnergySummaryState, MeterMonthRow } from '../core/Models';
import { getPalette, ThemePalette } from '../ui/Theme';

@Component
export struct BillingCharts {
  @Prop energy: EnergySummaryState = new EnergySummaryState();
  @Prop chargerRows: Array<MeterMonthRow> = [];
  @Prop isDark: boolean = true;

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text('家充占比')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(this.energy.hasHomeShare ? `${Math.round(this.energy.homeSharePct)}%` : '--')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().teal)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Column({ space: 2 }) {
          Text('较外充已省')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(`¥${Math.round(this.energy.estimatedSavedRmb)}`)
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().accent)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)

        Column({ space: 2 }) {
          Text('充电效率')
            .fontSize(11)
            .fontColor(this.pal().inkSecondary)
          Text(this.energy.hasEfficiency ? `${this.energy.efficiencyPct.toFixed(1)}%` : '--')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .fontFeature("'tnum' 1")
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      Row() {
        Row()
          .width(`${this.energy.hasHomeShare ? Math.round(this.energy.homeSharePct) : 50}%`)
          .height(6)
          .backgroundColor(this.pal().teal)
        Row()
          .layoutWeight(1)
          .height(6)
          .backgroundColor(this.pal().amber)
      }
      .width('100%')
      .borderRadius(3)
      .clip(true)

      Row({ space: 8 }) {
        Text(`家充 ${this.energy.trackedHomeKwh.toFixed(0)} kWh`)
          .fontSize(11.5)
          .fontColor(this.pal().teal)
        Text('·')
          .fontColor(this.pal().inkMuted)
        Text(`外充 ${this.energy.trackedExternalKwh.toFixed(0)} kWh`)
          .fontSize(11.5)
          .fontColor(this.pal().amber)
        Blank()
        Text(`损耗 ${this.energy.netLossKwh.toFixed(0)} kWh`)
          .fontSize(11.5)
          .fontColor(this.pal().inkMuted)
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
}
