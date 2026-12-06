import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AdaptivePerformanceService } from '../../core/performance/AdaptivePerformanceService';
import { PerformanceTier, thumbnailPrefetchLimit } from '../../core/performance/AdaptivePolicy';
import { LibraryRepository, MediaEntry, MediaType, MetadataUpdate, ThumbnailState } from '../../data/LibraryRepository';
import { isDirectMediaId } from '../folders/DirectMedia';
import { FolderAccessService } from '../folders/FolderAccessService';
import { ThumbnailDiskCache } from './ThumbnailDiskCache';
import { ThumbnailMemoryCache } from './ThumbnailMemoryCache';
import { readMediaDetails, writeAlbumCover, writeVideoFrame } from './ThumbnailRenderer';

const DOMAIN: number = 0x0000;
const TAG: string = 'MetadataService';
const MAX_VISIBLE: number = 48;
const IMPORT_QUEUE_LIMIT: number = 128;
const SCAN_BATCH: number = 48;
const IDLE_DELAY_MS: number = 350;
const MEMORY_PAUSE_MS: number = 30000;
const RETRY_DELAY_MS: number = 24 * 60 * 60 * 1000;
const THUMB_UNSUPPORTED: number = 5400106;
const DISK_FULL: number = 13900025;
const FILE_MISSING: number = 13900002;
const VIEWPORT_RETRY_MS: number = 1000;
const VIEWPORT_ATTEMPT_LIMIT: number = 3;
const CLEANUP_ATTEMPT_LIMIT: number = 3;

class Regeneration {
  readonly promise: Promise<boolean>;
  resolve: (success: boolean) => void = (_success: boolean): void => {};

  constructor() {
    this.promise = new Promise<boolean>((resolve): void => {
      this.resolve = (success: boolean): void => { resolve(success); };
    });
  }
}

class ViewportRetry {
  failures: number = 0;
  at: number = 0;
}

function eligible(entry: MediaEntry): boolean {
  return !entry.missing && entry.sandboxPath.length > 0 &&
    (!isDirectMediaId(entry.id) || FolderAccessService.instance().isAccessible(entry.sandboxPath)) &&
    (entry.mediaType === MediaType.VIDEO || entry.mediaType === MediaType.AUDIO);
}

function needsThumbnail(entry: MediaEntry, visible: boolean): boolean {
  return entry.thumbPath.length === 0 &&
    (entry.thumbnailState === ThumbnailState.PENDING ||
      (entry.thumbnailState === ThumbnailState.EVICTED && visible) ||
      (entry.thumbnailState === ThumbnailState.RETRY && entry.thumbnailRetryAt <= Date.now()));
}

function needsWork(entry: MediaEntry, visible: boolean): boolean {
  return eligible(entry) && (entry.metadataState === 0 || needsThumbnail(entry, visible));
}

export class MetadataService {
  private static instanceValue: MetadataService | undefined = undefined;

  static instance(): MetadataService {
    if (MetadataService.instanceValue === undefined) {
      MetadataService.instanceValue = new MetadataService();
    }
    return MetadataService.instanceValue;
  }

  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly disk: ThumbnailDiskCache = new ThumbnailDiskCache();
  private readonly memory: ThumbnailMemoryCache = ThumbnailMemoryCache.instance();
  private readonly imports: Set<string> = new Set<string>();
  private readonly regenerations: Map<string, Regeneration> = new Map<string, Regeneration>();
  private readonly repairs: Map<string, string> = new Map<string, string>();
  private readonly repaired: Set<string> = new Set<string>();
  private visibleWork: string[] = [];
  private readonly viewportRetries: Map<string, ViewportRetry> = new Map<string, ViewportRetry>();
  private foreground: boolean = false;
  private foregroundVersion: number = 0;
  private libraryVisible: boolean = false;
  private libraryVisibilityVersion: number = 0;
  private active: boolean = false;
  private currentId: string = '';
  private manualId: string = '';
  private timer: number = -1;
  private timerDue: number = 0;
  private idleAt: number = 0;
  private memoryPausedUntil: number = 0;
  private storagePausedUntil: number = 0;
  private nextTrimAt: number = 0;
  private cleanupFailures: number = 0;
  private scanSource: MediaEntry[] | undefined = undefined;
  private scanIndex: number = 0;
  private nextRetryAt: number = 0;
  private prefetchCount: number = thumbnailPrefetchLimit(PerformanceTier.MEDIUM);

