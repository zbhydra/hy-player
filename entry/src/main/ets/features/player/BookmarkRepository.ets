/**
 * P-15 bookmarks. One JSON document in filesDir, keyed by the library item id.
 * Notes are plain text, capped at 200 chars; at most 1000 bookmarks per item.
 * The file never stores titles, sandbox paths or URLs.
 *
 * Durability: writes go to .tmp, verify the full byte count, swap via a .bak
 * copy, and keep the previous document recoverable if a rename fails.
 */

import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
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
    return this.repo.filesDirPath() + '/' + FILE_NAME;
  }

  private backupPath(): string {
    return this.path() + '.bak';
  }

  private ensureLoaded(): boolean {
    if (this.loaded) {
      return !this.loadFailed;
    }
    this.loaded = true;
    try {
      // Recover a swap interrupted between backup and final rename.
      if (!fs.accessSync(this.path()) && fs.accessSync(this.backupPath())) {
        fs.renameSync(this.backupPath(), this.path());
      }
      if (!fs.accessSync(this.path())) {
        this.loadFailed = false;
        return true;
      }
      const text: string = fs.readTextSync(this.path());
      const parsed: BookmarkData = JSON.parse(text) as BookmarkData;
      if (parsed === undefined || parsed === null || !Array.isArray(parsed.bookmarks)) {
        this.loaded = false;
        this.loadFailed = true;
        return false;
      }
      if (parsed.bookmarks.length > MAX_TOTAL) {
        this.loaded = false;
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
        const itemId: string = raw.itemId.substring(0, 128);
        if (id.length === 0 || itemId.length === 0 || ids.has(id) || !Number.isFinite(raw.timeMs)) {
          continue;
        }
        const count: number = perItem.get(itemId) !== undefined ?
          (perItem.get(itemId) as number) : 0;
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
      this.loadFailed = false;
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'bookmark load failed code=%{public}d', e.code);
      this.loaded = false;
      this.loadFailed = true;
      return false;
    }
  }

  private save(): boolean {
    const tmp: string = this.path() + '.tmp';
    let file: fs.File | undefined = undefined;
    try {
      const text: string = JSON.stringify(this.data);
      const encoded: Uint8Array = new util.TextEncoder().encodeInto(text);
      file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const buffer: ArrayBuffer = encoded.buffer.slice(encoded.byteOffset,
        encoded.byteOffset + encoded.byteLength);
      const written: number = fs.writeSync(file.fd, buffer);
      if (written !== encoded.byteLength) {
        throw new Error('short write');
      }
      fs.fsyncSync(file.fd);
      fs.closeSync(file);
      file = undefined;
      try {
        fs.renameSync(tmp, this.path());
        return true;
      } catch (firstErr) {
        // Keep a .bak so a failed second rename never destroys the old file.
        try {
          if (fs.accessSync(this.backupPath())) {
            if (!fs.accessSync(this.path())) {
              // .bak is the only remaining copy; do not delete it.
              return false;
            }
            fs.unlinkSync(this.backupPath());
          }
          if (fs.accessSync(this.path())) {
            fs.renameSync(this.path(), this.backupPath());
          }
          fs.renameSync(tmp, this.path());
          try {
            if (fs.accessSync(this.backupPath())) {
              fs.unlinkSync(this.backupPath());
            }
          } catch (cleanupErr) {
            hilog.warn(DOMAIN, TAG, 'bookmark backup cleanup skipped');
          }
          return true;
        } catch (swapErr) {
          try {
            if (!fs.accessSync(this.path()) && fs.accessSync(this.backupPath())) {
              fs.renameSync(this.backupPath(), this.path());
            }
          } catch (restoreErr) {
            hilog.warn(DOMAIN, TAG, 'bookmark restore failed');
          }
          hilog.warn(DOMAIN, TAG, 'bookmark save swap failed');
          return false;
        }
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'bookmark save failed code=%{public}d', e.code);
      if (file !== undefined) {
        try {
          fs.closeSync(file);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'bookmark close failed');
        }
      }
      return false;
    }
  }

  hasLoadFailure(): boolean {
    return this.loadFailed;
  }

  list(itemId: string): BookmarkEntry[] {
    if (!this.ensureLoaded()) {
      return [];
    }
    const result: BookmarkEntry[] = [];
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      if (this.data.bookmarks[i].itemId === itemId) {
        const copy: BookmarkEntry = new BookmarkEntry();
        copy.id = this.data.bookmarks[i].id;
        copy.itemId = this.data.bookmarks[i].itemId;
        copy.timeMs = this.data.bookmarks[i].timeMs;
        copy.note = this.data.bookmarks[i].note;
        copy.createdAt = this.data.bookmarks[i].createdAt;
        result.push(copy);
      }
    }
    result.sort((a: BookmarkEntry, b: BookmarkEntry): number => a.timeMs - b.timeMs);
    return result;
  }

  private cloneAll(): BookmarkEntry[] {
    const result: BookmarkEntry[] = [];
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      const source: BookmarkEntry = this.data.bookmarks[i];
      const copy: BookmarkEntry = new BookmarkEntry();
      copy.id = source.id;
      copy.itemId = source.itemId;
      copy.timeMs = source.timeMs;
      copy.note = source.note;
      copy.createdAt = source.createdAt;
      result.push(copy);
    }
    return result;
  }

  add(itemId: string, timeMs: number, note: string): string {
    if (!this.ensureLoaded()) {
      return BOOKMARK_LOAD;
    }
    if (itemId.length === 0 || !Number.isFinite(timeMs)) {
      return BOOKMARK_IO;
    }
    const at: number = Math.max(0, Math.round(timeMs));
    const cleanNote: string = note.replace(/[\r\n]/g, ' ').trim().substring(0, MAX_NOTE);
    const snapshot: BookmarkEntry[] = this.cloneAll();
    let count: number = 0;
    let matchIndex: number = -1;
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      const entry: BookmarkEntry = this.data.bookmarks[i];
      if (entry.itemId !== itemId) {
        continue;
      }
      count++;
      if (matchIndex < 0 && Math.abs(entry.timeMs - at) <= DEDUPE_MS) {
        matchIndex = i;
        continue;
      }
      if (matchIndex >= 0 && Math.abs(entry.timeMs - at) <= DEDUPE_MS) {
        // Fold any other bookmark inside the same window into the first.
        this.data.bookmarks.splice(i, 1);
        i--;
        count--;
      }
    }
    if (matchIndex >= 0) {
      const entry: BookmarkEntry = this.data.bookmarks[matchIndex];
      entry.timeMs = at;
      entry.note = cleanNote;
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
    entry.id = 'bm' + Date.now().toString(36) + Math.floor(Math.random() * 10000).toString(36);
    entry.itemId = itemId;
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
    const kept: BookmarkEntry[] = [];
    let removed: BookmarkEntry | undefined = undefined;
    for (let i = 0; i < this.data.bookmarks.length; i++) {
      const entry: BookmarkEntry = this.data.bookmarks[i];
      if (removed === undefined && entry.id === id && entry.itemId === itemId) {
        removed = entry;
      } else {
        kept.push(entry);
      }
    }
    if (removed === undefined) {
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
    const list: BookmarkEntry[] = this.list(itemId);
    const rows: string[] = [];
    for (let i = 0; i < list.length; i++) {
      const entry: BookmarkEntry = list[i];
      rows.push('{"timeMs":' + entry.timeMs.toString() + ',"note":' +
        JSON.stringify(entry.note) + ',"createdAt":' + entry.createdAt.toString() + '}');
    }
    return '{"version":1,"itemId":' + JSON.stringify(itemId) + ',"bookmarks":[' +
      rows.join(',') + ']}';
  }
}
