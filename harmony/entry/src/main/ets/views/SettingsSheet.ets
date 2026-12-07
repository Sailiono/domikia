import { uiMaterial } from '@kit.ArkUI';
import BuildProfile from 'BuildProfile';
import { DomikiaStore } from '../core/DomikiaStore';
import { HuaweiFeatures } from '../core/HuaweiFeatures';
import { PathProbeResult, SnapshotData } from '../core/Models';
import {
  getPalette,
  ImmersiveMaterialModifier,
  interactiveSpring,
  ThemePalette
} from '../ui/Theme';

@Component
export struct SettingsSheet {
  @Prop pathLabel: string = '';
  @Prop pathLatency: number = 0;
  @Prop probes: Array<PathProbeResult> = [];
  @Prop deviceId: string = '';
  @Prop deviceName: string = '';
  @Prop actionKeyPolicy: string = 'legacy';
  @Prop actionKeyVersion: number = 1;
  @Prop foldLabel: string = '外屏';
  @Prop isDark: boolean = true;
  @Prop @Watch('onDemoModeChange') demoMode: boolean = false;
  @Prop themeMode: string = 'auto';
  @Prop handOverride: string = 'auto';
  @Prop handStatusText: string = '智感 · 待识别';
  @Prop liveViewStatusText: string = '检测中';
  @Prop snapshot: SnapshotData = new SnapshotData();

  @StorageProp('domikiaAllowInsecureLanHttp') private allowInsecureLanHttp: boolean = false;
  @State private customUrl: string = DomikiaStore.getInstance().getCustomBaseUrl();
  @State private liveViewMsg: string = '';
  @State private entered: boolean = false;
  onClose: () => void = () => {};

  onDemoModeChange(): void {
    this.customUrl = DomikiaStore.getInstance().getCustomBaseUrl();
  }

  private readonly themeModes: Array<[string, string]> = [
    ['auto', '自动'],
    ['light', '浅色'],
    ['dark', '深色']
  ];

  private readonly handModes: Array<[string, string]> = [
    ['auto', '自动'],
    ['left', '左手'],
    ['center', '居中'],
    ['right', '右手']
  ];

  private readonly glassMod: ImmersiveMaterialModifier =
    new ImmersiveMaterialModifier(uiMaterial.ImmersiveStyle.ULTRA_THICK, false, '#CCFFFFFF', true);

