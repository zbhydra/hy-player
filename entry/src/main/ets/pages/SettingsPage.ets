import { common, bundleManager } from '@kit.AbilityKit';
import { accessibility } from '@kit.AccessibilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { AnimatorOptions, AnimatorResult, curves, LengthMetrics, promptAction, router } from '@kit.ArkUI';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibraryRepository, MediaEntry, PrivateMediaChange } from '../data/LibraryRepository';
import { NetworkRepository } from '../data/NetworkRepository';
import { QueueRetentionStore } from '../data/QueueRetentionStore';
import { CompletionBehavior, LanguageMode, SettingsRepository, ThemeMode } from '../data/SettingsRepository';
import { TmdbSettingsPanel } from '../features/library/TmdbPanels';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { PrivacyLockService, PinSetupResult } from '../features/privacy/PrivacyLockService';
import { NetworkConsentMode, PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { CredentialStore, WebDavForgetResult } from '../features/network/CredentialStore';
import { WebDavServerRecord } from '../features/network/NetworkTypes';
import { PrivacyWindow } from '../features/privacy/PrivacyWindow';
import { CacheClearResult, CacheService } from '../features/settings/CacheService';
import { BackupService } from '../features/backup/BackupService';
import { BackupDocument, BackupExportResult, BackupFailure } from '../features/backup/BackupTypes';
import { OrientationService } from '../features/settings/OrientationService';
import { PerformanceSettings } from '../features/settings/PerformanceSettings';
import {
  COMPLETION_BEHAVIORS,
  completionBehaviorLabel,
  formatBytes,
  LICENSE_ENTRIES,
  LicenseEntry,
  SPEED_OPTIONS,
  SpeedOption,
  speedIndexFor,
  speedLabelFor
} from '../features/settings/SettingsCatalog';
import { LayoutTokens, MotionTokens } from '../theme/Tokens';

import { PLAYBACK_DIAGNOSTICS_PAGE } from '../features/player/PlaybackDiagnosticExport';
import { CapabilityContent } from './CapabilityPage';

const DOMAIN: number = 0x0000;
const TAG: string = 'SettingsPage';
const CAPABILITY_DESTINATION: string = 'Capability';
const CAPABILITY_PUSH_MS: number = 300;
const CAPABILITY_POP_MS: number = 250;
const CAPABILITY_TRANSITION_TIMEOUT_MS: number = 1000;
const CAPABILITY_RESTING: number = -1;

class CapabilityDestination {
  readonly id: number;

  constructor(id: number) {
    this.id = id;
  }
}

class CapabilityTransition {
  readonly operation: NavigationOperation;
  readonly destination: CapabilityDestination;
  readonly animated: boolean;
  stackSettled: boolean = false;
  ended: boolean = false;
  finishEarly: boolean = false;
  finishSent: boolean = false;
  waitingForDelegate: number = -1;
  proxy: NavigationTransitionProxy | undefined = undefined;
  animator: AnimatorResult | undefined = undefined;

  constructor(operation: NavigationOperation, destination: CapabilityDestination, animated: boolean) {
    this.operation = operation;
    this.destination = destination;
    this.animated = animated;
  }
}

/**
 * Settings content is shared by the "Me" tab and the standalone
 * pages/SettingsPage route. Its only media-library dependency is the "clear
 * history cache" action, which resets playback progress via LibraryRepository
 * while leaving imported media, favorites and playlists untouched.
 */
@Component
export struct SettingsContent {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop @Watch('invalidateForgetConfirmation') credentialActionsVisible: boolean = true;
  credentialActionScope: (() => number) | undefined = undefined;
  onOpenCapability: (() => void) | undefined = undefined;
  canOpenSensitiveOverlay: (() => boolean) | undefined = undefined;
  @State private themeMode: string = ThemeMode.SYSTEM;
  @State private language: string = LanguageMode.SYSTEM;
  @State private languageBusy: boolean = false;
  @State private defaultSpeed: number = 1.0;
  @State private completionBehavior: CompletionBehavior = CompletionBehavior.STOP;
  @State private reduceMotion: boolean = false;
  @State private playbackHapticsEnabled: boolean = true;
  @State private playbackSoundsEnabled: boolean = false;
  @State private versionName: string = '1.0.0';
  @State private showLicenses: boolean = false;
  @State private showTmdbSettings: boolean = false;
  @State private clearing: boolean = false;
  @State private backupBusy: boolean = false;
  @State private restoreItemCount: number = 0;
  @State private restorePlaylistCount: number = 0;
  @State private orientationBusy: boolean = false;
  @State private contentOpacity: number = 1;
  @State private lockEnabled: boolean = false;
  @State private lockBusy: boolean = false;
  @State private showPinDialog: boolean = false;
  @State private pinMode: string = 'set';
  @State private pinOld: string = '';
  @State private pinNew: string = '';
  @State private pinConfirm: string = '';
  @State private pinError: Resource | string = '';
  @State private showPrivate: boolean = false;
  @State private privateEntries: MediaEntry[] = [];
  @State private privateBusy: boolean = false;
  @State private networkBusy: boolean = false;
  @State private forgetBusy: boolean = false;
  @State private queueRetentionBusy: boolean = false;
  @StorageProp('queue.retention.enabled') queueRetentionEnabled: boolean = false;
  @StorageProp('privacy.network.mode') networkMode: number = NetworkConsentMode.UNDECIDED;
  @StorageProp('privacy.network.saved') networkSaved: boolean = true;
  @StorageLink('privacy.background.seq') @Watch('onPrivacyBackground') backgroundSeq: number = 0;

  private settings: SettingsRepository = SettingsRepository.instance();
  private privacyLock: PrivacyLockService = PrivacyLockService.instance();
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private backup: BackupService = BackupService.instance();
  private pendingRestore: BackupDocument | undefined = undefined;
  private repo: LibraryRepository = LibraryRepository.instance();
  private context: common.UIAbilityContext | undefined = undefined;
  private settingsListener: (() => void) | undefined = undefined;
  private libraryListener: (() => void) | undefined = undefined;
  private privateOverlayOwner: number = 0;
  private mountedPrivateOverlay: number = 0;
  private forgetConfirmation: number = 0;

  aboutToAppear(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.context = context;
    this.settings.initSync(context);
    this.privacyLock.initSync(context);
    this.consent.initSync(context);
    const listener = (): void => {
      this.refreshSettings();
    };
    this.settingsListener = listener;
    this.settings.addListener(listener);
    const libraryListener = (): void => {
      this.refreshPrivateEntries();
    };
    this.libraryListener = libraryListener;
    this.repo.addListener(libraryListener);
    this.repo.init(context).then((): void => {
      this.refreshPrivateEntries();
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'privacy library init failed code=%{public}d', err.code);
    });
    this.refreshSettings();
    this.refreshLock();
    this.loadVersion();
    if (this.onOpenCapability === undefined && !this.settings.settings.reduceMotion) {
      this.contentOpacity = 0;
      animateTo({ duration: MotionTokens.NORMAL, curve: Curve.EaseOut }, (): void => {
        this.contentOpacity = 1;
      });
    }
  }

  aboutToDisappear(): void {
    this.invalidateForgetConfirmation();
    const listener: (() => void) | undefined = this.settingsListener;
    if (listener !== undefined) {
      this.settings.removeListener(listener);
    }
    this.settingsListener = undefined;
    const libraryListener: (() => void) | undefined = this.libraryListener;
    if (libraryListener !== undefined) {
      this.repo.removeListener(libraryListener);
    }
    this.libraryListener = undefined;
    this.closePrivateManager();
    this.closePinDialog();
    this.showTmdbSettings = false;
    this.context = undefined;
  }

  onPrivacyBackground(): void {
    this.invalidateForgetConfirmation();
    this.showTmdbSettings = false;
    this.closePrivateManager();
    this.closePinDialog();
  }

  private refreshLock(): void {
    this.lockEnabled = this.privacyLock.isEnabled();
  }

  private refreshPrivateEntries(): void {
    if (this.showPrivate) {
      this.privateEntries = this.repo.privateItems();
    }
  }

  private openPinDialog(mode: string): void {
    if (this.canOpenSensitiveOverlay?.() === false) {
      return;
    }
    this.pinMode = mode;
    this.pinOld = '';
    this.pinNew = '';
    this.pinConfirm = '';
    this.pinError = '';
    this.showPinDialog = true;
    // PIN setup is masked input, not the lock/private page; window privacy mode
    // is reserved for the lock page and the private-items manager.
  }

  private closePinDialog(): void {
    this.showPinDialog = false;
    this.pinOld = '';
    this.pinNew = '';
    this.pinConfirm = '';
    this.pinError = '';
    this.refreshLock();
  }

  private pinErrorText(code: string): Resource {
    if (code === 'pin_interrupted') {
      return $r('app.string.privacy_pin_interrupted');
    }
    if (code === 'pin_invalid') {
      return $r('app.string.privacy_pin_invalid');
    }
    if (code === 'pin_mismatch') {
      return $r('app.string.privacy_pin_mismatch');
    }
    if (code === 'pin_wrong') {
      return $r('app.string.privacy_pin_wrong_old');
    }
    if (code === 'pin_locked') {
      return $r('app.string.privacy_pin_locked');
    }
    if (code === 'pin_save') {
      return $r('app.string.privacy_pin_save_failed');
    }
    return $r('app.string.privacy_pin_crypto');
  }

  private async submitPin(): Promise<void> {
    if (this.lockBusy) {
      return;
    }
    this.pinError = '';
    if (this.pinMode !== 'disable') {
      if (!PrivacyLockService.isValidPin(this.pinNew)) {
        this.pinError = $r('app.string.privacy_pin_invalid');
        return;
      }
      if (this.pinNew !== this.pinConfirm) {
        this.pinError = $r('app.string.privacy_pin_mismatch');
        return;
      }
    }
    if (this.pinMode !== 'set' && this.pinOld.length === 0) {
      this.pinError = $r('app.string.privacy_pin_enter_old');
      return;
    }
    const session: number = this.privacyLock.foregroundSession();
    const wasDisable: boolean = this.pinMode === 'disable';
    this.lockBusy = true;
    let result: PinSetupResult;
    if (this.pinMode === 'set') {
      result = await this.privacyLock.setPin(this.pinNew);
    } else if (this.pinMode === 'change') {
      result = await this.privacyLock.changePin(this.pinOld, this.pinNew);
    } else {
      result = await this.privacyLock.disable(this.pinOld);
    }
    this.lockBusy = false;
    this.refreshLock();
    if (!this.showPinDialog || session !== this.privacyLock.foregroundSession()) {
      return;
    }
    if (!result.ok) {
      this.pinError = this.pinErrorText(result.error);
      return;
    }
    this.closePinDialog();
    this.toast(wasDisable ? $r('app.string.privacy_lock_disabled_toast') :
      $r('app.string.privacy_lock_saved_toast'));
  }

  private async openPrivateManager(): Promise<void> {
    const session: number = this.privacyLock.foregroundSession();
    if (session < 0 || this.privateOverlayOwner !== 0 || this.canOpenSensitiveOverlay?.() === false) {
      return;
    }
    const owner: number = PrivacyWindow.holdPrivateOverlay();
    this.privateOverlayOwner = owner;
    const protectedWindow: boolean = await PrivacyWindow.protectPrivateOverlay(owner);
    if (this.privateOverlayOwner !== owner) {
      return;
    }
    if (!protectedWindow || session !== this.privacyLock.foregroundSession()) {
      this.closePrivateManager();
      if (session === this.privacyLock.foregroundSession()) {
        this.toast($r('app.string.privacy_window_enable_failed'));
      }
      return;
    }
    this.privateEntries = this.repo.privateItems();
    this.showPrivate = true;
  }

  private closePrivateManager(): void {
    const owner: number = this.privateOverlayOwner;
    this.showPrivate = false;
    this.privateEntries = [];
    this.privateOverlayOwner = 0;
    if (this.mountedPrivateOverlay !== owner) {
      PrivacyWindow.releasePrivateOverlay(owner);
    }
  }

  private async unprivateEntry(entry: MediaEntry): Promise<void> {
    if (this.privateBusy || !this.showPrivate) {
      return;
    }
    this.privateBusy = true;
    const owner: number = this.privateOverlayOwner;
    const result: PrivateMediaChange = await this.repo.setPrivateAndWait([entry.id], false);
    this.privateBusy = false;
    if (this.privateOverlayOwner !== owner) {
      return;
    }
    this.refreshPrivateEntries();
    if (!result.ok) {
      this.toast($r('app.string.library_save_failed'));
    } else if (result.changed > 0) {
      this.toast($r('app.string.private_unmarked', result.changed));
    }
  }

  private refreshSettings(): void {
    this.themeMode = this.settings.settings.themeMode;
    this.language = this.settings.settings.language;
    this.defaultSpeed = this.settings.settings.defaultSpeed;
    this.completionBehavior = this.settings.settings.completionBehavior;
    this.reduceMotion = this.settings.settings.reduceMotion;
    this.playbackHapticsEnabled = this.settings.settings.playbackHapticsEnabled;
    this.playbackSoundsEnabled = this.settings.settings.playbackSoundsEnabled;
  }

  private loadVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName.length > 0) {
        this.versionName = info.versionName;
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'version read failed code=%{public}d', e.code);
    }
  }

  private toast(message: Resource | string): void {
    promptAction.showToast({ message: message, duration: 2000 });
  }

  private openCapability(): void {
    if (this.onOpenCapability !== undefined) {
      if (this.privateOverlayOwner === 0 && this.mountedPrivateOverlay === 0 &&
        !this.showPrivate && !this.showPinDialog && !this.showLicenses && !this.showTmdbSettings) {
        this.onOpenCapability();
      }
      return;
    }
    router.pushUrl({ url: 'pages/CapabilityPage' }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'capability page push failed code=%{public}d', err.code);
    });
  }

  private async setQueueRetention(enabled: boolean): Promise<void> {
    if (this.queueRetentionBusy || this.context === undefined || this.privacyLock.foregroundSession() < 0) {
      return;
    }
    this.queueRetentionBusy = true;
    const saved: boolean = await QueueRetentionStore.instance().setEnabled(enabled);
    this.queueRetentionBusy = false;
    if (!saved && this.context !== undefined) {
      this.toast($r('app.string.queue_retention_save_failed'));
    }
  }

  private async saveNetworkChoice(allowed: boolean): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (this.networkBusy || this.privacyLock.foregroundSession() < 0 || context === undefined) {
      return;
    }
    this.consent.initSync(context);
    this.networkBusy = true;
    const saved: boolean = await this.consent.setNetworkAllowed(allowed);
    this.networkBusy = false;
    if (!saved && this.context === context) {
      this.toast($r('app.string.privacy_network_save_failed'));
    }
  }

  private changeNetworkAccess(): void {
    if (this.networkMode === NetworkConsentMode.NETWORK) {
      this.saveNetworkChoice(false);
      return;
    }
    AlertDialog.show({
      title: $r('app.string.privacy_network_title'),
      message: $r('app.string.privacy_network_disclosure'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: {
        value: $r('app.string.privacy_network_allow'),
        action: (): void => { this.saveNetworkChoice(true); }
      }
    });
  }

  invalidateForgetConfirmation(): void {
    this.forgetConfirmation++;
  }

  private confirmForgetWebDav(): void {
    const context: common.UIAbilityContext | undefined = this.context;
    const session: number = this.privacyLock.foregroundSession();
    const actionScope: number | undefined = this.credentialActionScope?.();
    if (context === undefined || !this.credentialActionsVisible || this.forgetBusy || session < 0 ||
      (actionScope !== undefined && actionScope < 0)) {
      return;
    }
    const repo: NetworkRepository = NetworkRepository.instance();
    repo.initSync(context);
    const ids: string[] = Array.from(new Set<string>(repo.servers().map((record: WebDavServerRecord): string =>
      record.id).filter((id: string): boolean => id.length > 0)));
    const complete: boolean = repo.hasLoadedWebDavConfiguration();
    if (ids.length === 0) {
      this.toast(complete ? $r('app.string.privacy_webdav_clear_empty') :
        $r('app.string.privacy_webdav_clear_unavailable'));
      return;
    }
    const confirmation: number = ++this.forgetConfirmation;
    const sameSession = (): boolean => this.privacyLock.foregroundSession() === session;
    const canReport = (): boolean => this.context === context && this.credentialActionsVisible && sameSession() &&
      this.credentialActionScope?.() === actionScope && this.forgetConfirmation === confirmation;
    AlertDialog.show({
      title: $r('app.string.privacy_webdav_clear_action'),
      message: complete ? $r('app.string.privacy_webdav_clear_body', ids.length.toString()) :
        $r('app.string.privacy_webdav_clear_visible', ids.length.toString()),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => { if (canReport()) { this.invalidateForgetConfirmation(); } }
      },
      secondaryButton: {
        value: $r('app.string.network_webdav_forget_action'),
        fontColor: $r('app.color.danger'),
        action: (): void => { void this.forgetWebDav(ids, sameSession, canReport); }
      }
    });
  }

  private async forgetWebDav(ids: string[], sameSession: () => boolean, canReport: () => boolean): Promise<void> {
    if (this.forgetBusy || !canReport()) {
      return;
    }
    this.forgetBusy = true;
    try {
      const results: WebDavForgetResult[] = await CredentialStore.instance().forgetWebDavBatch(ids, sameSession);
      if (canReport()) {
        const cleared: number = results.filter((result: WebDavForgetResult): boolean =>
          result === WebDavForgetResult.CLEARED).length;
        const skipped: number = results.filter((result: WebDavForgetResult): boolean =>
          result === WebDavForgetResult.SKIPPED).length;
        this.toast($r('app.string.privacy_webdav_clear_result', cleared.toString(),
          (results.length - cleared - skipped).toString(), skipped.toString()));
      }
    } finally {
      if (canReport()) {
        this.invalidateForgetConfirmation();
      }
      this.forgetBusy = false;
    }
  }

  private speedIndex(): number {
    return speedIndexFor(this.defaultSpeed);
  }

  private speedLabel(): string {
    return speedLabelFor(this.defaultSpeed);
  }

  private speedOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < SPEED_OPTIONS.length; i++) {
      const option: SpeedOption = SPEED_OPTIONS[i];
      const item: SelectOption = { value: option.label };
      options.push(item);
    }
    return options;
  }

  private completionOptions(): SelectOption[] {
    return COMPLETION_BEHAVIORS.map((behavior: CompletionBehavior): SelectOption => {
      return { value: completionBehaviorLabel(behavior) };
    });
  }

  private resourceText(resource: Resource): string {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      return context.resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private backupErrorText(key: string): Resource {
    if (key === 'picker') {
      return $r('app.string.backup_picker_failed');
    }
    if (key === 'parse') {
      return $r('app.string.backup_parse_failed');
    }
    if (key === 'version') {
      return $r('app.string.backup_version_failed');
    }
    if (key === 'size') {
      return $r('app.string.backup_size_failed');
    }
    if (key === 'read') {
      return $r('app.string.backup_read_failed');
    }
    if (key === 'write') {
      return $r('app.string.backup_write_failed');
    }
    if (key === 'restore') {
      return $r('app.string.backup_restore_failed');
    }
    if (key === 'recovery') {
      return $r('app.string.backup_recovery_failed');
    }
    if (key === 'empty') {
      return $r('app.string.backup_restore_empty');
    }
    return $r('app.string.backup_export_failed');
  }

  private async exportBackup(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.backupBusy) {
      return;
    }
    this.backupBusy = true;
    try {
      const result: BackupExportResult | undefined = await this.backup.exportBackup(context);
      if (result === undefined) {
        this.toast($r('app.string.backup_export_cancel'));
      } else {
        const prefix: string = this.resourceText($r('app.string.backup_export_done'));
        this.toast(prefix + ' · ' + result.itemCount.toString() + ' / ' +
          result.playlistCount.toString() + ' · ' + formatBytes(result.bytes));
      }
    } catch (err) {
      const key: string = err instanceof BackupFailure ? err.key : 'write';
      this.toast(this.backupErrorText(key));
    } finally {
      this.backupBusy = false;
    }
  }

  private async pickBackup(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.backupBusy) {
      return;
    }
    this.backupBusy = true;
    try {
      const doc: BackupDocument | undefined = await this.backup.pickBackup(context);
      if (doc === undefined) {
        this.toast($r('app.string.backup_restore_cancel'));
        return;
      }
      if (!this.backup.hasRestoreChanges(doc)) {
        this.toast($r('app.string.backup_restore_empty'));
        return;
      }
      this.pendingRestore = doc;
      this.restoreItemCount = doc.items.length;
      this.restorePlaylistCount = doc.playlists.length;
      this.showRestoreDialog(doc.items.length === 0 && doc.playlists.length === 0);
    } catch (err) {
      const key: string = err instanceof BackupFailure ? err.key : 'read';
      this.toast(this.backupErrorText(key));
    } finally {
      this.backupBusy = false;
    }
  }

  private showRestoreDialog(settingsOnly: boolean): void {
    if (settingsOnly) {
      AlertDialog.show({
        title: $r('app.string.backup_restore_title'),
        message: $r('app.string.backup_restore_settings_only'),
        primaryButton: {
          value: $r('app.string.action_cancel'),
          action: (): void => { this.pendingRestore = undefined; }
        },
        secondaryButton: {
          value: $r('app.string.backup_action_restore'),
          action: (): void => { this.applyRestore('merge'); }
        }
      });
      return;
    }
    const body: string = this.resourceText($r('app.string.backup_restore_body'))
      .replace('%s', this.restoreItemCount.toString())
      .replace('%s', this.restorePlaylistCount.toString());
    AlertDialog.show({
      title: $r('app.string.backup_restore_title'),
      message: body,
      primaryButton: {
        value: $r('app.string.backup_merge'),
        action: (): void => {
          this.applyRestore('merge');
        }
      },
      secondaryButton: {
        value: $r('app.string.backup_overwrite'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.applyRestore('overwrite');
        }
      }
    });
  }

  private async applyRestore(mode: string): Promise<void> {
    const doc: BackupDocument | undefined = this.pendingRestore;
    if (doc === undefined || this.backupBusy) {
      return;
    }
    this.backupBusy = true;
    try {
      await this.backup.applyBackup(doc, mode);
      this.pendingRestore = undefined;
      this.toast($r('app.string.backup_restore_done'));
      this.refreshSettings();
      this.refreshPrivateEntries();
    } catch (err) {
      const key: string = err instanceof BackupFailure ? err.key : 'restore';
      this.toast(this.backupErrorText(key));
    } finally {
      this.backupBusy = false;
    }
  }

  private confirmClearCache(): void {
    AlertDialog.show({
      title: $r('app.string.clear_cache_confirm_title'),
      message: $r('app.string.clear_cache_confirm_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.action_clear'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.clearCache();
        }
      }
    });
  }

  private setOrientation(landscape: boolean): void {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.orientationBusy) {
      return;
    }
    this.orientationBusy = true;
    OrientationService.apply(context, landscape).then((): void => {
      this.orientationBusy = false;
      this.toast(landscape ? $r('app.string.orientation_landscape_done') :
        $r('app.string.orientation_portrait_done'));
    }).catch((err: BusinessError): void => {
      this.orientationBusy = false;
      hilog.warn(DOMAIN, TAG, 'orientation failed code=%{public}d', err.code);
      this.toast($r('app.string.orientation_failed'));
    });
  }

  private clearCache(): void {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.clearing) {
      return;
    }
    this.clearing = true;
    this.performClear(context).then((result: CacheClearResult): void => {
      this.clearing = false;
      if (result.removed === 0 && result.historyEntries === 0) {
        this.toast($r('app.string.clear_cache_empty'));
      } else if (result.bytes > 0) {
        this.toast($r('app.string.clear_cache_size', formatBytes(result.bytes)));
      } else {
        this.toast($r('app.string.clear_cache_done'));
      }
    }).catch((err: BusinessError): void => {
      this.clearing = false;
      hilog.warn(DOMAIN, TAG, 'clear cache failed code=%{public}d', err.code);
      this.toast($r('app.string.clear_cache_failed'));
    });
  }

  /**
   * The settings entry is the only library hook: clear persisted resume
   * positions / recent history before clearing cache files. Imported media,
   * favorites and playlists are untouched.
   */
  private async performClear(context: common.UIAbilityContext): Promise<CacheClearResult> {
    const repo: LibraryRepository = LibraryRepository.instance();
    let historyEntries: number = 0;
    try {
      await repo.init(context);
      const items: MediaEntry[] = repo.items();
      for (let i = 0; i < items.length; i++) {
        if (items[i].lastPlayed > 0) {
          historyEntries++;
        }
      }
      repo.clearHistory();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'history clear failed code=%{public}d', e.code);
    }
    const result: CacheClearResult = await CacheService.clearHistoryCache(context);
    result.historyEntries = historyEntries;
    return result;
  }

  @Builder
  private sectionTitle(title: Resource) {
    Text(title)
      .fontSize($r('app.float.caption_font_size'))
      .fontColor($r('app.color.text_tertiary'))
      .fontWeight(FontWeight.Medium)
      .width('100%')
      .margin({ top: 10, bottom: 2 })
  }

  private async changeThemeMode(mode: string): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (!await this.settings.setThemeMode(mode) && context !== undefined && this.context === context) {
      this.toast($r('app.string.theme_save_failed'));
    }
  }

  @Builder
  private themeChip(label: Resource, mode: string) {
    Text(label)
      .fontSize($r('app.float.caption_font_size'))
      .fontColor(this.themeMode === mode ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.themeMode === mode ? $r('app.color.chip_selected_background') :
        $r('app.color.chip_background'))
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(22)
      .textAlign(TextAlign.Center)
      .accessibilityText(label)
      .accessibilityLevel('yes')
      .onClick((): void => {
        void this.changeThemeMode(mode);
      })
  }

  private async changeLanguage(mode: LanguageMode): Promise<void> {
    if (this.languageBusy || this.language === mode) {
      return;
    }
    const listener: (() => void) | undefined = this.settingsListener;
    this.languageBusy = true;
    try {
      const saved: boolean = await this.settings.setLanguage(mode);
      if (this.settingsListener !== listener) {
        return;
      }
      if (!saved) {
        this.toast($r('app.string.toast_language_change_failed'));
      } else if (mode === LanguageMode.SYSTEM) {
        this.toast($r('app.string.toast_language_restart'));
      }
    } finally {
      this.languageBusy = false;
    }
  }

  @Builder
  private languageChip(label: Resource, mode: LanguageMode) {
    Button(label, { type: ButtonType.Capsule })
      .fontSize($r('app.float.caption_font_size'))
      .fontColor(this.language === mode ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.language === mode ? $r('app.color.chip_selected_background') :
        $r('app.color.chip_background'))
      .height(44)
      .padding({ left: 14, right: 14 })
      .borderRadius(22)
      .enabled(!this.languageBusy)
      .accessibilityText(label)
      .accessibilitySelected(this.language === mode)
      .onClick((): void => { this.changeLanguage(mode); })
  }

  @Builder
  private settingRow(title: Resource, description: Resource) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text(description)
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private infoRow(title: Resource, value: Resource | string, action: () => void) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
      Text(value)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
    .height(52)
    .onClick(action)
  }

  @Builder
  private licensesOverlay() {
    Column() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text($r('app.string.about_licenses_title'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text('×')
            .fontSize(24)
            .fontColor($r('app.color.text_secondary'))
            .width(44)
            .height(44)
            .textAlign(TextAlign.Center)
            .accessibilityText($r('app.string.a11y_close_licenses'))
            .accessibilityLevel('yes')
            .onClick((): void => {
              this.showLicenses = false;
            })
        }
        .width('100%')
        Scroll() {
          Column({ space: 12 }) {
            ForEach(LICENSE_ENTRIES, (entry: LicenseEntry) => {
              Column({ space: 2 }) {
                Text(entry.name + ' ' + entry.version)
                  .fontSize($r('app.float.body_font_size'))
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                Text(entry.license)
                  .fontSize($r('app.float.micro_font_size'))
                  .fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
            }, (entry: LicenseEntry) => entry.name)
            Divider().color($r('app.color.divider'))
            Text($r('app.string.about_licenses_gate'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        Button($r('app.string.action_close'))
          .height(44)
          .width('100%')
          .onClick((): void => {
            this.showLicenses = false;
          })
      }
      .width('90%')
      .height('78%')
      .constraintSize({ maxWidth: 560 })
      .padding(20)
      .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
      .shadow({ radius: this.amoled ? 0 : 20, color: '#33000000', offsetY: this.amoled ? 0 : 6 })
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private privacySection() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (this.networkMode === NetworkConsentMode.NETWORK) {
          this.settingRow($r('app.string.privacy_network_title'), $r('app.string.privacy_network_on'))
        } else {
          this.settingRow($r('app.string.privacy_network_title'), $r('app.string.privacy_network_off'))
        }
        Button(this.networkMode === NetworkConsentMode.NETWORK ? $r('app.string.privacy_network_disable') :
          $r('app.string.network_enable'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .enabled(!this.networkBusy)
          .onClick((): void => { this.changeNetworkAccess(); })
      }
      .width('100%')
      if (this.networkMode === NetworkConsentMode.LOCAL && !this.networkSaved && !this.networkBusy) {
        Text($r('app.string.privacy_network_save_failed'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
        Button($r('app.string.action_retry'))
          .height(44)
          .onClick((): void => { this.saveNetworkChoice(false); })
      }
      Button($r('app.string.privacy_webdav_clear_action'))
        .height(44)
        .enabled(this.credentialActionsVisible && !this.forgetBusy)
        .backgroundColor($r('app.color.chip_background'))
        .fontColor($r('app.color.text_primary'))
        .onClick((): void => { this.confirmForgetWebDav(); })
      Divider().color($r('app.color.divider'))
      Row({ space: 12 }) {
        this.settingRow($r('app.string.privacy_app_lock'), $r('app.string.privacy_app_lock_desc'))
        Toggle({ type: ToggleType.Switch, isOn: this.lockEnabled })
          .selectedColor($r('app.color.accent'))
          .onChange((value: boolean): void => {
            if (value && !this.lockEnabled) {
              this.openPinDialog('set');
            } else if (!value && this.lockEnabled) {
              this.openPinDialog('disable');
            } else {
              this.refreshLock();
            }
          })
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      if (this.lockEnabled) {
        Divider().color($r('app.color.divider'))
        Row({ space: 8 }) {
          Text($r('app.string.privacy_change_pin'))
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text('›')
            .fontSize(20)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .height(48)
        .onClick((): void => {
          this.openPinDialog('change');
        })
      }
      Divider().color($r('app.color.divider'))
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text($r('app.string.privacy_private_items'))
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.privacy_private_items_desc'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.privateEntries.length.toString())
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
        Text('›')
          .fontSize(20)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .height(56)
      .onClick((): void => {
        this.openPrivateManager();
      })
      Text(this.lockEnabled ? $r('app.string.privacy_lock_status_on') :
        $r('app.string.privacy_lock_status_off'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .maxLines(3)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private pinOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text(this.pinMode === 'set' ? $r('app.string.privacy_pin_set_title') :
          this.pinMode === 'change' ? $r('app.string.privacy_pin_change_title') :
            $r('app.string.privacy_pin_disable_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        if (this.pinMode !== 'set') {
          Text($r('app.string.privacy_pin_old'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.pinOld, placeholder: $r('app.string.privacy_pin_placeholder') })
            .type(InputType.NUMBER_PASSWORD)
            .maxLength(6)
            .height(44)
            .backgroundColor($r('app.color.input_background'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((value: string): void => {
              this.pinOld = value;
            })
        }
        if (this.pinMode !== 'disable') {
          Text($r('app.string.privacy_pin_new'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.pinNew, placeholder: $r('app.string.privacy_pin_placeholder') })
            .type(InputType.NUMBER_PASSWORD)
            .maxLength(6)
            .height(44)
            .backgroundColor($r('app.color.input_background'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((value: string): void => {
              this.pinNew = value;
            })
          Text($r('app.string.privacy_pin_confirm'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.pinConfirm, placeholder: $r('app.string.privacy_pin_placeholder') })
            .type(InputType.NUMBER_PASSWORD)
            .maxLength(6)
            .height(44)
            .backgroundColor($r('app.color.input_background'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((value: string): void => {
              this.pinConfirm = value;
            })
        }
        Text(this.pinError)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .width('100%')
          .height(20)
          .maxLines(2)
        Row({ space: 8 }) {
          Button($r('app.string.action_cancel'))
            .height(44)
            .layoutWeight(1)
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              this.closePinDialog();
            })
          Button(this.pinMode === 'disable' ? $r('app.string.privacy_lock_disable_action') :
            $r('app.string.action_confirm'))
            .height(44)
            .layoutWeight(1)
            .backgroundColor(this.pinMode === 'disable' ? $r('app.color.danger') : $r('app.color.accent'))
            .fontColor($r('app.color.surface'))
            .opacity(this.lockBusy ? 0.5 : 1)
            .enabled(!this.lockBusy)
            .onClick((): void => {
              this.submitPin();
            })
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 420 })
      .padding(20)
      .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
      .shadow({ radius: this.amoled ? 0 : 20, color: '#33000000', offsetY: this.amoled ? 0 : 6 })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private privateOverlay(owner: number) {
    Column() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text($r('app.string.privacy_private_items'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text('×')
            .fontSize(24)
            .fontColor($r('app.color.text_secondary'))
            .width(44)
            .height(44)
            .textAlign(TextAlign.Center)
            .accessibilityText($r('app.string.action_close'))
            .onClick((): void => {
              this.closePrivateManager();
            })
        }
        .width('100%')
        Text($r('app.string.privacy_private_items_manage_desc'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .maxLines(3)
        if (this.privateEntries.length === 0) {
          Text($r('app.string.privacy_private_empty'))
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 20, bottom: 20 })
        } else {
          List({ space: 6 }) {
            ForEach(this.privateEntries, (entry: MediaEntry) => {
              ListItem() {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(entry.title)
                      .fontSize($r('app.float.body_font_size'))
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(formatBytes(entry.size))
                      .fontSize($r('app.float.micro_font_size'))
                      .fontColor($r('app.color.text_secondary'))
                      .width('100%')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text($r('app.string.private_unmark'))
                    .fontSize($r('app.float.caption_font_size'))
                    .fontColor($r('app.color.accent'))
                    .height(44)
                    .padding({ left: 10, right: 10 })
                    .textAlign(TextAlign.Center)
                    .onClick((): void => {
                      this.unprivateEntry(entry);
                    })
                }
                .width('100%')
                .padding({ left: 10, right: 6, top: 4, bottom: 4 })
                .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
                .borderRadius($r('app.float.radius_s'))
              }
            }, (entry: MediaEntry): string => 'private-' + entry.id)
          }
          .width('100%')
          .height(280)
          .scrollBar(BarState.Off)
        }
        Button($r('app.string.action_close'))
          .height(44)
          .width('100%')
          .onClick((): void => {
            this.closePrivateManager();
          })
      }
      .width('90%')
      .constraintSize({ maxWidth: 520 })
      .padding(20)
      .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
      .shadow({ radius: this.amoled ? 0 : 20, color: '#33000000', offsetY: this.amoled ? 0 : 6 })
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
    .onAppear((): void => {
      this.mountedPrivateOverlay = owner;
    })
    .onDisAppear((): void => {
      if (this.mountedPrivateOverlay === owner) {
        this.mountedPrivateOverlay = 0;
      }
      PrivacyWindow.releasePrivateOverlay(owner);
    })
  }

  build() {
    Stack() {
      Scroll() {
        Row() {
          Column({ space: 8 }) {
            Column({ space: 3 }) {
              Text($r('app.string.settings_title'))
                .fontSize($r('app.float.h1_font_size'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Text($r('app.string.settings_subtitle'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              Text($r('app.string.settings_scope_note'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ top: 4 })

            this.sectionTitle($r('app.string.group_appearance'))
            Column({ space: 10 }) {
              Text($r('app.string.theme_mode'))
                .fontSize($r('app.float.body_font_size'))
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                this.themeChip($r('app.string.theme_system'), ThemeMode.SYSTEM)
                this.themeChip($r('app.string.theme_light'), ThemeMode.LIGHT)
                this.themeChip($r('app.string.theme_dark'), ThemeMode.DARK)
                this.themeChip($r('app.string.theme_amoled'), ThemeMode.AMOLED)
              }
              .width('100%')
              Text($r('app.string.language_label'))
                .fontSize($r('app.float.body_font_size'))
                .fontColor($r('app.color.text_primary'))
                .width('100%')
                .margin({ top: 6 })
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                this.languageChip($r('app.string.language_system'), LanguageMode.SYSTEM)
                this.languageChip($r('app.string.language_zh'), LanguageMode.ZH_HANS)
                this.languageChip($r('app.string.language_zh_hant'), LanguageMode.ZH_HANT)
                this.languageChip($r('app.string.language_en'), LanguageMode.EN_US)
              }
              .width('100%')
              Text($r('app.string.language_note'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_tertiary'))
                .width('100%')
              Row({ space: 12 }) {
                this.settingRow($r('app.string.reduce_motion'), $r('app.string.reduce_motion_desc'))
                Toggle({ type: ToggleType.Switch, isOn: this.reduceMotion })
                  .selectedColor($r('app.color.accent'))
                  .onChange((value: boolean): void => {
                    this.settings.setReduceMotion(value);
                    this.reduceMotion = value;
                  })
              }
              .width('100%')
              .padding({ top: 6 })
              PerformanceSettings()
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_playback'))
            Column({ space: 4 }) {
              Row({ space: 12 }) {
                this.settingRow($r('app.string.default_speed'), $r('app.string.default_speed_desc'))
                Select(this.speedOptions())
                  .selected(this.speedIndex())
                  .value(this.speedLabel())
                  .width(112)
                  .height(44)
                  .onSelect((index: number, value: string): void => {
                    if (index >= 0 && index < SPEED_OPTIONS.length) {
                      this.settings.setDefaultSpeed(SPEED_OPTIONS[index].value);
                      this.defaultSpeed = SPEED_OPTIONS[index].value;
                    }
                  })
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.playback_completion_behavior'),
                  $r('app.string.playback_completion_behavior_desc'))
                Select(this.completionOptions())
                  .selected(Math.max(0, COMPLETION_BEHAVIORS.indexOf(this.completionBehavior)))
                  .value(completionBehaviorLabel(this.completionBehavior))
                  .width(156)
                  .height(44)
                  .accessibilityText($r('app.string.playback_completion_behavior'))
                  .onSelect((index: number): void => {
                    if (index >= 0 && index < COMPLETION_BEHAVIORS.length) {
                      this.settings.setCompletionBehavior(COMPLETION_BEHAVIORS[index]);
                    }
                  })
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.queue_retention_keep'), $r('app.string.queue_retention_keep_desc'))
                Toggle({ type: ToggleType.Switch, isOn: this.queueRetentionEnabled })
                  .selectedColor($r('app.color.accent'))
                  .enabled(!this.queueRetentionBusy)
                  .accessibilityText($r('app.string.queue_retention_keep'))
                  .accessibilityChecked(this.queueRetentionEnabled)
                  .onChange((enabled: boolean): void => { this.setQueueRetention(enabled); })
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.playback_haptics'), $r('app.string.playback_haptics_desc'))
                Toggle({ type: ToggleType.Switch, isOn: this.playbackHapticsEnabled })
                  .selectedColor($r('app.color.accent'))
                  .accessibilityText($r('app.string.playback_haptics'))
                  .accessibilityChecked(this.playbackHapticsEnabled)
                  .onChange((enabled: boolean): void => {
                    this.settings.setPlaybackHapticsEnabled(enabled);
                    this.playbackHapticsEnabled = this.settings.settings.playbackHapticsEnabled;
                  })
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.playback_sounds'), $r('app.string.playback_sounds_desc'))
                Toggle({ type: ToggleType.Switch, isOn: this.playbackSoundsEnabled })
                  .selectedColor($r('app.color.accent'))
                  .accessibilityText($r('app.string.playback_sounds'))
                  .accessibilityChecked(this.playbackSoundsEnabled)
                  .onChange((enabled: boolean): void => {
                    this.settings.setPlaybackSoundsEnabled(enabled);
                    this.playbackSoundsEnabled = this.settings.settings.playbackSoundsEnabled;
                  })
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.subtitle_settings'),
                  $r('app.string.subtitle_placeholder_desc'))
                Text($r('app.string.subtitle_status_player'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.text_secondary'))
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .textAlign(TextAlign.Center)
                  .accessibilityText($r('app.string.subtitle_status_player'))
                  .accessibilityLevel('yes')
              }
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .alignItems(VerticalAlign.Center)
              .padding({ top: 8, bottom: 8 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_storage'))
            Column({ space: 0 }) {
              Row({ space: 8 }) {
                this.settingRow($r('app.string.clear_cache'), $r('app.string.clear_cache_desc'))
                Text(this.clearing ? $r('app.string.clear_cache_running') : $r('app.string.action_clear'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.danger'))
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .textAlign(TextAlign.Center)
                  .accessibilityText($r('app.string.clear_cache'))
                  .accessibilityLevel('yes')
                  .onClick((): void => {
                    if (!this.clearing) {
                      this.confirmClearCache();
                    }
                  })
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_backup'))
            Column({ space: 0 }) {
              Row({ space: 8 }) {
                this.settingRow($r('app.string.backup_export'), $r('app.string.backup_export_desc'))
                Text(this.backupBusy ? $r('app.string.backup_busy') : $r('app.string.backup_action_export'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.accent'))
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .textAlign(TextAlign.Center)
                  .opacity(this.backupBusy ? 0.5 : 1)
                  .accessibilityText($r('app.string.backup_export'))
                  .accessibilityLevel('yes')
                  .onClick((): void => {
                    if (!this.backupBusy) {
                      this.exportBackup();
                    }
                  })
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
              Divider().color($r('app.color.divider'))
              Row({ space: 8 }) {
                this.settingRow($r('app.string.backup_restore'), $r('app.string.backup_restore_desc'))
                Text(this.backupBusy ? $r('app.string.backup_busy') : $r('app.string.backup_action_restore'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.accent'))
                  .height(44)
                  .padding({ left: 12, right: 12 })
                  .textAlign(TextAlign.Center)
                  .opacity(this.backupBusy ? 0.5 : 1)
                  .accessibilityText($r('app.string.backup_restore'))
                  .accessibilityLevel('yes')
                  .onClick((): void => {
                    if (!this.backupBusy) {
                      this.pickBackup();
                    }
                  })
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_transfer'))
            Column({ space: 0 }) {
              Row({ space: 8 }) {
                this.settingRow($r('app.string.wifi_entry'), $r('app.string.wifi_entry_desc'))
                Text('›')
                  .fontSize(20)
                  .fontColor($r('app.color.text_secondary'))
                  .width(44)
                  .height(44)
                  .textAlign(TextAlign.Center)
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
              .onClick((): void => {
                router.pushUrl({ url: 'pages/WifiTransferPage' }).catch((err: BusinessError): void => {
                  hilog.warn(DOMAIN, TAG, 'open wifi transfer failed code=%{public}d', err.code);
                });
              })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.tmdb_group'))
            Column() {
              this.infoRow($r('app.string.tmdb_settings'), '', (): void => {
                this.showTmdbSettings = true;
              })
            }
            .width('100%')
            .padding({ left: 14, right: 14 })
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_privacy'))
            this.privacySection()

            this.sectionTitle($r('app.string.group_about'))
            Column({ space: 0 }) {
              Row() {
                Text($r('app.string.about_version'))
                  .fontSize($r('app.float.body_font_size'))
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                Text(this.versionName)
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .height(44)
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.about_licenses'), '', (): void => {
                this.showLicenses = true;
              })
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.playback_diagnostics_export'), '', (): void => {
                router.pushUrl({ url: PLAYBACK_DIAGNOSTICS_PAGE }).catch((): void => {
                  promptAction.showToast({ message: $r('app.string.playback_diagnostics_open_failed') });
                });
              })
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.capability_settings_entry'),
                $r('app.string.capability_settings_entry_desc'), (): void => {
                  this.openCapability();
                })
              Divider().color($r('app.color.divider'))
              Column({ space: 8 }) {
                Image($r('app.media.tmdb_attribution'))
                  .width(90)
                  .height(12)
                  .objectFit(ImageFit.Contain)
                  .accessibilityText('TMDB')
                Text($r('app.string.tmdb_attribution'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.text_secondary'))
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ top: 12, bottom: 4 })
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            this.sectionTitle($r('app.string.group_display_test'))
            Column({ space: 8 }) {
              Text($r('app.string.orientation_test'))
                .fontSize($r('app.float.body_font_size'))
                .fontColor($r('app.color.text_primary'))
                .width('100%')
              Text($r('app.string.orientation_test_desc'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              Row({ space: 8 }) {
                Text($r('app.string.orientation_landscape'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.accent'))
                  .backgroundColor($r('app.color.chip_selected_background'))
                  .height(44)
                  .padding({ left: 16, right: 16 })
                  .borderRadius(22)
                  .textAlign(TextAlign.Center)
                  .opacity(this.orientationBusy ? 0.5 : 1)
                  .accessibilityText($r('app.string.orientation_landscape'))
                  .accessibilityLevel('yes')
                  .onClick((): void => {
                    this.setOrientation(true);
                  })
                Text($r('app.string.orientation_portrait'))
                  .fontSize($r('app.float.caption_font_size'))
                  .fontColor($r('app.color.text_secondary'))
                  .backgroundColor($r('app.color.chip_background'))
                  .height(44)
                  .padding({ left: 16, right: 16 })
                  .borderRadius(22)
                  .textAlign(TextAlign.Center)
                  .opacity(this.orientationBusy ? 0.5 : 1)
                  .accessibilityText($r('app.string.orientation_portrait'))
                  .accessibilityLevel('yes')
                  .onClick((): void => {
                    this.setOrientation(false);
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
            .borderRadius($r('app.float.radius_m'))

            Text($r('app.string.about_note'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
              .padding({ top: 4 })
            Text($r('app.string.about_build'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
            Row().height(24)
          }
          .width('100%')
          .constraintSize({ maxWidth: LayoutTokens.SETTINGS_MAX_WIDTH })
          .padding({ left: 16, right: 16, top: 12, bottom: 16 })
          .opacity(this.contentOpacity)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      if (this.showLicenses) {
        this.licensesOverlay()
      }
      if (this.showPinDialog) {
        this.pinOverlay()
      }
      if (this.showPrivate) {
        this.privateOverlay(this.privateOverlayOwner)
      }
      if (this.showTmdbSettings) {
        TmdbSettingsPanel({
          onClose: (): void => {
            this.showTmdbSettings = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0.0, 0.5], (isVisible: boolean): void => {
      if (!isVisible) {
        this.showTmdbSettings = false;
      }
    })
  }
}

/** Standalone route for tools/deep links; the shell embeds SettingsContent. */
@Entry
@Component
struct SettingsPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @State private capabilityProgress: number = CAPABILITY_RESTING;
  @State private inlineEndDirection: number = 1;
  @State private credentialActionsVisible: boolean = false;
  @StorageProp('privacy.locked') @Watch('onPrivacyStateChanged') private capabilityLocked: boolean = false;
  @StorageProp('privacy.background.seq') @Watch('finishCapabilityEarly') private capabilityBackground: number = 0;

  private capabilityStack: NavPathStack = new NavPathStack();
  private capabilityTransition: CapabilityTransition | undefined = undefined;
  private destinationSequence: number = 0;
  private credentialActionGeneration: number = 0;
  private pageVisible: boolean = false;

  onPageShow(): void {
    this.pageVisible = true;
    this.updateCredentialActionsVisibility();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.updateCredentialActionsVisibility();
    this.finishCapabilityEarly();
  }

  aboutToDisappear(): void {
    this.onPageHide();
    const transition: CapabilityTransition | undefined = this.capabilityTransition;
    if (transition !== undefined) {
      this.releaseCapabilityTransition(transition);
    }
  }

  onBackPress(): boolean {
    return this.backFromCapability();
  }

  private onPrivacyStateChanged(): void {
    this.updateCredentialActionsVisibility();
    if (this.capabilityLocked) {
      this.finishCapabilityEarly();
    }
  }

  private isSettingsRoot(): boolean {
    return this.capabilityTransition === undefined && this.capabilityStack.size() === 0;
  }

  private updateCredentialActionsVisibility(): void {
    const visible: boolean = this.pageVisible && !this.capabilityLocked && this.isSettingsRoot();
    if (this.credentialActionsVisible && !visible) {
      // A dialog callback can run before the child receives the visibility prop.
      this.credentialActionGeneration++;
    }
    this.credentialActionsVisible = visible;
  }

  private settingsCredentialActionScope(): number {
    return this.isSettingsRoot() && !this.capabilityLocked && this.mayNavigateCapability() ?
      this.credentialActionGeneration : -1;
  }

  private mayNavigateCapability(): boolean {
    return this.pageVisible && PrivacyLockService.instance().foregroundSession() >= 0 &&
      !LockNavigator.blocksExternalOpen();
  }

  private animateCapability(): boolean {
    if (SettingsRepository.instance().settings.reduceMotion) {
      return false;
    }
    if (deviceInfo.sdkApiVersion >= 23) {
      try {
        return !accessibility.isAnimationReduceEnabledSync();
      } catch (err) {
        // The application setting still applies when the system query is unavailable.
      }
    }
    return true;
  }

  private beginCapabilityTransition(operation: NavigationOperation,
    destination: CapabilityDestination): CapabilityTransition {
    const transition = new CapabilityTransition(operation, destination, this.animateCapability());
    this.capabilityTransition = transition;
    this.updateCredentialActionsVisibility();
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const language: string = context.config.language || i18n.System.getAppPreferredLanguage() ||
        i18n.System.getSystemLanguage();
      this.inlineEndDirection = i18n.isRTL(language) ? -1 : 1;
    } catch (err) {
      this.inlineEndDirection = 1;
    }
    // Prime the destination before the stack operation can build its first frame.
    if (transition.animated) {
      this.capabilityProgress = operation === NavigationOperation.PUSH ? 0 : 1;
    }
    return transition;
  }

  private openCapability(): void {
    if (!this.isSettingsRoot() || !this.mayNavigateCapability()) {
      return;
    }
    const destination = new CapabilityDestination(++this.destinationSequence);
    const transition: CapabilityTransition = this.beginCapabilityTransition(NavigationOperation.PUSH, destination);
    try {
      this.capabilityStack.pushDestination(new NavPathInfo(CAPABILITY_DESTINATION, destination),
        transition.animated).then((): void => {
        if (this.capabilityTransition !== transition) {
          return;
        }
        const current: CapabilityDestination | undefined =
          this.capabilityStack.getParamByIndex(0) as CapabilityDestination | undefined;
        if (this.capabilityStack.size() === 1 && current?.id === destination.id) {
          this.onCapabilityStackSettled(transition);
        } else {
          this.failCapabilityTransition(transition, 0);
        }
      }).catch((err: BusinessError): void => this.failCapabilityTransition(transition, err.code));
    } catch (err) {
      this.failCapabilityTransition(transition, (err as BusinessError).code);
    }
  }

  private backFromCapability(): boolean {
    if (this.capabilityTransition !== undefined) {
      return true;
    }
    if (this.capabilityStack.size() === 0) {
      return false;
    }
    if (!this.mayNavigateCapability()) {
      return true;
    }
    const destination: CapabilityDestination | undefined =
      this.capabilityStack.getParamByIndex(0) as CapabilityDestination | undefined;
    if (destination === undefined) {
      return true;
    }
    const transition: CapabilityTransition = this.beginCapabilityTransition(NavigationOperation.POP, destination);
    try {
      const removed: NavPathInfo | undefined = this.capabilityStack.pop(transition.animated);
      if (removed?.name === CAPABILITY_DESTINATION && this.capabilityStack.size() === 0) {
        this.onCapabilityStackSettled(transition);
      } else {
        this.failCapabilityTransition(transition, 0);
      }
    } catch (err) {
      this.failCapabilityTransition(transition, (err as BusinessError).code);
    }
    return true;
  }

  private onCapabilityStackSettled(transition: CapabilityTransition): void {
    transition.stackSettled = true;
    if (transition.ended || !transition.animated) {
      this.releaseCapabilityTransition(transition);
    } else if (transition.proxy === undefined) {
      // A committed stack can skip the delegate. Do not leave its Back handler busy indefinitely.
      transition.waitingForDelegate = setTimeout((): void => {
        if (this.capabilityTransition === transition && transition.proxy === undefined) {
          hilog.warn(DOMAIN, TAG, 'capability navigation animation was not available');
          this.releaseCapabilityTransition(transition);
        }
      }, CAPABILITY_TRANSITION_TIMEOUT_MS);
    }
  }

  private capabilityAnimation(from: NavContentInfo, to: NavContentInfo,
    operation: NavigationOperation): NavigationAnimatedTransition | undefined {
    const transition: CapabilityTransition | undefined = this.capabilityTransition;
    if (transition === undefined || !transition.animated || transition.operation !== operation) {
      return undefined;
    }
    const push: boolean = operation === NavigationOperation.PUSH;
    const base: NavContentInfo = push ? from : to;
    const detail: NavContentInfo = push ? to : from;
    const destination: CapabilityDestination | undefined = detail.param as CapabilityDestination | undefined;
    if (base.index !== -1 || detail.index !== 0 || detail.name !== CAPABILITY_DESTINATION ||
      destination?.id !== transition.destination.id) {
      return undefined;
    }
    const animation: NavigationAnimatedTransition = {
      timeout: CAPABILITY_TRANSITION_TIMEOUT_MS,
      transition: (proxy: NavigationTransitionProxy): void => this.runCapabilityAnimation(transition, proxy),
      onTransitionEnd: (_success: boolean): void => this.onCapabilityAnimationEnded(transition)
    };
    return animation;
  }

  private runCapabilityAnimation(transition: CapabilityTransition, proxy: NavigationTransitionProxy): void {
    if (transition.ended || transition.proxy !== undefined) {
      return;
    }
    transition.proxy = proxy;
    if (this.capabilityTransition !== transition) {
      proxy.finishTransition();
      return;
    }
    clearTimeout(transition.waitingForDelegate);
    if (transition.finishEarly || !this.mayNavigateCapability()) {
      this.finishCapabilityAnimation(transition);
      return;
    }
    const push: boolean = transition.operation === NavigationOperation.PUSH;
    try {
      const curve: curves.ICurve = push ? curves.cubicBezierCurve(0.2, 0, 0, 1) :
        curves.cubicBezierCurve(0.4, 0, 1, 1);
      const options: AnimatorOptions = {
        duration: push ? CAPABILITY_PUSH_MS : CAPABILITY_POP_MS,
        easing: 'linear',
        delay: 0,
        fill: 'none',
        direction: 'normal',
        iterations: 1,
        begin: 0,
        end: 1
      };
      const animator: AnimatorResult = this.getUIContext().createAnimator(options);
      transition.animator = animator;
      animator.onFrame = (position: number): void => {
        if (this.capabilityTransition === transition && !transition.finishSent) {
          const progress: number = curve.interpolate(position);
          this.capabilityProgress = push ? progress : 1 - progress;
        }
      };
      animator.onFinish = (): void => {
        transition.animator = undefined;
        this.finishCapabilityAnimation(transition);
      };
      animator.play();
    } catch (err) {
      this.finishCapabilityAnimation(transition);
    }
  }

  private finishCapabilityEarly(): void {
    const transition: CapabilityTransition | undefined = this.capabilityTransition;
    if (transition !== undefined && transition.animated) {
      transition.finishEarly = true;
      this.finishCapabilityAnimation(transition);
    }
  }

  private finishCapabilityAnimation(transition: CapabilityTransition): void {
    if (this.capabilityTransition !== transition || transition.finishSent || transition.ended ||
      transition.proxy === undefined) {
      return;
    }
    transition.finishSent = true;
    this.capabilityProgress = transition.operation === NavigationOperation.PUSH ? 1 : 0;
    this.stopCapabilityAnimator(transition);
    transition.proxy.finishTransition();
  }

  private onCapabilityAnimationEnded(transition: CapabilityTransition): void {
    if (this.capabilityTransition !== transition) {
      return;
    }
    transition.ended = true;
    this.capabilityProgress = CAPABILITY_RESTING;
    this.stopCapabilityAnimator(transition);
    if (transition.stackSettled) {
      this.releaseCapabilityTransition(transition);
    }
  }

  private stopCapabilityAnimator(transition: CapabilityTransition): void {
    const animator: AnimatorResult | undefined = transition.animator;
    transition.animator = undefined;
    animator?.finish();
  }

  private releaseCapabilityTransition(transition: CapabilityTransition): void {
    if (this.capabilityTransition === transition) {
      this.capabilityTransition = undefined;
      this.capabilityProgress = CAPABILITY_RESTING;
      clearTimeout(transition.waitingForDelegate);
      this.updateCredentialActionsVisibility();
    }
  }

  private failCapabilityTransition(transition: CapabilityTransition, code: number): void {
    if (this.capabilityTransition !== transition) {
      return;
    }
    this.finishCapabilityAnimation(transition);
    this.releaseCapabilityTransition(transition);
    hilog.warn(DOMAIN, TAG, 'capability navigation failed code=%{public}d', code);
    if (this.mayNavigateCapability()) {
      promptAction.showToast({ message: $r('app.string.capability_navigation_failed'), duration: 2000 });
    }
  }

  @Builder
  private buildCapabilityDestination(name: string) {
    if (name === CAPABILITY_DESTINATION) {
      NavDestination() {
        CapabilityContent({
          onBack: (): void => {
            this.backFromCapability();
          },
          rightToLeft: this.inlineEndDirection < 0
        })
      }
      .hideTitleBar(true)
      .translate({
        x: this.capabilityProgress < 0 ? '0%' :
          ((1 - this.capabilityProgress) * this.inlineEndDirection * 100).toString() + '%'
      })
      .opacity(this.capabilityProgress < 0 ? 1 : 0.96 + 0.04 * this.capabilityProgress)
      .onBackPressed((): boolean => this.backFromCapability())
    }
  }

  build() {
    Navigation(this.capabilityStack) {
      Column() {
        SettingsContent({
          credentialActionsVisible: this.credentialActionsVisible,
          credentialActionScope: (): number => this.settingsCredentialActionScope(),
          onOpenCapability: (): void => this.openCapability(),
          canOpenSensitiveOverlay: (): boolean => this.isSettingsRoot()
        })
      }
      .width('100%')
      .height('100%')
      .translate({
        x: (-Math.max(0, this.capabilityProgress) * this.inlineEndDirection * 25).toString() + '%'
      })
      .opacity(1 - 0.1 * Math.max(0, this.capabilityProgress))
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .navDestination(this.buildCapabilityDestination)
    .customNavContentTransition((from: NavContentInfo, to: NavContentInfo,
      operation: NavigationOperation): NavigationAnimatedTransition | undefined => {
      return this.capabilityAnimation(from, to, operation);
    })
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
    .clip(true)
    .onSizeChange((oldSize: SizeOptions, size: SizeOptions): void => {
      if (oldSize.width !== 0 && oldSize.height !== 0 &&
        (oldSize.width !== size.width || oldSize.height !== size.height)) {
        this.finishCapabilityEarly();
      }
    })
  }
}
