import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { systemDateTime } from '@kit.BasicServicesKit';
import type { Playlist } from '../../data/LibraryRepository';
import { CompletionBehavior, normalizeCompletionOverride } from '../../data/SettingsRepository';
import { PlaylistVerifierKey, PlaylistVerifierResult, PlaylistVerifierStore } from './PlaylistVerifierStore';
import { pinRetryDelayMs, PrivacyLockService } from './PrivacyLockService';

const STORE_NAME: string = 'playlist_lock.db';
const PLAYLIST_READ_GRANT_MS: number = 5 * 60 * 1000;
const STORE: relationalStore.StoreConfig = { name: STORE_NAME, securityLevel: relationalStore.SecurityLevel.S1 };
const READ_ONLY_STORE: relationalStore.StoreConfig = {
  name: STORE_NAME, securityLevel: relationalStore.SecurityLevel.S1, isReadOnly: true
};
const SELECT_POLICY: string = 'SELECT playlist_id, alias, enable_operation, phase, operation_id FROM lock_policy ';
const RETRY_POLICY: string = 'WHERE playlist_id = ? AND alias = ? AND enable_operation = ?';
const MEDIA_REMOVAL_TABLE: string = 'playlist_media_removal';
const LINKED_IMPORT_TABLE: string = 'playlist_linked_import';
const SELECT_LINKED_IMPORT: string = 'SELECT before_digest, after_digest, playlist_id, playlist_name, ' +
  'media_ids, created_at FROM playlist_linked_import WHERE singleton = 1';
const PENDING_DOCUMENT_WRITE: string = 'SELECT singleton FROM playlist_media_removal UNION ALL ' +
  'SELECT singleton FROM playlist_linked_import UNION ALL SELECT singleton FROM playlist_backup_restore';
const SELECT_MEDIA_REMOVAL: string =
  'SELECT before_digest, after_digest, media_ids, updated_at FROM playlist_media_removal WHERE singleton = 1';
const MEDIA_REMOVAL_BATCH: number = 200;
const BACKUP_RESTORE_TABLE: string = 'playlist_backup_restore';
const SELECT_BACKUP_RESTORE: string =
  'SELECT before_digest, after_digest, public_rows FROM playlist_backup_restore WHERE singleton = 1';
const PUBLIC_PLAYLIST_COLUMNS: string =
  'SELECT s.source_version, p.id, p.name, p.created_at, p.updated_at, p.completion_behavior, m.media_id';
const PUBLIC_PLAYLIST_ROWS: string =
  ' FROM playlist_import s LEFT JOIN saved_playlist p ON ' +
  'NOT EXISTS (SELECT 1 FROM lock_policy l WHERE l.playlist_id = p.id) ' +
  'LEFT JOIN saved_playlist_member m ON m.playlist_id = p.id WHERE s.singleton = 1 ORDER BY p.ordinal, m.position';
const SELECT_PUBLIC_PLAYLISTS: string =
  PUBLIC_PLAYLIST_COLUMNS + ', 0 AS journal_pending' + PUBLIC_PLAYLIST_ROWS;
const HAS_JOURNAL_TABLE: string = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?";
const SCHEMA: string[] = [
  'CREATE TABLE IF NOT EXISTS playlist_import (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), ' +
    'source_version INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS saved_playlist (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, ' +
    'ordinal INTEGER NOT NULL UNIQUE, created_at REAL NOT NULL, updated_at REAL NOT NULL, completion_behavior TEXT)',
  'CREATE TABLE IF NOT EXISTS saved_playlist_member (playlist_id TEXT NOT NULL REFERENCES saved_playlist(id), ' +
    'position INTEGER NOT NULL, media_id TEXT NOT NULL, PRIMARY KEY(playlist_id, position))',
  'CREATE TABLE IF NOT EXISTS lock_policy (playlist_id TEXT PRIMARY KEY NOT NULL REFERENCES saved_playlist(id), ' +
    'scope TEXT NOT NULL CHECK(scope = \'playlist\'), alias TEXT NOT NULL UNIQUE, enable_operation TEXT NOT NULL, ' +
    'phase TEXT NOT NULL CHECK(phase IN (\'enabling\', \'active\', \'unlocking\', \'deleting\')), ' +
    'operation_id TEXT NOT NULL)',
  'CREATE TABLE IF NOT EXISTS playlist_pin_retry (playlist_id TEXT NOT NULL, alias TEXT NOT NULL, ' +
    'enable_operation TEXT NOT NULL, fail_count INTEGER NOT NULL, retry_until INTEGER NOT NULL, ' +
    'PRIMARY KEY(playlist_id, alias, enable_operation))',
  'CREATE TABLE IF NOT EXISTS playlist_pin_setup (' +
    'playlist_id TEXT PRIMARY KEY NOT NULL REFERENCES saved_playlist(id) ON DELETE RESTRICT, ' +
    'alias TEXT NOT NULL UNIQUE, enable_operation TEXT NOT NULL UNIQUE)',
  'CREATE TABLE IF NOT EXISTS playlist_media_removal (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), ' +
    'before_digest TEXT NOT NULL, after_digest TEXT NOT NULL, media_ids TEXT NOT NULL, updated_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS playlist_linked_import (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), ' +
    'before_digest TEXT NOT NULL, after_digest TEXT NOT NULL, playlist_id TEXT NOT NULL, ' +
    'playlist_name TEXT NOT NULL, media_ids TEXT NOT NULL, created_at INTEGER NOT NULL)',
  'CREATE TABLE IF NOT EXISTS playlist_backup_restore (singleton INTEGER PRIMARY KEY CHECK(singleton = 1), ' +
    'before_digest TEXT NOT NULL, after_digest TEXT NOT NULL, public_rows TEXT NOT NULL)',
  'CREATE TABLE IF NOT EXISTS public_playlist_write (operation_id TEXT PRIMARY KEY NOT NULL, ' +
    'kind TEXT NOT NULL, playlist_id TEXT NOT NULL, added INTEGER NOT NULL, changed INTEGER NOT NULL)'
];

export enum PlaylistLockResult {
  APPLIED = 'applied',
  ALREADY_IMPORTED = 'already_imported',
  NOT_FOUND = 'not_found',
  DENIED = 'denied',
  RETRY_LATER = 'retry_later',
  CONFLICT = 'conflict',
  FAILED = 'failed',
  UNCERTAIN = 'uncertain',
  PENDING = 'pending'
}

export enum PlaylistMediaRemovalResult {
  PREPARED = 'prepared',
  APPLIED = 'applied',
  DISCARDED = 'discarded',
  NONE = 'none'
}

export enum PlaylistBackupRestoreResult {
  PREPARED = 'prepared',
  APPLIED = 'applied',
  DISCARDED = 'discarded',
  NONE = 'none'
}

export enum PlaylistLinkedImportResult {
  PREPARED = 'prepared',
  APPLIED = 'applied',
  DISCARDED = 'discarded',
  NONE = 'none'
}

class PlaylistBackupRestoreIntent {
  readonly beforeDigest: string;
  readonly afterDigest: string;
  readonly publicRows: string;

  constructor(beforeDigest: string, afterDigest: string, publicRows: string) {
    this.beforeDigest = beforeDigest;
    this.afterDigest = afterDigest;
    this.publicRows = publicRows;
  }
}

class PlaylistLinkedImport {
  readonly beforeDigest: string;
  readonly afterDigest: string;
  readonly id: string;
  readonly name: string;
  readonly serializedMediaIds: string;
  readonly createdAt: number;

  constructor(beforeDigest: string, afterDigest: string, id: string, name: string, serializedMediaIds: string,
    createdAt: number) {
    this.beforeDigest = beforeDigest;
    this.afterDigest = afterDigest;
    this.id = id;
    this.name = name;
    this.serializedMediaIds = serializedMediaIds;
    this.createdAt = createdAt;
  }

  matches(other: PlaylistLinkedImport): boolean {
    return this.beforeDigest === other.beforeDigest && this.afterDigest === other.afterDigest &&
      this.id === other.id && this.name === other.name && this.serializedMediaIds === other.serializedMediaIds &&
      this.createdAt === other.createdAt;
  }
}

class PlaylistMediaRemoval {
  readonly beforeDigest: string;
  readonly afterDigest: string;
  readonly serializedMediaIds: string;
  readonly updatedAt: number;

  constructor(beforeDigest: string, afterDigest: string, serializedMediaIds: string, updatedAt: number) {
    this.beforeDigest = beforeDigest;
    this.afterDigest = afterDigest;
    this.serializedMediaIds = serializedMediaIds;
    this.updatedAt = updatedAt;
  }

  matches(other: PlaylistMediaRemoval): boolean {
    return this.beforeDigest === other.beforeDigest && this.afterDigest === other.afterDigest &&
      this.serializedMediaIds === other.serializedMediaIds && this.updatedAt === other.updatedAt;
  }
}

enum PolicyPhase {
  ENABLING = 'enabling',
  ACTIVE = 'active',
  UNLOCKING = 'unlocking',
  DELETING = 'deleting'
}

class StoredPolicy {
  readonly key: PlaylistVerifierKey;
  readonly phase: PolicyPhase;
  readonly operationId: string;

  constructor(key: PlaylistVerifierKey, phase: PolicyPhase, operationId: string) {
    this.key = key;
    this.phase = phase;
    this.operationId = operationId;
  }
}

class StoredPinRetry {
  readonly failures: number;
  readonly retryUntil: number;

  constructor(failures: number, retryUntil: number) {
    this.failures = failures;
    this.retryUntil = retryUntil;
  }
}

/** One window owner creates the scope and invalidates it when that owner loses its lifecycle. */
export class PlaylistReadWindow {
  private readonly windowCurrent: () => boolean;
  private ended: boolean = false;

  readonly onGrantExpired: () => void;

  constructor(windowCurrent: () => boolean, onGrantExpired: () => void = (): void => {}) {
    this.windowCurrent = windowCurrent;
    this.onGrantExpired = onGrantExpired;
  }

  isCurrent(): boolean {
    if (!this.ended && !this.windowCurrent()) {
      this.ended = true;
    }
    return !this.ended;
  }

  invalidate(): void {
    this.ended = true;
  }
}

class PlaylistReadGrant {
  readonly policy: StoredPolicy;
  readonly window: PlaylistReadWindow;
  readonly foreground: number;
  readonly expiresAt: number;

  constructor(policy: StoredPolicy, window: PlaylistReadWindow, foreground: number, expiresAt: number) {
    this.policy = policy;
    this.window = window;
    this.foreground = foreground;
    this.expiresAt = expiresAt;
  }
}

class PlaylistImportRow {
  readonly id: string;
  readonly name: string;
  readonly itemIds: string[];
  readonly createdAt: number;
  readonly updatedAt: number;
  readonly completionBehavior: CompletionBehavior | undefined;

  constructor(playlist: Playlist) {
    this.id = playlist.id;
    this.name = playlist.name;
    this.itemIds = playlist.itemIds.slice();
    this.createdAt = playlist.createdAt;
    this.updatedAt = playlist.updatedAt;
    this.completionBehavior = playlist.completionBehavior;
  }
}

