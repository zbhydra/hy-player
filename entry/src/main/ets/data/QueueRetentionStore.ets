import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { PlaylistOrder } from '../core/player/PlaylistShuffle';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';
import { LibraryRepository, MediaEntry } from './LibraryRepository';

const MAX_QUEUE_ITEMS: number = 10000;
const MAX_RECORD_BYTES: number = 860000;
const FILE_NOT_FOUND: number = 13900002;
const IO_BATCH_SIZE: number = 32;
const PLAYLIST_ORIGIN_ATTRIBUTE: string = 'user.hyplayer.retainedQueueOrigin';
const PLAYLIST_ORIGIN_VERSION: string = '1:';

enum QueueWriteResult {
  COMMITTED,
  FAILED,
  ORIGIN_UNAVAILABLE
}

export class RetainedQueue {
  revision: number = -1;
  foregroundSession: number = -1;
  consentEpoch: number = -1;
  ids: string[] = [];
  currentId: string = '';
  order: PlaylistOrder = PlaylistOrder.SEQUENTIAL;
  /** Saved playlist ID, an empty string for independent playback, or null for an unknown origin. */
  persistentPlaylistId: string | null = null;
  skipped: number = 0;
  corrupt: boolean = false;
}

class QueueRecord {
  version: number = 1;
  enabled: boolean = false;
  ids: string[] = [];
  currentId: string = '';
  order: PlaylistOrder = PlaylistOrder.SEQUENTIAL;
  skipped: number = 0;
}

class LocalQueueItem {
  readonly id: string;
  readonly path: string;
  readonly fingerprint: string;

  constructor(entry: MediaEntry) {
    this.id = entry.id;
    this.path = entry.sandboxPath;
    this.fingerprint = entry.fingerprint;
  }
}

export class RetainedQueueAvailability {
  private readonly sources: Map<string, LocalQueueItem>;
  readonly skipped: number;
  readonly corrupt: boolean;

  constructor(sources: Map<string, LocalQueueItem>, skipped: number, corrupt: boolean) {
    this.sources = sources;
    this.skipped = skipped;
    this.corrupt = corrupt;
  }

  get count(): number {
    return this.sources.size;
  }

  sameSource(id: string, previous: RetainedQueueAvailability | undefined): boolean {
    const source: LocalQueueItem | undefined = this.sources.get(id);
    const oldSource: LocalQueueItem | undefined = previous?.sources.get(id);
    return source !== undefined && oldSource?.path === source.path && oldSource.fingerprint === source.fingerprint;
  }

  matches(previous: RetainedQueueAvailability | undefined): boolean {
    if (previous === undefined || previous.count !== this.count || previous.skipped !== this.skipped ||
      previous.corrupt !== this.corrupt) {
      return false;
    }
    for (const id of this.sources.keys()) {
      if (!this.sameSource(id, previous)) {
        return false;
      }
    }
    return true;
  }
}

/** App-local queue state. Only stable IDs leave the library model. */
export class QueueRetentionStore {
  private static value: QueueRetentionStore = new QueueRetentionStore();

  static instance(): QueueRetentionStore {
    return QueueRetentionStore.value;
  }

  private path: string = '';
  private record: QueueRecord = new QueueRecord();
  private persistentPlaylistId: string | null = null;
  private corrupt: boolean = false;
  private owner: number = 0;
  private saveRevision: number = 0;
  private settingRevision: number = 0;
  private settingBusy: boolean = false;
  private revision: number = 0;
  private tail: Promise<void> = Promise.resolve();

