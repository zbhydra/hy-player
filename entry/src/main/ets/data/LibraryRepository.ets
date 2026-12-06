import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { isDirectMediaId } from '../features/folders/DirectMedia';
import { isMissingFileError, writeTextAtomic } from './AtomicFile';
import { CompletionBehavior, normalizeCompletionOverride } from './SettingsRepository';

const DOMAIN: number = 0x0000;
const TAG: string = 'LibraryRepository';
const LIBRARY_VERSION: number = 5;
const LIBRARY_FILE: string = 'library.json';
export const BACKUP_RESTORE_JOURNAL_FILE: string = 'backup-restore.json';
const SAVE_DEBOUNCE_MS: number = 800;
const STAT_CONCURRENCY: number = 24;

export enum MediaType { VIDEO = 'video', AUDIO = 'audio', SUBTITLE = 'subtitle', OTHER = 'other' }
export enum ThumbnailState { PENDING, READY, UNAVAILABLE, RETRY, FAILED, EVICTED }

export class MediaEntry {
  id: string = ''; title: string = ''; fileName: string = ''; sandboxPath: string = ''; sourceUri: string = '';
  playbackAlias: string = ''; fingerprint: string = ''; mediaType: string = MediaType.VIDEO;
  size: number = 0; mtime: number = 0; durationMs: number = 0; width: number = 0; height: number = 0;
  dateAdded: number = 0; lastPlayed: number = 0; positionMs: number = 0; completed: boolean = false;
  completionBehavior: CompletionBehavior | undefined = undefined;
  favorite: boolean = false; missing: boolean = false; sourcePersisted: boolean = false;
  metadataState: number = 0; thumbPath: string = ''; thumbnailState: ThumbnailState = ThumbnailState.PENDING;
  thumbnailRetryAt: number = 0; posterPath: string = ''; year: number = 0; plot: string = '';
  genre: string = ''; rating: number = 0; scrapeSource: string = ''; uniqueId: string = '';
}

export class MovieMetadata {
  title: string = ''; year: number = 0; plot: string = ''; genre: string = '';
  rating: number = 0; uniqueId: string = ''; posterPath: string = '';
}

export class MetadataUpdate {
  durationMs: number | undefined = undefined; width: number | undefined = undefined; height: number | undefined = undefined;
  missing: boolean | undefined = undefined; metadataState: number | undefined = undefined;
  thumbPath: string | undefined = undefined; thumbnailState: ThumbnailState | undefined = undefined;
  thumbnailRetryAt: number = 0;
}

export class MovieMetadataSave { ok: boolean = false; posterUsed: boolean = false; replacedPoster: string = ''; }
export class ImportedEntryCommit { entry: MediaEntry | undefined = undefined; duplicate: boolean = false; error: string = ''; }
export class MediaDeleteResult { error: string = ''; cleanupPending: boolean = false; }
class MediaEditCommit { error: string = ''; previous: MediaEntry | undefined = undefined; }

export function allowsTmdbMatch(entry: MediaEntry): boolean {
  return entry.playbackAlias.length === 0 && entry.mediaType === MediaType.VIDEO &&
    (entry.scrapeSource.length === 0 || entry.scrapeSource === 'tmdb');
}

export class Playlist {
  id: string = ''; name: string = ''; createdAt: number = 0; updatedAt: number = 0;
  itemIds: string[] = []; completionBehavior: CompletionBehavior | undefined = undefined;
}

export class ThumbnailCleanup {
  path: string = ''; entryId: string = '';
  constructor(path: string = '', entryId: string = '') { this.path = path; this.entryId = entryId; }
}

class LibraryData {
  version: number = LIBRARY_VERSION; lastRestoreId: string = '';
  items: MediaEntry[] = []; playlists: Playlist[] = []; thumbnailCleanup: ThumbnailCleanup[] = [];
}

export function cloneEntry(s: MediaEntry): MediaEntry {
  const c: MediaEntry = new MediaEntry();
  c.id = s.id; c.title = s.title; c.fileName = s.fileName; c.sandboxPath = s.sandboxPath; c.sourceUri = s.sourceUri;
  c.playbackAlias = s.playbackAlias; c.fingerprint = s.fingerprint; c.mediaType = s.mediaType;
  c.size = s.size; c.mtime = s.mtime; c.durationMs = s.durationMs; c.width = s.width; c.height = s.height;
  c.dateAdded = s.dateAdded; c.lastPlayed = s.lastPlayed; c.positionMs = s.positionMs; c.completed = s.completed;
  c.completionBehavior = s.completionBehavior; c.favorite = s.favorite; c.missing = s.missing;
  c.sourcePersisted = s.sourcePersisted; c.metadataState = s.metadataState; c.thumbPath = s.thumbPath;
  c.thumbnailState = s.thumbnailState; c.thumbnailRetryAt = s.thumbnailRetryAt; c.posterPath = s.posterPath;
  c.year = s.year; c.plot = s.plot; c.genre = s.genre; c.rating = s.rating; c.scrapeSource = s.scrapeSource; c.uniqueId = s.uniqueId;
  return c;
}

function clonePlaylist(s: Playlist): Playlist {
  const c: Playlist = new Playlist();
  c.id = s.id; c.name = s.name; c.createdAt = s.createdAt; c.updatedAt = s.updatedAt;
  c.itemIds = s.itemIds.slice(); c.completionBehavior = s.completionBehavior;
  return c;
}

