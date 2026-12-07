import { HoldButton } from '../components/HoldButton';
import { DomikiaStore } from '../core/DomikiaStore';
import { LivingRoomCard, SnapshotData } from '../core/Models';
import { getPalette, layoutSpring, ThemePalette } from '../ui/Theme';

@Component
export struct RoomsTab {
  @Prop @Watch('onSnapshotChanged') snapshot: SnapshotData = new SnapshotData();
  @Prop busyAction: boolean = false;
  @Prop isWideLayout: boolean = true;
  @Prop foldRevealProgress: number = 1.0;
  @Prop foldCreaseWidthVp: number = 20;
  @Prop isDark: boolean = true;
  @Prop topInsetVp: number = 90;
  @Prop bottomInsetVp: number = 120;
  @Prop activeHand: string = 'center';

  onRunCommand: (res: string, act: string, paramsJson: string, isL3: boolean) => void =
    (_r: string, _a: string, _p: string, _l: boolean) => {};

  private readonly lightingModes: Array<[string, string]> = [
    ['auto', '自动'],
    ['daily', '日常'],
    ['pc', '电脑'],
    ['game', '游戏'],
    ['movie', '观影'],
    ['music', '音乐'],
    ['night', '夜灯']
  ];

  @State private sliderBrightness: number = 80;
  @State private sliderKelvin: number = 4500;
  private draggingLightSlider: boolean = false;

  aboutToAppear(): void {
    this.syncLightSliders();
  }

  private onSnapshotChanged(): void {
    this.syncLightSliders();
  }

