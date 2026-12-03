import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'SettingsRepository';
const PREFS_NAME: string = 'hyplayer_settings';
const LANGUAGE_KEY: string = 'appearance.language';
const THEME_KEY: string = 'appearance.theme';


export enum ThemeMode {
  SYSTEM = 'system',
  LIGHT = 'light',
  DARK = 'dark',
  AMOLED = 'amoled'
}

export function parseThemeMode(value: string | undefined): ThemeMode | undefined {
  switch (value) {
    case ThemeMode.SYSTEM: return ThemeMode.SYSTEM;
    case ThemeMode.LIGHT: return ThemeMode.LIGHT;
    case ThemeMode.DARK: return ThemeMode.DARK;
    case ThemeMode.AMOLED: return ThemeMode.AMOLED;
    default: return undefined;
  }
}

export enum LanguageMode {
  SYSTEM = 'system',
  ZH_HANS = 'zh-Hans',
  ZH_HANT = 'zh-Hant',
  EN_US = 'en-US'
}

export function parseLanguageMode(value: string | undefined): LanguageMode | undefined {
  switch (value) {
    case LanguageMode.SYSTEM: return LanguageMode.SYSTEM;
    case LanguageMode.ZH_HANS: return LanguageMode.ZH_HANS;
    case LanguageMode.ZH_HANT: return LanguageMode.ZH_HANT;
    case LanguageMode.EN_US: return LanguageMode.EN_US;
    default: return undefined;
  }
}

export enum ListViewMode {
  LIST = 'list',
  GRID = 'grid',
  POSTER = 'poster'
}

export enum SortMode {
  RECENT_ADDED = 'recentAdded',
  NAME = 'name',
  DURATION = 'duration',
  SIZE = 'size',
  LAST_PLAYED = 'lastPlayed'
}

export enum CompletionBehavior {
  STOP = 'stop',
  ASK = 'ask',
  NEXT = 'next',
  REPEAT_ITEM = 'repeatItem',
  REPEAT_PLAYLIST = 'repeatPlaylist',
  EXIT = 'exit'
}

export type SettingsListener = () => void;

/**
 * Older builds stored only "list"/"grid". Anything unknown (a stale or
 * hand-edited preference) falls back to the list instead of leaving the
 * library without a renderable view.
 */
function normalizeListView(value: string): string {
  if (value === ListViewMode.GRID || value === ListViewMode.POSTER) {
    return value;
  }
  return ListViewMode.LIST;
}

export function normalizeCompletionOverride(value: string | undefined): CompletionBehavior | undefined {
  switch (value) {
    case CompletionBehavior.STOP: return CompletionBehavior.STOP;
    case CompletionBehavior.ASK: return CompletionBehavior.ASK;
    case CompletionBehavior.NEXT: return CompletionBehavior.NEXT;
    case CompletionBehavior.REPEAT_ITEM: return CompletionBehavior.REPEAT_ITEM;
    case CompletionBehavior.REPEAT_PLAYLIST: return CompletionBehavior.REPEAT_PLAYLIST;
    case CompletionBehavior.EXIT: return CompletionBehavior.EXIT;
    default: return undefined;
  }
}

/**
 * Scalar, user-visible settings. Credentials never live here.
 */
export class AppSettings {
  themeMode: string = ThemeMode.SYSTEM;
  language: string = LanguageMode.SYSTEM;
  defaultSpeed: number = 1.0;
  autoResume: boolean = true;
  completionBehavior: CompletionBehavior = CompletionBehavior.STOP;
  continueWatching: boolean = true;
  listView: string = ListViewMode.LIST;
  sortMode: string = SortMode.RECENT_ADDED;
  reduceMotion: boolean = false;
  skipSegmentsEnabled: boolean = true;
  playbackHapticsEnabled: boolean = true;
  playbackSoundsEnabled: boolean = false;
}

export class SettingsRepository {
  private static instanceValue: SettingsRepository | undefined = undefined;

