/**
 * W2-F8 network tab: WebDAV server list/browser and DLNA discovery/browser.
 *
 * The tab is feature-flagged (default on) and always carries an experimental /
 * gate warning. It only calls the network when the flag is on. PlayerPage is
 * opened through the frozen route-param handoff (see NetworkPlayback).
 */

import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NetworkRepository } from '../../data/NetworkRepository';
import {
  DownloadErrorKey,
  DownloadFailure,
  DownloadRequest
} from '../download/DownloadTypes';
import { DownloadService } from '../download/DownloadService';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { NetworkConsentMode, PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { CredentialStore, WebDavForgetResult, WebDavPasswordResult } from './CredentialStore';
import { DlnaClient, DlnaDiscovery } from './DlnaClient';
import { NetworkPlayback, NetworkPlaybackResult } from './NetworkPlayback';
import { networkErrorText } from './NetworkErrorText';
import {
  BrowsePage,
  DlnaDevice,
  formatDurationShort,
  formatMtime,
  formatSize,
  hostLabel,
  NetworkFailure,
  NetworkFailureKind,
  normalizeDirectoryUrl,
  RemoteEntry,
  validateWebDavUrl,
  WebDavServerRecord
} from './NetworkTypes';
import { WebDavClient, WebDavRequest } from './WebDavClient';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkView';
const MODE_LIST: string = 'list';
const MODE_WEBDAV: string = 'webdav';
const MODE_DLNA: string = 'dlna';

class BrowsePath {
  label: string = '';
  url: string = '';
  objectId: string = '';

  constructor(label: string, url: string, objectId: string) {
    this.label = label;
    this.url = url;
    this.objectId = objectId;
  }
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
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.repo.initSync(context);
    NetworkPlayback.initAppState(context);
    this.downloadListener = (): void => {
      if (this.alive) {
        this.downloadCount = DownloadService.instance().activeCount();
      }
    };
    DownloadService.instance().addListener(this.downloadListener);
    DownloadService.instance().init(context).then((): void => {
      if (this.alive) {
        this.downloadCount = DownloadService.instance().activeCount();
      }
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'download service init failed code=%{public}d', err.code);
    });
    this.featureOn = this.repo.experimentalEnabled();
    this.servers = this.repo.servers();
  }

  aboutToDisappear(): void {
    this.invalidateForgetConfirmation();
    DownloadService.instance().removeListener(this.downloadListener);
    this.alive = false;
    this.nextRequest();
    this.closeFlvForm();
    this.closeAddServer();
    this.closePasswordFix();
  }

  private toast(message: Resource | string): void {
    promptAction.showToast({ message: message, duration: 2400 });
  }

  private nextRequest(): number {
    this.loading = false;
    this.scanning = false;
    this.manualDlnaPending = false;
    this.flvOpening = false;
    this.requestGeneration++;
    return this.requestGeneration;
  }

  private isCurrent(generation: number): boolean {
    return this.alive && this.featureOn && this.requestGeneration === generation &&
      PrivacyConsentService.instance().allowsNetwork();
  }

  private captureWebDavSession(): () => boolean {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const epoch: number = consent.networkEpoch();
    const foreground: number = lock.foregroundSession();
    return (): boolean => consent.isCurrent(epoch) &&
      foreground >= 0 && lock.foregroundSession() === foreground;
  }

  onNetworkConsent(): void {
    if (this.networkMode !== NetworkConsentMode.NETWORK) {
      this.resetBrowse();
      this.closeAddServer();
      this.showManualDlna = false;
    }
  }

  private resetBrowse(): void {
    this.nextRequest();
    this.closeFlvForm();
    this.mode = MODE_LIST;
    this.currentServer = undefined;
    this.currentDevice = undefined;
    this.paths = [];
    this.entries = [];
    this.errorText = undefined;
    this.errorKind = '';
    this.statusText = undefined;
    this.rangeWarning = '';
    this.nextDlnaIndex = 0;
    this.dlnaHasMore = false;
    this.closePasswordFix();
  }

  private closeFlvForm(): void {
    this.showFlvForm = false;
    this.flvUrlInput = '';
  }

  private async playFlvLive(): Promise<void> {
    if (this.flvOpening) {
      return;
    }
    const generation: number = this.nextRequest();
    this.flvOpening = true;
    try {
      const result: NetworkPlaybackResult = await NetworkPlayback.playFlvLive(this.getUIContext(), this.flvUrlInput,
        (): boolean => this.isCurrent(generation));
      if (!this.isCurrent(generation)) {
        return;
      }
      if (result.ok) {
        this.closeFlvForm();
      } else if (result.statusCode === 5411012) {
        this.toast($r('app.string.player_error_cleartext'));
      } else if (result.failureKind === NetworkFailureKind.PARSE) {
        this.toast($r('app.string.network_flv_url_invalid'));
      } else if (result.failureKind !== NetworkFailureKind.CANCELLED) {
        this.toast($r('app.string.network_play_failed'));
      }
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.toast($r('app.string.network_play_failed'));
      }
    } finally {
      if (generation === this.requestGeneration) {
        this.flvOpening = false;
      }
    }
  }

  private setEnabled(value: boolean): void {
    this.featureOn = value;
    this.repo.setExperimentalEnabled(value);
    if (!value) {
      this.resetBrowse();
      this.closeAddServer();
      this.showManualDlna = false;
      NetworkPlayback.stopProxy().catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'proxy stop on flag off failed code=%{public}d', err.code);
      });
    } else {
      this.refreshServers();
    }
  }

  private refreshServers(): void {
    this.servers = this.repo.servers();
  }

  private openAddServer(): void {
    this.cancelManualDlna();
    this.showAddServer = true;
    this.nameInput = '';
    this.urlInput = '';
    this.userInput = '';
    this.passInput = '';
    this.addRememberPassword = false;
  }

  private closeAddServer(): void {
    this.showAddServer = false;
    this.passInput = '';
    this.addRememberPassword = false;
  }

  private closePasswordFix(): void {
    this.showPasswordFix = false;
    this.fixPasswordInput = '';
    this.fixRememberPassword = false;
  }

  private reportPasswordResult(result: WebDavPasswordResult): boolean {
    switch (result) {
      case WebDavPasswordResult.SAVED:
        this.toast($r('app.string.network_password_saved'));
        return true;
      case WebDavPasswordResult.SESSION:
        this.toast($r('app.string.network_credential_session'));
        return true;
      case WebDavPasswordResult.SESSION_UNSUPPORTED:
        this.toast($r('app.string.network_credential_memory'));
        return true;
      case WebDavPasswordResult.LOCKED:
        this.toast($r('app.string.network_password_save_locked'));
        return false;
      default:
        this.toast($r('app.string.network_password_save_failed'));
        return false;
    }
  }

  private async saveServer(): Promise<void> {
    const generation: number = this.requestGeneration;
    const sameSession: () => boolean = this.captureWebDavSession();
    const active = (): boolean => this.isCurrent(generation) && sameSession();
    if (!active() || this.mode !== MODE_LIST) {
      return;
    }
    let normalized: string = '';
    try {
      normalized = validateWebDavUrl(this.urlInput);
    } catch (err) {
      if (this.urlInput.trim().length === 0) {
        this.toast($r('app.string.network_webdav_url_required'));
      } else if (err instanceof NetworkFailure && err.kind === NetworkFailureKind.UNSUPPORTED) {
        this.toast($r('app.string.network_webdav_url_scheme'));
      } else {
        this.toast($r('app.string.network_webdav_url_invalid'));
      }
      return;
    }
    const record: WebDavServerRecord = this.repo.addServer(this.nameInput, normalized, this.userInput);
    const password: string = this.passInput;
    const remember: boolean = this.addRememberPassword;
    this.closeAddServer();
    if (record.username.length === 0) {
      this.refreshServers();
      this.toast($r('app.string.network_saved'));
      return;
    }
    const result: WebDavPasswordResult = await CredentialStore.instance().putWebDav(
      record.id, password, remember, active);
    if (this.alive) {
      this.refreshServers();
    }
    if (active()) {
      this.reportPasswordResult(result);
    }
  }

  invalidateForgetConfirmation(): void {
    this.forgetConfirmation++;
  }

  private confirmForgetPassword(server: WebDavServerRecord): void {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (!this.alive || !this.credentialActionsVisible || this.forgetBusy || session < 0) {
      return;
    }
    const confirmation: number = ++this.forgetConfirmation;
    const sameSession = (): boolean => lock.foregroundSession() === session;
    const canReport = (): boolean => this.alive && this.credentialActionsVisible && sameSession() &&
      this.forgetConfirmation === confirmation;
    AlertDialog.show({
      title: $r('app.string.network_webdav_forget_action'),
      message: $r('app.string.network_webdav_forget_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => { if (canReport()) { this.invalidateForgetConfirmation(); } }
      },
      secondaryButton: {
        value: $r('app.string.network_webdav_forget_action'),
        fontColor: $r('app.color.danger'),
        action: (): void => { void this.forgetPassword(server.id, sameSession, canReport); }
      }
    });
  }

  private async forgetPassword(serverId: string, sameSession: () => boolean, canReport: () => boolean): Promise<void> {
    if (this.forgetBusy || !canReport()) {
      return;
    }
    this.forgetBusy = true;
    try {
      const result: WebDavForgetResult = await CredentialStore.instance().forgetWebDav(serverId, sameSession)
        .catch((): WebDavForgetResult => WebDavForgetResult.UNCONFIRMED);
      if (canReport()) {
        this.refreshServers();
        switch (result) {
          case WebDavForgetResult.CLEARED:
            this.toast($r('app.string.network_webdav_forget_done'));
            break;
          case WebDavForgetResult.STATUS_NOT_SAVED:
            this.toast($r('app.string.network_webdav_forget_status_failed'));
            break;
          case WebDavForgetResult.SKIPPED:
            this.toast($r('app.string.network_webdav_forget_unavailable'));
            break;
          default:
            this.toast($r('app.string.network_webdav_forget_failed'));
        }
      }
    } finally {
      if (canReport()) {
        this.invalidateForgetConfirmation();
      }
      this.forgetBusy = false;
    }
  }

  private confirmDeleteServer(server: WebDavServerRecord): void {
    AlertDialog.show({
      title: $r('app.string.network_webdav_delete_title'),
      message: $r('app.string.network_webdav_delete_body'),
      primaryButton: {
        value: $r('app.string.network_action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.network_action_delete'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteServer(server).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'delete server failed code=%{public}d', err.code);
          });
        }
      }
    });
  }

  private async deleteServer(server: WebDavServerRecord): Promise<void> {
    const generation: number = this.requestGeneration;
    if (!this.isCurrent(generation) || this.deletingServers.has(server.id)) {
      return;
    }
    this.deletingServers.add(server.id);
    try {
      const removed: boolean = await CredentialStore.instance().removeWebDav(server.id);
      if (!removed) {
        if (this.isCurrent(generation)) {
          this.toast($r('app.string.network_delete_record_failed'));
        }
        return;
      }
      this.refreshServers();
      const notify: boolean = this.isCurrent(generation);
      if (this.currentServer?.id === server.id) {
        this.resetBrowse();
      }
      if (notify) {
        this.toast($r('app.string.network_deleted'));
      }
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.toast($r('app.string.network_delete_credential_failed'));
      }
    } finally {
      this.deletingServers.delete(server.id);
    }
  }

  private async browseServer(server: WebDavServerRecord): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST || this.deletingServers.has(server.id) ||
      !this.servers.some((candidate: WebDavServerRecord): boolean => candidate.id === server.id)) {
      return;
    }
    this.resetBrowse();
    this.currentServer = server;
    this.currentDevice = undefined;
    this.rangeWarning = '';
    this.mode = MODE_WEBDAV;
    this.entries = [];
    this.errorText = undefined;
    const root: string = normalizeDirectoryUrl(server.url);
    this.paths = [new BrowsePath(server.name, root, '')];
    if (!WebDavClient.supportsBrowse()) {
      this.errorText = $r('app.string.network_error_browse_api', deviceInfo.sdkApiVersion);
      return;
    }
    await this.loadWebDav(root);
  }

  private async loadWebDav(url: string, sameSession?: () => boolean): Promise<void> {
    const server: WebDavServerRecord | undefined = this.currentServer;
    const sessionCurrent: () => boolean = sameSession ?? this.captureWebDavSession();
    if (!sessionCurrent() || !this.isCurrent(this.requestGeneration) ||
      this.mode !== MODE_WEBDAV || server === undefined) {
      return;
    }
    const generation: number = this.nextRequest();
    const active = (): boolean => this.isCurrent(generation) && sessionCurrent();
    this.loading = true;
    this.errorText = undefined;
    this.errorKind = '';
    this.closePasswordFix();
    this.entriesGeneration = generation;
    this.entries = [];
    this.statusText = undefined;
    try {
      const directory: WebDavRequest = await WebDavClient.authorize(server, url, active);
      if (!active()) {
        return;
      }
      const list: RemoteEntry[] = await WebDavClient.list(directory, active);
      if (!active()) {
        return;
      }
      this.entries = list;
      this.statusText = this.entryCountText(list.length);
    } catch (err) {
      if (active()) {
        this.errorText = this.failureMessage(err);
        this.errorKind = err instanceof NetworkFailure ? (err as NetworkFailure).kind : '';
      }
    } finally {
      if (this.isCurrent(generation)) {
        this.loading = false;
      }
    }
  }

  private async scanDevices(): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST || this.scanning) {
      return;
    }
    const generation: number = this.nextRequest();
    this.scanning = true;
    this.errorText = undefined;
    this.statusText = undefined;
    this.devices = [];
    try {
      const found: DlnaDevice[] = await DlnaDiscovery.scan('', 4200,
        (): boolean => this.isCurrent(generation));
      if (!this.isCurrent(generation)) {
        return;
      }
      this.devices = found;
      this.statusText = this.deviceCountText(found.length);
      if (found.length === 0) {
        this.errorText = $r('app.string.network_no_devices');
      }
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.errorText = this.failureMessage(err);
      }
    } finally {
      if (this.isCurrent(generation)) {
        this.scanning = false;
      }
    }
  }

  private openManualDlna(): void {
    this.cancelManualDlna();
    this.showManualDlna = true;
    this.closeAddServer();
  }

  private cancelManualDlna(): void {
    if (this.manualDlnaPending) {
      this.nextRequest();
    }
    this.showManualDlna = false;
    this.manualInput = '';
  }

  private async addManualDlna(): Promise<void> {
    if (!this.showManualDlna || !this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST) {
      return;
    }
    const input: string = this.manualInput.trim();
    if (input.length === 0) {
      this.toast($r('app.string.network_manual_invalid'));
      return;
    }
    const generation: number = this.nextRequest();
    this.manualDlnaPending = true;
    this.loading = true;
    this.errorText = undefined;
    try {
      if (input.indexOf('://') >= 0) {
        const device: DlnaDevice = await DlnaClient.describeLocation(input, true);
        if (!this.isCurrent(generation)) {
          return;
        }
        this.mergeDevice(device);
      } else if (input.indexOf(':') >= 0) {
        const urlText: string = 'http://' + input + (input.indexOf('/') >= 0 ? '' : '/desc.xml');
        const device: DlnaDevice = await DlnaClient.describeLocation(urlText, true);
        if (!this.isCurrent(generation)) {
          return;
        }
        this.mergeDevice(device);
      } else {
        const found: DlnaDevice[] = await DlnaDiscovery.scan(input, 2600,
          (): boolean => this.isCurrent(generation));
        if (!this.isCurrent(generation)) {
          return;
        }
        if (found.length === 0) {
          this.errorText = $r('app.string.network_manual_not_found');
          this.toast($r('app.string.network_dlna_manual_failed'));
          return;
        }
        for (let i = 0; i < found.length; i++) {
          this.mergeDevice(found[i]);
        }
      }
      if (this.isCurrent(generation)) {
        this.showManualDlna = false;
        this.manualInput = '';
        this.toast($r('app.string.network_device_added'));
      }
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.errorText = this.failureMessage(err);
        this.toast($r('app.string.network_dlna_manual_failed'));
      }
    } finally {
      if (this.isCurrent(generation)) {
        this.manualDlnaPending = false;
        this.loading = false;
      }
    }
  }

  private mergeDevice(device: DlnaDevice): void {
    const next: DlnaDevice[] = [];
    let replaced: boolean = false;
    for (let i = 0; i < this.devices.length; i++) {
      if (this.devices[i].location === device.location) {
        next.push(device);
        replaced = true;
      } else {
        next.push(this.devices[i]);
      }
    }
    if (!replaced) {
      next.push(device);
    }
    this.devices = next;
    this.statusText = this.deviceCountText(this.devices.length);
  }

  private confirmConnectDevice(device: DlnaDevice): void {
    AlertDialog.show({
      title: $r('app.string.network_dlna_connect_title'),
      message: $r('app.string.network_dlna_connect_body'),
      primaryButton: {
        value: $r('app.string.network_action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.network_action_connect'),
        action: (): void => {
          this.connectDevice(device).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'connect device failed code=%{public}d', err.code);
          });
        }
      }
    });
  }

  private async connectDevice(device: DlnaDevice): Promise<void> {
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_LIST) {
      return;
    }
    const generation: number = this.nextRequest();
    this.loading = true;
    this.errorText = undefined;
    try {
      let resolved: DlnaDevice = device;
      if (device.controlUrl.length === 0) {
        resolved = await DlnaClient.describeLocation(device.location, device.manual);
      }
      if (!this.isCurrent(generation)) {
        return;
      }
      this.currentDevice = resolved;
      this.currentServer = undefined;
      this.rangeWarning = '';
      this.mode = MODE_DLNA;
      this.paths = [new BrowsePath(resolved.name, resolved.location, '0')];
      this.entries = [];
      await this.loadDlna('0', false);
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.errorText = this.failureMessage(err);
      }
    } finally {
      if (this.isCurrent(generation)) {
        this.loading = false;
      }
    }
  }

  private async loadDlna(objectId: string, append: boolean): Promise<void> {
    const device: DlnaDevice | undefined = this.currentDevice;
    if (!this.isCurrent(this.requestGeneration) || this.mode !== MODE_DLNA || device === undefined ||
      (append && (this.loading || !this.dlnaHasMore))) {
      return;
    }
    const generation: number = this.nextRequest();
    const startIndex: number = append ? this.nextDlnaIndex : 0;
    this.loading = true;
    this.errorText = undefined;
    this.errorKind = '';
    if (!append) {
      this.entriesGeneration = generation;
      this.entries = [];
      this.nextDlnaIndex = 0;
      this.dlnaHasMore = false;
      this.statusText = undefined;
    }
    try {
      const page: BrowsePage = await DlnaClient.browse(device, objectId, startIndex, 200);
      if (!this.isCurrent(generation)) {
        return;
      }
      if (append) {
        const seen: Set<string> = new Set<string>(this.entries.map((entry: RemoteEntry): string => entry.key()));
        this.entries = this.entries.concat(page.entries.filter((entry: RemoteEntry): boolean => !seen.has(entry.key())));
      } else {
        this.entries = page.entries;
      }
      this.nextDlnaIndex = page.nextIndex;
      this.dlnaHasMore = page.hasMore;
      this.statusText = this.entryCountText(this.entries.length, page.totalMatches);
    } catch (err) {
      if (this.isCurrent(generation)) {
        this.errorText = this.failureMessage(err);
        this.errorKind = err instanceof NetworkFailure ? (err as NetworkFailure).kind : '';
      }
    } finally {
      if (this.isCurrent(generation)) {
        this.loading = false;
      }
    }
  }

  private async saveFixedPassword(): Promise<void> {
    const server: WebDavServerRecord | undefined = this.currentServer;
    const path: BrowsePath | undefined = this.currentPath();
    const generation: number = this.requestGeneration;
    const sameSession: () => boolean = this.captureWebDavSession();
    const active = (): boolean => this.isCurrent(generation) && sameSession();
    if (!active() || this.mode !== MODE_WEBDAV || server === undefined || server.username.length === 0 ||
      path === undefined ||
      this.deletingServers.has(server.id) || this.errorKind === NetworkFailureKind.AUTH_UNSUPPORTED) {
      return;
    }
    const password: string = this.fixPasswordInput;
    const remember: boolean = this.fixRememberPassword;
    this.closePasswordFix();
    const result: WebDavPasswordResult = await CredentialStore.instance().putWebDav(
      server.id, password, remember, active);
    if (active() && this.reportPasswordResult(result)) {
      await this.loadWebDav(path.url, sameSession);
    }
  }

  private currentPath(): BrowsePath | undefined {
    return this.paths.length > 0 ? this.paths[this.paths.length - 1] : undefined;
  }

  private currentTitle(): string {
    if (this.mode === MODE_WEBDAV && this.currentServer !== undefined) {
      return this.currentServer.name;
    }
    if (this.mode === MODE_DLNA && this.currentDevice !== undefined) {
      return this.currentDevice.name;
    }
    return '';
  }

  private pathLabel(): string {
    if (this.paths.length <= 1) {
      return '';
    }
    const labels: string[] = [];
    for (let i = 1; i < this.paths.length; i++) {
      labels.push(this.paths[i].label);
    }
    return labels.join(' / ');
  }

  private async backFromBrowse(): Promise<void> {
    if (this.paths.length <= 1) {
      this.resetBrowse();
      return;
    }
    this.paths.pop();
    const path: BrowsePath | undefined = this.currentPath();
    if (path === undefined) {
      return;
    }
    if (this.mode === MODE_WEBDAV) {
      await this.loadWebDav(path.url);
    } else {
      await this.loadDlna(path.objectId, false);
    }
  }

  private async refreshBrowse(): Promise<void> {
    const path: BrowsePath | undefined = this.currentPath();
    if (path === undefined || this.errorKind === NetworkFailureKind.AUTH_UNSUPPORTED) {
      return;
    }
    if (this.mode === MODE_WEBDAV) {
      await this.loadWebDav(path.url);
    } else {
      await this.loadDlna(path.objectId, false);
    }
  }

  private async retryCurrent(): Promise<void> {
    if (this.mode === MODE_LIST) {
      await this.scanDevices();
      return;
    }
    await this.refreshBrowse();
  }

  private openEntry(entry: RemoteEntry): void {
    if (!this.isCurrent(this.requestGeneration) || this.entries.indexOf(entry) < 0) {
      return;
    }
    if (entry.isDir) {
      if (this.mode === MODE_WEBDAV) {
        const url: string = normalizeDirectoryUrl(entry.url);
        this.paths.push(new BrowsePath(entry.name, url, ''));
        this.loadWebDav(url).catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'open webdav dir failed code=%{public}d', err.code);
        });
      } else {
        this.paths.push(new BrowsePath(entry.name, entry.url, entry.id));
        this.loadDlna(entry.id, false).catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'open dlna container failed code=%{public}d', err.code);
        });
      }
      return;
    }
    this.playEntry(entry).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'play entry failed code=%{public}d', err.code);
    });
  }

  private async playEntry(entry: RemoteEntry): Promise<void> {
    const generation: number = this.requestGeneration;
    if (!this.isCurrent(generation) || this.loading) {
      return;
    }
    if (!entry.playable) {
      this.toast($r('app.string.network_play_unsupported'));
      return;
    }
    this.loading = true;
    this.rangeWarning = '';
    const isCurrent: () => boolean = (): boolean => this.isCurrent(generation);
    try {
      let result: NetworkPlaybackResult;
      if (this.mode === MODE_WEBDAV && this.currentServer !== undefined) {
        result = await NetworkPlayback.playWebDav(this.getUIContext(), this.currentServer, entry, isCurrent);
      } else if (this.mode === MODE_DLNA && this.currentDevice !== undefined) {
        result = await NetworkPlayback.playDlna(this.getUIContext(), entry, isCurrent);
      } else {
        this.toast($r('app.string.network_source_unavailable'));
        return;
      }
      if (!isCurrent()) {
        return;
      }
      if (!result.ok) {
        if (this.mode === MODE_DLNA && result.failureKind === NetworkFailureKind.UNSUPPORTED) {
          this.toast($r('app.string.network_play_requires_http'));
        } else {
          this.toast(result.failureKind === undefined ? $r('app.string.network_play_failed') :
            networkErrorText(result.failureKind, result.statusCode));
        }
      } else if (result.warning.length > 0) {
        this.rangeWarning = result.warning;
        this.toast($r('app.string.network_range_warning'));
      }
    } finally {
      if (isCurrent()) {
        this.loading = false;
      }
    }
  }

  private downloadErrorText(key: string): Resource {
    if (key === DownloadErrorKey.NETWORK_DISABLED) {
      return $r('app.string.privacy_network_off');
    }
    if (key === DownloadErrorKey.INVALID_URL) {
      return $r('app.string.download_error_invalid_url');
    }
    if (key === DownloadErrorKey.UNSUPPORTED_SCHEME) {
      return $r('app.string.download_error_unsupported_scheme');
    }
    if (key === DownloadErrorKey.CREDENTIALS_IN_URL) {
      return $r('app.string.download_error_credentials_in_url');
    }
    if (key === DownloadErrorKey.SENSITIVE_QUERY) {
      return $r('app.string.download_error_sensitive_query');
    }
    if (key === DownloadErrorKey.UNSUPPORTED_TYPE) {
      return $r('app.string.download_error_unsupported_type');
    }
    if (key === DownloadErrorKey.HLS) {
      return $r('app.string.download_error_hls');
    }
    if (key === DownloadErrorKey.DASH) {
      return $r('app.string.download_error_dash');
    }
    if (key === DownloadErrorKey.DUPLICATE) {
      return $r('app.string.download_error_duplicate');
    }
    if (key === DownloadErrorKey.TASK_LIMIT) {
      return $r('app.string.download_error_task_limit');
    }
    if (key === DownloadErrorKey.SPACE) {
      return $r('app.string.download_error_space');
    }
    if (key === DownloadErrorKey.SAVE) {
      return $r('app.string.download_error_save');
    }
    return $r('app.string.download_error_unknown');
  }

  private async downloadEntry(entry: RemoteEntry): Promise<void> {
    const generation: number = this.requestGeneration;
    const mode: string = this.mode;
    const server: WebDavServerRecord | undefined = this.currentServer;
    const sameSession: (() => boolean) | undefined = mode === MODE_WEBDAV ? this.captureWebDavSession() : undefined;
    const active = (): boolean => this.isCurrent(generation) && (sameSession === undefined || sameSession());
    if (!active() || this.entries.indexOf(entry) < 0 ||
      (mode !== MODE_WEBDAV && mode !== MODE_DLNA)) {
      return;
    }
    if (entry.isDir || !entry.playable) {
      this.toast($r('app.string.network_play_unsupported'));
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    try {
      await DownloadService.instance().init(context);
      if (!active()) {
        return;
      }
      const input: DownloadRequest = new DownloadRequest();
      input.url = entry.url;
      input.title = entry.name;
      input.fileName = entry.name;
      input.mime = entry.mime;
      input.size = entry.size;
      input.source = mode;
      if (mode === MODE_WEBDAV) {
        if (server === undefined) {
          return;
        }
        const file: WebDavRequest = await WebDavClient.authorize(server, entry.url, active);
        if (!active()) {
          return;
        }
        input.url = file.url;
        input.header = file.headers;
      }
      await DownloadService.instance().enqueue(input);
      if (active()) {
        this.downloadCount = DownloadService.instance().activeCount();
        this.toast($r('app.string.download_toast_queued'));
      }
    } catch (err) {
      if (!active()) {
        return;
      }
      if (err instanceof NetworkFailure) {
        this.toast(networkErrorText(err.kind, err.statusCode));
      } else if (err instanceof NetworkConsentError) {
        this.toast($r('app.string.privacy_network_off'));
      } else if (err instanceof DownloadFailure) {
        this.toast(this.downloadErrorText(err.key));
      } else {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'download enqueue failed code=%{public}d', e.code);
        this.toast($r('app.string.download_error_unknown'));
      }
    }
  }

  private failureMessage(err: Error): Resource {
    if (err instanceof NetworkConsentError) {
      return $r('app.string.privacy_network_off');
    }
    if (err instanceof NetworkFailure) {
      return networkErrorText(err.kind, err.statusCode);
    }
    const e: BusinessError = err as BusinessError;
    return Number.isFinite(e.code) && e.code !== 0 ? $r('app.string.network_error_with_code', e.code) :
      $r('app.string.network_error_unknown');
  }

  private deviceCountText(count: number): Resource {
    return count === 1 ? $r('app.string.network_status_one_device') :
      $r('app.string.network_status_device_count', count);
  }

  private entryCountText(count: number, total: number = 0): Resource {
    if (total > 0) {
      return $r('app.string.network_status_entries_shown', count, total);
    }
    return count === 1 ? $r('app.string.network_status_one_entry') :
      $r('app.string.network_status_entry_count', count);
  }

  private entryActionText(entry: RemoteEntry): Resource {
    if (entry.isDir) {
      return $r('app.string.network_a11y_open_folder', entry.name);
    }
    return entry.playable ? $r('app.string.network_a11y_play_entry', entry.name) :
      $r('app.string.network_a11y_unsupported_entry', entry.name);
  }

  private metaLine(entry: RemoteEntry): Resource | string {
    if (entry.isDir) {
      return $r('app.string.network_folder');
    }
    const parts: string[] = [];
    if (entry.size >= 0) {
      parts.push(formatSize(entry.size));
    }
    if (entry.durationMs > 0) {
      parts.push(formatDurationShort(entry.durationMs));
    }
    if (entry.mtimeMs > 0) {
      parts.push(formatMtime(entry.mtimeMs));
    }
    if (parts.length === 0) {
      return entry.mime.length > 0 ? entry.mime : $r('app.string.network_file');
    }
    return parts.join(' · ');
  }

  private hasMore(): boolean {
    return this.mode === MODE_DLNA && this.dlnaHasMore;
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Text($r('app.string.network_title'))
          .fontSize($r('app.float.h1_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text($r('app.string.network_subtitle'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button(this.downloadCount > 0 ?
        $r('app.string.download_action_open_count', this.downloadCount.toString()) :
        $r('app.string.download_action_open'))
        .height(44)
        .fontSize($r('app.float.micro_font_size'))
        .backgroundColor($r('app.color.chip_background'))
        .fontColor($r('app.color.text_primary'))
        .accessibilityText($r('app.string.download_a11y_open'))
        .onClick((): void => {
          router.pushUrl({ url: 'pages/DownloadsPage' }).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'open downloads failed code=%{public}d', err.code);
            this.toast($r('app.string.download_error_open'));
          });
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private flagCard() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Text($r('app.string.network_flag_label'))
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.network_flag_body'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.featureOn })
          .accessibilityText($r('app.string.network_flag_label'))
          .onChange((isOn: boolean): void => {
            this.setEnabled(isOn);
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private warningCard() {
    Column({ space: 5 }) {
      Text($r('app.string.network_experimental_title'))
        .fontSize($r('app.float.caption_font_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.danger'))
        .width('100%')
      Text($r('app.string.network_experimental_body'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Text($r('app.string.network_no_smb'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.warning_soft'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private disabledCard() {
    Column({ space: 6 }) {
      Text($r('app.string.network_flag_off_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text($r('app.string.network_flag_off_body'))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    }
    .width('100%')
    .padding(18)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private emptyState(title: Resource, body: Resource) {
    Column({ space: 5 }) {
      Text(title)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text(body)
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private addServerForm() {
    Column({ space: 10 }) {
      Text($r('app.string.network_webdav_add_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      TextInput({ text: this.nameInput, placeholder: $r('app.string.network_name_hint') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.nameInput = value;
        })
      TextInput({ text: this.urlInput, placeholder: $r('app.string.network_url_hint') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.urlInput = value;
        })
      TextInput({ text: this.userInput, placeholder: $r('app.string.network_user_hint') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.userInput = value;
          if (value.trim().length === 0) {
            this.addRememberPassword = false;
          }
        })
      TextInput({ text: this.passInput, placeholder: $r('app.string.network_password_hint') })
        .type(InputType.Password)
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.passInput = value;
        })
      Row({ space: 8 }) {
        Checkbox({ name: 'webdav-remember-new' })
          .select(this.addRememberPassword)
          .selectedColor($r('app.color.accent'))
          .enabled(this.userInput.trim().length > 0)
          .accessibilityText($r('app.string.network_remember_password'))
          .onChange((selected: boolean): void => { this.addRememberPassword = selected; })
        Text($r('app.string.network_remember_password'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      Text($r('app.string.network_https_warning'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.danger'))
        .width('100%')
      Row({ space: 8 }) {
        Button($r('app.string.network_action_cancel'))
          .height(44)
          .layoutWeight(1)
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.closeAddServer();
          })
        Button($r('app.string.network_action_save'))
          .height(44)
          .layoutWeight(1)
          .onClick((): void => {
            this.saveServer().catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'save server failed code=%{public}d', err.code);
            });
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private manualDlnaForm() {
    Column({ space: 10 }) {
      Text($r('app.string.network_dlna_manual_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text($r('app.string.network_dlna_manual_body'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      TextInput({ text: this.manualInput, placeholder: $r('app.string.network_dlna_manual_hint') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.manualInput = value;
        })
      Text($r('app.string.network_manual_scan_hint'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
      Row({ space: 8 }) {
        Button($r('app.string.network_action_cancel'))
          .height(44)
          .layoutWeight(1)
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.cancelManualDlna();
          })
        Button($r('app.string.network_action_add'))
          .height(44)
          .layoutWeight(1)
          .onClick((): void => {
            this.addManualDlna().catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'manual dlna failed code=%{public}d', err.code);
            });
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private serverCard(server: WebDavServerRecord) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(server.name)
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(server.username.length > 0 ? server.username : $r('app.string.network_webdav_anonymous'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      Text(hostLabel(server.url))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (!WebDavClient.supportsBrowse()) {
        Text($r('app.string.network_webdav_requires_api_short'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .width('100%')
      }
      Row({ space: 8 }) {
        Button($r('app.string.network_action_browse'))
          .height(44)
          .layoutWeight(1)
          .enabled(WebDavClient.supportsBrowse())
          .onClick((): void => {
            this.browseServer(server).catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'browse server failed code=%{public}d', err.code);
            });
          })
        Button($r('app.string.network_action_delete'))
          .height(44)
          .fontColor($r('app.color.danger'))
          .backgroundColor($r('app.color.danger_soft'))
          .onClick((): void => {
            this.confirmDeleteServer(server);
          })
      }
      .width('100%')
      Button($r('app.string.network_webdav_forget_action'))
        .height(44)
        .enabled(this.credentialActionsVisible && !this.forgetBusy)
        .backgroundColor($r('app.color.chip_background'))
        .fontColor($r('app.color.text_primary'))
        .onClick((): void => { this.confirmForgetPassword(server); })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_s'))
  }

  @Builder
  private deviceCard(device: DlnaDevice) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(device.name)
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (device.manual) {
          Text($r('app.string.network_action_manual'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.accent'))
            .padding({ left: 6, right: 6 })
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(6)
        }
      }
      .width('100%')
      Text(device.model.length > 0 ? device.model + ' · ' + hostLabel(device.location) :
        hostLabel(device.location))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Button($r('app.string.network_action_connect'))
        .height(44)
        .width('100%')
        .onClick((): void => {
          this.confirmConnectDevice(device);
        })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_s'))
  }

  @Builder
  private flvLiveEntry() {
    Column({ space: 8 }) {
      if (this.showFlvForm) {
        TextInput({ text: this.flvUrlInput, placeholder: $r('app.string.network_flv_url_hint') })
          .width('100%')
          .height(44)
          .type(InputType.URL)
          .maxLength(8192)
          .enabled(!this.flvOpening)
          .accessibilityText($r('app.string.network_flv_url_hint'))
          .onChange((value: string): void => {
            this.flvUrlInput = value;
          })
        Row({ space: 8 }) {
          Button($r('app.string.action_cancel'))
            .height(44)
            .enabled(!this.flvOpening)
            .onClick((): void => this.closeFlvForm())
          Button($r('app.string.network_flv_play'))
            .height(44)
            .enabled(!this.flvOpening && this.flvUrlInput.trim().length > 0)
            .onClick((): void => {
              this.playFlvLive();
            })
        }
      } else {
        Button($r('app.string.network_flv_play'))
          .height(44)
          .onClick((): void => {
            this.showFlvForm = true;
          })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private listMode() {
    Column({ space: 14 }) {
      this.flvLiveEntry()
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text($r('app.string.network_webdav_section'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Button($r('app.string.network_webdav_add'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .onClick((): void => {
              this.openAddServer();
            })
        }
        .width('100%')
        if (this.showAddServer) {
          this.addServerForm()
        }
        if (this.servers.length === 0) {
          this.emptyState($r('app.string.network_webdav_empty'), $r('app.string.network_webdav_empty_body'))
        } else {
          ForEach(this.servers, (server: WebDavServerRecord): void => {
            this.serverCard(server)
          }, (server: WebDavServerRecord): string => server.id)
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius($r('app.float.radius_m'))
      .alignItems(HorizontalAlign.Start)

      Column({ space: 10 }) {
        Column({ space: 8 }) {
          Text($r('app.string.network_dlna_section'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 8 }) {
            Button($r('app.string.network_dlna_manual'))
              .height(44)
              .layoutWeight(1)
              .fontSize($r('app.float.micro_font_size'))
              .backgroundColor($r('app.color.chip_background'))
              .fontColor($r('app.color.text_primary'))
              .onClick((): void => {
                this.openManualDlna();
              })
            Button($r('app.string.network_dlna_scan'))
              .height(44)
              .layoutWeight(1)
              .fontSize($r('app.float.micro_font_size'))
              .enabled(!this.scanning)
              .onClick((): void => {
                this.scanDevices().catch((err: BusinessError): void => {
                  hilog.warn(DOMAIN, TAG, 'scan devices failed code=%{public}d', err.code);
                });
              })
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        Text($r('app.string.network_scan_hint'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
        if (this.showManualDlna) {
          this.manualDlnaForm()
        }
        if (this.scanning) {
          Row({ space: 8 }) {
            LoadingProgress().width(22).height(22)
            Text($r('app.string.network_dlna_scanning'))
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
        }
        if (this.devices.length === 0 && !this.scanning) {
          this.emptyState($r('app.string.network_dlna_empty'), $r('app.string.network_dlna_empty_body'))
        } else {
          ForEach(this.devices, (device: DlnaDevice): void => {
            this.deviceCard(device)
          }, (device: DlnaDevice): string => device.key())
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 14, bottom: 18 })
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius($r('app.float.radius_m'))
      .alignItems(HorizontalAlign.Start)

      if (this.errorText !== undefined) {
        this.errorCard()
      }
      if (this.statusText !== undefined) {
        Text(this.statusText)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private errorCard() {
    Column({ space: 6 }) {
      Text($r('app.string.network_error_title'))
        .fontSize($r('app.float.caption_font_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.danger'))
        .width('100%')
      Text(this.errorText)
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      if (this.errorKind !== NetworkFailureKind.AUTH_UNSUPPORTED) {
        Button($r('app.string.network_action_retry'))
          .height(44)
          .onClick((): void => {
            this.retryCurrent().catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'retry failed code=%{public}d', err.code);
            });
          })
      }
      if (this.mode === MODE_WEBDAV && this.currentServer !== undefined && this.currentServer.username.length > 0 &&
        (this.errorKind === NetworkFailureKind.AUTH ||
          this.errorKind === NetworkFailureKind.CREDENTIAL)) {
        if (this.showPasswordFix) {
          Text($r('app.string.network_password_retry_title'))
            .fontSize($r('app.float.caption_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.network_password_retry_body'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          TextInput({ text: this.fixPasswordInput, placeholder: $r('app.string.network_password_hint') })
            .type(InputType.Password)
            .height(44)
            .backgroundColor($r('app.color.input_background'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((value: string): void => {
              this.fixPasswordInput = value;
            })
          Row({ space: 8 }) {
            Checkbox({ name: 'webdav-remember-retry' })
              .select(this.fixRememberPassword)
              .selectedColor($r('app.color.accent'))
              .accessibilityText($r('app.string.network_remember_password'))
              .onChange((selected: boolean): void => { this.fixRememberPassword = selected; })
            Text($r('app.string.network_remember_password'))
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_primary'))
          }
          .width('100%')
          Row({ space: 8 }) {
            Button($r('app.string.network_action_cancel'))
              .height(44)
              .layoutWeight(1)
              .backgroundColor($r('app.color.chip_background'))
              .fontColor($r('app.color.text_primary'))
              .onClick((): void => {
                this.closePasswordFix();
              })
            Button($r('app.string.network_action_save'))
              .height(44)
              .layoutWeight(1)
              .onClick((): void => {
                this.saveFixedPassword().catch((err: BusinessError): void => {
                  hilog.warn(DOMAIN, TAG, 'save fixed password failed code=%{public}d', err.code);
                });
              })
          }
          .width('100%')
        } else {
          Button($r('app.string.network_reenter_password'))
            .height(44)
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              this.showPasswordFix = true;
              this.fixPasswordInput = '';
              this.fixRememberPassword = false;
            })
        }
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.danger_soft'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private entryRow(entry: RemoteEntry) {
    Row({ space: 6 }) {
      Row({ space: 10 }) {
        Text(entry.isDir ? '▸' : (entry.playable ? '▶' : '▤'))
          .fontSize(18)
          .fontColor(entry.isDir ? $r('app.color.accent') : $r('app.color.text_secondary'))
          .width(24)
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(entry.name)
              .fontSize($r('app.float.body_font_size'))
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (!entry.isDir && !entry.playable) {
              Text($r('app.string.network_unsupported_tag'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.danger'))
                .padding({ left: 6, right: 6 })
                .backgroundColor($r('app.color.danger_soft'))
                .borderRadius(6)
            }
          }
          .width('100%')
          Text(this.metaLine(entry))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .focusable(true)
      .accessibilityGroup(true)
      .accessibilityLevel('yes')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.entryActionText(entry))
      .onClick((): void => {
        this.openEntry(entry);
      })
      if (!entry.isDir && entry.playable) {
        Text('↓')
          .fontSize(20)
          .fontColor($r('app.color.accent'))
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .focusable(true)
          .accessibilityLevel('yes')
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText($r('app.string.network_a11y_download_entry', entry.name))
          .onClick((): void => {
            this.downloadEntry(entry).catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'download entry failed code=%{public}d', err.code);
            });
          })
      } else {
        Text(entry.isDir ? $r('app.string.network_folder') : '')
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_tertiary'))
          .padding({ right: 6 })
      }
    }
    .width('100%')
    .height(56)
    .padding({ left: 12, right: 4 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_s'))
  }

  @Builder
  private browseMode() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button($r('app.string.network_action_back'))
          .height(44)
          .fontSize($r('app.float.micro_font_size'))
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.backFromBrowse().catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'browse back failed code=%{public}d', err.code);
            });
          })
        Column({ space: 2 }) {
          Text(this.currentTitle())
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.pathLabel().length > 0 ? this.pathLabel() : $r('app.string.network_browse_root'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button($r('app.string.network_action_refresh'))
          .height(44)
          .fontSize($r('app.float.micro_font_size'))
          .enabled(this.errorKind !== NetworkFailureKind.AUTH_UNSUPPORTED)
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.refreshBrowse().catch((err: BusinessError): void => {
              hilog.warn(DOMAIN, TAG, 'browse refresh failed code=%{public}d', err.code);
            });
          })
      }
      .width('100%')
      .padding(12)
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius($r('app.float.radius_m'))

      if (this.rangeWarning.length > 0) {
        Text($r('app.string.network_range_warning'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .width('100%')
          .padding(10)
          .backgroundColor($r('app.color.warning_soft'))
          .borderRadius($r('app.float.radius_s'))
      }
      if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22)
          Text($r('app.string.network_browse_loading'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(10)
      }
      if (this.errorText !== undefined) {
        this.errorCard()
      }
      if (!this.loading && this.errorText === undefined && this.entries.length === 0 && !this.hasMore()) {
        Column({ space: 6 }) {
          Text($r('app.string.network_browse_empty'))
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.network_browse_empty_body'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        .width('100%')
        .padding(18)
        .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
        .borderRadius($r('app.float.radius_m'))
        .alignItems(HorizontalAlign.Start)
      }
      if (this.entries.length > 0 || this.hasMore()) {
        Column({ space: 6 }) {
          ForEach(this.entries, (entry: RemoteEntry): void => {
            this.entryRow(entry)
          }, (entry: RemoteEntry): string => this.entriesGeneration + '|' + entry.key())
          if (this.hasMore()) {
            Button($r('app.string.network_browse_more'))
              .height(44)
              .width('100%')
              .enabled(!this.loading)
              .onClick((): void => {
                const path: BrowsePath | undefined = this.currentPath();
                if (path !== undefined) {
                  this.loadDlna(path.objectId, true).catch((err: BusinessError): void => {
                    hilog.warn(DOMAIN, TAG, 'load more failed code=%{public}d', err.code);
                  });
                }
              })
          }
          if (this.statusText !== undefined) {
            Text(this.statusText)
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_tertiary'))
              .width('100%')
          }
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.header()
      Scroll() {
        Column({ space: 12 }) {
          Button($r('app.string.diagnostics_title'))
            .height(44)
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              router.pushUrl({ url: 'pages/NetworkDiagnosticsPage' }).catch((): void => {
                this.toast($r('app.string.diagnostics_open_failed'));
              });
            })
          if (this.networkMode !== NetworkConsentMode.NETWORK) {
            Text($r('app.string.privacy_network_off'))
              .fontColor($r('app.color.text_secondary'))
            Button($r('app.string.settings_title'))
              .height(44)
              .onClick((): void => {
                router.pushUrl({ url: 'pages/SettingsPage' }).catch((err: BusinessError): void => {
                  hilog.warn(DOMAIN, TAG, 'open network settings failed code=%{public}d', err.code);
                });
              })
          } else {
            this.flagCard()
          }
          if (this.networkMode === NetworkConsentMode.NETWORK && this.featureOn) {
            this.warningCard()
            if (this.mode === MODE_LIST) {
              this.listMode()
            } else {
              this.browseMode()
            }
          } else if (this.networkMode === NetworkConsentMode.NETWORK) {
            this.disabledCard()
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 820 })
        .padding({ left: 16, right: 16, top: 8, bottom: 120 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