  setForeground(foreground: boolean): void {
    this.memory.setForeground(foreground);
    AdaptivePerformanceService.instance().setForeground(foreground);
    if (this.foreground !== foreground) {
      this.foregroundVersion++;
      if (foreground) {
        this.viewportRetries.clear();
        this.cleanupFailures = 0;
        this.nextTrimAt = 0;
      }
    }
    this.foreground = foreground;
    if (foreground) {
      this.scanIndex = 0;
      this.idleAt = Date.now() + IDLE_DELAY_MS;
      this.schedule();
    } else {
      this.stopTimer();
      this.cancelWaitingRegenerations();
      this.repairs.clear();
    }
  }

  setLibraryVisible(visible: boolean): void {
    if (visible === this.libraryVisible) {
      return;
    }
    this.libraryVisible = visible;
    AdaptivePerformanceService.instance().setLibraryVisible(visible);
    this.libraryVisibilityVersion++;
    this.scanSource = undefined;
    this.scanIndex = 0;
    this.idleAt = Date.now() + IDLE_DELAY_MS;
    this.cleanupFailures = 0;
    this.nextTrimAt = 0;
    if (!visible) {
      this.visibleWork = [];
      this.viewportRetries.clear();
      this.disk.setVisible([]);
      this.repairs.clear();
      this.stopTimer();
      this.cancelWaitingRegenerations();
    }
    this.schedule();
  }

  setBackgroundThumbnailLimit(limit: number): void {
    if (this.prefetchCount !== limit) {
      this.prefetchCount = limit;
      this.scanIndex = 0;
      this.nextRetryAt = 0;
      this.stopTimer();
      this.schedule();
    }
  }

  onMemoryPressure(): void {
    AdaptivePerformanceService.instance().onMemoryPressure();
    this.memoryPausedUntil = Date.now() + MEMORY_PAUSE_MS;
    this.memory.pause(this.memoryPausedUntil);
    this.stopTimer();
    this.schedule();
  }

  touchThumbnail(path: string): void {
    this.disk.touch(path);
  }

  reportBrokenThumbnail(id: string, path: string): void {
    if (!this.foreground || this.repaired.has(id) || this.repairs.size >= MAX_VISIBLE) {
      return;
    }
    const entry: MediaEntry | undefined = this.repo.findEntry(id);
    if (entry === undefined || !eligible(entry) || entry.thumbPath !== path ||
      !this.repo.isGeneratedThumbnail(path, id)) {
      return;
    }
    if (this.repaired.size >= 1024) {
      this.repaired.delete(this.repaired.values().next().value ?? '');
    }
    this.repaired.add(id);
    this.repairs.set(id, path);
    this.schedule();
  }

  setViewport(entries: MediaEntry[], first: number, last: number, moved: boolean): void {
    if (!this.libraryVisible) {
      return;
    }
    const firstIndex: number = Math.max(0, first);
    const end: number = Math.min(entries.length, Math.max(firstIndex, last + 1), firstIndex + MAX_VISIBLE);
    this.disk.setVisible(entries.slice(firstIndex, end));
    const next: string[] = [];
    const added: Set<string> = new Set<string>();
    for (let index: number = firstIndex; index < end; index++) {
      this.addVisibleWork(entries[index], next, added);
    }
    let before: number = Math.min(firstIndex, entries.length) - 1;
    let after: number = end;
    for (let offset: number = 0; offset < this.prefetchCount && (before >= 0 || after < entries.length); offset++) {
      const index: number = after < entries.length && (offset % 2 === 0 || before < 0) ? after++ : before--;
      this.addVisibleWork(entries[index], next, added);
    }
    this.visibleWork = next;
    for (const id of this.viewportRetries.keys()) {
      if (!added.has(id)) {
        this.viewportRetries.delete(id);
      }
    }
    if (moved) {
      this.idleAt = Date.now() + IDLE_DELAY_MS;
    }
    this.schedule();
  }

