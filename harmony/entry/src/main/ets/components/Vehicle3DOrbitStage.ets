import {
  Camera,
  DirectionalLight,
  Environment,
  EnvironmentBackgroundType,
  Image as SceneImage,
  LightType,
  Node,
  Quaternion,
  RenderingPipelineType,
  Scene,
  ToneMappingType
} from '@kit.ArkGraphics3D';
import { DomikiaStore } from '../core/DomikiaStore';
import { ChargerState, ModelCameraConfig, VehicleState } from '../core/Models';
import { getPalette, hotspotSpring, interactiveSpring, ThemePalette } from '../ui/Theme';

const HERO_YAW_DEG = 38.0;
const HERO_PITCH_DEG = 16.0;
const HERO_DIST_M = 5.8;
const TOP_YAW_DEG = 0.0;
const TOP_PITCH_DEG = 82.0;
const TOP_DIST_M = 7.6;
const TARGET_Y_M = 0.54;

function normalizeYaw(deg: number): number {
  const m = deg % 360;
  return m < 0 ? m + 360 : m;
}

function shortestYawDelta(fromDeg: number, toDeg: number): number {
  let d = normalizeYaw(toDeg) - normalizeYaw(fromDeg);
  if (d > 180) {
    d -= 360;
  } else if (d < -180) {
    d += 360;
  }
  return d;
}

function smoothstep(t: number): number {
  const c = Math.max(0, Math.min(1, t));
  return c * c * (3 - 2 * c);
}

function lookAtQuaternion(
  ex: number,
  ey: number,
  ez: number,
  tx: number,
  ty: number,
  tz: number
): Quaternion {
  let fx = tx - ex;
  let fy = ty - ey;
  let fz = tz - ez;
  const fLen = Math.max(1e-6, Math.sqrt(fx * fx + fy * fy + fz * fz));
  fx /= fLen;
  fy /= fLen;
  fz /= fLen;

  // World up (+Y)
  let rx = fy * 0 - fz * 1; // f x (0,1,0) = (-fz, 0, fx)
  let ry = 0;
  let rz = fx * 1 - fy * 0;
  // Wait: f x up = (fy*0 - fz*1, fz*0 - fx*0, fx*1 - fy*0) = (-fz, 0, fx)
  const rLen = Math.sqrt(rx * rx + rz * rz);
  if (rLen < 1e-5) {
    rx = 0;
    ry = 0;
    rz = -1;
  } else {
    rx /= rLen;
    rz /= rLen;
  }

  // zBasis = -f
  const zx = -fx;
  const zy = -fy;
  const zz = -fz;
  // yBasis = zBasis x xBasis
  const ux = zy * rz - zz * ry;
  const uy = zz * rx - zx * rz;
  const uz = zx * ry - zy * rx;

  // Matrix columns: (rx,ry,rz), (ux,uy,uz), (zx,zy,zz)
  const trace = rx + uy + zz;
  let qx = 0;
  let qy = 0;
  let qz = 0;
  let qw = 1;
  if (trace > 0) {
    const s = 2.0 * Math.sqrt(trace + 1.0);
    qw = 0.25 * s;
    qx = (uz - zy) / s;
    qy = (zx - rz) / s;
    qz = (ry - ux) / s;
  } else if (rx > uy && rx > zz) {
    const s = 2.0 * Math.sqrt(1.0 + rx - uy - zz);
    qw = (uz - zy) / s;
    qx = 0.25 * s;
    qy = (ux + ry) / s;
    qz = (zx + rz) / s;
  } else if (uy > zz) {
    const s = 2.0 * Math.sqrt(1.0 + uy - rx - zz);
    qw = (zx - rz) / s;
    qx = (ux + ry) / s;
    qy = 0.25 * s;
    qz = (zy + uz) / s;
  } else {
    const s = 2.0 * Math.sqrt(1.0 + zz - rx - uy);
    qw = (ry - ux) / s;
    qx = (zx + rz) / s;
    qy = (zy + uz) / s;
    qz = 0.25 * s;
  }
  return { x: qx, y: qy, z: qz, w: qw };
}

@Component
export struct Vehicle3DOrbitStage {
  @Prop vehicle: VehicleState = new VehicleState();
  @Prop charger: ChargerState = new ChargerState();
  @Prop @Watch('onThemeChanged') isDark: boolean = true;
  @Prop @Watch('onDemoChanged') demoMode: boolean = false;
  @Prop @Watch('onWideLayoutChanged') isWideLayout: boolean = false;
  @Prop @Watch('onSunshadeChanged') sunshadePosPct: number = 0;
  @Prop stageHeight: number = 260;
  @Prop @Watch('onSentryChanged') sentryActive: boolean = false;
  @Prop @Watch('onSentryChanged') pendingActionKey: string = '';
  @Prop @Watch('onTabActiveChanged') isTabActive: boolean = true;
  @Prop @Watch('onModelUriChanged') modelUri: string = '';
  @Prop cameraConfig: ModelCameraConfig = new ModelCameraConfig();
  @Prop partMappings: Record<string, string> = {};

  onToggleTopDown: (wantTopDown: boolean) => void = (_v: boolean) => {};
  onTapClimate: () => void = () => {};
  onTapCharge: () => void = () => {};
  onTapStatus: () => void = () => {};

