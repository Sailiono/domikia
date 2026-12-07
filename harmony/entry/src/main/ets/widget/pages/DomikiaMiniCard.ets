const miniStorage = new LocalStorage();

@Entry(miniStorage)
@Component
struct DomikiaMiniCard {
  @LocalStorageProp('socPct') socPct: number = 92;
  @LocalStorageProp('rangeKm') rangeKm: number = 311;
  @LocalStorageProp('plugged') plugged: boolean = false;
  @LocalStorageProp('charging') charging: boolean = false;
  @LocalStorageProp('powerW') powerW: number = 0;

  build() {
    Column({ space: 6 }) {
      Row() {
        Text('我的座驾')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F7F6')
        Blank()
        Row()
          .width(7)
          .height(7)
          .borderRadius(4)
          .backgroundColor(this.charging ? '#28C794' : (this.plugged ? '#5B7CFA' : '#646E6B'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Center }) {
        Progress({ value: this.socPct, total: 100, type: ProgressType.Ring })
          .width(72)
          .height(72)
          .color(this.charging ? '#28C794' : '#5B7CFA')
          .backgroundColor('#1E242E')
          .style({ strokeWidth: 7 })

        Text(`${this.socPct}%`)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F7F6')
      }

      Text(this.charging
        ? `${(this.powerW / 1000).toFixed(1)} kW`
        : `${this.rangeKm} km`)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.charging ? '#28C794' : '#94A09C')
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor('#080A0C')
    .justifyContent(FlexAlign.SpaceBetween)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: { targetTab: 0 }
      });
    })
  }
}
