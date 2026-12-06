import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { recoverBackupSync, writeTextAtomicSync } from '../../data/AtomicFile';
import { LibraryRepository } from '../../data/LibraryRepository';

const DOMAIN: number = 0x0000;
const TAG: string = 'BookmarkRepository';
const FILE_NAME: string = 'bookmarks.json';
const MAX_PER_ITEM: number = 1000;
const MAX_NOTE: number = 200;
const MAX_TOTAL: number = 500000;
const DEDUPE_MS: number = 1000;

export const BOOKMARK_OK: string = 'ok';
export const BOOKMARK_LIMIT: string = 'limit';
export const BOOKMARK_IO: string = 'io';
export const BOOKMARK_LOAD: string = 'load';

export class BookmarkEntry {
  id: string = '';
  itemId: string = '';
  timeMs: number = 0;
  note: string = '';
  createdAt: number = 0;
}

class BookmarkData {
  version: number = 1;
  bookmarks: BookmarkEntry[] = [];
}

function cloneEntry(src: BookmarkEntry): BookmarkEntry {
  const c: BookmarkEntry = new BookmarkEntry();
  c.id = src.id;
  c.itemId = src.itemId;
  c.timeMs = src.timeMs;
  c.note = src.note;
  c.createdAt = src.createdAt;
  return c;
}

export class BookmarkRepository {
  private static instanceValue: BookmarkRepository | undefined = undefined;
  static instance(): BookmarkRepository {
    if (BookmarkRepository.instanceValue === undefined) {
      BookmarkRepository.instanceValue = new BookmarkRepository();
    }
    return BookmarkRepository.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private data: BookmarkData = new BookmarkData();
  private loaded: boolean = false;
  private loadFailed: boolean = false;

  private path(): string {
    const dir: string = this.repo.filesDirPath();
    return dir.length > 0 ? dir + '/' + FILE_NAME : '';
  }

  private normItemId(itemId: string): string {
    return itemId.substring(0, 128);
  }

  private ensureLoaded(): boolean {
    const filePath: string = this.path();
    if (filePath.length === 0) {
      return false;
    }
    if (this.loaded) {
      return !this.loadFailed;
    }
    try {
      recoverBackupSync(filePath);
      if (!fs.accessSync(filePath)) {
        this.loaded = true;
        this.loadFailed = false;
        return true;
      }
      const parsed: BookmarkData = JSON.parse(fs.readTextSync(filePath)) as BookmarkData;
      if (parsed === undefined || parsed === null || !Array.isArray(parsed.bookmarks) ||
        parsed.bookmarks.length > MAX_TOTAL) {
        this.loadFailed = true;
        return false;
      }
      const sanitized: BookmarkData = new BookmarkData();
      const ids: Set<string> = new Set<string>();
      const perItem: Map<string, number> = new Map<string, number>();
      for (let i = 0; i < parsed.bookmarks.length && sanitized.bookmarks.length < MAX_TOTAL; i++) {
        const raw: BookmarkEntry = parsed.bookmarks[i];
        if (raw === undefined || raw === null || typeof raw.id !== 'string' ||
          typeof raw.itemId !== 'string' || typeof raw.timeMs !== 'number') {
          continue;
        }
        const id: string = raw.id.substring(0, 64);
        const itemId: string = this.normItemId(raw.itemId);
        if (id.length === 0 || itemId.length === 0 || ids.has(id) || !Number.isFinite(raw.timeMs)) {
          continue;
        }
        const count: number = perItem.get(itemId) ?? 0;
        if (count >= MAX_PER_ITEM) {
          continue;
        }
        const entry: BookmarkEntry = new BookmarkEntry();
        entry.id = id;
        entry.itemId = itemId;
        entry.timeMs = Math.max(0, Math.round(raw.timeMs));
        entry.note = typeof raw.note === 'string' ? raw.note.substring(0, MAX_NOTE) : '';
        entry.createdAt = typeof raw.createdAt === 'number' && Number.isFinite(raw.createdAt) ?
          Math.max(0, Math.round(raw.createdAt)) : 0;
        sanitized.bookmarks.push(entry);
        ids.add(id);
        perItem.set(itemId, count + 1);
      }
      this.data = sanitized;
      this.loaded = true;
      this.loadFailed = false;
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bookmark load failed code=%{public}d', (err as BusinessError).code);
      this.loaded = false;
      this.loadFailed = true;
      return false;
    }
  }

  private save(): boolean {
    const filePath: string = this.path();
    if (filePath.length === 0) {
      return false;
    }
    try {
      return writeTextAtomicSync(filePath, JSON.stringify(this.data), true);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bookmark save failed code=%{public}d', (err as BusinessError).code);
      return false;
    }
  }

  hasLoadFailure(): boolean { return this.loadFailed; }

  list(itemId: string): BookmarkEntry[] {
    if (!this.ensureLoaded()) {
      return [];
    }
    const key: string = this.normItemId(itemId);
    const result: BookmarkEntry[] = [];
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      if (this.data.bookmarks[i].itemId === key) {
        result.push(cloneEntry(this.data.bookmarks[i]));
      }
    }
    result.sort((a: BookmarkEntry, b: BookmarkEntry): number => a.timeMs - b.timeMs);
    return result;
  }