  @State private sceneReady: boolean = false;
  @State private loadFailed: boolean = false;
  @State private loadErrDetail: string = '';
  @State private isTopDown: boolean = false;
  @State private hotspotsVisible: boolean = false;
  @State private sweepPhase: number = 0;
  private ringPhase: number = 0;

  private scene3d: Scene | undefined = undefined;
  private cameraNode: Camera | undefined = undefined;
  private envNode: Environment | undefined = undefined;
  private keyLight: DirectionalLight | undefined = undefined;
  private fillLight: DirectionalLight | undefined = undefined;
  private rimLight: DirectionalLight | undefined = undefined;
  private iblDayImg: SceneImage | undefined = undefined;
  private iblNightImg: SceneImage | undefined = undefined;
  private plateDemoFront: Node | null = null;
  private plateDemoRear: Node | null = null;
  private plateDemoFrontMirror: Node | null = null;
  private plateDemoRearMirror: Node | null = null;
  private studioDarkNode: Node | null = null;
  private studioLightNode: Node | null = null;
  private floorDarkNode: Node | null = null;
  private floorLightNode: Node | null = null;
  private mirrorNode: Node | null = null;
  private contactShadowNode: Node | null = null;
  private sentryRingNode: Node | null = null;
  private sunshadeNode: Node | null = null;
  private sunshadeBarNode: Node | null = null;

  private yawDeg: number = HERO_YAW_DEG;
  private pitchDeg: number = HERO_PITCH_DEG;
  private distM: number = HERO_DIST_M;
  private dragStartYaw: number = HERO_YAW_DEG;
  private dragStartPitch: number = HERO_PITCH_DEG;
  private pinchStartDist: number = HERO_DIST_M;
  private lastDragHapticAt: number = 0;
  private lastHapticYawBucket: number = 0;

  // Monotonic token guarantees zero orphaned timers or infinite vibration loops!
  private animGen: number = 0;
  private sceneLoadGen: number = 0;
  private pulseTimerId: number = -1;
  private initRenderTimers: Array<number> = [];
  private disposed: boolean = false;

  private pal(): ThemePalette {
    return getPalette(this.isDark);
  }

  private lastLoadedUri: string = '';

  aboutToAppear(): void {
    this.disposed = false;
    this.yawDeg = this.cameraConfig.heroYawDeg > 0 ? this.cameraConfig.heroYawDeg : HERO_YAW_DEG;
    this.pitchDeg = this.cameraConfig.heroPitchDeg > 0 ? this.cameraConfig.heroPitchDeg : HERO_PITCH_DEG;
    this.distM = this.cameraConfig.heroDistM > 0 ? this.cameraConfig.heroDistM : HERO_DIST_M;
    this.dragStartYaw = this.yawDeg;
    this.dragStartPitch = this.pitchDeg;
    this.pinchStartDist = this.distM;
    this.syncPulseLoop();
    this.initScene();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.animGen++;
    this.clearInitRenderTimers();
    if (this.pulseTimerId >= 0) {
      clearInterval(this.pulseTimerId);
      this.pulseTimerId = -1;
    }
    if (this.scene3d !== undefined) {
      try {
        this.scene3d.destroy();
      } catch (_e) {
      }
      this.scene3d = undefined;
    }
  }

  private clearInitRenderTimers(): void {
    for (let i = 0; i < this.initRenderTimers.length; i++) {
      clearTimeout(this.initRenderTimers[i]);
    }
    this.initRenderTimers = [];
  }

  private requestRenderFrame(): void {
    if (this.disposed || this.scene3d === undefined || !this.isTabActive) {
      return;
    }
    try {
      this.scene3d.renderFrame({ alwaysRender: false });
    } catch (_e) {
    }
  }

  private scheduleWarmupRenderFrames(): void {
    this.clearInitRenderTimers();
    this.requestRenderFrame();
    const delays = [80, 220];
    for (let i = 0; i < delays.length; i++) {
      const id = setTimeout(() => {
        if (!this.disposed && this.isTabActive) {
          this.requestRenderFrame();
        }
      }, delays[i]);
      this.initRenderTimers.push(id);
    }
  }

  private syncPulseLoop(): void {
    const needPulse = !this.disposed &&
      this.isTabActive &&
      (this.isOtherVehiclePending() || this.isSentryPending() || this.sentryActive || this.vehicle.sentryActive);
    if (!needPulse) {
      if (this.pulseTimerId >= 0) {
        clearInterval(this.pulseTimerId);
        this.pulseTimerId = -1;
      }
      return;
    }
    if (this.pulseTimerId >= 0) {
      return;
    }
    this.pulseTimerId = setInterval(() => {
      const stillPendingVeh = this.isOtherVehiclePending();
      const stillSentry = this.isSentryPending() || this.sentryActive || this.vehicle.sentryActive;
      if (this.disposed || !this.isTabActive || (!stillPendingVeh && !stillSentry)) {
        clearInterval(this.pulseTimerId);
        this.pulseTimerId = -1;
        return;
      }
      if (stillPendingVeh) {
        this.sweepPhase = (this.sweepPhase + 0.08) % 1.0;
      }
      if (this.sentryRingNode !== null) {
        if (this.sentryRingNode.visible !== stillSentry) {
          this.sentryRingNode.visible = stillSentry;
        }
        if (stillSentry) {
          this.ringPhase = (this.ringPhase + 0.08) % 1.0;
          const s = 0.96 + 0.06 * Math.sin(this.ringPhase * Math.PI * 2.0);
          this.sentryRingNode.scale = { x: s, y: 1.0, z: s };
          this.requestRenderFrame();
        }
      }
    }, 80);
  }

