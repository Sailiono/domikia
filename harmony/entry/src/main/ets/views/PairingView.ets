import BuildProfile from 'BuildProfile';
import { DomikiaStore } from '../core/DomikiaStore';
import { PathProbeResult } from '../core/Models';
import { getPalette, ThemePalette } from '../ui/Theme';

@Component
export struct PairingView {
  @Prop pathLabel: string = '探测中';
  @Prop pathLatency: number = 0;
  @Prop probes: Array<PathProbeResult> = [];
  @Prop busy: boolean = false;
  @Prop errMsg: string = '';
  @Prop isDark: boolean = true;
  @Prop safeTopVp: number = 36;
  @Prop safeBottomVp: number = 24;

  @StorageProp('domikiaDemoMode') @Watch('onDemoModeChange') private demoMode: boolean = false;
  @StorageProp('domikiaAllowInsecureLanHttp') private allowInsecureLanHttp: boolean = false;
  @State private pairCode: string = '';
  @State private deviceName: string = 'HarmonyOS 设备';
  @State private customUrl: string = DomikiaStore.getInstance().getCustomBaseUrl();
  @State private showAdvanced: boolean = false;

  onDemoModeChange(): void {
    this.customUrl = DomikiaStore.getInstance().getCustomBaseUrl();
  }

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Column({ space: 6 }) {
          Row({ space: 10 }) {
            SymbolGlyph($r('sys.symbol.bolt_circle_fill'))
              .fontSize(28)
              .fontColor([this.pal().teal])
            Text('Domikia')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.pal().inkPrimary)
          }
          Text('能源 · 出行 · 空间安全中控')
            .fontSize(13)
            .fontColor(this.pal().inkSecondary)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ top: this.safeTopVp + 18 })

        Column({ space: 10 }) {
          Row() {
            Text('连接通路')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.pal().inkPrimary)
            Blank()
            Text(this.pathLabel === '离线' ? '暂未连通' : `${this.pathLabel} ${this.pathLatency}ms`)
              .fontSize(12)
              .fontColor(this.pathLabel === '离线' ? this.pal().coral : this.pal().teal)
          }
          .width('100%')

          ForEach(this.probes, (p: PathProbeResult) => {
            Row() {
              Text(p.label)
                .fontSize(12)
                .fontColor(this.pal().inkSecondary)
              Blank()
              Text(p.ok ? `${p.latencyMs}ms` : '离线')
                .fontSize(12)
                .fontColor(p.ok ? this.pal().teal : this.pal().inkMuted)
            }
            .width('100%')
          }, (p: PathProbeResult) => p.id)

          if (!this.demoMode) {
            Button('重测通道')
              .height(32)
              .fontSize(12)
              .fontColor(this.pal().inkPrimary)
              .backgroundColor(this.pal().surfaceElevated)
              .border({ width: 0.5, color: this.pal().border })
              .borderRadius(10)
              .onClick(() => {
                DomikiaStore.getInstance().probeNetwork();
              })
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(20)
        .backgroundEffect({
          radius: this.pal().glassBlurRadius,
          saturation: this.pal().glassSaturation,
          brightness: this.pal().glassBrightness,
          color: this.pal().glassCardBg
        })
        .border({
          width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
          color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
        })
        .shadow({ radius: 14, color: this.pal().cardShadow, offsetY: 4 })

        Column({ space: 12 }) {
          Text('绑定硬件密钥 · HUKS P-256 (人脸/指纹)')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .width('100%')

          Column({ space: 6 }) {
            Text('设备名称')
              .fontSize(12)
              .fontColor(this.pal().inkSecondary)
              .width('100%')
            TextInput({ text: this.deviceName, placeholder: '例如 HarmonyOS 设备' })
              .height(42)
              .fontColor(this.pal().inkPrimary)
              .placeholderColor(this.pal().inkMuted)
              .backgroundColor(this.pal().surfaceElevated)
              .borderRadius(12)
              .onChange((v: string) => {
                this.deviceName = v;
              })
          }

          Column({ space: 6 }) {
            Text('一次性配对码')
              .fontSize(12)
              .fontColor(this.pal().inkSecondary)
              .width('100%')
            TextInput({ text: this.pairCode, placeholder: '输入配对码' })
              .height(44)
              .fontSize(17)
              .fontColor(this.pal().teal)
              .placeholderColor(this.pal().inkMuted)
              .backgroundColor(this.pal().surfaceElevated)
              .borderRadius(12)
              .onChange((v: string) => {
                this.pairCode = v;
              })
          }

          Column({ space: 8 }) {
            Text('网关地址 (BFF URL)')
              .fontSize(12)
              .fontColor(this.pal().inkSecondary)
              .width('100%')
            TextInput({ text: this.customUrl, placeholder: 'https://domikia.example.com' })
              .height(40)
              .fontColor(this.pal().inkPrimary)
              .placeholderColor(this.pal().inkMuted)
              .backgroundColor(this.pal().surfaceElevated)
              .borderRadius(12)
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

          if (this.errMsg.length > 0) {
            Text(this.errMsg)
              .fontSize(12)
              .fontColor(this.pal().coral)
              .width('100%')
          }

          Button(this.busy ? '正在生成密钥并配对...' : '生成密钥并配对')
            .width('100%')
            .height(46)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().onAccent)
            .backgroundColor(this.pal().teal)
            .borderRadius(14)
            .enabled(!this.busy && !this.demoMode && this.pairCode.trim().length >= 4 && this.deviceName.trim().length > 0)
            .onClick(() => {
              DomikiaStore.getInstance().pairDevice(this.pairCode, this.deviceName).catch(() => {});
            })
        }
        .width('100%')
        .padding(16)
        .borderRadius(20)
        .backgroundEffect({
          radius: this.pal().glassBlurRadius,
          saturation: this.pal().glassSaturation,
          brightness: this.pal().glassBrightness,
          color: this.pal().glassCardBg
        })
        .border({
          width: { top: 0.8, left: 0.5, right: 0.5, bottom: 0.5 },
          color: { top: this.pal().glassRimTop, left: this.pal().border, right: this.pal().border, bottom: this.pal().glassRimBottom }
        })
        .shadow({ radius: 14, color: this.pal().cardShadow, offsetY: 4 })
      }
      .width('100%')
      .constraintSize({ maxWidth: 520 })
      .padding({ left: 16, right: 16, bottom: Math.max(24, this.safeBottomVp + 16) })
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
  }
}
