import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { isPlaylistUrlAlias, parsePlaylistUrl, PlaylistLinkDraft, PlaylistUrl, playlistUrlFitsStorage } from
  '../core/player/PlaylistUrl';
import { isDirectMediaId } from '../features/folders/DirectMedia';
import { CredentialStore } from '../features/network/CredentialStore';
import {
  ImportedPlaylistSnapshot, PlaylistBackupRestoreResult, PlaylistLinkedImportResult, PlaylistLockRepository, PlaylistLockResult,
  PlaylistMediaRemovalResult, PublicPlaylistCommit
} from '../features/privacy/PlaylistLockRepository';
import { CompletionBehavior, normalizeCompletionOverride } from './SettingsRepository';

const DOMAIN: number = 0x0000;
const TAG: string = 'LibraryRepository';
// v2 adds posterPath (L-16); v3 adds local NFO fields (L-17); v4 adds
// collections (L-10); v5 adds HTTPS playlist links. Normalizers fill in
// defaults, so no item, playlist or collection is lost, and the next write
// persists the current version.
const LIBRARY_VERSION: number = 5;
const LIBRARY_FILE: string = 'library.json';
const PLAYLIST_ADOPTION_FILE: string = 'playlist-rdb.adopted';
const PLAYLIST_ADOPTION_CONTENT: string = 'playlist_lock.db\n';
export const BACKUP_RESTORE_JOURNAL_FILE: string = 'backup-restore.json';
const MAX_COLLECTIONS: number = 1000;
const MAX_COLLECTION_NAME: number = 50;
const MAX_COLLECTION_ITEMS: number = 10000;
const PLAYLIST_STAT_BATCH: number = 32;
const AUTHORITY_ATTEMPTS: number = 4;
const AUTHORITY_RETRY_MS: number = 300;

export enum MediaType {
  VIDEO = 'video',
  AUDIO = 'audio',
  SUBTITLE = 'subtitle',
  OTHER = 'other'
}

export enum ThumbnailState {
  PENDING,
  READY,
  UNAVAILABLE,
  RETRY,
  FAILED,
  EVICTED
}

/**
 * Persisted media library entry. Local copies play from sandboxPath and keep
 * sourceUri as provenance. An HTTPS item identifies its Asset Store entry
 * by playbackAlias.
 */
export class MediaEntry {
  id: string = '';
  title: string = '';
  fileName: string = '';
  sandboxPath: string = '';
  sourceUri: string = '';
  playbackAlias: string = '';
  /**
   * Stable provenance fingerprint (SHA-256 over file name + size + mtime +
   * source URI when available). It is diagnostic/dedup evidence, not a play
   * key; sandboxPath remains the source of truth for playback.
   */
  fingerprint: string = '';
  mediaType: string = MediaType.VIDEO;
  size: number = 0;
  mtime: number = 0;
  durationMs: number = 0;
  width: number = 0;
  height: number = 0;
  dateAdded: number = 0;
  lastPlayed: number = 0;
  positionMs: number = 0;
  completed: boolean = false;
  completionBehavior: CompletionBehavior | undefined = undefined;
  favorite: boolean = false;
  missing: boolean = false;
  sourcePersisted: boolean = false;
  metadataState: number = 0;
  thumbPath: string = '';
  thumbnailState: ThumbnailState = ThumbnailState.PENDING;
  thumbnailRetryAt: number = 0;
  /**
   * User/scraper supplied 2:3 cover (L-16 poster wall, filled by L-17).
   * Empty means "use thumbPath, then the gradient placeholder". Paths are
   * sandbox paths like thumbPath; the file is never moved or encrypted.
   */
  posterPath: string = '';
  /** Movie metadata supplied by an explicit library action. */
  year: number = 0;
  plot: string = '';
  genre: string = '';
  rating: number = 0;
  /** Metadata source, such as 'nfo' or 'tmdb'. */
  scrapeSource: string = '';
  /** Optional external identifier for the applied metadata. */
  uniqueId: string = '';
}

export class MovieMetadata {
  title: string = '';
  year: number = 0;
  plot: string = '';
  genre: string = '';
  rating: number = 0;
  uniqueId: string = '';
  posterPath: string = '';
}

export class MetadataUpdate {
  durationMs: number | undefined = undefined;
  width: number | undefined = undefined;
  height: number | undefined = undefined;
  missing: boolean | undefined = undefined;
  metadataState: number | undefined = undefined;
  thumbPath: string | undefined = undefined;
  thumbnailState: ThumbnailState | undefined = undefined;
  thumbnailRetryAt: number = 0;
}

export class MovieMetadataSave {
  ok: boolean = false;
  posterUsed: boolean = false;
  replacedPoster: string = '';
}

export class ImportedEntryCommit {
  entry: MediaEntry | undefined = undefined;
  duplicate: boolean = false;
  error: string = '';
}

export class MediaDeleteResult {
  error: string = '';
  cleanupPending: boolean = false;
}

export class PlaylistImportCommit {
  added: number = 0;
  copyFailures: number = 0;
  credentialFailures: number = 0;
  unavailableIds: string[] = [];
  error: string = '';
}

class MediaEditCommit {
  error: string = '';
  previous: MediaEntry | undefined = undefined;
}

export function allowsTmdbMatch(entry: MediaEntry): boolean {
  return entry.playbackAlias.length === 0 && entry.mediaType === MediaType.VIDEO &&
    (entry.scrapeSource.length === 0 || entry.scrapeSource === 'tmdb');
}

export function canUseInPlaylistFile(entry: MediaEntry): boolean {
  return !entry.missing && entry.sandboxPath.length > 0;
}

export class Playlist {
  id: string = '';
  name: string = '';
  createdAt: number = 0;
  updatedAt: number = 0;
  itemIds: string[] = [];
  completionBehavior: CompletionBehavior | undefined = undefined;
}

export class PlaylistCreateResult {
  readonly playlist: Playlist;
  readonly added: number;

  constructor(playlist: Playlist, added: number) {
    this.playlist = playlist;
    this.added = added;
  }
}

class PlaylistWriteRetry {
  readonly operationId: string;
  readonly members: string[];

  constructor(members: string[]) {
    this.operationId = util.generateRandomUUID(false);
    this.members = members;
  }
}

/**
 * L-10 collection: a named, ordered subset of library entries. One entry may
 * belong to many collections. Names are unique (case-sensitive, like
 * playlists); deleting a collection never deletes media entries.
 */
export class Collection {
  id: string = '';
  name: string = '';
  createdAt: number = 0;
  updatedAt: number = 0;
  itemIds: string[] = [];
}

/**
 * Collection mutation result. error is '' on success, or one of
 * 'empty' | 'duplicate' | 'limit' | 'missing' | 'save'. Mutations wait for
 * the library document to reach disk; a failed write rolls the in-memory
 * change back so the UI never claims an unpersisted edit succeeded.
 */
export class CollectionOpResult {
  ok: boolean = false;
  error: string = '';
  added: number = 0;
  collection: Collection | undefined = undefined;
}

interface SandboxFileObservation {
  entry: MediaEntry;
  id: string;
  path: string;
  wasMissing: boolean;
  missing: boolean;
}

class LibraryData {
  version: number = LIBRARY_VERSION;
  lastRestoreId: string = '';
  items: MediaEntry[] = [];
  playlists: Playlist[] = [];
  collections: Collection[] = [];
  thumbnailCleanup: ThumbnailCleanup[] = [];
}

enum LegacyLibraryOrigin {
  PRIMARY = 'primary',
  BACKUP = 'backup',
  PRISTINE = 'pristine'
}

class LegacyLibrarySelection {
  readonly origin: LegacyLibraryOrigin;
  readonly sourceVersion: number;
  readonly digest: string | undefined;
  readonly previousPrimaryDigest: string | undefined;

  constructor(origin: LegacyLibraryOrigin, sourceVersion: number, digest?: string, previousPrimaryDigest?: string) {
    this.origin = origin;
    this.sourceVersion = sourceVersion;
    this.digest = digest;
    this.previousPrimaryDigest = previousPrimaryDigest;
  }
}

export class ThumbnailCleanup {
  readonly path: string;
  readonly entryId: string;

  constructor(path: string, entryId: string) {
    this.path = path;
    this.entryId = entryId;
  }
}

export type LibraryListener = () => void;

function cloneEntry(source: MediaEntry): MediaEntry {
  const entry: MediaEntry = new MediaEntry();
  entry.id = source.id;
  entry.title = source.title;
  entry.fileName = source.fileName;
  entry.sandboxPath = source.sandboxPath;
  entry.sourceUri = source.sourceUri;
  entry.playbackAlias = source.playbackAlias;
  entry.fingerprint = source.fingerprint;
  entry.mediaType = source.mediaType;
  entry.size = source.size;
  entry.mtime = source.mtime;
  entry.durationMs = source.durationMs;
  entry.width = source.width;
  entry.height = source.height;
  entry.dateAdded = source.dateAdded;
  entry.lastPlayed = source.lastPlayed;
  entry.positionMs = source.positionMs;
  entry.completed = source.completed;
  entry.completionBehavior = source.completionBehavior;
  entry.favorite = source.favorite;
  entry.missing = source.missing;
  entry.sourcePersisted = source.sourcePersisted;
  entry.metadataState = source.metadataState;
  entry.thumbPath = source.thumbPath;
  entry.thumbnailState = source.thumbnailState;
  entry.thumbnailRetryAt = source.thumbnailRetryAt;
  entry.posterPath = source.posterPath;
  entry.year = source.year;
  entry.plot = source.plot;
  entry.genre = source.genre;
  entry.rating = source.rating;
  entry.scrapeSource = source.scrapeSource;
  entry.uniqueId = source.uniqueId;
  return entry;
}

function clonePlaylist(source: Playlist): Playlist {
  const playlist: Playlist = new Playlist();
  playlist.id = source.id;
  playlist.name = source.name;
  playlist.createdAt = source.createdAt;
  playlist.updatedAt = source.updatedAt;
  playlist.itemIds = source.itemIds.slice();
  playlist.completionBehavior = source.completionBehavior;
  return playlist;
}

function cloneCollection(source: Collection): Collection {
  const collection: Collection = new Collection();
  collection.id = source.id;
  collection.name = source.name;
  collection.createdAt = source.createdAt;
  collection.updatedAt = source.updatedAt;
  collection.itemIds = source.itemIds.slice();
  return collection;
}

/**
 * JSON.parse can produce null/typed-mismatched values from a corrupted file.
 * Normalize with runtime type checks so one bad field cannot crash the UI or
 * reset the whole library.
 */
function stringOr(value: string, fallback: string): string {
  return typeof value === 'string' ? value : fallback;
}

/** Deletion must never escape the app-owned media/thumb/covers directories. */
function pathInside(path: string, dir: string): boolean {
  if (dir.length === 0 || path.length <= dir.length + 1 || path.indexOf(dir + '/') !== 0) {
    return false;
  }
  // Reject path traversal even when the string starts with the expected dir.
  return path.indexOf('/../') < 0 && path.indexOf('../') !== 0 && path.indexOf('/..') !== path.length - 3;
}