  private addVisibleWork(entry: MediaEntry, queue: string[], added: Set<string>): void {
    if (!added.has(entry.id) && needsWork(entry, true)) {
      added.add(entry.id);
      queue.push(entry.id);
    }
  }

  private nextViewportItem(): string {
    const now: number = Date.now();
    for (const id of this.visibleWork) {
      if ((this.viewportRetries.get(id)?.at ?? 0) <= now) {
        return id;
      }
    }
    return '';
  }

  private nextViewportRetry(): number {
    let at: number = Infinity;
    for (const id of this.visibleWork) {
      at = Math.min(at, this.viewportRetries.get(id)?.at ?? 0);
    }
    return at;
  }

  private finishViewportItem(id: string, interrupted: boolean): void {
    const index: number = this.visibleWork.indexOf(id);
    if (index < 0) {
      return;
    }
    const current: MediaEntry | undefined = this.repo.findEntry(id);
    if (current === undefined || !needsWork(current, true)) {
      this.visibleWork.splice(index, 1);
      this.viewportRetries.delete(id);
      return;
    }
    const retry: ViewportRetry = this.viewportRetries.get(id) ?? new ViewportRetry();
    if (interrupted) {
      retry.at = Date.now() + IDLE_DELAY_MS;
    } else {
      retry.failures++;
      retry.at = retry.failures >= VIEWPORT_ATTEMPT_LIMIT ? Infinity :
        Date.now() + VIEWPORT_RETRY_MS * retry.failures;
    }
    this.viewportRetries.set(id, retry);
  }

  enqueue(entry: MediaEntry): void {
    if (!needsWork(entry, false)) {
      return;
    }
    if (this.imports.size < IMPORT_QUEUE_LIMIT && entry.id !== this.currentId) {
      this.imports.add(entry.id);
    }
    this.scanIndex = 0;
    this.schedule();
  }

  regenerateThumb(entryId: string): Promise<boolean> {
    const pending: Regeneration | undefined = this.regenerations.get(entryId);
    if (pending !== undefined) {
      return pending.promise;
    }
    const entry: MediaEntry | undefined = this.repo.findEntry(entryId);
    if (!this.foreground || entry === undefined || !eligible(entry) || entry.mediaType !== MediaType.VIDEO) {
      return Promise.resolve(false);
    }
    const request: Regeneration = new Regeneration();
    this.regenerations.set(entryId, request);
    this.schedule();
    return request.promise;
  }

