import { common, bundleManager } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { writeTextAtomic } from '../../data/AtomicFile';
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
  hasChanges(): boolean { return this.libraryChanged || this.settingsChanged; }
}

function stringOr(value: string | undefined, fallback: string, max: number): string {
  return typeof value === 'string' && value.length > 0 ? value.substring(0, max) : fallback;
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
function pad2(value: number): string { return value < 10 ? '0' + value.toString() : value.toString(); }
function stamp(): string {
  const d: Date = new Date();
  return d.getFullYear().toString() + pad2(d.getMonth() + 1) + pad2(d.getDate()) +
    '-' + pad2(d.getHours()) + pad2(d.getMinutes()) + pad2(d.getSeconds());
}

export class BackupService {
  private static instanceValue: BackupService | undefined = undefined;
  static instance(): BackupService {
    if (BackupService.instanceValue === undefined) { BackupService.instanceValue = new BackupService(); }
    return BackupService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();

  preview(doc: BackupDocument): BackupPreview {
    const preview: BackupPreview = new BackupPreview();
    preview.itemCount = doc.items.length;
    preview.playlistCount = doc.playlists.length;
    for (const item of doc.items) { if (item.favorite) { preview.favoriteCount++; } }
    return preview;
  }

  async exportBackup(context: common.UIAbilityContext): Promise<BackupExportResult | undefined> {
    this.encodeBackup(this.buildDocument(this.repo.playlists()));
    const fileName: string = 'hyplayer-backup-' + stamp() + BACKUP_SUFFIX;
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = [fileName];
    options.fileSuffixChoices = ['HyPlayer backup|' + BACKUP_SUFFIX];
    let uris: string[] = [];
    try { uris = await documentPicker.save(options); } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup save picker failed code=%{public}d', (err as BusinessError).code);
      throw new BackupFailure('picker');
    }
    if (uris.length === 0) { return undefined; }
    const result: BackupExportResult = new BackupExportResult();
    result.fileName = fileName;
    let file: fs.File | undefined = undefined;
    try {
      const doc: BackupDocument = this.buildDocument(this.repo.playlists());
      const encoded: Uint8Array = this.encodeBackup(doc);
      file = fs.openSync(uris[0], fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      if (fs.writeSync(file.fd, exactBuffer(encoded)) !== encoded.byteLength) { throw new BackupFailure('write'); }
      fs.fsyncSync(file.fd);
      result.itemCount = doc.items.length;
      result.playlistCount = doc.playlists.length;
      result.bytes = encoded.byteLength;
    } catch (err) {
      if (err instanceof BackupFailure) { throw err; }
      hilog.warn(DOMAIN, TAG, 'backup write failed code=%{public}d', (err as BusinessError).code);
      throw new BackupFailure('write');
    } finally {
      if (file !== undefined) { await fs.close(file).catch((): void => {}); }
    }
    hilog.info(DOMAIN, TAG, 'backup exported items=%{public}d playlists=%{public}d bytes=%{public}d',
      result.itemCount, result.playlistCount, result.bytes);
    return result;
  }

  private encodeBackup(doc: BackupDocument): Uint8Array {
    if (doc.items.length > BACKUP_MAX_ITEMS || doc.playlists.length > BACKUP_MAX_PLAYLISTS) { throw new BackupFailure('size'); }
    let totalPlaylistIds: number = 0;
    for (const playlist of doc.playlists) {
      totalPlaylistIds += playlist.itemIds.length;
      if (totalPlaylistIds > BACKUP_MAX_PLAYLIST_IDS) { throw new BackupFailure('size'); }
    }
    const encoded: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(doc));
    if (encoded.byteLength > BACKUP_MAX_BYTES) { throw new BackupFailure('size'); }
    return encoded;
  }

  async pickBackup(context: common.UIAbilityContext): Promise<BackupDocument | undefined> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.fileSuffixFilters = ['HyPlayer backup|' + BACKUP_SUFFIX, 'JSON|.json'];
    let uris: string[] = [];
    try { uris = await documentPicker.select(options); } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup open picker failed code=%{public}d', (err as BusinessError).code);
      throw new BackupFailure('picker');
    }
    if (uris.length === 0) { return undefined; }
    let text: string = '';
    let file: fs.File | undefined = undefined;
    try {
      file = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
      const stat: fs.Stat = await fs.stat(file.fd);
      if (stat.size > BACKUP_MAX_BYTES) { throw new BackupFailure('size'); }
      const bytes: Uint8Array = new Uint8Array(stat.size);
      let total: number = 0;
      while (total < stat.size) {
        const chunk: ArrayBuffer = new ArrayBuffer(stat.size - total);
        const read: number = await fs.read(file.fd, chunk, { offset: total, length: stat.size - total });
        if (read <= 0) { break; }
        bytes.set(new Uint8Array(chunk).subarray(0, read), total);
        total += read;
      }
      if (total !== stat.size) { throw new BackupFailure('read'); }
      text = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true }).decodeToString(bytes);
    } catch (err) {
      if (err instanceof BackupFailure) { throw err; }
      hilog.warn(DOMAIN, TAG, 'backup read failed code=%{public}d', (err as BusinessError).code);
      throw new BackupFailure('read');
    } finally {
      if (file !== undefined) { await fs.close(file).catch((): void => {}); }
    }
    return this.parseDocument(text);
  }

  async recoverAtStartup(context: common.UIAbilityContext): Promise<void> {
    this.settings.initSync(context);
    if (!fs.accessSync(context.filesDir + '/' + BACKUP_RESTORE_JOURNAL_FILE)) { return; }
    await this.repo.init(context);
    await this.repo.runExclusive(async (): Promise<void> => { await this.recoverPendingRestore(); });
  }

  hasRestoreChanges(doc: BackupDocument): boolean {
    return this.planRestore(doc, false).hasChanges() || this.planRestore(doc, true).hasChanges();
  }

  async applyBackup(doc: BackupDocument, mode: string): Promise<BackupApplyResult> {
    if (!this.repo.isReady()) { throw new BackupFailure('restore'); }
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
      plan = this.planRestore(doc, overwrite, this.repo.playlists());
      if (!plan.hasChanges()) { throw new BackupFailure('empty'); }
      const id: string = util.generateRandomUUID(false);
      await this.writeAtomicFile(this.repo.filesDirPath() + '/pre-restore-' + stamp() + '-' + id + BACKUP_SUFFIX,
        JSON.stringify(this.buildDocument(this.repo.playlists())));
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
      if (!(await this.repo.commitBackupRestore(journalWritten || plan.playlistsChanged ? id : '', plan.items, plan.playlists))) {
        throw new BackupFailure('restore');
      }
    } catch (err) {
      if (journalWritten) { await this.recoverPendingRestore(languageApplied); }
      if (err instanceof BackupFailure) { throw err; }
      hilog.warn(DOMAIN, TAG, 'backup restore failed code=%{public}d', (err as BusinessError).code ?? 0);
      throw new BackupFailure('restore');
    } finally {
      if (!journalWritten) { this.settings.endBackupRestore(); }
    }
    if (journalWritten) {
      this.settings.publishBackupSettings(plan.settings);
      await this.clearRestoreJournal();
    }
    if (plan.result.playlists > 0) {
      const visibleNames: Set<string> = new Set<string>(this.repo.playlists().map((r: Playlist): string => r.name));
      plan.result.playlists = doc.playlists.filter((r: BackupPlaylist): boolean => visibleNames.has(r.name.trim())).length;
    }
    hilog.info(DOMAIN, TAG, 'backup restored matched=%{public}d skipped=%{public}d', plan.result.matched, plan.result.skipped);
    return plan.result;
  }

  private planRestore(doc: BackupDocument, overwrite: boolean, publicPlaylists: Playlist[] = this.repo.playlists()): BackupRestorePlan {
    const plan: BackupRestorePlan = new BackupRestorePlan();
    plan.settings = this.resolveSettings(doc.settings);
    plan.settingsChanged = this.settingsChanged(plan.settings);
    plan.items = this.repo.items();
    plan.beforePlaylists = publicPlaylists;
    plan.playlists = publicPlaylists.map((pl: Playlist): Playlist => {
      const copy: Playlist = this.restorePlaylist(pl.name, pl, pl.itemIds.slice());
      copy.updatedAt = pl.updatedAt;
      return copy;
    });
    if (doc.items.length === 0 && doc.playlists.length === 0) { return plan; }
    const beforeItems: MediaEntry[] = this.repo.items();
    const byFingerprint: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const byNameSize: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const retainedIds: Set<string> = new Set<string>();
    const networkIds: Set<string> = new Set<string>();
    for (const entry of plan.items) {
      if (entry.playbackAlias.length > 0) { networkIds.add(entry.id); retainedIds.add(entry.id); continue; }
      if (overwrite) { entry.favorite = false; entry.positionMs = 0; entry.completed = false; entry.lastPlayed = 0; }
      if (entry.fingerprint.length > 0 && !byFingerprint.has(entry.fingerprint)) { byFingerprint.set(entry.fingerprint, entry); }
      const key: string = entry.fileName + '\u0000' + entry.size.toString();
      if (!byNameSize.has(key)) { byNameSize.set(key, entry); }
    }
    const idMap: Map<string, string> = new Map<string, string>();
    for (const item of doc.items) {
      const target: MediaEntry | undefined = byFingerprint.get(item.fingerprint) ??
        byNameSize.get(item.fileName + '\u0000' + item.size.toString());
      if (target === undefined) { plan.result.skipped++; continue; }
      target.favorite = item.favorite || (!overwrite && target.favorite);
      if (overwrite || item.lastPlayed > target.lastPlayed) {
        target.positionMs = item.positionMs; target.completed = item.completed; target.lastPlayed = item.lastPlayed;
      }
      if (item.durationMs > 0 && (overwrite || target.durationMs <= 0)) { target.durationMs = item.durationMs; }
      idMap.set(item.id, target.id);
      plan.result.matched++;
      if (target.favorite) { plan.result.favorites++; }
    }
    this.restorePlaylists(plan, plan.beforePlaylists, doc.playlists, idMap, retainedIds, networkIds, overwrite);
    plan.playlistsChanged = this.playlistsChanged(plan.beforePlaylists, plan.playlists);
    plan.libraryChanged = plan.items.some((e: MediaEntry, idx: number): boolean => {
      const b: MediaEntry = beforeItems[idx];
      return e.favorite !== b.favorite || e.positionMs !== b.positionMs || e.completed !== b.completed ||
        e.lastPlayed !== b.lastPlayed || e.durationMs !== b.durationMs;
    }) || plan.playlistsChanged;
    return plan;
  }

  private restorePlaylists(plan: BackupRestorePlan, before: Playlist[], sources: BackupPlaylist[],
    idMap: Map<string, string>, retainedIds: Set<string>, networkIds: Set<string>, overwrite: boolean): void {
    const original: Map<string, Playlist> = new Map<string, Playlist>();
    const byName: Map<string, Playlist> = new Map<string, Playlist>();
    for (const pl of before) { original.set(pl.name, pl); }
    if (overwrite) {
      plan.playlists = [];
      for (const pl of before) {
        const retained: string[] = pl.itemIds.filter((id: string) => retainedIds.has(id));
        if (retained.length > 0) { plan.playlists.push(this.restorePlaylist(pl.name, pl, retained)); }
      }
    }
    for (const pl of plan.playlists) { byName.set(pl.name, pl); }
    for (const source of sources) {
      const name: string = source.name.trim();
      if (name.length === 0) { continue; }
      let target: Playlist | undefined = byName.get(name);
      if (target === undefined) {
        target = this.restorePlaylist(name, original.get(name), []);
        if (overwrite) { plan.playlists.push(target); } else { plan.playlists.unshift(target); }
        byName.set(name, target);
      }
      const members: Set<string> = new Set<string>(target.itemIds);
      for (const srcId of source.itemIds) {
        const id: string | undefined = idMap.get(srcId);
        if (id !== undefined && !members.has(id)) {
          target.itemIds.push(id); members.add(id); target.updatedAt = Date.now();
        }
      }
      plan.result.playlists++;
    }
    if (overwrite) {
      for (const pl of plan.playlists) {
        const prev: Playlist | undefined = original.get(pl.name);
        if (prev !== undefined && prev.itemIds.some((id: string): boolean => networkIds.has(id))) {
          const local: string[] = pl.itemIds.filter((id: string): boolean => !retainedIds.has(id));
          const order: string[] = [];
          let next: number = 0;
          for (const id of prev.itemIds) {
            if (retainedIds.has(id)) { order.push(id); } else if (next < local.length) { order.push(local[next++]); }
          }
          pl.itemIds = order.concat(local.slice(next));
        }
      }
    }
  }

  private restorePlaylist(name: string, previous: Playlist | undefined, ids: string[]): Playlist {
    const pl: Playlist = new Playlist();
    pl.id = previous?.id ?? 'p' + util.generateRandomUUID(false);
    pl.name = name;
    pl.createdAt = previous?.createdAt ?? Date.now();
    pl.updatedAt = Date.now();
    pl.itemIds = ids;
    pl.completionBehavior = previous?.completionBehavior;
    return pl;
  }

  private playlistsChanged(before: Playlist[], after: Playlist[]): boolean {
    if (before.length !== after.length) { return true; }
    for (let i = 0; i < before.length; i++) {
      const o: Playlist = before[i]; const r: Playlist = after[i];
      if (o.id !== r.id || o.name !== r.name || o.itemIds.length !== r.itemIds.length ||
        o.itemIds.some((id: string, idx: number) => id !== r.itemIds[idx])) { return true; }
    }
    return false;
  }

  private buildDocument(playlists: Playlist[] = this.repo.playlists()): BackupDocument {
    const doc: BackupDocument = new BackupDocument();
    doc.schemaVersion = BACKUP_SCHEMA_VERSION;
    doc.appVersion = this.appVersion();
    doc.exportedAt = Date.now();
    doc.settings = this.settingsToBackup(this.settings.settings);
    const exportedIds: Set<string> = new Set<string>();
    const omittedIds: Set<string> = new Set<string>();
    for (const e of this.repo.items()) {
      if (e.playbackAlias.length > 0) { omittedIds.add(e.id); continue; }
      const item: BackupItem = new BackupItem();
      item.id = e.id; item.fingerprint = e.fingerprint; item.fileName = e.fileName; item.title = e.title;
      item.mediaType = e.mediaType; item.size = e.size; item.durationMs = e.durationMs; item.positionMs = e.positionMs;
      item.completed = e.completed; item.favorite = e.favorite; item.lastPlayed = e.lastPlayed; item.dateAdded = e.dateAdded;
      doc.items.push(item);
      exportedIds.add(e.id);
    }
    for (const src of playlists) {
      const ids: string[] = src.itemIds.filter((id: string): boolean => exportedIds.has(id));
      if (ids.length === 0 && src.itemIds.some((id: string): boolean => omittedIds.has(id))) { continue; }
      const pl: BackupPlaylist = new BackupPlaylist();
      pl.name = src.name; pl.itemIds = ids;
      doc.playlists.push(pl);
    }
    return doc;
  }

  private parseDocument(text: string): BackupDocument {
    let parsed: BackupDocument;
    try { parsed = JSON.parse(text) as BackupDocument; } catch { throw new BackupFailure('parse'); }
    if (parsed === undefined || parsed === null || parsed.schemaVersion !== BACKUP_SCHEMA_VERSION) {
      throw new BackupFailure('version');
    }
    if (!Array.isArray(parsed.items) || !Array.isArray(parsed.playlists)) { throw new BackupFailure('parse'); }
    if (parsed.items.length > BACKUP_MAX_ITEMS || parsed.playlists.length > BACKUP_MAX_PLAYLISTS) {
      throw new BackupFailure('size');
    }
    const doc: BackupDocument = new BackupDocument();
    doc.appVersion = stringOr(parsed.appVersion, '', 64);
    doc.exportedAt = numberOr(parsed.exportedAt, 0);
    doc.settings = this.sanitizeSettings(parsed.settings);
    doc.exclusionRules = [];
    // Reserve ONLY explicit original IDs before assigning fallback IDs so a missing-ID
    // item can never steal an explicit ID belonging to a later item.
    const explicitIds: Set<string> = new Set<string>();
    for (const raw of parsed.items) {
      if (raw !== undefined && raw !== null && stringOr(raw.fileName, '', MAX_TEXT).length > 0) {
        const explicit: string = stringOr(raw.id, '', 128);
        if (explicit.length > 0) { explicitIds.add(explicit); }
      }
    }
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < parsed.items.length; i++) {
      const raw: BackupItem = parsed.items[i];
      if (raw === undefined || raw === null) { continue; }
      const fileName: string = stringOr(raw.fileName, '', MAX_TEXT);
      if (fileName.length === 0) { continue; }
      const item: BackupItem = new BackupItem();
      const explicit: string = stringOr(raw.id, '', 128);
      if (explicit.length > 0 && !seen.has(explicit)) {
        item.id = explicit;
      } else {
        let suffix: number = 0;
        let candidate: string = 'b' + i.toString();
        while (seen.has(candidate) || explicitIds.has(candidate)) {
          suffix++;
          candidate = 'b' + i.toString() + '_' + suffix.toString();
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
      if (item.durationMs > 0 && item.positionMs > item.durationMs) { item.positionMs = item.durationMs; }
      item.completed = boolOr(raw.completed, false);
      item.favorite = boolOr(raw.favorite, false);
      item.lastPlayed = Math.max(0, Math.round(numberOr(raw.lastPlayed, 0)));
      item.dateAdded = Math.max(0, Math.round(numberOr(raw.dateAdded, 0)));
      doc.items.push(item);
    }
    let totalPlaylistIds: number = 0;
    for (const raw of parsed.playlists) {
      if (raw === undefined || raw === null) { continue; }
      const name: string = stringOr(raw.name, '', MAX_TEXT);
      if (name.length === 0) { continue; }
      const pl: BackupPlaylist = new BackupPlaylist();
      pl.name = name;
      pl.itemIds = [];
      if (Array.isArray(raw.itemIds)) {
        for (const rid of raw.itemIds) {
          if (typeof rid !== 'string') { continue; }
          if (++totalPlaylistIds > BACKUP_MAX_PLAYLIST_IDS) { throw new BackupFailure('size'); }
          if (seen.has(rid)) { pl.itemIds.push(rid); }
        }
      }
      doc.playlists.push(pl);
    }
    return doc;
  }

  private sanitizeSettings(raw: BackupSettings | undefined): BackupSettings {
    const s: BackupSettings = new BackupSettings();
    if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) { return s; }
    s.themeMode = parseThemeMode(raw.themeMode);
    s.language = parseLanguageMode(raw.language);
    if (typeof raw.defaultSpeed === 'number' && Number.isFinite(raw.defaultSpeed)) {
      s.defaultSpeed = Math.min(4, Math.max(0.25, raw.defaultSpeed));
    }
    s.autoResume = typeof raw.autoResume === 'boolean' ? raw.autoResume : undefined;
    s.continueWatching = typeof raw.continueWatching === 'boolean' ? raw.continueWatching : undefined;
    s.listView = this.allowedSetting(raw.listView, [ListViewMode.LIST, ListViewMode.GRID, ListViewMode.POSTER]);
    s.sortMode = this.allowedSetting(raw.sortMode, [SortMode.RECENT_ADDED, SortMode.NAME, SortMode.DURATION, SortMode.SIZE, SortMode.LAST_PLAYED]);
    s.reduceMotion = typeof raw.reduceMotion === 'boolean' ? raw.reduceMotion : undefined;
    return s;
  }

  private allowedSetting(value: string | undefined, choices: string[]): string | undefined {
    return value !== undefined && choices.indexOf(value) >= 0 ? value : undefined;
  }

  private settingsToBackup(src: AppSettings): BackupSettings {
    const s: BackupSettings = new BackupSettings();
    s.themeMode = src.themeMode; s.language = src.language; s.defaultSpeed = src.defaultSpeed;
    s.autoResume = src.autoResume; s.continueWatching = src.continueWatching;
    s.listView = src.listView; s.sortMode = src.sortMode; s.reduceMotion = src.reduceMotion;
    return s;
  }

  private resolveSettings(restored: BackupSettings): AppSettings {
    const cur: AppSettings = this.settings.settings;
    const s: AppSettings = new AppSettings();
    s.themeMode = restored.themeMode ?? cur.themeMode;
    s.language = parseLanguageMode(restored.language) ?? cur.language;
    s.defaultSpeed = restored.defaultSpeed ?? cur.defaultSpeed;
    s.autoResume = restored.autoResume ?? cur.autoResume;
    s.continueWatching = restored.continueWatching ?? cur.continueWatching;
    s.listView = restored.listView ?? cur.listView;
    s.sortMode = restored.sortMode ?? cur.sortMode;
    s.reduceMotion = restored.reduceMotion ?? cur.reduceMotion;
    s.skipSegmentsEnabled = cur.skipSegmentsEnabled;
    return s;
  }

  private settingsChanged(next: AppSettings): boolean {
    return JSON.stringify(this.settingsToBackup(next)) !== JSON.stringify(this.settingsToBackup(this.settings.settings));
  }

  private journalPath(): string { return this.repo.filesDirPath() + '/' + BACKUP_RESTORE_JOURNAL_FILE; }

  private async recoverPendingRestore(restoreLanguage: boolean = true): Promise<void> {
    await this.settings.beginBackupRestore();
    const path: string = this.journalPath();
    try {
      const libraryRestoreId: string = await this.repo.resolveBackupRestoreId();
      let stat: fs.Stat;
      try { stat = await fs.stat(path); } catch (statErr) {
        if ((statErr as BusinessError).code === 13900002) { this.settings.endBackupRestore(); return; }
        throw statErr as Error;
      }
      if (!this.settings.isReady() || stat.size <= 0 || stat.size > MAX_JOURNAL_BYTES) { throw new BackupFailure('recovery'); }
      const pending: PendingBackupRestore = JSON.parse(await fs.readText(path)) as PendingBackupRestore;
      if (pending === null || typeof pending !== 'object' || typeof pending.id !== 'string' ||
        !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(pending.id) ||
        !this.validJournalSettings(pending.previousSettings)) { throw new BackupFailure('recovery'); }
      if (libraryRestoreId !== pending.id) {
        const prev: AppSettings = this.resolveSettings(pending.previousSettings);
        await this.settings.writeBackupSettings(prev);
        if (restoreLanguage) { this.settings.applyBackupLanguage(prev.language); }
        this.settings.publishBackupSettings(prev);
      } else {
        this.settings.applyBackupLanguage(this.settings.settings.language);
        this.settings.publishBackupSettings(this.settings.settings);
      }
      await this.clearRestoreJournal();
    } catch (err) {
      this.settings.endBackupRestore();
      hilog.warn(DOMAIN, TAG, 'backup recovery failed code=%{public}d ready=%{public}s',
        (err as BusinessError).code ?? 0, this.repo.isReady() ? 'true' : 'false');
      throw new BackupFailure('recovery');
    }
  }

  private validJournalSettings(v: BackupSettings | undefined): boolean {
    return v !== undefined && v !== null && typeof v.themeMode === 'string' && typeof v.language === 'string' &&
      typeof v.defaultSpeed === 'number' && Number.isFinite(v.defaultSpeed) &&
      typeof v.autoResume === 'boolean' && typeof v.continueWatching === 'boolean' &&
      typeof v.listView === 'string' && typeof v.sortMode === 'string' && typeof v.reduceMotion === 'boolean';
  }

  private async clearRestoreJournal(): Promise<void> {
    try { await fs.unlink(this.journalPath()); } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup recovery record cleanup failed code=%{public}d', (err as BusinessError).code ?? 0);
      throw new BackupFailure('recovery');
    }
    this.settings.endBackupRestore();
  }

  private async writeAtomicFile(path: string, text: string): Promise<void> {
    try {
      const encoded: Uint8Array = new util.TextEncoder().encodeInto(text);
      if (path === this.journalPath() && encoded.byteLength > MAX_JOURNAL_BYTES) { throw new BackupFailure('write'); }
      await writeTextAtomic(path, text);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup write failed code=%{public}d', (err as BusinessError).code ?? 0);
      throw new BackupFailure('write');
    }
  }

  private appVersion(): string {
    try {
      return bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    } catch { return '1.0.0'; }
  }
}