  initSync(filesDir: string): void {
    if (this.path.length > 0 || filesDir.length === 0) {
      return;
    }
    this.path = filesDir + '/retained-queue.json';
    PrivacyConsentService.instance().onRevoked((): void => {
      this.saveRevision++;
      this.refreshScope();
    });
    try {
      const snapshot: fs.Stat = fs.statSync(this.path);
      if (snapshot.size <= 0 || snapshot.size > MAX_RECORD_BYTES) {
        throw new Error('queue snapshot size');
      }
      const raw: QueueRecord = JSON.parse(fs.readTextSync(this.path)) as QueueRecord;
      if (raw === null || Object.keys(raw).length !== 6 || raw.version !== 1 ||
        typeof raw.enabled !== 'boolean' || !Array.isArray(raw.ids) ||
        raw.ids.length > MAX_QUEUE_ITEMS || !raw.ids.every((id: string): boolean => this.validId(id)) ||
        new Set<string>(raw.ids).size !== raw.ids.length ||
        (raw.currentId !== '' && !raw.ids.includes(raw.currentId)) ||
        (raw.order !== PlaylistOrder.SEQUENTIAL && raw.order !== PlaylistOrder.SHUFFLE) ||
        !Number.isInteger(raw.skipped) || raw.skipped < 0 || raw.skipped > MAX_QUEUE_ITEMS ||
        (!raw.enabled && (raw.ids.length !== 0 || raw.skipped !== 0))) {
        throw new Error('queue snapshot format');
      }
      this.record = raw;
      this.persistentPlaylistId = raw.enabled ? this.readPlaylistSource(snapshot) : null;
    } catch (err) {
      if ((err as BusinessError).code !== FILE_NOT_FOUND) {
        this.corrupt = true;
        try {
          fs.unlinkSync(this.path);
        } catch (cleanupError) {
          // Unreadable or unavailable storage keeps the safe default.
        }
      }
    }
    this.publish();
  }

  get enabled(): boolean {
    return this.record.enabled && !this.settingBusy;
  }

  canResume(queue: RetainedQueue): boolean {
    return this.enabled && queue.revision === this.revision && this.hasScope(queue.foregroundSession, queue.consentEpoch);
  }

  refreshScope(): void {
    this.publish();
  }

  beginPlayer(): number {
    this.saveRevision++;
    return ++this.owner;
  }

  async setEnabled(enabled: boolean): Promise<boolean> {
    if (this.path.length === 0) {
      return false;
    }
    if (this.record.enabled === enabled && !this.settingBusy && !this.corrupt) {
      return true;
    }
    const revision: number = ++this.settingRevision;
    this.saveRevision++;
    this.settingBusy = true;
    const record: QueueRecord = new QueueRecord();
    record.enabled = enabled;
    const result: boolean = await this.enqueue(async (): Promise<boolean> => {
      return this.write(record, (): boolean => revision === this.settingRevision);
    });
    if (revision === this.settingRevision) {
      this.settingBusy = false;
      this.publish();
    }
    return result;
  }

  async save(owner: number, ids: string[], currentId: string, order: PlaylistOrder,
    persistentPlaylistId: string | null = ''): Promise<boolean> {
    const session: number = PrivacyLockService.instance().foregroundSession();
    const consent: number = PrivacyConsentService.instance().networkEpoch();
    if (!this.enabled || this.path.length === 0 || owner !== this.owner || session < 0) {
      return false;
    }
    const revision: number = ++this.saveRevision;
    const boundedIds: string[] = Array.from(new Set<string>(ids.slice(0, MAX_QUEUE_ITEMS)));
    const current = (): boolean => this.enabled && owner === this.owner && revision === this.saveRevision &&
      this.hasScope(session, consent);
    return this.enqueue(async (): Promise<boolean> => {
      for (let attempt: number = 0; attempt < 2 && current(); attempt++) {
        const items: LocalQueueItem[] = await this.validateFiles(boundedIds, current);
        const record: QueueRecord = new QueueRecord();
        record.enabled = true;
        record.ids = items.map((item: LocalQueueItem): string => item.id);
        record.currentId = record.ids.includes(currentId) ? currentId : record.ids[0] ?? '';
        record.order = order;
        record.skipped = boundedIds.length - items.length;
        let changed: boolean = false;
        const written: boolean = await this.write(record, (): boolean => {
          if (!current()) {
            return false;
          }
          changed = this.stillEligible(items).length !== items.length;
          return !changed;
        }, this.validPlaylistSource(persistentPlaylistId) ? persistentPlaylistId : null);
        if (!changed) {
          return written;
        }
      }
      return false;
    });
  }

  /** Library metadata for the visible summary. Playback still resolves current file access. */
  availability(): RetainedQueueAvailability {
    const sources: Map<string, LocalQueueItem> = new Map<string, LocalQueueItem>();
    if (!this.enabled) {
      return new RetainedQueueAvailability(sources, 0, this.corrupt);
    }
    const savedIds: Set<string> = new Set<string>(this.record.ids);
    if (savedIds.size > 0) {
      for (const entry of LibraryRepository.instance().rawItems()) {
        if (savedIds.has(entry.id) && this.isEligible(entry)) {
          sources.set(entry.id, new LocalQueueItem(entry));
        }
      }
    }
    return new RetainedQueueAvailability(sources, this.record.skipped + savedIds.size - sources.size, this.corrupt);
  }