  static instance(): SettingsRepository {
    if (SettingsRepository.instanceValue === undefined) {
      SettingsRepository.instanceValue = new SettingsRepository();
    }
    return SettingsRepository.instanceValue;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;
  private value: AppSettings = new AppSettings();
  private appliedTheme: ThemeMode = ThemeMode.SYSTEM;
  private listeners: SettingsListener[] = [];
  private backupRestoreActive: boolean = false;
  private flushTail: Promise<void> = Promise.resolve();

  /** Synchronous startup path so the saved theme applies before first paint. */
  initSync(context: common.UIAbilityContext): void {
    if (this.prefs !== undefined) {
      return;
    }
    this.context = context;
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      this.prefs = preferences.getPreferencesSync(context, options);
      const settings: AppSettings = new AppSettings();
      settings.themeMode = parseThemeMode(this.prefs.getSync(THEME_KEY, ThemeMode.SYSTEM) as string) ??
        ThemeMode.SYSTEM;
      settings.language = parseLanguageMode(this.prefs.getSync(LANGUAGE_KEY, LanguageMode.SYSTEM) as string) ??
        LanguageMode.SYSTEM;
      settings.defaultSpeed = this.prefs.getSync('playback.defaultSpeed', 1.0) as number;
      settings.autoResume = this.prefs.getSync('playback.autoResume', true) as boolean;
      settings.completionBehavior = normalizeCompletionOverride(
        this.prefs.getSync('playback.completionBehavior', CompletionBehavior.STOP) as string) ?? CompletionBehavior.STOP;
      settings.continueWatching = this.prefs.getSync('library.continueWatching', true) as boolean;
      settings.listView = normalizeListView(
        this.prefs.getSync('library.view', ListViewMode.LIST) as string);
      settings.sortMode = this.prefs.getSync('library.sort', SortMode.RECENT_ADDED) as string;
      settings.reduceMotion = this.prefs.getSync('appearance.reduceMotion', false) as boolean;
      settings.skipSegmentsEnabled = this.prefs.getSync('playback.skipSegments', true) as boolean;
      settings.playbackHapticsEnabled = this.prefs.getSync('playback.hapticsEnabled', true) === true;
      settings.playbackSoundsEnabled = this.prefs.getSync('playback.soundsEnabled', false) === true;
      this.value = settings;
      hilog.info(DOMAIN, TAG, 'settings loaded theme=%{public}s lang=%{public}s',
        settings.themeMode, settings.language);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'settings load failed code=%{public}d, defaults used', e.code);
      this.prefs = undefined;
      this.value = new AppSettings();
    }
    this.applyTheme();
  }

  get settings(): AppSettings {
    return this.value;
  }

  isReady(): boolean {
    return this.prefs !== undefined;
  }

  addListener(listener: SettingsListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: SettingsListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  private notify(): void {
    const listeners: SettingsListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'settings listener failed');
      }
    }
  }

  private put(key: string, value: string | number | boolean): void {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (prefs === undefined) {
      hilog.warn(DOMAIN, TAG, 'settings preferences unavailable key=%{public}s', key);
      return;
    }
    try {
      prefs.putSync(key, value);
      this.flushTail = this.flushTail.then((): Promise<void> => {
        return prefs.flush();
      }).catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'settings flush failed code=%{public}d', err.code);
      });
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'settings put failed key=%{public}s code=%{public}d', key, e.code);
    }
  }

  async beginBackupRestore(): Promise<void> {
    this.backupRestoreActive = true;
    await this.flushTail;
  }

  endBackupRestore(): void {
    this.backupRestoreActive = false;
  }

  async writeBackupSettings(next: AppSettings): Promise<void> {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (!this.backupRestoreActive || prefs === undefined) {
      throw new Error('backup settings write unavailable');
    }
    prefs.putSync(THEME_KEY, next.themeMode);
    prefs.putSync(LANGUAGE_KEY, next.language);
    prefs.putSync('playback.defaultSpeed', next.defaultSpeed);
    prefs.putSync('playback.autoResume', next.autoResume);
    prefs.putSync('library.continueWatching', next.continueWatching);
    prefs.putSync('library.view', next.listView);
    prefs.putSync('library.sort', next.sortMode);
    prefs.putSync('appearance.reduceMotion', next.reduceMotion);
    await prefs.flush();
  }

  publishBackupSettings(next: AppSettings): void {
    next.completionBehavior = this.value.completionBehavior;
    next.playbackHapticsEnabled = this.value.playbackHapticsEnabled;
    next.playbackSoundsEnabled = this.value.playbackSoundsEnabled;
    this.value = next;
    this.applyTheme();
    this.notify();
  }

  applyBackupLanguage(language: string): void {
    if (!this.backupRestoreActive || !this.applyLanguage(language)) {
      throw new Error('backup language unavailable');
    }
  }

  effectiveThemeMode(): ThemeMode {
    return this.appliedTheme;
  }

  setThemeMode(request: string): Promise<boolean> {
    const mode: ThemeMode | undefined = parseThemeMode(request);
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (mode === undefined || this.backupRestoreActive || prefs === undefined) {
      return Promise.resolve(false);
    }
    const saving: Promise<boolean> = this.flushTail.then((): Promise<boolean> => this.saveTheme(prefs, mode));
    this.flushTail = saving.then((): void => {}, (): void => {});
    return saving;
  }

  private async saveTheme(prefs: preferences.Preferences, mode: ThemeMode): Promise<boolean> {
    const previous: string = this.value.themeMode;
    if (previous !== mode) {
      try {
        prefs.putSync(THEME_KEY, mode);
        await prefs.flush();
      } catch (err) {
        try {
          prefs.putSync(THEME_KEY, previous);
          await prefs.flush();
        } catch (rollbackError) {
          hilog.warn(DOMAIN, TAG, 'theme preference rollback failed');
        }
        hilog.warn(DOMAIN, TAG, 'theme preference update failed');
        return false;
      }
      this.value.themeMode = mode;
    }
    this.applyTheme();
    this.notify();
    return true;
  }

  private applyTheme(): void {
    const requested: ThemeMode = parseThemeMode(this.value.themeMode) ?? ThemeMode.SYSTEM;
    if (this.applyColorMode(requested)) {
      this.appliedTheme = requested;
    } else if (requested !== ThemeMode.SYSTEM && this.applyColorMode(ThemeMode.SYSTEM)) {
      this.appliedTheme = ThemeMode.SYSTEM;
    }
    AppStorage.setOrCreate('appearance.amoled', this.appliedTheme === ThemeMode.AMOLED);
  }

  private applyColorMode(theme: ThemeMode): boolean {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      return false;
    }
    let mode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    if (theme === ThemeMode.DARK || theme === ThemeMode.AMOLED) {
      mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } else if (theme === ThemeMode.LIGHT) {
      mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    try {
      context.getApplicationContext().setColorMode(mode);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'setColorMode failed code=%{public}d', e.code);
      return false;
    }
  }

  setLanguage(language: string): Promise<boolean> {
    const mode: LanguageMode | undefined = parseLanguageMode(language);
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (mode === undefined || this.backupRestoreActive || prefs === undefined) {
      return Promise.resolve(false);
    }
    const saving: Promise<boolean> = this.flushTail.then((): Promise<boolean> => this.saveLanguage(prefs, mode));
    this.flushTail = saving.then((): void => {}, (): void => {});
    return saving;
  }

  private async saveLanguage(prefs: preferences.Preferences, mode: LanguageMode): Promise<boolean> {
    const previous: string = this.value.language;
    if (mode === previous) {
      return true;
    }
    let savedPreference: preferences.ValueType | undefined;
    let needsPreferenceRollback: boolean = false;
    let applyingLanguage: boolean = false;
    try {
      if (prefs.hasSync(LANGUAGE_KEY)) {
        savedPreference = prefs.getSync(LANGUAGE_KEY, previous);
      }
      needsPreferenceRollback = true;
      prefs.putSync(LANGUAGE_KEY, mode);
      await prefs.flush();
      applyingLanguage = true;
      if (!this.applyLanguage(mode)) {
        throw new Error('preferred language unavailable');
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'language update failed code=%{public}d', (err as BusinessError).code ?? 0);
      if (applyingLanguage) {
        this.applyLanguage(previous);
      }
      if (needsPreferenceRollback) {
        try {
          if (savedPreference === undefined) {
            prefs.deleteSync(LANGUAGE_KEY);
          } else {
            prefs.putSync(LANGUAGE_KEY, savedPreference);
          }
          await prefs.flush();
        } catch (rollbackErr) {
          hilog.error(DOMAIN, TAG, 'language preference rollback failed code=%{public}d',
            (rollbackErr as BusinessError).code ?? 0);
        }
      }
      return false;
    }
    this.value.language = mode;
    this.notify();
    return true;
  }

  private applyLanguage(language: string): boolean {
    try {
      i18n.System.setAppPreferredLanguage(language === LanguageMode.SYSTEM ? 'default' : language);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'setAppPreferredLanguage failed code=%{public}d', e.code);
      return false;
    }
  }

  setDefaultSpeed(speed: number): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.defaultSpeed = speed;
    this.put('playback.defaultSpeed', speed);
    this.notify();
  }

  setAutoResume(enabled: boolean): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.autoResume = enabled;
    this.put('playback.autoResume', enabled);
    this.notify();
  }

  setCompletionBehavior(value: CompletionBehavior): void {
    if (this.backupRestoreActive) {
      return;
    }
    const behavior: CompletionBehavior = normalizeCompletionOverride(value) ?? CompletionBehavior.STOP;
    if (behavior === this.value.completionBehavior) {
      return;
    }
    this.value.completionBehavior = behavior;
    this.put('playback.completionBehavior', behavior);
    this.notify();
  }

  setContinueWatching(enabled: boolean): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.continueWatching = enabled;
    this.put('library.continueWatching', enabled);
    this.notify();
  }

  setListView(mode: string): void {
    if (this.backupRestoreActive) {
      return;
    }
    const next: string = normalizeListView(mode);
    this.value.listView = next;
    this.put('library.view', next);
    this.notify();
  }

  setSortMode(mode: string): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.sortMode = mode;
    this.put('library.sort', mode);
    this.notify();
  }

  setReduceMotion(enabled: boolean): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.reduceMotion = enabled;
    this.put('appearance.reduceMotion', enabled);
    this.notify();
  }

  setPlaybackHapticsEnabled(enabled: boolean): void {
    if (this.backupRestoreActive || this.value.playbackHapticsEnabled === enabled) {
      return;
    }
    this.value.playbackHapticsEnabled = enabled;
    this.put('playback.hapticsEnabled', enabled);
    this.notify();
  }

  setPlaybackSoundsEnabled(enabled: boolean): void {
    if (this.backupRestoreActive || this.value.playbackSoundsEnabled === enabled) {
      return;
    }
    this.value.playbackSoundsEnabled = enabled;
    this.put('playback.soundsEnabled', enabled);
    this.notify();
  }

  setSkipSegmentsEnabled(enabled: boolean): void {
    if (this.backupRestoreActive) {
      return;
    }
    this.value.skipSegmentsEnabled = enabled;
    this.put('playback.skipSegments', enabled);
    this.notify();
  }
}