  private findNodeByNameRecursive(root: Node | null, name: string): Node | null {
    if (root === null) {
      return null;
    }
    if (root.name === name) {
      return root;
    }
    const count = root.children.count();
    for (let i = 0; i < count; i++) {
      const child = root.children.get(i);
      const hit = this.findNodeByNameRecursive(child, name);
      if (hit !== null) {
        return hit;
      }
    }
    return null;
  }

  private resolveSceneNode(scene: Scene, name: string): Node | null {
    const direct = scene.getNodeByPath(name);
    if (direct !== null) {
      return direct;
    }
    const viaRoot = this.findNodeByNameRecursive(scene.root, name);
    return viaRoot;
  }

  private onModelUriChanged(): void {
    if (this.modelUri === this.lastLoadedUri) {
      return;
    }
    this.sceneLoadGen++;
    this.sceneReady = false;
    if (this.scene3d !== undefined) {
      try {
        this.scene3d.destroy();
      } catch (_e) {
      }
      this.scene3d = undefined;
    }
    this.initScene();
  }

  private partName(key: string, fallback: string): string {
    const mapped = this.partMappings[key];
    return mapped !== undefined && mapped.length > 0 ? mapped : fallback;
  }

  private async initScene(): Promise<void> {
    let stepTag = 'load';
    this.sceneLoadGen++;
    const gen = this.sceneLoadGen;
    const targetUri = this.modelUri;
    const isStale = (): boolean => this.disposed || gen !== this.sceneLoadGen || targetUri !== this.modelUri;
    let sc: Scene | undefined = undefined;
    try {
      sc = targetUri.length > 0
        ? await Scene.load(targetUri)
        : await Scene.load($rawfile('models/generic_ev.glb'));
      if (isStale()) {
        sc.destroy();
        return;
      }
      const factory = sc.getResourceFactory();

      stepTag = 'cam';
      let cam: Camera;
      try {
        cam = await factory.createCamera(
          { name: 'DomikiaOrbitCamera' },
          { msaa: true, renderingPipeline: RenderingPipelineType.FORWARD }
        );
      } catch (_camErr) {
        cam = await factory.createCamera({ name: 'DomikiaOrbitCamera' });
      }
      if (isStale()) {
        sc.destroy();
        return;
      }
      cam.enabled = true;
      cam.fov = (28.0 * Math.PI) / 180.0;
      cam.nearPlane = 0.1;
      cam.farPlane = 60.0;
      cam.clearColor = this.isDark
        ? { r: 0.0045, g: 0.0055, b: 0.0075, a: 1.0 }
        : { r: 1.50, g: 1.38, b: 1.18, a: 1.0 };
      try {
        cam.postProcess = {
          toneMapping: {
            type: ToneMappingType.ACES,
            exposure: 1.02
          },
          bloom: {
            thresholdHard: 1.45,
            thresholdSoft: 2.0,
            scaleFactor: 0.30,
            scatter: 0.60
          }
        };
      } catch (_pp) {
      }

      stepTag = 'ibl';
      let iblDay: SceneImage | undefined = undefined;
      let iblNight: SceneImage | undefined = undefined;
      let env: Environment | undefined = undefined;
      try {
        iblDay = await factory.createImage({ name: 'DomikiaIblDay', uri: $rawfile('models/ibl_day.ktx') });
        if (isStale()) {
          sc.destroy();
          return;
        }
        iblNight = await factory.createImage({ name: 'DomikiaIblNight', uri: $rawfile('models/ibl_night.ktx') });
        if (isStale()) {
          sc.destroy();
          return;
        }
        env = await factory.createEnvironment({ name: 'DomikiaEnv' });
        if (isStale()) {
          sc.destroy();
          return;
        }
        env.backgroundType = EnvironmentBackgroundType.BACKGROUND_NONE;
        sc.environment = env;
      } catch (_envErr) {
        if (isStale()) {
          sc.destroy();
          return;
        }
      }

      stepTag = 'lights';
      const kLight = (await factory.createLight({ name: 'StudioKeyLight' }, LightType.DIRECTIONAL)) as DirectionalLight;
      if (isStale()) {
        sc.destroy();
        return;
      }
      kLight.enabled = true;
      kLight.shadowEnabled = false;
      const targetY = this.cameraConfig.targetYM > 0 ? this.cameraConfig.targetYM : TARGET_Y_M;
      kLight.position = { x: -4.2, y: 6.5, z: 4.5 };
      kLight.rotation = lookAtQuaternion(-4.2, 6.5, 4.5, 0, targetY, 0);

      const fLight = (await factory.createLight({ name: 'StudioFillLight' }, LightType.DIRECTIONAL)) as DirectionalLight;
      if (isStale()) {
        sc.destroy();
        return;
      }
      fLight.enabled = true;
      fLight.shadowEnabled = false;
      fLight.position = { x: 4.5, y: 4.0, z: -4.5 };
      fLight.rotation = lookAtQuaternion(4.5, 4.0, -4.5, 0, targetY, 0);

      const rLight = (await factory.createLight({ name: 'StudioRimLight' }, LightType.DIRECTIONAL)) as DirectionalLight;
      if (isStale()) {
        sc.destroy();
        return;
      }
      rLight.enabled = true;
      rLight.shadowEnabled = false;
      rLight.position = { x: 0.4, y: 4.2, z: 6.0 };
      rLight.rotation = lookAtQuaternion(0.4, 4.2, 6.0, 0, targetY, 0);

      this.lastLoadedUri = targetUri;
      this.scene3d = sc;
      this.cameraNode = cam;
      this.iblDayImg = iblDay;
      this.iblNightImg = iblNight;
      this.envNode = env;
      this.keyLight = kLight;
      this.fillLight = fLight;
      this.rimLight = rLight;

      stepTag = 'plates';
      this.plateDemoFront = this.resolveSceneNode(sc, 'PlateDemoFront');
      this.plateDemoRear = this.resolveSceneNode(sc, 'PlateDemoRear');
      this.plateDemoFrontMirror = this.resolveSceneNode(sc, 'PlateDemoFront_Mirror');
      this.plateDemoRearMirror = this.resolveSceneNode(sc, 'PlateDemoRear_Mirror');
      this.studioDarkNode = this.resolveSceneNode(sc, this.partName('studio_dark', 'DomikiaStudioDark'));
      this.studioLightNode = this.resolveSceneNode(sc, this.partName('studio_light', 'DomikiaStudioLight'));
      this.floorDarkNode = this.resolveSceneNode(sc, this.partName('floor_dark', 'DomikiaFloorDark'));
      this.floorLightNode = this.resolveSceneNode(sc, this.partName('floor_light', 'DomikiaFloorLight'));
      this.mirrorNode = this.resolveSceneNode(sc, this.partName('mirror_reflection', 'DomikiaMirrorReflection'));
      this.contactShadowNode = this.resolveSceneNode(sc, this.partName('contact_shadow', 'DomikiaContactShadow'));
      this.sentryRingNode = this.resolveSceneNode(sc, this.partName('sentry_ring', 'DomikiaSentryRing'));
      this.sunshadeNode = this.resolveSceneNode(sc, this.partName('sunshade', 'DomikiaSunshade'));
      this.sunshadeBarNode = this.resolveSceneNode(sc, this.partName('sunshade_bar', 'DomikiaSunshadeBar'));

      this.applyThemeLighting();
      this.applyPlateVisibility();
      this.applySunshadePosition();
      this.onSentryChanged();
      this.applyCameraPose();
      try {
        sc.renderFrame({ alwaysRender: false });
      } catch (_e) {
      }
      this.sceneReady = true;
      this.syncPulseLoop();
      this.scheduleWarmupRenderFrames();
    } catch (e) {
      if (sc !== undefined && this.scene3d !== sc) {
        try {
          sc.destroy();
        } catch (_d) {
        }
      }
      if (isStale()) {
        return;
      }
      this.loadFailed = true;
      this.loadErrDetail = `${stepTag}: ${(e as Error).message ?? JSON.stringify(e)}`;
    }
  }