  async restore(active: () => boolean): Promise<RetainedQueue | undefined> {
    const session: number = PrivacyLockService.instance().foregroundSession();
    const consent: number = PrivacyConsentService.instance().networkEpoch();
    const record: QueueRecord = this.record;
    const persistentPlaylistId: string | null = this.persistentPlaylistId;
    const revision: number = this.revision;
    const current = (): boolean => this.revision === revision && this.hasScope(session, consent) && active();
    if (!current()) {
      return undefined;
    }
    const result: RetainedQueue = new RetainedQueue();
    result.revision = revision;
    result.foregroundSession = session;
    result.consentEpoch = consent;
    result.corrupt = this.corrupt;
    if (!this.enabled) {
      return result;
    }
    const items: LocalQueueItem[] = await this.validateFiles(record.ids, current);
    if (!current() || !this.enabled) {
      return undefined;
    }
    result.ids = this.stillEligible(items).map((item: LocalQueueItem): string => item.id);
    result.currentId = result.ids.includes(record.currentId) ? record.currentId : result.ids[0] ?? '';
    result.order = record.order;
    result.persistentPlaylistId = persistentPlaylistId;
    result.skipped = record.skipped + record.ids.length - result.ids.length;
    return result;
  }

  isEligible(entry: MediaEntry): boolean {
    const root: string = LibraryRepository.instance().mediaDirPath();
    if (root.length === 0 || entry.privateItem || entry.missing || entry.playbackAlias.length !== 0 ||
      (entry.mediaType !== 'video' && entry.mediaType !== 'audio') || !this.validId(entry.id) ||
      !entry.sandboxPath.startsWith(root + '/')) {
      return false;
    }
    const relative: string = entry.sandboxPath.substring(root.length + 1);
    return relative.length > 0 && !relative.includes('\\') &&
      relative.split('/').every((part: string): boolean => part.length > 0 && part !== '.' && part !== '..');
  }

  private validId(id: string): boolean {
    return typeof id === 'string' && /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$/.test(id);
  }

  private validPlaylistSource(id: string | null): boolean {
    return id === null || id === '' || this.validId(id);
  }

  private readPlaylistSource(snapshot: fs.Stat): string | null {
    try {
      const origin: string = fs.getxattrSync(this.path, PLAYLIST_ORIGIN_ATTRIBUTE);
      const latest: fs.Stat = fs.statSync(this.path);
      if (!origin.startsWith(PLAYLIST_ORIGIN_VERSION) || snapshot.ino <= 0n || latest.ino !== snapshot.ino ||
        latest.size !== snapshot.size || latest.mtime !== snapshot.mtime || latest.ctime !== snapshot.ctime ||
        latest.mtimeNs !== snapshot.mtimeNs || latest.ctimeNs !== snapshot.ctimeNs) {
        return null;
      }
      const id: string = origin.substring(PLAYLIST_ORIGIN_VERSION.length);
      return this.validPlaylistSource(id) ? id : null;
    } catch (_err) {
      return null;
    }
  }

  private writePlaylistSource(path: string, id: string): boolean {
    const origin: string = PLAYLIST_ORIGIN_VERSION + id;
    try {
      fs.setxattrSync(path, PLAYLIST_ORIGIN_ATTRIBUTE, origin);
      return fs.getxattrSync(path, PLAYLIST_ORIGIN_ATTRIBUTE) === origin;
    } catch (_err) {
      return false;
    }
  }

  private hasScope(session: number, consent: number): boolean {
    return session >= 0 && PrivacyLockService.instance().foregroundSession() === session &&
      PrivacyConsentService.instance().networkEpoch() === consent;
  }

