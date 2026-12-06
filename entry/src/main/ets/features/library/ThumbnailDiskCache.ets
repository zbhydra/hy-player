import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LibraryRepository, MediaEntry, ThumbnailCleanup } from '../../data/LibraryRepository';

export const MAX_THUMBNAIL_FILE_BYTES: number = 512 * 1024;
const DISK_BUDGET: number = 200 * 1024 * 1024;
const SCAN_LIMIT: number = 100001;
const SCAN_BATCH: number = 32;
const EVICT_BATCH: number = 16;
const MISSING_FILE: number = 13900002;
const IO_RETRY_MS: number = 500;
const MAX_IO_RETRY_MS: number = 8000;

class DiskThumbnail {
  readonly path: string;
  readonly size: number;
  lastUse: number;
  readonly orphan: boolean;

  constructor(path: string, size: number, lastUse: number, orphan: boolean) {
    this.path = path;
    this.size = size;
    this.lastUse = lastUse;
    this.orphan = orphan;
  }
}

export class ThumbnailDiskCache {
  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly budget: number;
  private readonly files: Map<string, DiskThumbnail> = new Map<string, DiskThumbnail>();
  private readonly held: Set<string> = new Set<string>();
  private protectedPaths: Set<string> = new Set<string>();
  private names: string[] | undefined = undefined;
  private linked: Map<string, string> = new Map<string, string>();
  private readonly pendingAtScan: Set<string> = new Set<string>();
  private size: number = 0;
  private scanIndex: number = 0;
  private ready: boolean = false;
  private scanTruncated: boolean = false;
  private scanRetryAt: number = 0;
  private scanRetryDelay: number = IO_RETRY_MS;

  constructor(budget: number = DISK_BUDGET) {
    this.budget = budget;
  }

  isReady(): boolean {
    return this.ready;
  }

  preparationDelay(): number {
    return Math.max(8, this.scanRetryAt - Date.now());
  }

  private retryScan(): void {
    this.ready = false;
    this.scanTruncated = false;
    this.names = undefined;
    this.scanIndex = 0;
    this.linked.clear();
    this.pendingAtScan.clear();
    this.files.clear();
    this.size = 0;
    this.scanRetryAt = Date.now() + this.scanRetryDelay;
    this.scanRetryDelay = Math.min(MAX_IO_RETRY_MS, this.scanRetryDelay * 2);
  }

  setVisible(entries: MediaEntry[]): void {
    const protectedPaths: Set<string> = new Set<string>();
    for (const entry of entries) {
      if (entry.thumbPath.length > 0) {
        protectedPaths.add(entry.thumbPath);
        this.touch(entry.thumbPath);
      }
    }
    this.protectedPaths = protectedPaths;
  }

  touch(path: string): void {
    const cached: DiskThumbnail | undefined = this.files.get(path);
    if (cached !== undefined) {
      cached.lastUse = Date.now();
    }
  }

  async prepareStep(stillActive: () => boolean): Promise<boolean> {
    if (this.ready) {
      return true;
    }
    if (Date.now() < this.scanRetryAt || !stillActive()) {
      return false;
    }
    if (this.names === undefined) {
      try {
        this.names = await fs.listFile(this.repo.thumbDirPath(), { listNum: SCAN_LIMIT });
      } catch (err) {
        if ((err as BusinessError).code === MISSING_FILE) {
          await fs.mkdir(this.repo.thumbDirPath(), true).catch((): void => {});
        }
        this.retryScan();
        return false;
      }
      this.scanTruncated = this.names.length >= SCAN_LIMIT;
      for (const entry of this.repo.rawItems()) {
        if (this.repo.isGeneratedThumbnail(entry.thumbPath, entry.id)) {
          this.linked.set(entry.thumbPath, entry.id);
        }
      }
      for (const file of this.repo.pendingThumbnails()) {
        this.linked.set(file.path, file.entryId);
        this.pendingAtScan.add(file.path);
      }
    }
    if (!stillActive()) {
      return false;
    }
    const names: string[] = this.names.slice(this.scanIndex, this.scanIndex + SCAN_BATCH);
    const dir: string = this.repo.thumbDirPath();
    let results: (DiskThumbnail | undefined)[];
    try {
      results = await Promise.all(names.map((name: string) => this.inspect(dir + '/' + name)));
    } catch (err) {
      this.retryScan();
      return false;
    }
    for (const file of results) {
      if (file !== undefined) {
        this.add(file);
      }
    }
    this.scanIndex += names.length;
    if (this.scanIndex >= this.names.length) {
      this.names = undefined;
      this.linked.clear();
      this.pendingAtScan.clear();
      for (const path of Array.from(this.held)) {
        if (!this.files.has(path)) {
          this.held.delete(path);
        }
      }
      this.ready = true;
      this.scanRetryAt = 0;
      this.scanRetryDelay = IO_RETRY_MS;
    }
    return this.ready;
  }