export class ImportedPlaylistSnapshot {
  readonly sourceVersion: number;
  readonly playlists: Playlist[];

  constructor(sourceVersion: number, playlists: Playlist[]) {
    this.sourceVersion = sourceVersion;
    this.playlists = playlists;
  }
}

export class PublicPlaylistCommit {
  readonly snapshot: ImportedPlaylistSnapshot;
  readonly playlistId: string;
  readonly added: number;
  readonly changed: boolean;

  constructor(snapshot: ImportedPlaylistSnapshot, playlistId: string, added: number, changed: boolean) {
    this.snapshot = snapshot;
    this.playlistId = playlistId;
    this.added = added;
    this.changed = changed;
  }
}

class PublicPlaylistChange {
  readonly id: string;
  readonly changed: boolean;
  readonly added: number;

  constructor(id: string, changed: boolean, added: number = 0) {
    this.id = id;
    this.changed = changed;
    this.added = added;
  }
}

enum PublicPlaylistWriteKind {
  CREATE = 'create',
  REMOVE_MEMBER = 'remove_member'
}

class PublicPlaylistWriteIntent {
  readonly id: string;
  readonly kind: PublicPlaylistWriteKind;

  constructor(id: string, kind: PublicPlaylistWriteKind) {
    this.id = id;
    this.kind = kind;
  }
}

export class PlaylistLockView {
  readonly id: string;
  readonly locked: boolean;
  readonly name: string | undefined;
  readonly itemIds: string[];

  constructor(id: string, locked: boolean, name: string | undefined, itemIds: string[]) {
    this.id = id;
    this.locked = locked;
    this.name = name;
    this.itemIds = itemIds;
  }
}

export class PlaylistLockRecovery {
  readonly playlistId: string;
  readonly result: PlaylistLockResult;

  constructor(playlistId: string, result: PlaylistLockResult) {
    this.playlistId = playlistId;
    this.result = result;
  }
}

export class PlaylistLockRepository {
  private static operations: Promise<void> = Promise.resolve();
  private static transactions: Promise<void> = Promise.resolve();
  private static pinSetups: Promise<void> = Promise.resolve();
  private readonly store: relationalStore.RdbStore;
  private readonly assets: PlaylistVerifierStore = new PlaylistVerifierStore();
  private readGrant: PlaylistReadGrant | undefined = undefined;
  private readGrantTimer: number = -1;
  private readRequest: number = 0;
  private closing: boolean = false;

  private constructor(store: relationalStore.RdbStore) {
    this.store = store;
  }

  static databasePath(context: common.UIAbilityContext): string {
    return context.databaseDir + '/rdb/' + STORE_NAME;
  }

  static async open(context: common.UIAbilityContext, readOnly: boolean = false): Promise<PlaylistLockRepository> {
    const store: relationalStore.RdbStore = await relationalStore.getRdbStore(context, readOnly ? READ_ONLY_STORE : STORE);
    const repository: PlaylistLockRepository = new PlaylistLockRepository(store);
    if (readOnly) {
      return repository;
    }
    const initialized: PlaylistLockResult = await repository.enqueue(() =>
      repository.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
        for (const statement of SCHEMA) {
          await tx.execute(statement);
        }
        return PlaylistLockResult.APPLIED;
      }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
    if (initialized !== PlaylistLockResult.APPLIED) {
      await repository.close();
      throw new Error('Playlist lock database initialization failed');
    }
    return repository;
  }

  close(): Promise<void> {
    this.closing = true;
    this.clearReadGrant();
    return this.enqueue(() => this.enqueueTransaction(() => this.store.close()));
  }