  private onThemeChanged(): void {
    this.applyThemeLighting();
  }

  private onDemoChanged(): void {
    this.applyPlateVisibility();
  }

  private onSunshadeChanged(): void {
    this.applySunshadePosition();
  }

  private onTabActiveChanged(): void {
    this.syncPulseLoop();
    if (this.isTabActive && this.sceneReady) {
      this.scheduleWarmupRenderFrames();
    }
  }

  private onWideLayoutChanged(): void {
    if (this.sceneReady && !this.isTopDown) {
      const heroYaw = this.cameraConfig.heroYawDeg > 0 ? this.cameraConfig.heroYawDeg : HERO_YAW_DEG;
      const heroPitch = this.cameraConfig.heroPitchDeg > 0 ? this.cameraConfig.heroPitchDeg : HERO_PITCH_DEG;
      const heroDist = this.cameraConfig.heroDistM > 0 ? this.cameraConfig.heroDistM : HERO_DIST_M;
      this.flyCameraTo(this.isWideLayout ? heroYaw + 8.0 : heroYaw, heroPitch, heroDist, 520);
    }
  }

  private applySunshadePosition(): void {
    const pct = Math.max(0, Math.min(100, this.sunshadePosPct));
    const t = pct / 100.0;
    if (this.sunshadeNode !== null) {
      this.sunshadeNode.scale = { x: Math.max(0.04, 1.0 - t * 0.96), y: 1.0, z: 1.0 };
    }
    if (this.sunshadeBarNode !== null) {
      const x = -0.36 + 1.62 * t;
      const y = 1.561 - 0.11 * Math.pow((x - 0.45) / 0.95, 2);
      this.sunshadeBarNode.position = { x: x, y: y, z: 0.0 };
    }
    this.requestRenderFrame();
  }

  private onSentryChanged(): void {
    if (this.sentryRingNode !== null) {
      this.sentryRingNode.visible = this.isSentryPending() || this.sentryActive || this.vehicle.sentryActive;
    }
    this.syncPulseLoop();
    this.requestRenderFrame();
  }

  private applyShowroomVisibility(): void {
    if (this.studioDarkNode !== null) this.studioDarkNode.visible = this.isDark && !this.isTopDown;
    if (this.studioLightNode !== null) this.studioLightNode.visible = false;
    if (this.floorDarkNode !== null) this.floorDarkNode.visible = this.isDark && !this.isTopDown;
    if (this.floorLightNode !== null) this.floorLightNode.visible = false;
    if (this.mirrorNode !== null) this.mirrorNode.visible = this.isDark && !this.isTopDown;
    if (this.contactShadowNode !== null) this.contactShadowNode.visible = true;
    this.requestRenderFrame();
  }

