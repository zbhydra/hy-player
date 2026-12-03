import { common, bundleManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { BACKUP_RESTORE_JOURNAL_FILE, LibraryRepository, MediaEntry, Playlist } from '../../data/LibraryRepository';
import {
  AppSettings,
  ListViewMode,
  parseLanguageMode,
  SettingsRepository,
  SortMode,
  parseThemeMode
} from '../../data/SettingsRepository';
import {
  BACKUP_MAX_BYTES,
  BACKUP_MAX_ITEMS,
  BACKUP_MAX_PLAYLIST_IDS,
  BACKUP_MAX_PLAYLISTS,
  BACKUP_SCHEMA_VERSION,
  BackupApplyResult,
  BackupDocument,
  BackupExportResult,
  BackupFailure,
  BackupItem,
  BackupPlaylist,
  BackupPreview,
  BackupSettings
} from './BackupTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'BackupService';
const BACKUP_SUFFIX: string = '.hyplayer-backup';
const MAX_TEXT: number = 512;
const MAX_JOURNAL_BYTES: number = 4096;

class PendingBackupRestore {
  id: string = '';
  previousSettings: BackupSettings = new BackupSettings();
}

class BackupRestorePlan {
  items: MediaEntry[] = [];
  playlists: Playlist[] = [];
  beforePlaylists: Playlist[] = [];
  playlistsChanged: boolean = false;
  settings: AppSettings = new AppSettings();
  libraryChanged: boolean = false;
  settingsChanged: boolean = false;
  result: BackupApplyResult = new BackupApplyResult();

  hasChanges(): boolean {
    return this.libraryChanged || this.settingsChanged;
  }
}

function stringOr(value: string | undefined, fallback: string, max: number): string {
  if (typeof value !== 'string' || value.length === 0) {
    return fallback;
  }
  return value.substring(0, max);
}

function numberOr(value: number | undefined, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function boolOr(value: boolean | undefined, fallback: boolean): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

function exactBuffer(data: Uint8Array): ArrayBuffer {
  return data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
}

function pad2(value: number): string {
  return value < 10 ? '0' + value.toString() : value.toString();
}

function stamp(): string {
  const d: Date = new Date();
  return d.getFullYear().toString() + pad2(d.getMonth() + 1) + pad2(d.getDate()) +
    '-' + pad2(d.getHours()) + pad2(d.getMinutes()) + pad2(d.getSeconds());
}

/**
 * L-20 export/restore. The document is self-contained JSON with no sandbox
 * paths, source URIs or credentials. Restore matches portable fingerprints
 * (or file name + size) to entries that already exist in this library; it
 * never creates library rows from remote paths.
 */
export class BackupService {
  private static instanceValue: BackupService | undefined = undefined;

  static instance(): BackupService {
    if (BackupService.instanceValue === undefined) {
      BackupService.instanceValue = new BackupService();
    }
    return BackupService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();

  preview(doc: BackupDocument): BackupPreview {
    const preview: BackupPreview = new BackupPreview();
    preview.itemCount = doc.items.length;
    preview.playlistCount = doc.playlists.length;
    for (let i = 0; i < doc.items.length; i++) {
      if (doc.items[i].favorite) {
        preview.favoriteCount++;
      }
    }
    return preview;
  }

  async exportBackup(context: common.UIAbilityContext): Promise<BackupExportResult | undefined> {
    this.encodeBackup(this.buildDocument(await this.repo.publicPlaylistsForBackup()));
    const fileName: string = 'hyplayer-backup-' + stamp() + BACKUP_SUFFIX;
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = [fileName];
    options.fileSuffixChoices = ['HyPlayer backup|' + BACKUP_SUFFIX];
    let uris: string[] = [];
    try {
      uris = await documentPicker.save(options);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup save picker failed code=%{public}d', e.code);
      throw new BackupFailure('picker');
    }
    if (uris.length === 0) {
      return undefined;
    }
    const result: BackupExportResult = new BackupExportResult();
    result.fileName = fileName;
    let file: fs.File | undefined = undefined;
    try {
      await this.repo.publicPlaylistsForBackup((playlists: Playlist[]): void => {
        const doc: BackupDocument = this.buildDocument(playlists);
        const encoded: Uint8Array = this.encodeBackup(doc);
        file = fs.openSync(uris[0], fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        this.writeBackupBytes(file, encoded);
        result.itemCount = doc.items.length;
        result.playlistCount = doc.playlists.length;
        result.bytes = encoded.byteLength;
      });
    } catch (err) {
      if (err instanceof BackupFailure) {
        throw err;
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup write failed code=%{public}d', e.code);
      throw new BackupFailure('write');
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'backup close failed');
        }
      }
    }
    hilog.info(DOMAIN, TAG, 'backup exported items=%{public}d playlists=%{public}d bytes=%{public}d',
      result.itemCount, result.playlistCount, result.bytes);
    return result;
  }

  private writeBackupBytes(file: fs.File, encoded: Uint8Array): void {
    if (fs.writeSync(file.fd, exactBuffer(encoded)) !== encoded.byteLength) {
      throw new BackupFailure('write');
    }
    fs.fsyncSync(file.fd);
  }

  private encodeBackup(doc: BackupDocument): Uint8Array {
    if (doc.items.length > BACKUP_MAX_ITEMS || doc.playlists.length > BACKUP_MAX_PLAYLISTS) {
      throw new BackupFailure('size');
    }
    let totalPlaylistIds: number = 0;
    for (const playlist of doc.playlists) {
      totalPlaylistIds += playlist.itemIds.length;
      if (totalPlaylistIds > BACKUP_MAX_PLAYLIST_IDS) {
        throw new BackupFailure('size');
      }
    }
    const encoded: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(doc));
    if (encoded.byteLength > BACKUP_MAX_BYTES) {
      throw new BackupFailure('size');
    }
    return encoded;
  }

  async pickBackup(context: common.UIAbilityContext): Promise<BackupDocument | undefined> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.fileSuffixFilters = ['HyPlayer backup|' + BACKUP_SUFFIX, 'JSON|.json'];
    let uris: string[] = [];
    try {
      uris = await documentPicker.select(options);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup open picker failed code=%{public}d', e.code);
      throw new BackupFailure('picker');
    }
    if (uris.length === 0) {
      return undefined;
    }
    let text: string = '';
    let file: fs.File | undefined = undefined;
    try {
      file = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
      const stat: fs.Stat = await fs.stat(file.fd);
      if (stat.size > BACKUP_MAX_BYTES) {
        throw new BackupFailure('size');
      }
      const bytes: Uint8Array = new Uint8Array(stat.size);
      let total: number = 0;
      while (total < stat.size) {
        const chunk: ArrayBuffer = new ArrayBuffer(stat.size - total);
        const read: number = await fs.read(file.fd, chunk,
          { offset: total, length: stat.size - total });
        if (read <= 0) {
          break;
        }
        bytes.set(new Uint8Array(chunk).subarray(0, read), total);
        total += read;
      }
      if (total !== stat.size) {
        throw new BackupFailure('read');
      }
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8',
        { fatal: false, ignoreBOM: true });
      text = decoder.decodeToString(bytes);
    } catch (err) {
      if (err instanceof BackupFailure) {
        throw err;
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup read failed code=%{public}d', e.code);
      throw new BackupFailure('read');
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'backup close failed');
        }
      }
    }
    return this.parseDocument(text);
  }

  async recoverAtStartup(context: common.UIAbilityContext): Promise<void> {
    await this.repo.init(context);
    this.settings.initSync(context);
    await this.repo.runExclusive(async (): Promise<void> => {
      await this.recoverPendingRestore();
    });
  }

  hasRestoreChanges(doc: BackupDocument): boolean {
    return this.planRestore(doc, false).hasChanges() || this.planRestore(doc, true).hasChanges();
  }

  async applyBackup(doc: BackupDocument, mode: string): Promise<BackupApplyResult> {
    if (!this.repo.isReady()) {
      throw new BackupFailure('restore');
    }
    let result: BackupApplyResult = new BackupApplyResult();
    await this.repo.runExclusive(async (): Promise<void> => {
      await this.recoverPendingRestore();
      result = await this.applyBackupLocked(doc, mode === 'overwrite');
    });
    return result;
  }

  private async applyBackupLocked(doc: BackupDocument, overwrite: boolean): Promise<BackupApplyResult> {
    await this.settings.beginBackupRestore();
    let journalWritten: boolean = false;
    let languageApplied: boolean = false;
    let plan: BackupRestorePlan;
    try {
      plan = this.planRestore(doc, overwrite, await this.repo.publicPlaylistsForBackup());
      if (!plan.hasChanges()) {
        throw new BackupFailure('empty');
      }
      if (!await this.repo.prepareBackupRestoreDocument()) {
        throw new BackupFailure('restore');
      }
      const id: string = util.generateRandomUUID(false);
      const history: string = this.repo.filesDirPath() + '/pre-restore-' + stamp() + '-' + id + BACKUP_SUFFIX;
      await this.writePublicRestoreHistory(history);
      if (plan.settingsChanged) {
        const pending: PendingBackupRestore = new PendingBackupRestore();
        pending.id = id;
        pending.previousSettings = this.settingsToBackup(this.settings.settings);
        await this.writeAtomicFile(this.journalPath(), JSON.stringify(pending));
        journalWritten = true;
        await this.settings.writeBackupSettings(plan.settings);
        if (plan.settings.language !== this.settings.settings.language) {
          this.settings.applyBackupLanguage(plan.settings.language);
          languageApplied = true;
        }
      }
      // The same atomic rename commits the library and its decision about the settings.
      if (!(await this.repo.commitBackupRestore(journalWritten || plan.playlistsChanged ? id : '', plan.items,
        plan.playlists, plan.beforePlaylists, plan.playlistsChanged))) {
        throw new BackupFailure('restore');
      }
    } catch (err) {
      if (journalWritten) {
        await this.recoverPendingRestore(languageApplied);
      }
      if (err instanceof BackupFailure) {
        throw err;
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup restore failed code=%{public}d', e.code ?? 0);
      throw new BackupFailure('restore');
    } finally {
      if (!journalWritten) {
        this.settings.endBackupRestore();
      }
    }
    if (journalWritten) {
      this.settings.publishBackupSettings(plan.settings);
      await this.clearRestoreJournal();
    }
    if (plan.result.playlists > 0) {
      const visibleNames: Set<string> = new Set<string>(this.repo.playlists().map((row: Playlist): string => row.name));
      plan.result.playlists = doc.playlists.filter((row: BackupPlaylist): boolean =>
        visibleNames.has(row.name.trim())).length;
    }
    hilog.info(DOMAIN, TAG, 'backup restored matched=%{public}d skipped=%{public}d',
      plan.result.matched, plan.result.skipped);
    return plan.result;
  }

  private planRestore(doc: BackupDocument, overwrite: boolean, publicPlaylists: Playlist[] = this.repo.playlists()):
    BackupRestorePlan {
    const plan: BackupRestorePlan = new BackupRestorePlan();
    plan.settings = this.resolveSettings(doc.settings);
    plan.settingsChanged = this.settingsChanged(plan.settings);
    plan.items = this.repo.items();
    plan.beforePlaylists = publicPlaylists;
    plan.playlists = publicPlaylists.map((playlist: Playlist): Playlist => {
      const copy: Playlist = this.restorePlaylist(playlist.name, playlist, playlist.itemIds.slice());
      copy.updatedAt = playlist.updatedAt;
      return copy;
    });
    if (doc.items.length === 0 && doc.playlists.length === 0) {
      return plan;
    }

    const beforeItems: MediaEntry[] = this.repo.items();
    const byFingerprint: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const byNameSize: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const retainedIds: Set<string> = new Set<string>();
    const networkIds: Set<string> = new Set<string>();
    for (let i = 0; i < plan.items.length; i++) {
      const entry: MediaEntry = plan.items[i];
      if (entry.playbackAlias.length > 0) {
        networkIds.add(entry.id);
      }
      if (entry.privateItem || entry.playbackAlias.length > 0) {
        retainedIds.add(entry.id);
        continue;
      }
      if (overwrite) {
        entry.favorite = false;
        entry.positionMs = 0;
        entry.completed = false;
        entry.lastPlayed = 0;
      }
      if (entry.fingerprint.length > 0 && !byFingerprint.has(entry.fingerprint)) {
        byFingerprint.set(entry.fingerprint, entry);
      }
      const key: string = entry.fileName + '\u0000' + entry.size.toString();
      if (!byNameSize.has(key)) {
        byNameSize.set(key, entry);
      }
    }
    const idMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < doc.items.length; i++) {
      const item: BackupItem = doc.items[i];
      const target: MediaEntry | undefined = byFingerprint.get(item.fingerprint) ??
        byNameSize.get(item.fileName + '\u0000' + item.size.toString());
      if (target === undefined) {
        plan.result.skipped++;
        continue;
      }
      target.favorite = item.favorite || (!overwrite && target.favorite);
      if (overwrite || item.lastPlayed > target.lastPlayed) {
        target.positionMs = item.positionMs;
        target.completed = item.completed;
        target.lastPlayed = item.lastPlayed;
      }
      if (item.durationMs > 0 && (overwrite || target.durationMs <= 0)) {
        target.durationMs = item.durationMs;
      }
      idMap.set(item.id, target.id);
      plan.result.matched++;
      if (target.favorite) {
        plan.result.favorites++;
      }
    }

    const beforePlaylists: Playlist[] = plan.beforePlaylists;
    this.restorePlaylists(plan, beforePlaylists, doc.playlists, idMap, retainedIds, networkIds, overwrite);
    plan.playlistsChanged = this.playlistsChanged(beforePlaylists, plan.playlists);
    plan.libraryChanged = plan.items.some((entry: MediaEntry, index: number): boolean => {
      const before: MediaEntry = beforeItems[index];
      return entry.favorite !== before.favorite || entry.positionMs !== before.positionMs ||
        entry.completed !== before.completed || entry.lastPlayed !== before.lastPlayed ||
        entry.durationMs !== before.durationMs;
    }) || plan.playlistsChanged;
    return plan;
  }

  private restorePlaylists(plan: BackupRestorePlan, before: Playlist[], sources: BackupPlaylist[],
    idMap: Map<string, string>, retainedIds: Set<string>, networkIds: Set<string>, overwrite: boolean): void {
    const original: Map<string, Playlist> = new Map<string, Playlist>();
    const byName: Map<string, Playlist> = new Map<string, Playlist>();
    for (let i = 0; i < before.length; i++) {
      original.set(before[i].name, before[i]);
    }
    if (overwrite) {
      plan.playlists = [];
      for (let i = 0; i < before.length; i++) {
        const retained: string[] = before[i].itemIds.filter((id: string) => retainedIds.has(id));
        if (retained.length > 0) {
          plan.playlists.push(this.restorePlaylist(before[i].name, before[i], retained));
        }
      }
    }
    for (let i = 0; i < plan.playlists.length; i++) {
      byName.set(plan.playlists[i].name, plan.playlists[i]);
    }
    for (let i = 0; i < sources.length; i++) {
      const source: BackupPlaylist = sources[i];
      const name: string = source.name.trim();
      if (name.length === 0) {
        continue;
      }
      let target: Playlist | undefined = byName.get(name);
      if (target === undefined) {
        target = this.restorePlaylist(name, original.get(name), []);
        if (overwrite) {
          plan.playlists.push(target);
        } else {
          plan.playlists.unshift(target);
        }
        byName.set(name, target);
      }
      const members: Set<string> = new Set<string>(target.itemIds);
      for (let j = 0; j < source.itemIds.length; j++) {
        const id: string | undefined = idMap.get(source.itemIds[j]);
        if (id !== undefined && !members.has(id)) {
          target.itemIds.push(id);
          members.add(id);
          target.updatedAt = Date.now();
        }
      }
      plan.result.playlists++;
    }
    if (overwrite) {
      for (const playlist of plan.playlists) {
        const previous: Playlist | undefined = original.get(playlist.name);
        if (previous !== undefined && previous.itemIds.some((id: string): boolean => networkIds.has(id))) {
          const local: string[] = playlist.itemIds.filter((id: string): boolean => !retainedIds.has(id));
          const order: string[] = [];
          let next: number = 0;
          for (const id of previous.itemIds) {
            if (retainedIds.has(id)) {
              order.push(id);
            } else if (next < local.length) {
              order.push(local[next++]);
            }
          }
          playlist.itemIds = order.concat(local.slice(next));
        }
      }
    }
  }

  private restorePlaylist(name: string, previous: Playlist | undefined, ids: string[]): Playlist {
    const playlist: Playlist = new Playlist();
    playlist.id = previous?.id ?? 'p' + util.generateRandomUUID(false);
    playlist.name = name;
    playlist.createdAt = previous?.createdAt ?? Date.now();
    playlist.updatedAt = Date.now();
    playlist.itemIds = ids;
    playlist.completionBehavior = previous?.completionBehavior;
    return playlist;
  }

  private playlistsChanged(before: Playlist[], after: Playlist[]): boolean {
    if (before.length !== after.length) {
      return true;
    }
    for (let i = 0; i < before.length; i++) {
      const original: Playlist = before[i];
      const restored: Playlist = after[i];
      if (original.id !== restored.id || original.name !== restored.name ||
        original.itemIds.length !== restored.itemIds.length ||
        original.itemIds.some((id: string, index: number) => id !== restored.itemIds[index])) {
        return true;
      }
    }
    return false;
  }

  private buildDocument(playlists: Playlist[] = this.repo.playlists()): BackupDocument {
    const doc: BackupDocument = new BackupDocument();
    doc.schemaVersion = BACKUP_SCHEMA_VERSION;
    doc.appVersion = this.appVersion();
    doc.exportedAt = Date.now();
    doc.settings = this.settingsToBackup(this.settings.settings);
    const entries: MediaEntry[] = this.repo.items();
    const exportedIds: Set<string> = new Set<string>();
    const omittedIds: Set<string> = new Set<string>();
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      if (entry.privateItem || entry.playbackAlias.length > 0) {
        omittedIds.add(entry.id);
        continue;
      }
      const item: BackupItem = new BackupItem();
      item.id = entry.id;
      item.fingerprint = entry.fingerprint;
      item.fileName = entry.fileName;
      item.title = entry.title;
      item.mediaType = entry.mediaType;
      item.size = entry.size;
      item.durationMs = entry.durationMs;
      item.positionMs = entry.positionMs;
      item.completed = entry.completed;
      item.favorite = entry.favorite;
      item.lastPlayed = entry.lastPlayed;
      item.dateAdded = entry.dateAdded;
      doc.items.push(item);
      exportedIds.add(entry.id);
    }
    for (let i = 0; i < playlists.length; i++) {
      const source: Playlist = playlists[i];
      const ids: string[] = [];
      for (let j = 0; j < source.itemIds.length; j++) {
        if (exportedIds.has(source.itemIds[j])) {
          ids.push(source.itemIds[j]);
        }
      }
      if (ids.length === 0 && source.itemIds.some((id: string) => omittedIds.has(id))) {
        continue;
      }
      const playlist: BackupPlaylist = new BackupPlaylist();
      playlist.name = source.name;
      playlist.itemIds = ids;
      doc.playlists.push(playlist);
    }
    return doc;
  }

  private parseDocument(text: string): BackupDocument {
    let parsed: BackupDocument;
    try {
      parsed = JSON.parse(text) as BackupDocument;
    } catch (err) {
      throw new BackupFailure('parse');
    }
    if (parsed === undefined || parsed === null ||
      parsed.schemaVersion !== BACKUP_SCHEMA_VERSION) {
      throw new BackupFailure('version');
    }
    if (!Array.isArray(parsed.items) || !Array.isArray(parsed.playlists)) {
      throw new BackupFailure('parse');
    }
    if (parsed.items.length > BACKUP_MAX_ITEMS ||
      parsed.playlists.length > BACKUP_MAX_PLAYLISTS) {
      throw new BackupFailure('size');
    }
    const doc: BackupDocument = new BackupDocument();
    doc.appVersion = stringOr(parsed.appVersion, '', 64);
    doc.exportedAt = numberOr(parsed.exportedAt, 0);
    doc.settings = this.sanitizeSettings(parsed.settings);
    doc.exclusionRules = [];
    // Reserve every original id before renaming duplicates so a generated
    // fallback can never take an id that a later item still needs.
    const reserved: Set<string> = new Set<string>();
    for (let i = 0; i < parsed.items.length; i++) {
      const raw: BackupItem = parsed.items[i];
      if (raw === undefined || raw === null) {
        continue;
      }
      if (stringOr(raw.fileName, '', MAX_TEXT).length === 0) {
        continue;
      }
      reserved.add(stringOr(raw.id, 'b' + i.toString(), 128));
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < parsed.items.length; i++) {
      const raw: BackupItem = parsed.items[i];
      if (raw === undefined || raw === null) {
        continue;
      }
      const fileName: string = stringOr(raw.fileName, '', MAX_TEXT);
      if (fileName.length === 0) {
        continue;
      }
      const item: BackupItem = new BackupItem();
      item.id = stringOr(raw.id, 'b' + i.toString(), 128);
      if (seen.has(item.id)) {
        let suffix: number = 1;
        let candidate: string = 'b' + i.toString();
        while (seen.has(candidate) || reserved.has(candidate)) {
          candidate = 'b' + i.toString() + '_' + suffix.toString();
          suffix++;
        }
        item.id = candidate;
      }
      seen.add(item.id);
      item.fingerprint = stringOr(raw.fingerprint, '', 128);
      item.fileName = fileName;
      item.title = stringOr(raw.title, fileName, MAX_TEXT);
      item.mediaType = stringOr(raw.mediaType, 'video', 32);
      item.size = Math.max(0, Math.round(numberOr(raw.size, 0)));
      item.durationMs = Math.max(0, Math.round(numberOr(raw.durationMs, 0)));
      item.positionMs = Math.max(0, Math.round(numberOr(raw.positionMs, 0)));
      if (item.durationMs > 0 && item.positionMs > item.durationMs) {
        item.positionMs = item.durationMs;
      }
      item.completed = boolOr(raw.completed, false);
      item.favorite = boolOr(raw.favorite, false);
      item.lastPlayed = Math.max(0, Math.round(numberOr(raw.lastPlayed, 0)));
      item.dateAdded = Math.max(0, Math.round(numberOr(raw.dateAdded, 0)));
      doc.items.push(item);
    }
    let totalPlaylistIds: number = 0;
    for (let i = 0; i < parsed.playlists.length; i++) {
      const raw: BackupPlaylist = parsed.playlists[i];
      if (raw === undefined || raw === null) {
        continue;
      }
      const name: string = stringOr(raw.name, '', MAX_TEXT);
      if (name.length === 0) {
        continue;
      }
      const playlist: BackupPlaylist = new BackupPlaylist();
      playlist.name = name;
      playlist.itemIds = [];
      if (Array.isArray(raw.itemIds)) {
        for (let j = 0; j < raw.itemIds.length; j++) {
          if (typeof raw.itemIds[j] !== 'string') {
            continue;
          }
          totalPlaylistIds++;
          if (totalPlaylistIds > BACKUP_MAX_PLAYLIST_IDS) {
            throw new BackupFailure('size');
          }
          if (seen.has(raw.itemIds[j])) {
            playlist.itemIds.push(raw.itemIds[j]);
          }
        }
      }
      doc.playlists.push(playlist);
    }
    return doc;
  }

  private sanitizeSettings(raw: BackupSettings | undefined): BackupSettings {
    const settings: BackupSettings = new BackupSettings();
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return settings;
    }
    settings.themeMode = parseThemeMode(raw.themeMode);
    settings.language = parseLanguageMode(raw.language);
    if (typeof raw.defaultSpeed === 'number' && Number.isFinite(raw.defaultSpeed)) {
      settings.defaultSpeed = Math.min(4, Math.max(0.25, raw.defaultSpeed));
    }
    settings.autoResume = typeof raw.autoResume === 'boolean' ? raw.autoResume : undefined;
    settings.continueWatching = typeof raw.continueWatching === 'boolean' ? raw.continueWatching : undefined;
    settings.listView = this.allowedSetting(raw.listView, [ListViewMode.LIST, ListViewMode.GRID, ListViewMode.POSTER]);
    settings.sortMode = this.allowedSetting(raw.sortMode, [SortMode.RECENT_ADDED, SortMode.NAME, SortMode.DURATION,
      SortMode.SIZE, SortMode.LAST_PLAYED]);
    settings.reduceMotion = typeof raw.reduceMotion === 'boolean' ? raw.reduceMotion : undefined;
    return settings;
  }

  private allowedSetting(value: string | undefined, choices: string[]): string | undefined {
    return value !== undefined && choices.indexOf(value) >= 0 ? value : undefined;
  }

  private settingsToBackup(source: AppSettings): BackupSettings {
    const settings: BackupSettings = new BackupSettings();
    settings.themeMode = source.themeMode;
    settings.language = source.language;
    settings.defaultSpeed = source.defaultSpeed;
    settings.autoResume = source.autoResume;
    settings.continueWatching = source.continueWatching;
    settings.listView = source.listView;
    settings.sortMode = source.sortMode;
    settings.reduceMotion = source.reduceMotion;
    return settings;
  }

  private resolveSettings(restored: BackupSettings): AppSettings {
    const current: AppSettings = this.settings.settings;
    const settings: AppSettings = new AppSettings();
    settings.themeMode = restored.themeMode ?? current.themeMode;
    settings.language = parseLanguageMode(restored.language) ?? current.language;
    settings.defaultSpeed = restored.defaultSpeed ?? current.defaultSpeed;
    settings.autoResume = restored.autoResume ?? current.autoResume;
    settings.continueWatching = restored.continueWatching ?? current.continueWatching;
    settings.listView = restored.listView ?? current.listView;
    settings.sortMode = restored.sortMode ?? current.sortMode;
    settings.reduceMotion = restored.reduceMotion ?? current.reduceMotion;
    settings.skipSegmentsEnabled = current.skipSegmentsEnabled;
    return settings;
  }

  private settingsChanged(next: AppSettings): boolean {
    return JSON.stringify(this.settingsToBackup(next)) !==
      JSON.stringify(this.settingsToBackup(this.settings.settings));
  }

  private journalPath(): string {
    return this.repo.filesDirPath() + '/' + BACKUP_RESTORE_JOURNAL_FILE;
  }

  private async recoverPendingRestore(restoreLanguage: boolean = true): Promise<void> {
    await this.settings.beginBackupRestore();
    const path: string = this.journalPath();
    try {
      const libraryRestoreId: string = await this.repo.resolveBackupRestoreId();
      let stat: fs.Stat;
      try {
        stat = await fs.stat(path);
      } catch (statErr) {
        if ((statErr as BusinessError).code === 13900002) {
          this.settings.endBackupRestore();
          return;
        }
        throw statErr as Error;
      }
      if (!this.settings.isReady() || stat.size <= 0 || stat.size > MAX_JOURNAL_BYTES) {
        throw new BackupFailure('recovery');
      }
      const pending: PendingBackupRestore = JSON.parse(await fs.readText(path)) as PendingBackupRestore;
      if (pending === null || typeof pending !== 'object' || typeof pending.id !== 'string' ||
        !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(pending.id) ||
        !this.validJournalSettings(pending.previousSettings)) {
        throw new BackupFailure('recovery');
      }
      if (libraryRestoreId !== pending.id) {
        const previous: AppSettings = this.resolveSettings(pending.previousSettings);
        await this.settings.writeBackupSettings(previous);
        if (restoreLanguage) {
          this.settings.applyBackupLanguage(previous.language);
        }
        this.settings.publishBackupSettings(previous);
      } else {
        this.settings.applyBackupLanguage(this.settings.settings.language);
        this.settings.publishBackupSettings(this.settings.settings);
      }
      await this.clearRestoreJournal();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup recovery failed code=%{public}d', e.code ?? 0);
      throw new BackupFailure('recovery');
    }
  }

  private validJournalSettings(value: BackupSettings | undefined): boolean {
    return value !== undefined && value !== null &&
      typeof value.themeMode === 'string' && typeof value.language === 'string' &&
      typeof value.defaultSpeed === 'number' && Number.isFinite(value.defaultSpeed) &&
      typeof value.autoResume === 'boolean' && typeof value.continueWatching === 'boolean' &&
      typeof value.listView === 'string' && typeof value.sortMode === 'string' &&
      typeof value.reduceMotion === 'boolean';
  }

  private async clearRestoreJournal(): Promise<void> {
    try {
      await fs.unlink(this.journalPath());
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup recovery record cleanup failed code=%{public}d', e.code ?? 0);
      throw new BackupFailure('recovery');
    }
    this.settings.endBackupRestore();
  }

  private async writeAtomicFile(path: string, text: string): Promise<void> {
    const tmp: string = path + '.tmp';
    try {
      const encoded: Uint8Array = new util.TextEncoder().encodeInto(text);
      if (path === this.journalPath() && encoded.byteLength > MAX_JOURNAL_BYTES) {
        throw new BackupFailure('write');
      }
      const file: fs.File = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        const written: number = await fs.write(file.fd, exactBuffer(encoded));
        if (written !== encoded.byteLength) {
          throw new BackupFailure('write');
        }
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      await fs.rename(tmp, path);
    } catch (err) {
      try {
        if (await fs.access(tmp)) {
          await fs.unlink(tmp);
        }
      } catch (cleanupErr) {
        hilog.warn(DOMAIN, TAG, 'backup temporary file cleanup failed');
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'backup write failed code=%{public}d', e.code ?? 0);
      throw new BackupFailure('write');
    }
  }

  private async writePublicRestoreHistory(path: string): Promise<void> {
    const temporary: string = path + '.tmp';
    let file: fs.File | undefined = undefined;
    try {
      await this.repo.publicPlaylistsForBackup((playlists: Playlist[]): void => {
        const encoded: Uint8Array = this.encodeBackup(this.buildDocument(playlists));
        file = fs.openSync(temporary, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        this.writeBackupBytes(file, encoded);
      });
      if (file === undefined) {
        throw new BackupFailure('write');
      }
      await fs.close(file);
      file = undefined;
      await fs.rename(temporary, path);
    } finally {
      if (file !== undefined) {
        await fs.close(file);
      }
      if (await fs.access(temporary)) {
        await fs.unlink(temporary);
      }
    }
  }

  private appVersion(): string {
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      return info.versionName;
    } catch (err) {
      return '1.0.0';
    }
  }
}