  private async inspect(path: string): Promise<DiskThumbnail | undefined> {
    const linkedId: string | undefined = this.linked.get(path);
    const generated: boolean = this.repo.isGeneratedThumbnail(path, linkedId ?? '') ||
      (path.endsWith('.part') && this.repo.isGeneratedThumbnail(path.slice(0, -5)));
    if (!generated) {
      return undefined;
    }
    try {
      const stat: fs.Stat = await fs.lstat(path);
      if (stat.isFile() && stat.size >= 0) {
        return new DiskThumbnail(path, stat.size, Math.max(stat.atime, stat.mtime) * 1000,
          linkedId === undefined || this.pendingAtScan.has(path));
      }
    } catch (err) {
      if ((err as BusinessError).code !== MISSING_FILE) {
        throw err as Error;
      }
    }
    return undefined;
  }

  async reserve(keep: string, stillActive: () => boolean): Promise<boolean> {
    if (!this.ready || this.scanTruncated) {
      return false;
    }
    while (this.size + MAX_THUMBNAIL_FILE_BYTES > this.budget && stillActive()) {
      const needed: number = this.size + MAX_THUMBNAIL_FILE_BYTES - this.budget;
      const reclaimed: boolean = await this.reclaim(needed, false, (): boolean => stillActive(), keep);
      if (!reclaimed) {
        break;
      }
    }
    return this.size + MAX_THUMBNAIL_FILE_BYTES <= this.budget;
  }

  async trimIdle(stillActive: () => boolean): Promise<boolean> {
    if (!this.ready) {
      return false;
    }
    const above: number = this.size - this.budget;
    const cleaned: boolean = await this.reclaim(Math.max(0, above), above <= 0, stillActive);
    if (cleaned && this.scanTruncated) {
      this.retryScan();
    }
    return cleaned;
  }

  hasPendingCleanup(): boolean {
    return this.repo.pendingThumbnails().some((file: ThumbnailCleanup): boolean => this.files.has(file.path));
  }

  private async reclaim(needed: number, orphanOnly: boolean, stillActive: () => boolean,
    keep: string = ''): Promise<boolean> {
    const reserved: Set<string> = new Set<string>();
    for (const entry of this.repo.rawItems()) {
      reserved.add(entry.posterPath);
      reserved.add(entry.sandboxPath);
    }
    const mayRemove = (path: string): boolean => path !== keep && stillActive() && !this.held.has(path) &&
      !this.protectedPaths.has(path) && !reserved.has(path);
    const pending: Set<string> = new Set<string>(this.repo.pendingThumbnails()
      .map((file: ThumbnailCleanup): string => file.path));
    const isOrphan = (file: DiskThumbnail): boolean => file.orphan || pending.has(file.path);
    const choices: DiskThumbnail[] = Array.from(this.files.values())
      .filter((file: DiskThumbnail): boolean => mayRemove(file.path) && (!orphanOnly || isOrphan(file)))
      .sort((left: DiskThumbnail, right: DiskThumbnail): number => {
        if (isOrphan(left) !== isOrphan(right)) {
          return isOrphan(left) ? -1 : 1;
        }
        return left.lastUse - right.lastUse;
      });
    const selected: string[] = [];
    let bytes: number = 0;
    for (const candidate of choices) {
      selected.push(candidate.path);
      bytes += candidate.size;
      if (selected.length >= EVICT_BATCH || (!orphanOnly && bytes >= needed)) {
        break;
      }
    }
    if (selected.length === 0) {
      return false;
    }
    const removed: string[] = await this.repo.reclaimGeneratedThumbnails(selected, !orphanOnly, mayRemove);
    for (const path of removed) {
      this.forget(path);
    }
    return removed.length > 0;
  }

  async record(path: string, uncertain: boolean, orphan: boolean = false): Promise<void> {
    if (uncertain) {
      this.held.add(path);
    }
    try {
      const stat: fs.Stat = await fs.lstat(path);
      this.add(new DiskThumbnail(path, stat.size, Date.now(), orphan));
    } catch (err) {
      if ((err as BusinessError).code === MISSING_FILE) {
        this.forget(path);
      } else {
        this.retryScan();
      }
    }
  }

  private add(file: DiskThumbnail): void {
    this.size -= this.files.get(file.path)?.size ?? 0;
    this.files.set(file.path, file);
    this.size += file.size;
  }

  forget(path: string): void {
    const file: DiskThumbnail | undefined = this.files.get(path);
    if (file !== undefined) {
      this.size -= file.size;
      this.files.delete(path);
    }
    this.held.delete(path);
  }
}
