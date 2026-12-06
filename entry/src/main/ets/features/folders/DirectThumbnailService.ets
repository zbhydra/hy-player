import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { MediaEntry, MediaType, MetadataUpdate } from '../../data/LibraryRepository';
import { writeAlbumCover, writeVideoFrame } from '../library/ThumbnailRenderer';
import { DirectMediaFile, directMediaId } from './DirectMedia';

const MAX_CACHED: number = 1000;
const MAX_FAILED: number = 2000;
const WORKER_COUNT: number = 3;
const PRUNE_EVERY_RENDERS: number = 64;

class ThumbnailSkipped extends Error {}

class ThumbnailJob {
  file: DirectMediaFile;
  target: string;
  callbacks: Set<(uri: string) => void> = new Set<(uri: string) => void>();
  cancelled: boolean = false;
  inFlight: boolean = false;

  constructor(file: DirectMediaFile, target: string) {
    this.file = file;
    this.target = target;
  }
}

/** Renders covers concurrently for visible rows with O(1) disk-hit fast path and deferred pruning. */
export class DirectThumbnailService {
  private static value: DirectThumbnailService = new DirectThumbnailService();

  static instance(): DirectThumbnailService {
    return DirectThumbnailService.value;
  }

  private dir: string = '';
  private jobs: Map<string, ThumbnailJob> = new Map<string, ThumbnailJob>();
  private cachedPaths: Set<string> = new Set<string>();
  private failed: Set<string> = new Set<string>();
  private activeWorkers: number = 0;
  private visible: boolean = false;
  private foreground: boolean = true;
  private covered: boolean = false;
  private rendersSincePrune: number = 0;
  private pruning: boolean = false;
  private pruneTimer: number = -1;