  private cancelWaitingRegenerations(): void {
    this.regenerations.forEach((request: Regeneration, id: string): void => {
      if (id !== this.manualId) {
        this.regenerations.delete(id);
        request.resolve(false);
      }
    });
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private schedule(delay: number = 0): void {
    if (this.active || !this.foreground || !this.repo.isReady() ||
      (this.visibleWork.length === 0 && this.regenerations.size === 0 && this.repairs.size === 0 &&
        this.imports.size === 0 &&
        !this.libraryVisible)) {
      return;
    }
    const now: number = Date.now();
    const storageDue: number = this.regenerations.size === 0 ? this.storagePausedUntil : 0;
    const due: number = Math.max(now + delay, storageDue);
    if (this.timer >= 0 && this.timerDue <= due) {
      return;
    }
    this.stopTimer();
    this.timerDue = due;
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.runOne().catch((): void => {
        this.active = false;
        this.schedule(1000);
      });
    }, due - now);
  }

  private scanIdleEntry(): string {
    const entries: MediaEntry[] = this.repo.rawItems();
    if (this.scanSource !== entries) {
      this.scanSource = entries;
      this.scanIndex = 0;
    }
    if (this.nextRetryAt > 0 && Date.now() >= this.nextRetryAt) {
      this.nextRetryAt = 0;
      this.scanIndex = 0;
    }
    const end: number = Math.min(entries.length, this.scanIndex + SCAN_BATCH);
    while (this.scanIndex < end) {
      const entry: MediaEntry = entries[this.scanIndex++];
      // Large folders are read only around the visible rows; each result saves the whole library.
      if (!isDirectMediaId(entry.id) && needsWork(entry, false) && (this.prefetchCount > 0 || entry.metadataState === 0)) {
        return entry.id;
      }
      if (this.prefetchCount > 0 && eligible(entry) && entry.thumbnailState === ThumbnailState.RETRY &&
        entry.thumbnailRetryAt > Date.now()) {
        this.noteRetry(entry.thumbnailRetryAt);
      }
    }
    if (this.scanIndex < entries.length) {
      this.schedule(8);
    } else if (this.nextRetryAt > 0) {
      this.schedule(Math.max(1, this.nextRetryAt - Date.now()));
    }
    return '';
  }

  private noteRetry(at: number): void {
    if (this.nextRetryAt === 0 || at < this.nextRetryAt) {
      this.nextRetryAt = at;
    }
  }

  private async runOne(): Promise<void> {
    if (this.active || !this.foreground) {
      return;
    }
    if (this.regenerations.size === 0 && Date.now() < this.storagePausedUntil) {
      this.schedule();
      return;
    }
    if (!this.repo.metadataWorkReady()) {
      this.schedule(500);
      return;
    }
    if (!this.disk.isReady()) {
      const wait: number = this.memoryPausedUntil - Date.now();
      if (wait > 0 && this.visibleWork.length === 0 && this.regenerations.size === 0) {
        this.schedule(wait);
        return;
      }
      this.active = true;
      const prepared: boolean = await this.disk.prepareStep((): boolean => this.foreground &&
        (this.libraryVisible || this.regenerations.size > 0 || this.imports.size > 0 || this.repairs.size > 0));
      this.active = false;
      this.schedule(prepared ? 0 : this.disk.preparationDelay());
      return;
    }
    let id: string = '';
    let visible: boolean = true;
    let generateThumbnail: boolean = true;
    const manual: string | undefined = this.regenerations.keys().next().value;
    const repair: string | undefined = this.repairs.keys().next().value;
    const viewportItem: string = this.nextViewportItem();
    if (manual !== undefined) {
      id = manual;
    } else if (repair !== undefined) {
      await this.repairThumbnail(repair);
      return;
    } else if (viewportItem.length > 0) {
      id = viewportItem;
    } else {
      const viewportRetry: number = this.nextViewportRetry();
      if (Number.isFinite(viewportRetry)) {
        this.schedule(Math.max(1, viewportRetry - Date.now()));
        return;
      }
      const wait: number = Math.max(this.idleAt, this.memoryPausedUntil) - Date.now();
      if (wait > 0) {
        this.schedule(wait);
        return;
      }
      visible = false;
      id = this.imports.values().next().value ?? '';
      if (id.length === 0 && this.libraryVisible) {
        if (Date.now() >= this.nextTrimAt && this.cleanupFailures < CLEANUP_ATTEMPT_LIMIT) {
          this.nextTrimAt = Date.now() + 2000;
          this.active = true;
          const cleaned: boolean = await this.disk.trimIdle((): boolean =>
            this.foreground && this.libraryVisible && this.nextViewportItem().length === 0);
          this.active = false;
          if (!this.foreground || !this.libraryVisible || this.nextViewportItem().length > 0 ||
            this.regenerations.size > 0) {
            this.schedule();
            return;
          }
          if (cleaned) {
            this.cleanupFailures = 0;
            this.nextTrimAt = 0;
            this.schedule(8);
            return;
          }
          if (this.disk.hasPendingCleanup()) {
            this.cleanupFailures++;
            this.nextTrimAt = Date.now() + 2000 * this.cleanupFailures;
          }
        }
        id = this.scanIdleEntry();
        generateThumbnail = this.prefetchCount > 0;
        if (id.length === 0 && this.cleanupFailures > 0 && this.cleanupFailures < CLEANUP_ATTEMPT_LIMIT &&
          this.disk.hasPendingCleanup()) {
          this.schedule(Math.max(1, Math.min(2000, this.nextTrimAt - Date.now())));
        }
      }
    }
    if (id.length === 0) {
      return;
    }
    this.imports.delete(id);
    this.active = true;
    this.currentId = id;
    this.manualId = manual ?? '';
    const foregroundVersion: number = this.foregroundVersion;
    const generation: number = this.repo.metadataGeneration();
    let saved: boolean = false;
    try {
      saved = await this.process(id, visible, manual !== undefined, generateThumbnail);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'thumbnail task ended code=%{public}d', error.code ?? 0);
    } finally {
      if (manual === undefined && visible) {
        const interrupted: boolean = foregroundVersion !== this.foregroundVersion ||
          generation !== this.repo.metadataGeneration() || !this.repo.metadataWorkReady();
        this.finishViewportItem(id, interrupted);
      }
      if (manual !== undefined) {
        const request: Regeneration | undefined = this.regenerations.get(manual);
        this.regenerations.delete(manual);
        request?.resolve(saved);
      }
      this.currentId = '';
      this.manualId = '';
      this.active = false;
      this.schedule();
    }
  }

  private async repairThumbnail(id: string): Promise<void> {
    const path: string | undefined = this.repairs.get(id);
    this.repairs.delete(id);
    if (path === undefined || this.repo.findEntry(id)?.thumbPath !== path) {
      this.schedule();
      return;
    }
    const visibility: number = this.libraryVisibilityVersion;
    this.active = true;
    try {
      const removed: string[] = await this.repo.reclaimGeneratedThumbnails([path], true,
        (_path: string): boolean => this.foreground);
      for (const removedPath of removed) {
        this.disk.forget(removedPath);
        this.memory.invalidate(removedPath);
      }
      if (this.foreground && visibility === this.libraryVisibilityVersion &&
        this.repo.findEntry(id)?.thumbPath === '' && this.visibleWork.indexOf(id) < 0) {
        this.visibleWork.unshift(id);
      }
    } finally {
      this.active = false;
      this.schedule();
    }
  }

  private canContinue(expected: MediaEntry, generation: number): boolean {
    if (!this.foreground || !this.repo.metadataWorkReady() || this.repo.metadataGeneration() !== generation) {
      return false;
    }
    const latest: MediaEntry | undefined = this.repo.findEntry(expected.id);
    return latest !== undefined && eligible(latest) && latest.sandboxPath === expected.sandboxPath &&
      latest.size === expected.size && latest.mtime === expected.mtime && latest.fingerprint === expected.fingerprint &&
      latest.mediaType === expected.mediaType;
  }

  private async process(id: string, visible: boolean, force: boolean, generateThumbnail: boolean): Promise<boolean> {
    const entry: MediaEntry | undefined = this.repo.findEntry(id);
    if (entry === undefined || !eligible(entry)) {
      return false;
    }
    const generation: number = this.repo.metadataGeneration();
    const foregroundVersion: number = this.foregroundVersion;
    const canContinue = (): boolean => foregroundVersion === this.foregroundVersion &&
      this.canContinue(entry, generation);
    const readMetadata: boolean = entry.metadataState === 0;
    const generate: boolean = generateThumbnail && (force || needsThumbnail(entry, visible)) &&
      await this.disk.reserve(entry.thumbPath, canContinue);
    if (!canContinue()) {
      return false;
    }
    if (!generate && !readMetadata) {
      return false;
    }
    const update: MetadataUpdate = new MetadataUpdate();
    let thumb: string = '';
    try {
      const exists: boolean = await fs.access(entry.sandboxPath);
      if (!canContinue()) {
        return false;
      }
      if (!exists && isDirectMediaId(id)) {
        // Only a folder scan decides that an original is gone.
        return false;
      }
      if (!exists) {
        update.missing = true;
        update.metadataState = 2;
      } else {
        const before: fs.Stat = await fs.stat(entry.sandboxPath);
        const source: fs.File = await fs.open(entry.sandboxPath, fs.OpenMode.READ_ONLY);
        try {
          if (!canContinue()) {
            return false;
          }
          const target: string = this.repo.thumbDirPath() + '/frame-' + util.generateRandomUUID(false) + '.webp';
          const album: boolean = generate && entry.mediaType === MediaType.AUDIO;
          if (readMetadata || album) {
            thumb = await this.readDetails(source, before.size, update, readMetadata, album, !visible,
              target, canContinue);
            if (album && thumb.length === 0 && canContinue()) {
              update.thumbnailState = ThumbnailState.UNAVAILABLE;
            }
          }
          if (generate && entry.mediaType === MediaType.VIDEO && canContinue()) {
            thumb = await writeVideoFrame(source, before.size, entry, update, !visible, target, canContinue);
          }
        } finally {
          await fs.close(source).catch((): void => {});
        }
        const after: fs.Stat = await fs.stat(entry.sandboxPath);
        if (before.size !== after.size || before.mtime !== after.mtime) {
          await this.discardThumbnail(thumb);
          return false;
        }
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      if (readMetadata && update.metadataState === undefined) {
        update.metadataState = 2;
      }
      if (error.code === FILE_MISSING) {
        await this.discardThumbnail(thumb);
        thumb = '';
        if (isDirectMediaId(id)) {
          return false;
        }
        update.missing = true;
        update.metadataState = 2;
        update.thumbnailState = undefined;
      } else if (error.code === DISK_FULL) {
        this.storagePausedUntil = Date.now() + MEMORY_PAUSE_MS;
      } else if (generate && entry.thumbPath.length === 0) {
        if (error.code === THUMB_UNSUPPORTED) {
          update.thumbnailState = entry.mediaType === MediaType.AUDIO ? ThumbnailState.UNAVAILABLE : ThumbnailState.FAILED;
        } else if (entry.thumbnailState === ThumbnailState.RETRY) {
          update.thumbnailState = ThumbnailState.FAILED;
        } else {
          update.thumbnailState = ThumbnailState.RETRY;
          update.thumbnailRetryAt = Date.now() + RETRY_DELAY_MS;
          this.noteRetry(update.thumbnailRetryAt);
        }
      }
    }
    if (!canContinue()) {
      await this.discardThumbnail(thumb);
      return false;
    }
    if (thumb.length > 0) {
      update.thumbPath = thumb;
      update.thumbnailState = ThumbnailState.READY;
    }
    if (update.metadataState === undefined && update.thumbnailState === undefined) {
      return false;
    }
    const error: string = await this.repo.updateMetadataAndWait(entry, generation, update);
    if (error.length > 0) {
      if (error !== 'save') {
        await this.discardThumbnail(thumb);
      } else if (thumb.length > 0) {
        await this.disk.record(thumb, true);
      }
      this.idleAt = Date.now() + IDLE_DELAY_MS;
      return false;
    }
    if (thumb.length > 0) {
      await this.disk.record(thumb, false);
      if (entry.thumbPath.length > 0) {
        await this.discardThumbnail(entry.thumbPath, entry.id);
      }
    }
    return thumb.length > 0;
  }

  private async discardThumbnail(path: string, legacyId: string = ''): Promise<void> {
    if (!this.repo.isGeneratedThumbnail(path, legacyId)) {
      return;
    }
    if (await this.repo.discardGeneratedThumbnail(path, legacyId)) {
      this.disk.forget(path);
      this.memory.invalidate(path);
    } else {
      await this.disk.record(path, false, true);
    }
  }

  private async readDetails(source: fs.File, size: number, update: MetadataUpdate, readMetadata: boolean,
    album: boolean, large: boolean, target: string, canContinue: () => boolean): Promise<string> {
    const dup: fs.File = fs.dup(source.fd);
    try {
      const extractor: media.AVMetadataExtractor = await media.createAVMetadataExtractor();
      try {
        if (!canContinue()) {
          return '';
        }
        const descriptor: media.AVFileDescriptor = { fd: dup.fd, offset: 0, length: size };
        extractor.fdSrc = descriptor;
        if (readMetadata) {
          await readMediaDetails(extractor, update);
        }
        return album && canContinue() ? await writeAlbumCover(extractor, large, target, canContinue) : '';
      } finally {
        await extractor.release().catch((): void => {});
      }
    } finally {
      await fs.close(dup).catch((): void => {});
    }
  }
}
