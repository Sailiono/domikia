import { uiMaterial } from '@kit.ArkUI';
import {
  getPalette,
  ImmersiveMaterialModifier,
  interactiveSpring,
  ThemePalette
} from '../ui/Theme';

@Component
export struct HighRiskDialog {
  @Prop title: string = '高危操作确认';
  @Prop description: string = '';
  @Prop confirmText: string = '硬件签名并执行';
  @Prop isDark: boolean = true;
  onCancel: () => void = () => {};
  onConfirm: () => void = () => {};

  @State private entered: boolean = false;
  @State private submitting: boolean = false;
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
    Stack({ alignContent: Alignment.Center }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.pal().scrim)
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: 14 }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.lock_shield_fill'))
            .fontSize(20)
            .fontColor([this.pal().amber])
          Text(this.title)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
            .layoutWeight(1)
        }
        .width('100%')

        Text(this.description)
          .fontSize(14)
          .lineHeight(20)
          .fontColor(this.pal().inkSecondary)
          .width('100%')

        Text('系统人脸 / 指纹硬件密钥确认（不使用锁屏密码回退）')
          .fontSize(11)
          .fontColor(this.pal().inkSecondary)
          .width('100%')

        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontColor(this.pal().inkPrimary)
            .backgroundColor(this.pal().glassInnerPillBg)
            .border({ width: 0.5, color: this.pal().border })
            .borderRadius(12)
            .enabled(!this.submitting)
            .onClick(() => {
              this.onCancel();
            })

          Button(this.submitting ? '请完成识别...' : this.confirmText)
            .layoutWeight(1)
            .height(42)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().onAccent)
            .backgroundColor(this.pal().amber)
            .borderRadius(12)
            .enabled(!this.submitting)
            .onClick(() => {
              if (this.submitting) {
                return;
              }
              this.submitting = true;
              this.onConfirm();
            })
        }
        .width('100%')
      }
      .width('86%')
      .constraintSize({ maxWidth: 400 })
      .padding(20)
      .borderRadius(22)
      .backgroundEffect({
        radius: 36,
        saturation: this.pal().glassSaturation,
        brightness: this.pal().glassBrightness,
        color: this.pal().glassElevatedBg
      })
      .border({
        width: { top: 0.8, left: 0.6, right: 0.6, bottom: 0.6 },
        color: { top: this.pal().glassRimTop, left: this.pal().amber, right: this.pal().amber, bottom: this.pal().amber }
      })
      .attributeModifier(this.glassMod)
      .scale({ x: this.entered ? 1 : 0.94, y: this.entered ? 1 : 0.94 })
      .opacity(this.entered ? 1 : 0)
    }
    .width('100%')
    .height('100%')
  }
}
