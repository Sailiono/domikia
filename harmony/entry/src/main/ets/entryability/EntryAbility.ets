import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { Callback } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, uiMaterial, window } from '@kit.ArkUI';
import { logBiometricCapabilities } from '../core/CryptoHuks';
import { DomikiaStore } from '../core/DomikiaStore';
import { HuaweiFeatures } from '../core/HuaweiFeatures';
import { asRecord, numVal } from '../core/Models';
import { getPalette } from '../ui/Theme';

const DOMAIN = 0x0001;

export default class EntryAbility extends UIAbility {
  private mainWin: window.Window | undefined = undefined;
  private tabJumpSeq: number = 0;
  private foregroundTick: number = 0;
  private lastFoldAngle: number = 180;
  private foldListenerRegistered: boolean = false;
  private metricsTimerId: number = -1;

  private readonly avoidListener: Callback<window.AvoidAreaOptions> = () => {
    this.scheduleWindowMetricsSync();
  };

  private readonly sizeListener: Callback<window.Size> = () => {
    this.scheduleWindowMetricsSync();
  };

  private readonly foldListener: Callback<display.FoldStatus> = () => {
    this.scheduleWindowMetricsSync();
  };

  private readonly displayModeListener: Callback<display.FoldDisplayMode> = () => {
    this.scheduleWindowMetricsSync();
  };

