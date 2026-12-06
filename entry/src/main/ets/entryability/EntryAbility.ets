import { AbilityConstant, common, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { UIContext, window } from '@kit.ArkUI';
import { PlaybackSessionService } from '../core/session/PlaybackSessionService';
import { SettingsRepository, ThemeMode } from '../data/SettingsRepository';
import { DirectThumbnailService } from '../features/folders/DirectThumbnailService';
import { MetadataService } from '../features/library/MetadataService';
import { PlaybackDiagnosticExport } from '../features/player/PlaybackDiagnosticExport';
import { WINDOW_PLAYBACK_STORAGE_KEY, WindowPlaybackAdmission } from '../features/player/WindowPlaybackAdmission';
import { ExternalOpenService } from '../features/share/ExternalOpenService';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';
import { PrivacyUiState } from '../features/privacy/PrivacyUiState';
import { PrivacyWindow } from '../features/privacy/PrivacyWindow';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  private windowStageValue: window.WindowStage | undefined = undefined;
  private contentLoaded: boolean = false;
  private settings: SettingsRepository = SettingsRepository.instance();
  private lastSystemColor: ConfigurationConstant.ColorMode | undefined = undefined;
  private themedWindow: window.Window | undefined = undefined;
  private appliedThemeKey: string = '';
  private themeTail: Promise<void> = Promise.resolve();
  private themeListener: () => void = (): void => { this.updateWindowTheme(); };
  private playbackAdmission: WindowPlaybackAdmission = new WindowPlaybackAdmission();
  private deferredTimer: number = -1;

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.lastSystemColor = this.context.config.colorMode;
    this.settings.initSync(this.context);
    PrivacyConsentService.instance().initSync(this.context);
    // Privacy lock state must be available before the first page paints.
    PrivacyLockService.instance().initSync(this.context);
    ExternalOpenService.instance().acceptWant(want);
    // Defer non-critical background init & cache pruning past first frame.
    const ctx: common.UIAbilityContext = this.context;
    this.deferredTimer = setTimeout((): void => {
      this.deferredTimer = -1;
      PlaybackDiagnosticExport.instance().prune(ctx.cacheDir);
      PlaybackSessionService.getInstance().init(ctx).catch((err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'PlaybackSessionService init failed code=%{public}d', err.code);
      });
    }, 300);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    ExternalOpenService.instance().acceptWant(want);
  }

  onDestroy(): void {
    if (this.deferredTimer >= 0) {
      clearTimeout(this.deferredTimer);
      this.deferredTimer = -1;
    }
    MetadataService.instance().setForeground(false);
    PlaybackSessionService.getInstance().shutdown().catch((err: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'PlaybackSessionService shutdown failed code=%{public}d', err.code);
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.windowStageValue = windowStage;
    const mainWindow: window.Window | undefined = this.mainWindow();
    PrivacyWindow.attach(mainWindow);
    this.themedWindow = mainWindow;
    this.appliedThemeKey = '';
    this.settings.addListener(this.themeListener);
    this.updateWindowTheme();

    const storage: LocalStorage = new LocalStorage();
    storage.setOrCreate(WINDOW_PLAYBACK_STORAGE_KEY, this.playbackAdmission);
    this.playbackAdmission.activate();
    windowStage.loadContent('pages/Index', storage, (err) => {
      if (this.windowStageValue !== windowStage) {
        return;
      }
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content code=%{public}d', err.code);
        return;
      }
      this.contentLoaded = true;
      this.updateWindowTheme();
    });
  }

  onWindowStageDestroy(): void {
    this.settings.removeListener(this.themeListener);
    this.themedWindow = undefined;
    this.appliedThemeKey = '';
    PrivacyWindow.attach(undefined);
    this.windowStageValue = undefined;
    this.contentLoaded = false;
    this.playbackAdmission.suspend().then((closed: boolean): void => {
      if (!closed) {
        hilog.warn(DOMAIN, TAG, 'window playback release did not finish');
      }
    });
  }

  onForeground(): void {
    PlaybackSessionService.getInstance().onAppForeground();
    PrivacyLockService.instance().onForeground();
    PlaybackDiagnosticExport.instance().onAppForeground(PrivacyLockService.instance().needsLock());
    PrivacyWindow.setForeground(true);
    if (this.settings.effectiveThemeMode() === ThemeMode.SYSTEM) {
      this.lastSystemColor = this.context.config.colorMode;
    }
    this.updateWindowTheme();
    MetadataService.instance().setForeground(true);
    DirectThumbnailService.instance().setForeground(true);
    if (this.contentLoaded) {
      LockNavigator.ensure(this.uiContext());
    }
    ExternalOpenService.instance().onLifecycleChanged();
  }

  onBackground(): void {
    MetadataService.instance().setForeground(false);
    DirectThumbnailService.instance().setForeground(false);
    PrivacyWindow.setForeground(false);
    PlaybackSessionService.getInstance().onAppBackground();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    if (lock.isForeground()) {
      PlaybackDiagnosticExport.instance().onAppBackground();
    }
    lock.onBackground();
    PrivacyUiState.onBackground();
    ExternalOpenService.instance().onLifecycleChanged();
  }

  onConfigurationUpdate(config: Configuration): void {
    if (this.settings.effectiveThemeMode() === ThemeMode.SYSTEM) {
      this.lastSystemColor = config.colorMode;
      this.updateWindowTheme();
    }
  }

  private colorToken(name: string): string {
    const value: number = this.context.resourceManager.getColorByNameSync(name);
    return '#' + (value >>> 0).toString(16).padStart(8, '0');
  }

  private updateWindowTheme(): void {
    const owner: window.Window | undefined = this.themedWindow;
    if (owner === undefined) {
      return;
    }
    const theme: ThemeMode = this.settings.effectiveThemeMode();
    const dark: boolean = theme === ThemeMode.DARK || theme === ThemeMode.AMOLED ||
      (theme === ThemeMode.SYSTEM && this.lastSystemColor === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    const key: string = theme + '|' + (dark ? '1' : '0');
    if (key === this.appliedThemeKey) {
      return;
    }
    this.appliedThemeKey = key;
    const background: string = this.colorToken(theme === ThemeMode.AMOLED ? 'amoled_page_background' :
      (dark ? 'window_dark_background' : 'window_light_background'));
    const text: string = this.colorToken(dark ? 'window_dark_text' : 'window_light_text');
    const props: window.SystemBarProperties = {
      statusBarColor: background,
      statusBarContentColor: text,
      navigationBarColor: background,
      navigationBarContentColor: text
    };
    try {
      owner.setWindowBackgroundColor(background);
    } catch (_err) {
      hilog.warn(DOMAIN, TAG, 'window background theme is unavailable');
    }
    this.themeTail = this.themeTail.then(async (): Promise<void> => {
      if (this.themedWindow === owner) {
        await owner.setWindowSystemBarProperties(props);
      }
    }).catch((): void => {
      hilog.warn(DOMAIN, TAG, 'system bar theme is unavailable');
    });
  }

  onMemoryLevel(_level: AbilityConstant.MemoryLevel): void {
    MetadataService.instance().onMemoryPressure();
  }

  private mainWindow(): window.Window | undefined {
    const stage: window.WindowStage | undefined = this.windowStageValue;
    if (stage === undefined) {
      return undefined;
    }
    try {
      return stage.getMainWindowSync();
    } catch (_err) {
      return undefined;
    }
  }

  private uiContext(): UIContext | undefined {
    const win: window.Window | undefined = this.mainWindow();
    if (win === undefined) {
      return undefined;
    }
    try {
      return win.getUIContext();
    } catch (_err) {
      return undefined;
    }
  }
}
