import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { MediaEntry } from '../../data/LibraryRepository';

export const RECENT_PAGE_SIZE: number = 50;
const WRITE_BATCH: number = 200;
const SCHEMA_VERSION: number = 1;
const SELECT_KEYS: string = 'SELECT id, date_added, rank FROM recent_keys';
const KEYSET: string = ' WHERE (date_added, rank) < (?, ?)';
const ORDER: string = ' ORDER BY date_added DESC, rank DESC LIMIT 50';

export class RecentKey {
  readonly id: string;
  readonly dateAdded: number;
  readonly rank: number;

  constructor(id: string, dateAdded: number, rank: number) {
    this.id = id;
    this.dateAdded = dateAdded;
    this.rank = rank;
  }
}

export class RecentListWindow {
  entries: MediaEntry[];
  authority: MediaEntry[];
  authorityCount: number;
  readonly restoreGeneration: number;
  limit: number;
  revision: number | undefined = undefined;
  indexRequested: boolean = false;
  loading: boolean = false;

  constructor(entries: MediaEntry[], authority: MediaEntry[], restoreGeneration: number, limit: number) {
    this.entries = entries;
    this.authority = authority;
    this.authorityCount = authority.length;
    this.restoreGeneration = restoreGeneration;
    this.limit = limit;
  }

  matches(entries: MediaEntry[]): boolean {
    return this.entries.length === entries.length && entries.every((entry: MediaEntry, index: number): boolean =>
      entry.id === this.entries[index].id && entry.dateAdded === this.entries[index].dateAdded);
  }

  verify(keys: RecentKey[] | undefined, offset: number): MediaEntry[] | undefined {
    const expected: MediaEntry[] = this.entries.slice(offset, offset + RECENT_PAGE_SIZE);
    if (keys === undefined || keys.length !== expected.length) {
      return undefined;
    }
    for (let index: number = 0; index < keys.length; index++) {
      if (keys[index].id !== expected[index].id || keys[index].dateAdded !== expected[index].dateAdded ||
        keys[index].rank !== -(offset + index) || expected[index].privateItem) {
        return undefined;
      }
    }
    return expected;
  }
}

/** The recent list is built from the public ordering already published by the library. */
export class RecentLibraryIndex {
  private static readonly shared: RecentLibraryIndex = new RecentLibraryIndex();

  static instance(): RecentLibraryIndex {
    return RecentLibraryIndex.shared;
  }

  private store: relationalStore.RdbStore | undefined = undefined;
  private nextRevision: number = 0;
  private installedRevision: number = 0;
  private operations: Promise<void> = Promise.resolve();

  private async open(context: common.UIAbilityContext): Promise<relationalStore.RdbStore> {
    if (this.store !== undefined) {
      return this.store;
    }
    const store: relationalStore.RdbStore = await relationalStore.getRdbStore(context,
      { name: 'library_recent_index_memory', securityLevel: relationalStore.SecurityLevel.S1, persist: false });
    try {
      await store.executeSql('CREATE TABLE IF NOT EXISTS recent_state (singleton INTEGER PRIMARY KEY ' +
        'CHECK (singleton = 1), schema_version INTEGER NOT NULL, revision INTEGER NOT NULL)');
      await store.executeSql('CREATE TABLE IF NOT EXISTS recent_keys (id TEXT PRIMARY KEY, ' +
        'date_added REAL NOT NULL, rank INTEGER NOT NULL UNIQUE)');
      await store.executeSql('CREATE INDEX IF NOT EXISTS recent_order ON recent_keys (date_added DESC, rank DESC)');
      this.store = store;
      return store;
    } catch (err) {
      await store.close();
      throw err as Error;
    }
  }

  build(context: common.UIAbilityContext, entries: MediaEntry[], current: () => boolean): Promise<number | undefined> {
    return this.enqueue((): Promise<number | undefined> => this.replace(context, entries, current));
  }

  /** Serialize transactions because the shared in-memory store locks tables during reads. */
  private enqueue<T>(operation: () => Promise<T>): Promise<T | undefined> {
    const task: Promise<T> = this.operations.then(operation);
    this.operations = task.then((): void => {}, (): void => {});
    return task.catch((): undefined => undefined);
  }

