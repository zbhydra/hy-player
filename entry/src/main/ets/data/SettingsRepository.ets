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

export enum ThemeMode { SYSTEM = 'system', LIGHT = 'light', DARK = 'dark', AMOLED = 'amoled' }
export enum LanguageMode { SYSTEM = 'system', ZH_HANS = 'zh-Hans', ZH_HANT = 'zh-Hant', EN_US = 'en-US' }
export enum ListViewMode { LIST = 'list', GRID = 'grid', POSTER = 'poster' }
export enum SortMode { RECENT_ADDED = 'recentAdded', NAME = 'name', DURATION = 'duration', SIZE = 'size', LAST_PLAYED = 'lastPlayed' }
export enum CompletionBehavior {
  STOP = 'stop', ASK = 'ask', NEXT = 'next', REPEAT_ITEM = 'repeatItem', REPEAT_PLAYLIST = 'repeatPlaylist', EXIT = 'exit'
}
export type SettingsListener = () => void;

const THEME_MODES: Map<string, ThemeMode> = new Map<string, ThemeMode>([
  [ThemeMode.SYSTEM, ThemeMode.SYSTEM], [ThemeMode.LIGHT, ThemeMode.LIGHT],
  [ThemeMode.DARK, ThemeMode.DARK], [ThemeMode.AMOLED, ThemeMode.AMOLED]
]);
const LANG_MODES: Map<string, LanguageMode> = new Map<string, LanguageMode>([
  [LanguageMode.SYSTEM, LanguageMode.SYSTEM], [LanguageMode.ZH_HANS, LanguageMode.ZH_HANS],
  [LanguageMode.ZH_HANT, LanguageMode.ZH_HANT], [LanguageMode.EN_US, LanguageMode.EN_US]
]);
const SORT_MODES: Map<string, SortMode> = new Map<string, SortMode>([
  [SortMode.NAME, SortMode.NAME], [SortMode.DURATION, SortMode.DURATION],
  [SortMode.SIZE, SortMode.SIZE], [SortMode.LAST_PLAYED, SortMode.LAST_PLAYED]
]);
const COMPLETION_MODES: Map<string, CompletionBehavior> = new Map<string, CompletionBehavior>([
  [CompletionBehavior.STOP, CompletionBehavior.STOP], [CompletionBehavior.ASK, CompletionBehavior.ASK],
  [CompletionBehavior.NEXT, CompletionBehavior.NEXT], [CompletionBehavior.REPEAT_ITEM, CompletionBehavior.REPEAT_ITEM],
  [CompletionBehavior.REPEAT_PLAYLIST, CompletionBehavior.REPEAT_PLAYLIST], [CompletionBehavior.EXIT, CompletionBehavior.EXIT]
]);