  importLegacyPlaylists(sourceVersion: number, playlists: Playlist[]): Promise<PlaylistLockResult> {
    const rows: PlaylistImportRow[] = playlists.map((playlist: Playlist): PlaylistImportRow =>
      new PlaylistImportRow(playlist));
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      if (!Number.isInteger(sourceVersion) || sourceVersion < 1) {
        return PlaylistLockResult.CONFLICT;
      }
      if ((await this.importedVersion(tx)) !== undefined) {
        return PlaylistLockResult.ALREADY_IMPORTED;
      }
      const hasRows: boolean = await this.withRows(tx, 'SELECT id FROM saved_playlist ' +
        'UNION ALL SELECT playlist_id FROM saved_playlist_member UNION ALL SELECT playlist_id FROM lock_policy LIMIT 1', [],
        (set: relationalStore.ResultSet): boolean => set.goToNextRow());
      if (hasRows) {
        return PlaylistLockResult.CONFLICT;
      }
      const ids: Set<string> = new Set<string>();
      for (const row of rows) {
        if (row.id.length === 0 || ids.has(row.id)) {
          return PlaylistLockResult.CONFLICT;
        }
        ids.add(row.id);
      }
      for (let i: number = 0; i < rows.length; i++) {
        const row: PlaylistImportRow = rows[i];
        await this.insertPlaylist(tx, row.id, row.name, i, row.createdAt, row.updatedAt, row.completionBehavior);
        await this.writeMembers(tx, row.id, row.itemIds);
      }
      await tx.execute('INSERT INTO playlist_import (singleton, source_version) VALUES (1, ?)', [sourceVersion]);
      return PlaylistLockResult.APPLIED;
    }));
  }

  readImportedPlaylists(createPlaylist: () => Playlist, consume?: (snapshot: ImportedPlaylistSnapshot) => void):
    Promise<ImportedPlaylistSnapshot | PlaylistLockResult> {
    return this.enqueueTransaction(async (): Promise<ImportedPlaylistSnapshot | PlaylistLockResult> => {
      let snapshot: ImportedPlaylistSnapshot | PlaylistLockResult;
      try {
        // Read-only handles can open the legacy schema before another process creates the journal.
        const pendingChecks: string[] = [];
        const parameters: string[] = [];
        for (const table of [MEDIA_REMOVAL_TABLE, LINKED_IMPORT_TABLE, BACKUP_RESTORE_TABLE]) {
          const tables: relationalStore.ResultSet = await this.store.querySql(HAS_JOURNAL_TABLE, [table]);
          try {
            if (tables.goToNextRow()) {
              pendingChecks.push('SELECT 1 FROM ' + table);
            } else {
              // Refuse a legacy snapshot if this table appeared after the schema check.
              pendingChecks.push(HAS_JOURNAL_TABLE);
              parameters.push(table);
            }
          } finally {
            tables.close();
          }
        }
        const set: relationalStore.ResultSet = await this.store.querySql(
          PUBLIC_PLAYLIST_COLUMNS + ', EXISTS(' + pendingChecks.join(' UNION ALL ') + ') AS journal_pending' +
          PUBLIC_PLAYLIST_ROWS, parameters);
        try {
          snapshot = this.readPublicSnapshot(set, createPlaylist);
        } finally {
          set.close();
        }
      } catch (err) {
        return PlaylistLockResult.FAILED;
      }
      if (snapshot instanceof ImportedPlaylistSnapshot && consume !== undefined) {
        consume(snapshot);
      }
      return snapshot;
    });
  }

  private readPublicSnapshot(set: relationalStore.ResultSet, createPlaylist: () => Playlist):
    ImportedPlaylistSnapshot | PlaylistLockResult {
    const playlists: Playlist[] = [];
    let version: number | undefined;
    let row: Playlist | undefined;
    while (set.goToNextRow()) {
      if (set.getLong(7) !== 0) {
        return PlaylistLockResult.PENDING;
      }
      if (version === undefined) {
        version = set.getLong(0);
        if (!Number.isInteger(version) || version < 1) {
          return PlaylistLockResult.FAILED;
        }
      }
      if (set.isColumnNull(1)) {
        continue;
      }
      const id: string = set.getString(1);
      if (row === undefined || row.id !== id) {
        row = createPlaylist();
        row.id = id;
        row.name = set.getString(2);
        row.createdAt = set.getDouble(3);
        row.updatedAt = set.getDouble(4);
        row.completionBehavior = set.isColumnNull(5) ? undefined : normalizeCompletionOverride(set.getString(5));
        playlists.push(row);
      }
      if (!set.isColumnNull(6)) {
        row.itemIds.push(set.getString(6));
      }
    }
    return version === undefined ? PlaylistLockResult.NOT_FOUND : new ImportedPlaylistSnapshot(version, playlists);
  }

  /** Persist the intent before replacing the confirmed primary or backup document. */
  prepareMediaRemoval(beforeDigest: string, afterDigest: string, mediaIds: string[], updatedAt: number):
    Promise<PlaylistMediaRemovalResult | PlaylistLockResult> {
    const ids: string[] = Array.from(new Set<string>(mediaIds)).sort();
    if (!this.validDocumentDigest(beforeDigest) || !this.validDocumentDigest(afterDigest) ||
      beforeDigest === afterDigest || ids.length === 0 || ids.some((id: string): boolean => id.length === 0) ||
      !Number.isSafeInteger(updatedAt) || updatedAt <= 0) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    const intent: PlaylistMediaRemoval = new PlaylistMediaRemoval(beforeDigest, afterDigest,
      JSON.stringify(ids), updatedAt);
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistMediaRemovalResult | PlaylistLockResult> => {
      const version: number | undefined = await this.importedVersion(tx);
      if (version === undefined) {
        return PlaylistLockResult.NOT_FOUND;
      }
      if (!Number.isInteger(version) || version < 1) {
        return PlaylistLockResult.FAILED;
      }
      const pending: PlaylistMediaRemoval | undefined = await this.readMediaRemoval(tx);
      if (await this.pendingDocumentCount(tx) > (pending === undefined ? 0 : 1)) {
        return PlaylistLockResult.PENDING;
      }
      if (pending !== undefined) {
        return pending.matches(intent) ? PlaylistMediaRemovalResult.PREPARED : PlaylistLockResult.PENDING;
      }
      await tx.execute('INSERT INTO playlist_media_removal ' +
        '(singleton, before_digest, after_digest, media_ids, updated_at) VALUES (1, ?, ?, ?, ?)',
        [intent.beforeDigest, intent.afterDigest, intent.serializedMediaIds, intent.updatedAt]);
      return PlaylistMediaRemovalResult.PREPARED;
    }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
  }

  /** Read the confirmed document before deciding whether to apply or discard the intent. */
  settleMediaRemoval(documentDigest: string | undefined): Promise<PlaylistMediaRemovalResult | PlaylistLockResult> {
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistMediaRemovalResult | PlaylistLockResult> => {
      const intent: PlaylistMediaRemoval | undefined = await this.readMediaRemoval(tx);
      if (intent === undefined) {
        return PlaylistMediaRemovalResult.NONE;
      }
      if (await this.pendingDocumentCount(tx) !== 1) {
        return PlaylistLockResult.PENDING;
      }
      if (!this.validDocumentDigest(intent.beforeDigest) || !this.validDocumentDigest(intent.afterDigest) ||
        intent.beforeDigest === intent.afterDigest || !Number.isSafeInteger(intent.updatedAt) || intent.updatedAt <= 0) {
        return PlaylistLockResult.FAILED;
      }
      if (documentDigest === intent.beforeDigest) {
        await tx.execute('DELETE FROM playlist_media_removal WHERE singleton = 1');
        return PlaylistMediaRemovalResult.DISCARDED;
      }
      if (documentDigest !== intent.afterDigest) {
        return PlaylistLockResult.PENDING;
      }
      const ids: string[] = JSON.parse(intent.serializedMediaIds) as string[];
      if (!Array.isArray(ids) || ids.length === 0 ||
        ids.some((id: string): boolean => typeof id !== 'string' || id.length === 0)) {
        return PlaylistLockResult.FAILED;
      }
      for (let start: number = 0; start < ids.length; start += MEDIA_REMOVAL_BATCH) {
        const batch: string[] = ids.slice(start, start + MEDIA_REMOVAL_BATCH);
        const parameters: string = batch.map((): string => '?').join(', ');
        await tx.execute('UPDATE saved_playlist SET updated_at = ? WHERE id IN (' +
          'SELECT playlist_id FROM saved_playlist_member WHERE media_id IN (' + parameters + '))',
          [intent.updatedAt, ...batch]);
        await tx.execute('DELETE FROM saved_playlist_member WHERE media_id IN (' + parameters + ')', batch);
      }
      await tx.execute('DELETE FROM playlist_media_removal WHERE singleton = 1');
      return PlaylistMediaRemovalResult.APPLIED;
    }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
  }

  prepareLinkedImport(beforeDigest: string, afterDigest: string, playlist: Playlist, active: () => boolean):
    Promise<PlaylistLinkedImportResult | PlaylistLockResult> {
    const members: string[] = Array.from(new Set<string>(playlist.itemIds));
    const intent: PlaylistLinkedImport = new PlaylistLinkedImport(beforeDigest, afterDigest, playlist.id,
      playlist.name.trim(), JSON.stringify(members), playlist.createdAt);
    if (!this.validLinkedImport(intent) || members.length === 0 ||
      members.some((id: string): boolean => id.length === 0)) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistLinkedImportResult | PlaylistLockResult> => {
      const version: number | undefined = await this.importedVersion(tx);
      if (version === undefined) {
        return PlaylistLockResult.NOT_FOUND;
      }
      if (!Number.isInteger(version) || version < 1) {
        return PlaylistLockResult.FAILED;
      }
      const pending: PlaylistLinkedImport | undefined = await this.readLinkedImport(tx);
      if (await this.pendingDocumentCount(tx) > (pending === undefined ? 0 : 1)) {
        return PlaylistLockResult.PENDING;
      }
      if (pending !== undefined) {
        return pending.matches(intent) ? PlaylistLinkedImportResult.PREPARED : PlaylistLockResult.PENDING;
      }
      if (await this.playlistExists(tx, intent.id)) {
        return PlaylistLockResult.CONFLICT;
      }
      await tx.execute('INSERT INTO playlist_linked_import (singleton, before_digest, after_digest, playlist_id, ' +
        'playlist_name, media_ids, created_at) VALUES (1, ?, ?, ?, ?, ?, ?)',
        [beforeDigest, afterDigest, intent.id, intent.name, intent.serializedMediaIds, intent.createdAt]);
      return PlaylistLinkedImportResult.PREPARED;
    }, relationalStore.TransactionType.IMMEDIATE, active, true));
  }

  settleLinkedImport(documentDigest: string | undefined, expectedId?: string):
    Promise<PlaylistLinkedImportResult | PlaylistLockResult> {
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistLinkedImportResult | PlaylistLockResult> => {
      const intent: PlaylistLinkedImport | undefined = await this.readLinkedImport(tx);
      if (intent === undefined) {
        return PlaylistLinkedImportResult.NONE;
      }
      if (await this.pendingDocumentCount(tx) !== 1) {
        return PlaylistLockResult.PENDING;
      }
      if (expectedId !== undefined && intent.id !== expectedId) {
        return PlaylistLockResult.PENDING;
      }
      if (!this.validLinkedImport(intent)) {
        return PlaylistLockResult.FAILED;
      }
      if (documentDigest === intent.beforeDigest) {
        await tx.execute('DELETE FROM playlist_linked_import WHERE singleton = 1');
        return PlaylistLinkedImportResult.DISCARDED;
      }
      if (documentDigest !== intent.afterDigest) {
        return PlaylistLockResult.PENDING;
      }
      const members: string[] = JSON.parse(intent.serializedMediaIds) as string[];
      if (!Array.isArray(members) || members.length === 0 || new Set<string>(members).size !== members.length ||
        members.some((id: string): boolean => typeof id !== 'string' || id.length === 0) ||
        await this.playlistExists(tx, intent.id)) {
        return PlaylistLockResult.FAILED;
      }
      if (!(await this.insertPublicPlaylistAtFront(tx, intent.id, intent.name, members, intent.createdAt)
        instanceof PublicPlaylistChange)) {
        return PlaylistLockResult.FAILED;
      }
      await tx.execute('DELETE FROM playlist_linked_import WHERE singleton = 1');
      return PlaylistLinkedImportResult.APPLIED;
    }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
  }

  private validLinkedImport(intent: PlaylistLinkedImport): boolean {
    return this.validDocumentDigest(intent.beforeDigest) && this.validDocumentDigest(intent.afterDigest) &&
      intent.beforeDigest !== intent.afterDigest && intent.id.length > 0 && intent.name.length > 0 &&
      Number.isSafeInteger(intent.createdAt) && intent.createdAt > 0;
  }

  private readLinkedImport(tx: relationalStore.Transaction): Promise<PlaylistLinkedImport | undefined> {
    return this.withRows(tx, SELECT_LINKED_IMPORT, [], (set: relationalStore.ResultSet): PlaylistLinkedImport | undefined =>
      set.goToNextRow() ? new PlaylistLinkedImport(set.getString(0), set.getString(1), set.getString(2),
        set.getString(3), set.getString(4), set.getLong(5)) : undefined);
  }

  private validDocumentDigest(value: string): boolean {
    return /^[0-9a-f]{64}$/.test(value);
  }

  private readMediaRemoval(tx: relationalStore.Transaction): Promise<PlaylistMediaRemoval | undefined> {
    return this.withRows(tx, SELECT_MEDIA_REMOVAL, [],
      (set: relationalStore.ResultSet): PlaylistMediaRemoval | undefined => set.goToNextRow() ?
        new PlaylistMediaRemoval(set.getString(0), set.getString(1), set.getString(2), set.getLong(3)) : undefined);
  }

  prepareBackupRestore(beforeDigest: string, afterDigest: string, before: Playlist[], proposed: Playlist[],
    createPlaylist: () => Playlist): Promise<PlaylistBackupRestoreResult | PlaylistLockResult> {
    if (!this.validDocumentDigest(beforeDigest) || !this.validDocumentDigest(afterDigest) || beforeDigest === afterDigest) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    const expected: string = this.serializeBackupRows(before);
    const requested: PlaylistImportRow[] = proposed.map((value: Playlist): PlaylistImportRow =>
      new PlaylistImportRow(value));
    if (!this.validBackupRows(requested)) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistBackupRestoreResult | PlaylistLockResult> => {
      const pending: PlaylistBackupRestoreIntent | undefined = await this.readBackupRestore(tx);
      if (await this.pendingDocumentCount(tx) > (pending === undefined ? 0 : 1) ||
        await this.withRows(tx, 'SELECT 1 FROM playlist_pin_setup LIMIT 1', [],
          (rows: relationalStore.ResultSet): boolean => rows.goToNextRow())) {
        return PlaylistLockResult.PENDING;
      }
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = await this.withRows(tx, SELECT_PUBLIC_PLAYLISTS, [],
        (set: relationalStore.ResultSet): ImportedPlaylistSnapshot | PlaylistLockResult =>
          this.readPublicSnapshot(set, createPlaylist));
      if (!(snapshot instanceof ImportedPlaylistSnapshot)) {
        return snapshot;
      }
      if (this.serializeBackupRows(snapshot.playlists) !== expected) {
        return PlaylistLockResult.CONFLICT;
      }
      const reserved: Map<string, string> = await this.withRows(tx,
        'SELECT p.id, p.name FROM saved_playlist p JOIN lock_policy l ON l.playlist_id = p.id', [],
        (set: relationalStore.ResultSet): Map<string, string> => {
          const rows: Map<string, string> = new Map<string, string>();
          while (set.goToNextRow()) {
            rows.set(set.getString(0), set.getString(1));
          }
          return rows;
        });
      if (requested.some((row: PlaylistImportRow): boolean => reserved.has(row.id))) {
        return PlaylistLockResult.CONFLICT;
      }
      const reservedNames: Set<string> = new Set<string>(Array.from(reserved.values()));
      const current: Map<string, Playlist> = new Map<string, Playlist>();
      for (const row of snapshot.playlists) {
        current.set(row.id, row);
      }
      const accepted: PlaylistImportRow[] = [];
      for (const row of requested) {
        if (!reservedNames.has(row.name)) {
          accepted.push(row);
        } else {
          const existing: Playlist | undefined = current.get(row.id);
          if (existing !== undefined && existing.name === row.name) {
            accepted.push(new PlaylistImportRow(existing));
          }
        }
      }
      const payload: string = JSON.stringify(accepted);
      if (pending !== undefined) {
        return pending.beforeDigest === beforeDigest && pending.afterDigest === afterDigest &&
          pending.publicRows === payload ? PlaylistBackupRestoreResult.PREPARED : PlaylistLockResult.PENDING;
      }
      await tx.execute('INSERT INTO playlist_backup_restore (singleton, before_digest, after_digest, public_rows) ' +
        'VALUES (1, ?, ?, ?)', [beforeDigest, afterDigest, payload]);
      return PlaylistBackupRestoreResult.PREPARED;
    }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
  }

  settleBackupRestore(documentDigest: string | undefined):
    Promise<PlaylistBackupRestoreResult | PlaylistLockResult> {
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction):
      Promise<PlaylistBackupRestoreResult | PlaylistLockResult> => {
      const pending: PlaylistBackupRestoreIntent | undefined = await this.readBackupRestore(tx);
      if (pending === undefined) {
        return PlaylistBackupRestoreResult.NONE;
      }
      if (await this.pendingDocumentCount(tx) !== 1) {
        return PlaylistLockResult.PENDING;
      }
      if (!this.validDocumentDigest(pending.beforeDigest) || !this.validDocumentDigest(pending.afterDigest) ||
        pending.beforeDigest === pending.afterDigest) {
        return PlaylistLockResult.FAILED;
      }
      if (documentDigest === pending.beforeDigest) {
        await tx.execute('DELETE FROM playlist_backup_restore WHERE singleton = 1');
        return PlaylistBackupRestoreResult.DISCARDED;
      }
      if (documentDigest !== pending.afterDigest) {
        return PlaylistLockResult.PENDING;
      }
      const rows: PlaylistImportRow[] = JSON.parse(pending.publicRows) as PlaylistImportRow[];
      if (!this.validBackupRows(rows)) {
        return PlaylistLockResult.FAILED;
      }
      await this.replaceRestoredPublicRows(tx, rows);
      await tx.execute('DELETE FROM playlist_backup_restore WHERE singleton = 1');
      return PlaylistBackupRestoreResult.APPLIED;
    }, relationalStore.TransactionType.IMMEDIATE, undefined, true));
  }

  private serializeBackupRows(playlists: Playlist[]): string {
    return JSON.stringify(playlists.map((row: Playlist): PlaylistImportRow => new PlaylistImportRow(row)));
  }

  private validBackupRows(rows: PlaylistImportRow[]): boolean {
    if (!Array.isArray(rows)) {
      return false;
    }
    const ids: Set<string> = new Set<string>();
    for (const row of rows) {
      if (row === null || typeof row !== 'object' || typeof row.id !== 'string' || row.id.length === 0 ||
        ids.has(row.id) || typeof row.name !== 'string' || !Number.isFinite(row.createdAt) ||
        !Number.isFinite(row.updatedAt) || !Array.isArray(row.itemIds) ||
        row.itemIds.some((id: string): boolean => typeof id !== 'string') ||
        (row.completionBehavior !== undefined && normalizeCompletionOverride(row.completionBehavior) === undefined)) {
        return false;
      }
      ids.add(row.id);
    }
    return true;
  }

  private readBackupRestore(tx: relationalStore.Transaction): Promise<PlaylistBackupRestoreIntent | undefined> {
    return this.withRows(tx, SELECT_BACKUP_RESTORE, [],
      (set: relationalStore.ResultSet): PlaylistBackupRestoreIntent | undefined => set.goToNextRow() ?
        new PlaylistBackupRestoreIntent(set.getString(0), set.getString(1), set.getString(2)) : undefined);
  }

  private pendingDocumentCount(tx: relationalStore.Transaction): Promise<number> {
    return this.withRows(tx, 'SELECT COUNT(*) AS pending FROM (' + PENDING_DOCUMENT_WRITE + ')', [],
      (set: relationalStore.ResultSet): number => {
        if (!set.goToNextRow()) {
          throw new Error('playlist document journal count unavailable');
        }
        return set.getLong(0);
      });
  }

  private async replaceRestoredPublicRows(tx: relationalStore.Transaction, rows: PlaylistImportRow[]): Promise<void> {
    const reservedOrdinals: Set<number> = await this.withRows(tx,
      'SELECT p.ordinal FROM saved_playlist p JOIN lock_policy l ON l.playlist_id = p.id', [],
      (set: relationalStore.ResultSet): Set<number> => {
        const ordinals: Set<number> = new Set<number>();
        while (set.goToNextRow()) {
          ordinals.add(set.getLong(0));
        }
        return ordinals;
      });
    await tx.execute('DELETE FROM saved_playlist_member WHERE NOT EXISTS ' +
      '(SELECT 1 FROM lock_policy l WHERE l.playlist_id = saved_playlist_member.playlist_id)');
    await tx.execute('DELETE FROM saved_playlist WHERE NOT EXISTS ' +
      '(SELECT 1 FROM lock_policy l WHERE l.playlist_id = saved_playlist.id)');
    let ordinal: number = 0;
    for (const row of rows) {
      while (reservedOrdinals.has(ordinal)) {
        ordinal++;
      }
      await this.insertPlaylist(tx, row.id, row.name, ordinal++, row.createdAt, row.updatedAt, row.completionBehavior);
      await this.writeMembers(tx, row.id, row.itemIds);
    }
  }

  private importedVersion(tx: relationalStore.Transaction): Promise<number | undefined> {
    return this.withRows(tx, 'SELECT source_version FROM playlist_import WHERE singleton = 1', [],
      (set: relationalStore.ResultSet): number | undefined => set.goToNextRow() ? set.getLong(0) : undefined);
  }

  /** The caller validates selected media IDs and keeps the same operation ID when retrying. */
  createPublicPlaylist(name: string, itemIds: string[], createPlaylist: () => Playlist, active: () => boolean,
    operationId: string):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const cleanName: string = name.trim();
    if (cleanName.length === 0 || operationId.length === 0) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    const members: string[] = Array.from(new Set<string>(itemIds));
    return this.writePublicPlaylist(undefined, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange | PlaylistLockResult> => {
        const id: string = 'p' + util.generateRandomUUID(false);
        return this.insertPublicPlaylistAtFront(tx, id, cleanName, members, Date.now());
      }, new PublicPlaylistWriteIntent(operationId, PublicPlaylistWriteKind.CREATE));
  }

  createImportedPublicPlaylist(playlist: Playlist, createPlaylist: () => Playlist, active: () => boolean):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const row: PlaylistImportRow = new PlaylistImportRow(playlist);
    if (row.id.length === 0 || row.name.trim().length === 0 || row.itemIds.length === 0) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.writePublicPlaylist(undefined, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange | PlaylistLockResult> => {
        if (await this.playlistExists(tx, row.id)) {
          return PlaylistLockResult.CONFLICT;
        }
        return this.insertPublicPlaylistAtFront(tx, row.id, row.name.trim(), row.itemIds, row.createdAt);
      });
  }

  private async insertPublicPlaylistAtFront(tx: relationalStore.Transaction, id: string, name: string,
    members: string[], createdAt: number): Promise<PublicPlaylistChange | PlaylistLockResult> {
    const resolvedName: string = await this.uniquePublicPlaylistName(tx, name, id);
    // Reserve a position ahead of the first list without shifting existing ordinals.
    const ordinal: number = await this.withRows(tx, 'SELECT COALESCE(MIN(ordinal) - 1, 0) FROM saved_playlist', [],
      (set: relationalStore.ResultSet): number => set.goToNextRow() ? set.getLong(0) : 0);
    if (!Number.isSafeInteger(ordinal)) {
      return PlaylistLockResult.FAILED;
    }
    await this.insertPlaylist(tx, id, resolvedName, ordinal, createdAt, createdAt);
    await this.writeMembers(tx, id, members);
    return new PublicPlaylistChange(id, true, members.length);
  }

  renamePublicPlaylist(id: string, name: string, createPlaylist: () => Playlist, active: () => boolean):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const cleanName: string = name.trim();
    if (cleanName.length === 0) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.writePublicPlaylist(id, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange> => {
        const resolvedName: string = await this.uniquePublicPlaylistName(tx, cleanName, id);
        await tx.execute('UPDATE saved_playlist SET name = ?, updated_at = ? WHERE id = ?',
          [resolvedName, Date.now(), id]);
        return new PublicPlaylistChange(id, true);
      });
  }

  /** The caller validates selected media IDs on its library write queue. */
  addToPublicPlaylist(id: string, itemIds: string[], createPlaylist: () => Playlist, active: () => boolean):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const requested: string[] = itemIds.slice();
    return this.writePublicPlaylist(id, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange | PlaylistLockResult> => {
        let nextPosition: number = 0;
        const seen: Set<string> = await this.withRows(tx,
          'SELECT position, media_id FROM saved_playlist_member WHERE playlist_id = ? ORDER BY position', [id],
          (set: relationalStore.ResultSet): Set<string> => {
            const ids: Set<string> = new Set<string>();
            while (set.goToNextRow()) {
              nextPosition = set.getLong(0) + 1;
              ids.add(set.getString(1));
            }
            return ids;
          });
        const additions: string[] = [];
        for (const mediaId of requested) {
          if (!seen.has(mediaId)) {
            seen.add(mediaId);
            additions.push(mediaId);
          }
        }
        if (additions.length === 0) {
          return new PublicPlaylistChange(id, false);
        }
        if (!Number.isSafeInteger(nextPosition + (additions.length - 1))) {
          return PlaylistLockResult.FAILED;
        }
        await this.writeMembers(tx, id, additions, nextPosition);
        await tx.execute('UPDATE saved_playlist SET updated_at = ? WHERE id = ?', [Date.now(), id]);
        return new PublicPlaylistChange(id, true, additions.length);
      });
  }

  /** A retry keeps its operation ID so it cannot remove a second occurrence of the member. */
  removeFromPublicPlaylist(id: string, mediaId: string, createPlaylist: () => Playlist, active: () => boolean,
    operationId: string):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    if (operationId.length === 0) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.writePublicPlaylist(id, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange> => {
        const position: number | undefined = await this.withRows(tx,
          'SELECT position FROM saved_playlist_member WHERE playlist_id = ? AND media_id = ? ORDER BY position LIMIT 1',
          [id, mediaId], (set: relationalStore.ResultSet): number | undefined =>
            set.goToNextRow() ? set.getLong(0) : undefined);
        if (position === undefined) {
          return new PublicPlaylistChange(id, false);
        }
        await tx.execute('DELETE FROM saved_playlist_member WHERE playlist_id = ? AND position = ?', [id, position]);
        await tx.execute('UPDATE saved_playlist SET updated_at = ? WHERE id = ?', [Date.now(), id]);
        return new PublicPlaylistChange(id, true);
      }, new PublicPlaylistWriteIntent(operationId, PublicPlaylistWriteKind.REMOVE_MEMBER));
  }

  deletePublicPlaylist(id: string, createPlaylist: () => Playlist, active: () => boolean):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    return this.writePublicPlaylist(id, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange | PlaylistLockResult> => {
        if (await this.readPinSetup(tx, id) !== undefined) {
          return PlaylistLockResult.PENDING;
        }
        await this.deletePlaylistRows(tx, id);
        return new PublicPlaylistChange(id, true);
      });
  }

  setPublicPlaylistCompletionBehavior(id: string, behavior: CompletionBehavior | undefined,
    createPlaylist: () => Playlist, active: () => boolean): Promise<PublicPlaylistCommit | PlaylistLockResult> {
    if (behavior !== undefined && normalizeCompletionOverride(behavior) === undefined) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.writePublicPlaylist(id, createPlaylist, active,
      async (tx: relationalStore.Transaction): Promise<PublicPlaylistChange> => {
        const value: string | undefined = await this.withRows(tx,
          'SELECT completion_behavior FROM saved_playlist WHERE id = ?', [id],
          (set: relationalStore.ResultSet): string | undefined =>
            set.goToNextRow() && !set.isColumnNull(0) ? set.getString(0) : undefined);
        if (value === behavior) {
          return new PublicPlaylistChange(id, false);
        }
        await tx.execute('UPDATE saved_playlist SET completion_behavior = ? WHERE id = ?', [behavior ?? null, id]);
        return new PublicPlaylistChange(id, true);
      });
  }

  private writePublicPlaylist(id: string | undefined, createPlaylist: () => Playlist, active: () => boolean,
    write: (tx: relationalStore.Transaction) => Promise<PublicPlaylistChange | PlaylistLockResult>,
    intent?: PublicPlaylistWriteIntent):
    Promise<PublicPlaylistCommit | PlaylistLockResult> {
    const current = (): boolean => !this.closing && active();
    if (!current()) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    return this.transaction(async (tx: relationalStore.Transaction): Promise<PublicPlaylistCommit | PlaylistLockResult> => {
      const version: number | undefined = await this.importedVersion(tx);
      if (version === undefined) {
        return PlaylistLockResult.PENDING;
      }
      if (!Number.isInteger(version) || version < 1) {
        return PlaylistLockResult.FAILED;
      }
      if (id !== undefined) {
        const visibility: PlaylistLockResult = await this.withRows(tx,
          'SELECT EXISTS(SELECT 1 FROM lock_policy l WHERE l.playlist_id = p.id) FROM saved_playlist p WHERE p.id = ?',
          [id], (set: relationalStore.ResultSet): PlaylistLockResult =>
            set.goToNextRow() ? (set.getLong(0) === 0 ? PlaylistLockResult.APPLIED : PlaylistLockResult.DENIED) :
              PlaylistLockResult.NOT_FOUND);
        if (visibility !== PlaylistLockResult.APPLIED) {
          return visibility;
        }
      }
      if (!current()) {
        return PlaylistLockResult.DENIED;
      }
      let outcome: PublicPlaylistChange | PlaylistLockResult | undefined;
      if (intent !== undefined) {
        outcome = await this.readPublicPlaylistWrite(tx, intent, id);
      }
      if (outcome === undefined) {
        outcome = await write(tx);
        if (intent !== undefined && outcome instanceof PublicPlaylistChange) {
          await tx.execute('INSERT INTO public_playlist_write (operation_id, kind, playlist_id, added, changed) ' +
            'VALUES (?, ?, ?, ?, ?)', [intent.id, intent.kind, outcome.id, outcome.added, outcome.changed ? 1 : 0]);
        }
      }
      if (!(outcome instanceof PublicPlaylistChange)) {
        return outcome;
      }
      const snapshot: ImportedPlaylistSnapshot | PlaylistLockResult = await this.withRows(tx, SELECT_PUBLIC_PLAYLISTS,
        [], (set: relationalStore.ResultSet): ImportedPlaylistSnapshot | PlaylistLockResult =>
          this.readPublicSnapshot(set, createPlaylist));
      if (!(snapshot instanceof ImportedPlaylistSnapshot) || snapshot.sourceVersion !== version) {
        throw new Error('Public playlist snapshot unavailable after write');
      }
      return new PublicPlaylistCommit(snapshot, outcome.id, outcome.added, outcome.changed);
    }, relationalStore.TransactionType.IMMEDIATE, current);
  }

  private readPublicPlaylistWrite(tx: relationalStore.Transaction, intent: PublicPlaylistWriteIntent,
    playlistId: string | undefined): Promise<PublicPlaylistChange | PlaylistLockResult | undefined> {
    return this.withRows(tx, 'SELECT kind, playlist_id, added, changed FROM public_playlist_write WHERE operation_id = ?',
      [intent.id], (set: relationalStore.ResultSet): PublicPlaylistChange | PlaylistLockResult | undefined => {
        if (!set.goToNextRow()) {
          return undefined;
        }
        const committedId: string = set.getString(1);
        if (set.getString(0) !== intent.kind || (playlistId !== undefined && committedId !== playlistId)) {
          return PlaylistLockResult.CONFLICT;
        }
        return new PublicPlaylistChange(committedId, set.getLong(3) === 1, set.getLong(2));
      });
  }

  private async uniquePublicPlaylistName(tx: relationalStore.Transaction, name: string, exceptId: string): Promise<string> {
    const names: Set<string> = await this.withRows(tx,
      'SELECT p.name FROM saved_playlist p WHERE p.id <> ? AND ' +
      'NOT EXISTS (SELECT 1 FROM lock_policy l WHERE l.playlist_id = p.id)', [exceptId],
      (set: relationalStore.ResultSet): Set<string> => {
        const used: Set<string> = new Set<string>();
        while (set.goToNextRow()) {
          used.add(set.getString(0));
        }
        return used;
      });
    let candidate: string = name;
    let suffix: number = 2;
    while (names.has(candidate)) {
      candidate = name + ' (' + suffix + ')';
      suffix++;
    }
    return candidate;
  }

  replaceUnlockedPlaylist(playlist: Playlist): Promise<PlaylistLockResult> {
    const row: PlaylistImportRow = new PlaylistImportRow(playlist);
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      if (!await this.playlistExists(tx, row.id)) {
        return PlaylistLockResult.NOT_FOUND;
      }
      if (await this.readPolicy(tx, row.id) !== undefined) {
        return PlaylistLockResult.DENIED;
      }
      return this.writePlaylistEdit(tx, row);
    }));
  }

  /** confirmed tracks the caller's explicit approval for this edit until commit is sent. */
  replaceProtectedPlaylist(playlist: Playlist, window: PlaylistReadWindow, confirmed: () => boolean):
    Promise<PlaylistLockResult> {
    const grant: PlaylistReadGrant | undefined = this.readGrant;
    if (grant === undefined || grant.window !== window || grant.policy.key.playlistId !== playlist.id) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    let policyDenied: boolean = false;
    const current = (): boolean => !policyDenied && this.isReadGrantCurrent(grant) && confirmed();
    if (!current()) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    const row: PlaylistImportRow = new PlaylistImportRow(playlist);
    return this.enqueue(() => this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      const policy: StoredPolicy | PlaylistLockResult = await this.activePolicyForRead(tx, row.id, current);
      if (!(policy instanceof StoredPolicy)) {
        policyDenied = policy === PlaylistLockResult.DENIED;
        return policy;
      }
      policyDenied = !this.sameReadPolicy(grant.policy, policy);
      return current() ? this.writePlaylistEdit(tx, row) : PlaylistLockResult.DENIED;
    }, relationalStore.TransactionType.IMMEDIATE, current));
  }

  private async writePlaylistEdit(tx: relationalStore.Transaction, row: PlaylistImportRow): Promise<PlaylistLockResult> {
    await tx.execute('UPDATE saved_playlist SET name = ?, updated_at = ?, completion_behavior = ? WHERE id = ?',
      [row.name, row.updatedAt, row.completionBehavior ?? null, row.id]);
    await tx.execute('DELETE FROM saved_playlist_member WHERE playlist_id = ?', [row.id]);
    await this.writeMembers(tx, row.id, row.itemIds);
    return PlaylistLockResult.APPLIED;
  }

  lockedPlaylistIds(): Promise<string[]> {
    return this.enqueueTransaction(async (): Promise<string[]> => {
      const rows: relationalStore.ResultSet = await this.store.querySql(
        'SELECT p.id FROM saved_playlist p JOIN lock_policy l ON l.playlist_id = p.id ' +
        'WHERE NOT EXISTS(' + PENDING_DOCUMENT_WRITE + ') ORDER BY p.ordinal', []);
      try {
        const result: string[] = [];
        while (rows.goToNextRow()) {
          result.push(rows.getString(0));
        }
        return result;
      } finally {
        rows.close();
      }
    });
  }

  playlists(): Promise<PlaylistLockView[] | PlaylistLockResult> {
    return this.transaction((tx: relationalStore.Transaction): Promise<PlaylistLockView[]> =>
      this.withRows(tx,
        'SELECT p.id, CASE WHEN l.playlist_id IS NULL THEN p.name ELSE NULL END, ' +
          'CASE WHEN l.playlist_id IS NULL THEN 0 ELSE 1 END, m.media_id FROM saved_playlist p ' +
          'LEFT JOIN lock_policy l ON l.playlist_id = p.id ' +
          'LEFT JOIN saved_playlist_member m ON m.playlist_id = p.id AND l.playlist_id IS NULL ' +
          'ORDER BY p.ordinal, m.position', [],
        (set: relationalStore.ResultSet): PlaylistLockView[] => {
          const result: PlaylistLockView[] = [];
          let row: PlaylistLockView | undefined;
          while (set.goToNextRow()) {
            const id: string = set.getString(0);
            if (row === undefined || row.id !== id) {
              const locked: boolean = set.getLong(2) === 1;
              row = new PlaylistLockView(id, locked, locked ? undefined : set.getString(1), []);
              result.push(row);
            }
            if (!row.locked && !set.isColumnNull(3)) {
              row.itemIds.push(set.getString(3));
            }
          }
          return result;
        }), relationalStore.TransactionType.DEFERRED);
  }

  async verifyPlaylistReadPin(playlistId: string, pin: string, window: PlaylistReadWindow, confirmed: () => boolean):
    Promise<PlaylistLockResult> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const foreground: number = lock.foregroundSession();
    if (this.closing || foreground < 0 || !window.isCurrent() || !confirmed()) {
      return PlaylistLockResult.DENIED;
    }
    const request: number = ++this.readRequest;
    if (!PrivacyLockService.isValidPin(pin)) {
      return PlaylistLockResult.DENIED;
    }
    const current = (): boolean => !this.closing && request === this.readRequest && window.isCurrent() &&
      lock.foregroundSession() === foreground && confirmed();
    const policy: StoredPolicy | PlaylistLockResult = await this.transaction(
      async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
        const active: StoredPolicy | PlaylistLockResult = await this.activePolicyForRead(tx, playlistId, current);
        if (!(active instanceof StoredPolicy)) {
          return active;
        }
        const failures: number | PlaylistLockResult = await this.pinFailures(tx, active.key, this.readUptime());
        return typeof failures === 'number' ? active : failures;
      }, relationalStore.TransactionType.IMMEDIATE, current);
    if (!current()) {
      return PlaylistLockResult.DENIED;
    }
    if (!(policy instanceof StoredPolicy)) {
      return policy;
    }
    const verified: PlaylistVerifierResult = await this.assets.verifyPin(policy.key, pin, current);
    if (!current()) {
      return PlaylistLockResult.DENIED;
    }
    if (verified !== PlaylistVerifierResult.PRESENT && verified !== PlaylistVerifierResult.PIN_MISMATCH) {
      return this.assetFailure(verified);
    }
    return this.enqueue(async (): Promise<PlaylistLockResult> => {
      const settled: PlaylistLockResult =
        await this.settlePinCheck(policy, verified === PlaylistVerifierResult.PRESENT, current);
      if (!current()) {
        return PlaylistLockResult.DENIED;
      }
      if (settled !== PlaylistLockResult.APPLIED) {
        return settled;
      }
      const expiresAt: number = this.readUptime() + PLAYLIST_READ_GRANT_MS;
      if (!Number.isSafeInteger(expiresAt) || expiresAt < PLAYLIST_READ_GRANT_MS) {
        return PlaylistLockResult.FAILED;
      }
      const grant: PlaylistReadGrant = new PlaylistReadGrant(policy, window, foreground, expiresAt);
      this.clearReadGrant();
      this.readGrant = grant;
      this.scheduleReadGrantExpiry(grant);
      return PlaylistLockResult.APPLIED;
    });
  }

  readProtectedPlaylist(playlistId: string, window: PlaylistReadWindow): Promise<PlaylistLockView | PlaylistLockResult> {
    const grant: PlaylistReadGrant | undefined = this.readGrant;
    if (grant === undefined || grant.window !== window || grant.policy.key.playlistId !== playlistId ||
      !this.isReadGrantCurrent(grant)) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    const current = (): boolean => this.isReadGrantCurrent(grant);
    return this.enqueue(async (): Promise<PlaylistLockView | PlaylistLockResult> => {
      if (!current()) {
        return PlaylistLockResult.DENIED;
      }
      const result: PlaylistLockView | PlaylistLockResult = await this.transaction(
        async (tx: relationalStore.Transaction): Promise<PlaylistLockView | PlaylistLockResult> => {
          const policy: StoredPolicy | PlaylistLockResult = await this.activePolicyForRead(tx, playlistId, current);
          if (!(policy instanceof StoredPolicy)) {
            return policy;
          }
          if (!this.sameReadPolicy(grant.policy, policy)) {
            return PlaylistLockResult.DENIED;
          }
          return this.withRows(tx, 'SELECT p.name, m.media_id FROM saved_playlist p ' +
            'LEFT JOIN saved_playlist_member m ON m.playlist_id = p.id WHERE p.id = ? ORDER BY m.position',
            [playlistId], (set: relationalStore.ResultSet): PlaylistLockView | PlaylistLockResult => {
              if (!set.goToNextRow()) {
                return PlaylistLockResult.NOT_FOUND;
              }
              const view: PlaylistLockView = new PlaylistLockView(playlistId, false, set.getString(0), []);
              do {
                if (!set.isColumnNull(1)) {
                  view.itemIds.push(set.getString(1));
                }
              } while (set.goToNextRow());
              return view;
            });
        }, relationalStore.TransactionType.DEFERRED, current);
      return current() ? result : PlaylistLockResult.DENIED;
    });
  }

  private settlePinCheck(policy: StoredPolicy, matched: boolean, current: () => boolean): Promise<PlaylistLockResult> {
    return this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      const latest: StoredPolicy | PlaylistLockResult = await this.activePolicyForRead(tx, policy.key.playlistId, current);
      if (!(latest instanceof StoredPolicy)) {
        return latest;
      }
      if (!this.sameReadPolicy(policy, latest)) {
        return PlaylistLockResult.DENIED;
      }
      const now: number = this.readUptime();
      const failures: number | PlaylistLockResult = await this.pinFailures(tx, latest.key, now);
      if (typeof failures !== 'number') {
        return failures;
      }
      if (matched) {
        if (failures > 0) {
          await this.clearPinFailures(tx, latest.key);
        }
        return PlaylistLockResult.APPLIED;
      }
      await this.recordPinFailure(tx, latest.key, Math.min(failures + 1, Number.MAX_SAFE_INTEGER), now);
      return PlaylistLockResult.DENIED;
    }, relationalStore.TransactionType.IMMEDIATE, current);
  }

  private async pinFailures(tx: relationalStore.Transaction, key: PlaylistVerifierKey, now: number):
    Promise<number | PlaylistLockResult> {
    if (!Number.isSafeInteger(now) || now < 0) {
      return PlaylistLockResult.FAILED;
    }
    const retry: StoredPinRetry | undefined = await this.withRows(tx,
      'SELECT fail_count, retry_until FROM playlist_pin_retry ' + RETRY_POLICY,
      [key.playlistId, key.alias, key.enableOperation], (set: relationalStore.ResultSet): StoredPinRetry | undefined =>
        set.goToNextRow() ? new StoredPinRetry(set.getLong(0), set.getLong(1)) : undefined);
    if (retry === undefined) {
      return 0;
    }
    if (!Number.isSafeInteger(retry.failures) || retry.failures <= 0) {
      return PlaylistLockResult.FAILED;
    }
    const delay: number = pinRetryDelayMs(retry.failures);
    if (!Number.isSafeInteger(retry.retryUntil) || (delay === 0 ? retry.retryUntil !== 0 : retry.retryUntil < delay)) {
      return PlaylistLockResult.FAILED;
    }
    if (delay > 0 && now < retry.retryUntil - delay) {
      // Startup uptime moved backwards. Renew the same bounded delay without counting an attempt.
      await this.recordPinFailure(tx, key, retry.failures, now);
      return PlaylistLockResult.RETRY_LATER;
    }
    return delay > 0 && now < retry.retryUntil ? PlaylistLockResult.RETRY_LATER : retry.failures;
  }

  private async recordPinFailure(tx: relationalStore.Transaction, key: PlaylistVerifierKey, failures: number, now: number):
    Promise<void> {
    const delay: number = pinRetryDelayMs(failures);
    const until: number = delay === 0 ? 0 : now + delay;
    if (!Number.isSafeInteger(until)) {
      throw new Error('Invalid playlist PIN retry deadline');
    }
    await tx.execute('INSERT OR REPLACE INTO playlist_pin_retry ' +
      '(playlist_id, alias, enable_operation, fail_count, retry_until) VALUES (?, ?, ?, ?, ?)',
      [key.playlistId, key.alias, key.enableOperation, failures, until]);
  }

  private async clearPinFailures(tx: relationalStore.Transaction, key: PlaylistVerifierKey): Promise<void> {
    await tx.execute('DELETE FROM playlist_pin_retry ' + RETRY_POLICY, [key.playlistId, key.alias, key.enableOperation]);
  }

  private async activePolicyForRead(tx: relationalStore.Transaction, playlistId: string, current: () => boolean):
    Promise<StoredPolicy | PlaylistLockResult> {
    if (!current()) {
      return PlaylistLockResult.DENIED;
    }
    const version: number | undefined = await this.importedVersion(tx);
    if (version === undefined || !Number.isInteger(version) || version < 1) {
      return PlaylistLockResult.PENDING;
    }
    const policy: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
    return current() && policy?.phase === PolicyPhase.ACTIVE ? policy : PlaylistLockResult.DENIED;
  }

  private sameReadPolicy(left: StoredPolicy, right: StoredPolicy): boolean {
    return left.key.playlistId === right.key.playlistId && left.key.alias === right.key.alias &&
      left.key.enableOperation === right.key.enableOperation && left.operationId === right.operationId;
  }

  private readUptime(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
  }

  private isReadGrantCurrent(grant: PlaylistReadGrant): boolean {
    const now: number = this.readUptime();
    return !this.closing && this.readGrant === grant && grant.window.isCurrent() &&
      PrivacyLockService.instance().foregroundSession() === grant.foreground && now >= 0 && now < grant.expiresAt;
  }

  private clearReadGrant(): void {
    if (this.readGrantTimer >= 0) {
      clearTimeout(this.readGrantTimer);
      this.readGrantTimer = -1;
    }
    this.readGrant = undefined;
  }

  private scheduleReadGrantExpiry(grant: PlaylistReadGrant): void {
    this.readGrantTimer = setTimeout((): void => {
      if (this.readGrant === grant) {
        if (this.isReadGrantCurrent(grant)) {
          this.scheduleReadGrantExpiry(grant);
        } else {
          this.clearReadGrant();
          grant.window.onGrantExpired();
        }
      }
    }, Math.max(0, grant.expiresAt - this.readUptime()));
  }

  /** A setup stays public until an owned verifier and the active policy have both committed. */
  enablePlaylistPinWithSetup(playlistId: string, operationId: string, pin: string, confirmation: string,
    window: PlaylistReadWindow, approved: () => boolean): Promise<PlaylistLockResult> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const foreground: number = lock.foregroundSession();
    const current = (): boolean => !this.closing && foreground >= 0 && window.isCurrent() &&
      lock.foregroundSession() === foreground && approved();
    if (!current() || pin !== confirmation || !PrivacyLockService.isValidPin(pin) ||
      playlistId.length === 0 || operationId.length === 0) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    const submit = async (): Promise<PlaylistLockResult> => {
      const key: PlaylistVerifierKey | PlaylistLockResult = await this.preparePinSetup(playlistId, operationId, current);
      if (!(key instanceof PlaylistVerifierKey)) {
        return key;
      }
      if (!current()) {
        return PlaylistLockResult.DENIED;
      }
      const proof: PlaylistVerifierResult = await this.provePinSetup(key, pin, current);
      if (!current()) {
        return PlaylistLockResult.DENIED;
      }
      if (proof !== PlaylistVerifierResult.PRESENT && proof !== PlaylistVerifierResult.PIN_MISMATCH) {
        return this.assetFailure(proof);
      }
      const matched: boolean = proof === PlaylistVerifierResult.PRESENT;
      const result: PlaylistLockResult = await this.activatePinSetup(key, matched, current);
      if (result !== PlaylistLockResult.UNCERTAIN || !matched || !current()) {
        return result;
      }
      return this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
        const policy: StoredPolicy | undefined = await this.readPolicy(tx, key.playlistId);
        return policy?.phase === PolicyPhase.ACTIVE && this.samePinSetup(policy.key, key) &&
          await this.readPinSetup(tx, key.playlistId) === undefined ? PlaylistLockResult.APPLIED :
          PlaylistLockResult.UNCERTAIN;
      }, relationalStore.TransactionType.DEFERRED, current);
    };
    // Different windows can open different RDB handles in this app process.
    const task: Promise<PlaylistLockResult> = PlaylistLockRepository.pinSetups.then(submit);
    PlaylistLockRepository.pinSetups = task.then((): void => {}, (): void => {});
    return task;
  }

  private preparePinSetup(playlistId: string, operationId: string, current: () => boolean):
    Promise<PlaylistVerifierKey | PlaylistLockResult> {
    return this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistVerifierKey | PlaylistLockResult> => {
      if (!await this.playlistExists(tx, playlistId)) {
        return PlaylistLockResult.NOT_FOUND;
      }
      if (await this.readPolicy(tx, playlistId) !== undefined) {
        return PlaylistLockResult.CONFLICT;
      }
      const existing: PlaylistVerifierKey | undefined = await this.readPinSetup(tx, playlistId);
      if (existing !== undefined) {
        const failures: number | PlaylistLockResult = await this.pinFailures(tx, existing, this.readUptime());
        return typeof failures === 'number' ? existing : failures;
      }
      const key: PlaylistVerifierKey = new PlaylistVerifierKey(playlistId,
        'lock.playlist.' + util.generateRandomUUID(true), operationId);
      await tx.execute('INSERT INTO playlist_pin_setup (playlist_id, alias, enable_operation) VALUES (?, ?, ?)',
        [key.playlistId, key.alias, key.enableOperation]);
      return key;
    }, relationalStore.TransactionType.IMMEDIATE, current);
  }

  private async provePinSetup(key: PlaylistVerifierKey, pin: string, current: () => boolean):
    Promise<PlaylistVerifierResult> {
    const observed: PlaylistVerifierResult = await this.assets.verifyPin(key, pin, current);
    if (observed !== PlaylistVerifierResult.ABSENT || !current()) {
      return observed;
    }
    const material: Uint8Array | undefined = await this.assets.createPinMaterial(pin);
    try {
      if (!current()) {
        return PlaylistVerifierResult.DENIED;
      }
      if (material === undefined) {
        return PlaylistVerifierResult.REJECTED;
      }
      const written: PlaylistVerifierResult = await this.assets.write(key, material, current);
      if (!current() || (written !== PlaylistVerifierResult.CONFLICT && written !== PlaylistVerifierResult.UNKNOWN)) {
        return written;
      }
      // A racing add or lost acknowledgement can only be reused by proving the PIN on the exact owned record.
      return await this.assets.verifyPin(key, pin, current);
    } finally {
      material?.fill(0);
    }
  }

  private activatePinSetup(key: PlaylistVerifierKey, matched: boolean, current: () => boolean):
    Promise<PlaylistLockResult> {
    return this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      const old: StoredPolicy | undefined = await this.readPolicy(tx, key.playlistId);
      if (old !== undefined) {
        return matched && old.phase === PolicyPhase.ACTIVE && this.samePinSetup(old.key, key) ?
          PlaylistLockResult.APPLIED : PlaylistLockResult.DENIED;
      }
      const setup: PlaylistVerifierKey | undefined = await this.readPinSetup(tx, key.playlistId);
      if (setup === undefined || !this.samePinSetup(setup, key)) {
        return PlaylistLockResult.CONFLICT;
      }
      const now: number = this.readUptime();
      const failures: number | PlaylistLockResult = await this.pinFailures(tx, key, now);
      if (typeof failures !== 'number') {
        return failures;
      }
      if (!matched) {
        await this.recordPinFailure(tx, key, Math.min(failures + 1, Number.MAX_SAFE_INTEGER), now);
        return PlaylistLockResult.DENIED;
      }
      await tx.execute('INSERT INTO lock_policy ' +
        '(playlist_id, scope, alias, enable_operation, phase, operation_id) VALUES (?, ?, ?, ?, ?, ?)',
        [key.playlistId, 'playlist', key.alias, key.enableOperation, PolicyPhase.ACTIVE, key.enableOperation]);
      await tx.execute('DELETE FROM playlist_pin_setup ' + RETRY_POLICY, [key.playlistId, key.alias, key.enableOperation]);
      await this.clearPinFailures(tx, key);
      return PlaylistLockResult.APPLIED;
    }, relationalStore.TransactionType.IMMEDIATE, current);
  }

  private samePinSetup(first: PlaylistVerifierKey, second: PlaylistVerifierKey): boolean {
    return first.playlistId === second.playlistId && first.alias === second.alias &&
      first.enableOperation === second.enableOperation;
  }

  private readPinSetup(tx: relationalStore.Transaction, playlistId: string): Promise<PlaylistVerifierKey | undefined> {
    return this.withRows(tx, 'SELECT alias, enable_operation FROM playlist_pin_setup WHERE playlist_id = ?',
      [playlistId], (rows: relationalStore.ResultSet): PlaylistVerifierKey | undefined =>
        rows.goToNextRow() ? new PlaylistVerifierKey(playlistId, rows.getString(0), rows.getString(1)) : undefined);
  }

  /** confirmed follows the explicitly selected list and operation until settlement. */
  async enablePlaylistPin(playlistId: string, operationId: string, pin: string, confirmation: string,
    window: PlaylistReadWindow, confirmed: () => boolean): Promise<PlaylistLockResult> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const foreground: number = lock.foregroundSession();
    const current = (): boolean => !this.closing && foreground >= 0 && window.isCurrent() &&
      lock.foregroundSession() === foreground && confirmed();
    if (!current() || pin !== confirmation || !PrivacyLockService.isValidPin(pin)) {
      return PlaylistLockResult.DENIED;
    }
    if (playlistId.length === 0 || operationId.length === 0) {
      return PlaylistLockResult.CONFLICT;
    }
    const inspected: StoredPolicy | PlaylistLockResult = await this.transaction(
      async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
        if (!await this.playlistExists(tx, playlistId)) {
          return PlaylistLockResult.NOT_FOUND;
        }
        const policy: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
        if (policy === undefined) {
          return PlaylistLockResult.APPLIED;
        }
        // Active policies use the normal read verifier and its retry budget.
        return policy.operationId === operationId && policy.phase === PolicyPhase.ENABLING ?
          policy : PlaylistLockResult.CONFLICT;
      }, relationalStore.TransactionType.DEFERRED, current);
    if (!current()) {
      return PlaylistLockResult.DENIED;
    }
    if (!(inspected instanceof StoredPolicy) && inspected !== PlaylistLockResult.APPLIED) {
      return inspected;
    }
    const expectedPolicy: StoredPolicy | undefined = inspected instanceof StoredPolicy ? inspected : undefined;
    let material: Uint8Array | undefined;
    if (expectedPolicy === undefined) {
      material = await this.assets.createPinMaterial(pin);
      if (!current()) {
        material?.fill(0);
        return PlaylistLockResult.DENIED;
      }
      if (material === undefined) {
        return PlaylistLockResult.FAILED;
      }
    }
    const result: PlaylistLockResult =
      await this.enqueueEnable(playlistId, operationId, material, current, pin, expectedPolicy);
    return current() ? result : PlaylistLockResult.DENIED;
  }

  enable(playlistId: string, operationId: string, verifier: Uint8Array, confirmed: () => boolean):
    Promise<PlaylistLockResult> {
    return this.enqueueEnable(playlistId, operationId, verifier.slice(), confirmed);
  }

  private enqueueEnable(playlistId: string, operationId: string, material: Uint8Array | undefined,
    confirmed: () => boolean, enrollmentPin?: string, expectedPolicy?: StoredPolicy): Promise<PlaylistLockResult> {
    return this.enqueue(async (): Promise<PlaylistLockResult> => {
      try {
        if (operationId.length === 0 || material?.length === 0) {
          return PlaylistLockResult.CONFLICT;
        }
        if (enrollmentPin !== undefined && !confirmed()) {
          return PlaylistLockResult.DENIED;
        }
        const prepared: StoredPolicy | PlaylistLockResult = await this.transaction(
          async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
            if (!await this.playlistExists(tx, playlistId)) {
              return PlaylistLockResult.NOT_FOUND;
            }
            const current: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
            if (!confirmed()) {
              return PlaylistLockResult.DENIED;
            }
            if (enrollmentPin !== undefined) {
              if (expectedPolicy === undefined ? current !== undefined :
                current === undefined || current.phase !== PolicyPhase.ENABLING ||
                !this.sameReadPolicy(expectedPolicy, current)) {
                return PlaylistLockResult.CONFLICT;
              }
            }
            if (current !== undefined) {
              if (current.operationId !== operationId) {
                return PlaylistLockResult.CONFLICT;
              }
              return current.phase === PolicyPhase.ENABLING || current.phase === PolicyPhase.ACTIVE ?
                current : PlaylistLockResult.CONFLICT;
            }
            if (await this.readPinSetup(tx, playlistId) !== undefined) {
              return PlaylistLockResult.PENDING;
            }
            const key: PlaylistVerifierKey =
              new PlaylistVerifierKey(playlistId, 'lock.playlist.' + util.generateRandomUUID(true), operationId);
            await tx.execute('INSERT INTO lock_policy ' +
              '(playlist_id, scope, alias, enable_operation, phase, operation_id) VALUES (?, ?, ?, ?, ?, ?)',
              [key.playlistId, 'playlist', key.alias, key.enableOperation, PolicyPhase.ENABLING, operationId]);
            return new StoredPolicy(key, PolicyPhase.ENABLING, operationId);
          }, relationalStore.TransactionType.IMMEDIATE, enrollmentPin === undefined ? undefined : confirmed);
        if (!(prepared instanceof StoredPolicy)) {
          return prepared;
        }
        if (!confirmed()) {
          return PlaylistLockResult.DENIED;
        }
        if (enrollmentPin !== undefined) {
          // Keep the owned material until the asynchronous Asset submission settles.
          return await this.completePinEnrollment(prepared, material, enrollmentPin, confirmed,
            expectedPolicy !== undefined);
        }
        if (material === undefined) {
          return PlaylistLockResult.FAILED;
        }
        const stored: PlaylistVerifierResult = prepared.phase === PolicyPhase.ACTIVE ?
          await this.assets.confirmExisting(prepared.key, material, confirmed) :
          await this.assets.write(prepared.key, material, confirmed);
        if (stored !== PlaylistVerifierResult.PRESENT) {
          return this.assetFailure(stored);
        }
        if (!confirmed()) {
          return PlaylistLockResult.DENIED;
        }
        return prepared.phase === PolicyPhase.ACTIVE ? PlaylistLockResult.APPLIED : this.finish(prepared, confirmed);
      } finally {
        material?.fill(0);
      }
    });
  }

  private async completePinEnrollment(policy: StoredPolicy, material: Uint8Array | undefined, pin: string,
    confirmed: () => boolean, resumed: boolean): Promise<PlaylistLockResult> {
    if (!resumed) {
      if (material === undefined) {
        return PlaylistLockResult.FAILED;
      }
      return this.finishPinEnrollment(policy, await this.assets.write(policy.key, material, confirmed), confirmed);
    }
    // A retry compares with the stored salt and only generates material for an empty pending intent.
    const stored: PlaylistVerifierResult = await this.assets.verifyPin(policy.key, pin, confirmed);
    if (!confirmed()) {
      return PlaylistLockResult.DENIED;
    }
    if (stored !== PlaylistVerifierResult.ABSENT) {
      return this.finishPinEnrollment(policy, stored, confirmed);
    }
    const verifier: Uint8Array | undefined = await this.assets.createPinMaterial(pin);
    try {
      if (!confirmed()) {
        return PlaylistLockResult.DENIED;
      }
      if (verifier === undefined) {
        return PlaylistLockResult.FAILED;
      }
      return this.finishPinEnrollment(policy, await this.assets.write(policy.key, verifier, confirmed), confirmed);
    } finally {
      verifier?.fill(0);
    }
  }

  private finishPinEnrollment(policy: StoredPolicy, stored: PlaylistVerifierResult, confirmed: () => boolean):
    Promise<PlaylistLockResult> {
    if (!confirmed()) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    // The retry verifier reports a mismatch separately when that slice is present.
    if (String(stored) === 'pin_mismatch') {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    return stored === PlaylistVerifierResult.PRESENT ? this.finish(policy, confirmed) :
      Promise.resolve(this.assetFailure(stored));
  }

  /** Settle a previously committed and approved intent. No protected content is returned. */
  settlePlaylistPinChange(playlistId: string): Promise<PlaylistLockResult> {
    return this.enqueue(async (): Promise<PlaylistLockResult> => {
      const policy: StoredPolicy | PlaylistLockResult = await this.transaction(
        async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
          const row: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
          return row?.phase === PolicyPhase.ENABLING || row?.phase === PolicyPhase.UNLOCKING ?
            row : PlaylistLockResult.NOT_FOUND;
        }, relationalStore.TransactionType.DEFERRED);
      if (!(policy instanceof StoredPolicy)) {
        return policy;
      }
      if (policy.phase === PolicyPhase.UNLOCKING) {
        return this.finishAssetRemoval(policy);
      }
      const verifier: PlaylistVerifierResult = await this.assets.inspect(policy.key);
      return verifier === PlaylistVerifierResult.PRESENT ? this.finish(policy) : this.assetFailure(verifier);
    });
  }

  /** The grant supplies the policy identity and must still be live when the intent commits. */
  removePlaylistPin(playlistId: string, operationId: string, window: PlaylistReadWindow,
    approved: () => boolean): Promise<PlaylistLockResult> {
    const grant: PlaylistReadGrant | undefined = this.readGrant;
    if (grant === undefined || grant.window !== window || grant.policy.key.playlistId !== playlistId) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    const current = (): boolean => this.isReadGrantCurrent(grant) && approved();
    if (!current()) {
      return Promise.resolve(PlaylistLockResult.DENIED);
    }
    return this.beginProtectionRemoval(playlistId, grant.policy.key.alias, operationId, false, current, grant.policy);
  }

  removeProtection(playlistId: string, policyAlias: string, operationId: string, deletePlaylist: boolean,
    authorized: () => boolean): Promise<PlaylistLockResult> {
    return this.beginProtectionRemoval(playlistId, policyAlias, operationId, deletePlaylist, authorized);
  }

  private beginProtectionRemoval(playlistId: string, policyAlias: string, operationId: string,
    deletePlaylist: boolean, authorized: () => boolean, expectedPolicy?: StoredPolicy): Promise<PlaylistLockResult> {
    return this.enqueue(async (): Promise<PlaylistLockResult> => {
      if (operationId.length === 0 || policyAlias.length === 0) {
        return PlaylistLockResult.CONFLICT;
      }
      const phase: PolicyPhase = deletePlaylist ? PolicyPhase.DELETING : PolicyPhase.UNLOCKING;
      const prepared: StoredPolicy | PlaylistLockResult = await this.transaction(
        async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
          const current: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
          if (current === undefined) {
            return PlaylistLockResult.NOT_FOUND;
          }
          if (current.key.alias !== policyAlias || !authorized() ||
            (expectedPolicy !== undefined && !this.sameReadPolicy(expectedPolicy, current))) {
            return PlaylistLockResult.DENIED;
          }
          if (current.phase !== PolicyPhase.ACTIVE) {
            return current.phase === phase && current.operationId === operationId ?
              current : PlaylistLockResult.CONFLICT;
          }
          await tx.execute('UPDATE lock_policy SET phase = ?, operation_id = ? WHERE playlist_id = ?',
            [phase, operationId, playlistId]);
          return new StoredPolicy(current.key, phase, operationId);
        }, relationalStore.TransactionType.IMMEDIATE, expectedPolicy === undefined ? undefined : authorized);
      return prepared instanceof StoredPolicy ? this.finishAssetRemoval(prepared) : prepared;
    });
  }

  recoverPending(playlistId: string, operationId: string): Promise<PlaylistLockResult> {
    return this.enqueue(async (): Promise<PlaylistLockResult> => {
      const current: StoredPolicy | PlaylistLockResult = await this.transaction(
        async (tx: relationalStore.Transaction): Promise<StoredPolicy | PlaylistLockResult> => {
          const row: StoredPolicy | undefined = await this.readPolicy(tx, playlistId);
          if (row === undefined) {
            return PlaylistLockResult.NOT_FOUND;
          }
          return row.operationId === operationId ? row : PlaylistLockResult.CONFLICT;
        }, relationalStore.TransactionType.DEFERRED);
      return current instanceof StoredPolicy ? this.recoverPolicy(current) : current;
    });
  }

  recoverPendingOperations(): Promise<PlaylistLockRecovery[] | PlaylistLockResult> {
    return this.enqueue(async (): Promise<PlaylistLockRecovery[] | PlaylistLockResult> => {
      const pending: StoredPolicy[] | PlaylistLockResult = await this.transaction(
        (tx: relationalStore.Transaction): Promise<StoredPolicy[]> => this.withRows(tx,
          SELECT_POLICY + 'WHERE scope = ? AND phase IN (?, ?, ?) ORDER BY playlist_id',
          ['playlist', PolicyPhase.ENABLING, PolicyPhase.UNLOCKING, PolicyPhase.DELETING],
          (set: relationalStore.ResultSet): StoredPolicy[] => {
            const policies: StoredPolicy[] = [];
            while (set.goToNextRow()) {
              policies.push(this.decodePolicy(set));
            }
            return policies;
          }), relationalStore.TransactionType.DEFERRED);
      if (!Array.isArray(pending)) {
        return pending;
      }
      const results: PlaylistLockRecovery[] = [];
      for (const policy of pending) {
        results.push(new PlaylistLockRecovery(policy.key.playlistId, await this.recoverPolicy(policy)));
      }
      return results;
    });
  }

  private async recoverPolicy(policy: StoredPolicy): Promise<PlaylistLockResult> {
    if (policy.phase === PolicyPhase.ENABLING || policy.phase === PolicyPhase.ACTIVE) {
      const attributes: PlaylistVerifierResult = await this.assets.inspect(policy.key);
      return policy.phase === PolicyPhase.ACTIVE && attributes === PlaylistVerifierResult.PRESENT ?
        PlaylistLockResult.APPLIED : this.assetFailure(attributes);
    }
    return this.finishAssetRemoval(policy);
  }

  private async finishAssetRemoval(policy: StoredPolicy): Promise<PlaylistLockResult> {
    const removed: PlaylistVerifierResult = await this.assets.remove(policy.key);
    return removed === PlaylistVerifierResult.ABSENT ? this.finish(policy) : this.assetFailure(removed);
  }

  private finish(policy: StoredPolicy, confirmed?: () => boolean): Promise<PlaylistLockResult> {
    if (policy.phase !== PolicyPhase.ENABLING && policy.phase !== PolicyPhase.UNLOCKING &&
      policy.phase !== PolicyPhase.DELETING) {
      return Promise.resolve(PlaylistLockResult.CONFLICT);
    }
    return this.transaction(async (tx: relationalStore.Transaction): Promise<PlaylistLockResult> => {
      const current: StoredPolicy | undefined = await this.readPolicy(tx, policy.key.playlistId);
      if (current === undefined || current.phase !== policy.phase || current.operationId !== policy.operationId ||
        current.key.alias !== policy.key.alias || current.key.enableOperation !== policy.key.enableOperation) {
        return PlaylistLockResult.CONFLICT;
      }
      const playlistId: string = policy.key.playlistId;
      if (policy.phase === PolicyPhase.ENABLING) {
        await tx.execute('UPDATE lock_policy SET phase = ? WHERE playlist_id = ?', [PolicyPhase.ACTIVE, playlistId]);
      } else {
        await this.clearPinFailures(tx, current.key);
        await tx.execute('DELETE FROM lock_policy WHERE playlist_id = ?', [playlistId]);
        if (policy.phase === PolicyPhase.DELETING) {
          await this.deletePlaylistRows(tx, playlistId);
        }
      }
      return PlaylistLockResult.APPLIED;
    }, relationalStore.TransactionType.IMMEDIATE, confirmed);
  }

  private assetFailure(result: PlaylistVerifierResult): PlaylistLockResult {
    if (result === PlaylistVerifierResult.DENIED) {
      return PlaylistLockResult.DENIED;
    }
    if (result === PlaylistVerifierResult.CONFLICT) {
      return PlaylistLockResult.CONFLICT;
    }
    return result === PlaylistVerifierResult.REJECTED ? PlaylistLockResult.FAILED : PlaylistLockResult.PENDING;
  }

  private async insertPlaylist(tx: relationalStore.Transaction, id: string, name: string, ordinal: number,
    createdAt: number, updatedAt: number, completionBehavior?: CompletionBehavior): Promise<void> {
    await tx.execute('INSERT INTO saved_playlist (id, name, ordinal, created_at, updated_at, completion_behavior) ' +
      'VALUES (?, ?, ?, ?, ?, ?)', [id, name, ordinal, createdAt, updatedAt, completionBehavior ?? null]);
  }

  private async deletePlaylistRows(tx: relationalStore.Transaction, id: string): Promise<void> {
    await tx.execute('DELETE FROM saved_playlist_member WHERE playlist_id = ?', [id]);
    await tx.execute('DELETE FROM saved_playlist WHERE id = ?', [id]);
  }

  private async writeMembers(tx: relationalStore.Transaction, id: string, itemIds: string[],
    startPosition: number = 0): Promise<void> {
    for (let i: number = 0; i < itemIds.length; i++) {
      await tx.execute('INSERT INTO saved_playlist_member (playlist_id, position, media_id) VALUES (?, ?, ?)',
        [id, startPosition + i, itemIds[i]]);
    }
  }

  private playlistExists(tx: relationalStore.Transaction, id: string): Promise<boolean> {
    return this.withRows(tx, 'SELECT id FROM saved_playlist WHERE id = ?', [id],
      (set: relationalStore.ResultSet): boolean => set.goToNextRow());
  }

  private readPolicy(tx: relationalStore.Transaction, id: string): Promise<StoredPolicy | undefined> {
    return this.withRows(tx, SELECT_POLICY + 'WHERE scope = ? AND playlist_id = ?', ['playlist', id],
      (set: relationalStore.ResultSet): StoredPolicy | undefined =>
        set.goToNextRow() ? this.decodePolicy(set) : undefined);
  }

  private decodePolicy(set: relationalStore.ResultSet): StoredPolicy {
    return new StoredPolicy(new PlaylistVerifierKey(set.getString(0), set.getString(1), set.getString(2)),
      set.getString(3) as PolicyPhase, set.getString(4));
  }

  private async withRows<T>(tx: relationalStore.Transaction, sql: string, args: relationalStore.ValueType[],
    read: (set: relationalStore.ResultSet) => T): Promise<T> {
    const set: relationalStore.ResultSet = await tx.querySql(sql, args);
    try {
      return read(set);
    } finally {
      set.close();
    }
  }

  private transaction<T>(work: (tx: relationalStore.Transaction) => Promise<T>,
    transactionType: relationalStore.TransactionType = relationalStore.TransactionType.IMMEDIATE,
    confirmed?: () => boolean, allowPendingDocumentWrite: boolean = false): Promise<T | PlaylistLockResult> {
    return this.enqueueTransaction(async (): Promise<T | PlaylistLockResult> => {
      let tx: relationalStore.Transaction | undefined;
      let commitStarted: boolean = false;
      try {
        tx = await this.store.createTransaction({ transactionType });
        if (!allowPendingDocumentWrite && await this.withRows(tx, PENDING_DOCUMENT_WRITE, [],
          (set: relationalStore.ResultSet): boolean => set.goToNextRow())) {
          return this.rollback(tx, PlaylistLockResult.PENDING);
        }
        const result: T = await work(tx);
        if (confirmed !== undefined && !confirmed()) {
          return this.rollback(tx, PlaylistLockResult.DENIED);
        }
        commitStarted = true;
        await tx.commit();
        return result;
      } catch (_err) {
        const failed: PlaylistLockResult = commitStarted ? PlaylistLockResult.UNCERTAIN : PlaylistLockResult.FAILED;
        return tx === undefined ? failed : this.rollback(tx, failed);
      }
    });
  }

  private async rollback(tx: relationalStore.Transaction, result: PlaylistLockResult): Promise<PlaylistLockResult> {
    try {
      await tx.rollback();
      return result;
    } catch (_err) {
      return PlaylistLockResult.UNCERTAIN;
    }
  }

  private enqueueTransaction<T>(work: () => Promise<T>): Promise<T> {
    // Reads must see the committed pending policy while the Asset request settles.
    const result: Promise<T> = PlaylistLockRepository.transactions.then(work);
    PlaylistLockRepository.transactions = result.then((): void => {}, (): void => {});
    return result;
  }

  private enqueue<T>(operation: () => Promise<T>): Promise<T> {
    const result: Promise<T> = PlaylistLockRepository.operations.then(operation);
    PlaylistLockRepository.operations = result.then((): void => {}, (): void => {});
    return result;
  }
}
