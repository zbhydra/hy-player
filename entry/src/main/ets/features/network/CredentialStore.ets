/** Asset Store credentials and WebDAV passwords used for one app session. */

import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { NetworkRepository } from '../../data/NetworkRepository';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkCredentials';
const PLAYLIST_ASSET_LABEL: string = 'hyplayer-playlist-url';
const ASSET_QUERY_PAGE: number = 32;
const ASSET_QUERY_MAX_OFFSET: number = 65536;

function encodeText(value: string): Uint8Array {
  const encoder: util.TextEncoder = new util.TextEncoder();
  return encoder.encodeInto(value);
}

function decodeText(value: Uint8Array): string {
  const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
  return decoder.decodeToString(value);
}

export enum WebDavPasswordResult {
  SAVED,
  SESSION,
  SESSION_UNSUPPORTED,
  LOCKED,
  FAILED
}

export enum WebDavForgetResult {
  CLEARED,
  UNCONFIRMED,
  STATUS_NOT_SAVED,
  SKIPPED
}

export class CredentialStore {
  private static instanceValue: CredentialStore | undefined = undefined;

  static instance(): CredentialStore {
    if (CredentialStore.instanceValue === undefined) {
      CredentialStore.instanceValue = new CredentialStore();
    }
    return CredentialStore.instanceValue;
  }

  private memory: Map<string, string> = new Map<string, string>();
  private mutations: Map<string, Promise<void>> = new Map<string, Promise<void>>();

  private constructor() {
    PrivacyConsentService.instance().onRevoked((): void => {
      this.memory.clear();
    });
  }

  private static webDavAlias(serverId: string): string {
    return 'cred.webdav.' + serverId;
  }

  private assetMap(alias: string, secret: string, label: string = 'hyplayer-network-source'):
    Map<asset.Tag, asset.Value> {
    const map: Map<asset.Tag, asset.Value> = new Map<asset.Tag, asset.Value>();
    map.set(asset.Tag.ALIAS, encodeText(alias));
    map.set(asset.Tag.SECRET, encodeText(secret));
    map.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    map.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    map.set(asset.Tag.DATA_LABEL_CRITICAL_1, encodeText(label));
    return map;
  }

  async putWebDav(serverId: string, secret: string, remember: boolean,
    isCurrent: () => boolean): Promise<WebDavPasswordResult> {
    const alias: string = CredentialStore.webDavAlias(serverId);
    return await this.mutate<WebDavPasswordResult>(alias, async (): Promise<WebDavPasswordResult> => {
      const repo: NetworkRepository = NetworkRepository.instance();
      const mayExist: boolean | undefined = repo.assetCredentialMayExist(serverId);
      if (mayExist === undefined || !isCurrent()) {
        return WebDavPasswordResult.FAILED;
      }
      if (!remember) {
        this.memory.set(alias, secret);
        return WebDavPasswordResult.SESSION;
      }
      // Once an Asset write can run, deletion must assume the credential could survive a restart.
      if (!repo.ensureAssetCredentialMayExist(serverId)) {
        return WebDavPasswordResult.FAILED;
      }
      try {
        await this.putPersistent(alias, secret);
        this.memory.delete(alias);
        return WebDavPasswordResult.SAVED;
      } catch (err) {
        const code: number = (err as BusinessError).code;
        const unsupported: boolean = code === asset.ErrorCode.UNSUPPORTED;
        if (!mayExist && (unsupported || code === asset.ErrorCode.PERMISSION_DENIED ||
          code === asset.ErrorCode.INVALID_ARGUMENT)) {
          repo.setAssetCredentialMayExist(serverId, false);
        }
        if (unsupported && isCurrent()) {
          this.memory.set(alias, secret);
          return WebDavPasswordResult.SESSION_UNSUPPORTED;
        }
        hilog.warn(DOMAIN, TAG, 'WebDAV credential write failed code=%{public}d', code ?? 0);
        return code === asset.ErrorCode.STATUS_MISMATCH ? WebDavPasswordResult.LOCKED : WebDavPasswordResult.FAILED;
      }
    });
  }

  private async mutate<T>(alias: string, operation: () => Promise<T>): Promise<T> {
    const previous: Promise<void> = this.mutations.get(alias) ?? Promise.resolve();
    const result: Promise<T> = previous.then(operation);
    const finished: Promise<void> = result.then((): void => {}, (): void => {});
    this.mutations.set(alias, finished);
    try {
      return await result;
    } finally {
      if (this.mutations.get(alias) === finished) {
        this.mutations.delete(alias);
      }
    }
  }