  private eligibleLibrary(): Map<string, MediaEntry> {
    const eligible: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of LibraryRepository.instance().rawItems()) {
      if (this.isEligible(entry)) {
        eligible.set(entry.id, entry);
      }
    }
    return eligible;
  }

  private stillEligible(items: LocalQueueItem[]): LocalQueueItem[] {
    if (items.length === 0) {
      return items;
    }
    const eligible: Map<string, MediaEntry> = this.eligibleLibrary();
    return items.filter((item: LocalQueueItem): boolean => {
      const entry: MediaEntry | undefined = eligible.get(item.id);
      return entry?.sandboxPath === item.path && entry.fingerprint === item.fingerprint;
    });
  }

  private async validateFiles(ids: string[], current: () => boolean): Promise<LocalQueueItem[]> {
    if (ids.length === 0) {
      return [];
    }
    const eligible: Map<string, MediaEntry> = this.eligibleLibrary();
    const found: LocalQueueItem[] = [];
    for (let i: number = 0; i < ids.length && current(); i += IO_BATCH_SIZE) {
      const reads: Promise<LocalQueueItem | undefined>[] = ids.slice(i, i + IO_BATCH_SIZE).map(
        (id: string): Promise<LocalQueueItem | undefined> => this.readableFile(eligible.get(id)));
      for (const item of await Promise.all(reads)) {
        if (item !== undefined) {
          found.push(item);
        }
      }
    }
    return current() ? this.stillEligible(found) : [];
  }

  private async readableFile(entry: MediaEntry | undefined): Promise<LocalQueueItem | undefined> {
    if (entry === undefined) {
      return undefined;
    }
    const item: LocalQueueItem = new LocalQueueItem(entry);
    try {
      if (await fs.access(item.path, fs.AccessModeType.READ, fs.AccessFlagType.LOCAL)) {
        const stat: fs.Stat = await fs.lstat(item.path);
        return stat.isFile() && stat.size > 0 ? item : undefined;
      }
    } catch (err) {
      return undefined;
    }
    return undefined;
  }

  private enqueue(job: () => Promise<boolean>): Promise<boolean> {
    const result: Promise<boolean> = this.tail.then(job).catch((): boolean => false);
    this.tail = result.then((): void => {});
    return result;
  }

  private async write(record: QueueRecord, current: () => boolean,
    playlistId: string | null = null): Promise<boolean> {
    if (playlistId !== null) {
      const result: QueueWriteResult = await this.writeSnapshot(record, current, playlistId);
      if (result !== QueueWriteResult.ORIGIN_UNAVAILABLE) {
        return result === QueueWriteResult.COMMITTED;
      }
    }
    return await this.writeSnapshot(record, current, null) === QueueWriteResult.COMMITTED;
  }

  private async writeSnapshot(record: QueueRecord, current: () => boolean,
    playlistId: string | null): Promise<QueueWriteResult> {
    if (!current()) {
      return QueueWriteResult.FAILED;
    }
    const tmp: string = this.path + (playlistId === null ? '.tmp' : '.origin.tmp');
    if (playlistId !== null) {
      // A previous run may have left a tagged file at this path.
      try {
        fs.unlinkSync(tmp);
      } catch (err) {
        if ((err as BusinessError).code !== FILE_NOT_FOUND) {
          return QueueWriteResult.ORIGIN_UNAVAILABLE;
        }
      }
    }
    let file: fs.File | undefined;
    try {
      const bytes: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(record));
      const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      if (playlistId === null) {
        file = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      } else {
        try {
          file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.NOFOLLOW);
        } catch (_err) {
          return QueueWriteResult.ORIGIN_UNAVAILABLE;
        }
      }
      if (await fs.write(file.fd, buffer) !== buffer.byteLength) {
        return QueueWriteResult.FAILED;
      }
      const originReady: boolean = playlistId === null || this.writePlaylistSource(tmp, playlistId);
      await fs.fsync(file.fd);
      await fs.close(file);
      file = undefined;
      if (!current()) {
        return QueueWriteResult.FAILED;
      }
      if (!originReady) {
        return QueueWriteResult.ORIGIN_UNAVAILABLE;
      }
      fs.renameSync(tmp, this.path);
      this.record = record;
      this.persistentPlaylistId = playlistId;
      this.corrupt = false;
      this.publish();
      return QueueWriteResult.COMMITTED;
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (err) {
          // The incomplete file remains outside the published snapshot.
        }
      }
      try {
        await fs.unlink(tmp);
      } catch (err) {
        // A committed temporary file moved to the snapshot path.
      }
    }
  }

  private publish(): void {
    AppStorage.setOrCreate('queue.retention.enabled', this.record.enabled);
    AppStorage.setOrCreate('queue.retention.revision', ++this.revision);
  }
}