  add(itemId: string, timeMs: number, note: string): string {
    if (!this.ensureLoaded()) {
      return BOOKMARK_LOAD;
    }
    const key: string = this.normItemId(itemId);
    if (key.length === 0 || !Number.isFinite(timeMs)) {
      return BOOKMARK_IO;
    }
    const at: number = Math.max(0, Math.round(timeMs));
    const cleanNote: string = note.replace(/[\r\n]/g, ' ').trim().substring(0, MAX_NOTE);
    const snapshot: BookmarkEntry[] = this.data.bookmarks.map(cloneEntry);
    let count: number = 0;
    let matchIndex: number = -1;
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      const entry: BookmarkEntry = this.data.bookmarks[i];
      if (entry.itemId !== key) { continue; }
      count++;
      if (Math.abs(entry.timeMs - at) <= DEDUPE_MS) {
        if (matchIndex < 0) {
          matchIndex = i;
        } else {
          this.data.bookmarks.splice(i, 1);
          i--;
          count--;
        }
      }
    }
    if (matchIndex >= 0) {
      this.data.bookmarks[matchIndex].timeMs = at;
      this.data.bookmarks[matchIndex].note = cleanNote;
      if (!this.save()) {
        this.data.bookmarks = snapshot;
        return BOOKMARK_IO;
      }
      return BOOKMARK_OK;
    }
    if (count >= MAX_PER_ITEM || this.data.bookmarks.length >= MAX_TOTAL) {
      return BOOKMARK_LIMIT;
    }
    const entry: BookmarkEntry = new BookmarkEntry();
    entry.id = 'bm-' + util.generateRandomUUID(false);
    entry.itemId = key;
    entry.timeMs = at;
    entry.note = cleanNote;
    entry.createdAt = Date.now();
    this.data.bookmarks.push(entry);
    if (!this.save()) {
      this.data.bookmarks = snapshot;
      return BOOKMARK_IO;
    }
    return BOOKMARK_OK;
  }

  remove(id: string, itemId: string): string {
    if (!this.ensureLoaded()) {
      return BOOKMARK_LOAD;
    }
    const key: string = this.normItemId(itemId);
    const kept: BookmarkEntry[] = [];
    let removed: boolean = false;
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      const entry: BookmarkEntry = this.data.bookmarks[i];
      if (!removed && entry.id === id && entry.itemId === key) {
        removed = true;
      } else {
        kept.push(entry);
      }
    }
    if (!removed) {
      return BOOKMARK_IO;
    }
    const previous: BookmarkEntry[] = this.data.bookmarks;
    this.data.bookmarks = kept;
    if (!this.save()) {
      this.data.bookmarks = previous;
      return BOOKMARK_IO;
    }
    return BOOKMARK_OK;
  }

  exportJson(itemId: string): string | undefined {
    if (!this.ensureLoaded()) {
      return undefined;
    }
    const rows: string[] = this.list(itemId).map((e: BookmarkEntry): string =>
      '{"timeMs":' + e.timeMs.toString() + ',"note":' + JSON.stringify(e.note) +
      ',"createdAt":' + e.createdAt.toString() + '}');
    return '{"version":1,"itemId":' + JSON.stringify(itemId) + ',"bookmarks":[' + rows.join(',') + ']}';
  }
}
