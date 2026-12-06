import { common, bundleManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { LengthMetrics, promptAction, router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibraryRepository, MediaEntry } from '../data/LibraryRepository';
import { NetworkRepository } from '../data/NetworkRepository';
import { CompletionBehavior, LanguageMode, SettingsRepository, ThemeMode } from '../data/SettingsRepository';
import { TmdbSettingsPanel } from '../features/library/TmdbPanels';
import { PrivacyLockService, PinSetupResult } from '../features/privacy/PrivacyLockService';
import { NetworkConsentMode, PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { CredentialStore, WebDavForgetResult } from '../features/network/CredentialStore';
import { WebDavServerRecord } from '../features/network/NetworkTypes';
import { CacheClearResult, CacheService } from '../features/settings/CacheService';
import { BackupService } from '../features/backup/BackupService';
import { BackupDocument, BackupExportResult, BackupFailure } from '../features/backup/BackupTypes';
import { PerformanceSettings } from '../features/settings/PerformanceSettings';
import {
  COMPLETION_BEHAVIORS, completionBehaviorLabel, formatBytes, LICENSE_ENTRIES, LicenseEntry,
  SPEED_OPTIONS, SpeedOption, speedIndexFor, speedLabelFor
} from '../features/settings/SettingsCatalog';
import { LayoutTokens, MotionTokens } from '../theme/Tokens';
import { PLAYBACK_DIAGNOSTICS_PAGE } from '../features/player/PlaybackDiagnosticExport';

const DOMAIN: number = 0x0000;
const TAG: string = 'SettingsPage';

const PIN_ERR_RES: Map<string, Resource> = new Map<string, Resource>([
  ['pin_interrupted', $r('app.string.privacy_pin_interrupted')], ['pin_invalid', $r('app.string.privacy_pin_invalid')],
  ['pin_mismatch', $r('app.string.privacy_pin_mismatch')], ['pin_wrong', $r('app.string.privacy_pin_wrong_old')],
  ['pin_locked', $r('app.string.privacy_pin_locked')], ['pin_save', $r('app.string.privacy_pin_save_failed')]
]);
const BACKUP_ERR_RES: Map<string, Resource> = new Map<string, Resource>([
  ['picker', $r('app.string.backup_picker_failed')], ['parse', $r('app.string.backup_parse_failed')],
  ['version', $r('app.string.backup_version_failed')], ['size', $r('app.string.backup_size_failed')],
  ['read', $r('app.string.backup_read_failed')], ['write', $r('app.string.backup_write_failed')],
  ['restore', $r('app.string.backup_restore_failed')], ['recovery', $r('app.string.backup_recovery_failed')],
  ['empty', $r('app.string.backup_restore_empty')]
]);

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
  @State private contentOpacity: number = 1;
  @State private lockEnabled: boolean = false;
  @State private lockBusy: boolean = false;
  @State private showPinDialog: boolean = false;
  @State private pinMode: string = 'set';
  @State private pinOld: string = '';
  @State private pinNew: string = '';
  @State private pinConfirm: string = '';
  @State private pinError: Resource | string = '';
  @State private networkBusy: boolean = false;
  @State private forgetBusy: boolean = false;
  @StorageProp('privacy.network.mode') networkMode: number = NetworkConsentMode.UNDECIDED;
  @StorageProp('privacy.network.saved') networkSaved: boolean = true;
  @StorageLink('privacy.background.seq') @Watch('onPrivacyBackground') backgroundSeq: number = 0;

  private settings: SettingsRepository = SettingsRepository.instance();
  private privacyLock: PrivacyLockService = PrivacyLockService.instance();
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private backup: BackupService = BackupService.instance();
  private pendingRestore: BackupDocument | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private settingsListener: (() => void) | undefined = undefined;
  private forgetConfirmation: number = 0;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.context = ctx;
    this.settings.initSync(ctx); this.privacyLock.initSync(ctx); this.consent.initSync(ctx);
    const l = (): void => { this.refreshSettings(); };
    this.settingsListener = l; this.settings.addListener(l);
    this.refreshSettings(); this.lockEnabled = this.privacyLock.isEnabled();
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName.length > 0) { this.versionName = info.versionName; }
    } catch (_err) {}
    if (this.onOpenCapability === undefined && !this.settings.settings.reduceMotion) {
      this.contentOpacity = 0;
      animateTo({ duration: MotionTokens.NORMAL, curve: Curve.EaseOut }, (): void => { this.contentOpacity = 1; });
    }
  }

  aboutToDisappear(): void {
    this.invalidateForgetConfirmation();
    if (this.settingsListener !== undefined) { this.settings.removeListener(this.settingsListener); }
    this.settingsListener = undefined; this.closePinDialog(); this.showTmdbSettings = false; this.context = undefined;
  }

  onPrivacyBackground(): void { this.invalidateForgetConfirmation(); this.showTmdbSettings = false; this.closePinDialog(); }
  invalidateForgetConfirmation(): void { this.forgetConfirmation++; }
  private surfaceColor(): Resource { return this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'); }
  private toast(msg: Resource | string): void { promptAction.showToast({ message: msg, duration: 2000 }); }

  private openPinDialog(mode: string): void {
    if (this.canOpenSensitiveOverlay?.() === false) { return; }
    this.pinMode = mode; this.pinOld = ''; this.pinNew = ''; this.pinConfirm = ''; this.pinError = ''; this.showPinDialog = true;
  }
  private closePinDialog(): void {
    this.showPinDialog = false; this.pinOld = ''; this.pinNew = ''; this.pinConfirm = ''; this.pinError = '';
    this.lockEnabled = this.privacyLock.isEnabled();
  }

  private async submitPin(): Promise<void> {
    if (this.lockBusy) { return; }
    this.pinError = '';
    if (this.pinMode !== 'disable') {
      if (!PrivacyLockService.isValidPin(this.pinNew)) { this.pinError = $r('app.string.privacy_pin_invalid'); return; }
      if (this.pinNew !== this.pinConfirm) { this.pinError = $r('app.string.privacy_pin_mismatch'); return; }
    }
    if (this.pinMode !== 'set' && this.pinOld.length === 0) { this.pinError = $r('app.string.privacy_pin_enter_old'); return; }
    const session: number = this.privacyLock.foregroundSession();
    const wasDisable: boolean = this.pinMode === 'disable';
    this.lockBusy = true;
    const r: PinSetupResult = this.pinMode === 'set' ? await this.privacyLock.setPin(this.pinNew) :
      (this.pinMode === 'change' ? await this.privacyLock.changePin(this.pinOld, this.pinNew) : await this.privacyLock.disable(this.pinOld));
    this.lockBusy = false; this.lockEnabled = this.privacyLock.isEnabled();
    if (!this.showPinDialog || session !== this.privacyLock.foregroundSession()) { return; }
    if (!r.ok) { this.pinError = PIN_ERR_RES.get(r.error) ?? $r('app.string.privacy_pin_crypto'); return; }
    this.closePinDialog();
    this.toast(wasDisable ? $r('app.string.privacy_lock_disabled_toast') : $r('app.string.privacy_lock_saved_toast'));
  }

  private refreshSettings(): void {
    const s = this.settings.settings;
    this.themeMode = s.themeMode; this.language = s.language; this.defaultSpeed = s.defaultSpeed;
    this.completionBehavior = s.completionBehavior; this.reduceMotion = s.reduceMotion;
    this.playbackHapticsEnabled = s.playbackHapticsEnabled; this.playbackSoundsEnabled = s.playbackSoundsEnabled;
  }

  private openCapability(): void {
    if (this.onOpenCapability !== undefined) {
      if (!this.showPinDialog && !this.showLicenses && !this.showTmdbSettings) { this.onOpenCapability(); }
      return;
    }
    router.pushUrl({ url: 'pages/CapabilityPage' }).catch((): void => {});
  }

  private async saveNetworkChoice(allowed: boolean): Promise<void> {
    const ctx: common.UIAbilityContext | undefined = this.context;
    if (this.networkBusy || this.privacyLock.foregroundSession() < 0 || ctx === undefined) { return; }
    this.consent.initSync(ctx); this.networkBusy = true;
    const saved: boolean = await this.consent.setNetworkAllowed(allowed);
    this.networkBusy = false;
    if (!saved && this.context === ctx) { this.toast($r('app.string.privacy_network_save_failed')); }
  }

  private changeNetworkAccess(): void {
    if (this.networkMode === NetworkConsentMode.NETWORK) { this.saveNetworkChoice(false); return; }
    AlertDialog.show({
      title: $r('app.string.privacy_network_title'), message: $r('app.string.privacy_network_disclosure'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.privacy_network_allow'), action: (): void => { this.saveNetworkChoice(true); } }
    });
  }

  private confirmForgetWebDav(): void {
    const ctx: common.UIAbilityContext | undefined = this.context;
    const session: number = this.privacyLock.foregroundSession();
    const scope: number | undefined = this.credentialActionScope?.();
    if (ctx === undefined || !this.credentialActionsVisible || this.forgetBusy || session < 0 || (scope !== undefined && scope < 0)) { return; }
    const repo: NetworkRepository = NetworkRepository.instance();
    repo.initSync(ctx);
    const ids: string[] = Array.from(new Set<string>(repo.servers().map((r: WebDavServerRecord): string => r.id).filter((id: string): boolean => id.length > 0)));
    const complete: boolean = repo.hasLoadedWebDavConfiguration();
    if (ids.length === 0) {
      this.toast(complete ? $r('app.string.privacy_webdav_clear_empty') : $r('app.string.privacy_webdav_clear_unavailable')); return;
    }
    const conf: number = ++this.forgetConfirmation;
    const sameSession = (): boolean => this.privacyLock.foregroundSession() === session;
    const canReport = (): boolean => this.context === ctx && this.credentialActionsVisible && sameSession() &&
      this.credentialActionScope?.() === scope && this.forgetConfirmation === conf;
    AlertDialog.show({
      title: $r('app.string.privacy_webdav_clear_action'),
      message: complete ? $r('app.string.privacy_webdav_clear_body', ids.length.toString()) : $r('app.string.privacy_webdav_clear_visible', ids.length.toString()),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => { if (canReport()) { this.invalidateForgetConfirmation(); } } },
      secondaryButton: {
        value: $r('app.string.network_webdav_forget_action'), fontColor: $r('app.color.danger'),
        action: (): void => { void this.forgetWebDav(ids, sameSession, canReport); }
      }
    });
  }

  private async forgetWebDav(ids: string[], sameSession: () => boolean, canReport: () => boolean): Promise<void> {
    if (this.forgetBusy || !canReport()) { return; }
    this.forgetBusy = true;
    try {
      const res: WebDavForgetResult[] = await CredentialStore.instance().forgetWebDavBatch(ids, sameSession);
      if (canReport()) {
        const cleared: number = res.filter((r: WebDavForgetResult): boolean => r === WebDavForgetResult.CLEARED).length;
        const skipped: number = res.filter((r: WebDavForgetResult): boolean => r === WebDavForgetResult.SKIPPED).length;
        this.toast($r('app.string.privacy_webdav_clear_result', cleared.toString(), (res.length - cleared - skipped).toString(), skipped.toString()));
      }
    } finally { if (canReport()) { this.invalidateForgetConfirmation(); } this.forgetBusy = false; }
  }

  private resourceText(res: Resource): string {
    try { return (getContext(this) as common.UIAbilityContext).resourceManager.getStringSync(res.id); } catch (_err) { return ''; }
  }

  private async exportBackup(): Promise<void> {
    const ctx: common.UIAbilityContext | undefined = this.context;
    if (ctx === undefined || this.backupBusy) { return; }
    this.backupBusy = true;
    try {
      const r: BackupExportResult | undefined = await this.backup.exportBackup(ctx);
      this.toast(r === undefined ? $r('app.string.backup_export_cancel') :
        this.resourceText($r('app.string.backup_export_done')) + ' · ' + r.itemCount + ' / ' + r.playlistCount + ' · ' + formatBytes(r.bytes));
    } catch (err) { this.toast(BACKUP_ERR_RES.get(err instanceof BackupFailure ? err.key : 'write') ?? $r('app.string.backup_export_failed')); }
    finally { this.backupBusy = false; }
  }

  private async pickBackup(): Promise<void> {
    const ctx: common.UIAbilityContext | undefined = this.context;
    if (ctx === undefined || this.backupBusy) { return; }
    this.backupBusy = true;
    try {
      const doc: BackupDocument | undefined = await this.backup.pickBackup(ctx);
      if (doc === undefined) { this.toast($r('app.string.backup_restore_cancel')); return; }
      if (!this.backup.hasRestoreChanges(doc)) { this.toast($r('app.string.backup_restore_empty')); return; }
      this.pendingRestore = doc; this.restoreItemCount = doc.items.length; this.restorePlaylistCount = doc.playlists.length;
      if (doc.items.length === 0 && doc.playlists.length === 0) {
        AlertDialog.show({
          title: $r('app.string.backup_restore_title'), message: $r('app.string.backup_restore_settings_only'),
          primaryButton: { value: $r('app.string.action_cancel'), action: (): void => { this.pendingRestore = undefined; } },
          secondaryButton: { value: $r('app.string.backup_action_restore'), action: (): void => { this.applyRestore('merge'); } }
        });
      } else {
        const body: string = this.resourceText($r('app.string.backup_restore_body'))
          .replace('%s', this.restoreItemCount.toString()).replace('%s', this.restorePlaylistCount.toString());
        AlertDialog.show({
          title: $r('app.string.backup_restore_title'), message: body,
          primaryButton: { value: $r('app.string.backup_merge'), action: (): void => { this.applyRestore('merge'); } },
          secondaryButton: { value: $r('app.string.backup_overwrite'), fontColor: $r('app.color.danger'), action: (): void => { this.applyRestore('overwrite'); } }
        });
      }
    } catch (err) { this.toast(BACKUP_ERR_RES.get(err instanceof BackupFailure ? err.key : 'read') ?? $r('app.string.backup_export_failed')); }
    finally { this.backupBusy = false; }
  }

  private async applyRestore(mode: string): Promise<void> {
    const doc: BackupDocument | undefined = this.pendingRestore;
    if (doc === undefined || this.backupBusy) { return; }
    this.backupBusy = true;
    try {
      await this.backup.applyBackup(doc, mode);
      this.pendingRestore = undefined; this.toast($r('app.string.backup_restore_done')); this.refreshSettings();
    } catch (err) { this.toast(BACKUP_ERR_RES.get(err instanceof BackupFailure ? err.key : 'restore') ?? $r('app.string.backup_export_failed')); }
    finally { this.backupBusy = false; }
  }

  private confirmClearCache(): void {
    AlertDialog.show({
      title: $r('app.string.clear_cache_confirm_title'), message: $r('app.string.clear_cache_confirm_body'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.action_clear'), fontColor: $r('app.color.danger'), action: (): void => { void this.clearCache(); } }
    });
  }

  private async clearCache(): Promise<void> {
    const ctx: common.UIAbilityContext | undefined = this.context;
    if (ctx === undefined || this.clearing) { return; }
    this.clearing = true;
    try {
      const repo: LibraryRepository = LibraryRepository.instance();
      let hist: number = 0;
      try {
        await repo.init(ctx);
        for (const it of repo.items()) { if (it.lastPlayed > 0) { hist++; } }
        repo.clearHistory();
      } catch (_err) {}
      const r: CacheClearResult = await CacheService.clearHistoryCache(ctx);
      r.historyEntries = hist;
      this.toast(r.removed === 0 && r.historyEntries === 0 ? $r('app.string.clear_cache_empty') :
        (r.bytes > 0 ? $r('app.string.clear_cache_size', formatBytes(r.bytes)) : $r('app.string.clear_cache_done')));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'clear cache failed code=%{public}d', (err as BusinessError).code);
      this.toast($r('app.string.clear_cache_failed'));
    } finally { this.clearing = false; }
  }

  private async changeThemeMode(mode: string): Promise<void> {
    const ctx: common.UIAbilityContext | undefined = this.context;
    if (!await this.settings.setThemeMode(mode) && ctx !== undefined && this.context === ctx) { this.toast($r('app.string.theme_save_failed')); }
  }

  private async changeLanguage(mode: LanguageMode): Promise<void> {
    if (this.languageBusy || this.language === mode) { return; }
    const listener: (() => void) | undefined = this.settingsListener;
    this.languageBusy = true;
    try {
      const saved: boolean = await this.settings.setLanguage(mode);
      if (this.settingsListener !== listener) { return; }
      if (!saved) { this.toast($r('app.string.toast_language_change_failed')); }
      else if (mode === LanguageMode.SYSTEM) { this.toast($r('app.string.toast_language_restart')); }
    } finally { this.languageBusy = false; }
  }

  @Builder private sectionTitle(title: Resource) {
    Text(title).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_tertiary')).fontWeight(FontWeight.Medium).width('100%').margin({ top: 10, bottom: 2 })
  }
  @Builder private themeChip(label: Resource, mode: string) {
    Text(label).fontSize($r('app.float.caption_font_size')).height(44).padding({ left: 14, right: 14 }).borderRadius(22).textAlign(TextAlign.Center)
      .accessibilityText(label).accessibilityLevel('yes')
      .fontColor(this.themeMode === mode ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.themeMode === mode ? $r('app.color.chip_selected_background') : $r('app.color.chip_background'))
      .onClick((): void => { void this.changeThemeMode(mode); })
  }
  @Builder private languageChip(label: Resource, mode: LanguageMode) {
    Button(label, { type: ButtonType.Capsule }).fontSize($r('app.float.caption_font_size')).height(44).padding({ left: 14, right: 14 }).borderRadius(22)
      .enabled(!this.languageBusy).accessibilityText(label).accessibilitySelected(this.language === mode)
      .fontColor(this.language === mode ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.language === mode ? $r('app.color.chip_selected_background') : $r('app.color.chip_background'))
      .onClick((): void => { this.changeLanguage(mode); })
  }
  @Builder private settingRow(title: Resource, description: Resource) {
    Column({ space: 2 }) {
      Text(title).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%')
      Text(description).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }
  @Builder private toggleRow(title: Resource, desc: Resource, isOn: boolean, onChange: (v: boolean) => void) {
    Row({ space: 12 }) {
      this.settingRow(title, desc)
      Toggle({ type: ToggleType.Switch, isOn: isOn }).selectedColor($r('app.color.accent')).accessibilityText(title).accessibilityChecked(isOn).onChange(onChange)
    }.width('100%').constraintSize({ minHeight: 44 }).padding({ top: 6, bottom: 6 })
  }
  @Builder private actionRow(title: Resource, desc: Resource, actionLabel: Resource, color: Resource, disabled: boolean, action: () => void) {
    Row({ space: 8 }) {
      this.settingRow(title, desc)
      Text(actionLabel).fontSize($r('app.float.caption_font_size')).fontColor(color).height(44).padding({ left: 12, right: 12 })
        .textAlign(TextAlign.Center).opacity(disabled ? 0.5 : 1).accessibilityText(title).accessibilityLevel('yes')
        .onClick((): void => { if (!disabled) { action(); } })
    }.width('100%').padding({ top: 4, bottom: 4 })
  }
  @Builder private infoRow(title: Resource, value: Resource | string, action: () => void) {
    Row({ space: 8 }) {
      Text(title).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).layoutWeight(1)
      Text(value).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('›').fontSize(20).fontColor($r('app.color.text_tertiary'))
    }.width('100%').height(52).onClick(action)
  }
  @Builder private pinInput(label: Resource, value: string, onChange: (v: string) => void) {
    Text(label).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
    TextInput({ text: value, placeholder: $r('app.string.privacy_pin_placeholder') }).type(InputType.NUMBER_PASSWORD).maxLength(6).height(44)
      .backgroundColor($r('app.color.input_background')).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_tertiary')).onChange(onChange)
  }

  @Builder private licensesOverlay() {
    Column() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text($r('app.string.about_licenses_title')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text('×').fontSize(24).fontColor($r('app.color.text_secondary')).width(44).height(44).textAlign(TextAlign.Center)
            .accessibilityText($r('app.string.a11y_close_licenses')).accessibilityLevel('yes').onClick((): void => { this.showLicenses = false; })
        }.width('100%')
        Scroll() {
          Column({ space: 12 }) {
            ForEach(LICENSE_ENTRIES, (e: LicenseEntry) => {
              Column({ space: 2 }) {
                Text(e.name + ' ' + e.version).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%')
                Text(e.license).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
              }.width('100%').padding({ top: 6, bottom: 6 })
            }, (e: LicenseEntry) => e.name)
            Divider().color($r('app.color.divider'))
            Text($r('app.string.about_licenses_gate')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
          }.width('100%')
        }.layoutWeight(1).scrollBar(BarState.Auto)
        Button($r('app.string.action_close')).height(44).width('100%').onClick((): void => { this.showLicenses = false; })
      }.width('90%').height('78%').constraintSize({ maxWidth: 560 }).padding(20)
        .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
        .borderRadius($r('app.float.radius_l')).border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
    }.width('100%').height('100%').padding(16).backgroundColor($r('app.color.scrim')).justifyContent(FlexAlign.Center)
  }

  @Builder private pinOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text(this.pinMode === 'set' ? $r('app.string.privacy_pin_set_title') :
          (this.pinMode === 'change' ? $r('app.string.privacy_pin_change_title') : $r('app.string.privacy_pin_disable_title')))
          .fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
        if (this.pinMode !== 'set') { this.pinInput($r('app.string.privacy_pin_old'), this.pinOld, (v: string): void => { this.pinOld = v; }) }
        if (this.pinMode !== 'disable') {
          this.pinInput($r('app.string.privacy_pin_new'), this.pinNew, (v: string): void => { this.pinNew = v; })
          this.pinInput($r('app.string.privacy_pin_confirm'), this.pinConfirm, (v: string): void => { this.pinConfirm = v; })
        }
        Text(this.pinError).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.danger')).width('100%').height(20).maxLines(2)
        Row({ space: 8 }) {
          Button($r('app.string.action_cancel')).height(44).layoutWeight(1).backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary')).onClick((): void => { this.closePinDialog(); })
          Button(this.pinMode === 'disable' ? $r('app.string.privacy_lock_disable_action') : $r('app.string.action_confirm'))
            .height(44).layoutWeight(1).fontColor($r('app.color.surface'))
            .backgroundColor(this.pinMode === 'disable' ? $r('app.color.danger') : $r('app.color.accent'))
            .opacity(this.lockBusy ? 0.5 : 1).enabled(!this.lockBusy).onClick((): void => { this.submitPin(); })
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 420 }).padding(20)
        .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
        .borderRadius($r('app.float.radius_l')).border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
    }.width('100%').height('100%').padding(24).backgroundColor($r('app.color.scrim')).justifyContent(FlexAlign.Center)
  }

  build() {
    Stack() {
      Scroll() {
        Row() {
          Column({ space: 8 }) {
            Column({ space: 3 }) {
              Text($r('app.string.settings_title')).fontSize($r('app.float.h1_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
              Text($r('app.string.settings_subtitle')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
              Text($r('app.string.settings_scope_note')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').padding({ top: 4 })

            this.sectionTitle($r('app.string.group_appearance'))
            Column({ space: 10 }) {
              Text($r('app.string.theme_mode')).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                this.themeChip($r('app.string.theme_system'), ThemeMode.SYSTEM)
                this.themeChip($r('app.string.theme_light'), ThemeMode.LIGHT)
                this.themeChip($r('app.string.theme_dark'), ThemeMode.DARK)
                this.themeChip($r('app.string.theme_amoled'), ThemeMode.AMOLED)
              }.width('100%')
              Text($r('app.string.language_label')).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%').margin({ top: 6 })
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                this.languageChip($r('app.string.language_system'), LanguageMode.SYSTEM)
                this.languageChip($r('app.string.language_zh'), LanguageMode.ZH_HANS)
                this.languageChip($r('app.string.language_zh_hant'), LanguageMode.ZH_HANT)
                this.languageChip($r('app.string.language_en'), LanguageMode.EN_US)
              }.width('100%')
              Text($r('app.string.language_note')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
              this.toggleRow($r('app.string.reduce_motion'), $r('app.string.reduce_motion_desc'), this.reduceMotion,
                (v: boolean): void => { this.settings.setReduceMotion(v); this.reduceMotion = v; })
              PerformanceSettings()
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_playback'))
            Column({ space: 4 }) {
              Row({ space: 12 }) {
                this.settingRow($r('app.string.default_speed'), $r('app.string.default_speed_desc'))
                Select(SPEED_OPTIONS.map((o: SpeedOption): SelectOption => ({ value: o.label })))
                  .selected(speedIndexFor(this.defaultSpeed)).value(speedLabelFor(this.defaultSpeed)).width(112).height(44)
                  .onSelect((i: number): void => {
                    if (i >= 0 && i < SPEED_OPTIONS.length) { this.settings.setDefaultSpeed(SPEED_OPTIONS[i].value); this.defaultSpeed = SPEED_OPTIONS[i].value; }
                  })
              }.width('100%').padding({ top: 8, bottom: 8 })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.playback_completion_behavior'), $r('app.string.playback_completion_behavior_desc'))
                Select(COMPLETION_BEHAVIORS.map((b: CompletionBehavior): SelectOption => ({ value: completionBehaviorLabel(b) })))
                  .selected(Math.max(0, COMPLETION_BEHAVIORS.indexOf(this.completionBehavior)))
                  .value(completionBehaviorLabel(this.completionBehavior)).width(156).height(44)
                  .accessibilityText($r('app.string.playback_completion_behavior'))
                  .onSelect((i: number): void => { if (i >= 0 && i < COMPLETION_BEHAVIORS.length) { this.settings.setCompletionBehavior(COMPLETION_BEHAVIORS[i]); } })
              }.width('100%').padding({ top: 8, bottom: 8 })
              this.toggleRow($r('app.string.playback_haptics'), $r('app.string.playback_haptics_desc'), this.playbackHapticsEnabled,
                (v: boolean): void => { this.settings.setPlaybackHapticsEnabled(v); this.playbackHapticsEnabled = this.settings.settings.playbackHapticsEnabled; })
              this.toggleRow($r('app.string.playback_sounds'), $r('app.string.playback_sounds_desc'), this.playbackSoundsEnabled,
                (v: boolean): void => { this.settings.setPlaybackSoundsEnabled(v); this.playbackSoundsEnabled = this.settings.settings.playbackSoundsEnabled; })
              Row({ space: 12 }) {
                this.settingRow($r('app.string.subtitle_settings'), $r('app.string.subtitle_placeholder_desc'))
                Text($r('app.string.subtitle_status_player')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
                  .height(44).padding({ left: 12, right: 12 }).textAlign(TextAlign.Center).accessibilityText($r('app.string.subtitle_status_player')).accessibilityLevel('yes')
              }.width('100%').constraintSize({ minHeight: 44 }).padding({ top: 8, bottom: 8 })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_storage'))
            Column() {
              this.actionRow($r('app.string.clear_cache'), $r('app.string.clear_cache_desc'),
                this.clearing ? $r('app.string.clear_cache_running') : $r('app.string.action_clear'),
                $r('app.color.danger'), this.clearing, (): void => { this.confirmClearCache(); })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_backup'))
            Column() {
              this.actionRow($r('app.string.backup_export'), $r('app.string.backup_export_desc'),
                this.backupBusy ? $r('app.string.backup_busy') : $r('app.string.backup_action_export'),
                $r('app.color.accent'), this.backupBusy, (): void => { this.exportBackup(); })
              Divider().color($r('app.color.divider'))
              this.actionRow($r('app.string.backup_restore'), $r('app.string.backup_restore_desc'),
                this.backupBusy ? $r('app.string.backup_busy') : $r('app.string.backup_action_restore'),
                $r('app.color.accent'), this.backupBusy, (): void => { this.pickBackup(); })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_transfer'))
            Column() {
              Row({ space: 8 }) {
                this.settingRow($r('app.string.wifi_entry'), $r('app.string.wifi_entry_desc'))
                Text('›').fontSize(20).fontColor($r('app.color.text_secondary')).width(44).height(44).textAlign(TextAlign.Center)
              }.width('100%').padding({ top: 4, bottom: 4 }).onClick((): void => { router.pushUrl({ url: 'pages/WifiTransferPage' }).catch((): void => {}); })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.tmdb_group'))
            Column() { this.infoRow($r('app.string.tmdb_settings'), '', (): void => { this.showTmdbSettings = true; }) }
              .width('100%').padding({ left: 14, right: 14 }).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_privacy'))
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                this.settingRow($r('app.string.privacy_network_title'),
                  this.networkMode === NetworkConsentMode.NETWORK ? $r('app.string.privacy_network_on') : $r('app.string.privacy_network_off'))
                Button(this.networkMode === NetworkConsentMode.NETWORK ? $r('app.string.privacy_network_disable') : $r('app.string.network_enable'))
                  .height(44).fontSize($r('app.float.caption_font_size')).enabled(!this.networkBusy).onClick((): void => { this.changeNetworkAccess(); })
              }.width('100%')
              if (this.networkMode === NetworkConsentMode.LOCAL && !this.networkSaved && !this.networkBusy) {
                Text($r('app.string.privacy_network_save_failed')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
                Button($r('app.string.action_retry')).height(44).onClick((): void => { this.saveNetworkChoice(false); })
              }
              Button($r('app.string.privacy_webdav_clear_action')).height(44).enabled(this.credentialActionsVisible && !this.forgetBusy)
                .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.confirmForgetWebDav(); })
              Divider().color($r('app.color.divider'))
              this.toggleRow($r('app.string.privacy_app_lock'), $r('app.string.privacy_app_lock_desc'), this.lockEnabled, (v: boolean): void => {
                if (v && !this.lockEnabled) { this.openPinDialog('set'); }
                else if (!v && this.lockEnabled) { this.openPinDialog('disable'); }
                else { this.lockEnabled = this.privacyLock.isEnabled(); }
              })
              if (this.lockEnabled) {
                Divider().color($r('app.color.divider'))
                this.infoRow($r('app.string.privacy_change_pin'), '', (): void => { this.openPinDialog('change'); })
              }
              Text(this.lockEnabled ? $r('app.string.privacy_lock_status_on') : $r('app.string.privacy_lock_status_off'))
                .fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(3)
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            this.sectionTitle($r('app.string.group_about'))
            Column() {
              Row() {
                Text($r('app.string.about_version')).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).layoutWeight(1)
                Text(this.versionName).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
              }.width('100%').height(44)
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.about_licenses'), '', (): void => { this.showLicenses = true; })
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.playback_diagnostics_export'), '', (): void => {
                router.pushUrl({ url: PLAYBACK_DIAGNOSTICS_PAGE }).catch((): void => { promptAction.showToast({ message: $r('app.string.playback_diagnostics_open_failed') }); });
              })
              Divider().color($r('app.color.divider'))
              this.infoRow($r('app.string.capability_settings_entry'), $r('app.string.capability_settings_entry_desc'), (): void => { this.openCapability(); })
              Divider().color($r('app.color.divider'))
              Column({ space: 8 }) {
                Image($r('app.media.tmdb_attribution')).width(90).height(12).objectFit(ImageFit.Contain).accessibilityText('TMDB')
                Text($r('app.string.tmdb_attribution')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
              }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 12, bottom: 4 })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

            Text($r('app.string.about_note')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%').padding({ top: 4 })
            Text($r('app.string.about_build')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
            Row().height(24)
          }.width('100%').constraintSize({ maxWidth: LayoutTokens.SETTINGS_MAX_WIDTH }).padding({ left: 16, right: 16, top: 12, bottom: 16 }).opacity(this.contentOpacity)
        }.width('100%').justifyContent(FlexAlign.Center)
      }.width('100%').height('100%').scrollBar(BarState.Off)
        .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      if (this.showLicenses) { this.licensesOverlay() }
      if (this.showPinDialog) { this.pinOverlay() }
      if (this.showTmdbSettings) { TmdbSettingsPanel({ onClose: (): void => { this.showTmdbSettings = false; } }) }
    }.width('100%').height('100%')
      .onVisibleAreaChange([0.0, 0.5], (isVisible: boolean): void => { if (!isVisible) { this.showTmdbSettings = false; } })
  }
}

@Entry
@Component
struct SettingsPage {
  @State private credentialActionsVisible: boolean = false;
  onPageShow(): void { this.credentialActionsVisible = true; }
  onPageHide(): void { this.credentialActionsVisible = false; }
  build() { Column() { SettingsContent({ credentialActionsVisible: this.credentialActionsVisible }) }.width('100%').height('100%') }
}