  private readonly foldAngleListener: Callback<Array<number>> = (angles: Array<number>) => {
    if (angles.length > 0) {
      const raw = angles[0];
      const quantized = raw >= 176 ? 180 : Math.round(raw * 2) / 2;
      if (Math.abs(quantized - this.lastFoldAngle) < 1.5) {
        return;
      }
      this.lastFoldAngle = quantized;
      AppStorage.setOrCreate('foldAngle', quantized);
    }
  };

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate('appForeground', true);
    DomikiaStore.getInstance().init(this.context);
    const hf = HuaweiFeatures.getInstance();
    hf.setThemeChangeListener(() => {
      this.syncWindowTheme();
    });
    hf.init(this.context);
    hf.syncSystemColorMode(this.context.config.colorMode);
    hf.reconcileIsolationIfNeeded(DomikiaStore.getInstance().isDemoMode() || !DomikiaStore.getInstance().isPaired());
    this.handleWantRouting(want);
    this.logMaterialCapability();
    logBiometricCapabilities();
    hilog.info(DOMAIN, 'Domikia', 'EntryAbility onCreate');
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleWantRouting(want);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    HuaweiFeatures.getInstance().syncSystemColorMode(newConfig.colorMode);
    this.syncWindowTheme();
  }

  onDestroy(): void {
    if (this.metricsTimerId >= 0) {
      clearTimeout(this.metricsTimerId);
      this.metricsTimerId = -1;
    }
    HuaweiFeatures.getInstance().stopMotionAwareness();
    HuaweiFeatures.getInstance().cleanupLiveViewTimers();
    DomikiaStore.getInstance().cleanupWidgetTimers();
    DomikiaStore.getInstance().closeStream();
    this.unregisterListeners();
  }

  onWindowStageDestroy(): void {
    this.unregisterListeners();
    this.mainWin = undefined;
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow().then((win) => {
      this.mainWin = win;
      win.setWindowLayoutFullScreen(true).then(() => {
        this.syncWindowMetrics();
      }).catch(() => {});
      this.syncWindowTheme();

      try {
        win.on('avoidAreaChange', this.avoidListener);
        win.on('windowSizeChange', this.sizeListener);
      } catch (_e) {
      }
      this.registerFoldListener();
      this.syncWindowMetrics();
    }).catch(() => {});

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'Domikia', 'loadContent failed: %{private}s', JSON.stringify(err));
        return;
      }
      this.syncWindowTheme();
      this.syncWindowMetrics();
    });
  }

  onForeground(): void {
    AppStorage.setOrCreate('appForeground', true);
    this.foregroundTick++;
    AppStorage.setOrCreate('foregroundTick', this.foregroundTick);
    HuaweiFeatures.getInstance().syncSystemColorMode(this.context.config.colorMode);
    this.syncWindowTheme();
    this.syncWindowMetrics();
    DomikiaStore.getInstance().retryPendingWidgetSanitize();
    HuaweiFeatures.getInstance().reconcileIsolationIfNeeded(DomikiaStore.getInstance().isDemoMode() || !DomikiaStore.getInstance().isPaired());
    DomikiaStore.getInstance().bootstrap().catch(() => {});
    HuaweiFeatures.getInstance().startMotionAwareness();
  }

  onBackground(): void {
    AppStorage.setOrCreate('appForeground', false);
    HuaweiFeatures.getInstance().stopMotionAwareness();
    DomikiaStore.getInstance().closeStream();
  }

  private logMaterialCapability(): void {
    try {
      const supported = uiMaterial.isImmersiveMaterialSupported();
      const level = uiMaterial.getGlobalMaterialLevel();
      const info = uiMaterial.getMaterialInfo();
      hilog.info(DOMAIN, 'Domikia',
        'uiMaterial supported=%{public}s level=%{public}d state=%{public}d type=%{public}d',
        `${supported}`, level, info.state, info.type);
    } catch (_e) {
    }
  }

  private syncWindowTheme(): void {
    if (this.mainWin === undefined) {
      return;
    }
    const isDark = HuaweiFeatures.getInstance().isDarkTheme();
    const pal = getPalette(isDark);
    const barContent = isDark ? '#F5F5F7' : '#1C1C1E';
    try {
      this.mainWin.setWindowBackgroundColor(pal.bg);
      this.mainWin.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: barContent,
        navigationBarContentColor: barContent
      }).catch(() => {});
    } catch (_e) {
    }
  }

  private registerFoldListener(): void {
    if (this.foldListenerRegistered) {
      return;
    }
    try {
      if (display.isFoldable()) {
        display.on('foldStatusChange', this.foldListener);
        display.on('foldDisplayModeChange', this.displayModeListener);
        try {
          display.on('foldAngleChange', this.foldAngleListener);
        } catch (_ae) {
        }
        this.foldListenerRegistered = true;
      } else {
        AppStorage.setOrCreate('foldStatusLabel', '直板屏');
        AppStorage.setOrCreate('foldAngle', 180);
        AppStorage.setOrCreate('foldCreaseWidthVp', 20);
      }
    } catch (_e) {
    }
  }

  private unregisterListeners(): void {
    if (this.mainWin !== undefined) {
      try {
        this.mainWin.off('avoidAreaChange', this.avoidListener);
        this.mainWin.off('windowSizeChange', this.sizeListener);
      } catch (_e) {
      }
    }
    if (this.foldListenerRegistered) {
      try {
        display.off('foldStatusChange', this.foldListener);
        display.off('foldDisplayModeChange', this.displayModeListener);
        display.off('foldAngleChange', this.foldAngleListener);
      } catch (_e) {
      }
      this.foldListenerRegistered = false;
    }
  }

  private scheduleWindowMetricsSync(): void {
    if (this.metricsTimerId >= 0) {
      clearTimeout(this.metricsTimerId);
    }
    this.metricsTimerId = setTimeout(() => {
      this.metricsTimerId = -1;
      this.syncWindowMetrics();
    }, 60);
  }

  private updateFoldLabel(status: display.FoldStatus, isWideFallback: boolean): void {
    let label = isWideFallback ? '展开屏' : '外屏';
    if (status === display.FoldStatus.FOLD_STATUS_EXPANDED ||
      status === display.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED ||
      status === display.FoldStatus.FOLD_STATUS_FOLDED_WITH_SECOND_EXPANDED) {
      label = '展开屏';
    } else if (status === display.FoldStatus.FOLD_STATUS_FOLDED) {
      label = '外屏';
    } else if (status === display.FoldStatus.FOLD_STATUS_HALF_FOLDED ||
      status === display.FoldStatus.FOLD_STATUS_HALF_FOLDED_WITH_SECOND_EXPANDED ||
      status === display.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_HALF_FOLDED) {
      label = '悬停';
    }
    AppStorage.setOrCreate('foldStatusLabel', label);
  }

  private syncWindowMetrics(): void {
    if (this.mainWin === undefined) {
      return;
    }
    let density = 3.0;
    try {
      const disp = display.getDefaultDisplaySync();
      if (disp.densityPixels > 0) {
        density = disp.densityPixels;
      }
    } catch (_e) {
    }

    let safeTopVp = 36;
    let safeBottomVp = 24;
    let widthVp = 680;

    try {
      const sysAvoid = this.mainWin.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navAvoid = this.mainWin.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      safeTopVp = Math.round(sysAvoid.topRect.height / density);
      const bottomPx = navAvoid.bottomRect.height > 0 ? navAvoid.bottomRect.height : sysAvoid.bottomRect.height;
      safeBottomVp = Math.round(bottomPx / density);
      const rect = this.mainWin.getWindowProperties().windowRect;
      if (rect.width > 0) {
        widthVp = Math.round(rect.width / density);
      }
    } catch (_e) {
    }

    let isWide = widthVp >= 600;
    let creaseWidthVp = 20;
    try {
      if (display.isFoldable()) {
        const dm = display.getFoldDisplayMode();
        if (dm === display.FoldDisplayMode.FOLD_DISPLAY_MODE_SUB) {
          isWide = false;
        } else if (dm === display.FoldDisplayMode.FOLD_DISPLAY_MODE_FULL && widthVp >= 600) {
          isWide = true;
        }
        try {
          const region = display.getCurrentFoldCreaseRegion();
          if (region !== undefined && region.creaseRects !== undefined && region.creaseRects.length > 0) {
            const cw = Math.round(region.creaseRects[0].width / density);
            if (cw >= 8 && cw <= 48) {
              creaseWidthVp = Math.max(16, Math.min(28, cw));
            }
          }
        } catch (_ce) {
        }
        this.updateFoldLabel(display.getFoldStatus(), isWide);
      } else {
        AppStorage.setOrCreate('foldStatusLabel', '直板屏');
      }
    } catch (_e) {
      AppStorage.setOrCreate('foldStatusLabel', isWide ? '展开屏' : '外屏');
    }

    if (AppStorage.get<number>('foldAngle') === undefined) {
      AppStorage.setOrCreate('foldAngle', isWide ? 180 : 0);
    }
    AppStorage.setOrCreate('foldCreaseWidthVp', creaseWidthVp);
    AppStorage.setOrCreate('safeTopVp', safeTopVp);
    AppStorage.setOrCreate('safeBottomVp', safeBottomVp);
    AppStorage.setOrCreate('windowWidthVp', widthVp);
    AppStorage.setOrCreate('isWideLayout', isWide);
    hilog.info(DOMAIN, 'Domikia', 'metrics top=%{public}d bottom=%{public}d width=%{public}d wide=%{public}s',
      safeTopVp, safeBottomVp, widthVp, `${isWide}`);
  }

  private handleWantRouting(want: Want): void {
    if (want.parameters === undefined) {
      return;
    }
    let targetTab = -1;
    const direct = want.parameters['targetTab'];
    if (typeof direct === 'number') {
      targetTab = direct;
    } else if (typeof want.parameters['params'] === 'string') {
      try {
        const rec = asRecord(JSON.parse(want.parameters['params'] as string) as Object);
        targetTab = numVal(rec, 'targetTab', -1);
      } catch (_e) {
      }
    }
    if (targetTab >= 0 && targetTab <= 3) {
      this.tabJumpSeq++;
      AppStorage.setOrCreate('pendingTargetTab', targetTab);
      AppStorage.setOrCreate('pendingTargetTabSeq', this.tabJumpSeq);
    }
  }
}
