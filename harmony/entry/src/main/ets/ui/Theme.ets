import { curves, uiMaterial } from '@kit.ArkUI';
import { hdsEffect } from '@kit.UIDesignKit';

export class ThemePalette {
  isDark: boolean = true;
  bg: string = '#0C0E11';
  stageTop: string = '#0C0E11';
  stageMid: string = '#0C0E11';
  stageFloor: string = '#090B0E';
  surface: string = '#15191F';
  surfaceElevated: string = '#1D232B';
  surfacePill: string = '#262E38';
  surfaceGlass: string = '#7A161B22';
  cardFill: string = '#EB161B22';
  glassCardBg: string = '#7A181D24';
  glassElevatedBg: string = '#8C1E2530';
  glassInnerPillBg: string = '#16FFFFFF';
  glassRimTop: string = '#3BFFFFFF';
  glassRimBottom: string = '#12FFFFFF';
  glassBlurRadius: number = 32;
  glassSaturation: number = 1.45;
  glassBrightness: number = 0.96;
  dockGlassColor: string = '#40141820';
  dockRimColor: string = '#52FFFFFF';
  border: string = '#1CFFFFFF';
  borderStrong: string = '#33FFFFFF';
  cardShadow: string = '#52000000';
  inkPrimary: string = '#F3F5F7';
  inkSecondary: string = '#AAB4BF';
  inkMuted: string = '#8A95A1';
  accent: string = '#2DD4BF';
  accentDim: string = '#242DD4BF';
  onAccent: string = '#06201C';
  teal: string = '#2DD4BF';
  tealDim: string = '#202DD4BF';
  tealGlow: string = '#382DD4BF';
  valley: string = '#60A5FA';
  valleyDim: string = '#2260A5FA';
  amber: string = '#F0AE4A';
  amberDim: string = '#24F0AE4A';
  coral: string = '#FF646B';
  coralDim: string = '#26FF646B';
  indigo: string = '#8B7CF8';
  indigoDim: string = '#228B7CF8';
  trackBg: string = '#252C35';
  dockLight: string = '#33E5E5E5';
  dockMask: string = '#660C0E11';
  scrim: string = '#B8000000';
  materialLight: string = '#66E5E5E5';
}

function createDarkPalette(): ThemePalette {
  return new ThemePalette();
}

function createLightPalette(): ThemePalette {
  const p = new ThemePalette();
  p.isDark = false;
  p.bg = '#EFECE6';
  p.stageTop = '#EFECE6';
  p.stageMid = '#EFECE6';
  p.stageFloor = '#E8E5DD';
  p.surface = '#FAFAF7';
  p.surfaceElevated = '#ECE9E1';
  p.surfacePill = '#E3DFD5';
  p.surfaceGlass = '#B8FAF9F5';
  p.cardFill = '#F4FAF9F5';
  p.glassCardBg = '#ADFFFFFF';
  p.glassElevatedBg = '#CCFFFFFF';
  p.glassInnerPillBg = '#1210161B';
  p.glassRimTop = '#E0FFFFFF';
  p.glassRimBottom = '#1E000000';
  p.glassBlurRadius = 32;
  p.glassSaturation = 1.55;
  p.glassBrightness = 1.04;
  p.dockGlassColor = '#30FFFFFF';
  p.dockRimColor = '#CCFFFFFF';
  p.border = '#14000000';
  p.borderStrong = '#24000000';
  p.cardShadow = '#12182026';
  p.inkPrimary = '#171C20';
  p.inkSecondary = '#59636E';
  p.inkMuted = '#88929C';
  p.accent = '#0A7E6A';
  p.accentDim = '#1A0A7E6A';
  p.onAccent = '#FFFFFF';
  p.teal = '#0A7E6A';
  p.tealDim = '#180A7E6A';
  p.tealGlow = '#300A7E6A';
  p.valley = '#2E63F2';
  p.valleyDim = '#182E63F2';
  p.amber = '#C97A10';
  p.amberDim = '#1CC97A10';
  p.coral = '#D93036';
  p.coralDim = '#18D93036';
  p.indigo = '#5E5CE6';
  p.indigoDim = '#185E5CE6';
  p.trackBg = '#DFDCD4';
  p.dockLight = '#38FFFFFF';
  p.dockMask = '#66F3F1EC';
  p.scrim = '#66000000';
  p.materialLight = '#CCFFFFFF';
  return p;
}

