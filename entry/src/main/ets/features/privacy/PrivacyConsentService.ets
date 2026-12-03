import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'PrivacyConsent';
const PREFS_NAME: string = 'hyplayer_network_privacy';
const CONSENT_KEY: string = 'network.consent';
const CONSENT_VERSION: string = '1';
const NETWORK_RECORD: string = CONSENT_VERSION + ':network';
const LOCAL_RECORD: string = CONSENT_VERSION + ':local';
const PENDING_RECORD: string = CONSENT_VERSION + ':pending';
const OFFLINE_FILE: string = 'network-consent-offline';
const FILE_NOT_FOUND: number = 13900002;
const MODE_KEY: string = 'privacy.network.mode';
const SAVED_KEY: string = 'privacy.network.saved';

export enum NetworkConsentMode {
  UNDECIDED = 0,
  LOCAL = 1,
  NETWORK = 2
}

export class PrivacyConsentService {
  private static value: PrivacyConsentService | undefined = undefined;

  static instance(): PrivacyConsentService {
    if (PrivacyConsentService.value === undefined) {
      PrivacyConsentService.value = new PrivacyConsentService();
    }
    return PrivacyConsentService.value;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private prefs: preferences.Preferences | undefined = undefined;
  private preferencesWriting: boolean = false;
  private modeValue: NetworkConsentMode = NetworkConsentMode.UNDECIDED;
  private savedMode: NetworkConsentMode = NetworkConsentMode.UNDECIDED;
  private epoch: number = 0;
  private choiceRequest: number = 0;
  private writeTail: Promise<void> = Promise.resolve();
  private revocation: Set<() => void> = new Set<() => void>();

  initSync(context: common.UIAbilityContext): void {
    if (this.context !== undefined) {
      return;
    }
    this.context = context;
    if (this.choiceRequest === 0) {
      const record: preferences.ValueType | undefined = this.readPreference();
      const offline: NetworkConsentMode | undefined = this.readOfflineChoice();
      if (offline === NetworkConsentMode.LOCAL || record === LOCAL_RECORD) {
        this.savedMode = NetworkConsentMode.LOCAL;
      } else if (offline === undefined && record === NETWORK_RECORD) {
        this.savedMode = NetworkConsentMode.NETWORK;
      }
      this.modeValue = this.savedMode;
    }
    this.publish();
  }

  mode(): NetworkConsentMode {
    return this.modeValue;
  }

  allowsNetwork(): boolean {
    return this.modeValue === NetworkConsentMode.NETWORK;
  }

  networkEpoch(): number {
    return this.allowsNetwork() ? this.epoch : -1;
  }

  isCurrent(epoch: number): boolean {
    return epoch >= 0 && epoch === this.networkEpoch();
  }

  onRevoked(cancel: () => void): () => void {
    this.revocation.add(cancel);
    return (): void => {
      this.revocation.delete(cancel);
    };
  }

  setNetworkAllowed(allowed: boolean): Promise<boolean> {
    const request: number = ++this.choiceRequest;
    if (allowed) {
      return this.enqueue((): Promise<boolean> => this.enableNetwork(request));
    }
    this.setMode(NetworkConsentMode.LOCAL);
    // Record withdrawal before an earlier async Preferences write can complete.
    const storedOffline: boolean = this.writeOfflineChoice(this.offlinePath(), LOCAL_RECORD);
    if (storedOffline || (!this.preferencesWriting && this.writeLocalPreferenceSync())) {
      this.savedMode = NetworkConsentMode.LOCAL;
      this.publish();
    }
    const syncSaved: boolean = this.savedMode === NetworkConsentMode.LOCAL;
    const preferenceSave: Promise<boolean> = this.enqueue(async (): Promise<boolean> => {
      if (request !== this.choiceRequest) {
        return false;
      }
      const saved: boolean = await this.writePreference(LOCAL_RECORD);
      if (request !== this.choiceRequest) {
        return false;
      }
      if (saved) {
        this.savedMode = NetworkConsentMode.LOCAL;
      }
      this.publish();
      return saved;
    });
    return syncSaved ? Promise.resolve(true) : preferenceSave;
  }

  private enqueue(write: () => Promise<boolean>): Promise<boolean> {
    const result: Promise<boolean> = this.writeTail.then(write);
    this.writeTail = result.then((): void => {}, (): void => {});
    return result;
  }

  private async enableNetwork(request: number): Promise<boolean> {
    if (request !== this.choiceRequest) {
      return false;
    }
    if (this.allowsNetwork()) {
      return true;
    }
    const path: string = this.offlinePath();
    const local: boolean = this.modeValue === NetworkConsentMode.LOCAL;
    if (!this.writeOfflineChoice(path, local ? LOCAL_RECORD : PENDING_RECORD)) {
      return false;
    }
    this.savedMode = local ? NetworkConsentMode.LOCAL : NetworkConsentMode.UNDECIDED;
    this.publish();
    if (!await this.writePreference(NETWORK_RECORD) || request !== this.choiceRequest || !this.clearOfflineChoice(path)) {
      return false;
    }
    this.savedMode = NetworkConsentMode.NETWORK;
    this.setMode(NetworkConsentMode.NETWORK);
    return true;
  }

  private preferencesHandle(): preferences.Preferences | undefined {
    if (this.prefs === undefined && this.context !== undefined) {
      this.prefs = preferences.getPreferencesSync(this.context, { name: PREFS_NAME });
    }
    return this.prefs;
  }

  private readPreference(): preferences.ValueType | undefined {
    try {
      return this.preferencesHandle()?.getSync(CONSENT_KEY, '');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'consent read failed code=%{public}d', e.code ?? 0);
      return undefined;
    }
  }