  setVisible(visible: boolean): void {
    this.visible = visible;
    this.pump();
  }

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    this.pump();
  }

  setCovered(covered: boolean): void {
    this.covered = covered;
    this.pump();
  }

  private get paused(): boolean {
    return this.covered || !this.visible || !this.foreground;
  }

  /** Fast, non-blocking startup init: defers directory indexing & pruning past first frame. */
  initSync(cacheDir: string): void {
    if (this.dir.length > 0) {
      return;
    }
    const dir: string = cacheDir + '/direct-thumbs';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      this.dir = dir;
      this.schedulePrune(1500);
    } catch (_err) {
      // Rows keep their placeholder.
    }
  }

  /** Called by CacheService when app cache is wiped so the directory heals instead of failing permanently. */
  onCacheCleared(): void {
    this.cachedPaths.clear();
    this.failed.clear();
    if (this.dir.length > 0) {
      try {
        if (!fs.accessSync(this.dir)) {
          fs.mkdirSync(this.dir);
        }
      } catch (_err) {
        // Recreated lazily on next render.
      }
    }
  }

  request(file: DirectMediaFile, callback: (uri: string) => void): () => void {
    const target: string = this.targetFor(file);
    if (target.length === 0 || this.failed.has(target)) {
      return (): void => {};
    }
    if (this.cachedPaths.has(target)) {
      callback(fileUri.getUriFromPath(target));
      return (): void => {};
    }
    let job: ThumbnailJob | undefined = this.jobs.get(target);
    if (job === undefined) {
      job = new ThumbnailJob(file, target);
      this.jobs.set(target, job);
    }
    const active: ThumbnailJob = job;
    active.callbacks.add(callback);
    this.pump();
    return (): void => {
      active.callbacks.delete(callback);
      if (active.callbacks.size === 0) {
        active.cancelled = true;
      }
    };
  }

  private targetFor(file: DirectMediaFile): string {
    return this.dir.length === 0 ? '' :
      this.dir + '/' + directMediaId(file.location + '|' + file.size + '|' + file.mtime) + '.webp';
  }

  private nextPendingJob(): ThumbnailJob | undefined {
    for (const job of this.jobs.values()) {
      if (!job.inFlight) {
        return job;
      }
    }
    return undefined;
  }

  private pump(): void {
    while (!this.paused && this.activeWorkers < WORKER_COUNT && this.nextPendingJob() !== undefined) {
      this.activeWorkers++;
      this.workerLoop().finally((): void => {
        this.activeWorkers--;
        if (!this.paused && this.nextPendingJob() !== undefined) {
          this.pump();
        }
      });
    }
  }

  private async workerLoop(): Promise<void> {
    while (!this.paused) {
      const job: ThumbnailJob | undefined = this.nextPendingJob();
      if (job === undefined) {
        return;
      }
      if (job.callbacks.size === 0) {
        this.jobs.delete(job.target);
        continue;
      }
      job.inFlight = true;
      job.cancelled = false;
      let interrupted: boolean = false;
      const wanted = (): boolean => {
        interrupted = interrupted || job.cancelled || this.paused;
        return !interrupted;
      };
      let uri: string = '';
      let skipped: boolean = false;
      try {
        if (await fs.access(job.target)) {
          this.cachedPaths.add(job.target);
          uri = fileUri.getUriFromPath(job.target);
        } else if ((await this.renderVerified(job.file, job.target, wanted)).length > 0) {
          this.cachedPaths.add(job.target);
          uri = fileUri.getUriFromPath(job.target);
          this.rendersSincePrune++;
          if (this.rendersSincePrune >= PRUNE_EVERY_RENDERS) {
            this.rendersSincePrune = 0;
            this.schedulePrune(100);
          }
        }
      } catch (err) {
        skipped = err instanceof ThumbnailSkipped;
      } finally {
        job.inFlight = false;
      }
      if (skipped) {
        this.jobs.delete(job.target);
        continue;
      }
      if (uri.length === 0 && !wanted()) {
        continue;
      }
      this.jobs.delete(job.target);
      if (uri.length === 0) {
        this.recordFailure(job.target);
      } else {
        for (const callback of Array.from(job.callbacks)) {
          callback(uri);
        }
      }
    }
  }

  private recordFailure(target: string): void {
    if (this.failed.size >= MAX_FAILED) {
      const oldest: string | undefined = this.failed.values().next().value;
      if (oldest !== undefined) {
        this.failed.delete(oldest);
      }
    }
    this.failed.add(target);
  }

  private async ensureCacheDir(): Promise<void> {
    if (this.dir.length === 0) {
      return;
    }
    try {
      if (!await fs.access(this.dir)) {
        await fs.mkdir(this.dir, true);
      }
    } catch (_err) {
      // Write below will surface real I/O errors.
    }
  }

  private async renderVerified(file: DirectMediaFile, target: string, wanted: () => boolean): Promise<string> {
    await this.ensureCacheDir();
    const result: string = await this.render(file, target, wanted);
    if (result.length > 0) {
      let same: boolean = false;
      try {
        const info: fs.Stat = await fs.stat(file.location);
        same = info.size === file.size && info.mtime === file.mtime;
      } catch (_err) {
        same = false;
      }
      if (!same) {
        await fs.unlink(target).catch((): void => {});
        throw new ThumbnailSkipped();
      }
    }
    return result;
  }

  private async render(file: DirectMediaFile, target: string, wanted: () => boolean): Promise<string> {
    const source: fs.File = await fs.open(file.location, fs.OpenMode.READ_ONLY);
    try {
      const info: fs.Stat = await fs.stat(source.fd);
      const size: number = info.size;
      if (size !== file.size || info.mtime !== file.mtime) {
        throw new ThumbnailSkipped();
      }
      if (file.mediaType === MediaType.AUDIO) {
        const dup: fs.File = fs.dup(source.fd);
        try {
          const extractor: media.AVMetadataExtractor = await media.createAVMetadataExtractor();
          try {
            const descriptor: media.AVFileDescriptor = { fd: dup.fd, offset: 0, length: size };
            extractor.fdSrc = descriptor;
            return wanted() ? await writeAlbumCover(extractor, false, target, wanted) : '';
          } finally {
            await extractor.release().catch((): void => {});
          }
        } finally {
          await fs.close(dup).catch((): void => {});
        }
      }
      return wanted() ?
        await writeVideoFrame(source, size, new MediaEntry(), new MetadataUpdate(), false, target, wanted) : '';
    } finally {
      await fs.close(source).catch((): void => {});
    }
  }

  private schedulePrune(delayMs: number): void {
    if (this.pruneTimer >= 0 || this.dir.length === 0) {
      return;
    }
    this.pruneTimer = setTimeout((): void => {
      this.pruneTimer = -1;
      this.pruneAsync().catch((): void => {});
    }, delayMs);
  }

  private async pruneAsync(): Promise<void> {
    if (this.pruning || this.dir.length === 0) {
      return;
    }
    this.pruning = true;
    try {
      let names: string[] = [];
      try {
        names = await fs.listFile(this.dir);
      } catch (_err) {
        return;
      }
      const nextCached: Set<string> = new Set<string>();
      for (let i = 0; i < names.length; i++) {
        if (names[i].endsWith('.webp')) {
          nextCached.add(this.dir + '/' + names[i]);
        }
      }
      this.cachedPaths = nextCached;
      if (names.length <= MAX_CACHED) {
        return;
      }
      const timed: Array<[string, number]> = [];
      for (let i = 0; i < names.length; i++) {
        const path: string = this.dir + '/' + names[i];
        try {
          const st: fs.Stat = await fs.lstat(path);
          timed.push([path, st.mtime]);
        } catch (_err) {
          this.cachedPaths.delete(path);
        }
      }
      timed.sort((a: [string, number], b: [string, number]): number => a[1] - b[1]);
      const evictCount: number = Math.max(0, timed.length - Math.floor(MAX_CACHED / 2));
      for (let i = 0; i < evictCount; i++) {
        const path: string = timed[i][0];
        try {
          await fs.unlink(path);
          this.cachedPaths.delete(path);
        } catch (_err) {
          // Ignore races with cache clearing or concurrent deletion.
        }
      }
    } finally {
      this.pruning = false;
    }
  }
}