  aboutToAppear(): void {
    this.getUIContext().animateTo({ curve: interactiveSpring() }, () => {
      this.entered = true;
    });
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.isDark ? '#99000000' : '#7A000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => {
          this.onClose();
        })

      Scroll() {
        Column({ space: 12 }) {
          Row() {
            Text('设置')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
            Blank()
            Button('完成')
              .height(30)
              .fontSize(12)
              .fontColor(this.pal().accent)
              .backgroundColor(this.pal().glassInnerPillBg)
              .border({ width: 0.5, color: this.pal().border })
              .borderRadius(12)
              .onClick(() => {
                this.onClose();
              })
          }
          .width('100%')

          // Screenshot Showcase Mode (one-tap license plate + privacy sanitization)
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Row({ space: 6 }) {
                  Text('截图展示模式')
                    .fontSize(13.5)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.pal().inkPrimary)
                  if (this.demoMode) {
                    Text('DEMO·00000')
                      .fontSize(10.5)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(this.pal().teal)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor(this.pal().tealDim)
                  }
                }
                Text('隐藏实车演示标记并拦截真实控车')
                  .fontSize(11)
                  .fontColor(this.pal().inkSecondary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Toggle({ type: ToggleType.Switch, isOn: this.demoMode })
                .selectedColor(this.pal().teal)
                .onChange((isOn: boolean) => {
                  DomikiaStore.getInstance().setDemoMode(isOn);
                })
            }
            .width('100%')

            Text('首页长按左上角车辆标题可快速切换')
              .fontSize(10.5)
              .fontColor(this.pal().inkMuted)
              .width('100%')
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Theme Mode: Auto / Light / Dark
          Column({ space: 8 }) {
            Text('外观')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')

            Row({ space: 6 }) {
              ForEach(this.themeModes, (item: [string, string]) => {
                Button(item[1])
                  .layoutWeight(1)
                  .height(32)
                  .fontSize(12)
                  .fontWeight(this.themeMode === item[0] ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.themeMode === item[0] ? this.pal().onAccent : this.pal().inkPrimary)
                  .backgroundColor(this.themeMode === item[0] ? this.pal().accent : this.pal().glassInnerPillBg)
                  .borderRadius(10)
                  .onClick(() => {
                    HuaweiFeatures.getInstance().setThemeMode(item[0]);
                  })
              }, (item: [string, string]) => item[0])
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Device & Keystore
          Column({ space: 6 }) {
            Row() {
              Text(this.deviceName.length > 0 ? this.deviceName : 'HarmonyOS 设备')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().inkPrimary)
              Blank()
              Text(this.foldLabel)
                .fontSize(11)
                .fontColor(this.pal().teal)
            }
            .width('100%')

            Row({ space: 5 }) {
              SymbolGlyph($r('sys.symbol.lock_shield_fill'))
                .fontSize(12)
                .fontColor([this.actionKeyPolicy === 'biometric_v2' ? this.pal().teal : this.pal().amber])
              Text(this.actionKeyPolicy === 'biometric_v2' ? '系统人脸 / 指纹高危锁已启用' : '高危车控待升级生物识别硬件锁')
                .fontSize(11.5)
                .fontColor(this.actionKeyPolicy === 'biometric_v2' ? this.pal().teal : this.pal().amber)
                .maxLines(1)
            }
            .width('100%')

            if (this.actionKeyPolicy !== 'biometric_v2' && !this.demoMode) {
              Button('立即升级系统人脸/指纹高危密钥')
                .width('100%')
                .height(34)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.pal().onAccent)
                .backgroundColor(this.pal().teal)
                .borderRadius(10)
                .margin({ top: 4 })
                .onClick(() => {
                  DomikiaStore.getInstance().triggerActionKeyUpgradeManual().catch(() => {});
                })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Huawei Native Features: 智感握姿 & 实况窗
          Column({ space: 10 }) {
            Text('华为原生特性')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')

            Row() {
              Text('智感握姿')
                .fontSize(12)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Text(this.handStatusText)
                .fontSize(11)
                .fontColor(this.pal().teal)
            }
            .width('100%')

            Row({ space: 6 }) {
              ForEach(this.handModes, (item: [string, string]) => {
                Button(item[1])
                  .layoutWeight(1)
                  .height(30)
                  .fontSize(11)
                  .fontWeight(this.handOverride === item[0] ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.handOverride === item[0] ? this.pal().onAccent : this.pal().inkPrimary)
                  .backgroundColor(this.handOverride === item[0] ? this.pal().teal : this.pal().glassInnerPillBg)
                  .borderRadius(10)
                  .onClick(() => {
                    HuaweiFeatures.getInstance().setHandOverride(item[0]);
                  })
              }, (item: [string, string]) => item[0])
            }
            .width('100%')

            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text('实况窗')
                  .fontSize(12)
                  .fontColor(this.pal().inkSecondary)
                Text(this.liveViewMsg.length > 0 ? this.liveViewMsg : this.liveViewStatusText)
                  .fontSize(11)
                  .fontColor(this.pal().inkMuted)
                  .maxLines(2)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Button('测试预览')
                .height(30)
                .fontSize(11)
                .fontColor(this.pal().accent)
                .backgroundColor(this.pal().glassInnerPillBg)
                .border({ width: 0.5, color: this.pal().border })
                .borderRadius(10)
                .onClick(() => {
                  HuaweiFeatures.getInstance().triggerTestLiveView(this.snapshot).then((msg: string) => {
                    this.liveViewMsg = msg;
                  }).catch(() => {});
                })
            }
            .width('100%')
            .padding({ top: 4 })
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Architecture & Direct Control Channel Status
          Column({ space: 6 }) {
            Text('控制架构')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
              .width('100%')

            Row() {
              Text('车辆通道')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Text((this.snapshot.vehicle.source === 'provider' || this.snapshot.vehicle.source === 'direct') ? '外部插件 · 正常' : 'Home Assistant / 待命')
                .fontSize(11.5)
                .fontColor((this.snapshot.vehicle.source === 'provider' || this.snapshot.vehicle.source === 'direct') ? this.pal().teal : this.pal().amber)
            }
            .width('100%')

            Row() {
              Text('家充桩')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Text(!this.snapshot.charger.stale ? '已连接 · 本地直连' : '待同步')
                .fontSize(11.5)
                .fontColor(!this.snapshot.charger.stale ? this.pal().teal : this.pal().amber)
            }
            .width('100%')

            Row() {
              Text('居家空间')
                .fontSize(11.5)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Text('家居中枢 · 正常')
                .fontSize(11.5)
                .fontColor(this.pal().inkMuted)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Network Probes
          Column({ space: 8 }) {
            Row() {
              Text(`通道 · ${this.pathLabel} (${this.pathLatency}ms)`)
                .fontSize(12)
                .fontColor(this.pathLabel === '离线' ? this.pal().coral : this.pal().teal)
              Blank()
              Button('重测')
                .height(26)
                .fontSize(11)
                .fontColor(this.pal().inkPrimary)
                .backgroundColor(this.pal().glassInnerPillBg)
                .borderRadius(8)
                .onClick(() => {
                  DomikiaStore.getInstance().reprobeAndReconnect();
                })
            }
            .width('100%')

            ForEach(this.probes, (p: PathProbeResult) => {
              Row() {
                Text(p.label)
                  .fontSize(11)
                  .fontColor(this.pal().inkSecondary)
                Blank()
                Text(p.ok ? `${p.latencyMs}ms` : '离线')
                  .fontSize(11)
                  .fontColor(p.ok ? this.pal().teal : this.pal().inkMuted)
              }
              .width('100%')
            }, (p: PathProbeResult) => p.id)
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.pal().cardFill)
          .border({ width: 0.5, color: this.pal().border })
          .shadow({ radius: 6, color: this.pal().cardShadow, offsetY: 1 })

          // Fallback Tunnel
          Column({ space: 8 }) {
            Text('保底隧道 URL')
              .fontSize(11)
              .fontColor(this.pal().inkSecondary)
              .width('100%')
            TextInput({ text: this.customUrl, placeholder: 'https://tunnel.example.com' })
              .height(38)
              .fontSize(13)
              .fontColor(this.pal().inkPrimary)
              .placeholderColor(this.pal().inkMuted)
              .backgroundColor(this.pal().cardFill)
              .border({ width: 0.5, color: this.pal().border })
              .borderRadius(10)
              .enabled(!this.demoMode)
              .opacity(this.demoMode ? 0.6 : 1)
              .onChange((v: string) => {
                if (!this.demoMode) {
                  this.customUrl = v;
                  DomikiaStore.getInstance().setCustomBaseUrl(v);
                }
              })

            if (BuildProfile.DEBUG && !this.demoMode) {
              Row() {
                Text('允许局域网明文 HTTP（仅开发调试）')
                  .fontSize(11.5)
                  .fontColor(this.pal().inkSecondary)
                Blank()
                Toggle({ type: ToggleType.Switch, isOn: this.allowInsecureLanHttp })
                  .selectedColor(this.pal().amber)
                  .onChange((isOn: boolean) => {
                    DomikiaStore.getInstance().setAllowInsecureLanHttp(isOn);
                  })
              }
              .width('100%')
            }
          }

          Button(this.demoMode ? '退出演示模式' : '退出配对')
            .width('100%')
            .height(40)
            .fontSize(13)
            .fontColor(this.demoMode ? this.pal().teal : this.pal().coral)
            .backgroundColor(this.demoMode ? this.pal().surfaceElevated : this.pal().coralDim)
            .border({ width: 0.5, color: this.demoMode ? this.pal().teal : this.pal().coral })
            .borderRadius(12)
            .onClick(() => {
              if (this.demoMode) {
                DomikiaStore.getInstance().setDemoMode(false);
              } else {
                DomikiaStore.getInstance().unpairLocal();
              }
              this.onClose();
            })
        }
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .width('100%')
      .constraintSize({ maxWidth: 520, maxHeight: '86%' })
      .padding({ left: 18, right: 18, top: 18, bottom: 32 })
      .borderRadius({ topLeft: 26, topRight: 26, bottomLeft: 0, bottomRight: 0 })
      .backgroundEffect({
        radius: 36,
        saturation: this.pal().glassSaturation,
        brightness: this.pal().glassBrightness,
        color: this.pal().glassElevatedBg
      })
      .border({
        width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0 },
        color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: Color.Transparent }
      })
      .attributeModifier(this.glassMod)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      .translate({ y: this.entered ? 0 : 48 })
      .opacity(this.entered ? 1 : 0)
    }
    .width('100%')
    .height('100%')
  }
}