  private applyThemeLighting(): void {
    if (this.keyLight === undefined || this.fillLight === undefined) {
      return;
    }
    this.applyShowroomVisibility();
    if (this.isDark) {
      if (this.envNode !== undefined) {
        this.envNode.radianceImage = this.iblNightImg ?? null;
        this.envNode.environmentImage = null;
        this.envNode.indirectDiffuseFactor = { x: 0.44, y: 0.50, z: 0.54, w: 1.0 };
        this.envNode.indirectSpecularFactor = { x: 2.40, y: 2.50, z: 2.60, w: 1.0 };
        this.envNode.irradianceCoefficients = [
          { x: 0.055, y: 0.068, z: 0.078 },
          { x: 0.0, y: 0.038, z: 0.048 },
          { x: 0.018, y: 0.024, z: 0.030 },
          { x: -0.014, y: -0.011, z: -0.009 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.010, y: 0.015, z: 0.018 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.0, y: 0.0, z: 0.0 }
        ];
      }
      this.keyLight.color = { r: 0.96, g: 0.98, b: 1.0, a: 1.0 };
      this.keyLight.intensity = 1.82;
      this.fillLight.color = { r: 0.64, g: 0.84, b: 0.92, a: 1.0 };
      this.fillLight.intensity = 0.52;
      if (this.rimLight !== undefined) {
        this.rimLight.color = { r: 0.80, g: 0.95, b: 0.98, a: 1.0 };
        this.rimLight.intensity = 1.18;
      }
      if (this.cameraNode !== undefined) {
        this.cameraNode.clearColor = { r: 0.0045, g: 0.0055, b: 0.0075, a: 1.0 };
        try {
          this.cameraNode.postProcess = {
            toneMapping: { type: ToneMappingType.ACES, exposure: 0.98 },
            bloom: { thresholdHard: 1.35, thresholdSoft: 1.9, scaleFactor: 0.24, scatter: 0.55 }
          };
        } catch (_pp) {
        }
      }
    } else {
      if (this.envNode !== undefined) {
        this.envNode.radianceImage = this.iblDayImg ?? null;
        this.envNode.environmentImage = null;
        this.envNode.indirectDiffuseFactor = { x: 0.44, y: 0.45, z: 0.46, w: 1.0 };
        this.envNode.indirectSpecularFactor = { x: 2.05, y: 2.08, z: 2.10, w: 1.0 };
        this.envNode.irradianceCoefficients = [
          { x: 0.11, y: 0.115, z: 0.12 },
          { x: 0.0, y: 0.065, z: 0.068 },
          { x: 0.020, y: 0.024, z: 0.026 },
          { x: -0.016, y: -0.014, z: -0.012 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.010, y: 0.014, z: 0.014 },
          { x: 0.0, y: 0.0, z: 0.0 },
          { x: 0.0, y: 0.0, z: 0.0 }
        ];
      }
      this.keyLight.color = { r: 1.0, g: 0.99, b: 0.97, a: 1.0 };
      this.keyLight.intensity = 1.75;
      this.fillLight.color = { r: 0.88, g: 0.94, b: 0.98, a: 1.0 };
      this.fillLight.intensity = 0.45;
      if (this.rimLight !== undefined) {
        this.rimLight.color = { r: 0.95, g: 0.98, b: 1.0, a: 1.0 };
        this.rimLight.intensity = 0.80;
      }
      if (this.cameraNode !== undefined) {
        this.cameraNode.clearColor = { r: 1.50, g: 1.38, b: 1.18, a: 1.0 };
        try {
          this.cameraNode.postProcess = {
            toneMapping: { type: ToneMappingType.ACES, exposure: 0.92 },
            bloom: { thresholdHard: 1.45, thresholdSoft: 2.0, scaleFactor: 0.24, scatter: 0.55 }
          };
        } catch (_pp) {
        }
      }
    }
    this.requestRenderFrame();
  }

  private applyPlateVisibility(): void {
    const showDemo = this.demoMode;
    if (this.plateDemoFront !== null) this.plateDemoFront.visible = showDemo;
    if (this.plateDemoRear !== null) this.plateDemoRear.visible = showDemo;
    if (this.plateDemoFrontMirror !== null) this.plateDemoFrontMirror.visible = showDemo;
    if (this.plateDemoRearMirror !== null) this.plateDemoRearMirror.visible = showDemo;
    this.requestRenderFrame();
  }

  private applyCameraPose(): void {
    if (this.cameraNode === undefined) {
      return;
    }
    const yRad = (this.yawDeg * Math.PI) / 180.0;
    const pRad = (this.pitchDeg * Math.PI) / 180.0;
    const sp = Math.sin(pRad);
    const cp = Math.cos(pRad);
    const pitchT = Math.max(0, (sp - 0.24) / 0.76);
    const effectiveDist = this.isTopDown ? this.distM : (this.distM + 3.65 * Math.pow(pitchT, 0.75));
    const tx = 0.62 * Math.cos(yRad) * cp;
    const ex = tx + effectiveDist * cp * Math.cos(yRad);
    const targetY = this.cameraConfig.targetYM > 0 ? this.cameraConfig.targetYM : TARGET_Y_M;
    const ey = targetY + effectiveDist * sp;
    const ez = effectiveDist * cp * Math.sin(yRad);

    this.cameraNode.position = { x: ex, y: ey, z: ez };
    this.cameraNode.rotation = lookAtQuaternion(ex, ey, ez, tx, targetY, 0);
    this.requestRenderFrame();
  }