  private async writePreference(record: string): Promise<boolean> {
    this.preferencesWriting = true;
    try {
      const prefs: preferences.Preferences | undefined = this.preferencesHandle();
      if (prefs === undefined) {
        return false;
      }
      prefs.putSync(CONSENT_KEY, record);
      await prefs.flush();
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'consent save failed code=%{public}d', e.code ?? 0);
      return false;
    } finally {
      this.preferencesWriting = false;
    }
  }

  private writeLocalPreferenceSync(): boolean {
    try {
      const prefs: preferences.Preferences | undefined = this.preferencesHandle();
      if (prefs === undefined) {
        return false;
      }
      prefs.putSync(CONSENT_KEY, LOCAL_RECORD);
      prefs.flushSync();
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'local consent save failed code=%{public}d', e.code ?? 0);
      return false;
    }
  }

  private offlinePath(): string {
    try {
      const directory: string = this.context?.filesDir ?? '';
      return directory.length === 0 ? '' : directory + '/' + OFFLINE_FILE;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'offline consent location unavailable code=%{public}d', e.code ?? 0);
      return '';
    }
  }

  private offlineFile(path: string): fs.Stat | undefined {
    try {
      return fs.lstatSync(path);
    } catch (err) {
      if ((err as BusinessError).code === FILE_NOT_FOUND) {
        return undefined;
      }
      throw err as Error;
    }
  }

  private readOfflineChoice(): NetworkConsentMode | undefined {
    const path: string = this.offlinePath();
    if (path.length === 0) {
      return NetworkConsentMode.UNDECIDED;
    }
    try {
      const directory: string = path.substring(0, path.lastIndexOf('/'));
      if (this.offlineFile(directory)?.isDirectory() !== true) {
        return NetworkConsentMode.UNDECIDED;
      }
      // Read the temporary name first so an atomic rename cannot hide both names.
      const pending: boolean = this.offlineFile(path + '.tmp') !== undefined;
      const file: fs.Stat | undefined = this.offlineFile(path);
      if (file === undefined) {
        return pending ? NetworkConsentMode.UNDECIDED : undefined;
      }
      if (file.isFile() && file.size === LOCAL_RECORD.length &&
        fs.readTextSync(path, { length: LOCAL_RECORD.length }) === LOCAL_RECORD) {
        return NetworkConsentMode.LOCAL;
      }
      return NetworkConsentMode.UNDECIDED;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'offline consent read failed code=%{public}d', e.code ?? 0);
      return NetworkConsentMode.UNDECIDED;
    }
  }

  private writeOfflineChoice(path: string, record: string): boolean {
    if (path.length === 0) {
      return false;
    }
    const temp: string = path + '.tmp';
    try {
      const file: fs.File = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC |
        fs.OpenMode.WRITE_ONLY | fs.OpenMode.NOFOLLOW);
      try {
        if (fs.writeSync(file.fd, record) !== record.length) {
          return false;
        }
        fs.fsyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
      fs.renameSync(temp, path);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'offline consent save failed code=%{public}d', e.code ?? 0);
      return false;
    }
  }

  private clearOfflineChoice(path: string): boolean {
    try {
      fs.unlinkSync(path);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      if (e.code === FILE_NOT_FOUND) {
        return true;
      }
      hilog.warn(DOMAIN, TAG, 'offline consent clear failed code=%{public}d', e.code ?? 0);
      return false;
    }
  }

  private setMode(mode: NetworkConsentMode): void {
    const revoked: boolean = this.allowsNetwork() && mode === NetworkConsentMode.LOCAL;
    this.modeValue = mode;
    if (revoked) {
      this.epoch++;
      const callbacks: (() => void)[] = Array.from(this.revocation);
      for (let i = 0; i < callbacks.length; i++) {
        try {
          callbacks[i]();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'network stop callback failed');
        }
      }
    }
    this.publish();
  }

  private publish(): void {
    try {
      AppStorage.setOrCreate(MODE_KEY, this.modeValue);
      AppStorage.setOrCreate(SAVED_KEY, this.savedMode === this.modeValue);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'consent state publish failed');
    }
  }
}
