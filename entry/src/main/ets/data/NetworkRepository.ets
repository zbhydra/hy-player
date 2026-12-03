/**
 * W2-F8 network-source metadata persistence.
 *
 * Stores WebDAV server metadata (name/url/username) and the experimental flag
 * in preferences. Passwords are NOT part of this schema; they live in
 * CredentialStore (Asset Store or memory fallback).
 */

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { WebDavServerRecord } from '../features/network/NetworkTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkRepository';
const PREFS_NAME: string = 'hyplayer_network';
const KEY_SERVERS: string = 'network.webdav.servers';
const KEY_EXPERIMENTAL: string = 'network.experimental.enabled';
const STORE_VERSION: number = 1;

class NetworkStoreData {
  version: number = STORE_VERSION;
  servers: WebDavServerRecord[] = [];
  experimental: boolean = true;
}

export class NetworkRepository {
  private static instanceValue: NetworkRepository | undefined = undefined;

  static instance(): NetworkRepository {
    if (NetworkRepository.instanceValue === undefined) {
      NetworkRepository.instanceValue = new NetworkRepository();
    }
    return NetworkRepository.instanceValue;
  }

  private prefs: preferences.Preferences | undefined = undefined;
  private data: NetworkStoreData = new NetworkStoreData();
  private hasRuntimeSnapshot: boolean = false;
  private memoryOnlyServerIds: Set<string> = new Set<string>();
  private uncertainCredentialMarkers: Set<string> = new Set<string>();

  initSync(context: common.UIAbilityContext): void {
    if (this.hasRuntimeSnapshot) {
      return;
    }
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, options);
      const experimental: boolean = prefs.getSync(KEY_EXPERIMENTAL, true) as boolean;
      const raw: string = prefs.getSync(KEY_SERVERS, '') as string;
      const servers: WebDavServerRecord[] | undefined = NetworkRepository.parseServers(raw);
      if (servers === undefined) {
        return;
      }
      this.data.experimental = experimental;
      this.data.servers = servers;
      this.prefs = prefs;
      this.hasRuntimeSnapshot = true;
      hilog.info(DOMAIN, TAG, 'network store loaded servers=%{public}d experimental=%{public}s',
        this.data.servers.length, this.data.experimental ? 'true' : 'false');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'network store load failed code=%{public}d, memory only', e.code);
    }
  }

  hasLoadedWebDavConfiguration(): boolean {
    return this.prefs !== undefined;
  }

  private static parseServers(raw: string): WebDavServerRecord[] | undefined {
    if (raw.length === 0) {
      return [];
    }
    let parsed: NetworkStoreData;
    try {
      parsed = JSON.parse(raw) as NetworkStoreData;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'network store JSON corrupt, ignored');
      return undefined;
    }
    if (parsed === undefined || parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return undefined;
    }
    const servers: WebDavServerRecord[] = [];
    const source: WebDavServerRecord[] = parsed.servers !== undefined ? parsed.servers : [];
    if (!Array.isArray(source)) {
      return undefined;
    }
    for (let i = 0; i < source.length; i++) {
      const item: WebDavServerRecord = source[i];
      if (item === undefined || item === null) {
        continue;
      }
      if (typeof item.id !== 'string' || typeof item.url !== 'string' || item.url.length === 0) {
        continue;
      }
      const record: WebDavServerRecord = new WebDavServerRecord();
      record.id = item.id;
      record.name = typeof item.name === 'string' && item.name.length > 0 ? item.name : item.url;
      record.url = item.url;
      record.username = typeof item.username === 'string' ? item.username : '';
      record.createdAt = typeof item.createdAt === 'number' ? item.createdAt : 0;
      record.assetCredentialMayExist = item.assetCredentialMayExist !== false;
      servers.push(record);
    }
    return servers;
  }

  private persist(): boolean {
    this.hasRuntimeSnapshot = true;
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (prefs === undefined) {
      return false;
    }
    try {
      prefs.putSync(KEY_SERVERS, JSON.stringify(this.data));
      prefs.putSync(KEY_EXPERIMENTAL, this.data.experimental);
      prefs.flushSync();
      this.memoryOnlyServerIds.clear();
      this.uncertainCredentialMarkers.clear();
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'network store write failed code=%{public}d', e.code);
      return false;
    }
  }

  experimentalEnabled(): boolean {
    return this.data.experimental;
  }

  setExperimentalEnabled(enabled: boolean): void {
    this.data.experimental = enabled;
    this.persist();
  }

  servers(): WebDavServerRecord[] {
    const out: WebDavServerRecord[] = [];
    for (let i = 0; i < this.data.servers.length; i++) {
      out.push(WebDavServerRecord.copy(this.data.servers[i]));
    }
    return out;
  }

  addServer(name: string, url: string, username: string): WebDavServerRecord {
    const record: WebDavServerRecord = new WebDavServerRecord();
    record.id = util.generateRandomUUID(true);
    record.name = name.trim().length > 0 ? name.trim() : url;
    record.url = url;
    record.username = username.trim();
    record.createdAt = Date.now();
    record.assetCredentialMayExist = false;
    this.data.servers.push(record);
    this.memoryOnlyServerIds.add(record.id);
    this.persist();
    return record;
  }

  updateServer(record: WebDavServerRecord): void {
    for (let i = 0; i < this.data.servers.length; i++) {
      if (this.data.servers[i].id === record.id) {
        const updated: WebDavServerRecord = WebDavServerRecord.copy(record);
        updated.assetCredentialMayExist = this.data.servers[i].assetCredentialMayExist;
        this.data.servers[i] = updated;
        this.persist();
        return;
      }
    }
  }

  assetCredentialMayExist(serverId: string): boolean | undefined {
    return this.server(serverId)?.assetCredentialMayExist;
  }

  ensureAssetCredentialMayExist(serverId: string): boolean {
    if (this.assetCredentialMayExist(serverId) === true && !this.uncertainCredentialMarkers.has(serverId)) {
      return true;
    }
    return this.setAssetCredentialMayExist(serverId, true);
  }

  setAssetCredentialMayExist(serverId: string, value: boolean): boolean {
    const record: WebDavServerRecord | undefined = this.server(serverId);
    if (record === undefined) {
      return false;
    }
    const previous: boolean = record.assetCredentialMayExist;
    record.assetCredentialMayExist = value;
    if (this.persist()) {
      return true;
    }
    record.assetCredentialMayExist = previous;
    if (previous && !value) {
      this.uncertainCredentialMarkers.add(serverId);
    }
    return false;
  }

  private server(serverId: string): WebDavServerRecord | undefined {
    return this.data.servers.find((record: WebDavServerRecord): boolean => record.id === serverId);
  }

  removeServer(serverId: string): boolean {
    const previous: WebDavServerRecord[] = this.data.servers;
    const next: WebDavServerRecord[] = previous.filter((record: WebDavServerRecord): boolean => record.id !== serverId);
    if (next.length === previous.length) {
      return true;
    }
    this.data.servers = next;
    if (this.persist() || this.memoryOnlyServerIds.delete(serverId)) {
      return true;
    }
    this.data.servers = previous;
    return false;
  }
}