  private flyCameraTo(targetYaw: number, targetPitch: number, targetDist: number, durationMs: number, onDone?: () => void): void {
    const gen = ++this.animGen;
    const startYaw = this.yawDeg;
    const startPitch = this.pitchDeg;
    const startDist = this.distM;
    const dYaw = shortestYawDelta(startYaw, targetYaw);
    const dPitch = targetPitch - startPitch;
    const dDist = targetDist - startDist;
    const startAt = Date.now();

    const step = () => {
      if (this.disposed || this.animGen !== gen) {
        return;
      }
      const u = Math.min(1, (Date.now() - startAt) / Math.max(120, durationMs));
      const e = smoothstep(u);
      this.yawDeg = normalizeYaw(startYaw + dYaw * e);
      this.pitchDeg = startPitch + dPitch * e;
      this.distM = startDist + dDist * e;
      this.applyCameraPose();
      if (u < 1) {
        setTimeout(step, 16);
      } else if (onDone !== undefined) {
        onDone();
      }
    };
    setTimeout(step, 16);
  }

  private startOrbitInertia(vx: number, vy: number): void {
    const gen = ++this.animGen;
    let velYaw = Math.max(-240, Math.min(240, vx * 0.16));
    let velPitch = Math.max(-140, Math.min(140, vy * 0.11));
    if (Math.abs(velYaw) < 12 && Math.abs(velPitch) < 12) {
      return;
    }
    const tick = () => {
      if (this.disposed || this.animGen !== gen) {
        return;
      }
      velYaw *= 0.90;
      velPitch *= 0.88;
      this.yawDeg = normalizeYaw(this.yawDeg + velYaw * 0.016);
      this.pitchDeg = Math.max(6.0, Math.min(86.0, this.pitchDeg + velPitch * 0.016));
      this.applyCameraPose();
      if (Math.abs(velYaw) > 4 || Math.abs(velPitch) > 4) {
        setTimeout(tick, 16);
      }
    };
    setTimeout(tick, 16);
  }

  private toggleTopDown(): void {
    if (this.isTopDown) {
      this.isTopDown = false;
      this.applyShowroomVisibility();
      animateTo({ curve: interactiveSpring() }, () => {
        this.hotspotsVisible = false;
      });
      this.onToggleTopDown(false);
      const heroYaw = this.cameraConfig.heroYawDeg > 0 ? this.cameraConfig.heroYawDeg : HERO_YAW_DEG;
      const heroPitch = this.cameraConfig.heroPitchDeg > 0 ? this.cameraConfig.heroPitchDeg : HERO_PITCH_DEG;
      const heroDist = this.cameraConfig.heroDistM > 0 ? this.cameraConfig.heroDistM : HERO_DIST_M;
      this.flyCameraTo(heroYaw, heroPitch, heroDist, 420, () => {
        DomikiaStore.getInstance().triggerHaptic(10);
      });
      return;
    }
    this.isTopDown = true;
    this.applyShowroomVisibility();
    this.hotspotsVisible = false;
    this.onToggleTopDown(true);
    const topYaw = this.cameraConfig.topYawDeg;
    const topPitch = this.cameraConfig.topPitchDeg > 0 ? this.cameraConfig.topPitchDeg : TOP_PITCH_DEG;
    const topDist = this.cameraConfig.topDistM > 0 ? this.cameraConfig.topDistM : TOP_DIST_M;
    this.flyCameraTo(topYaw, topPitch, topDist, 460, () => {
      DomikiaStore.getInstance().triggerHaptic(14);
      animateTo({ curve: hotspotSpring() }, () => {
        this.hotspotsVisible = true;
      });
    });
  }

  private isSentryPending(): boolean {
    return this.pendingActionKey === 'vehicle.primary:sentry_on' || this.pendingActionKey === 'vehicle.primary:sentry_off';
  }

  private isOtherVehiclePending(): boolean {
    return this.pendingActionKey.startsWith('vehicle.primary:') && !this.isSentryPending();
  }

  private tireAlertColor(bar: number, tempC: number): string {
    if (bar > 0 && bar < 2.2) return this.pal().coral;
    if (tempC >= 42) return this.pal().amber;
    return this.pal().teal;
  }

