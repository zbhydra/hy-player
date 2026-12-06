import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { UIContext, window } from '@kit.ArkUI';
import { DEBUG_DIAGNOSTICS_ENABLED } from '../core/DebugBuild';
import { PlaybackSessionService } from '../core/session/PlaybackSessionService';
import { F6_PROBE_ENABLED, SessionProbe } from '../core/session/SessionProbe';
import { QueueRetentionStore } from '../data/QueueRetentionStore';
import { SettingsRepository, ThemeMode } from '../data/SettingsRepository';
import { DirectThumbnailService } from '../features/folders/DirectThumbnailService';
import { MetadataService } from '../features/library/MetadataService';
import { PlaybackDiagnosticExport } from '../features/player/PlaybackDiagnosticExport';
import { WINDOW_PLAYBACK_STORAGE_KEY, WindowPlaybackAdmission } from '../features/player/WindowPlaybackAdmission';
import { ExternalOpenService } from '../features/share/ExternalOpenService';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';
import { PLAYLIST_PROTECTION_CONTROLS, PLAYLIST_PROTECTION_WINDOW, PlaylistLockWindow } from
  '../features/privacy/PlaylistLockWindow';
import { PrivacyUiState } from '../features/privacy/PrivacyUiState';
import { PrivacyWindow } from '../features/privacy/PrivacyWindow';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

export default class EntryAbility extends UIAbility {
  private windowStageValue: window.WindowStage | undefined = undefined;
  private playlistProtectionWindow: PlaylistLockWindow | undefined = undefined;
  private contentLoaded: boolean = false;
  private settings: SettingsRepository = SettingsRepository.instance();
  private lastSystemColor: ConfigurationConstant.ColorMode | undefined = undefined;
  private themedWindow: window.Window | undefined = undefined;
  private themeTail: Promise<void> = Promise.resolve();
  private themeListener: () => void = (): void => { this.updateWindowTheme(); };
  private playbackAdmission: WindowPlaybackAdmission = new WindowPlaybackAdmission();

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    this.lastSystemColor = this.context.config.colorMode;
    this.settings.initSync(this.context);
    PlaybackDiagnosticExport.instance().prune(this.context.cacheDir);
    PrivacyConsentService.instance().initSync(this.context);
    // F6: one AVSession + one continuous task owned by the ability, not the page.
    PlaybackSessionService.getInstance().init(this.context).catch((err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'PlaybackSessionService init failed code=%{public}d message=%{public}s',
        err.code, err.message);
    });
    // Privacy lock state must be available before the first page paints.
    PrivacyLockService.instance().initSync(this.context);
    QueueRetentionStore.instance().initSync(this.context.filesDir);
    ExternalOpenService.instance().acceptWant(want);
    this.handleF6Want(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onNewWant');
    ExternalOpenService.instance().acceptWant(want);
    this.handleF6Want(want);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
    MetadataService.instance().setForeground(false);
    PlaybackSessionService.getInstance().shutdown().catch((err: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'PlaybackSessionService shutdown failed code=%{public}d message=%{public}s',
        err.code, err.message);
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');
    this.windowStageValue = windowStage;
    const mainWindow: window.Window | undefined = this.mainWindow();
    PrivacyWindow.attach(mainWindow);
    this.themedWindow = mainWindow;
    this.settings.addListener(this.themeListener);
    this.updateWindowTheme();

    const storage: LocalStorage = new LocalStorage();
    if (PLAYLIST_PROTECTION_CONTROLS && mainWindow !== undefined) {
      try {
        this.playlistProtectionWindow = new PlaylistLockWindow(mainWindow);
        storage.setOrCreate(PLAYLIST_PROTECTION_WINDOW, this.playlistProtectionWindow);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'playlist protection window binding unavailable');
      }
    }
    storage.setOrCreate(WINDOW_PLAYBACK_STORAGE_KEY, this.playbackAdmission);
    this.playbackAdmission.activate();
    windowStage.loadContent('pages/Index', storage, (err) => {
      if (this.windowStageValue !== windowStage) {
        return;
      }
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading the content.');
      this.contentLoaded = true;
      this.updateWindowTheme();
    });

  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
    this.settings.removeListener(this.themeListener);
    this.themedWindow = undefined;
    PrivacyWindow.attach(undefined);
    this.playlistProtectionWindow?.dispose();
    this.playlistProtectionWindow = undefined;
    this.windowStageValue = undefined;
    this.contentLoaded = false;
    this.playbackAdmission.suspend().then((closed: boolean): void => {
      if (!closed) {
        hilog.warn(DOMAIN, TAG, 'window playback release did not finish');
      }
    });
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    PlaybackSessionService.getInstance().onAppForeground();
    PrivacyLockService.instance().onForeground();
    QueueRetentionStore.instance().refreshScope();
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
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    MetadataService.instance().setForeground(false);
    DirectThumbnailService.instance().setForeground(false);
    PrivacyWindow.setForeground(false);
    this.playlistProtectionWindow?.suspend();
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
    const colors = (): window.SystemBarProperties => {
      const theme: ThemeMode = this.settings.effectiveThemeMode();
      const dark: boolean = theme === ThemeMode.DARK || theme === ThemeMode.AMOLED ||
        (theme === ThemeMode.SYSTEM && this.lastSystemColor === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      const background: string = this.colorToken(theme === ThemeMode.AMOLED ? 'amoled_page_background' :
        (dark ? 'window_dark_background' : 'window_light_background'));
      const text: string = this.colorToken(dark ? 'window_dark_text' : 'window_light_text');
      return { statusBarColor: background, statusBarContentColor: text,
        navigationBarColor: background, navigationBarContentColor: text };
    };
    try {
      owner.setWindowBackgroundColor(colors().statusBarColor ?? '');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'window background theme is unavailable');
    }
    this.themeTail = this.themeTail.then(async (): Promise<void> => {
      if (this.themedWindow === owner) {
        await owner.setWindowSystemBarProperties(colors());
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
    } catch (err) {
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
    } catch (err) {
      return undefined;
    }
  }

  /**
   * The F6 harness requires a debug build and its explicit opt-in flag.
   * Commands are documented in docs/evidence/F6-session-background.md.
   */
  private handleF6Want(want: Want): void {
    if (!DEBUG_DIAGNOSTICS_ENABLED || !F6_PROBE_ENABLED) {
      return;
    }
    const parameters: Record<string, Object> | undefined = want.parameters;
    if (parameters === undefined) {
      return;
    }
    const command: Object | undefined = parameters['f6Command'];
    if (command === undefined) {
      return;
    }
    SessionProbe.handle(this.context, want).catch((err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'F6 probe failed code=%{public}d message=%{public}s',
        err.code, err.message);
    });
  }
}