  private syncLightSliders(): void {
    if (this.draggingLightSlider) {
      return;
    }
    if (this.snapshot.entertainment.brightnessPct > 0) {
      this.sliderBrightness = Math.round(this.snapshot.entertainment.brightnessPct);
    }
    if (this.snapshot.entertainment.colorTempK >= 2000) {
      this.sliderKelvin = Math.round(this.snapshot.entertainment.colorTempK);
    }
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private roomCardLabel(card: LivingRoomCard): string {
    if (card.type === 'control.climate') {
      return card.state === 'unavailable' ? '离线' : card.state;
    }
    return card.state === 'on' ? '开启' : '关闭';
  }

  private dpadAlignment(): HorizontalAlign {
    if (this.activeHand === 'left') {
      return HorizontalAlign.Start;
    }
    if (this.activeHand === 'right') {
      return HorizontalAlign.End;
    }
    return HorizontalAlign.Center;
  }

  private dpadWidth(): string {
    return this.activeHand === 'center' ? '100%' : '82%';
  }

  @Builder
  private buildPcSceneCard() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 2 }) {
          Text('娱乐室')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
          Text(`${this.snapshot.entertainment.pcStage} · ${this.snapshot.entertainment.lightingStatus}`)
            .fontSize(12)
            .fontColor(this.pal().inkSecondary)
            .maxLines(1)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.snapshot.entertainment.pcOnline ? 'PC 在线' : 'PC 关机')
          .fontSize(11)
          .fontColor(this.snapshot.entertainment.pcOnline ? this.pal().teal : this.pal().inkMuted)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(this.pal().surfaceElevated)
      }
      .width('100%')

      if (this.snapshot.entertainment.pcOnline) {
        HoldButton({
          label: '长按关机',
          showPowerIcon: true,
          accentColor: this.pal().coral,
          dimColor: this.pal().coralDim,
          textColor: this.pal().coral,
          disabled: this.busyAction,
          isDark: this.isDark,
          durationMs: 600,
          onConfirmed: () => {
            this.onRunCommand('room.entertainment', 'pc_power_off', '{}', false);
          }
        })
      } else {
        Button('唤醒电脑')
          .width('100%')
          .height(42)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().tealDim)
          .border({ width: 0.5, color: this.pal().teal })
          .borderRadius(12)
          .enabled(!this.busyAction)
          .onClick(() => {
            DomikiaStore.getInstance().triggerHaptic(16);
            this.onRunCommand('room.entertainment', 'pc_power_on', '{}', false);
          })
      }

      Button('影院氛围')
        .width('100%')
        .height(38)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pal().inkPrimary)
        .backgroundColor(this.pal().accentDim)
        .border({ width: 0.5, color: this.pal().border })
        .borderRadius(12)
        .enabled(!this.busyAction)
        .onClick(() => {
          DomikiaStore.getInstance().triggerHaptic(18);
          this.onRunCommand('room.entertainment', 'scene_cinema', '{}', false);
        })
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
  private buildLightCard() {
    Column({ space: 10 }) {
      Row() {
        Text('吸顶灯')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.snapshot.entertainment.lightOn })
          .selectedColor(this.pal().teal)
          .enabled(!this.busyAction)
          .onChange((isOn: boolean) => {
            if (isOn !== this.snapshot.entertainment.lightOn) {
              DomikiaStore.getInstance().triggerHaptic(14);
              this.onRunCommand('room.entertainment', 'light_toggle', '{}', false);
            }
          })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text(`亮度 ${Math.round(this.sliderBrightness)}%`)
          .fontSize(12)
          .fontColor(this.pal().inkSecondary)
          .width(72)
        Slider({ value: this.sliderBrightness, min: 5, max: 100, step: 5 })
          .layoutWeight(1)
          .selectedColor(this.pal().amber)
          .onChange((val: number, mode: SliderChangeMode) => {
            this.draggingLightSlider = mode !== SliderChangeMode.End;
            this.sliderBrightness = Math.round(val);
            if (mode === SliderChangeMode.End) {
              this.onRunCommand('room.entertainment', 'light_set', `{"brightnessPct":${this.sliderBrightness}}`, false);
            }
          })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text(`色温 ${Math.round(this.sliderKelvin)}K`)
          .fontSize(12)
          .fontColor(this.pal().inkSecondary)
          .width(72)
        Slider({ value: this.sliderKelvin, min: 2700, max: 6500, step: 100 })
          .layoutWeight(1)
          .selectedColor(this.sliderKelvin < 4200 ? '#D99B4E' : '#7BA7CC')
          .onChange((val: number, mode: SliderChangeMode) => {
            this.draggingLightSlider = mode !== SliderChangeMode.End;
            this.sliderKelvin = Math.round(val);
            if (mode === SliderChangeMode.End) {
              this.onRunCommand('room.entertainment', 'light_set', `{"colorTempK":${this.sliderKelvin}}`, false);
            }
          })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.lightingModes, (item: [string, string]) => {
          Button(item[1])
            .height(28)
            .fontSize(11)
            .fontColor(this.snapshot.entertainment.activeMode === item[0] ? this.pal().onAccent : this.pal().inkPrimary)
            .backgroundColor(this.snapshot.entertainment.activeMode === item[0] ? this.pal().teal : this.pal().surfaceElevated)
            .border({
              width: 0.5,
              color: this.snapshot.entertainment.activeMode === item[0] ? this.pal().teal : this.pal().border
            })
            .borderRadius(14)
            .margin({ right: 6, top: 6 })
            .enabled(!this.busyAction)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(12);
              this.onRunCommand('room.entertainment', 'mode_select', `{"mode":"${item[0]}"}`, false);
            })
        }, (item: [string, string]) => item[0])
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
  private buildLivingRoomCard() {
    Column({ space: 10 }) {
      Text(this.snapshot.livingRoom.name)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.pal().inkPrimary)
        .width('100%')

      ForEach(this.snapshot.livingRoom.cards, (card: LivingRoomCard) => {
        Row() {
          Column({ space: 2 }) {
            Text(card.title)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.pal().inkPrimary)
            if (card.type !== 'control.climate' || (card.state !== 'unavailable' && card.state !== 'unknown')) {
              Text(this.roomCardLabel(card))
                .fontSize(12)
                .fontColor(this.pal().inkSecondary)
            }
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          if (card.type === 'control.light') {
            Toggle({ type: ToggleType.Switch, isOn: card.state === 'on' })
              .selectedColor(this.pal().teal)
              .enabled(!this.busyAction)
              .onChange((isOn: boolean) => {
                if ((card.state === 'on') !== isOn) {
                  this.onRunCommand('room.living_room', 'toggle', `{"cardId":"${card.id}"}`, false);
                }
              })
          } else if (card.type === 'control.climate') {
            if (card.state === 'unavailable' || card.state === 'unknown') {
              Text(card.state === 'unavailable' ? '离线' : '未知')
                .fontSize(11.5)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkMuted)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(10)
                .backgroundColor(this.pal().glassInnerPillBg)
            } else {
              Row({ space: 6 }) {
                Button('−')
                  .width(30)
                  .height(28)
                  .fontSize(15)
                  .padding(0)
                  .fontColor(this.pal().inkPrimary)
                  .backgroundColor(this.pal().glassInnerPillBg)
                  .borderRadius(9)
                  .enabled(!this.busyAction && (!card.hasTemperature || card.temperature > 16))
                  .onClick(() => {
                    const cur = card.hasTemperature ? Math.round(card.temperature) : 24;
                    const next = Math.max(16, cur - 1);
                    DomikiaStore.getInstance().triggerHaptic(12);
                    this.onRunCommand('room.living_room', 'set_temperature', `{"cardId":"${card.id}","temperature":${next}}`, false);
                  })

                Text(`${card.hasTemperature ? Math.round(card.temperature) : 24}°C`)
                  .fontSize(13.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.pal().teal)
                  .fontFeature("'tnum' 1")
                  .width(42)
                  .textAlign(TextAlign.Center)

                Button('+')
                  .width(30)
                  .height(28)
                  .fontSize(15)
                  .padding(0)
                  .fontColor(this.pal().inkPrimary)
                  .backgroundColor(this.pal().glassInnerPillBg)
                  .borderRadius(9)
                  .enabled(!this.busyAction && (!card.hasTemperature || card.temperature < 30))
                  .onClick(() => {
                    const cur = card.hasTemperature ? Math.round(card.temperature) : 24;
                    const next = Math.min(30, cur + 1);
                    DomikiaStore.getInstance().triggerHaptic(12);
                    this.onRunCommand('room.living_room', 'set_temperature', `{"cardId":"${card.id}","temperature":${next}}`, false);
                  })
              }
            }
          }
        }
        .width('100%')
        .padding({ top: 5, bottom: 5 })
      }, (card: LivingRoomCard) => card.id)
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
  private buildRemoteCard() {
    Column({ space: 12 }) {
      Row({ space: 6 }) {
        Text('电视 & ATV')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.pal().inkPrimary)
        if (this.activeHand === 'left' || this.activeHand === 'right') {
          Row({ space: 3 }) {
            SymbolGlyph($r('sys.symbol.hand_point_up_tap'))
              .fontSize(11)
              .fontColor([this.pal().teal])
            Text(this.activeHand === 'left' ? '左手侧' : '右手侧')
              .fontSize(10)
              .fontColor(this.pal().teal)
          }
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(8)
          .backgroundColor(this.pal().tealDim)
        }
        Blank()
        Text(`电视${this.snapshot.entertainment.tvState === 'on' ? '开' : '关'} · 媒体盒 ${
          this.snapshot.entertainment.atvState === 'playing'
            ? '播放中'
            : (this.snapshot.entertainment.atvState === 'paused'
              ? '暂停'
              : (this.snapshot.entertainment.atvState === 'idle' ? '待机' : '关'))
        }`)
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
      }
      .width('100%')

      Row({ space: 6 }) {
        Button(this.snapshot.entertainment.tvState === 'on' ? '关电视' : '开电视')
          .layoutWeight(1)
          .height(34)
          .fontSize(12)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .border({ width: 0.5, color: this.pal().border })
          .borderRadius(10)
          .enabled(!this.busyAction)
          .onClick(() => {
            const targetOn = this.snapshot.entertainment.tvState !== 'on';
            this.onRunCommand('room.entertainment', 'tv_power', `{"on":${targetOn}}`, false);
          })

        Button('−')
          .width(46)
          .height(34)
          .fontSize(15)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .enabled(!this.busyAction)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'tv_volume', '{"dir":"down"}', false);
          })

        Button('静音')
          .width(54)
          .height(34)
          .fontSize(11)
          .fontColor(this.pal().inkSecondary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .enabled(!this.busyAction)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'tv_volume', '{"dir":"mute"}', false);
          })

        Button('+')
          .width(46)
          .height(34)
          .fontSize(15)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .enabled(!this.busyAction)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'tv_volume', '{"dir":"up"}', false);
          })
      }
      .width('100%')

      Column() {
        Column({ space: 8 }) {
          Button() {
            SymbolGlyph($r('sys.symbol.chevron_up'))
              .fontSize(16)
              .fontColor([this.pal().inkPrimary])
          }
          .width(78)
          .height(36)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .onClick(() => {
            DomikiaStore.getInstance().triggerHaptic(12);
            this.onRunCommand('room.entertainment', 'atv_key', '{"command":"up"}', false);
          })

          Row({ space: 8 }) {
            Button() {
              SymbolGlyph($r('sys.symbol.chevron_left'))
                .fontSize(16)
                .fontColor([this.pal().inkPrimary])
            }
            .width(64)
            .height(42)
            .backgroundColor(this.pal().surfaceElevated)
            .borderRadius(10)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(12);
              this.onRunCommand('room.entertainment', 'atv_key', '{"command":"left"}', false);
            })

            Button('确认')
              .width(78)
              .height(42)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().onAccent)
              .backgroundColor(this.pal().teal)
              .borderRadius(21)
              .onClick(() => {
                DomikiaStore.getInstance().triggerHaptic(16);
                this.onRunCommand('room.entertainment', 'atv_key', '{"command":"select"}', false);
              })

            Button() {
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(16)
                .fontColor([this.pal().inkPrimary])
            }
            .width(64)
            .height(42)
            .backgroundColor(this.pal().surfaceElevated)
            .borderRadius(10)
            .onClick(() => {
              DomikiaStore.getInstance().triggerHaptic(12);
              this.onRunCommand('room.entertainment', 'atv_key', '{"command":"right"}', false);
            })
          }

          Button() {
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(16)
              .fontColor([this.pal().inkPrimary])
          }
          .width(78)
          .height(36)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .onClick(() => {
            DomikiaStore.getInstance().triggerHaptic(12);
            this.onRunCommand('room.entertainment', 'atv_key', '{"command":"down"}', false);
          })
        }
        .width(this.dpadWidth())
        .alignItems(HorizontalAlign.Center)
        .animation({ curve: layoutSpring() })
      }
      .width('100%')
      .alignItems(this.dpadAlignment())
      .animation({ curve: layoutSpring() })

      Row({ space: 8 }) {
        Button('返回')
          .layoutWeight(1)
          .height(36)
          .fontSize(12)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'atv_key', '{"command":"menu"}', false);
          })

        Button('播放/暂停')
          .layoutWeight(1)
          .height(36)
          .fontSize(12)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'atv_key', '{"command":"play_pause"}', false);
          })

        Button('语音')
          .layoutWeight(1)
          .height(36)
          .fontSize(12)
          .fontColor(this.pal().inkPrimary)
          .backgroundColor(this.pal().surfaceElevated)
          .borderRadius(10)
          .onClick(() => {
            this.onRunCommand('room.entertainment', 'speaker_media', '{"command":"media_play_pause"}', false);
          })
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

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        if (this.isWideLayout) {
          Row({ space: 0 }) {
            // Left Pane: Entertainment + Light + Living Room (1:1 outer continuity)
            Column({ space: 12 }) {
              this.buildPcSceneCard()
              this.buildLightCard()
              this.buildLivingRoomCard()
            }
            .layoutWeight(1)

            Row().width(this.foldCreaseWidthVp)

            // Right Expansion Pane: Dedicated Smart TV & Media Box Liquid Glass Remote Deck
            Column({ space: 12 }) {
              this.buildRemoteCard()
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
          .padding({ left: 16, right: 16, top: this.topInsetVp + 4, bottom: this.bottomInsetVp + 52 })
        } else {
          Column({ space: 12 }) {
            this.buildPcSceneCard()
            this.buildLightCard()
            this.buildRemoteCard()
            this.buildLivingRoomCard()
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: this.topInsetVp + 4, bottom: this.bottomInsetVp + 52 })
        }
      }
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .height('100%')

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