  @Builder
  private buildTireHotspot(label: string, bar: number, tempC: number, isLeft: boolean, topRatio: number) {
    Row({ space: 4 }) {
      if (!isLeft) {
        Row({ space: 0 }) {
          Circle().width(4).height(4).fill(this.tireAlertColor(bar, tempC))
          Row()
            .width(50)
            .height(1.2)
            .backgroundColor(this.tireAlertColor(bar, tempC))
            .opacity(0.68)
        }
        .alignItems(VerticalAlign.Center)
      }

      Column({ space: 1 }) {
        Row({ space: 4 }) {
          Circle().width(5).height(5).fill(this.tireAlertColor(bar, tempC))
          Text(bar > 0 ? `${bar.toFixed(1)} bar` : '-- bar')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.pal().inkPrimary)
        }
        Text(tempC > -40 ? `${label} · ${Math.round(tempC)}°C` : label)
          .fontSize(10)
          .fontColor(this.pal().inkSecondary)
      }
      .alignItems(isLeft ? HorizontalAlign.End : HorizontalAlign.Start)
      .padding({ left: 9, right: 9, top: 5, bottom: 5 })
      .borderRadius(12)
      .backgroundColor(this.isDark ? '#CC161B22' : '#E8FFFFFF')
      .border({ width: 0.5, color: this.pal().dockRimColor })

      if (isLeft) {
        Row({ space: 0 }) {
          Row()
            .width(50)
            .height(1.2)
            .backgroundColor(this.tireAlertColor(bar, tempC))
            .opacity(0.68)
          Circle().width(4).height(4).fill(this.tireAlertColor(bar, tempC))
        }
        .alignItems(VerticalAlign.Center)
      }
    }
    .position({ left: isLeft ? '3%' : undefined, right: isLeft ? undefined : '3%', top: Math.round(this.stageHeight * topRatio) })
    .scale({ x: this.hotspotsVisible ? 1 : 0.82, y: this.hotspotsVisible ? 1 : 0.82 })
    .opacity(this.hotspotsVisible ? 1 : 0)
    .animation({ curve: hotspotSpring() })
    .onClick(() => {
      DomikiaStore.getInstance().triggerHaptic(10);
      this.onTapStatus();
    })
  }

  @Builder
  private buildTopDownHotspots() {
    Stack() {
      this.buildTireHotspot('左前', this.vehicle.tires.fl, this.vehicle.tireTempsC.fl, true, 0.19)
      this.buildTireHotspot('右前', this.vehicle.tires.fr, this.vehicle.tireTempsC.fr, false, 0.19)
      this.buildTireHotspot('左后', this.vehicle.tires.rl, this.vehicle.tireTempsC.rl, true, 0.64)
      this.buildTireHotspot('右后', this.vehicle.tires.rr, this.vehicle.tireTempsC.rr, false, 0.64)

      if (this.vehicle.fridgeActive || this.vehicle.hasFridgeTemp) {
        Text(
          this.vehicle.fridgeActive
            ? `冷暖箱 ${this.vehicle.fridgeMode === 'warm' ? '制热' : '制冷'}${this.vehicle.hasFridgeTemp ? ` ${Math.round(this.vehicle.fridgeTempC)}°C` : ''}`
            : '冷暖箱 关闭'
        )
          .fontSize(9.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.vehicle.fridgeActive ? this.pal().teal : this.pal().inkSecondary)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(11)
          .backgroundColor(this.isDark ? '#CC161B22' : '#E8FFFFFF')
          .border({ width: 0.5, color: this.pal().dockRimColor })
          .position({ left: '3%', top: Math.round(this.stageHeight * 0.43) })
          .opacity(this.hotspotsVisible ? 1 : 0)
          .animation({ curve: hotspotSpring(), delay: 80 })
          .onClick(() => {
            this.onTapStatus();
          })
      }

      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.thermometer'))
          .fontSize(11)
          .fontColor([this.vehicle.acActive ? this.pal().accent : this.pal().inkSecondary])
        Text(
          this.vehicle.acActive
            ? `空调 ${this.vehicle.targetTempC.toFixed(1)}°C`
            : (this.vehicle.hasCabinTemp ? `座舱 ${this.vehicle.cabinTempC.toFixed(1)}°C` : '控温')
        )
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().inkPrimary)
      }
      .padding({ left: 9, right: 9, top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(this.isDark ? '#CC161B22' : '#E8FFFFFF')
      .border({ width: 0.5, color: this.vehicle.acActive ? this.pal().accent : this.pal().dockRimColor })
      .position({ right: '3%', top: Math.round(this.stageHeight * 0.43) })
      .opacity(this.hotspotsVisible ? 1 : 0)
      .animation({ curve: hotspotSpring(), delay: 50 })
      .onClick(() => {
        DomikiaStore.getInstance().triggerHaptic(12);
        this.onTapClimate();
      })

      Row({ space: 5 }) {
        Circle()
          .width(7)
          .height(7)
          .fill(this.vehicle.charging || this.charger.charging ? this.pal().teal : (this.charger.plugged ? this.pal().amber : this.pal().inkMuted))
        Text(
          this.vehicle.charging && this.vehicle.chargePowerKw > 0.05
            ? `充电 ${this.vehicle.chargePowerKw.toFixed(1)} kW`
            : (this.charger.plugged ? `已插枪 · 上限${this.vehicle.limitSocPct}%` : `充电口${this.vehicle.chargePortOpen ? '开' : '关'}`)
        )
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.pal().inkPrimary)
      }
      .padding({ left: 8, right: 9, top: 5, bottom: 5 })
      .borderRadius(12)
      .backgroundColor(this.isDark ? '#CC161B22' : '#E8FFFFFF')
      .border({ width: 0.5, color: (this.vehicle.charging || this.charger.charging) ? this.pal().teal : this.pal().dockRimColor })
      .position({ left: '3%', bottom: '4%' })
      .opacity(this.hotspotsVisible ? 1 : 0)
      .animation({ curve: hotspotSpring(), delay: 100 })
      .onClick(() => {
        DomikiaStore.getInstance().triggerHaptic(12);
        this.onTapCharge();
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .hitTestBehavior(HitTestMode.Transparent)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 3D Showroom stage rendered with opaque clearColor + top/bottom seamless edge feathers
      if (this.sceneReady && this.scene3d !== undefined) {
        Component3D({ scene: this.scene3d, modelType: ModelType.TEXTURE })
          .width('100%')
          .height(this.stageHeight)
          .onAppear(() => {
            this.scheduleWarmupRenderFrames();
          })
          .onAreaChange(() => {
            this.requestRenderFrame();
          })

        Row()
          .width('100%')
          .height(58)
          .linearGradient({
            angle: 180,
            colors: [
              [this.pal().bg, 0.0],
              [this.isDark ? '#A00C0E11' : '#A0EFECE6', 0.42],
              [this.isDark ? '#000C0E11' : '#00EFECE6', 1.0]
            ]
          })
          .position({ top: 0 })
          .hitTestBehavior(HitTestMode.Transparent)

        Row()
          .width('100%')
          .height(68)
          .linearGradient({
            angle: 180,
            colors: [
              [this.isDark ? '#000C0E11' : '#00EFECE6', 0.0],
              [this.isDark ? '#B80C0E11' : '#B8EFECE6', 0.55],
              [this.pal().bg, 1.0]
            ]
          })
          .position({ bottom: 0 })
          .hitTestBehavior(HitTestMode.Transparent)

        Row()
          .width(48)
          .height(this.stageHeight)
          .linearGradient({
            angle: 90,
            colors: [
              [this.pal().bg, 0.0],
              [this.isDark ? '#A00C0E11' : '#A0EFECE6', 0.42],
              [this.isDark ? '#000C0E11' : '#00EFECE6', 1.0]
            ]
          })
          .position({ left: 0, top: 0 })
          .hitTestBehavior(HitTestMode.Transparent)

        Row()
          .width(48)
          .height(this.stageHeight)
          .linearGradient({
            angle: 270,
            colors: [
              [this.pal().bg, 0.0],
              [this.isDark ? '#A00C0E11' : '#A0EFECE6', 0.42],
              [this.isDark ? '#000C0E11' : '#00EFECE6', 1.0]
            ]
          })
          .position({ right: 0, top: 0 })
          .hitTestBehavior(HitTestMode.Transparent)
      } else if (this.loadFailed) {
        Text(`3D 车模加载失败: ${this.loadErrDetail}`)
          .fontSize(11)
          .fontColor(this.pal().inkMuted)
          .padding({ left: 16, right: 16 })
      }

      // 3D ground-plane sentry radar ring is rendered directly inside the GLB (DomikiaSentryRing) with chassis depth occlusion.

      // Subtle emerald radial pulse for non-sentry wakeup commands
      if (this.isOtherVehiclePending()) {
        Row()
          .width('100%')
          .height(this.stageHeight)
          .radialGradient({
            center: [`${Math.round(20 + this.sweepPhase * 60)}%`, '50%'],
            radius: Math.round(this.stageHeight * 0.44),
            colors: [['#2A2DD4BF', 0.0], ['#002DD4BF', 1.0]]
          })
          .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.sentryActive || this.vehicle.sentryActive) {
        Row({ space: 4 }) {
          Circle().width(6).height(6).fill(this.pal().amber)
          Text('哨兵守护中')
            .fontSize(10.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.pal().amber)
        }
        .padding({ left: 8, right: 9, top: 4, bottom: 4 })
        .borderRadius(11)
        .backgroundColor(this.isDark ? '#CC161B22' : '#E8FFFFFF')
        .border({ width: 0.5, color: this.pal().amber })
        .position({ right: '4%', top: 6 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.isTopDown) {
        this.buildTopDownHotspots()
      }
    }
    .width('100%')
    .height(this.stageHeight)
    .gesture(
      GestureGroup(
        GestureMode.Exclusive,
        TapGesture({ count: 2 })
          .onAction(() => {
            this.toggleTopDown();
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.animGen++;
            this.pinchStartDist = this.distM;
          })
          .onActionUpdate((ev: GestureEvent) => {
            this.distM = Math.max(5.2, Math.min(11.5, this.pinchStartDist / Math.max(0.5, ev.scale)));
            this.applyCameraPose();
          }),
        PanGesture({ fingers: 1, distance: 14, direction: PanDirection.Horizontal })
          .onActionStart(() => {
            this.animGen++;
            this.dragStartYaw = this.yawDeg;
            this.dragStartPitch = this.pitchDeg;
            this.lastHapticYawBucket = Math.floor(this.yawDeg / 25);
          })
          .onActionUpdate((ev: GestureEvent) => {
            if (this.isTopDown) {
              return;
            }
            this.yawDeg = normalizeYaw(this.dragStartYaw + ev.offsetX * 0.42);
            this.applyCameraPose();
            const bucket = Math.floor(this.yawDeg / 25);
            const now = Date.now();
            if (bucket !== this.lastHapticYawBucket && now - this.lastDragHapticAt > 45) {
              this.lastHapticYawBucket = bucket;
              this.lastDragHapticAt = now;
              DomikiaStore.getInstance().triggerHaptic(6);
            }
          })
          .onActionEnd((ev: GestureEvent) => {
            if (this.isTopDown) {
              return;
            }
            this.startOrbitInertia(ev.velocityX, ev.velocityY);
          })
      )
    )
  }
}
