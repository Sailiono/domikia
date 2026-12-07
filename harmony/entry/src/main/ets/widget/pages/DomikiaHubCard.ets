const hubStorage = new LocalStorage();

@Entry(hubStorage)
@Component
struct DomikiaHubCard {
  @LocalStorageProp('socPct') socPct: number = 80;
  @LocalStorageProp('limitSocPct') limitSocPct: number = 80;
  @LocalStorageProp('rangeKm') rangeKm: number = 400;
  @LocalStorageProp('plugged') plugged: boolean = false;
  @LocalStorageProp('charging') charging: boolean = false;
  @LocalStorageProp('powerW') powerW: number = 0;
  @LocalStorageProp('tariffLabel') tariffLabel: string = '峰电';
  @LocalStorageProp('tariffPrice') tariffPrice: string = '¥0.5653/度';
  @LocalStorageProp('inValley') inValley: boolean = false;
  @LocalStorageProp('monthKwh') monthKwh: number = 0;
  @LocalStorageProp('chargerYearCost') chargerYearCost: number = 0;
  @LocalStorageProp('savedRmb') savedRmb: number = 0;
  @LocalStorageProp('pcOnline') pcOnline: boolean = false;
  @LocalStorageProp('lightOn') lightOn: boolean = false;
  @LocalStorageProp('updatedText') updatedText: string = '--:--';

  build() {
    Column({ space: 10 }) {
      Row() {
        Text('Domikia')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F5F7F6')
        Blank()
        Text(`${this.tariffLabel} ${this.tariffPrice}`)
          .fontSize(11)
          .fontColor(this.inValley ? '#5B7CFA' : '#E5A03E')
      }
      .width('100%')

      Row({ space: 14 }) {
        Stack({ alignContent: Alignment.Center }) {
          Progress({ value: this.socPct, total: 100, type: ProgressType.Ring })
            .width(76)
            .height(76)
            .color(this.charging ? '#28C794' : '#5B7CFA')
            .backgroundColor('#1E242E')
            .style({ strokeWidth: 8 })

          Column() {
            Text(`${this.socPct}%`)
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F5F7F6')
            Text(`上限 ${this.limitSocPct}%`)
              .fontSize(9)
              .fontColor('#E5A03E')
          }
        }

        Column({ space: 4 }) {
          Text(`我的座驾 · ${this.rangeKm} km`)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F5F7F6')
          Text(this.charging ? `充电中 ${(this.powerW / 1000).toFixed(1)}kW` : (this.plugged ? '已插枪待充' : '未插枪'))
            .fontSize(12)
            .fontColor(this.charging ? '#28C794' : '#94A09C')
          Text(`本月 ${this.monthKwh.toFixed(1)}° · 已省 ¥${this.savedRmb}`)
            .fontSize(11)
            .fontColor('#28C794')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding(12)
      .borderRadius(14)
      .backgroundColor('#12151A')
      .onClick(() => {
        postCardAction(this, {
          action: 'router',
          abilityName: 'EntryAbility',
          params: { targetTab: 1 }
        });
      })

      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text('账单 · 年')
            .fontSize(11)
            .fontColor('#94A09C')
          Text(`¥${this.chargerYearCost.toFixed(0)}`)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor('#28C794')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .padding(11)
        .borderRadius(14)
        .backgroundColor('#12151A')
        .onClick(() => {
          postCardAction(this, {
            action: 'router',
            abilityName: 'EntryAbility',
            params: { targetTab: 1 }
          });
        })

        Column({ space: 3 }) {
          Text('娱乐室')
            .fontSize(11)
            .fontColor('#94A09C')
          Text(`${this.pcOnline ? 'PC开' : 'PC关'} · ${this.lightOn ? '灯开' : '灯关'}`)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F5F7F6')
            .maxLines(1)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .padding(11)
        .borderRadius(14)
        .backgroundColor('#12151A')
        .onClick(() => {
          postCardAction(this, {
            action: 'router',
            abilityName: 'EntryAbility',
            params: { targetTab: 3 }
          });
        })
      }
      .width('100%')

      Row() {
        Text(`更新 ${this.updatedText}`)
          .fontSize(10)
          .fontColor('#646E6B')
        Blank()
        Text('点击刷新')
          .fontSize(10)
          .fontColor('#38BDF8')
          .onClick(() => {
            postCardAction(this, {
              action: 'message',
              params: { action: 'refresh' }
            });
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(14)
    .backgroundColor('#080A0C')
    .justifyContent(FlexAlign.SpaceBetween)
  }
}