export function parseThemeMode(v: string | undefined): ThemeMode | undefined { return v !== undefined ? THEME_MODES.get(v) : undefined; }
export function parseLanguageMode(v: string | undefined): LanguageMode | undefined { return v !== undefined ? LANG_MODES.get(v) : undefined; }
export function normalizeSortMode(v: string | undefined): SortMode { return (v !== undefined ? SORT_MODES.get(v) : undefined) ?? SortMode.RECENT_ADDED; }
export function normalizeCompletionOverride(v: string | undefined): CompletionBehavior | undefined { return v !== undefined ? COMPLETION_MODES.get(v) : undefined; }
function normalizeListView(v: string): string { return v === ListViewMode.GRID || v === ListViewMode.POSTER ? v : ListViewMode.LIST; }
export function normalizeDefaultSpeed(v: number): number { return !Number.isFinite(v) || v <= 0 ? 1.0 : Math.max(0.25, Math.min(4.0, v)); }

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
    if (SettingsRepository.instanceValue === undefined) { SettingsRepository.instanceValue = new SettingsRepository(); }
    return SettingsRepository.instanceValue;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;
  private value: AppSettings = new AppSettings();
  private appliedTheme: ThemeMode = ThemeMode.SYSTEM;
  private listeners: SettingsListener[] = [];
  private backupRestoreActive: boolean = false;
  private flushTail: Promise<void> = Promise.resolve();

  initSync(context: common.UIAbilityContext): void {
    if (this.prefs !== undefined) { return; }
    this.context = context;
    try {
      const p: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      this.prefs = p;
      const s: AppSettings = new AppSettings();
      s.themeMode = parseThemeMode(p.getSync(THEME_KEY, ThemeMode.SYSTEM) as string) ?? ThemeMode.SYSTEM;
      s.language = parseLanguageMode(p.getSync(LANGUAGE_KEY, LanguageMode.SYSTEM) as string) ?? LanguageMode.SYSTEM;
      s.defaultSpeed = normalizeDefaultSpeed(p.getSync('playback.defaultSpeed', 1.0) as number);
      s.autoResume = p.getSync('playback.autoResume', true) === true;
      s.completionBehavior = normalizeCompletionOverride(
        p.getSync('playback.completionBehavior', CompletionBehavior.STOP) as string) ?? CompletionBehavior.STOP;
      s.continueWatching = p.getSync('library.continueWatching', true) === true;
      s.listView = normalizeListView(p.getSync('library.view', ListViewMode.LIST) as string);
      s.sortMode = normalizeSortMode(p.getSync('library.sort', SortMode.RECENT_ADDED) as string);
      s.reduceMotion = p.getSync('appearance.reduceMotion', false) === true;
      s.skipSegmentsEnabled = p.getSync('playback.skipSegments', true) === true;
      s.playbackHapticsEnabled = p.getSync('playback.hapticsEnabled', true) === true;
      s.playbackSoundsEnabled = p.getSync('playback.soundsEnabled', false) === true;
      this.value = s;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'settings load failed code=%{public}d, defaults used', (err as BusinessError).code);
      this.prefs = undefined; this.value = new AppSettings();
    }
    this.applyTheme();
  }

  get settings(): AppSettings { return this.value; }
  isReady(): boolean { return this.prefs !== undefined; }
  effectiveThemeMode(): ThemeMode { return this.appliedTheme; }
  addListener(l: SettingsListener): void { if (this.listeners.indexOf(l) < 0) { this.listeners.push(l); } }
  removeListener(l: SettingsListener): void { const i: number = this.listeners.indexOf(l); if (i >= 0) { this.listeners.splice(i, 1); } }
  private notify(): void { for (const l of this.listeners.slice()) { try { l(); } catch (_e) {} } }

  private put(key: string, value: string | number | boolean): void {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (prefs === undefined) { return; }
    try {
      prefs.putSync(key, value);
      this.flushTail = this.flushTail.then((): Promise<void> => prefs.flush())
        .catch((err: BusinessError): void => { hilog.warn(DOMAIN, TAG, 'settings flush failed code=%{public}d', err.code); });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'settings put failed key=%{public}s code=%{public}d', key, (err as BusinessError).code);
    }
  }

  private setSimple(key: string, value: string | number | boolean, assign: () => void): void {
    if (this.backupRestoreActive) { return; }
    assign(); this.put(key, value); this.notify();
  }

  async beginBackupRestore(): Promise<void> { this.backupRestoreActive = true; await this.flushTail; }
  endBackupRestore(): void { this.backupRestoreActive = false; }

  async writeBackupSettings(next: AppSettings): Promise<void> {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (!this.backupRestoreActive || prefs === undefined) { throw new Error('backup settings write unavailable'); }
    prefs.putSync(THEME_KEY, parseThemeMode(next.themeMode) ?? ThemeMode.SYSTEM);
    prefs.putSync(LANGUAGE_KEY, parseLanguageMode(next.language) ?? LanguageMode.SYSTEM);
    prefs.putSync('playback.defaultSpeed', normalizeDefaultSpeed(next.defaultSpeed));
    prefs.putSync('playback.autoResume', next.autoResume);
    prefs.putSync('library.continueWatching', next.continueWatching);
    prefs.putSync('library.view', normalizeListView(next.listView));
    prefs.putSync('library.sort', normalizeSortMode(next.sortMode));
    prefs.putSync('appearance.reduceMotion', next.reduceMotion);
    await prefs.flush();
  }

  publishBackupSettings(next: AppSettings): void {
    next.themeMode = parseThemeMode(next.themeMode) ?? ThemeMode.SYSTEM;
    next.language = parseLanguageMode(next.language) ?? LanguageMode.SYSTEM;
    next.defaultSpeed = normalizeDefaultSpeed(next.defaultSpeed);
    next.listView = normalizeListView(next.listView);
    next.sortMode = normalizeSortMode(next.sortMode);
    next.completionBehavior = this.value.completionBehavior;
    next.playbackHapticsEnabled = this.value.playbackHapticsEnabled;
    next.playbackSoundsEnabled = this.value.playbackSoundsEnabled;
    this.value = next; this.applyTheme(); this.notify();
  }

  applyBackupLanguage(language: string): void {
    if (!this.backupRestoreActive || !this.applyLanguage(language)) { throw new Error('backup language unavailable'); }
  }

  setThemeMode(request: string): Promise<boolean> {
    const mode: ThemeMode | undefined = parseThemeMode(request);
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (mode === undefined || this.backupRestoreActive || prefs === undefined) { return Promise.resolve(false); }
    const saving: Promise<boolean> = this.flushTail.then((): Promise<boolean> => this.saveTheme(prefs, mode));
    this.flushTail = saving.then((): void => {}, (): void => {});
    return saving;
  }

  private async saveTheme(prefs: preferences.Preferences, mode: ThemeMode): Promise<boolean> {
    const prev: string = this.value.themeMode;
    if (prev !== mode) {
      try { prefs.putSync(THEME_KEY, mode); await prefs.flush(); }
      catch (_err) {
        try { prefs.putSync(THEME_KEY, prev); await prefs.flush(); } catch (_rb) {}
        return false;
      }
      this.value.themeMode = mode;
    }
    this.applyTheme(); this.notify();
    return true;
  }

  private applyTheme(): void {
    const req: ThemeMode = parseThemeMode(this.value.themeMode) ?? ThemeMode.SYSTEM;
    if (this.applyColorMode(req)) { this.appliedTheme = req; }
    else if (req !== ThemeMode.SYSTEM && this.applyColorMode(ThemeMode.SYSTEM)) { this.appliedTheme = ThemeMode.SYSTEM; }
    AppStorage.setOrCreate('appearance.amoled', this.appliedTheme === ThemeMode.AMOLED);
  }

  private applyColorMode(theme: ThemeMode): boolean {
    if (this.context === undefined) { return false; }
    const mode: ConfigurationConstant.ColorMode = (theme === ThemeMode.DARK || theme === ThemeMode.AMOLED) ?
      ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      (theme === ThemeMode.LIGHT ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    try { this.context.getApplicationContext().setColorMode(mode); return true; }
    catch (err) { hilog.error(DOMAIN, TAG, 'setColorMode failed code=%{public}d', (err as BusinessError).code); return false; }
  }

  setLanguage(language: string): Promise<boolean> {
    const mode: LanguageMode | undefined = parseLanguageMode(language);
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (mode === undefined || this.backupRestoreActive || prefs === undefined) { return Promise.resolve(false); }
    const saving: Promise<boolean> = this.flushTail.then((): Promise<boolean> => this.saveLanguage(prefs, mode));
    this.flushTail = saving.then((): void => {}, (): void => {});
    return saving;
  }

  private async saveLanguage(prefs: preferences.Preferences, mode: LanguageMode): Promise<boolean> {
    const prev: string = this.value.language;
    if (mode === prev) { return true; }
    let savedPref: preferences.ValueType | undefined;
    let rollbackPref: boolean = false;
    let appliedLang: boolean = false;
    try {
      if (prefs.hasSync(LANGUAGE_KEY)) { savedPref = prefs.getSync(LANGUAGE_KEY, prev); }
      rollbackPref = true; prefs.putSync(LANGUAGE_KEY, mode); await prefs.flush();
      appliedLang = true;
      if (!this.applyLanguage(mode)) { throw new Error('preferred language unavailable'); }
    } catch (_err) {
      if (appliedLang) { this.applyLanguage(prev); }
      if (rollbackPref) {
        try {
          if (savedPref === undefined) { prefs.deleteSync(LANGUAGE_KEY); } else { prefs.putSync(LANGUAGE_KEY, savedPref); }
          await prefs.flush();
        } catch (_rb) {}
      }
      return false;
    }
    this.value.language = mode; this.notify();
    return true;
  }

  private applyLanguage(language: string): boolean {
    try { i18n.System.setAppPreferredLanguage(language === LanguageMode.SYSTEM ? 'default' : language); return true; }
    catch (err) { hilog.error(DOMAIN, TAG, 'setAppPreferredLanguage failed code=%{public}d', (err as BusinessError).code); return false; }
  }

  setDefaultSpeed(s: number): void { const n: number = normalizeDefaultSpeed(s); this.setSimple('playback.defaultSpeed', n, (): void => { this.value.defaultSpeed = n; }); }
  setAutoResume(v: boolean): void { this.setSimple('playback.autoResume', v, (): void => { this.value.autoResume = v; }); }
  setContinueWatching(v: boolean): void { this.setSimple('library.continueWatching', v, (): void => { this.value.continueWatching = v; }); }
  setListView(m: string): void { const n: string = normalizeListView(m); this.setSimple('library.view', n, (): void => { this.value.listView = n; }); }
  setSortMode(m: string): void { const n: SortMode = normalizeSortMode(m); this.setSimple('library.sort', n, (): void => { this.value.sortMode = n; }); }
  setReduceMotion(v: boolean): void { this.setSimple('appearance.reduceMotion', v, (): void => { this.value.reduceMotion = v; }); }
  setSkipSegmentsEnabled(v: boolean): void { this.setSimple('playback.skipSegments', v, (): void => { this.value.skipSegmentsEnabled = v; }); }
  setCompletionBehavior(v: CompletionBehavior): void {
    const n: CompletionBehavior = normalizeCompletionOverride(v) ?? CompletionBehavior.STOP;
    if (n !== this.value.completionBehavior) { this.setSimple('playback.completionBehavior', n, (): void => { this.value.completionBehavior = n; }); }
  }
  setPlaybackHapticsEnabled(v: boolean): void {
    if (v !== this.value.playbackHapticsEnabled) { this.setSimple('playback.hapticsEnabled', v, (): void => { this.value.playbackHapticsEnabled = v; }); }
  }
  setPlaybackSoundsEnabled(v: boolean): void {
    if (v !== this.value.playbackSoundsEnabled) { this.setSimple('playback.soundsEnabled', v, (): void => { this.value.playbackSoundsEnabled = v; }); }
  }
}