  private async replace(context: common.UIAbilityContext, entries: MediaEntry[], current: () => boolean):
    Promise<number | undefined> {
    if (!current()) {
      return undefined;
    }
    const unique: Set<string> = new Set<string>();
    for (const entry of entries) {
      if (entry.privateItem || entry.id.length === 0 || unique.has(entry.id) || !Number.isFinite(entry.dateAdded)) {
        return undefined;
      }
      unique.add(entry.id);
    }
    const store: relationalStore.RdbStore = await this.open(context);
    if (!current()) {
      return undefined;
    }
    const revision: number = ++this.nextRevision;
    const tx: relationalStore.Transaction = await store.createTransaction({
      transactionType: relationalStore.TransactionType.IMMEDIATE
    });
    let committed: boolean = false;
    try {
      await tx.execute('DELETE FROM recent_keys');
      for (let offset: number = 0; offset < entries.length; offset += WRITE_BATCH) {
        if (!current()) {
          return undefined;
        }
        const batch: relationalStore.ValuesBucket[] = [];
        const end: number = Math.min(offset + WRITE_BATCH, entries.length);
        for (let ordinal: number = offset; ordinal < end; ordinal++) {
          const entry: MediaEntry = entries[ordinal];
          batch.push({ id: entry.id, date_added: entry.dateAdded, rank: -ordinal });
        }
        if (await tx.batchInsert('recent_keys', batch) !== batch.length) {
          return undefined;
        }
      }
      if (!current()) {
        return undefined;
      }
      await tx.execute('DELETE FROM recent_state');
      await tx.execute('INSERT INTO recent_state VALUES (1, ?, ?)', [SCHEMA_VERSION, revision]);
      if (!current()) {
        return undefined;
      }
      await tx.commit();
      committed = true;
      this.installedRevision = current() ? revision : 0;
      return this.installedRevision === revision ? revision : undefined;
    } finally {
      if (!committed) {
        await tx.rollback();
      }
    }
  }

  private async withResult<T>(tx: relationalStore.Transaction, sql: string,
    args: relationalStore.ValueType[], read: (set: relationalStore.ResultSet) => T): Promise<T> {
    const set: relationalStore.ResultSet = await tx.querySql(sql, args);
    try {
      return read(set);
    } finally {
      set.close();
    }
  }

  private async readKeys(tx: relationalStore.Transaction, revision: number, tail?: RecentKey):
    Promise<RecentKey[] | undefined> {
    const current: boolean = await this.withResult(tx,
      'SELECT schema_version, revision FROM recent_state WHERE singleton = 1', [],
      (set: relationalStore.ResultSet): boolean => set.goToNextRow() &&
        set.getLong(0) === SCHEMA_VERSION && set.getLong(1) === revision);
    if (!current) {
      return undefined;
    }
    if (tail === undefined) {
      const schema: boolean = await this.withResult(tx,
        'SELECT COUNT(CASE WHEN name = ? THEN 1 END) AS state_tables, ' +
        'COUNT(CASE WHEN name = ? THEN 1 END) AS key_tables FROM sqlite_master WHERE type = ? AND name IN (?, ?)',
        ['recent_state', 'recent_keys', 'table', 'recent_state', 'recent_keys'],
        (set: relationalStore.ResultSet): boolean => set.goToNextRow() && set.getLong(0) === 1 && set.getLong(1) === 1);
      if (!schema) {
        return undefined;
      }
    }
    const sql: string = SELECT_KEYS + (tail === undefined ? '' : KEYSET) + ORDER;
    const args: relationalStore.ValueType[] = tail === undefined ? [] : [tail.dateAdded, tail.rank];
    return await this.withResult(tx, sql, args, (set: relationalStore.ResultSet): RecentKey[] => {
      const keys: RecentKey[] = [];
      while (set.goToNextRow()) {
        keys.push(new RecentKey(set.getString(0), set.getDouble(1), set.getLong(2)));
      }
      return keys;
    });
  }

  page(revision: number, tail?: RecentKey): Promise<RecentKey[] | undefined> {
    return this.enqueue((): Promise<RecentKey[] | undefined> => this.readPage(revision, tail));
  }

  private async readPage(revision: number, tail?: RecentKey): Promise<RecentKey[] | undefined> {
    if (revision <= 0 || revision !== this.installedRevision || this.store === undefined) {
      return undefined;
    }
    const tx: relationalStore.Transaction = await this.store.createTransaction({
      transactionType: relationalStore.TransactionType.DEFERRED
    });
    let committed: boolean = false;
    try {
      const keys: RecentKey[] | undefined = await this.readKeys(tx, revision, tail);
      await tx.commit();
      committed = true;
      return keys;
    } finally {
      if (!committed) {
        await tx.rollback();
      }
    }
  }
}
