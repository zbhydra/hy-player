import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NetworkRepository } from '../../data/NetworkRepository';
import { DownloadErrorKey, DownloadFailure, DownloadRequest } from '../download/DownloadTypes';
import { DownloadService } from '../download/DownloadService';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { NetworkConsentMode, PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { CredentialStore, WebDavForgetResult, WebDavPasswordResult } from './CredentialStore';
import { DlnaClient, DlnaDiscovery } from './DlnaClient';
import { NetworkPlayback, NetworkPlaybackResult } from './NetworkPlayback';
import { networkErrorText } from './NetworkErrorText';
import {
  BrowsePage, DlnaDevice, formatDurationShort, formatMtime, formatSize, hostLabel,
  NetworkFailure, NetworkFailureKind, normalizeDirectoryUrl, RemoteEntry, validateWebDavUrl, WebDavServerRecord
} from './NetworkTypes';
import { WebDavClient, WebDavRequest } from './WebDavClient';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkView';
const MODE_LIST: string = 'list';
const MODE_WEBDAV: string = 'webdav';
const MODE_DLNA: string = 'dlna';

const DL_ERR_RES: Map<string, Resource> = new Map<string, Resource>([
  [DownloadErrorKey.NETWORK_DISABLED, $r('app.string.privacy_network_off')],
  [DownloadErrorKey.INVALID_URL, $r('app.string.download_error_invalid_url')],
  [DownloadErrorKey.UNSUPPORTED_SCHEME, $r('app.string.download_error_unsupported_scheme')],
  [DownloadErrorKey.CREDENTIALS_IN_URL, $r('app.string.download_error_credentials_in_url')],
  [DownloadErrorKey.SENSITIVE_QUERY, $r('app.string.download_error_sensitive_query')],
  [DownloadErrorKey.UNSUPPORTED_TYPE, $r('app.string.download_error_unsupported_type')],
  [DownloadErrorKey.HLS, $r('app.string.download_error_hls')],
  [DownloadErrorKey.DASH, $r('app.string.download_error_dash')],
  [DownloadErrorKey.DUPLICATE, $r('app.string.download_error_duplicate')],
  [DownloadErrorKey.TASK_LIMIT, $r('app.string.download_error_task_limit')],
  [DownloadErrorKey.SPACE, $r('app.string.download_error_space')],
  [DownloadErrorKey.SAVE, $r('app.string.download_error_save')]
]);

class BrowsePath {
  label: string; url: string; objectId: string;
  constructor(label: string, url: string, objectId: string) { this.label = label; this.url = url; this.objectId = objectId; }
}

@Component
export struct NetworkView {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop @Watch('invalidateForgetConfirmation') credentialActionsVisible: boolean = true;
  @State private featureOn: boolean = true;
  @State private mode: string = MODE_LIST;
  @State private servers: WebDavServerRecord[] = [];
  @State private devices: DlnaDevice[] = [];
  @State private entries: RemoteEntry[] = [];
  @State private loading: boolean = false;
  @State private scanning: boolean = false;
  @State private errorText: Resource | undefined = undefined;
  @State private statusText: Resource | undefined = undefined;
  @State private showAddServer: boolean = false;
  @State private showManualDlna: boolean = false;
  @State private showFlvForm: boolean = false;
  @State private flvUrlInput: string = '';
  @State private flvOpening: boolean = false;
  @State private nameInput: string = '';
  @State private urlInput: string = '';
  @State private userInput: string = '';
  @State private passInput: string = '';
  @State private addRememberPassword: boolean = false;
  @State private manualInput: string = '';
  @State private currentServer: WebDavServerRecord | undefined = undefined;
  @State private currentDevice: DlnaDevice | undefined = undefined;
  @State private paths: BrowsePath[] = [];
  @State private rangeWarning: string = '';
  @State private dlnaHasMore: boolean = false;
  @State private errorKind: string = '';
  @State private showPasswordFix: boolean = false;
  @State private fixPasswordInput: string = '';
  @State private fixRememberPassword: boolean = false;
  @State private downloadCount: number = 0;
  @State private forgetBusy: boolean = false;
  @StorageProp('privacy.network.mode') @Watch('onNetworkConsent') networkMode: number = NetworkConsentMode.UNDECIDED;
  private repo: NetworkRepository = NetworkRepository.instance();
  private alive: boolean = true;
  private requestGeneration: number = 0;
  private manualDlnaPending: boolean = false;
  private entriesGeneration: number = 0;
  private nextDlnaIndex: number = 0;
  private deletingServers: Set<string> = new Set<string>();
  private forgetConfirmation: number = 0;
  private downloadListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.alive = true;
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.repo.initSync(ctx); NetworkPlayback.initAppState(ctx);
    this.downloadListener = (): void => { if (this.alive) { this.downloadCount = DownloadService.instance().activeCount(); } };
    DownloadService.instance().addListener(this.downloadListener);
    DownloadService.instance().init(ctx).then((): void => {
      if (this.alive) { this.downloadCount = DownloadService.instance().activeCount(); }
    }).catch((): void => {});
    this.featureOn = this.repo.experimentalEnabled();
    this.servers = this.repo.servers();
  }

  aboutToDisappear(): void {
    this.invalidateForgetConfirmation(); DownloadService.instance().removeListener(this.downloadListener);
    this.alive = false; this.nextRequest();
    this.closeFlvForm(); this.closeAddServer(); this.closePasswordFix();
  }

  private toast(msg: Resource | string): void { promptAction.showToast({ message: msg, duration: 2400 }); }
  private surfaceColor(): Resource { return this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'); }
  private surfaceSecColor(): Resource { return this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'); }
  private nextRequest(): number {
    this.loading = false; this.scanning = false; this.manualDlnaPending = false; this.flvOpening = false;
    return ++this.requestGeneration;
  }
  private isCurrent(gen: number): boolean {
    return this.alive && this.featureOn && this.requestGeneration === gen && PrivacyConsentService.instance().allowsNetwork();
  }
  private captureWebDavSession(): () => boolean {
    const c: PrivacyConsentService = PrivacyConsentService.instance();
    const l: PrivacyLockService = PrivacyLockService.instance();
    const ep: number = c.networkEpoch(); const fg: number = l.foregroundSession();
    return (): boolean => c.isCurrent(ep) && fg >= 0 && l.foregroundSession() === fg;
  }
  onNetworkConsent(): void {
    if (this.networkMode !== NetworkConsentMode.NETWORK) { this.resetBrowse(); this.closeAddServer(); this.showManualDlna = false; }
  }
  private resetBrowse(): void {
    this.nextRequest(); this.closeFlvForm();
    this.mode = MODE_LIST; this.currentServer = undefined; this.currentDevice = undefined;
    this.paths = []; this.entries = []; this.errorText = undefined; this.errorKind = '';
    this.statusText = undefined; this.rangeWarning = ''; this.nextDlnaIndex = 0; this.dlnaHasMore = false;
    this.closePasswordFix();
  }
  private closeFlvForm(): void { this.showFlvForm = false; this.flvUrlInput = ''; }
  private closeAddServer(): void { this.showAddServer = false; this.passInput = ''; this.addRememberPassword = false; }
  private closePasswordFix(): void { this.showPasswordFix = false; this.fixPasswordInput = ''; this.fixRememberPassword = false; }
  invalidateForgetConfirmation(): void { this.forgetConfirmation++; }

  private async playFlvLive(): Promise<void> {
    if (this.flvOpening) { return; }
    const gen: number = this.nextRequest();
    this.flvOpening = true;
    try {
      const r: NetworkPlaybackResult = await NetworkPlayback.playFlvLive(this.getUIContext(), this.flvUrlInput, (): boolean => this.isCurrent(gen));
      if (!this.isCurrent(gen)) { return; }
      if (r.ok) { this.closeFlvForm(); }
      else if (r.statusCode === 5411012) { this.toast($r('app.string.player_error_cleartext')); }
      else if (r.failureKind === NetworkFailureKind.PARSE) { this.toast($r('app.string.network_flv_url_invalid')); }
      else if (r.failureKind !== NetworkFailureKind.CANCELLED) { this.toast($r('app.string.network_play_failed')); }
    } catch (_err) { if (this.isCurrent(gen)) { this.toast($r('app.string.network_play_failed')); } }
    finally { if (gen === this.requestGeneration) { this.flvOpening = false; } }
  }

  private setEnabled(value: boolean): void {
    this.featureOn = value; this.repo.setExperimentalEnabled(value);
    if (!value) {
      this.resetBrowse(); this.closeAddServer(); this.showManualDlna = false;
      NetworkPlayback.stopProxy().catch((): void => {});
    } else { this.servers = this.repo.servers(); }
  }

  private openAddServer(): void {
    this.cancelManualDlna(); this.showAddServer = true;
    this.nameInput = ''; this.urlInput = ''; this.userInput = ''; this.passInput = ''; this.addRememberPassword = false;
  }

  private reportPasswordResult(r: WebDavPasswordResult): boolean {
    if (r === WebDavPasswordResult.SAVED) { this.toast($r('app.string.network_password_saved')); return true; }
    if (r === WebDavPasswordResult.SESSION) { this.toast($r('app.string.network_credential_session')); return true; }
    if (r === WebDavPasswordResult.SESSION_UNSUPPORTED) { this.toast($r('app.string.network_credential_memory')); return true; }
    this.toast(r === WebDavPasswordResult.LOCKED ? $r('app.string.network_password_save_locked') : $r('app.string.network_password_save_failed'));
    return false;
  }

  private async saveServer(): Promise<void> {
    const gen: number = this.requestGeneration;
    const sameSession: () => boolean = this.captureWebDavSession();
    const active = (): boolean => this.isCurrent(gen) && sameSession();
    if (!active() || this.mode !== MODE_LIST) { return; }
    let normalized: string = '';
    try { normalized = validateWebDavUrl(this.urlInput); } catch (err) {
      this.toast(this.urlInput.trim().length === 0 ? $r('app.string.network_webdav_url_required') :
        (err instanceof NetworkFailure && err.kind === NetworkFailureKind.UNSUPPORTED ?
          $r('app.string.network_webdav_url_scheme') : $r('app.string.network_webdav_url_invalid')));
      return;
    }
    const rec: WebDavServerRecord = this.repo.addServer(this.nameInput, normalized, this.userInput);
    const pw: string = this.passInput; const rem: boolean = this.addRememberPassword;
    this.closeAddServer();
    if (rec.username.length === 0) { this.servers = this.repo.servers(); this.toast($r('app.string.network_saved')); return; }
    const result: WebDavPasswordResult = await CredentialStore.instance().putWebDav(rec.id, pw, rem, active);
    if (this.alive) { this.servers = this.repo.servers(); }
    if (active()) { this.reportPasswordResult(result); }
  }

  private confirmForgetPassword(server: WebDavServerRecord): void {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (!this.alive || !this.credentialActionsVisible || this.forgetBusy || session < 0) { return; }
    const conf: number = ++this.forgetConfirmation;
    const sameSession = (): boolean => lock.foregroundSession() === session;
    const canReport = (): boolean => this.alive && this.credentialActionsVisible && sameSession() && this.forgetConfirmation === conf;
    AlertDialog.show({
      title: $r('app.string.network_webdav_forget_action'), message: $r('app.string.network_webdav_forget_body'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => { if (canReport()) { this.invalidateForgetConfirmation(); } } },
      secondaryButton: {
        value: $r('app.string.network_webdav_forget_action'), fontColor: $r('app.color.danger'),
        action: (): void => { void this.forgetPassword(server.id, sameSession, canReport); }
      }
    });
  }

  private async forgetPassword(serverId: string, sameSession: () => boolean, canReport: () => boolean): Promise<void> {
    if (this.forgetBusy || !canReport()) { return; }
    this.forgetBusy = true;
    try {
      const r: WebDavForgetResult = await CredentialStore.instance().forgetWebDav(serverId, sameSession)
        .catch((): WebDavForgetResult => WebDavForgetResult.UNCONFIRMED);
      if (canReport()) {
        this.servers = this.repo.servers();
        this.toast(r === WebDavForgetResult.CLEARED ? $r('app.string.network_webdav_forget_done') :
          (r === WebDavForgetResult.STATUS_NOT_SAVED ? $r('app.string.network_webdav_forget_status_failed') :
            (r === WebDavForgetResult.SKIPPED ? $r('app.string.network_webdav_forget_unavailable') : $r('app.string.network_webdav_forget_failed'))));
      }
    } finally { if (canReport()) { this.invalidateForgetConfirmation(); } this.forgetBusy = false; }
  }

  private confirmDeleteServer(server: WebDavServerRecord): void {
    AlertDialog.show({
      title: $r('app.string.network_webdav_delete_title'), message: $r('app.string.network_webdav_delete_body'),
      primaryButton: { value: $r('app.string.network_action_cancel'), action: (): void => {} },
      secondaryButton: {
        value: $r('app.string.network_action_delete'), fontColor: $r('app.color.danger'),
        action: (): void => { this.deleteServer(server).catch((): void => {}); }
      }
    });
  }

  private async deleteServer(server: WebDavServerRecord): Promise<void> {
    const gen: number = this.requestGeneration;
    if (!this.isCurrent(gen) || this.deletingServers.has(server.id)) { return; }
    this.deletingServers.add(server.id);
    try {
      if (!(await CredentialStore.instance().removeWebDav(server.id))) {
        if (this.isCurrent(gen)) { this.toast($r('app.string.network_delete_record_failed')); } return;
      }
      this.servers = this.repo.servers();
      const notify: boolean = this.isCurrent(gen);
      if (this.currentServer?.id === server.id) { this.resetBrowse(); }
      if (notify) { this.toast($r('app.string.network_deleted')); }
    } catch (_err) { if (this.isCurrent(gen)) { this.toast($r('app.string.network_delete_credential_failed')); } }
    finally { this.deletingServers.delete(server.id); }
  }

  private async browseServer(server: WebDavServerRecord): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST || this.deletingServers.has(server.id) ||
      !this.servers.some((c: WebDavServerRecord): boolean => c.id === server.id)) { return; }
    this.resetBrowse(); this.currentServer = server; this.mode = MODE_WEBDAV;
    const root: string = normalizeDirectoryUrl(server.url);
    this.paths = [new BrowsePath(server.name, root, '')];
    if (!WebDavClient.supportsBrowse()) { this.errorText = $r('app.string.network_error_browse_api', deviceInfo.sdkApiVersion); return; }
    await this.loadWebDav(root);
  }

  private async loadWebDav(url: string, sameSession?: () => boolean): Promise<void> {
    const server: WebDavServerRecord | undefined = this.currentServer;
    const sessionCurrent: () => boolean = sameSession ?? this.captureWebDavSession();
    if (!sessionCurrent() || !this.isCurrent(this.requestGeneration) || this.mode !== MODE_WEBDAV || server === undefined) { return; }
    const gen: number = this.nextRequest();
    const active = (): boolean => this.isCurrent(gen) && sessionCurrent();
    this.loading = true; this.errorText = undefined; this.errorKind = '';
    this.closePasswordFix(); this.entriesGeneration = gen; this.entries = []; this.statusText = undefined;
    try {
      const dir: WebDavRequest = await WebDavClient.authorize(server, url, active);
      if (!active()) { return; }
      const list: RemoteEntry[] = await WebDavClient.list(dir, active);
      if (!active()) { return; }
      this.entries = list; this.statusText = this.entryCountText(list.length);
    } catch (err) {
      if (active()) { this.errorText = this.failureMessage(err as Error); this.errorKind = err instanceof NetworkFailure ? err.kind : ''; }
    } finally { if (this.isCurrent(gen)) { this.loading = false; } }
  }

  private async scanDevices(): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST || this.scanning) { return; }
    const gen: number = this.nextRequest();
    this.scanning = true; this.errorText = undefined; this.statusText = undefined; this.devices = [];
    try {
      const found: DlnaDevice[] = await DlnaDiscovery.scan('', 4200, (): boolean => this.isCurrent(gen));
      if (!this.isCurrent(gen)) { return; }
      this.devices = found; this.statusText = this.deviceCountText(found.length);
      if (found.length === 0) { this.errorText = $r('app.string.network_no_devices'); }
    } catch (err) { if (this.isCurrent(gen)) { this.errorText = this.failureMessage(err as Error); } }
    finally { if (this.isCurrent(gen)) { this.scanning = false; } }
  }

  private openManualDlna(): void { this.cancelManualDlna(); this.showManualDlna = true; this.closeAddServer(); }
  private cancelManualDlna(): void { if (this.manualDlnaPending) { this.nextRequest(); } this.showManualDlna = false; this.manualInput = ''; }

  private async addManualDlna(): Promise<void> {
    if (!this.showManualDlna || !this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST) { return; }
    const input: string = this.manualInput.trim();
    if (input.length === 0) { this.toast($r('app.string.network_manual_invalid')); return; }
    const gen: number = this.nextRequest();
    this.manualDlnaPending = true; this.loading = true; this.errorText = undefined;
    try {
      if (input.indexOf('://') >= 0 || input.indexOf(':') >= 0) {
        const target: string = input.indexOf('://') >= 0 ? input : 'http://' + input + (input.indexOf('/') >= 0 ? '' : '/desc.xml');
        const device: DlnaDevice = await DlnaClient.describeLocation(target, true);
        if (!this.isCurrent(gen)) { return; }
        this.mergeDevice(device);
      } else {
        const found: DlnaDevice[] = await DlnaDiscovery.scan(input, 2600, (): boolean => this.isCurrent(gen));
        if (!this.isCurrent(gen)) { return; }
        if (found.length === 0) { this.errorText = $r('app.string.network_manual_not_found'); this.toast($r('app.string.network_dlna_manual_failed')); return; }
        found.forEach((d: DlnaDevice): void => this.mergeDevice(d));
      }
      if (this.isCurrent(gen)) { this.showManualDlna = false; this.manualInput = ''; this.toast($r('app.string.network_device_added')); }
    } catch (err) {
      if (this.isCurrent(gen)) { this.errorText = this.failureMessage(err as Error); this.toast($r('app.string.network_dlna_manual_failed')); }
    } finally { if (this.isCurrent(gen)) { this.manualDlnaPending = false; this.loading = false; } }
  }

  private mergeDevice(device: DlnaDevice): void {
    const idx: number = this.devices.findIndex((d: DlnaDevice): boolean => d.location === device.location);
    const next: DlnaDevice[] = this.devices.slice();
    if (idx >= 0) { next[idx] = device; } else { next.push(device); }
    this.devices = next; this.statusText = this.deviceCountText(this.devices.length);
  }

  private confirmConnectDevice(device: DlnaDevice): void {
    AlertDialog.show({
      title: $r('app.string.network_dlna_connect_title'), message: $r('app.string.network_dlna_connect_body'),
      primaryButton: { value: $r('app.string.network_action_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.network_action_connect'), action: (): void => { this.connectDevice(device).catch((): void => {}); } }
    });
  }

  private async connectDevice(device: DlnaDevice): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST) { return; }
    const gen: number = this.nextRequest();
    this.loading = true; this.errorText = undefined;
    try {
      const resolved: DlnaDevice = device.controlUrl.length === 0 ? await DlnaClient.describeLocation(device.location, device.manual) : device;
      if (!this.isCurrent(gen)) { return; }
      this.currentDevice = resolved; this.currentServer = undefined; this.rangeWarning = '';
      this.mode = MODE_DLNA; this.paths = [new BrowsePath(resolved.name, resolved.location, '0')]; this.entries = [];
      await this.loadDlna('0', false);
    } catch (err) { if (this.isCurrent(gen)) { this.errorText = this.failureMessage(err as Error); } }
    finally { if (this.isCurrent(gen)) { this.loading = false; } }
  }

  private async loadDlna(objectId: string, append: boolean): Promise<void> {
    const device: DlnaDevice | undefined = this.currentDevice;
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_DLNA || device === undefined || (append && (this.loading || !this.dlnaHasMore))) { return; }
    const gen: number = this.nextRequest();
    const startIndex: number = append ? this.nextDlnaIndex : 0;
    this.loading = true; this.errorText = undefined; this.errorKind = '';
    if (!append) { this.entriesGeneration = gen; this.entries = []; this.nextDlnaIndex = 0; this.dlnaHasMore = false; this.statusText = undefined; }
    try {
      const page: BrowsePage = await DlnaClient.browse(device, objectId, startIndex, 200);
      if (!this.isCurrent(gen)) { return; }
      if (append) {
        const seen: Set<string> = new Set<string>(this.entries.map((e: RemoteEntry): string => e.key()));
        this.entries = this.entries.concat(page.entries.filter((e: RemoteEntry): boolean => !seen.has(e.key())));
      } else { this.entries = page.entries; }
      this.nextDlnaIndex = page.nextIndex; this.dlnaHasMore = page.hasMore;
      this.statusText = this.entryCountText(this.entries.length, page.totalMatches);
    } catch (err) {
      if (this.isCurrent(gen)) { this.errorText = this.failureMessage(err as Error); this.errorKind = err instanceof NetworkFailure ? err.kind : ''; }
    } finally { if (this.isCurrent(gen)) { this.loading = false; } }
  }

  private async saveFixedPassword(): Promise<void> {
    const server: WebDavServerRecord | undefined = this.currentServer;
    const path: BrowsePath | undefined = this.currentPath();
    const gen: number = this.requestGeneration;
    const sameSession: () => boolean = this.captureWebDavSession();
    const active = (): boolean => this.isCurrent(gen) && sameSession();
    if (!active() || this.mode !== MODE_WEBDAV || server === undefined || server.username.length === 0 ||
      path === undefined || this.deletingServers.has(server.id) || this.errorKind === NetworkFailureKind.AUTH_UNSUPPORTED) { return; }
    const pw: string = this.fixPasswordInput; const rem: boolean = this.fixRememberPassword;
    this.closePasswordFix();
    const res: WebDavPasswordResult = await CredentialStore.instance().putWebDav(server.id, pw, rem, active);
    if (active() && this.reportPasswordResult(res)) { await this.loadWebDav(path.url, sameSession); }
  }

  private currentPath(): BrowsePath | undefined { return this.paths.length > 0 ? this.paths[this.paths.length - 1] : undefined; }
  private currentTitle(): string { return this.mode === MODE_WEBDAV ? (this.currentServer?.name ?? '') : (this.currentDevice?.name ?? ''); }
  private pathLabel(): string { return this.paths.length <= 1 ? '' : this.paths.slice(1).map((p: BrowsePath): string => p.label).join(' / '); }
  private async backFromBrowse(): Promise<void> { if (this.paths.length <= 1) { this.resetBrowse(); return; } this.paths.pop(); await this.refreshBrowse(); }
  private async refreshBrowse(): Promise<void> {
    const p: BrowsePath | undefined = this.currentPath();
    if (p === undefined || this.errorKind === NetworkFailureKind.AUTH_UNSUPPORTED) { return; }
    if (this.mode === MODE_WEBDAV) { await this.loadWebDav(p.url); } else { await this.loadDlna(p.objectId, false); }
  }

  private openEntry(entry: RemoteEntry): void {
    if (!this.isCurrent(this.requestGeneration) || this.entries.indexOf(entry) < 0) { return; }
    if (entry.isDir) {
      if (this.mode === MODE_WEBDAV) {
        const u: string = normalizeDirectoryUrl(entry.url);
        this.paths.push(new BrowsePath(entry.name, u, '')); this.loadWebDav(u).catch((): void => {});
      } else {
        this.paths.push(new BrowsePath(entry.name, entry.url, entry.id)); this.loadDlna(entry.id, false).catch((): void => {});
      }
      return;
    }
    this.playEntry(entry).catch((): void => {});
  }

  private async playEntry(entry: RemoteEntry): Promise<void> {
    const gen: number = this.requestGeneration;
    if (!this.isCurrent(gen) || this.loading) { return; }
    if (!entry.playable) { this.toast($r('app.string.network_play_unsupported')); return; }
    this.loading = true; this.rangeWarning = '';
    const isCurrent = (): boolean => this.isCurrent(gen);
    try {
      let r: NetworkPlaybackResult;
      if (this.mode === MODE_WEBDAV && this.currentServer !== undefined) {
        r = await NetworkPlayback.playWebDav(this.getUIContext(), this.currentServer, entry, isCurrent);
      } else if (this.mode === MODE_DLNA && this.currentDevice !== undefined) {
        r = await NetworkPlayback.playDlna(this.getUIContext(), entry, isCurrent);
      } else { this.toast($r('app.string.network_source_unavailable')); return; }
      if (!isCurrent()) { return; }
      if (!r.ok) {
        this.toast((this.mode === MODE_DLNA && r.failureKind === NetworkFailureKind.UNSUPPORTED) ?
          $r('app.string.network_play_requires_http') :
          (r.failureKind === undefined ? $r('app.string.network_play_failed') : networkErrorText(r.failureKind, r.statusCode)));
      } else if (r.warning.length > 0) { this.rangeWarning = r.warning; this.toast($r('app.string.network_range_warning')); }
    } finally { if (isCurrent()) { this.loading = false; } }
  }

  private async downloadEntry(entry: RemoteEntry): Promise<void> {
    const gen: number = this.requestGeneration; const mode: string = this.mode;
    const server: WebDavServerRecord | undefined = this.currentServer;
    const sameSession: (() => boolean) | undefined = mode === MODE_WEBDAV ? this.captureWebDavSession() : undefined;
    const active = (): boolean => this.isCurrent(gen) && (sameSession === undefined || sameSession());
    if (!active() || this.entries.indexOf(entry) < 0 || (mode !== MODE_WEBDAV && mode !== MODE_DLNA)) { return; }
    if (entry.isDir || !entry.playable) { this.toast($r('app.string.network_play_unsupported')); return; }
    try {
      await DownloadService.instance().init(getContext(this) as common.UIAbilityContext);
      if (!active()) { return; }
      const input: DownloadRequest = new DownloadRequest();
      input.url = entry.url; input.title = entry.name; input.fileName = entry.name;
      input.mime = entry.mime; input.size = entry.size; input.source = mode;
      if (mode === MODE_WEBDAV) {
        if (server === undefined) { return; }
        const file: WebDavRequest = await WebDavClient.authorize(server, entry.url, active);
        if (!active()) { return; }
        input.url = file.url; input.header = file.headers;
      }
      await DownloadService.instance().enqueue(input);
      if (active()) { this.downloadCount = DownloadService.instance().activeCount(); this.toast($r('app.string.download_toast_queued')); }
    } catch (err) {
      if (!active()) { return; }
      if (err instanceof NetworkFailure) { this.toast(networkErrorText(err.kind, err.statusCode)); }
      else if (err instanceof NetworkConsentError) { this.toast($r('app.string.privacy_network_off')); }
      else if (err instanceof DownloadFailure) { this.toast(DL_ERR_RES.get(err.key) ?? $r('app.string.download_error_unknown')); }
      else { hilog.warn(DOMAIN, TAG, 'download enqueue failed'); this.toast($r('app.string.download_error_unknown')); }
    }
  }

  private failureMessage(err: Error): Resource {
    if (err instanceof NetworkConsentError) { return $r('app.string.privacy_network_off'); }
    if (err instanceof NetworkFailure) { return networkErrorText(err.kind, err.statusCode); }
    const code: number = (err as BusinessError).code;
    return Number.isFinite(code) && code !== 0 ? $r('app.string.network_error_with_code', code) : $r('app.string.network_error_unknown');
  }

  private deviceCountText(n: number): Resource { return n === 1 ? $r('app.string.network_status_one_device') : $r('app.string.network_status_device_count', n); }
  private entryCountText(n: number, total: number = 0): Resource {
    return total > 0 ? $r('app.string.network_status_entries_shown', n, total) :
      (n === 1 ? $r('app.string.network_status_one_entry') : $r('app.string.network_status_entry_count', n));
  }

  private metaLine(entry: RemoteEntry): Resource | string {
    if (entry.isDir) { return $r('app.string.network_folder'); }
    const parts: string[] = [];
    if (entry.size >= 0) { parts.push(formatSize(entry.size)); }
    if (entry.durationMs > 0) { parts.push(formatDurationShort(entry.durationMs)); }
    if (entry.mtimeMs > 0) { parts.push(formatMtime(entry.mtimeMs)); }
    return parts.length > 0 ? parts.join(' · ') : (entry.mime || $r('app.string.network_file'));
  }

  @Builder private styledInput(text: string, hint: Resource, isPassword: boolean, onChange: (v: string) => void) {
    TextInput({ text: text, placeholder: hint }).type(isPassword ? InputType.Password : InputType.Normal).height(44)
      .backgroundColor($r('app.color.input_background')).fontColor($r('app.color.text_primary'))
      .placeholderColor($r('app.color.text_tertiary')).onChange(onChange)
  }

  @Builder private emptyState(title: Resource, body: Resource) {
    Column({ space: 5 }) {
      Text(title).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%')
      Text(body).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
    }.width('100%').padding({ top: 8, bottom: 8 }).alignItems(HorizontalAlign.Start)
  }

  @Builder private formActions(cancelFn: () => void, confirmLabel: Resource, confirmFn: () => void) {
    Row({ space: 8 }) {
      Button($r('app.string.network_action_cancel')).height(44).layoutWeight(1)
        .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick(cancelFn)
      Button(confirmLabel).height(44).layoutWeight(1).onClick(confirmFn)
    }.width('100%')
  }

  @Builder private addServerForm() {
    Column({ space: 10 }) {
      Text($r('app.string.network_webdav_add_title')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      this.styledInput(this.nameInput, $r('app.string.network_name_hint'), false, (v: string): void => { this.nameInput = v; })
      this.styledInput(this.urlInput, $r('app.string.network_url_hint'), false, (v: string): void => { this.urlInput = v; })
      this.styledInput(this.userInput, $r('app.string.network_user_hint'), false, (v: string): void => { this.userInput = v; if (v.trim().length === 0) { this.addRememberPassword = false; } })
      this.styledInput(this.passInput, $r('app.string.network_password_hint'), true, (v: string): void => { this.passInput = v; })
      Row({ space: 8 }) {
        Checkbox({ name: 'webdav-remember-new' }).select(this.addRememberPassword).selectedColor($r('app.color.accent'))
          .enabled(this.userInput.trim().length > 0).accessibilityText($r('app.string.network_remember_password'))
          .onChange((s: boolean): void => { this.addRememberPassword = s; })
        Text($r('app.string.network_remember_password')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_primary'))
      }.width('100%')
      Text($r('app.string.network_https_warning')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.danger')).width('100%')
      this.formActions((): void => { this.closeAddServer(); }, $r('app.string.network_action_save'), (): void => { this.saveServer().catch((): void => {}); })
    }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceSecColor())
  }

  @Builder private manualDlnaForm() {
    Column({ space: 10 }) {
      Text($r('app.string.network_dlna_manual_title')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
      Text($r('app.string.network_dlna_manual_body')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
      this.styledInput(this.manualInput, $r('app.string.network_dlna_manual_hint'), false, (v: string): void => { this.manualInput = v; })
      Text($r('app.string.network_manual_scan_hint')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
      this.formActions((): void => { this.cancelManualDlna(); }, $r('app.string.network_action_add'), (): void => { this.addManualDlna().catch((): void => {}); })
    }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceSecColor())
  }

  @Builder private serverCard(server: WebDavServerRecord) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(server.name).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(server.username.length > 0 ? server.username : $r('app.string.network_webdav_anonymous')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
      }.width('100%')
      Text(hostLabel(server.url)).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (!WebDavClient.supportsBrowse()) {
        Text($r('app.string.network_webdav_requires_api_short')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.danger')).width('100%')
      }
      Row({ space: 8 }) {
        Button($r('app.string.network_action_browse')).height(44).layoutWeight(1).enabled(WebDavClient.supportsBrowse()).onClick((): void => { this.browseServer(server).catch((): void => {}); })
        Button($r('app.string.network_action_delete')).height(44).fontColor($r('app.color.danger')).backgroundColor($r('app.color.danger_soft')).onClick((): void => { this.confirmDeleteServer(server); })
      }.width('100%')
      Button($r('app.string.network_webdav_forget_action')).height(44).enabled(this.credentialActionsVisible && !this.forgetBusy)
        .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.confirmForgetPassword(server); })
    }.width('100%').padding(12).borderRadius($r('app.float.radius_s')).backgroundColor(this.surfaceSecColor())
  }

  @Builder private deviceCard(device: DlnaDevice) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(device.name).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (device.manual) {
          Text($r('app.string.network_action_manual')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.accent'))
            .padding({ left: 6, right: 6 }).backgroundColor($r('app.color.accent_soft')).borderRadius(6)
        }
      }.width('100%')
      Text(device.model.length > 0 ? device.model + ' · ' + hostLabel(device.location) : hostLabel(device.location))
        .fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button($r('app.string.network_action_connect')).height(44).width('100%').onClick((): void => { this.confirmConnectDevice(device); })
    }.width('100%').padding(12).borderRadius($r('app.float.radius_s')).backgroundColor(this.surfaceSecColor())
  }

  @Builder private errorCard() {
    Column({ space: 6 }) {
      Text($r('app.string.network_error_title')).fontSize($r('app.float.caption_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.danger')).width('100%')
      Text(this.errorText).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_primary')).width('100%')
      if (this.errorKind !== NetworkFailureKind.AUTH_UNSUPPORTED) {
        Button($r('app.string.network_action_retry')).height(44).onClick((): void => { (this.mode === MODE_LIST ? this.scanDevices() : this.refreshBrowse()).catch((): void => {}); })
      }
      if (this.mode === MODE_WEBDAV && this.currentServer !== undefined && this.currentServer.username.length > 0 &&
        (this.errorKind === NetworkFailureKind.AUTH || this.errorKind === NetworkFailureKind.CREDENTIAL)) {
        if (this.showPasswordFix) {
          Text($r('app.string.network_password_retry_title')).fontSize($r('app.float.caption_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          Text($r('app.string.network_password_retry_body')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
          this.styledInput(this.fixPasswordInput, $r('app.string.network_password_hint'), true, (v: string): void => { this.fixPasswordInput = v; })
          Row({ space: 8 }) {
            Checkbox({ name: 'webdav-remember-retry' }).select(this.fixRememberPassword).selectedColor($r('app.color.accent'))
              .accessibilityText($r('app.string.network_remember_password')).onChange((s: boolean): void => { this.fixRememberPassword = s; })
            Text($r('app.string.network_remember_password')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_primary'))
          }.width('100%')
          this.formActions((): void => { this.closePasswordFix(); }, $r('app.string.network_action_save'), (): void => { this.saveFixedPassword().catch((): void => {}); })
        } else {
          Button($r('app.string.network_reenter_password')).height(44).backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary'))
            .onClick((): void => { this.showPasswordFix = true; this.fixPasswordInput = ''; this.fixRememberPassword = false; })
        }
      }
    }.width('100%').padding(14).backgroundColor($r('app.color.danger_soft')).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start)
  }

  @Builder private entryRow(entry: RemoteEntry) {
    Row({ space: 6 }) {
      Row({ space: 10 }) {
        Text(entry.isDir ? '▸' : (entry.playable ? '▶' : '▤')).fontSize(18).width(24)
          .fontColor(entry.isDir ? $r('app.color.accent') : $r('app.color.text_secondary'))
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(entry.name).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (!entry.isDir && !entry.playable) {
              Text($r('app.string.network_unsupported_tag')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.danger'))
                .padding({ left: 6, right: 6 }).backgroundColor($r('app.color.danger_soft')).borderRadius(6)
            }
          }.width('100%')
          Text(this.metaLine(entry)).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1).alignItems(VerticalAlign.Center).focusable(true).accessibilityGroup(true)
      .accessibilityLevel('yes').accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(entry.isDir ? $r('app.string.network_a11y_open_folder', entry.name) :
        (entry.playable ? $r('app.string.network_a11y_play_entry', entry.name) : $r('app.string.network_a11y_unsupported_entry', entry.name)))
      .onClick((): void => { this.openEntry(entry); })
      if (!entry.isDir && entry.playable) {
        Text('↓').fontSize(20).fontColor($r('app.color.accent')).width(44).height(44).textAlign(TextAlign.Center)
          .focusable(true).accessibilityLevel('yes').accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText($r('app.string.network_a11y_download_entry', entry.name))
          .onClick((): void => { this.downloadEntry(entry).catch((): void => {}); })
      } else {
        Text(entry.isDir ? $r('app.string.network_folder') : '').fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).padding({ right: 6 })
      }
    }.width('100%').height(56).padding({ left: 12, right: 4 }).borderRadius($r('app.float.radius_s')).backgroundColor(this.surfaceSecColor())
  }

  @Builder private listMode() {
    Column({ space: 14 }) {
      Column({ space: 8 }) {
        if (this.showFlvForm) {
          TextInput({ text: this.flvUrlInput, placeholder: $r('app.string.network_flv_url_hint') })
            .width('100%').height(44).type(InputType.URL).maxLength(8192).enabled(!this.flvOpening)
            .accessibilityText($r('app.string.network_flv_url_hint')).onChange((v: string): void => { this.flvUrlInput = v; })
          Row({ space: 8 }) {
            Button($r('app.string.action_cancel')).height(44).enabled(!this.flvOpening).onClick((): void => this.closeFlvForm())
            Button($r('app.string.network_flv_play')).height(44).enabled(!this.flvOpening && this.flvUrlInput.trim().length > 0).onClick((): void => { this.playFlvLive(); })
          }
        } else {
          Button($r('app.string.network_flv_play')).height(44).onClick((): void => { this.showFlvForm = true; })
        }
      }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceColor())

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text($r('app.string.network_webdav_section')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Button($r('app.string.network_webdav_add')).height(44).fontSize($r('app.float.micro_font_size')).onClick((): void => { this.openAddServer(); })
        }.width('100%')
        if (this.showAddServer) { this.addServerForm() }
        if (this.servers.length === 0) { this.emptyState($r('app.string.network_webdav_empty'), $r('app.string.network_webdav_empty_body')) }
        else { ForEach(this.servers, (s: WebDavServerRecord): void => { this.serverCard(s) }, (s: WebDavServerRecord): string => s.id) }
      }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceColor())

      Column({ space: 10 }) {
        Text($r('app.string.network_dlna_section')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 8 }) {
          Button($r('app.string.network_dlna_manual')).height(44).layoutWeight(1).fontSize($r('app.float.micro_font_size'))
            .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.openManualDlna(); })
          Button($r('app.string.network_dlna_scan')).height(44).layoutWeight(1).fontSize($r('app.float.micro_font_size'))
            .enabled(!this.scanning).onClick((): void => { this.scanDevices().catch((): void => {}); })
        }.width('100%')
        Text($r('app.string.network_scan_hint')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
        if (this.showManualDlna) { this.manualDlnaForm() }
        if (this.scanning) {
          Row({ space: 8 }) {
            LoadingProgress().width(22).height(22)
            Text($r('app.string.network_dlna_scanning')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
          }.width('100%')
        }
        if (this.devices.length === 0 && !this.scanning) { this.emptyState($r('app.string.network_dlna_empty'), $r('app.string.network_dlna_empty_body')) }
        else { ForEach(this.devices, (d: DlnaDevice): void => { this.deviceCard(d) }, (d: DlnaDevice): string => d.key()) }
      }.width('100%').padding({ left: 14, right: 14, top: 14, bottom: 18 }).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceColor())

      if (this.errorText !== undefined) { this.errorCard() }
      if (this.statusText !== undefined) { Text(this.statusText).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%') }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private browseMode() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button($r('app.string.network_action_back')).height(44).fontSize($r('app.float.micro_font_size'))
          .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.backFromBrowse().catch((): void => {}); })
        Column({ space: 2 }) {
          Text(this.currentTitle()).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.pathLabel().length > 0 ? this.pathLabel() : $r('app.string.network_browse_root')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button($r('app.string.network_action_refresh')).height(44).fontSize($r('app.float.micro_font_size')).enabled(this.errorKind !== NetworkFailureKind.AUTH_UNSUPPORTED)
          .backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.refreshBrowse().catch((): void => {}); })
      }.width('100%').padding(12).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())

      if (this.rangeWarning.length > 0) {
        Text($r('app.string.network_range_warning')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.danger'))
          .width('100%').padding(10).backgroundColor($r('app.color.warning_soft')).borderRadius($r('app.float.radius_s'))
      }
      if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22)
          Text($r('app.string.network_browse_loading')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
        }.width('100%').padding(10)
      }
      if (this.errorText !== undefined) { this.errorCard() }
      if (!this.loading && this.errorText === undefined && this.entries.length === 0 && !(this.mode === MODE_DLNA && this.dlnaHasMore)) {
        Column({ space: 6 }) {
          Text($r('app.string.network_browse_empty')).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width('100%')
          Text($r('app.string.network_browse_empty_body')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
        }.width('100%').padding(18).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceColor())
      }
      if (this.entries.length > 0 || (this.mode === MODE_DLNA && this.dlnaHasMore)) {
        Column({ space: 6 }) {
          ForEach(this.entries, (entry: RemoteEntry): void => { this.entryRow(entry) },
            (entry: RemoteEntry): string => this.entriesGeneration + '|' + entry.key())
          if (this.mode === MODE_DLNA && this.dlnaHasMore) {
            Button($r('app.string.network_browse_more')).height(44).width('100%').enabled(!this.loading).onClick((): void => {
              const p: BrowsePath | undefined = this.currentPath();
              if (p !== undefined) { this.loadDlna(p.objectId, true).catch((): void => {}); }
            })
          }
          if (this.statusText !== undefined) { Text(this.statusText).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%') }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text($r('app.string.network_title')).fontSize($r('app.float.h1_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
          Text($r('app.string.network_subtitle')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%').maxLines(2)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.downloadCount > 0 ? $r('app.string.download_action_open_count', this.downloadCount.toString()) : $r('app.string.download_action_open'))
          .height(44).fontSize($r('app.float.micro_font_size')).backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary'))
          .accessibilityText($r('app.string.download_a11y_open'))
          .onClick((): void => { router.pushUrl({ url: 'pages/DownloadsPage' }).catch((): void => { this.toast($r('app.string.download_error_open')); }); })
      }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 4 }).alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          Button($r('app.string.diagnostics_title')).height(44).backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary'))
            .onClick((): void => { router.pushUrl({ url: 'pages/NetworkDiagnosticsPage' }).catch((): void => { this.toast($r('app.string.diagnostics_open_failed')); }); })
          if (this.networkMode !== NetworkConsentMode.NETWORK) {
            Text($r('app.string.privacy_network_off')).fontColor($r('app.color.text_secondary'))
            Button($r('app.string.settings_title')).height(44).onClick((): void => { router.pushUrl({ url: 'pages/SettingsPage' }).catch((): void => {}); })
          } else {
            Row({ space: 10 }) {
              Column({ space: 3 }) {
                Text($r('app.string.network_flag_label')).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
                Text($r('app.string.network_flag_body')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Toggle({ type: ToggleType.Switch, isOn: this.featureOn }).accessibilityText($r('app.string.network_flag_label'))
                .onChange((isOn: boolean): void => { this.setEnabled(isOn); })
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m')).backgroundColor(this.surfaceColor())
          }
          if (this.networkMode === NetworkConsentMode.NETWORK && this.featureOn) {
            Column({ space: 5 }) {
              Text($r('app.string.network_experimental_title')).fontSize($r('app.float.caption_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.danger')).width('100%')
              Text($r('app.string.network_experimental_body')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
              Text($r('app.string.network_no_smb')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
            }.width('100%').padding(14).backgroundColor($r('app.color.warning_soft')).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start)
            if (this.mode === MODE_LIST) { this.listMode() } else { this.browseMode() }
          } else if (this.networkMode === NetworkConsentMode.NETWORK) {
            Column({ space: 6 }) {
              Text($r('app.string.network_flag_off_title')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
              Text($r('app.string.network_flag_off_body')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
            }.width('100%').padding(18).borderRadius($r('app.float.radius_m')).alignItems(HorizontalAlign.Start).backgroundColor(this.surfaceColor())
          }
        }.width('100%').constraintSize({ maxWidth: 820 }).padding({ left: 16, right: 16, top: 8, bottom: 120 }).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