export function pathInside(path: string, directory: string): boolean {
  if (directory.length === 0 || path.length <= directory.length) { return false; }
  const prefix: string = directory.endsWith('/') ? directory : directory + '/';
  if (!path.startsWith(prefix) || path.indexOf('\\') >= 0 || path.indexOf('\u0000') >= 0) { return false; }
  const rel: string = path.substring(prefix.length);
  for (const part of rel.split('/')) { if (part === '..' || part === '.') { return false; } }
  return rel.length > 0;
}

function strOr(v: string | undefined, fb: string = ''): string { return typeof v === 'string' ? v : fb; }
function nonNeg(v: number | undefined): number { return typeof v === 'number' && Number.isFinite(v) ? Math.max(0, v) : 0; }

function normalizeEntry(raw: MediaEntry): MediaEntry | undefined {
  if (raw === undefined || raw === null || typeof raw.id !== 'string' || raw.id.length === 0) { return undefined; }
  const e: MediaEntry = new MediaEntry();
  e.id = raw.id;
  e.title = typeof raw.title === 'string' && raw.title.length > 0 ? raw.title : strOr(raw.fileName, raw.id);
  e.fileName = strOr(raw.fileName, e.title);
  e.sandboxPath = strOr(raw.sandboxPath); e.sourceUri = strOr(raw.sourceUri);
  e.playbackAlias = strOr(raw.playbackAlias); e.fingerprint = strOr(raw.fingerprint);
  e.mediaType = strOr(raw.mediaType, MediaType.VIDEO);
  e.size = nonNeg(raw.size); e.mtime = nonNeg(raw.mtime); e.durationMs = nonNeg(raw.durationMs);
  e.width = nonNeg(raw.width); e.height = nonNeg(raw.height); e.dateAdded = nonNeg(raw.dateAdded);
  e.lastPlayed = nonNeg(raw.lastPlayed); e.positionMs = nonNeg(raw.positionMs);
  e.completed = raw.completed === true; e.completionBehavior = normalizeCompletionOverride(raw.completionBehavior);
  e.favorite = raw.favorite === true; e.missing = raw.missing === true; e.sourcePersisted = raw.sourcePersisted === true;
  e.metadataState = typeof raw.metadataState === 'number' && Number.isFinite(raw.metadataState) ? raw.metadataState : 0;
  e.thumbPath = strOr(raw.thumbPath);
  e.thumbnailState = typeof raw.thumbnailState === 'number' && raw.thumbnailState >= ThumbnailState.PENDING &&
    raw.thumbnailState <= ThumbnailState.EVICTED ? raw.thumbnailState :
    (e.thumbPath.length > 0 ? ThumbnailState.READY : ThumbnailState.PENDING);
  e.thumbnailRetryAt = nonNeg(raw.thumbnailRetryAt);
  e.posterPath = strOr(raw.posterPath); e.year = Math.round(nonNeg(raw.year));
  e.plot = strOr(raw.plot); e.genre = strOr(raw.genre);
  e.rating = Math.min(10, nonNeg(raw.rating));
  e.scrapeSource = strOr(raw.scrapeSource); e.uniqueId = strOr(raw.uniqueId);
  return e;
}

export type LibraryListener = () => void;