  private aliasQuery(alias: string): Map<asset.Tag, asset.Value> {
    const query: Map<asset.Tag, asset.Value> = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, encodeText(alias));
    return query;
  }

  async putPersistent(alias: string, secret: string): Promise<void> {
    const values: Map<asset.Tag, asset.Value> = this.assetMap(alias, secret);
    values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(values);
  }

  /** Reimport fills a missing secret while preserving the first request bytes. */
  async ensurePlaylistUrl(alias: string, target: string): Promise<void> {
    const values: Map<asset.Tag, asset.Value> = this.assetMap(alias, target, PLAYLIST_ASSET_LABEL);
    values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.THROW_ERROR);
    try {
      await asset.add(values);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      if (error.code !== asset.ErrorCode.DUPLICATED) {
        throw new Error('Asset Store write failed');
      }
    }
  }

  async playlistUrlAliases(): Promise<string[]> {
    const aliases: string[] = [];
    const query: Map<asset.Tag, asset.Value> = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.DATA_LABEL_CRITICAL_1, encodeText(PLAYLIST_ASSET_LABEL));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
    query.set(asset.Tag.RETURN_LIMIT, ASSET_QUERY_PAGE);
    for (let offset: number = 0; offset <= ASSET_QUERY_MAX_OFFSET; offset += ASSET_QUERY_PAGE) {
      if (offset > 0) {
        query.set(asset.Tag.RETURN_OFFSET, offset);
      }
      let page: asset.AssetMap[];
      try {
        page = await asset.query(query);
      } catch (err) {
        const error: BusinessError = err as BusinessError;
        if (error.code === asset.ErrorCode.NOT_FOUND) {
          return aliases;
        }
        throw new Error('Asset Store list failed');
      }
      for (const record of page) {
        const alias: asset.Value | undefined = record.get(asset.Tag.ALIAS);
        if (alias instanceof Uint8Array) {
          aliases.push(decodeText(alias));
        }
      }
      if (page.length < ASSET_QUERY_PAGE) {
        return aliases;
      }
    }
    throw new Error('Asset Store query offset limit reached');
  }

  async getPersistent(alias: string): Promise<string | undefined> {
    const query: Map<asset.Tag, asset.Value> = this.aliasQuery(alias);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results: asset.AssetMap[] = await asset.query(query);
      const secret: asset.Value | undefined = results.length > 0 ? results[0].get(asset.Tag.SECRET) : undefined;
      return secret instanceof Uint8Array ? decodeText(secret) : undefined;
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      if (error.code === asset.ErrorCode.NOT_FOUND) {
        return undefined;
      }
      throw new Error('Asset Store query failed');
    }
  }

  async removePersistent(alias: string): Promise<void> {
    try {
      await asset.remove(this.aliasQuery(alias));
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      if (error.code !== asset.ErrorCode.NOT_FOUND) {
        throw new Error('Asset Store removal failed');
      }
    }
  }

  async getWebDav(serverId: string, isCurrent: () => boolean): Promise<string | undefined> {
    const alias: string = CredentialStore.webDavAlias(serverId);
    return await this.mutate<string | undefined>(alias, async (): Promise<string | undefined> => {
      if (!isCurrent() || NetworkRepository.instance().assetCredentialMayExist(serverId) === undefined) {
        return undefined;
      }
      const cached: string | undefined = this.memory.get(alias);
      if (cached !== undefined) {
        return cached;
      }
      try {
        const secret: string | undefined = await this.getPersistent(alias);
        return isCurrent() ? secret : undefined;
      } catch (err) {
        if (!isCurrent()) {
          return undefined;
        }
        throw err as Error;
      }
    });
  }

  async removeWebDav(serverId: string): Promise<boolean> {
    const alias: string = CredentialStore.webDavAlias(serverId);
    return await this.mutate<boolean>(alias, async (): Promise<boolean> => {
      const repo: NetworkRepository = NetworkRepository.instance();
      const mayExist: boolean | undefined = repo.assetCredentialMayExist(serverId);
      if (mayExist === undefined) {
        return true;
      }
      await this.clearWebDavSecret(alias, mayExist);
      return repo.removeServer(serverId);
    });
  }

  async forgetWebDav(serverId: string, isCurrent: () => boolean, previous?: Promise<void>): Promise<WebDavForgetResult> {
    const alias: string = CredentialStore.webDavAlias(serverId);
    return await this.mutate<WebDavForgetResult>(alias, async (): Promise<WebDavForgetResult> => {
      if (previous !== undefined) {
        await previous;
      }
      const repo: NetworkRepository = NetworkRepository.instance();
      const mayExist: boolean | undefined = repo.assetCredentialMayExist(serverId);
      if (serverId.length === 0 || mayExist === undefined || !isCurrent()) {
        return WebDavForgetResult.SKIPPED;
      }
      try {
        await this.clearWebDavSecret(alias, mayExist);
      } catch (_err) {
        return WebDavForgetResult.UNCONFIRMED;
      }
      return !mayExist || repo.setAssetCredentialMayExist(serverId, false) ?
        WebDavForgetResult.CLEARED : WebDavForgetResult.STATUS_NOT_SAVED;
    });
  }

  forgetWebDavBatch(serverIds: string[], isCurrent: () => boolean): Promise<WebDavForgetResult[]> {
    const results: Promise<WebDavForgetResult>[] = [];
    let previous: Promise<void> | undefined = undefined;
    for (const serverId of new Set<string>(serverIds)) {
      const result: Promise<WebDavForgetResult> = this.forgetWebDav(serverId, isCurrent, previous)
        .catch((): WebDavForgetResult => WebDavForgetResult.UNCONFIRMED);
      results.push(result);
      previous = result.then((): void => {}, (): void => {});
    }
    return Promise.all(results);
  }

  private async clearWebDavSecret(alias: string, mayExist: boolean): Promise<void> {
    if (mayExist) {
      await this.removePersistent(alias);
    }
    this.memory.delete(alias);
  }

}
