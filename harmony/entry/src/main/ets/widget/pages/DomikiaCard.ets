const widgetStorage = new LocalStorage();

@Entry(widgetStorage)
@Component
struct DomikiaCard {
  @LocalStorageProp('socPct') socPct: number = 80;
  @LocalStorageProp('limitSocPct') limitSocPct: number = 80;
  @LocalStorageProp('rangeKm') rangeKm: number = 400;
  @LocalStorageProp('plugged') plugged: boolean = false;
  @LocalStorageProp('charging') charging: boolean = false;
  @LocalStorageProp('statusDesc') statusDesc: string = '待充';
  @LocalStorageProp('mode') mode: string = '谷电定时(22:00)';
  @LocalStorageProp('powerW') powerW: number = 0;
  @LocalStorageProp('tariffLabel') tariffLabel: string = '峰电';
  @LocalStorageProp('tariffPrice') tariffPrice: string = '¥0.60/度';
  @LocalStorageProp('inValley') inValley: boolean = false;
  @LocalStorageProp('updatedText') updatedText: string = '--:--';

  private badgeText(): string {
    if (this.charging) {
      return `充电中 ${(this.powerW / 1000).toFixed(1)}kW`;
    }
    if (this.plugged) {
      return '已插枪';
    }
    return '未插枪';
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text('我的座驾 · 家充')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F7F6')
        Blank()
        Text(this.badgeText())
          .fontSize(11)
          .fontColor(this.charging ? '#28C794' : (this.plugged ? '#5B7CFA' : '#94A09C'))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .borderRadius(9)
          .backgroundColor('#161B23')

        Text('↻')
          .fontSize(13)
          .fontColor('#94A09C')
          .padding({ left: 6, right: 2 })
          .onClick(() => {
            postCardAction(this, {
              action: 'router',
              abilityName: 'EntryAbility',
              params: { targetTab: 0 }
            });
          })
      }
      .width('100%')

      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          Progress({ value: this.socPct, total: 100, type: ProgressType.Ring })
            .width(64)
            .height(64)
            .color(this.charging ? '#28C794' : '#5B7CFA')
            .backgroundColor('#1E242E')
            .style({ strokeWidth: 6 })

          Column() {
            Text(`${this.socPct}%`)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F5F7F6')
            Text(`${this.limitSocPct}%`)
              .fontSize(9)
              .fontColor('#E5A03E')
          }
        }

        Column({ space: 4 }) {
          Text(`${this.rangeKm} km`)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F5F7F6')
          Text(`${this.mode} · ${this.statusDesc}`)
            .fontSize(11)
            .fontColor('#94A09C')
            .maxLines(1)
          Row({ space: 6 }) {
            Text(`${this.tariffLabel} ${this.tariffPrice}`)
              .fontSize(11)
              .fontColor(this.inValley ? '#5B7CFA' : '#E5A03E')
            Blank()
            Text(this.updatedText)
              .fontSize(10)
              .fontColor('#646E6B')
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(14)
    .backgroundColor('#080A0C')
    .justifyContent(FlexAlign.SpaceBetween)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: { targetTab: 1 }
      });
    })
  }
}