export const DARK_PALETTE: ThemePalette = createDarkPalette();
export const LIGHT_PALETTE: ThemePalette = createLightPalette();

export function getPalette(isDark: boolean): ThemePalette {
  return isDark ? DARK_PALETTE : LIGHT_PALETTE;
}

export class OptionalVisualEffectModifier implements AttributeModifier<CommonAttribute> {
  private readonly effect: VisualEffect | undefined;

  constructor(effect: VisualEffect | undefined) {
    this.effect = effect;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    if (this.effect !== undefined) {
      instance.visualEffect(this.effect);
    }
  }
}

export class ImmersiveMaterialModifier implements AttributeModifier<CommonAttribute> {
  private readonly style: uiMaterial.ImmersiveStyle;
  private readonly interactive: boolean;
  private readonly lightColor: string;
  private readonly applyShadow: boolean;

  constructor(
    style: uiMaterial.ImmersiveStyle = uiMaterial.ImmersiveStyle.THIN,
    interactive: boolean = true,
    lightColor: string = '#CCFFFFFF',
    applyShadow: boolean = true
  ) {
    this.style = style;
    this.interactive = interactive;
    this.lightColor = lightColor;
    this.applyShadow = applyShadow;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    try {
      if (!uiMaterial.isImmersiveMaterialSupported()) {
        return;
      }
      instance.systemMaterial(new uiMaterial.ImmersiveMaterial({
        style: this.style,
        applyShadow: this.applyShadow,
        interactive: this.interactive,
        lightEffect: this.interactive ? { color: this.lightColor } : undefined
      }));
    } catch (_e) {
    }
  }
}

export function followSpring(): ICurve {
  return curves.responsiveSpringMotion(0.15, 0.86);
}

export function liquidSnapSpring(): ICurve {
  return curves.springMotion(0.42, 0.66);
}

export function interactiveSpring(): ICurve {
  return curves.springMotion(0.35, 0.84);
}

export function layoutSpring(): ICurve {
  return curves.springMotion(0.45, 0.88);
}

export function stageSpring(): ICurve {
  return curves.springMotion(0.50, 0.88);
}

export function hotspotSpring(): ICurve {
  return curves.springMotion(0.40, 0.78);
}

export function buildPointLightSourceEffect(color: string, active: boolean): VisualEffect | undefined {
  try {
    return new hdsEffect.HdsEffectBuilder()
      .pointLight({
        sourceType: active ? hdsEffect.PointLightSourceType.BRIGHT : hdsEffect.PointLightSourceType.NONE,
        illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER_CONTENT,
        options: {
          color: color,
          intensity: active ? 1.0 : 0,
          height: 96,
          bloom: 0.65
        }
      })
      .buildEffect();
  } catch (_e) {
    return undefined;
  }
}

export function buildAuroraCanvasFlowEffect(isDark: boolean): VisualEffect | undefined {
  try {
    const colors: Array<ResourceColor> = isDark
      ? ['#0C0E11', '#11221F', '#0E1719', '#090B0E']
      : ['#EFECE6', '#E4EFEA', '#ECEAE2', '#E9E6DE'];
    return new hdsEffect.HdsEffectBuilder()
      .shaderEffect({
        effectType: hdsEffect.EffectType.UV_BACKGROUND_FLOW_LIGHT,
        params: {
          colorSource: colors
        }
      })
      .buildEffect();
  } catch (_e) {
    return undefined;
  }
}

export function buildGlassPressEffect(): VisualEffect | undefined {
  try {
    return new hdsEffect.HdsEffectBuilder()
      .pressShadow(hdsEffect.PressShadowType.BLEND_GRADIENT)
      .buildEffect();
  } catch (_e) {
    return undefined;
  }
}

export function buildPointLightReceiverEffect(): VisualEffect | undefined {
  try {
    return new hdsEffect.HdsEffectBuilder()
      .pointLight({
        sourceType: hdsEffect.PointLightSourceType.NONE,
        illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER
      })
      .buildEffect();
  } catch (_e) {
    return undefined;
  }
}