export class LibraryRepository {
  private static instanceValue: LibraryRepository | undefined = undefined;
  static instance(): LibraryRepository {
    if (LibraryRepository.instanceValue === undefined) { LibraryRepository.instanceValue = new LibraryRepository(); }
    return LibraryRepository.instanceValue;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private filesDir: string = ''; private libraryPath: string = '';
  private mediaDir: string = ''; private thumbDir: string = ''; private coverDir: string = '';
  private data: LibraryData = new LibraryData();
  private byId: Map<string, MediaEntry> = new Map<string, MediaEntry>();
  private ready: boolean = false;
  private initPromise: Promise<void> | undefined = undefined;
  private writeTail: Promise<void> = Promise.resolve();
  private dirtySave: boolean = false;
  private saveTimer: number = -1;
  private exclusive: boolean = false;
  private exclusiveTail: Promise<void> = Promise.resolve();
  private restoreDeferred: (() => void)[] = [];
  private restoreGeneration: number = 0;
  private sandboxValidationChanges: Set<MediaEntry> | undefined = undefined;
  private pendingFileCleanup: Set<string> = new Set<string>();
  private listeners: LibraryListener[] = [];
  private maintenanceScheduled: boolean = false;

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.ready) { return; }
    if (this.initPromise !== undefined) { return this.initPromise; }
    this.initPromise = this.doInit(context).finally((): void => { if (!this.ready) { this.initPromise = undefined; } });
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    this.context = context; this.filesDir = context.filesDir;
    this.libraryPath = this.filesDir + '/' + LIBRARY_FILE;
    this.mediaDir = this.filesDir + '/media'; this.thumbDir = this.filesDir + '/thumbnails'; this.coverDir = this.filesDir + '/covers';
    await Promise.all([this.ensureDir(this.mediaDir), this.ensureDir(this.thumbDir), this.ensureDir(this.coverDir)]);
    await this.loadFromDisk();
    this.ready = true; this.notify();
    if (!this.maintenanceScheduled) {
      this.maintenanceScheduled = true;
      setTimeout((): void => {
        this.cleanupPartFiles(this.mediaDir, 0).catch((): void => {});
        this.cleanupPartFiles(this.coverDir, 0).catch((): void => {});
      }, 1500);
    }
  }

  private async ensureDir(path: string): Promise<void> {
    try { if (!await fs.access(path)) { await fs.mkdir(path, true); } }
    catch (err) { hilog.warn(DOMAIN, TAG, 'ensureDir failed code=%{public}d', (err as BusinessError).code ?? 0); }
  }

  private async cleanupPartFiles(directory: string, depth: number): Promise<void> {
    if (depth > 2) { return; }
    let names: string[] = [];
    try { names = await fs.listFile(directory); } catch { return; }
    const subdirs: string[] = [];
    for (const name of names) {
      const child: string = directory + '/' + name;
      if (name.endsWith('.part')) { await fs.unlink(child).catch((): void => {}); }
      else if (depth < 2 && name.indexOf('.') < 0) { subdirs.push(child); }
    }
    for (const dir of subdirs) {
      try { if ((await fs.stat(dir)).isDirectory()) { await this.cleanupPartFiles(dir, depth + 1); } } catch {}
    }
  }

  private rebuildIndex(): void {
    this.byId.clear();
    for (const item of this.data.items) { this.byId.set(item.id, item); }
  }

  private async loadFromDisk(): Promise<void> {
    for (const candidate of [this.libraryPath, this.libraryPath + '.bak']) {
      try {
        if (!await fs.access(candidate)) { continue; }
        const text: string = await fs.readText(candidate);
        if (text.trim().length === 0) { continue; }
        this.data = this.normalizeLibrary(JSON.parse(text) as LibraryData);
        this.rebuildIndex();
        return;
      } catch { hilog.warn(DOMAIN, TAG, 'library load failed'); }
    }
    this.data = new LibraryData(); this.rebuildIndex();
  }

  private normalizeLibrary(parsed: LibraryData): LibraryData {
    const out: LibraryData = new LibraryData();
    if (parsed === undefined || parsed === null) { return out; }
    out.lastRestoreId = strOr(parsed.lastRestoreId);
    const seenItems: Set<string> = new Set<string>();
    if (Array.isArray(parsed.items)) {
      for (const raw of parsed.items) {
        const e: MediaEntry | undefined = normalizeEntry(raw);
        if (e !== undefined && !seenItems.has(e.id)) { seenItems.add(e.id); out.items.push(e); }
      }
    }
    const seenPl: Set<string> = new Set<string>();
    if (Array.isArray(parsed.playlists)) {
      for (const raw of parsed.playlists) {
        if (raw === undefined || raw === null || typeof raw.id !== 'string' || raw.id.length === 0 || seenPl.has(raw.id)) { continue; }
        seenPl.add(raw.id);
        const pl: Playlist = new Playlist();
        pl.id = raw.id; pl.name = strOr(raw.name); pl.createdAt = nonNeg(raw.createdAt); pl.updatedAt = nonNeg(raw.updatedAt);
        pl.itemIds = Array.isArray(raw.itemIds) ? raw.itemIds.filter((id: string): boolean => typeof id === 'string') : [];
        pl.completionBehavior = normalizeCompletionOverride(raw.completionBehavior);
        out.playlists.push(pl);
      }
    }
    if (Array.isArray(parsed.thumbnailCleanup)) {
      const seenPaths: Set<string> = new Set<string>();
      for (const raw of parsed.thumbnailCleanup) {
        if (raw !== undefined && raw !== null && typeof raw.path === 'string' && raw.path.length > 0 && !seenPaths.has(raw.path)) {
          seenPaths.add(raw.path);
          out.thumbnailCleanup.push(new ThumbnailCleanup(raw.path, strOr(raw.entryId)));
        }
      }
    }
    return out;
  }

  async validateSandboxFiles(): Promise<number> {
    if (!this.ready || this.exclusive) { return 0; }
    const byDir: Map<string, MediaEntry[]> = new Map<string, MediaEntry[]>();
    for (const entry of this.data.items) {
      if (isDirectMediaId(entry.id) || entry.sandboxPath.length === 0) { continue; }
      const slash: number = entry.sandboxPath.lastIndexOf('/');
      const dir: string = slash > 0 ? entry.sandboxPath.substring(0, slash) : '';
      let list: MediaEntry[] | undefined = byDir.get(dir);
      if (list === undefined) { list = []; byDir.set(dir, list); }
      list.push(entry);
    }
    if (byDir.size === 0) { return 0; }
    const localChanges: Set<MediaEntry> = new Set<MediaEntry>();
    this.sandboxValidationChanges = localChanges;
    let changed: number = 0;
    const dirs: string[] = Array.from(byDir.keys());
    let dirIdx: number = 0;
    const worker = async (): Promise<void> => {
      while (dirIdx < dirs.length && !this.exclusive) {
        const dir: string = dirs[dirIdx++];
        const entries: MediaEntry[] = byDir.get(dir) ?? [];
        let dirSet: Set<string> | undefined = undefined;
        let dirMissing: boolean = false;
        if (dir.length > 0) {
          try { dirSet = new Set<string>(await fs.listFile(dir)); }
          catch (err) { if (isMissingFileError(err as Object)) { dirMissing = true; } }
        }
        for (const entry of entries) {
          if (this.exclusive) { break; }
          const path: string = entry.sandboxPath;
          let exists: boolean = false;
          if (dirSet !== undefined) { exists = dirSet.has(path.substring(dir.length + 1)); }
          else if (!dirMissing) { try { exists = await fs.access(path); } catch { exists = false; } }
          if (this.exclusive || localChanges.has(entry) || entry.sandboxPath !== path) { continue; }
          if (entry.missing !== !exists) { entry.missing = !exists; changed++; }
        }
      }
    };
    const workers: Promise<void>[] = [];
    for (let w = 0; w < Math.min(STAT_CONCURRENCY, dirs.length); w++) { workers.push(worker()); }
    await Promise.all(workers);
    if (this.sandboxValidationChanges === localChanges) { this.sandboxValidationChanges = undefined; }
    if (changed > 0) { this.queueSave(); this.notify(); }
    return changed;
  }

  isReady(): boolean { return this.ready; }
  filesDirPath(): string { return this.filesDir; }
  mediaDirPath(): string { return this.mediaDir; }
  thumbDirPath(): string { return this.thumbDir; }
  coverDirPath(): string { return this.coverDir; }
  metadataWorkReady(): boolean { return this.writeBlocker().length === 0; }
  metadataGeneration(): number { return this.restoreGeneration; }
  contextValue(): common.UIAbilityContext | undefined { return this.context; }
  items(): MediaEntry[] { return this.data.items.map((item: MediaEntry): MediaEntry => cloneEntry(item)); }
  rawItems(): MediaEntry[] { return this.data.items; }
  playlists(): Playlist[] { return this.data.playlists.map((p: Playlist): Playlist => clonePlaylist(p)); }
  peekEntry(id: string): MediaEntry | undefined { return this.byId.get(id); }
  findEntry(id: string): MediaEntry | undefined { const e = this.byId.get(id); return e === undefined ? undefined : cloneEntry(e); }
  pendingThumbnails(): ThumbnailCleanup[] { return this.data.thumbnailCleanup.slice(); }
  async resolveBackupRestoreId(): Promise<string> { return this.ready ? this.data.lastRestoreId : ''; }

  addListener(listener: LibraryListener): void { if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); } }
  removeListener(listener: LibraryListener): void { const i = this.listeners.indexOf(listener); if (i >= 0) { this.listeners.splice(i, 1); } }
  private notify(): void { for (const l of this.listeners.slice()) { try { l(); } catch {} } }
  private writeBlocker(): string { return !this.ready || this.libraryPath.length === 0 ? 'missing' : (this.exclusive ? 'busy' : ''); }
  private deferDuringRestore(action: () => void): boolean { if (!this.exclusive) { return false; } this.restoreDeferred.push(action); return true; }

  private async tryWriteData(data: LibraryData = this.data): Promise<boolean> {
    if (this.libraryPath.length === 0) { return true; }
    try { await writeTextAtomic(this.libraryPath, JSON.stringify(data)); return true; }
    catch { hilog.warn(DOMAIN, TAG, 'library write failed'); return false; }
  }

  private enqueueWrite<T>(task: () => Promise<T>): Promise<T> {
    const next: Promise<T> = this.writeTail.then(task, task);
    this.writeTail = next.then((): void => {}, (): void => {});
    return next;
  }

  private queueSave(immediate: boolean = false): void {
    if (!this.ready || this.libraryPath.length === 0) { return; }
    this.dirtySave = true;
    if (immediate) {
      this.clearSaveTimer();
      this.enqueueWrite<void>(async (): Promise<void> => {
        if (!this.dirtySave) { return; }
        this.dirtySave = false; await this.tryWriteData(this.data);
      });
      return;
    }
    if (this.saveTimer >= 0) { return; }
    this.saveTimer = setTimeout((): void => {
      this.saveTimer = -1;
      if (this.dirtySave && !this.exclusive) { this.queueSave(true); }
    }, SAVE_DEBOUNCE_MS);
  }

  private clearSaveTimer(): void { if (this.saveTimer >= 0) { clearTimeout(this.saveTimer); this.saveTimer = -1; } }

  async flushSaves(): Promise<void> {
    this.clearSaveTimer();
    if (this.dirtySave) {
      this.dirtySave = false;
      await this.enqueueWrite<void>(async (): Promise<void> => { await this.tryWriteData(this.data); });
    } else {
      await this.writeTail;
    }
  }

  async runExclusive(operation: () => Promise<void>): Promise<void> {
    const prev: Promise<void> = this.exclusiveTail;
    let release: () => void = (): void => {};
    this.exclusiveTail = new Promise<void>((r: () => void): void => { release = r; });
    await prev; this.exclusive = true;
    try { await this.flushSaves(); await operation(); }
    finally {
      this.exclusive = false;
      const deferred: (() => void)[] = this.restoreDeferred.splice(0, this.restoreDeferred.length);
      release();
      for (const fn of deferred) { fn(); }
    }
  }

  async commitBackupRestore(restoreId: string, items: MediaEntry[], playlists: Playlist[]): Promise<boolean> {
    const next: LibraryData = new LibraryData();
    next.lastRestoreId = restoreId;
    next.items = items.map((e: MediaEntry): MediaEntry => cloneEntry(e));
    next.playlists = playlists.map((p: Playlist): Playlist => clonePlaylist(p));
    next.thumbnailCleanup = this.data.thumbnailCleanup.slice();
    if (!(await this.tryWriteData(next))) { return false; }
    this.data = next; this.rebuildIndex(); this.dirtySave = false; this.restoreGeneration++; this.notify();
    return true;
  }

  entriesByIds(ids: string[]): MediaEntry[] {
    const out: MediaEntry[] = [];
    for (const id of ids) { const e = this.byId.get(id); if (e !== undefined) { out.push(cloneEntry(e)); } }
    return out;
  }

  findDuplicate(fileName: string, size: number, sourceUri: string): MediaEntry | undefined {
    for (const item of this.data.items) {
      if (item.missing || isDirectMediaId(item.id)) { continue; }
      if ((sourceUri.length > 0 && item.sourceUri === sourceUri && item.size === size) ||
        (item.fileName === fileName && item.size === size && size > 0)) { return cloneEntry(item); }
    }
    return undefined;
  }

  commitOfflineEntry(entry: MediaEntry): Promise<ImportedEntryCommit> {
    return this.enqueueWrite<ImportedEntryCommit>(async (): Promise<ImportedEntryCommit> => {
      const res: ImportedEntryCommit = new ImportedEntryCommit();
      res.error = this.writeBlocker();
      if (res.error.length > 0) { return res; }
      const existing: MediaEntry | undefined = this.byId.get(entry.id);
      const copy: MediaEntry = cloneEntry(entry);
      const staged: LibraryData = this.stageLibrary();
      const idx: number = existing !== undefined ? this.data.items.indexOf(existing) : -1;
      if (idx >= 0) { staged.items[idx] = copy; } else { staged.items.unshift(copy); }
      if (!(await this.tryWriteData(staged))) { res.error = 'save'; return res; }
      this.data.items = staged.items; this.rebuildIndex(); res.entry = cloneEntry(copy); this.notify();
      return res;
    });
  }

  removeOfflineEntry(id: string, expectedPath: string): Promise<string> {
    return this.enqueueWrite<string>(async (): Promise<string> => {
      const blocker: string = this.writeBlocker();
      if (blocker.length > 0) { return blocker; }
      const existing: MediaEntry | undefined = this.byId.get(id);
      if (existing === undefined || (expectedPath.length > 0 && existing.sandboxPath !== expectedPath)) { return ''; }
      const changes: LibraryData = this.stageLibrary();
      changes.items = changes.items.filter((i: MediaEntry): boolean => i.id !== id);
      changes.playlists = this.prunePlaylists(changes.playlists, new Set<string>([id]));
      this.retireLegacyThumbnail(changes, existing);
      if (!(await this.tryWriteData(changes))) { return 'save'; }
      this.data.items = changes.items; this.data.playlists = changes.playlists;
      this.data.thumbnailCleanup = changes.thumbnailCleanup; this.rebuildIndex();
      if (this.isGeneratedThumbnail(existing.thumbPath, existing.id)) { this.pendingFileCleanup.add(existing.thumbPath); }
      if (pathInside(existing.posterPath, this.coverDir)) { this.pendingFileCleanup.add(existing.posterPath); }
      await this.cleanPendingFiles(); this.notify();
      return '';
    });
  }

  commitImportedEntry(entry: MediaEntry, isActive: () => boolean = (): boolean => true): Promise<ImportedEntryCommit> {
    return this.enqueueWrite<ImportedEntryCommit>(async (): Promise<ImportedEntryCommit> => {
      const res: ImportedEntryCommit = new ImportedEntryCommit();
      res.error = this.writeBlocker();
      if (res.error.length > 0 || !isActive()) { if (res.error.length === 0) { res.error = 'cancelled'; } return res; }
      const existing: MediaEntry | undefined = this.findDuplicate(entry.fileName, entry.size, entry.sourceUri);
      if (existing !== undefined) { res.duplicate = true; res.entry = existing; return res; }
      const copy: MediaEntry = cloneEntry(entry);
      const staged: LibraryData = this.stageLibrary(); staged.items.unshift(copy);
      if (!(await this.tryWriteData(staged))) { res.error = 'save'; return res; }
      this.data.items.unshift(copy); this.byId.set(copy.id, copy); res.entry = cloneEntry(copy); this.notify();
      return res;
    });
  }

  private stageLibrary(): LibraryData {
    const s: LibraryData = new LibraryData();
    s.lastRestoreId = this.data.lastRestoreId; s.items = this.data.items.slice();
    s.playlists = this.data.playlists.slice(); s.thumbnailCleanup = this.data.thumbnailCleanup.slice();
    return s;
  }

  private prunePlaylists(playlists: Playlist[], removeIds: Set<string>): Playlist[] {
    const stamp: number = Date.now();
    return playlists.map((pl: Playlist): Playlist => {
      const kept: string[] = pl.itemIds.filter((id: string): boolean => !removeIds.has(id));
      if (kept.length === pl.itemIds.length) { return pl; }
      const u: Playlist = clonePlaylist(pl); u.itemIds = kept; u.updatedAt = stamp; return u;
    });
  }

  private sameMetadataSource(a: MediaEntry, b: MediaEntry): boolean {
    return a.sandboxPath === b.sandboxPath && a.mtime === b.mtime && a.size === b.size &&
      a.fingerprint === b.fingerprint && a.mediaType === b.mediaType;
  }

  syncReferences(found: MediaEntry[], covered: (path: string) => boolean): void {
    if (this.deferDuringRestore((): void => this.syncReferences(found, covered)) || !this.isReady()) { return; }
    const foundById: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const e of found) { foundById.set(e.id, e); }
    let changed: boolean = false;
    for (const entry of this.data.items) {
      if (!isDirectMediaId(entry.id)) { continue; }
      const src: MediaEntry | undefined = foundById.get(entry.id);
      foundById.delete(entry.id);
      if (src === undefined) {
        if (!entry.missing && covered(entry.sandboxPath)) {
          this.sandboxValidationChanges?.add(entry); entry.missing = true; changed = true;
        }
        continue;
      }
      if (!entry.missing && this.sameMetadataSource(entry, src)) { continue; }
      if (!this.sameMetadataSource(entry, src)) {
        const oldThumb: string = entry.thumbPath;
        entry.fileName = src.fileName; entry.sandboxPath = src.sandboxPath; entry.mediaType = src.mediaType;
        entry.size = src.size; entry.mtime = src.mtime; entry.fingerprint = src.fingerprint;
        entry.durationMs = 0; entry.positionMs = 0; entry.completed = false; entry.metadataState = 0;
        entry.thumbPath = ''; entry.thumbnailState = ThumbnailState.PENDING;
        if (this.isGeneratedThumbnail(oldThumb, entry.id)) { this.pendingFileCleanup.add(oldThumb); }
      }
      entry.missing = false; changed = true;
    }
    foundById.forEach((e: MediaEntry): void => { this.data.items.push(e); this.byId.set(e.id, e); changed = true; });
    if (changed) {
      this.queueSave(); this.notify();
      if (this.pendingFileCleanup.size > 0) {
        this.enqueueWrite<void>((): Promise<void> => this.cleanPendingFiles()).catch((): void => {});
      }
    }
  }

  canSetTmdbPoster(posterPath: string): boolean { return posterPath.length === 0 || this.isTmdbPoster(posterPath); }

  private isTmdbPoster(posterPath: string): boolean {
    const prefix: string = this.coverDir + '/tmdb-';
    return this.coverDir.length > 0 && posterPath.startsWith(prefix) &&
      /^[a-f0-9-]+\.(jpg|png)$/.test(posterPath.substring(prefix.length));
  }

  async applyTmdbMetadata(entryId: string, metadata: MovieMetadata, isActive: () => boolean): Promise<MovieMetadataSave> {
    const saved: MovieMetadataSave = new MovieMetadataSave();
    const committed: MediaEditCommit = await this.commitMediaEdit(entryId, (e: MediaEntry): void => {
      const prevUniqueId: string = e.uniqueId;
      e.title = metadata.title; e.year = metadata.year; e.plot = metadata.plot; e.genre = metadata.genre;
      e.rating = metadata.rating; e.uniqueId = metadata.uniqueId; e.scrapeSource = 'tmdb';
      if (this.isTmdbPoster(metadata.posterPath) && this.canSetTmdbPoster(e.posterPath)) {
        saved.posterUsed = true; saved.replacedPoster = e.posterPath; e.posterPath = metadata.posterPath;
      } else if (prevUniqueId !== metadata.uniqueId && this.isTmdbPoster(e.posterPath)) {
        saved.replacedPoster = e.posterPath; e.posterPath = '';
      }
    }, (e: MediaEntry): boolean => allowsTmdbMatch(e) && isActive());
    if (committed.error.length > 0) { return new MovieMetadataSave(); }
    saved.ok = true; return saved;
  }

  async updateMetadataAndWait(expected: MediaEntry, generation: number, update: MetadataUpdate): Promise<string> {
    const res: MediaEditCommit = await this.commitMediaEdit(expected.id, (e: MediaEntry): void => {
      e.durationMs = update.durationMs ?? e.durationMs;
      e.width = update.width ?? e.width; e.height = update.height ?? e.height;
      if (update.missing !== undefined) { this.sandboxValidationChanges?.add(e); e.missing = update.missing; }
      e.metadataState = update.metadataState ?? e.metadataState;
      e.thumbPath = update.thumbPath ?? e.thumbPath;
      if (update.thumbnailState !== undefined) { e.thumbnailState = update.thumbnailState; e.thumbnailRetryAt = update.thumbnailRetryAt; }
    }, (e: MediaEntry): boolean => this.restoreGeneration === generation && this.sameMetadataSource(e, expected) &&
      e.thumbPath === expected.thumbPath && e.thumbnailState === expected.thumbnailState);
    return res.error;
  }

  isGeneratedThumbnail(path: string, legacyId: string = ''): boolean {
    const prefix: string = this.thumbDir + '/';
    if (this.thumbDir.length === 0 || !path.startsWith(prefix)) { return false; }
    const name: string = path.substring(prefix.length);
    if (/^frame-[a-f0-9-]{36}\.webp$/.test(name)) { return true; }
    return /^[a-zA-Z0-9_-]{1,120}$/.test(legacyId) &&
      (name === legacyId + '.jpg' ||
        (name.startsWith(legacyId + '-') && /^[a-z0-9]{1,16}\.jpg$/.test(name.substring(legacyId.length + 1))));
  }

  private isLegacyThumbnail(path: string, entryId: string): boolean {
    return !this.isGeneratedThumbnail(path) && this.isGeneratedThumbnail(path, entryId);
  }

  private retireLegacyThumbnail(lib: LibraryData, e: MediaEntry): void {
    if (this.isLegacyThumbnail(e.thumbPath, e.id) && !lib.thumbnailCleanup.some((f: ThumbnailCleanup): boolean => f.path === e.thumbPath)) {
      lib.thumbnailCleanup.push(new ThumbnailCleanup(e.thumbPath, e.id));
    }
  }

  private forgetThumbnailCleanup(paths: Set<string>): void {
    if (paths.size === 0 || this.data.thumbnailCleanup.length === 0) { return; }
    const rem: ThumbnailCleanup[] = this.data.thumbnailCleanup.filter((f: ThumbnailCleanup): boolean => !paths.has(f.path));
    if (rem.length !== this.data.thumbnailCleanup.length) { this.data.thumbnailCleanup = rem; this.queueSave(); }
  }

  async discardGeneratedThumbnail(path: string, entryId: string = ''): Promise<boolean> {
    if (!this.isGeneratedThumbnail(path, entryId)) { return false; }
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || this.data.items.some((e: MediaEntry): boolean =>
        e.thumbPath === path || e.posterPath === path || e.sandboxPath === path)) { return false; }
      try {
        if ((await fs.lstat(path)).isFile()) { await fs.unlink(path); this.forgetThumbnailCleanup(new Set<string>([path])); return true; }
      } catch (err) {
        if (isMissingFileError(err as Object)) { this.forgetThumbnailCleanup(new Set<string>([path])); return true; }
      }
      return false;
    });
  }

  reclaimGeneratedThumbnails(paths: string[], evictLinked: boolean, mayRemove: (path: string) => boolean): Promise<string[]> {
    const requested: Set<string> = new Set<string>(paths);
    return this.enqueueWrite<string[]>(async (): Promise<string[]> => {
      if (this.writeBlocker().length > 0) { return []; }
      const managed: Set<string> = new Set<string>();
      requested.forEach((p: string): void => {
        if (mayRemove(p) && (this.isGeneratedThumbnail(p) || (p.endsWith('.part') && this.isGeneratedThumbnail(p.slice(0, -5))))) {
          managed.add(p);
        }
      });
      for (const f of this.data.thumbnailCleanup) {
        if (requested.has(f.path) && mayRemove(f.path) && this.isLegacyThumbnail(f.path, f.entryId)) { managed.add(f.path); }
      }
      const blocked: Set<string> = new Set<string>();
      for (const e of this.data.items) {
        blocked.add(e.posterPath); blocked.add(e.sandboxPath);
        if (!requested.has(e.thumbPath)) { continue; }
        if (!evictLinked || !this.isGeneratedThumbnail(e.thumbPath, e.id)) { blocked.add(e.thumbPath); }
        else if (mayRemove(e.thumbPath)) { managed.add(e.thumbPath); }
      }
      blocked.forEach((p: string): void => { managed.delete(p); });
      if (managed.size === 0) { return []; }
      const changes: LibraryData = this.stageLibrary();
      let changed: boolean = false;
      for (let i = 0; i < changes.items.length; i++) {
        const item: MediaEntry = changes.items[i];
        if (managed.has(item.thumbPath)) {
          this.retireLegacyThumbnail(changes, item);
          const u: MediaEntry = cloneEntry(item); u.thumbPath = ''; u.thumbnailState = ThumbnailState.EVICTED; u.thumbnailRetryAt = 0;
          changes.items[i] = u; changed = true;
        }
      }
      if (changed) {
        if (!(await this.tryWriteData(changes))) { return []; }
        this.data.thumbnailCleanup = changes.thumbnailCleanup;
        for (const e of this.data.items) {
          if (managed.has(e.thumbPath)) { e.thumbPath = ''; e.thumbnailState = ThumbnailState.EVICTED; e.thumbnailRetryAt = 0; }
        }
        this.notify();
      }
      const removed: string[] = [];
      for (const p of managed) {
        if (!mayRemove(p)) { continue; }
        try { if ((await fs.lstat(p)).isFile()) { await fs.unlink(p); removed.push(p); } }
        catch (err) { if (isMissingFileError(err as Object)) { removed.push(p); } }
      }
      this.forgetThumbnailCleanup(new Set<string>(removed));
      return removed;
    });
  }

  private commitMediaEdit(entryId: string, edit: (entry: MediaEntry) => void,
    accepts?: (entry: MediaEntry) => boolean): Promise<MediaEditCommit> {
    return this.enqueueWrite<MediaEditCommit>(async (): Promise<MediaEditCommit> => {
      const res: MediaEditCommit = new MediaEditCommit();
      res.error = this.writeBlocker();
      if (res.error.length > 0) { return res; }
      const current: MediaEntry | undefined = this.byId.get(entryId);
      const index: number = current !== undefined ? this.data.items.indexOf(current) : -1;
      if (current === undefined || index < 0 || (accepts !== undefined && !accepts(current))) { res.error = 'missing'; return res; }
      const previous: MediaEntry = cloneEntry(current);
      const changes: LibraryData = this.stageLibrary();
      const updated: MediaEntry = cloneEntry(previous);
      edit(updated);
      if (updated.thumbPath !== previous.thumbPath) { this.retireLegacyThumbnail(changes, previous); }
      changes.items[index] = updated;
      if (!(await this.tryWriteData(changes))) { res.error = 'save'; return res; }
      this.data.thumbnailCleanup = changes.thumbnailCleanup;
      const latest: MediaEntry | undefined = this.byId.get(entryId);
      if (latest === undefined || (accepts !== undefined && !accepts(latest))) { res.error = 'missing'; this.queueSave(); return res; }
      edit(latest); res.previous = previous; this.notify();
      return res;
    });
  }

  async applyNfoMetadata(entryId: string, m: MovieMetadata): Promise<string> {
    const c: MediaEditCommit = await this.commitMediaEdit(entryId, (e: MediaEntry): void => {
      if (m.title.length > 0) { e.title = m.title; }
      if (m.year > 0) { e.year = m.year; }
      if (m.plot.length > 0) { e.plot = m.plot; }
      if (m.genre.length > 0) { e.genre = m.genre; }
      if (m.rating > 0) { e.rating = m.rating; }
      if (m.uniqueId.length > 0) { e.uniqueId = m.uniqueId; }
      e.scrapeSource = 'nfo';
    });
    return c.error;
  }

  async updatePosterPathAndWait(entryId: string, posterPath: string): Promise<string | undefined> {
    const c: MediaEditCommit = await this.commitMediaEdit(entryId, (e: MediaEntry): void => { e.posterPath = posterPath; });
    if (c.error === 'missing') { return undefined; }
    if (c.error.length > 0) { throw new Error('poster path save failed'); }
    return c.previous?.posterPath ?? '';
  }

  markOpened(id: string): void {
    if (this.deferDuringRestore((): void => this.markOpened(id)) || !this.ready) { return; }
    const e: MediaEntry | undefined = this.byId.get(id);
    if (e === undefined) { return; }
    e.lastPlayed = Date.now(); this.queueSave(); this.notify();
  }

  updateProgress(id: string, positionMs: number, durationMs: number, completed: boolean, forceFlush: boolean = false): void {
    if (this.deferDuringRestore((): void => this.updateProgress(id, positionMs, durationMs, completed, forceFlush)) || !this.ready) { return; }
    const e: MediaEntry | undefined = this.byId.get(id);
    if (e === undefined) { return; }
    if (Number.isFinite(durationMs) && durationMs > 0) { e.durationMs = Math.round(durationMs); }
    if (completed) {
      e.completed = true; e.positionMs = 0;
    } else if (Number.isFinite(positionMs)) {
      const safePos: number = Math.max(0, Math.round(positionMs));
      e.positionMs = e.durationMs > 0 ? Math.min(safePos, e.durationMs) : safePos;
      if (e.durationMs > 0 && e.positionMs < e.durationMs * 0.95) { e.completed = false; }
    }
    e.lastPlayed = Date.now();
    this.queueSave(forceFlush);
    if (forceFlush || completed) { this.notify(); }
  }

  markMissing(id: string, missing: boolean): void {
    if (this.deferDuringRestore((): void => this.markMissing(id, missing)) || !this.ready) { return; }
    const e: MediaEntry | undefined = this.byId.get(id);
    if (e === undefined || e.missing === missing) { return; }
    this.sandboxValidationChanges?.add(e); e.missing = missing; this.queueSave(); this.notify();
  }

  clearHistory(): void {
    if (this.deferDuringRestore((): void => this.clearHistory()) || !this.ready) { return; }
    let changed: boolean = false;
    for (const e of this.data.items) {
      if (e.lastPlayed !== 0 || e.positionMs !== 0 || e.completed) {
        e.lastPlayed = 0; e.positionMs = 0; e.completed = false; changed = true;
      }
    }
    if (changed) { this.queueSave(true); this.notify(); }
  }

  deleteEntries(ids: string[]): Promise<MediaDeleteResult> {
    const requested: Set<string> = new Set<string>(ids);
    return this.enqueueWrite<MediaDeleteResult>(async (): Promise<MediaDeleteResult> => {
      const res: MediaDeleteResult = new MediaDeleteResult();
      res.error = this.writeBlocker();
      if (res.error.length > 0) { return res; }
      const selected: Set<string> = new Set<string>();
      for (const e of this.data.items) { if (requested.has(e.id) && !isDirectMediaId(e.id)) { selected.add(e.id); } }
      if (selected.size === 0) { return res; }
      const changes: LibraryData = this.stageLibrary();
      const removed: MediaEntry[] = [];
      changes.items = changes.items.filter((e: MediaEntry): boolean => {
        if (selected.has(e.id)) { removed.push(e); this.retireLegacyThumbnail(changes, e); return false; }
        return true;
      });
      if (removed.length === 0) { return res; }
      changes.playlists = this.prunePlaylists(changes.playlists, selected);
      if (!(await this.tryWriteData(changes))) { res.error = 'save'; return res; }
      this.data.items = changes.items; this.data.playlists = changes.playlists;
      this.data.thumbnailCleanup = changes.thumbnailCleanup; this.rebuildIndex();
      for (const e of removed) {
        if (pathInside(e.sandboxPath, this.mediaDir)) { this.pendingFileCleanup.add(e.sandboxPath); }
        if (this.isGeneratedThumbnail(e.thumbPath, e.id)) { this.pendingFileCleanup.add(e.thumbPath); }
        if (pathInside(e.posterPath, this.coverDir)) { this.pendingFileCleanup.add(e.posterPath); }
      }
      await this.cleanPendingFiles(); this.notify();
      res.cleanupPending = this.pendingFileCleanup.size > 0;
      return res;
    });
  }

  private async cleanPendingFiles(): Promise<void> {
    for (const p of Array.from(this.pendingFileCleanup)) {
      try { await fs.unlink(p); this.pendingFileCleanup.delete(p); }
      catch (err) { if (isMissingFileError(err as Object)) { this.pendingFileCleanup.delete(p); } }
    }
  }

  setItemCompletionBehavior(expected: MediaEntry, behavior: CompletionBehavior | undefined, active: () => boolean): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || !active()) { return false; }
      const e: MediaEntry | undefined = this.byId.get(expected.id);
      if (e === undefined || e.missing || e.sandboxPath !== expected.sandboxPath || e.fingerprint !== expected.fingerprint ||
        (behavior !== undefined && normalizeCompletionOverride(behavior) === undefined)) { return false; }
      if (e.completionBehavior === behavior) { return true; }
      const idx: number = this.data.items.indexOf(e);
      if (idx < 0) { return false; }
      const changes: LibraryData = this.stageLibrary();
      const repl: MediaEntry = cloneEntry(e); repl.completionBehavior = behavior; changes.items[idx] = repl;
      if (!(await this.tryWriteData(changes)) || this.byId.get(expected.id) !== e) { return false; }
      e.completionBehavior = behavior; this.notify();
      return true;
    });
  }
}