function numberOr(value: number, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function normalizeEntry(raw: MediaEntry): MediaEntry {
  const entry: MediaEntry = new MediaEntry();
  entry.id = stringOr(raw.id, '');
  entry.title = stringOr(raw.title, '');
  entry.fileName = stringOr(raw.fileName, '');
  entry.sandboxPath = stringOr(raw.sandboxPath, '');
  entry.sourceUri = stringOr(raw.sourceUri, '');
  const playbackAlias: string = stringOr(raw.playbackAlias, '');
  if (entry.sandboxPath.length === 0 && playbackAlias.length > 0 &&
    isPlaylistUrlAlias(playbackAlias)) {
    entry.playbackAlias = playbackAlias;
  }
  entry.fingerprint = stringOr(raw.fingerprint, '');
  entry.mediaType = stringOr(raw.mediaType, MediaType.OTHER);
  entry.size = numberOr(raw.size, 0);
  entry.mtime = numberOr(raw.mtime, 0);
  entry.durationMs = numberOr(raw.durationMs, 0);
  entry.width = numberOr(raw.width, 0);
  entry.height = numberOr(raw.height, 0);
  entry.dateAdded = numberOr(raw.dateAdded, 0);
  entry.lastPlayed = numberOr(raw.lastPlayed, 0);
  entry.positionMs = numberOr(raw.positionMs, 0);
  entry.completed = raw.completed === true;
  entry.completionBehavior = normalizeCompletionOverride(raw.completionBehavior);
  entry.favorite = raw.favorite === true;
  entry.missing = raw.missing === true ||
    (entry.sandboxPath.length === 0 && playbackAlias.length > 0 && entry.playbackAlias.length === 0);
  entry.sourcePersisted = raw.sourcePersisted === true;
  entry.metadataState = numberOr(raw.metadataState, 0);
  entry.thumbPath = stringOr(raw.thumbPath, '');
  const thumbnailState: number = numberOr(raw.thumbnailState, entry.thumbPath.length > 0 ?
    ThumbnailState.READY : ThumbnailState.PENDING);
  if (Number.isInteger(thumbnailState) && thumbnailState >= ThumbnailState.PENDING &&
    thumbnailState <= ThumbnailState.EVICTED) {
    entry.thumbnailState = thumbnailState as ThumbnailState;
  }
  entry.thumbnailRetryAt = Math.max(0, numberOr(raw.thumbnailRetryAt, 0));
  entry.posterPath = stringOr(raw.posterPath, '');
  const year: number = numberOr(raw.year, 0);
  entry.year = year >= 1800 && year <= 2100 ? Math.floor(year) : 0;
  entry.plot = stringOr(raw.plot, '');
  entry.genre = stringOr(raw.genre, '');
  const rating: number = numberOr(raw.rating, 0);
  entry.rating = rating > 0 && rating <= 10 ? rating : 0;
  entry.scrapeSource = stringOr(raw.scrapeSource, '');
  entry.uniqueId = stringOr(raw.uniqueId, '');
  return entry;
}

function normalizePlaylist(raw: Playlist): Playlist {
  const playlist: Playlist = new Playlist();
  playlist.id = stringOr(raw.id, '');
  playlist.name = stringOr(raw.name, '');
  playlist.createdAt = numberOr(raw.createdAt, 0);
  playlist.updatedAt = numberOr(raw.updatedAt, 0);
  playlist.completionBehavior = normalizeCompletionOverride(raw.completionBehavior);
  const ids: string[] = [];
  const source: string[] = Array.isArray(raw.itemIds) ? raw.itemIds : [];
  for (let i = 0; i < source.length; i++) {
    if (typeof source[i] === 'string') {
      ids.push(source[i]);
    }
  }
  playlist.itemIds = ids;
  return playlist;
}

function normalizeCollection(raw: Collection): Collection {
  const collection: Collection = new Collection();
  collection.id = stringOr(raw.id, '');
  const name: string = stringOr(raw.name, '').trim();
  collection.name = name.substring(0, MAX_COLLECTION_NAME);
  collection.createdAt = numberOr(raw.createdAt, 0);
  collection.updatedAt = numberOr(raw.updatedAt, 0);
  const ids: string[] = [];
  const seen: Set<string> = new Set<string>();
  const source: string[] = Array.isArray(raw.itemIds) ? raw.itemIds : [];
  for (let i = 0; i < source.length && ids.length < MAX_COLLECTION_ITEMS; i++) {
    if (typeof source[i] === 'string' && source[i].length > 0 && !seen.has(source[i])) {
      seen.add(source[i]);
      ids.push(source[i]);
    }
  }
  collection.itemIds = ids;
  return collection;
}

/**
 * JSON-file backed media library. A single persisted document keeps favorites,
 * resume positions and playlists consistent with the item list. Writes are
 * serialized and use a temp-file rename, so a killed process never leaves a
 * half-written library. Settings live in preferences and are owned by
 * SettingsRepository.
 */
export class LibraryRepository {
  private static instanceValue: LibraryRepository | undefined = undefined;

  static instance(): LibraryRepository {
    if (LibraryRepository.instanceValue === undefined) {
      LibraryRepository.instanceValue = new LibraryRepository();
    }
    return LibraryRepository.instanceValue;
  }

  private data: LibraryData = new LibraryData();
  private context: common.UIAbilityContext | undefined = undefined;
  private filesDir: string = '';
  private libraryPath: string = '';
  private mediaDir: string = '';
  private thumbDir: string = '';
  private coverDir: string = '';
  private ready: boolean = false;
  private initPromise: Promise<void> | undefined = undefined;
  private listeners: LibraryListener[] = [];
  private writeTail: Promise<void> = Promise.resolve();
  private saveFailureCount: number = 0;
  private playlistCleanupNeeded: boolean = false;
  private pendingFileCleanup: Set<string> = new Set<string>();
  /**
   * True when a recovered `.bak` could not be promoted to the main file.
   * Until a verified commit succeeds, save must not rotate or delete `.bak`,
   * because it may be the only valid document.
   */
  private protectBackup: boolean = false;
  private libraryReadUnconfirmed: boolean = false;
  private preparePlaylistMigration: boolean = false;
  private usePlaylistRemovalJournal: boolean = false;
  private playlistRemovalReady: boolean = false;
  private confirmedLibraryDigest: string | undefined = undefined;
  private importedPlaylistSnapshot: ImportedPlaylistSnapshot | undefined = undefined;
  private playlistWriteRetries: Map<string, PlaylistWriteRetry> = new Map<string, PlaylistWriteRetry>();
  /** Backup restore holds an exclusive section over snapshots and rollback. */
  private exclusive: boolean = false;
  private exclusivePending: number = 0;
  private exclusiveTail: Promise<void> = Promise.resolve();
  private restoreGeneration: number = 0;
  private sandboxValidationChanges: Set<MediaEntry> | undefined = undefined;

  /** Explicit options are used by isolated migration and activation runs. */
  async init(context: common.UIAbilityContext, preparePlaylistMigration?: boolean,
    usePlaylistRemovalJournal?: boolean): Promise<void> {
    if (this.initPromise !== undefined) {
      return this.initPromise;
    }
    this.usePlaylistRemovalJournal = usePlaylistRemovalJournal === true;
    this.preparePlaylistMigration = preparePlaylistMigration === true || this.usePlaylistRemovalJournal;
    const started: Promise<void> = this.doInit(context, preparePlaylistMigration === undefined &&
      usePlaylistRemovalJournal === undefined).catch((err: Error): void => {
      this.initPromise = undefined;
      throw err;
    });
    this.initPromise = started;
    return started;
  }

  isReady(): boolean {
    return this.ready && !this.libraryReadUnconfirmed &&
      (!this.usePlaylistRemovalJournal || this.playlistRemovalReady);
  }

  private async doInit(context: common.UIAbilityContext, followAdoptionMarker: boolean): Promise<void> {
    this.context = context;
    this.filesDir = context.filesDir;
    this.libraryPath = this.filesDir + '/' + LIBRARY_FILE;
    this.mediaDir = this.filesDir + '/media';
    this.thumbDir = this.filesDir + '/thumbnails';
    this.coverDir = this.filesDir + '/covers';
    if (followAdoptionMarker) {
      for (let attempt: number = 1; ; attempt++) {
        try {
          const adopted: boolean = await this.hasPlaylistAdoptionMarker(this.filesDir + '/' + PLAYLIST_ADOPTION_FILE);
          if (!adopted) {
            await this.confirmNoAdoptedPlaylistStore(context);
          }
          this.usePlaylistRemovalJournal = adopted;
          this.preparePlaylistMigration = adopted;
          break;
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'saved playlist authority could not be confirmed attempt=%{public}d code=%{public}d',
            attempt, (err as BusinessError).code ?? 0);
          if (attempt < AUTHORITY_ATTEMPTS) {
            await new Promise<void>((resolve): void => {
              setTimeout((): void => resolve(), AUTHORITY_RETRY_MS);
            });
            continue;
          }
          // Refuse legacy reads and writes while the playlist authority is ambiguous.
          this.usePlaylistRemovalJournal = true;
          this.libraryReadUnconfirmed = true;
          // The next init, such as the retry button, checks again instead of keeping this failure.
          this.initPromise = undefined;
          this.notify();
          return;
        }
      }
    }
    await this.ensureDir(this.mediaDir);
    await this.ensureDir(this.thumbDir);
    await this.ensureDir(this.coverDir);
    await this.cleanupPartFiles(this.mediaDir, 0);
    await this.cleanupPartFiles(this.coverDir, 0);
    const selected: LegacyLibrarySelection | undefined = await this.loadFromDisk();
    if (this.preparePlaylistMigration) {
      await this.enqueueWrite(() => this.prepareImportedPlaylists(context, selected));
    }
    this.ready = true;
    this.notify();
    this.enqueueWrite(async (): Promise<void> => {
      if (this.isReady()) {
        await this.cleanPlaylistAssets(this.data);
      }
    }).catch((): void => {});
  }

  private async confirmNoAdoptedPlaylistStore(context: common.UIAbilityContext): Promise<void> {
    const databasePath: string = PlaylistLockRepository.databasePath(context);
    for (const suffix of ['', '-wal', '-shm', '-journal']) {
      try {
        await fs.stat(databasePath + suffix);
      } catch (err) {
        if ((err as BusinessError).code === 13900002) {
          continue;
        }
        throw err as Error;
      }
      throw new Error('saved playlist store exists without a confirmed adoption marker');
    }
  }

  private async ensureDir(path: string): Promise<void> {
    try {
      const exists: boolean = await fs.access(path);
      if (!exists) {
        await fs.mkdir(path, true);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'ensureDir failed path=%{public}s code=%{public}d', path, e.code);
    }
  }

  /**
   * Import writes `<final>.part` and only renames after fsync. A process kill
   * can leave a partial file behind; remove those on the next start so they
   * never inflate storage or appear as missing library entries.
   */
  private async cleanupPartFiles(directory: string, depth: number): Promise<void> {
    if (depth > 3) {
      return;
    }
    let names: string[] = [];
    try {
      names = await fs.listFile(directory);
    } catch (err) {
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const child: string = directory + '/' + name;
      if (name.endsWith('.part')) {
        try {
          await fs.unlink(child);
          hilog.info(DOMAIN, TAG, 'stale part removed name=%{public}s', name);
        } catch (unlinkErr) {
          hilog.warn(DOMAIN, TAG, 'stale part cleanup failed name=%{public}s', name);
        }
        continue;
      }
      try {
        const info: fs.Stat = await fs.stat(child);
        if (info.isDirectory()) {
          await this.cleanupPartFiles(child, depth + 1);
        }
      } catch (statErr) {
        // Missing/inaccessible child: leave it for the next startup.
      }
    }
  }

  /**
   * Re-check sandbox copies after a cold start. Missing copies are flagged so
   * the UI can show the "missing" state instead of silently failing playback.
   * Returns the number of entries whose missing flag changed.
   */
  async validateSandboxFiles(): Promise<number> {
    if (this.exclusive || !this.isReady()) {
      return 0;
    }
    const generation: number = this.restoreGeneration;
    const touched: Set<MediaEntry> = new Set<MediaEntry>();
    this.sandboxValidationChanges = touched;
    try {
      const observations: SandboxFileObservation[] = [];
      for (const entry of this.data.items.slice()) {
        // Originals in granted folders are checked by the folder scan.
        if (entry.playbackAlias.length > 0 || isDirectMediaId(entry.id) || touched.has(entry)) {
          continue;
        }
        const id: string = entry.id;
        const path: string = entry.sandboxPath;
        const wasMissing: boolean = entry.missing;
        let missing: boolean = true;
        if (path.length > 0) {
          try {
            missing = !(await fs.access(path));
          } catch (err) {
            missing = true;
          }
        }
        if (this.exclusive || this.restoreGeneration !== generation || this.sandboxValidationChanges !== touched) {
          return 0;
        }
        if (missing !== wasMissing && !touched.has(entry)) {
          observations.push({ entry: entry, id: id, path: path, wasMissing: wasMissing, missing: missing });
        }
      }
      if (observations.length === 0) {
        return 0;
      }

      // Resolve against current records without yielding between lookup and commit.
      const byId: Map<string, MediaEntry> = new Map<string, MediaEntry>();
      for (const entry of this.data.items) {
        if (!byId.has(entry.id)) {
          byId.set(entry.id, entry);
        }
      }
      let changed: number = 0;
      for (const observation of observations) {
        const entry: MediaEntry | undefined = byId.get(observation.id);
        if (entry !== observation.entry || touched.has(entry) || entry.sandboxPath !== observation.path ||
          entry.playbackAlias.length > 0 || entry.missing !== observation.wasMissing) {
          continue;
        }
        entry.missing = observation.missing;
        changed++;
      }
      if (changed > 0) {
        this.queueSave();
        this.notify();
        hilog.info(DOMAIN, TAG, 'sandbox validation changed=%{public}d', changed);
      }
      return changed;
    } finally {
      if (this.sandboxValidationChanges === touched) {
        this.sandboxValidationChanges = undefined;
      }
    }
  }

  /**
   * Normalize a parsed document to the current schema. Earlier files simply
   * get defaults for new fields. Skip null items/playlists instead of failing
   * the whole document.
   */
  private parseLibrary(text: string): LibraryData {
    return this.normalizeLibrary(JSON.parse(text) as LibraryData);
  }

  private normalizeLibrary(parsed: LibraryData): LibraryData {
    // Reject JSON that parses but is not a library document (null, array,
    // {}, {items:null}). Treating it as an empty library would skip the
    // valid .tmp/.bak fallback and then overwrite that backup.
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' ||
      Array.isArray(parsed) || !Array.isArray(parsed.items)) {
      throw new Error('invalid library document');
    }
    const data: LibraryData = new LibraryData();
    data.version = LIBRARY_VERSION;
    data.lastRestoreId = stringOr(parsed.lastRestoreId, '');
    const pending: Set<string> = new Set<string>();
    if (Array.isArray(parsed.thumbnailCleanup)) {
      for (const file of parsed.thumbnailCleanup.slice(0, 100000)) {
        if (file === null || file === undefined) {
          continue;
        }
        const path: string = stringOr(file.path, '');
        const owner: string = stringOr(file.entryId, '');
        if (!pending.has(path) && this.isLegacyThumbnail(path, owner)) {
          pending.add(path);
          data.thumbnailCleanup.push(new ThumbnailCleanup(path, owner));
        }
      }
    }
    if (Array.isArray(parsed.items)) {
      for (let i = 0; i < parsed.items.length; i++) {
        if (parsed.items[i] === null || parsed.items[i] === undefined) {
          continue;
        }
        data.items.push(normalizeEntry(parsed.items[i]));
      }
    }
    if (Array.isArray(parsed.playlists)) {
      for (let i = 0; i < parsed.playlists.length; i++) {
        if (parsed.playlists[i] === null || parsed.playlists[i] === undefined) {
          continue;
        }
        data.playlists.push(normalizePlaylist(parsed.playlists[i]));
      }
    }
    if (Array.isArray(parsed.collections)) {
      const seenCollections: Set<string> = new Set<string>();
      for (let i = 0; i < parsed.collections.length && data.collections.length < MAX_COLLECTIONS; i++) {
        if (parsed.collections[i] === null || parsed.collections[i] === undefined) {
          continue;
        }
        const collection: Collection = normalizeCollection(parsed.collections[i]);
        if (collection.id.length === 0 || collection.name.length === 0) {
          continue;
        }
        if (seenCollections.has(collection.id)) {
          continue;
        }
        seenCollections.add(collection.id);
        data.collections.push(collection);
      }
    }
    return data;
  }

  /**
   * Promote a recovered document to the main path before normal writes are
   * allowed. Otherwise the next write would open the same .tmp with TRUNC and
   * destroy the only valid copy if that write fails.
   */
  private async promoteRecovered(source: string): Promise<void> {
    try {
      await fs.copyFile(source, this.libraryPath);
      this.protectBackup = false;
      hilog.info(DOMAIN, TAG, 'recovered library promoted to main');
      return;
    } catch (copyErr) {
      try {
        await fs.rename(source, this.libraryPath);
        this.protectBackup = false;
        hilog.info(DOMAIN, TAG, 'recovered library renamed to main');
        return;
      } catch (renameErr) {
        // Keep .bak untouched until a verified commit. writeData will skip
        // backup rotation and only try to replace the main file.
        this.protectBackup = true;
        hilog.warn(DOMAIN, TAG, 'recovered library promotion failed');
      }
    }
  }

  /** Prefer the main document and fall back to the last committed backup. */
  private async loadFromDisk(): Promise<LegacyLibrarySelection | undefined> {
    // `.tmp` is never a startup candidate: it may be a failed, already
    // reported-and-rolled-back write. Only the main document and the last
    // committed backup are authoritative.
    const candidates: string[] = [this.libraryPath, this.libraryPath + '.bak'];
    this.libraryReadUnconfirmed = false;
    let foundDocument: boolean = false;
    let previousPrimaryDigest: string | undefined;
    for (let i = 0; i < candidates.length; i++) {
      let text: string;
      let digest: string | undefined;
      try {
        if (this.usePlaylistRemovalJournal) {
          const bytes: Uint8Array = await this.readLibraryBytes(candidates[i]);
          text = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes);
          digest = this.libraryDigest(bytes);
          if (i === 0) {
            previousPrimaryDigest = digest;
          }
        } else {
          text = await fs.readText(candidates[i]);
        }
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        if (e.code !== 13900002) {
          this.libraryReadUnconfirmed = true;
          hilog.warn(DOMAIN, TAG, 'library read failed code=%{public}d source=%{public}d', e.code ?? 0, i);
          return undefined;
        }
        continue;
      }
      foundDocument = true;
      try {
        if (text.length === 0) {
          continue;
        }
        const parsed: LibraryData = JSON.parse(text) as LibraryData;
        this.data = this.normalizeLibrary(parsed);
        const version: number = Number.isInteger(parsed.version) && parsed.version > 0 ? parsed.version : LIBRARY_VERSION;
        if (i === 0) {
          this.protectBackup = false;
        } else if (!this.usePlaylistRemovalJournal) {
          await this.promoteRecovered(candidates[i]);
        }
        hilog.info(DOMAIN, TAG, 'library loaded items=%{public}d playlists=%{public}d collections=%{public}d recovered=%{public}d',
          this.data.items.length, this.data.playlists.length, this.data.collections.length,
          i === 0 ? 0 : 1);
        return new LegacyLibrarySelection(i === 0 ? LegacyLibraryOrigin.PRIMARY : LegacyLibraryOrigin.BACKUP,
          version, digest, previousPrimaryDigest);
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'library document invalid source=%{public}d', i);
        if (i === 0 && !this.usePlaylistRemovalJournal) {
          try {
            await fs.rename(this.libraryPath, this.libraryPath + '.corrupt');
          } catch (renameErr) {
            hilog.warn(DOMAIN, TAG, 'corrupt library rename failed');
          }
        }
      }
    }
    this.data = new LibraryData();
    if (!foundDocument && this.preparePlaylistMigration) {
      try {
        await fs.lstat(this.libraryPath + '.corrupt');
      } catch (err) {
        if ((err as BusinessError).code === 13900002) {
          return new LegacyLibrarySelection(LegacyLibraryOrigin.PRISTINE, LIBRARY_VERSION);
        }
      }
    }
    return undefined;
  }

  private async readLibraryBytes(path: string): Promise<Uint8Array> {
    const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
    try {
      const stat: fs.Stat = await fs.stat(file.fd);
      const bytes: Uint8Array = new Uint8Array(stat.size);
      for (let offset: number = 0; offset < bytes.byteLength;) {
        const length: number = Math.min(bytes.byteLength - offset, 64 * 1024);
        const buffer: ArrayBuffer = new ArrayBuffer(length);
        const read: number = await fs.read(file.fd, buffer, { offset: offset, length: length });
        if (read <= 0) {
          throw new Error('library read incomplete');
        }
        bytes.set(new Uint8Array(buffer, 0, read), offset);
        offset += read;
      }
      if ((await fs.stat(file.fd)).size !== stat.size) {
        throw new Error('library size changed during read');
      }
      return bytes;
    } finally {
      await fs.close(file);
    }
  }

  private libraryDigest(bytes: Uint8Array): string {
    const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: bytes });
    let hex: string = '';
    for (const byte of digest.digestSync().data) {
      hex += byte.toString(16).padStart(2, '0');
    }
    return hex;
  }

  /** Keeps the existing JSON playlist callers separate until their write paths are ready. */
  preparedPlaylists(): ImportedPlaylistSnapshot | undefined {
    if (this.usePlaylistRemovalJournal && !this.playlistRemovalReady) {
      return undefined;
    }
    const snapshot: ImportedPlaylistSnapshot | undefined = this.importedPlaylistSnapshot;
    return snapshot === undefined ? undefined : new ImportedPlaylistSnapshot(snapshot.sourceVersion,
      snapshot.playlists.map((playlist: Playlist): Playlist => clonePlaylist(playlist)));
  }

  private async prepareImportedPlaylists(context: common.UIAbilityContext,
    selected: LegacyLibrarySelection | undefined): Promise<void> {
    this.importedPlaylistSnapshot = undefined;
    const marker: string = this.filesDir + '/' + PLAYLIST_ADOPTION_FILE;
    let repository: PlaylistLockRepository | undefined;
    try {
      const adopted: boolean = await this.hasPlaylistAdoptionMarker(marker);
      repository = await PlaylistLockRepository.open(context, adopted || selected === undefined);
      const createPlaylist = (): Playlist => new Playlist();
      let snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = await repository.readImportedPlaylists(createPlaylist);
      if (this.usePlaylistRemovalJournal && snapshot === PlaylistLockResult.PENDING) {
        // A fallback document cannot establish whether a missing or damaged primary committed.
        if (selected === undefined || selected.origin !== LegacyLibraryOrigin.PRIMARY || selected.digest === undefined) {
          return;
        }
        await repository.close();
        repository = undefined;
        repository = await PlaylistLockRepository.open(context);
        const settlement: PlaylistMediaRemovalResult | PlaylistLockResult =
          await repository.settleMediaRemoval(selected.digest);
        if (settlement !== PlaylistMediaRemovalResult.APPLIED && settlement !== PlaylistMediaRemovalResult.DISCARDED &&
          settlement !== PlaylistMediaRemovalResult.NONE) {
          return;
        }
        const linked: PlaylistLinkedImportResult | PlaylistLockResult = await repository.settleLinkedImport(selected.digest);
        if (linked !== PlaylistLinkedImportResult.APPLIED && linked !== PlaylistLinkedImportResult.DISCARDED &&
          linked !== PlaylistLinkedImportResult.NONE) {
          return;
        }
        const restore: PlaylistBackupRestoreResult | PlaylistLockResult = await repository.settleBackupRestore(selected.digest);
        if (!this.backupRestoreSettled(restore)) {
          return;
        }
        snapshot = await repository.readImportedPlaylists(createPlaylist);
      }
      if (snapshot === PlaylistLockResult.NOT_FOUND && !adopted && selected !== undefined) {
        const rows: Playlist[] = selected.origin === LegacyLibraryOrigin.PRISTINE ? [] : this.data.playlists;
        const result: PlaylistLockResult = await repository.importLegacyPlaylists(selected.sourceVersion, rows);
        if (result === PlaylistLockResult.APPLIED || result === PlaylistLockResult.ALREADY_IMPORTED ||
          result === PlaylistLockResult.UNCERTAIN) {
          snapshot = await repository.readImportedPlaylists(createPlaylist);
        }
      }
      if (snapshot instanceof ImportedPlaylistSnapshot) {
        if (!adopted) {
          await this.writePlaylistAdoptionMarker(marker);
        }
        if (this.usePlaylistRemovalJournal) {
          if (selected === undefined || (selected.origin !== LegacyLibraryOrigin.PRIMARY &&
            await this.hasPendingBackupRestore())) {
            return;
          }
          this.confirmedLibraryDigest = await this.scrubAdoptedLibrary(selected, snapshot);
          this.data.playlists = [];
          this.playlistRemovalReady = true;
        }
        this.importedPlaylistSnapshot = snapshot;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'saved playlist migration could not be prepared');
    } finally {
      if (repository !== undefined) {
        try {
          await repository.close();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'saved playlist migration store close failed');
        }
      }
    }
  }

  private async scrubAdoptedLibrary(selected: LegacyLibrarySelection,
    snapshot: ImportedPlaylistSnapshot): Promise<string | undefined> {
    // A prepare-only build may have seeded an earlier version of the legacy lists.
    if (this.data.playlists.length > 0 && (selected.sourceVersion !== snapshot.sourceVersion ||
      JSON.stringify(this.data.playlists) !== JSON.stringify(snapshot.playlists))) {
      throw new Error('legacy playlists differ from the imported rows');
    }
    const backupPath: string = this.libraryPath + '.bak';
    const primary: Uint8Array | undefined = await this.readOptionalLibraryBytes(this.libraryPath);
    const backup: Uint8Array | undefined = await this.readOptionalLibraryBytes(backupPath);
    const primaryDigest: string | undefined = primary === undefined ? undefined : this.libraryDigest(primary);
    const backupDigest: string | undefined = backup === undefined ? undefined : this.libraryDigest(backup);
    if (primaryDigest !== selected.previousPrimaryDigest ||
      (selected.origin === LegacyLibraryOrigin.BACKUP && backupDigest !== selected.digest) ||
      (selected.origin === LegacyLibraryOrigin.PRISTINE && backup !== undefined)) {
      throw new Error('legacy library changed after selection');
    }
    const source: Uint8Array | undefined = selected.origin === LegacyLibraryOrigin.BACKUP ? backup : primary;
    if (source === undefined && selected.origin !== LegacyLibraryOrigin.PRISTINE) {
      throw new Error('selected library disappeared before cleanup');
    }
    let confirmed: string | undefined;
    if (source !== undefined) {
      const clean: Uint8Array = this.withoutLegacyPlaylists(source);
      confirmed = await this.confirmScrubbedLibraryFile(this.libraryPath, clean, primaryDigest);
      if (backup !== undefined) {
        let scrubbedBackup: Uint8Array;
        try {
          scrubbedBackup = this.withoutLegacyPlaylists(backup);
        } catch (err) {
          // The confirmed primary can replace a malformed, unusable backup.
          scrubbedBackup = clean;
        }
        await this.confirmScrubbedLibraryFile(backupPath, scrubbedBackup, backupDigest);
      }
    }
    // Earlier writers may have left unpublished or malformed plaintext copies.
    for (const suffix of ['.tmp', '.bak.tmp', '.playlist-scrub.tmp', '.corrupt']) {
      try {
        await fs.unlink(this.libraryPath + suffix);
      } catch (err) {
        if ((err as BusinessError).code !== 13900002) {
          throw err as Error;
        }
      }
    }
    this.protectBackup = false;
    return confirmed;
  }

  private async readOptionalLibraryBytes(path: string): Promise<Uint8Array | undefined> {
    try {
      return await this.readLibraryBytes(path);
    } catch (err) {
      if ((err as BusinessError).code === 13900002) {
        return undefined;
      }
      throw err as Error;
    }
  }

  private withoutLegacyPlaylists(bytes: Uint8Array): Uint8Array {
    const text: string = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes);
    const parsed: LibraryData = JSON.parse(text) as LibraryData;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed) || !Array.isArray(parsed.items)) {
      throw new Error('invalid library document while removing legacy playlists');
    }
    // Serialize the original document so older fields and unknown non-playlist data survive.
    parsed.playlists = [];
    return new util.TextEncoder().encodeInto(JSON.stringify(parsed));
  }

  private async confirmScrubbedLibraryFile(path: string, bytes: Uint8Array, previousDigest?: string): Promise<string> {
    const confirmed: string = this.libraryDigest(bytes);
    if (confirmed !== previousDigest) {
      const temporary: string = this.libraryPath + '.playlist-scrub.tmp';
      try {
        await this.writeLibraryTemporary(temporary, bytes);
        const current: Uint8Array | undefined = await this.readOptionalLibraryBytes(path);
        if ((current === undefined ? undefined : this.libraryDigest(current)) !== previousDigest) {
          throw new Error('legacy library changed before cleanup');
        }
        try {
          await fs.rename(temporary, path);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'legacy playlist cleanup rename was not acknowledged');
        }
        if (this.libraryDigest(await this.readLibraryBytes(path)) !== confirmed) {
          throw new Error('legacy playlist cleanup could not be confirmed');
        }
      } finally {
        await this.discardTemporary(temporary);
      }
    }
    return confirmed;
  }

  private async hasPendingBackupRestore(): Promise<boolean> {
    try {
      await fs.stat(this.filesDir + '/' + BACKUP_RESTORE_JOURNAL_FILE);
      return true;
    } catch (err) {
      return (err as BusinessError).code !== 13900002;
    }
  }

  private async hasPlaylistAdoptionMarker(path: string): Promise<boolean> {
    try {
      if (await fs.readText(path) !== PLAYLIST_ADOPTION_CONTENT) {
        throw new Error('invalid saved playlist migration marker');
      }
      return true;
    } catch (err) {
      if ((err as BusinessError).code === 13900002) {
        return false;
      }
      throw err as Error;
    }
  }

  private async writePlaylistAdoptionMarker(path: string): Promise<void> {
    const temp: string = path + '.tmp';
    const bytes: Uint8Array = new util.TextEncoder().encodeInto(PLAYLIST_ADOPTION_CONTENT);
    const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    try {
      const file: fs.File = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (await fs.write(file.fd, buffer) !== bytes.byteLength) {
          throw new Error('saved playlist migration marker write incomplete');
        }
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      await fs.rename(temp, path);
    } finally {
      await this.discardTemporary(temp);
    }
  }

  private async discardTemporary(path: string): Promise<void> {
    try {
      if (await fs.access(path)) {
        await fs.unlink(path);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'discard temporary library failed');
    }
  }

  private async writeData(data: LibraryData = this.data): Promise<void> {
    if (this.libraryReadUnconfirmed || (this.usePlaylistRemovalJournal && !this.playlistRemovalReady)) {
      throw new Error('library state unavailable');
    }
    if (this.libraryPath.length === 0) {
      return;
    }
    const encoded: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(data));
    const digest: string | undefined = this.usePlaylistRemovalJournal ? this.libraryDigest(encoded) : undefined;
    // `.tmp` is scratch only and is never loaded on startup, so a failed or
    // crashed write cannot be replayed as a committed transaction.
    const tmpPath: string = this.libraryPath + '.tmp';
    await this.writeLibraryTemporary(tmpPath, encoded);
    // Keep the previous trusted document for legacy recovery before replacing the primary.
    const backupPath: string = this.libraryPath + '.bak';
    let hadOld: boolean = false;
    if (!this.protectBackup) {
      try {
        hadOld = await fs.access(this.libraryPath);
      } catch (err) {
        hadOld = false;
      }
      if (hadOld) {
        try {
          if (await fs.access(backupPath)) {
            await fs.unlink(backupPath);
          }
          await fs.rename(this.libraryPath, backupPath);
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'library backup rename failed code=%{public}d', e.code);
          await this.discardTemporary(tmpPath);
          throw err as Error;
        }
      }
    }
    try {
      await fs.rename(tmpPath, this.libraryPath);
      this.protectBackup = false;
      this.confirmedLibraryDigest = digest;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'rename library failed code=%{public}d', e.code);
      if (hadOld) {
        try {
          await fs.rename(backupPath, this.libraryPath);
        } catch (restoreErr) {
          hilog.warn(DOMAIN, TAG, 'restore library backup failed');
        }
      }
      await this.discardTemporary(tmpPath);
      throw err as Error;
    }
    if (this.playlistCleanupNeeded) {
      await this.cleanPlaylistAssets(data);
    }
  }

  private async writeLibraryTemporary(tmpPath: string, encoded: Uint8Array): Promise<void> {
    let file: fs.File | undefined = undefined;
    let wroteComplete: boolean = false;
    let closeFailed: boolean = false;
    try {
      file = await fs.open(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const buffer: ArrayBuffer = encoded.buffer.slice(encoded.byteOffset,
        encoded.byteOffset + encoded.byteLength);
      const written: number = await fs.write(file.fd, buffer);
      if (written !== encoded.byteLength) {
        throw new Error('library write incomplete');
      }
      await fs.fsync(file.fd);
      wroteComplete = true;
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (closeErr) {
          closeFailed = true;
        }
      }
      if (!wroteComplete || closeFailed) {
        await this.discardTemporary(tmpPath);
        if (closeFailed) {
          throw new Error('library close failed');
        }
      }
    }
  }

  private async cleanPlaylistAssets(current: LibraryData, candidates?: Set<string>): Promise<void> {
    this.playlistCleanupNeeded = true;
    try {
      const live: Set<string> = this.playlistAssetReferences(current);
      let backup: Set<string> = new Set<string>();
      try {
        backup = this.playlistAssetReferences(this.parseLibrary(await fs.readText(this.libraryPath + '.bak')));
      } catch (err) {
        if ((err as BusinessError).code !== 13900002) {
          return;
        }
      }
      const store: CredentialStore = CredentialStore.instance();
      const aliases: string[] = candidates === undefined ? await store.playlistUrlAliases() : Array.from(candidates);
      let hasBackupOnly: boolean = false;
      for (const alias of aliases) {
        if (!isPlaylistUrlAlias(alias) || live.has(alias)) {
          continue;
        }
        if (backup.has(alias)) {
          hasBackupOnly = true;
        } else {
          await store.removePersistent(alias);
        }
      }
      if (candidates === undefined) {
        this.playlistCleanupNeeded = hasBackupOnly;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'playlist asset cleanup deferred');
    }
  }

  private playlistAssetReferences(data: LibraryData): Set<string> {
    return new Set<string>(data.items.filter((entry: MediaEntry): boolean => entry.playbackAlias.length > 0)
      .map((entry: MediaEntry): string => entry.playbackAlias));
  }

  private queueSave(): Promise<void> {
    this.writeTail = this.writeTail.then((): Promise<void> => {
      return this.writeData();
    }).catch((err: BusinessError): void => {
      this.saveFailureCount++;
      hilog.error(DOMAIN, TAG, 'library save failed code=%{public}d message=%{public}s',
        err.code, err.message);
    });
    return this.writeTail;
  }

  private enqueueWrite<T>(operation: () => Promise<T>): Promise<T> {
    const task: Promise<T> = this.writeTail.then(operation);
    this.writeTail = task.then((): void => {}, (): void => {});
    return task;
  }

  private writeBlocker(): string {
    if (this.exclusive) {
      return 'busy';
    }
    return this.isReady() ? '' : 'save';
  }

  private async tryWriteData(changes: LibraryData): Promise<boolean> {
    try {
      await this.writeData(changes);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.saveFailureCount++;
      hilog.error(DOMAIN, TAG, 'library commit failed code=%{public}d', e.code);
      return false;
    }
  }

  private stageLibrary(): LibraryData {
    const changes: LibraryData = new LibraryData();
    changes.lastRestoreId = this.data.lastRestoreId;
    changes.items = this.data.items.slice();
    changes.playlists = this.data.playlists;
    changes.collections = this.data.collections;
    changes.thumbnailCleanup = this.data.thumbnailCleanup.slice();
    return changes;
  }

  /** Number of failed queued saves since process start. */
  saveFailures(): number {
    return this.saveFailureCount;
  }

  /**
   * Runs a collection mutation, its disk write and its rollback as one link in
   * the repository write chain. No other queueSave can observe the in-memory
   * change before it is committed: a queued save either runs before the
   * mutation or after the write (or its rollback) finishes. This prevents a
   * pending save from persisting a change that this operation later rolls back.
   */
  private safeRollback(rollback: () => void): void {
    try {
      rollback();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'collection rollback failed');
    }
  }

  private executeCollectionOp(result: CollectionOpResult, apply: () => boolean,
    rollback: () => void): Promise<CollectionOpResult> {
    return this.enqueueWrite<CollectionOpResult>(async (): Promise<CollectionOpResult> => {
      result.error = this.writeBlocker();
      if (result.error.length > 0) {
        return result;
      }
      let changed: boolean = false;
      try {
        changed = apply();
      } catch (err) {
        this.safeRollback(rollback);
        result.error = 'save';
        this.notify();
        return result;
      }
      if (!changed) {
        return result;
      }
      if (!(await this.tryWriteData(this.data))) {
        this.safeRollback(rollback);
        result.ok = false;
        result.error = 'save';
      } else {
        result.ok = true;
      }
      this.notify();
      return result;
    });
  }

  /** Waits until all queued library writes settle. */
  async flushSaves(): Promise<void> {
    await this.writeTail;
  }

  async resolveBackupRestoreId(): Promise<string> {
    if (this.usePlaylistRemovalJournal) {
      if (!this.isReady()) {
        throw new Error('library restore decision is unconfirmed');
      }
      return this.data.lastRestoreId;
    }
    if (this.libraryReadUnconfirmed) {
      const selected: LegacyLibrarySelection | undefined = await this.loadFromDisk();
      const context: common.UIAbilityContext | undefined = this.context;
      if (this.preparePlaylistMigration && context !== undefined) {
        await this.enqueueWrite(() => this.prepareImportedPlaylists(context, selected));
      }
      if (this.libraryReadUnconfirmed) {
        throw new Error('library restore state unavailable');
      }
      this.notify();
    }
    return this.data.lastRestoreId;
  }

  async publicPlaylistsForBackup(consume?: (playlists: Playlist[]) => void): Promise<Playlist[]> {
    if (!this.usePlaylistRemovalJournal) {
      const playlists: Playlist[] = this.playlists();
      if (consume !== undefined) {
        consume(playlists);
      }
      return playlists;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (!this.isReady() || context === undefined) {
      throw new Error('public playlist snapshot unavailable');
    }
    const repository: PlaylistLockRepository = await PlaylistLockRepository.open(context, true);
    try {
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult =
        await repository.readImportedPlaylists((): Playlist => new Playlist(),
          (current: ImportedPlaylistSnapshot): void => {
            if (!this.isReady()) {
              throw new Error('public playlist snapshot unavailable');
            }
            if (consume !== undefined) {
              consume(current.playlists);
            }
          });
      if (!(snapshot instanceof ImportedPlaylistSnapshot)) {
        throw new Error('public playlist snapshot unavailable');
      }
      return snapshot.playlists;
    } finally {
      await repository.close();
    }
  }

  commitBackupRestore(restoreId: string, items: MediaEntry[], playlists: Playlist[],
    expectedPlaylists?: Playlist[], playlistsChanged: boolean = true): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (!this.isReady() || !this.exclusive) {
        return false;
      }
      const restored: LibraryData = new LibraryData();
      restored.lastRestoreId = restoreId.length > 0 ? restoreId : this.data.lastRestoreId;
      restored.items = items;
      restored.playlists = this.usePlaylistRemovalJournal ? [] : playlists;
      restored.collections = this.data.collections;
      restored.thumbnailCleanup = this.data.thumbnailCleanup.slice();
      if (this.usePlaylistRemovalJournal) {
        if (!await this.ensureBackupRestorePrimary()) {
          return false;
        }
        if (playlistsChanged) {
          return expectedPlaylists !== undefined && restoreId.length > 0 &&
            await this.commitJournaledBackupRestore(restored, expectedPlaylists, playlists);
        }
      }
      const written: boolean = this.usePlaylistRemovalJournal ?
        await this.commitBackupDocument(restored) : await this.tryWriteData(restored);
      if (!written) {
        return false;
      }
      this.data = restored;
      this.restoreGeneration++;
      this.notify();
      return true;
    });
  }

  async prepareBackupRestoreDocument(): Promise<boolean> {
    return !this.usePlaylistRemovalJournal || await this.enqueueWrite<boolean>(async (): Promise<boolean> =>
      this.isReady() && this.exclusive && await this.ensureBackupRestorePrimary());
  }

  private async ensureBackupRestorePrimary(): Promise<boolean> {
    if (this.confirmedLibraryDigest !== undefined) {
      return true;
    }
    try {
      try {
        await fs.stat(this.libraryPath);
        throw new Error('library primary appeared before backup restore');
      } catch (err) {
        if ((err as BusinessError).code !== 13900002) {
          throw err as Error;
        }
      }
      const initial: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(this.data));
      await this.replaceConfirmedPlaylistDocument(undefined, initial, (): boolean => true);
      const observed: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
      if (observed === this.libraryDigest(initial)) {
        this.confirmedLibraryDigest = observed;
        return true;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup restore could not confirm the initial library document');
    }
    this.playlistRemovalReady = false;
    this.notify();
    return false;
  }

  private async commitBackupDocument(restored: LibraryData): Promise<boolean> {
    this.playlistRemovalReady = false;
    try {
      const previous: Uint8Array = await this.readLibraryBytes(this.libraryPath);
      const before: string = this.libraryDigest(previous);
      if (before !== this.confirmedLibraryDigest) {
        return false;
      }
      const next: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(restored));
      const after: string = this.libraryDigest(next);
      await this.replaceConfirmedPlaylistDocument(previous, next, (): boolean => true);
      const observed: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
      if (observed === before || observed === after) {
        this.confirmedLibraryDigest = observed;
        this.playlistRemovalReady = true;
        return observed === after;
      }
      return false;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup restore could not confirm the library document');
      return false;
    } finally {
      if (!this.playlistRemovalReady) {
        this.notify();
      }
    }
  }

  private backupRestoreSettled(result: PlaylistBackupRestoreResult | PlaylistLockResult): boolean {
    return result === PlaylistBackupRestoreResult.APPLIED || result === PlaylistBackupRestoreResult.DISCARDED ||
      result === PlaylistBackupRestoreResult.NONE;
  }

  private async commitJournaledBackupRestore(restored: LibraryData, beforePlaylists: Playlist[],
    playlists: Playlist[]): Promise<boolean> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      return false;
    }
    this.playlistRemovalReady = false;
    let repository: PlaylistLockRepository | undefined;
    try {
      const previous: Uint8Array = await this.readLibraryBytes(this.libraryPath);
      const beforeDigest: string = this.libraryDigest(previous);
      if (beforeDigest !== this.confirmedLibraryDigest) {
        return false;
      }
      const next: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(restored));
      const afterDigest: string = this.libraryDigest(next);
      const createPlaylist = (): Playlist => new Playlist();
      repository = await PlaylistLockRepository.open(context);
      let prepared: PlaylistBackupRestoreResult | PlaylistLockResult =
        await repository.prepareBackupRestore(beforeDigest, afterDigest, beforePlaylists, playlists, createPlaylist);
      if (prepared === PlaylistLockResult.UNCERTAIN) {
        prepared = await repository.prepareBackupRestore(beforeDigest, afterDigest, beforePlaylists, playlists,
          createPlaylist);
      }
      if (prepared === PlaylistLockResult.CONFLICT) {
        const current: ImportedPlaylistSnapshot | PlaylistLockResult = await repository.readImportedPlaylists(createPlaylist);
        if (current instanceof ImportedPlaylistSnapshot) {
          this.importedPlaylistSnapshot = current;
          this.playlistRemovalReady = true;
        }
        return false;
      }
      if (prepared !== PlaylistBackupRestoreResult.PREPARED) {
        return false;
      }
      await this.replaceConfirmedPlaylistDocument(previous, next, (): boolean => true);
      const observed: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
      if (observed !== beforeDigest && observed !== afterDigest) {
        return false;
      }
      let settlement: PlaylistBackupRestoreResult | PlaylistLockResult = await repository.settleBackupRestore(observed);
      if (settlement === PlaylistLockResult.UNCERTAIN) {
        settlement = await repository.settleBackupRestore(observed);
      }
      if (!this.backupRestoreSettled(settlement)) {
        return false;
      }
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = await repository.readImportedPlaylists(createPlaylist);
      if (!(snapshot instanceof ImportedPlaylistSnapshot)) {
        return false;
      }
      this.confirmedLibraryDigest = observed;
      this.importedPlaylistSnapshot = snapshot;
      const committed: boolean = observed === afterDigest;
      if (committed) {
        this.data = restored;
        this.restoreGeneration++;
      }
      this.playlistRemovalReady = true;
      return committed;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'backup restore could not confirm its playlist decision');
      return false;
    } finally {
      if (repository !== undefined) {
        try {
          await repository.close();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'backup restore playlist store close failed');
        }
      }
      this.notify();
    }
  }

  /**
   * Runs a repository-wide exclusive section (backup restore). Existing write
   * tasks are drained before the restore reads its snapshot. Mutations wait
   * or report busy until the bulk commit is complete.
   */
  async runExclusive(operation: () => Promise<void>): Promise<void> {
    // Every call protects the repository immediately. Calls are then queued,
    // so two restores cannot overlap and the first finishing cannot clear the
    // second one's protection.
    this.exclusivePending++;
    this.exclusive = true;
    this.restoreGeneration++;
    const previous: Promise<void> = this.exclusiveTail;
    const run: Promise<void> = previous.then(async (): Promise<void> => {
      await this.drainWrites();
      await operation();
      await this.writeTail;
    });
    this.exclusiveTail = run.then((): void => {}, (): void => {});
    try {
      await run;
    } finally {
      this.exclusivePending--;
      if (this.exclusivePending === 0) {
        this.exclusive = false;
      }
    }
  }

  /** Waits until no new write task was appended while waiting. */
  private async drainWrites(): Promise<void> {
    while (true) {
      const tail: Promise<void> = this.writeTail;
      await tail;
      if (this.writeTail === tail) {
        break;
      }
    }
  }

  private deferDuringRestore(operation: () => void): boolean {
    if (!this.exclusive) {
      return false;
    }
    this.exclusiveTail.then(operation);
    return true;
  }

  private notify(): void {
    const listeners: LibraryListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'library listener failed');
      }
    }
  }

  addListener(listener: LibraryListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: LibraryListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  items(): MediaEntry[] {
    return this.rawItems().map((entry: MediaEntry): MediaEntry => cloneEntry(entry));
  }

  /** L-13: resolve many ids without O(N) scans per lookup. */
  entriesByIds(ids: string[]): MediaEntry[] {
    const byId: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of this.rawItems()) {
      byId.set(entry.id, entry);
    }
    const result: MediaEntry[] = [];
    for (let i = 0; i < ids.length; i++) {
      const entry: MediaEntry | undefined = byId.get(ids[i]);
      if (entry !== undefined) {
        result.push(cloneEntry(entry));
      }
    }
    return result;
  }

  rawItems(): MediaEntry[] {
    return this.usePlaylistRemovalJournal && !this.playlistRemovalReady ? [] : this.data.items;
  }

  playlists(): Playlist[] {
    return this.visibleSavedPlaylists().map((playlist: Playlist): Playlist => clonePlaylist(playlist));
  }

  playlistAuthorityReady(): boolean {
    return this.usePlaylistRemovalJournal && this.isReady();
  }

  async lockedPlaylistIds(): Promise<string[]> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (!this.playlistAuthorityReady() || context === undefined) {
      return [];
    }
    const repository: PlaylistLockRepository = await PlaylistLockRepository.open(context, true);
    try {
      return await repository.lockedPlaylistIds();
    } finally {
      await repository.close();
    }
  }

  async openPlaylistProtection(): Promise<PlaylistLockRepository | undefined> {
    const context: common.UIAbilityContext | undefined = this.context;
    return this.playlistAuthorityReady() && context !== undefined ?
      PlaylistLockRepository.open(context) : undefined;
  }

  changePlaylistProtection(store: PlaylistLockRepository, active: () => boolean,
    apply: () => Promise<PlaylistLockResult>): Promise<PlaylistLockResult> {
    return this.enqueueWrite<PlaylistLockResult>(async (): Promise<PlaylistLockResult> => {
      if (!this.usePlaylistRemovalJournal || this.writeBlocker().length > 0 || !active()) {
        return PlaylistLockResult.DENIED;
      }
      let result: PlaylistLockResult = PlaylistLockResult.UNCERTAIN;
      try {
        result = await apply();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'playlist protection state requires confirmation');
      }
      if (result === PlaylistLockResult.NOT_FOUND) {
        return result;
      }
      // An interrupted Asset operation may already have hidden the row in RDB.
      // Replace the public cache even when approval was revoked during settlement.
      try {
        const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult =
          await store.readImportedPlaylists((): Playlist => new Playlist());
        if (snapshot instanceof ImportedPlaylistSnapshot) {
          this.publishImportedPlaylistSnapshot(snapshot);
        } else {
          this.playlistRemovalReady = false;
        }
      } catch (err) {
        this.playlistRemovalReady = false;
      }
      this.notify();
      return this.playlistRemovalReady ? result : PlaylistLockResult.UNCERTAIN;
    });
  }


  private visibleSavedPlaylists(): Playlist[] {
    if (!this.usePlaylistRemovalJournal) {
      return this.data.playlists;
    }
    return this.playlistRemovalReady ? (this.importedPlaylistSnapshot?.playlists ?? []) : [];
  }

  collections(): Collection[] {
    const result: Collection[] = [];
    for (let i = 0; i < this.data.collections.length; i++) {
      result.push(cloneCollection(this.data.collections[i]));
    }
    return result;
  }

  findCollection(id: string): Collection | undefined {
    for (let i = 0; i < this.data.collections.length; i++) {
      if (this.data.collections[i].id === id) {
        return cloneCollection(this.data.collections[i]);
      }
    }
    return undefined;
  }

  findEntry(id: string): MediaEntry | undefined {
    const entry: MediaEntry | undefined = this.rawItems().find((row: MediaEntry): boolean => row.id === id);
    return entry === undefined ? undefined : cloneEntry(entry);
  }

  findFavoriteCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].favorite) {
        count++;
      }
    }
    return count;
  }

  findDuplicate(fileName: string, size: number, sourceUri: string): MediaEntry | undefined {
    const match: MediaEntry | undefined = this.matchImport(fileName, size, sourceUri);
    return match === undefined ? undefined : cloneEntry(match);
  }

  findPlaylistMediaDuplicate(uri: string, size: number, mtime: number): MediaEntry | undefined {
    const match: MediaEntry | undefined = this.matchPlaylistMedia(uri, size, mtime);
    return match === undefined ? undefined : cloneEntry(match);
  }

  private matchPlaylistMedia(uri: string, size: number, mtime: number): MediaEntry | undefined {
    let best: MediaEntry | undefined = undefined;
    for (const entry of this.data.items) {
      if (uri.length === 0 || entry.sourceUri !== uri) {
        continue;
      }
      if (entry.size === size && entry.mtime === mtime && (best === undefined || best.missing)) {
        best = entry;
      }
    }
    return best;
  }

  private matchImport(fileName: string, size: number, sourceUri: string): MediaEntry | undefined {
    let missing: MediaEntry | undefined = undefined;
    for (let i = 0; i < this.data.items.length; i++) {
      const entry: MediaEntry = this.data.items[i];
      if (entry.playbackAlias.length > 0 || isDirectMediaId(entry.id)) {
        continue;
      }
      if (entry.size !== size || (entry.fileName !== fileName &&
        (sourceUri.length === 0 || entry.sourceUri !== sourceUri))) {
        continue;
      }
      if (!entry.missing) {
        return entry;
      }
      if (missing === undefined) {
        missing = entry;
      }
    }
    return missing;
  }

  /** A duplicate returns the existing entry. The caller owns its new copy until commit succeeds. */
  commitImportedEntry(entry: MediaEntry, isActive: () => boolean = (): boolean => true):
    Promise<ImportedEntryCommit> {
    return this.commitMediaFile(entry, true, isActive);
  }

  /** Downloads use a stable ID for retries, independent of other imports with the same filename. */
  commitOfflineEntry(entry: MediaEntry): Promise<ImportedEntryCommit> {
    return this.commitMediaFile(entry, false, (): boolean => true);
  }

  /** Releases the library's reference to a download before its file is removed. */
  removeOfflineEntry(id: string, sandboxPath: string): Promise<string> {
    return this.enqueueWrite<string>(async (): Promise<string> => {
      const blocker: string = this.writeBlocker();
      if (blocker.length > 0) {
        return blocker;
      }
      const entry: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === id);
      if ((entry !== undefined && entry.sandboxPath !== sandboxPath) ||
        this.data.items.some((item: MediaEntry) => item.id !== id && item.sandboxPath === sandboxPath)) {
        return 'conflict';
      }
      const removed: MediaEntry[] | undefined = await this.commitEntriesRemoval(new Set<string>([id]));
      if (removed === undefined) {
        return 'save';
      }
      await this.finishEntriesRemoval(removed, false);
      return '';
    });
  }

  commitPlaylistMediaEntry(entry: MediaEntry, isActive: () => boolean): Promise<ImportedEntryCommit> {
    return this.commitMediaFile(entry, true, isActive, true);
  }

  private commitMediaFile(entry: MediaEntry, deduplicate: boolean, isActive: () => boolean,
    playlistSource: boolean = false):
    Promise<ImportedEntryCommit> {
    return this.enqueueWrite<ImportedEntryCommit>(async (): Promise<ImportedEntryCommit> => {
      const result: ImportedEntryCommit = new ImportedEntryCommit();
      result.error = this.writeBlocker();
      if (result.error.length > 0) {
        return result;
      }
      if (!isActive()) {
        result.error = 'cancelled';
        return result;
      }
      const byId: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === entry.id);
      const existing: MediaEntry | undefined = playlistSource ?
        this.matchPlaylistMedia(entry.sourceUri, entry.size, entry.mtime) :
        (deduplicate ? this.matchImport(entry.fileName, entry.size, entry.sourceUri) : byId);
      if (deduplicate && existing !== undefined && !existing.missing) {
        result.duplicate = true;
        result.entry = cloneEntry(existing);
        return result;
      }
      if (deduplicate && byId !== undefined && byId !== existing) {
        result.error = 'save';
        return result;
      }
      const changes: LibraryData = this.stageLibrary();
      const committed: MediaEntry = cloneEntry(existing === undefined ? entry : existing);
      if (existing === undefined) {
        changes.items.unshift(committed);
      } else {
        this.replaceMediaFile(committed, entry);
        if (committed.thumbPath !== existing.thumbPath) {
          this.retireLegacyThumbnail(changes, existing);
        }
        changes.items[changes.items.indexOf(existing)] = committed;
      }
      if (!(await this.tryWriteData(changes))) {
        result.error = 'save';
        return result;
      }
      this.data.thumbnailCleanup = changes.thumbnailCleanup;
      if (existing === undefined) {
        this.data.items.unshift(committed);
      } else {
        // Other edits, such as playing progress or favorites, may have queued a follow-up save.
        const latest: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === existing.id);
        if (latest !== undefined) {
          const oldThumbnail: string = latest.thumbPath;
          this.sandboxValidationChanges?.add(latest);
          this.replaceMediaFile(latest, entry);
          result.entry = cloneEntry(latest);
          if (oldThumbnail !== latest.thumbPath &&
            this.isGeneratedThumbnail(oldThumbnail, latest.id)) {
            this.pendingFileCleanup.add(oldThumbnail);
            await this.cleanPendingFiles();
          }
        }
      }
      if (result.entry === undefined) {
        result.entry = cloneEntry(committed);
      }
      this.notify();
      return result;
    });
  }

  private replaceMediaFile(target: MediaEntry, source: MediaEntry): void {
    const replaceThumbnail: boolean = target.missing || !this.sameMetadataSource(target, source);
    target.fileName = source.fileName;
    target.sandboxPath = source.sandboxPath;
    target.sourceUri = source.sourceUri;
    target.fingerprint = source.fingerprint;
    target.mediaType = source.mediaType;
    target.size = source.size;
    target.mtime = source.mtime;
    target.sourcePersisted = source.sourcePersisted;
    target.metadataState = source.metadataState;
    if (replaceThumbnail) {
      target.thumbnailState = ThumbnailState.PENDING;
      target.thumbnailRetryAt = 0;
      target.thumbPath = '';
    }
    target.missing = false;
  }

  /**
   * Mirrors the originals in granted folders. Records are never removed here, so a folder that is
   * granted again gets its history back. Only paths the scan really covered can become missing.
   */
  syncReferences(found: MediaEntry[], covered: (path: string) => boolean): void {
    // The newest scan runs last, so it also wins after a restore.
    if (this.deferDuringRestore((): void => this.syncReferences(found, covered)) || !this.isReady()) {
      return;
    }
    const byId: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of found) {
      byId.set(entry.id, entry);
    }
    let changed: boolean = false;
    for (const entry of this.data.items) {
      if (!isDirectMediaId(entry.id)) {
        continue;
      }
      const source: MediaEntry | undefined = byId.get(entry.id);
      byId.delete(entry.id);
      if (source === undefined) {
        if (!entry.missing && covered(entry.sandboxPath)) {
          this.sandboxValidationChanges?.add(entry);
          entry.missing = true;
          changed = true;
        }
        continue;
      }
      if (!entry.missing && this.sameMetadataSource(entry, source)) {
        continue;
      }
      if (!this.sameMetadataSource(entry, source)) {
        const oldThumbnail: string = entry.thumbPath;
        this.replaceMediaFile(entry, source);
        entry.durationMs = 0;
        entry.positionMs = 0;
        entry.completed = false;
        if (this.isGeneratedThumbnail(oldThumbnail, entry.id)) {
          this.pendingFileCleanup.add(oldThumbnail);
        }
      }
      entry.missing = false;
      changed = true;
    }
    byId.forEach((entry: MediaEntry): void => {
      this.data.items.push(entry);
      changed = true;
    });
    if (changed) {
      this.queueSave();
      this.notify();
      if (this.pendingFileCleanup.size > 0) {
        this.enqueueWrite<void>((): Promise<void> => this.cleanPendingFiles()).catch((): void => {
          hilog.warn(DOMAIN, TAG, 'replaced thumbnail cleanup failed');
        });
      }
    }
  }

  addEntry(entry: MediaEntry): void {
    if (this.exclusive) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].id === entry.id) {
        return;
      }
    }
    this.data.items.unshift(entry);
    this.queueSave();
    this.notify();
  }

  updateEntry(entry: MediaEntry): void {
    if (this.exclusive) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].id === entry.id) {
        this.data.items[i] = cloneEntry(entry);
        this.queueSave();
        this.notify();
        return;
      }
    }
  }

  canSetTmdbPoster(posterPath: string): boolean {
    return posterPath.length === 0 || this.isTmdbPoster(posterPath);
  }

  private isTmdbPoster(posterPath: string): boolean {
    const prefix: string = this.coverDir + '/tmdb-';
    return this.coverDir.length > 0 && posterPath.startsWith(prefix) &&
      /^[a-f0-9-]+\.(jpg|png)$/.test(posterPath.substring(prefix.length));
  }

  async applyTmdbMetadata(entryId: string, metadata: MovieMetadata, isActive: () => boolean): Promise<MovieMetadataSave> {
    const saved: MovieMetadataSave = new MovieMetadataSave();
    let previous: MediaEntry | undefined = undefined;
    const outcome: CollectionOpResult = await this.executeCollectionOp(new CollectionOpResult(), (): boolean => {
      const entry: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === entryId);
      if (entry === undefined || !allowsTmdbMatch(entry) || !isActive()) {
        return false;
      }
      previous = cloneEntry(entry);
      entry.title = metadata.title;
      entry.year = metadata.year;
      entry.plot = metadata.plot;
      entry.genre = metadata.genre;
      entry.rating = metadata.rating;
      entry.uniqueId = metadata.uniqueId;
      entry.scrapeSource = 'tmdb';
      if (this.isTmdbPoster(metadata.posterPath) && this.canSetTmdbPoster(entry.posterPath)) {
        saved.posterUsed = true;
        saved.replacedPoster = entry.posterPath;
        entry.posterPath = metadata.posterPath;
      } else if (previous.uniqueId !== metadata.uniqueId && this.isTmdbPoster(entry.posterPath)) {
        saved.replacedPoster = entry.posterPath;
        entry.posterPath = '';
      }
      return true;
    }, (): void => {
      const snapshot: MediaEntry | undefined = previous;
      const entry: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === entryId);
      if (snapshot === undefined || entry === undefined) {
        return;
      }
      if (entry.scrapeSource === 'tmdb' && entry.uniqueId === metadata.uniqueId) {
        entry.title = snapshot.title;
        entry.year = snapshot.year;
        entry.plot = snapshot.plot;
        entry.genre = snapshot.genre;
        entry.rating = snapshot.rating;
        entry.uniqueId = snapshot.uniqueId;
        entry.scrapeSource = snapshot.scrapeSource;
      }
      if ((saved.posterUsed || saved.replacedPoster.length > 0) &&
        entry.posterPath === (saved.posterUsed ? metadata.posterPath : '')) {
        entry.posterPath = snapshot.posterPath;
      }
    });
    if (!outcome.ok) {
      return new MovieMetadataSave();
    }
    saved.ok = true;
    return saved;
  }

  metadataWorkReady(): boolean {
    return this.writeBlocker().length === 0;
  }

  metadataGeneration(): number {
    return this.restoreGeneration;
  }

  private sameMetadataSource(current: MediaEntry, expected: MediaEntry): boolean {
    return current.sandboxPath === expected.sandboxPath && current.mtime === expected.mtime &&
      current.size === expected.size && current.fingerprint === expected.fingerprint &&
      current.mediaType === expected.mediaType;
  }

  async updateMetadataAndWait(expected: MediaEntry, generation: number, update: MetadataUpdate): Promise<string> {
    const result: MediaEditCommit = await this.commitMediaEdit(expected.id, (entry: MediaEntry): void => {
      entry.durationMs = update.durationMs ?? entry.durationMs;
      entry.width = update.width ?? entry.width;
      entry.height = update.height ?? entry.height;
      if (update.missing !== undefined) {
        this.sandboxValidationChanges?.add(entry);
        entry.missing = update.missing;
      }
      entry.metadataState = update.metadataState ?? entry.metadataState;
      entry.thumbPath = update.thumbPath ?? entry.thumbPath;
      if (update.thumbnailState !== undefined) {
        entry.thumbnailState = update.thumbnailState;
        entry.thumbnailRetryAt = update.thumbnailRetryAt;
      }
    }, (entry: MediaEntry): boolean => {
      return this.restoreGeneration === generation && this.sameMetadataSource(entry, expected) &&
        entry.thumbPath === expected.thumbPath && entry.thumbnailState === expected.thumbnailState;
    });
    return result.error;
  }

  isGeneratedThumbnail(path: string, legacyId: string = ''): boolean {
    const prefix: string = this.thumbDir + '/';
    if (this.thumbDir.length === 0 || !path.startsWith(prefix)) {
      return false;
    }
    const name: string = path.substring(prefix.length);
    if (/^frame-[a-f0-9-]{36}\.webp$/.test(name)) {
      return true;
    }
    return /^[a-zA-Z0-9_-]{1,120}$/.test(legacyId) &&
      (name === legacyId + '.jpg' ||
        (name.startsWith(legacyId + '-') && /^[a-z0-9]{1,16}\.jpg$/.test(name.substring(legacyId.length + 1))));
  }

  pendingThumbnails(): ThumbnailCleanup[] {
    return this.data.thumbnailCleanup.slice();
  }

  private isLegacyThumbnail(path: string, entryId: string): boolean {
    return !this.isGeneratedThumbnail(path) && this.isGeneratedThumbnail(path, entryId);
  }

  private retireLegacyThumbnail(library: LibraryData, entry: MediaEntry): void {
    if (this.isLegacyThumbnail(entry.thumbPath, entry.id) &&
      !library.thumbnailCleanup.some((file: ThumbnailCleanup): boolean => file.path === entry.thumbPath)) {
      library.thumbnailCleanup.push(new ThumbnailCleanup(entry.thumbPath, entry.id));
    }
  }

  private forgetThumbnailCleanup(paths: Set<string>): void {
    if (paths.size === 0 || this.data.thumbnailCleanup.length === 0) {
      return;
    }
    const remaining: ThumbnailCleanup[] = this.data.thumbnailCleanup.filter((file: ThumbnailCleanup): boolean =>
      !paths.has(file.path));
    if (remaining.length !== this.data.thumbnailCleanup.length) {
      this.data.thumbnailCleanup = remaining;
      this.queueSave();
    }
  }

  async discardGeneratedThumbnail(path: string, entryId: string = ''): Promise<boolean> {
    if (!this.isGeneratedThumbnail(path, entryId)) {
      return false;
    }
    return await this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || this.data.items.some((entry: MediaEntry): boolean =>
        entry.thumbPath === path || entry.posterPath === path || entry.sandboxPath === path)) {
        return false;
      }
      try {
        if ((await fs.lstat(path)).isFile()) {
          await fs.unlink(path);
          this.forgetThumbnailCleanup(new Set<string>([path]));
          return true;
        }
      } catch (err) {
        if ((err as BusinessError).code === 13900002) {
          this.forgetThumbnailCleanup(new Set<string>([path]));
          return true;
        }
      }
      return false;
    });
  }

  reclaimGeneratedThumbnails(paths: string[], evictLinked: boolean,
    mayRemove: (path: string) => boolean): Promise<string[]> {
    const requested: Set<string> = new Set<string>(paths);
    return this.enqueueWrite<string[]>(async (): Promise<string[]> => {
      if (this.writeBlocker().length > 0) {
        return [];
      }
      const managed: Set<string> = new Set<string>();
      requested.forEach((path: string): void => {
        if (mayRemove(path) && (this.isGeneratedThumbnail(path) ||
          (path.endsWith('.part') && this.isGeneratedThumbnail(path.slice(0, -5))))) {
          managed.add(path);
        }
      });
      for (const file of this.data.thumbnailCleanup) {
        if (requested.has(file.path) && mayRemove(file.path) && this.isLegacyThumbnail(file.path, file.entryId)) {
          managed.add(file.path);
        }
      }
      const blocked: Set<string> = new Set<string>();
      for (const entry of this.data.items) {
        blocked.add(entry.posterPath);
        blocked.add(entry.sandboxPath);
        if (!requested.has(entry.thumbPath)) {
          continue;
        }
        if (!evictLinked || !this.isGeneratedThumbnail(entry.thumbPath, entry.id)) {
          blocked.add(entry.thumbPath);
        } else if (mayRemove(entry.thumbPath)) {
          managed.add(entry.thumbPath);
        }
      }
      blocked.forEach((path: string): void => { managed.delete(path); });
      if (managed.size === 0) {
        return [];
      }
      const changes: LibraryData = this.stageLibrary();
      let changed: boolean = false;
      for (let index: number = 0; index < changes.items.length; index++) {
        const item: MediaEntry = changes.items[index];
        if (managed.has(item.thumbPath)) {
          this.retireLegacyThumbnail(changes, item);
          const updated: MediaEntry = cloneEntry(item);
          this.evictThumbnail(updated);
          changes.items[index] = updated;
          changed = true;
        }
      }
      if (changed) {
        if (!(await this.tryWriteData(changes))) {
          return [];
        }
        this.data.thumbnailCleanup = changes.thumbnailCleanup;
        for (const entry of this.data.items) {
          if (managed.has(entry.thumbPath)) {
            this.evictThumbnail(entry);
          }
        }
        this.notify();
      }
      const removed: string[] = [];
      for (const path of managed) {
        if (!mayRemove(path)) {
          continue;
        }
        try {
          if ((await fs.lstat(path)).isFile()) {
            await fs.unlink(path);
            removed.push(path);
          }
        } catch (err) {
          if ((err as BusinessError).code === 13900002) {
            removed.push(path);
          }
        }
      }
      this.forgetThumbnailCleanup(new Set<string>(removed));
      return removed;
    });
  }

  private evictThumbnail(entry: MediaEntry): void {
    entry.thumbPath = '';
    entry.thumbnailState = ThumbnailState.EVICTED;
    entry.thumbnailRetryAt = 0;
  }

  private commitMediaEdit(entryId: string, edit: (entry: MediaEntry) => void,
    accepts?: (entry: MediaEntry) => boolean): Promise<MediaEditCommit> {
    return this.enqueueWrite<MediaEditCommit>(async (): Promise<MediaEditCommit> => {
      const result: MediaEditCommit = new MediaEditCommit();
      result.error = this.writeBlocker();
      if (result.error.length > 0) {
        return result;
      }
      const index: number = this.data.items.findIndex((item: MediaEntry) => item.id === entryId);
      if (index < 0 || (accepts !== undefined && !accepts(this.data.items[index]))) {
        result.error = 'missing';
        return result;
      }
      const previous: MediaEntry = cloneEntry(this.data.items[index]);
      const changes: LibraryData = this.stageLibrary();
      const updated: MediaEntry = cloneEntry(previous);
      edit(updated);
      if (updated.thumbPath !== previous.thumbPath) {
        this.retireLegacyThumbnail(changes, previous);
      }
      changes.items[index] = updated;
      if (!(await this.tryWriteData(changes))) {
        result.error = 'save';
        return result;
      }
      this.data.thumbnailCleanup = changes.thumbnailCleanup;
      const latest: MediaEntry | undefined = this.data.items.find((item: MediaEntry) => item.id === entryId);
      // A folder scan may have replaced the file while the write was pending.
      if (latest === undefined || (accepts !== undefined && !accepts(latest))) {
        result.error = 'missing';
        this.queueSave();
        return result;
      }
      edit(latest);
      result.previous = previous;
      this.notify();
      return result;
    });
  }

  async applyNfoMetadata(entryId: string, metadata: MovieMetadata): Promise<string> {
    const committed: MediaEditCommit = await this.commitMediaEdit(entryId, (entry: MediaEntry): void => {
      if (metadata.title.length > 0) {
        entry.title = metadata.title;
      }
      if (metadata.year > 0) {
        entry.year = metadata.year;
      }
      if (metadata.plot.length > 0) {
        entry.plot = metadata.plot;
      }
      if (metadata.genre.length > 0) {
        entry.genre = metadata.genre;
      }
      if (metadata.rating > 0) {
        entry.rating = metadata.rating;
      }
      if (metadata.uniqueId.length > 0) {
        entry.uniqueId = metadata.uniqueId;
      }
      entry.scrapeSource = 'nfo';
    });
    return committed.error;
  }

  /** Returns the replaced path after the new path is saved, or undefined if the entry is gone. */
  async updatePosterPathAndWait(entryId: string, posterPath: string): Promise<string | undefined> {
    const committed: MediaEditCommit = await this.commitMediaEdit(entryId, (entry: MediaEntry): void => {
      entry.posterPath = posterPath;
    });
    if (committed.error === 'missing') {
      return undefined;
    }
    if (committed.error.length > 0) {
      throw new Error('poster path save failed');
    }
    return committed.previous?.posterPath ?? '';
  }

  updatePartial(entry: MediaEntry): void {
    if (this.exclusive) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].id === entry.id) {
        this.data.items[i] = cloneEntry(entry);
        this.queueSave();
        return;
      }
    }
  }

  toggleFavorite(id: string): boolean {
    if (this.exclusive) {
      return false;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].id === id) {
        this.data.items[i].favorite = !this.data.items[i].favorite;
        this.queueSave();
        this.notify();
        return this.data.items[i].favorite;
      }
    }
    return false;
  }

  markOpened(id: string): void {
    if (this.deferDuringRestore((): void => this.markOpened(id))) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      if (this.data.items[i].id === id) {
        this.data.items[i].lastPlayed = Date.now();
        this.queueSave();
        this.notify();
        return;
      }
    }
  }

  updateProgress(id: string, positionMs: number, durationMs: number, completed: boolean): void {
    if (this.deferDuringRestore((): void => this.updateProgress(id, positionMs, durationMs, completed))) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      const entry: MediaEntry = this.data.items[i];
      if (entry.id !== id) {
        continue;
      }
      const safeDuration: number = durationMs > 0 ? Math.round(durationMs) : entry.durationMs;
      const safePosition: number = Math.max(0, Math.round(positionMs));
      if (completed && entry.completed && entry.positionMs === 0 && entry.durationMs === safeDuration) {
        return;
      }
      entry.positionMs = safePosition;
      if (safeDuration > 0) {
        entry.durationMs = safeDuration;
      }
      entry.lastPlayed = Date.now();
      entry.completed = completed || (safeDuration > 0 && safePosition >= safeDuration * 0.95);
      if (entry.completed) {
        entry.positionMs = 0;
      }
      this.queueSave();
      this.notify();
      return;
    }
  }

  markMissing(id: string, missing: boolean): void {
    if (this.deferDuringRestore((): void => this.markMissing(id, missing))) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      const entry: MediaEntry = this.data.items[i];
      if (entry.id === id) {
        this.sandboxValidationChanges?.add(entry);
        entry.missing = missing;
        this.queueSave();
        this.notify();
        return;
      }
    }
  }

  clearHistory(): void {
    if (this.deferDuringRestore((): void => this.clearHistory())) {
      return;
    }
    for (let i = 0; i < this.data.items.length; i++) {
      this.data.items[i].positionMs = 0;
      this.data.items[i].completed = false;
      this.data.items[i].lastPlayed = 0;
    }
    this.queueSave();
    this.notify();
  }

  async clearThumbnails(): Promise<void> {
    const paths: string[] = this.data.items.filter((entry: MediaEntry): boolean =>
      this.isGeneratedThumbnail(entry.thumbPath, entry.id))
      .map((entry: MediaEntry): string => entry.thumbPath);
    for (let index: number = 0; index < paths.length && this.metadataWorkReady(); index += 16) {
      await this.reclaimGeneratedThumbnails(paths.slice(index, index + 16), true, (_path: string): boolean => true);
    }
  }

  deleteEntries(ids: string[]): Promise<MediaDeleteResult> {
    const requested: Set<string> = new Set<string>(ids);
    return this.enqueueWrite<MediaDeleteResult>(async (): Promise<MediaDeleteResult> => {
      const result: MediaDeleteResult = new MediaDeleteResult();
      result.error = this.writeBlocker();
      if (result.error.length > 0) {
        return result;
      }
      const selected: Set<string> = new Set<string>();
      for (let i = 0; i < this.data.items.length; i++) {
        const entry: MediaEntry = this.data.items[i];
        if (requested.has(entry.id) && !isDirectMediaId(entry.id)) {
          selected.add(entry.id);
        }
      }
      const removed: MediaEntry[] | undefined = await this.commitEntriesRemoval(selected);
      if (removed === undefined) {
        result.error = 'save';
        return result;
      }
      result.cleanupPending = await this.finishEntriesRemoval(removed, true);
      return result;
    });
  }

  private async commitEntriesRemoval(ids: Set<string>): Promise<MediaEntry[] | undefined> {
    if (ids.size === 0) {
      return [];
    }
    const changes: LibraryData = this.stageLibrary();
    const stamp: number = Date.now();
    const removed: MediaEntry[] = this.detachEntries(changes, ids, stamp);
    if (removed.length === 0) {
      return [];
    }
    for (const entry of removed) {
      this.retireLegacyThumbnail(changes, entry);
      if (entry.playbackAlias.length > 0) {
        this.playlistCleanupNeeded = true;
      }
    }
    if (this.usePlaylistRemovalJournal) {
      return await this.commitJournaledRemoval(changes, removed, stamp) ? removed : undefined;
    }
    if (!(await this.tryWriteData(changes))) {
      return undefined;
    }
    this.data.thumbnailCleanup = changes.thumbnailCleanup;
    return this.detachEntries(this.data, ids, stamp);
  }

  private async commitJournaledRemoval(changes: LibraryData, removed: MediaEntry[], stamp: number): Promise<boolean> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || !this.playlistRemovalReady) {
      return false;
    }
    this.playlistRemovalReady = false;
    let repository: PlaylistLockRepository | undefined;
    try {
      const previous: Uint8Array = await this.readLibraryBytes(this.libraryPath);
      const beforeDigest: string = this.libraryDigest(previous);
      if (beforeDigest !== this.confirmedLibraryDigest) {
        return false;
      }
      const next: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(changes));
      const afterDigest: string = this.libraryDigest(next);
      const ids: string[] = removed.map((entry: MediaEntry): string => entry.id);
      repository = await PlaylistLockRepository.open(context);
      let intent: PlaylistMediaRemovalResult | PlaylistLockResult =
        await repository.prepareMediaRemoval(beforeDigest, afterDigest, ids, stamp);
      if (intent === PlaylistLockResult.UNCERTAIN) {
        intent = await repository.prepareMediaRemoval(beforeDigest, afterDigest, ids, stamp);
      }
      if (intent !== PlaylistMediaRemovalResult.PREPARED) {
        return false;
      }
      await this.replaceConfirmedPlaylistDocument(previous, next, (): boolean => true);
      // A write error may arrive after replacement. Use the actual primary document to decide.
      const observed: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
      if (observed !== beforeDigest && observed !== afterDigest) {
        return false;
      }
      let settlement: PlaylistMediaRemovalResult | PlaylistLockResult = await repository.settleMediaRemoval(observed);
      if (settlement === PlaylistLockResult.UNCERTAIN) {
        settlement = await repository.settleMediaRemoval(observed);
      }
      if (settlement !== PlaylistMediaRemovalResult.APPLIED && settlement !== PlaylistMediaRemovalResult.DISCARDED &&
        settlement !== PlaylistMediaRemovalResult.NONE) {
        return false;
      }
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult =
        await repository.readImportedPlaylists((): Playlist => new Playlist());
      if (!(snapshot instanceof ImportedPlaylistSnapshot)) {
        return false;
      }
      this.confirmedLibraryDigest = observed;
      this.importedPlaylistSnapshot = snapshot;
      if (observed === afterDigest) {
        if (this.playlistCleanupNeeded) {
          await this.cleanPlaylistAssets(changes);
        }
        this.data.thumbnailCleanup = changes.thumbnailCleanup;
        this.detachEntries(this.data, new Set<string>(ids), stamp);
      }
      this.playlistRemovalReady = true;
      return observed === afterDigest;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'media removal could not confirm the committed document and playlist state');
      return false;
    } finally {
      if (repository !== undefined) {
        try {
          await repository.close();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'media removal store close failed');
        }
      }
      if (!this.playlistRemovalReady) {
        this.notify();
      }
    }
  }

  private async replaceConfirmedPlaylistDocument(previous: Uint8Array | undefined, next: Uint8Array,
    active: () => boolean): Promise<void> {
    const temporary: string = this.libraryPath + '.tmp';
    const backup: string = this.libraryPath + '.bak';
    const backupTemporary: string = backup + '.tmp';
    try {
      await this.writeLibraryTemporary(temporary, next);
      if (previous !== undefined) {
        await this.writeLibraryTemporary(backupTemporary, previous);
        await fs.rename(backupTemporary, backup);
      }
      // Leave the primary in place until the atomic replacement can commit.
      if (active()) {
        await fs.rename(temporary, this.libraryPath);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'playlist document replacement failed');
    } finally {
      await this.discardTemporary(temporary);
      await this.discardTemporary(backupTemporary);
    }
  }

  private detachEntries(data: LibraryData, ids: Set<string>, stamp: number): MediaEntry[] {
    const removed: MediaEntry[] = data.items.filter((entry: MediaEntry) => ids.has(entry.id));
    data.items = data.items.filter((entry: MediaEntry) => !ids.has(entry.id));
    data.playlists = data.playlists.map((playlist: Playlist): Playlist => {
      const kept: string[] = playlist.itemIds.filter((id: string) => !ids.has(id));
      if (kept.length === playlist.itemIds.length) {
        return playlist;
      }
      const updated: Playlist = clonePlaylist(playlist);
      updated.itemIds = kept;
      updated.updatedAt = stamp;
      return updated;
    });
    data.collections = data.collections.map((collection: Collection): Collection => {
      const kept: string[] = collection.itemIds.filter((id: string) => !ids.has(id));
      if (kept.length === collection.itemIds.length) {
        return collection;
      }
      const updated: Collection = cloneCollection(collection);
      updated.itemIds = kept;
      updated.updatedAt = stamp;
      return updated;
    });
    return removed;
  }

  private scheduleFileCleanup(entries: MediaEntry[], mediaCopies: boolean): void {
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      if (mediaCopies && pathInside(entry.sandboxPath, this.mediaDir)) {
        this.pendingFileCleanup.add(entry.sandboxPath);
      }
      if (this.isGeneratedThumbnail(entry.thumbPath, entry.id)) {
        this.pendingFileCleanup.add(entry.thumbPath);
      }
      if (pathInside(entry.posterPath, this.coverDir)) {
        this.pendingFileCleanup.add(entry.posterPath);
      }
    }
  }

  private async finishEntriesRemoval(entries: MediaEntry[], mediaCopies: boolean): Promise<boolean> {
    const pendingBefore: number = this.pendingFileCleanup.size;
    this.scheduleFileCleanup(entries, mediaCopies);
    await this.cleanPendingFiles();
    // Download reconciliation needs the final file state as well as the committed library state.
    if (entries.length > 0 || this.pendingFileCleanup.size < pendingBefore) {
      this.notify();
    }
    return this.pendingFileCleanup.size > 0;
  }

  private async cleanPendingFiles(): Promise<void> {
    if (this.pendingFileCleanup.size === 0) {
      return;
    }
    const referenced: Set<string> = new Set<string>();
    for (let i = 0; i < this.data.items.length; i++) {
      const entry: MediaEntry = this.data.items[i];
      referenced.add(entry.sandboxPath);
      referenced.add(entry.thumbPath);
      referenced.add(entry.posterPath);
    }
    const pending: string[] = Array.from(this.pendingFileCleanup);
    const removed: Set<string> = new Set<string>();
    for (let i = 0; i < pending.length; i++) {
      const path: string = pending[i];
      if (!referenced.has(path)) {
        try {
          await fs.unlink(path);
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          if (e.code !== 13900002) {
            hilog.warn(DOMAIN, TAG, 'delete library file failed code=%{public}d', e.code ?? 0);
            continue;
          }
        }
      }
      this.pendingFileCleanup.delete(path);
      if (!referenced.has(path)) {
        removed.add(path);
      }
    }
    this.forgetThumbnailCleanup(removed);
  }

  createPlaylist(name: string, mediaIds: string[] = [], active: () => boolean = (): boolean => true):
    Promise<PlaylistCreateResult | undefined> {
    const cleanName: string = name.trim();
    const requested: string[] = mediaIds.slice();
    return this.enqueueWrite<PlaylistCreateResult | undefined>(async (): Promise<PlaylistCreateResult | undefined> => {
      if (cleanName.length === 0 || this.writeBlocker().length > 0 || !active()) {
        return undefined;
      }
      const members: string[] = this.availablePlaylistMembers(requested);
      if (this.usePlaylistRemovalJournal) {
        const key: string = JSON.stringify(['create', cleanName, requested]);
        const result: PublicPlaylistCommit | undefined = await this.writeRetryablePublicPlaylist(key, members,
          active, (repository: PlaylistLockRepository, request: PlaylistWriteRetry):
            Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repository.createPublicPlaylist(cleanName, request.members, (): Playlist => new Playlist(), active,
              request.operationId));
        if (result === undefined) {
          return undefined;
        }
        const created: Playlist | undefined = this.findPlaylist(result.playlistId);
        return created === undefined ? undefined : new PlaylistCreateResult(created, result.added);
      }
      const created: Playlist = this.newPlaylist(cleanName);
      created.itemIds = members;
      const saved: boolean = await this.commitLegacyPlaylistRows([created, ...this.data.playlists]);
      return saved ? new PlaylistCreateResult(clonePlaylist(created), members.length) : undefined;
    });
  }

  canImportPlaylistEntry(entry: MediaEntry): boolean {
    return entry.id.length > 0 && canUseInPlaylistFile(entry) &&
      (entry.mediaType === MediaType.VIDEO || entry.mediaType === MediaType.AUDIO) &&
      (isDirectMediaId(entry.id) || pathInside(entry.sandboxPath, this.mediaDir));
  }

  commitImportedPlaylist(name: string, ids: string[],
    isActive: () => boolean = (): boolean => true, links: PlaylistLinkDraft[] = []): Promise<PlaylistImportCommit> {
    const cleanName: string = name.trim();
    const requested: string[] = Array.from(new Set<string>(ids));
    const linkDrafts: Map<string, PlaylistLinkDraft> = new Map<string, PlaylistLinkDraft>();
    for (const link of links) {
      linkDrafts.set(link.id, link);
    }
    return this.enqueueWrite<PlaylistImportCommit>(async (): Promise<PlaylistImportCommit> => {
      const result: PlaylistImportCommit = new PlaylistImportCommit();
      result.error = this.writeBlocker();
      if (result.error.length > 0) {
        return result;
      }
      if (!isActive()) {
        result.error = 'cancelled';
        return result;
      }
      if (requested.length === 0 || cleanName.length === 0) {
        result.error = 'empty';
        return result;
      }
      if (this.usePlaylistRemovalJournal && linkDrafts.size > 0 && this.confirmedLibraryDigest === undefined &&
        !await this.tryWriteData(this.data)) {
        result.error = 'save';
        return result;
      }
      const available: Map<string, string> = new Map<string, string>();
      for (let i = 0; i < this.data.items.length; i++) {
        const item: MediaEntry = this.data.items[i];
        if (this.canImportPlaylistEntry(item)) {
          available.set(item.id, item.sandboxPath);
        }
      }
      const checked: Map<string, string> = new Map<string, string>();
      for (let start = 0; start < requested.length; start += PLAYLIST_STAT_BATCH) {
        const batch: string[] = requested.slice(start, start + PLAYLIST_STAT_BATCH);
        const paths: (string | undefined)[] = await Promise.all(batch.map(async (id: string): Promise<string | undefined> => {
          const path: string | undefined = available.get(id);
          return path !== undefined && await this.isPlaylistMediaFile(path) ? path : undefined;
        }));
        for (let i = 0; i < batch.length; i++) {
          const path: string | undefined = paths[i];
          if (path !== undefined) {
            checked.set(batch[i], path);
          }
        }
        if (this.exclusive) {
          result.error = 'busy';
          return result;
        }
        if (!isActive()) {
          result.error = 'cancelled';
          return result;
        }
      }
      const byAlias: Map<string, MediaEntry> = new Map<string, MediaEntry>();
      if (linkDrafts.size > 0) {
        for (const item of this.data.items) {
          const alias: string = item.playbackAlias;
          if (alias.length > 0 && !byAlias.has(alias)) {
            byAlias.set(alias, item);
          }
        }
      }
      const added: MediaEntry[] = [];
      const saved: Map<string, MediaEntry> = new Map<string, MediaEntry>();
      const attempted: Set<string> = new Set<string>();
      for (const id of requested) {
        const draft: PlaylistLinkDraft | undefined = linkDrafts.get(id);
        if (draft === undefined || !playlistUrlFitsStorage(draft.target)) {
          continue;
        }
        const link: PlaylistUrl | undefined = parsePlaylistUrl(draft.target);
        if (link?.secure !== true) {
          continue;
        }
        const existing: MediaEntry | undefined = byAlias.get(link.alias);
        if (existing?.missing === true) {
          continue;
        }
        attempted.add(link.alias);
        let credentialSaved: boolean = true;
        try {
          await CredentialStore.instance().ensurePlaylistUrl(link.alias, draft.target);
        } catch (err) {
          result.credentialFailures++;
          credentialSaved = false;
        }
        if (this.exclusive || !isActive()) {
          await this.cleanPlaylistAssets(this.data, attempted);
          result.error = this.exclusive ? 'busy' : 'cancelled';
          return result;
        }
        if (!credentialSaved) {
          continue;
        }
        if (existing !== undefined) {
          saved.set(id, existing);
          continue;
        }
        const entry: MediaEntry = new MediaEntry();
        entry.id = 'https-' + util.generateRandomUUID(false);
        entry.title = link.title;
        entry.fileName = link.title;
        entry.playbackAlias = link.alias;
        entry.mediaType = draft.audio ? MediaType.AUDIO : MediaType.VIDEO;
        entry.dateAdded = Date.now();
        entry.thumbnailState = ThumbnailState.UNAVAILABLE;
        byAlias.set(link.alias, entry);
        added.push(entry);
        saved.set(id, entry);
      }
      const current: Map<string, MediaEntry> = new Map<string, MediaEntry>();
      for (const item of this.data.items) {
        current.set(item.id, item);
      }
      const matched: Set<string> = new Set<string>();
      for (const id of requested) {
        if (linkDrafts.has(id)) {
          const entry: MediaEntry | undefined = saved.get(id);
          if (entry === undefined || entry.missing) {
            result.unavailableIds.push(id);
          } else {
            matched.add(entry.id);
          }
          continue;
        }
        const item: MediaEntry | undefined = current.get(id);
        if (item !== undefined && this.canImportPlaylistEntry(item) && checked.get(id) === item.sandboxPath) {
          matched.add(id);
        } else {
          result.unavailableIds.push(id);
        }
      }
      if (matched.size === 0) {
        if (attempted.size > 0) {
          await this.cleanPlaylistAssets(this.data, attempted);
        }
        result.error = 'empty';
        return result;
      }
      const playlist: Playlist = this.newPlaylist(cleanName);
      playlist.itemIds = Array.from(matched);
      const changes: LibraryData = this.stageLibrary();
      changes.items = added.concat(changes.items);
      if (!this.usePlaylistRemovalJournal) {
        changes.playlists = [playlist].concat(changes.playlists);
      }
      const currentImport = (): boolean => !this.exclusive && isActive();
      const committed: boolean = this.usePlaylistRemovalJournal ?
        await this.commitAuthoritativePlaylistImport(playlist, changes, added, currentImport) :
        await this.tryWriteData(changes);
      if (committed) {
        if (!this.usePlaylistRemovalJournal) {
          // A pending progress or favorite save may have updated the live data during I/O.
          this.data.items = added.concat(this.data.items);
          this.data.playlists.unshift(playlist);
        }
        result.added = matched.size;
      } else {
        result.error = this.usePlaylistRemovalJournal && this.isReady() && !currentImport() ?
          (this.exclusive ? 'busy' : 'cancelled') : 'save';
      }
      if ((!this.usePlaylistRemovalJournal || this.isReady()) && attempted.size > 0 &&
        (result.error.length > 0 || result.credentialFailures > 0)) {
        await this.cleanPlaylistAssets(this.data, attempted);
      }
      this.notify();
      return result;
    });
  }

  private async commitAuthoritativePlaylistImport(playlist: Playlist, changes: LibraryData, added: MediaEntry[],
    active: () => boolean): Promise<boolean> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || !this.playlistRemovalReady || !active()) {
      return false;
    }
    this.playlistRemovalReady = false;
    let repository: PlaylistLockRepository | undefined;
    try {
      repository = await PlaylistLockRepository.open(context);
      const create = (): Playlist => new Playlist();
      if (added.length === 0) {
        const output: PublicPlaylistCommit | PlaylistLockResult =
          await repository.createImportedPublicPlaylist(playlist, create, active);
        const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = output instanceof PublicPlaylistCommit ?
          output.snapshot : await repository.readImportedPlaylists(create);
        if (!(snapshot instanceof ImportedPlaylistSnapshot)) {
          return false;
        }
        this.publishImportedPlaylistSnapshot(snapshot);
        return (output instanceof PublicPlaylistCommit || output === PlaylistLockResult.UNCERTAIN) &&
          this.containsImportedPlaylist(snapshot, playlist);
      }
      const previous: Uint8Array = await this.readLibraryBytes(this.libraryPath);
      const before: string = this.libraryDigest(previous);
      if (before !== this.confirmedLibraryDigest) {
        return false;
      }
      const next: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(changes));
      const after: string = this.libraryDigest(next);
      let intent: PlaylistLinkedImportResult | PlaylistLockResult =
        await repository.prepareLinkedImport(before, after, playlist, active);
      if (intent === PlaylistLockResult.UNCERTAIN) {
        intent = await repository.prepareLinkedImport(before, after, playlist, active);
        if (intent === PlaylistLockResult.DENIED) {
          // A cancelled retry can follow a successful intent commit with a lost acknowledgement.
          const primary: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
          if (primary !== before) {
            return false;
          }
          const settled: PlaylistLinkedImportResult | PlaylistLockResult =
            await repository.settleLinkedImport(primary, playlist.id);
          if (settled !== PlaylistLinkedImportResult.DISCARDED && settled !== PlaylistLinkedImportResult.NONE) {
            return false;
          }
        }
      }
      if (intent === PlaylistLinkedImportResult.PREPARED) {
        await this.replaceConfirmedPlaylistDocument(previous, next, active);
      } else if (intent !== PlaylistLockResult.DENIED && intent !== PlaylistLockResult.FAILED &&
        intent !== PlaylistLockResult.CONFLICT) {
        return false;
      }
      const observed: string = this.libraryDigest(await this.readLibraryBytes(this.libraryPath));
      if (observed !== before && observed !== after) {
        return false;
      }
      if (intent === PlaylistLinkedImportResult.PREPARED) {
        let settled: PlaylistLinkedImportResult | PlaylistLockResult =
          await repository.settleLinkedImport(observed, playlist.id);
        if (settled === PlaylistLockResult.UNCERTAIN) {
          settled = await repository.settleLinkedImport(observed, playlist.id);
        }
        if (settled !== PlaylistLinkedImportResult.APPLIED && settled !== PlaylistLinkedImportResult.DISCARDED &&
          settled !== PlaylistLinkedImportResult.NONE) {
          return false;
        }
      }
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = await repository.readImportedPlaylists(create);
      if (snapshot instanceof ImportedPlaylistSnapshot) {
        const applied: boolean = observed === after;
        if (applied && !this.containsImportedPlaylist(snapshot, playlist)) {
          return false;
        }
        if (applied) {
          this.data.items = added.concat(this.data.items);
        }
        this.confirmedLibraryDigest = observed;
        this.publishImportedPlaylistSnapshot(snapshot);
        return applied;
      }
      return false;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'playlist import could not confirm the committed document and playlist state');
      return false;
    } finally {
      if (repository !== undefined) {
        try {
          await repository.close();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'playlist import store close failed');
        }
      }
    }
  }

  private publishImportedPlaylistSnapshot(snapshot: ImportedPlaylistSnapshot): void {
    this.importedPlaylistSnapshot = snapshot;
    this.playlistRemovalReady = true;
  }

  private containsImportedPlaylist(snapshot: ImportedPlaylistSnapshot, expected: Playlist): boolean {
    return snapshot.playlists.some((row: Playlist): boolean => row.id === expected.id &&
      row.createdAt === expected.createdAt && row.itemIds.length === expected.itemIds.length &&
      row.itemIds.every((id: string, index: number): boolean => id === expected.itemIds[index]));
  }

  private async isPlaylistMediaFile(path: string): Promise<boolean> {
    try {
      return (await fs.lstat(path)).isFile();
    } catch (err) {
      return false;
    }
  }

  private newPlaylist(name: string): Playlist {
    const playlist: Playlist = new Playlist();
    playlist.id = 'p' + util.generateRandomUUID(false);
    playlist.name = this.uniquePlaylistName(name);
    playlist.createdAt = Date.now();
    playlist.updatedAt = playlist.createdAt;
    return playlist;
  }

  private uniquePlaylistName(name: string): string {
    return this.uniquePlaylistNameExcept(name, '');
  }

  private uniquePlaylistNameExcept(name: string, exceptId: string): string {
    let candidate: string = name;
    let suffix: number = 2;
    while (this.hasPlaylistName(candidate, exceptId)) {
      candidate = name + ' (' + suffix + ')';
      suffix++;
    }
    return candidate;
  }

  private hasPlaylistName(name: string, exceptId: string): boolean {
    for (let i = 0; i < this.data.playlists.length; i++) {
      if (this.data.playlists[i].id !== exceptId && this.data.playlists[i].name === name) {
        return true;
      }
    }
    return false;
  }

  findPlaylist(id: string): Playlist | undefined {
    const playlist: Playlist | undefined =
      this.visibleSavedPlaylists().find((row: Playlist): boolean => row.id === id);
    return playlist === undefined ? undefined : clonePlaylist(playlist);
  }

  setItemCompletionBehavior(expected: MediaEntry, behavior: CompletionBehavior | undefined,
    active: () => boolean): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || !active()) {
        return false;
      }
      const index: number = this.data.items.findIndex((entry: MediaEntry): boolean => entry.id === expected.id);
      const entry: MediaEntry | undefined = this.data.items[index];
      if (entry === undefined || entry.missing || entry.sandboxPath !== expected.sandboxPath ||
        entry.playbackAlias !== expected.playbackAlias || entry.fingerprint !== expected.fingerprint ||
        (behavior !== undefined && normalizeCompletionOverride(behavior) === undefined)) {
        return false;
      }
      if (entry.completionBehavior === behavior) {
        return true;
      }
      const changes: LibraryData = this.stageLibrary();
      const replacement: MediaEntry = cloneEntry(entry);
      replacement.completionBehavior = behavior;
      changes.items[index] = replacement;
      if (!(await this.tryWriteData(changes)) || !this.data.items.includes(entry)) {
        return false;
      }
      entry.completionBehavior = behavior;
      this.notify();
      return true;
    });
  }

  setPlaylistCompletionBehavior(id: string, behavior: CompletionBehavior | undefined,
    active: () => boolean): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || !active() ||
        (behavior !== undefined && normalizeCompletionOverride(behavior) === undefined)) {
        return false;
      }
      if (this.usePlaylistRemovalJournal) {
        const result: PublicPlaylistCommit | PlaylistLockResult = await this.writePublicPlaylist(active,
          (repo: PlaylistLockRepository):
          Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repo.setPublicPlaylistCompletionBehavior(id, behavior, (): Playlist => new Playlist(), active));
        return result instanceof PublicPlaylistCommit;
      }
      const list: Playlist | undefined = this.findPlaylist(id);
      if (list === undefined) {
        return false;
      }
      if (list.completionBehavior === behavior) {
        return true;
      }
      list.completionBehavior = behavior;
      return this.commitLegacyPlaylistEdit(list);
    });
  }

  renamePlaylist(id: string, name: string, active: () => boolean = (): boolean => true): Promise<Playlist | undefined> {
    const cleanName: string = name.trim();
    return this.enqueueWrite<Playlist | undefined>(async (): Promise<Playlist | undefined> => {
      if (cleanName.length === 0 || this.writeBlocker().length > 0 || !active()) {
        return undefined;
      }
      if (this.usePlaylistRemovalJournal) {
        const result: PublicPlaylistCommit | PlaylistLockResult = await this.writePublicPlaylist(active,
          (repo: PlaylistLockRepository): Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repo.renamePublicPlaylist(id, cleanName, (): Playlist => new Playlist(), active));
        return result instanceof PublicPlaylistCommit ? this.findPlaylist(id) : undefined;
      }
      const list: Playlist | undefined = this.findPlaylist(id);
      if (list === undefined) {
        return undefined;
      }
      list.name = this.uniquePlaylistNameExcept(cleanName, id);
      list.updatedAt = Date.now();
      return await this.commitLegacyPlaylistEdit(list) ? list : undefined;
    });
  }

  deletePlaylist(id: string, active: () => boolean = (): boolean => true): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || !active()) {
        return false;
      }
      if (this.usePlaylistRemovalJournal) {
        const result: PublicPlaylistCommit | PlaylistLockResult = await this.writePublicPlaylist(active,
          (repo: PlaylistLockRepository): Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repo.deletePublicPlaylist(id, (): Playlist => new Playlist(), active));
        return result instanceof PublicPlaylistCommit;
      }
      const kept: Playlist[] = this.data.playlists.filter((row: Playlist): boolean => row.id !== id);
      return kept.length !== this.data.playlists.length && await this.commitLegacyPlaylistRows(kept);
    });
  }

  addToPlaylist(playlistId: string, mediaIds: string[], active: () => boolean = (): boolean => true):
    Promise<number | undefined> {
    const requested: string[] = mediaIds.slice();
    return this.enqueueWrite<number | undefined>(async (): Promise<number | undefined> => {
      if (this.writeBlocker().length > 0 || !active()) {
        return undefined;
      }
      const members: string[] = this.availablePlaylistMembers(requested);
      if (this.usePlaylistRemovalJournal) {
        const result: PublicPlaylistCommit | PlaylistLockResult = await this.writePublicPlaylist(active,
          (repo: PlaylistLockRepository): Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repo.addToPublicPlaylist(playlistId, members, (): Playlist => new Playlist(), active));
        return result instanceof PublicPlaylistCommit ? result.added : undefined;
      }
      const list: Playlist | undefined = this.findPlaylist(playlistId);
      if (list === undefined) {
        return undefined;
      }
      const added: string[] = members.filter((id: string): boolean => !list.itemIds.includes(id));
      if (added.length === 0) {
        return 0;
      }
      list.itemIds = list.itemIds.concat(added);
      list.updatedAt = Date.now();
      return await this.commitLegacyPlaylistEdit(list) ? added.length : undefined;
    });
  }

  removeFromPlaylist(playlistId: string, mediaId: string, active: () => boolean = (): boolean => true): Promise<boolean> {
    return this.enqueueWrite<boolean>(async (): Promise<boolean> => {
      if (this.writeBlocker().length > 0 || !active()) {
        return false;
      }
      if (this.usePlaylistRemovalJournal) {
        const key: string = JSON.stringify(['remove', playlistId, mediaId]);
        return await this.writeRetryablePublicPlaylist(key, [], active,
          (repo: PlaylistLockRepository, request: PlaylistWriteRetry): Promise<PublicPlaylistCommit | PlaylistLockResult> =>
            repo.removeFromPublicPlaylist(playlistId, mediaId, (): Playlist => new Playlist(), active,
              request.operationId)) !== undefined;
      }
      const list: Playlist | undefined = this.findPlaylist(playlistId);
      if (list === undefined) {
        return false;
      }
      const index: number = list.itemIds.indexOf(mediaId);
      if (index < 0) {
        return true;
      }
      list.itemIds.splice(index, 1);
      list.updatedAt = Date.now();
      return this.commitLegacyPlaylistEdit(list);
    });
  }

  private availablePlaylistMembers(requested: string[]): string[] {
    const present: Set<string> = new Set<string>();
    for (const item of this.data.items) {
      present.add(item.id);
    }
    return Array.from(new Set<string>(requested)).filter((id: string): boolean => present.has(id));
  }

  private commitLegacyPlaylistEdit(list: Playlist): Promise<boolean> {
    return this.commitLegacyPlaylistRows(this.data.playlists.map((row: Playlist): Playlist =>
      row.id === list.id ? list : row));
  }

  private async commitLegacyPlaylistRows(playlists: Playlist[]): Promise<boolean> {
    const changes: LibraryData = this.stageLibrary();
    changes.playlists = playlists;
    if (!(await this.tryWriteData(changes))) {
      return false;
    }
    this.data.playlists = playlists;
    this.notify();
    return true;
  }

  private async writePublicPlaylist(active: () => boolean,
    write: (repository: PlaylistLockRepository) => Promise<PublicPlaylistCommit | PlaylistLockResult>,
    replayUncertain: boolean = false): Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || !active()) {
      return PlaylistLockResult.DENIED;
    }
    let repo: PlaylistLockRepository | undefined;
    try {
      repo = await PlaylistLockRepository.open(context);
      let result: PublicPlaylistCommit | PlaylistLockResult = await write(repo);
      if (replayUncertain && result === PlaylistLockResult.UNCERTAIN && active()) {
        const replay: PublicPlaylistCommit | PlaylistLockResult = await write(repo);
        if (replay instanceof PublicPlaylistCommit) {
          result = replay;
        }
      }
      if (result instanceof PublicPlaylistCommit) {
        this.publishImportedPlaylistSnapshot(result.snapshot);
        this.notify();
      } else if (result !== PlaylistLockResult.DENIED || active()) {
        const current: ImportedPlaylistSnapshot | PlaylistLockResult =
          await repo.readImportedPlaylists((): Playlist => new Playlist());
        if (current instanceof ImportedPlaylistSnapshot) {
          this.publishImportedPlaylistSnapshot(current);
        } else {
          this.playlistRemovalReady = false;
        }
        this.notify();
      }
      return result;
    } catch (err) {
      this.playlistRemovalReady = false;
      this.notify();
      hilog.warn(DOMAIN, TAG, 'public playlist commit could not be confirmed');
      return PlaylistLockResult.UNCERTAIN;
    } finally {
      if (repo !== undefined) {
        try {
          await repo.close();
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'public playlist store close failed');
        }
      }
    }
  }

  private async writeRetryablePublicPlaylist(key: string, members: string[], active: () => boolean,
    write: (repo: PlaylistLockRepository, request: PlaylistWriteRetry) =>
      Promise<PublicPlaylistCommit | PlaylistLockResult>): Promise<PublicPlaylistCommit | undefined> {
    const retained: PlaylistWriteRetry | undefined = this.playlistWriteRetries.get(key);
    if (retained !== undefined && JSON.stringify(retained.members) !== JSON.stringify(members)) {
      return undefined;
    }
    const request: PlaylistWriteRetry = retained ?? new PlaylistWriteRetry(members);
    const result: PublicPlaylistCommit | PlaylistLockResult = await this.writePublicPlaylist(active,
      (repo: PlaylistLockRepository): Promise<PublicPlaylistCommit | PlaylistLockResult> => write(repo, request), true);
    if (result instanceof PublicPlaylistCommit) {
      this.playlistWriteRetries.delete(key);
      return result;
    }
    if (retained !== undefined || result === PlaylistLockResult.UNCERTAIN) {
      this.playlistWriteRetries.set(key, request);
    }
    return undefined;
  }

  /**
   * L-10 collections: names are trimmed, capped at 50 chars and unique.
   * Validation, mutation, disk write and rollback run inside the repository
   * write chain (executeCollectionOp), so a failed write never leaves a
   * mutation that another queued save could persist.
   */
  async createCollection(name: string): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    const cleanName: string = name.trim().substring(0, MAX_COLLECTION_NAME);
    let created: Collection | undefined = undefined;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      if (cleanName.length === 0) {
        result.error = 'empty';
        return false;
      }
      if (this.data.collections.length >= MAX_COLLECTIONS) {
        result.error = 'limit';
        return false;
      }
      if (this.hasCollectionName(cleanName, '')) {
        result.error = 'duplicate';
        return false;
      }
      const collection: Collection = new Collection();
      collection.id = this.newCollectionId();
      collection.name = cleanName;
      collection.createdAt = Date.now();
      collection.updatedAt = collection.createdAt;
      collection.itemIds = [];
      this.data.collections.unshift(collection);
      created = collection;
      return true;
    }, (): void => {
      if (created !== undefined) {
        const index: number = this.collectionIndex(created.id);
        if (index >= 0) {
          this.data.collections.splice(index, 1);
        }
      }
    });
    if (outcome.ok && created !== undefined) {
      outcome.collection = cloneCollection(created);
    }
    return outcome;
  }

  private newCollectionId(): string {
    let id: string = 'c' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    while (this.findCollection(id) !== undefined) {
      id = 'c' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    }
    return id;
  }

  private hasCollectionName(name: string, exceptId: string): boolean {
    for (let i = 0; i < this.data.collections.length; i++) {
      if (this.data.collections[i].id !== exceptId && this.data.collections[i].name === name) {
        return true;
      }
    }
    return false;
  }

  private collectionIndex(id: string): number {
    for (let i = 0; i < this.data.collections.length; i++) {
      if (this.data.collections[i].id === id) {
        return i;
      }
    }
    return -1;
  }

  async renameCollection(id: string, name: string): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    const cleanName: string = name.trim().substring(0, MAX_COLLECTION_NAME);
    let snapshot: Collection | undefined = undefined;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      if (cleanName.length === 0) {
        result.error = 'empty';
        return false;
      }
      const index: number = this.collectionIndex(id);
      if (index < 0) {
        result.error = 'missing';
        return false;
      }
      if (this.hasCollectionName(cleanName, id)) {
        result.error = 'duplicate';
        return false;
      }
      snapshot = cloneCollection(this.data.collections[index]);
      this.data.collections[index].name = cleanName;
      this.data.collections[index].updatedAt = Date.now();
      return true;
    }, (): void => {
      if (snapshot !== undefined) {
        const restored: Collection = snapshot;
        const index: number = this.collectionIndex(id);
        if (index >= 0) {
          this.data.collections[index] = restored;
        }
      }
    });
    if (outcome.ok) {
      const index: number = this.collectionIndex(id);
      if (index >= 0) {
        outcome.collection = cloneCollection(this.data.collections[index]);
      }
    }
    return outcome;
  }

  /** Deletes only the collection; media entries and other collections stay. */
  async deleteCollection(id: string): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    let snapshot: Collection | undefined = undefined;
    let removedAt: number = -1;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      const index: number = this.collectionIndex(id);
      if (index < 0) {
        result.error = 'missing';
        return false;
      }
      snapshot = cloneCollection(this.data.collections[index]);
      removedAt = index;
      this.data.collections.splice(index, 1);
      return true;
    }, (): void => {
      if (snapshot !== undefined) {
        const restored: Collection = snapshot;
        this.data.collections.splice(Math.min(Math.max(removedAt, 0),
          this.data.collections.length), 0, restored);
      }
    });
    return outcome;
  }

  /** Adds existing, non-duplicate ids in call order, up to the 10k cap. */
  async addToCollection(collectionId: string, mediaIds: string[]): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    let snapshot: Collection | undefined = undefined;
    let addedCount: number = 0;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      const index: number = this.collectionIndex(collectionId);
      if (index < 0) {
        result.error = 'missing';
        return false;
      }
      const collection: Collection = this.data.collections[index];
      snapshot = cloneCollection(collection);
      const existing: Set<string> = new Set<string>();
      for (let j = 0; j < collection.itemIds.length; j++) {
        existing.add(collection.itemIds[j]);
      }
      const known: Set<string> = new Set<string>();
      for (let j = 0; j < this.data.items.length; j++) {
        known.add(this.data.items[j].id);
      }
      let added: number = 0;
      for (let j = 0; j < mediaIds.length && collection.itemIds.length < MAX_COLLECTION_ITEMS; j++) {
        const mediaId: string = mediaIds[j];
        if (!existing.has(mediaId) && known.has(mediaId)) {
          collection.itemIds.push(mediaId);
          existing.add(mediaId);
          added++;
        }
      }
      addedCount = added;
      if (added === 0) {
        result.ok = true;
        result.collection = cloneCollection(collection);
        return false;
      }
      collection.updatedAt = Date.now();
      return true;
    }, (): void => {
      if (snapshot !== undefined) {
        const restored: Collection = snapshot;
        const index: number = this.collectionIndex(collectionId);
        if (index >= 0) {
          this.data.collections[index] = restored;
        }
      }
    });
    if (outcome.ok) {
      outcome.added = addedCount;
      const index: number = this.collectionIndex(collectionId);
      if (index >= 0) {
        outcome.collection = cloneCollection(this.data.collections[index]);
      }
    }
    return outcome;
  }

  async removeFromCollection(collectionId: string, mediaId: string): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    let snapshot: Collection | undefined = undefined;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      const index: number = this.collectionIndex(collectionId);
      if (index < 0) {
        result.error = 'missing';
        return false;
      }
      const collection: Collection = this.data.collections[index];
      const itemIndex: number = collection.itemIds.indexOf(mediaId);
      if (itemIndex < 0) {
        result.error = 'missing';
        return false;
      }
      snapshot = cloneCollection(collection);
      collection.itemIds.splice(itemIndex, 1);
      collection.updatedAt = Date.now();
      return true;
    }, (): void => {
      if (snapshot !== undefined) {
        const restored: Collection = snapshot;
        const index: number = this.collectionIndex(collectionId);
        if (index >= 0) {
          this.data.collections[index] = restored;
        }
      }
    });
    if (outcome.ok) {
      const index: number = this.collectionIndex(collectionId);
      if (index >= 0) {
        outcome.collection = cloneCollection(this.data.collections[index]);
      }
    }
    return outcome;
  }

  /**
   * Swaps two entries' positions. The UI passes adjacent *visible* entries,
   * so private/hidden gaps cannot make a move appear to do nothing.
   */
  async swapCollectionItems(collectionId: string, firstId: string,
    secondId: string): Promise<CollectionOpResult> {
    const result: CollectionOpResult = new CollectionOpResult();
    let snapshot: Collection | undefined = undefined;
    const outcome: CollectionOpResult = await this.executeCollectionOp(result, (): boolean => {
      if (firstId === secondId) {
        result.error = 'missing';
        return false;
      }
      const index: number = this.collectionIndex(collectionId);
      if (index < 0) {
        result.error = 'missing';
        return false;
      }
      const collection: Collection = this.data.collections[index];
      const first: number = collection.itemIds.indexOf(firstId);
      const second: number = collection.itemIds.indexOf(secondId);
      if (first < 0 || second < 0) {
        result.error = 'missing';
        return false;
      }
      snapshot = cloneCollection(collection);
      const swap: string = collection.itemIds[second];
      collection.itemIds[second] = collection.itemIds[first];
      collection.itemIds[first] = swap;
      collection.updatedAt = Date.now();
      return true;
    }, (): void => {
      if (snapshot !== undefined) {
        const restored: Collection = snapshot;
        const index: number = this.collectionIndex(collectionId);
        if (index >= 0) {
          this.data.collections[index] = restored;
        }
      }
    });
    if (outcome.ok) {
      const index: number = this.collectionIndex(collectionId);
      if (index >= 0) {
        outcome.collection = cloneCollection(this.data.collections[index]);
      }
    }
    return outcome;
  }



  mediaDirPath(): string {
    return this.mediaDir;
  }

  thumbDirPath(): string {
    return this.thumbDir;
  }

  coverDirPath(): string {
    return this.coverDir;
  }

  filesDirPath(): string {
    return this.filesDir;
  }

  contextValue(): common.UIAbilityContext | undefined {
    return this.context;
  }
}
