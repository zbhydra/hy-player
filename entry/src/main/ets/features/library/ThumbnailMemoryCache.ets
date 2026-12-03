import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { LibraryRepository, MediaEntry } from '../../data/LibraryRepository';

const MEMORY_BUDGET: number = 32 * 1024 * 1024;
const CACHE_LIMIT: number = 128;
const LOAD_LIMIT: number = 64;
const THUMBNAIL_EDGE: number = 512;
const MAX_SOURCE_PIXELS: number = 4 * 1024 * 1024;

export enum ThumbnailWait {
  NONE,
  RESUME,
  QUEUE,
  CAPACITY
}

class ThumbnailBitmap {
  readonly pixels: image.PixelMap;
  readonly bytes: number;
  users: number = 0;
  discardOnRelease: boolean = false;

  constructor(pixels: image.PixelMap, bytes: number) {
    this.pixels = pixels;
    this.bytes = bytes;
  }
}

export class ThumbnailLease {
  readonly pixels: image.PixelMap;
  private releaseCallback: (() => void) | undefined;

  constructor(pixels: image.PixelMap, release: () => void) {
    this.pixels = pixels;
    this.releaseCallback = release;
  }

  release(): void {
    const callback: (() => void) | undefined = this.releaseCallback;
    this.releaseCallback = undefined;
    callback?.();
  }
}

export class ThumbnailLoad {
  lease: ThumbnailLease | undefined = undefined;
  failed: boolean = false;
  wait: ThumbnailWait = ThumbnailWait.NONE;
  capacityVersion: number = 0;
}

export class ThumbnailMemoryCache {
  private static readonly shared: ThumbnailMemoryCache = new ThumbnailMemoryCache();

  static instance(): ThumbnailMemoryCache {
    return ThumbnailMemoryCache.shared;
  }

  private readonly byteBudget: number;
  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly items: Map<string, ThumbnailBitmap> = new Map<string, ThumbnailBitmap>();
  private tail: Promise<void> = Promise.resolve();
  private count: number = 0;
  private bytes: number = 0;
  private epoch: number = 0;
  private pausedUntil: number = 0;
  private foreground: boolean = true;
  private capacityVersion: number = 0;
  private resumeTimer: number = -1;
  private queueWakePending: boolean = false;
  private readonly resumeWaiters: Set<() => void> = new Set<() => void>();
  private readonly queueWaiters: Set<() => void> = new Set<() => void>();
  private readonly capacityWaiters: Set<() => void> = new Set<() => void>();

  constructor(byteBudget: number = MEMORY_BUDGET) {
    this.byteBudget = byteBudget;
  }

  setForeground(foreground: boolean): void {
    if (foreground === this.foreground) {
      return;
    }
    this.foreground = foreground;
    if (foreground) {
      this.armResume();
    } else {
      this.pause(this.pausedUntil);
    }
  }

  pause(until: number = 0): void {
    this.epoch++;
    this.pausedUntil = until;
    for (const path of this.items.keys()) {
      this.invalidate(path);
    }
    this.armResume();
  }

  invalidate(path: string): void {
    const entry: ThumbnailBitmap | undefined = this.items.get(path);
    if (entry === undefined) {
      return;
    }
    if (entry.users > 0) {
      entry.discardOnRelease = true;
    } else {
      this.evict(path, entry);
    }
  }

  acquire(id: string, path: string, visible: () => boolean): Promise<ThumbnailLoad> {
    const result: ThumbnailLoad = new ThumbnailLoad();
    if (!visible()) {
      return Promise.resolve(result);
    }
    if (!this.foreground || Date.now() < this.pausedUntil) {
      result.wait = ThumbnailWait.RESUME;
      return Promise.resolve(result);
    }
    if (this.count >= LOAD_LIMIT) {
      result.wait = ThumbnailWait.QUEUE;
      return Promise.resolve(result);
    }
    const epoch: number = this.epoch;
    this.count++;
    const task: Promise<ThumbnailLoad> = this.tail.then((): Promise<ThumbnailLoad> =>
      this.fetch(id, path, epoch, visible));
    this.tail = task.then((): void => this.finishLoad(), (): void => this.finishLoad());
    return task;
  }

  onRetry(load: ThumbnailLoad, listener: () => void): () => void {
    if (load.wait === ThumbnailWait.RESUME) {
      this.resumeWaiters.add(listener);
      this.armResume();
      return (): void => {
        this.resumeWaiters.delete(listener);
        this.armResume();
      };
    }
    if (load.wait === ThumbnailWait.QUEUE) {
      this.queueWaiters.add(listener);
      this.wakeQueue();
      return (): void => { this.queueWaiters.delete(listener); };
    }
    if (load.wait === ThumbnailWait.CAPACITY) {
      this.capacityWaiters.add(listener);
      if (load.capacityVersion !== this.capacityVersion) {
        this.wake(this.capacityWaiters);
      }
      return (): void => { this.capacityWaiters.delete(listener); };
    }
    return (): void => {};
  }

  private armResume(): void {
    if (this.resumeTimer >= 0) {
      clearTimeout(this.resumeTimer);
      this.resumeTimer = -1;
    }
    if (!this.foreground || this.resumeWaiters.size === 0) {
      return;
    }
    const delay: number = this.pausedUntil - Date.now();
    if (delay <= 0) {
      this.wake(this.resumeWaiters);
      return;
    }
    this.resumeTimer = setTimeout((): void => {
      this.resumeTimer = -1;
      this.armResume();
    }, delay);
  }

  private wake(waiters: Set<() => void>): void {
    if (waiters.size === 0) {
      return;
    }
    const listeners: (() => void)[] = Array.from(waiters);
    waiters.clear();
    Promise.resolve().then((): void => {
      listeners.forEach((listener: () => void): void => listener());
    });
  }

  private finishLoad(): void {
    this.count--;
    this.wakeQueue();
  }

  private wakeQueue(): void {
    if (this.queueWakePending || this.count >= LOAD_LIMIT) {
      return;
    }
    const listener: (() => void) | undefined = this.queueWaiters.values().next().value;
    if (listener !== undefined) {
      this.queueWakePending = true;
      Promise.resolve().then((): void => {
        this.queueWakePending = false;
        if (this.queueWaiters.delete(listener)) {
          listener();
        }
        this.wakeQueue();
      });
    }
  }

  private current(id: string, path: string): boolean {
    const entry: MediaEntry | undefined = this.repo.findEntry(id);
    return entry !== undefined && !entry.privateItem && entry.thumbPath === path &&
      this.repo.isGeneratedThumbnail(path, id);
  }

  private mayLoad(id: string, path: string, epoch: number, visible: () => boolean, load: ThumbnailLoad): boolean {
    if (!visible() || !this.current(id, path)) {
      return false;
    }
    if (epoch !== this.epoch || !this.foreground || Date.now() < this.pausedUntil) {
      load.wait = ThumbnailWait.RESUME;
      return false;
    }
    return true;
  }

  private waitForCapacity(load: ThumbnailLoad, required: number): void {
    if (required <= this.byteBudget) {
      load.wait = ThumbnailWait.CAPACITY;
      load.capacityVersion = this.capacityVersion;
    }
  }

  private async fetch(id: string, path: string, epoch: number, visible: () => boolean): Promise<ThumbnailLoad> {
    const load: ThumbnailLoad = new ThumbnailLoad();
    if (!this.mayLoad(id, path, epoch, visible, load)) {
      return load;
    }
    const cached: ThumbnailBitmap | undefined = this.items.get(path);
    if (cached !== undefined) {
      if (!cached.discardOnRelease) {
        load.lease = this.retain(path, cached);
      } else {
        this.waitForCapacity(load, cached.bytes);
      }
      return load;
    }
    let pixels: image.PixelMap | undefined = undefined;
    try {
      const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
      try {
        if (!this.mayLoad(id, path, epoch, visible, load)) {
          return load;
        }
        const source: image.ImageSource = image.createImageSource(file.fd);
        try {
          const info: image.ImageInfo = await source.getImageInfo();
          const width: number = info.size.width;
          const height: number = info.size.height;
          if (width < 1 || height < 1 || width * height > MAX_SOURCE_PIXELS) {
            load.failed = true;
            return load;
          }
          const scale: number = Math.min(1, THUMBNAIL_EDGE / Math.max(width, height));
          const desiredSize: image.Size = {
            width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale))
          };
          if (!this.mayLoad(id, path, epoch, visible, load)) {
            return load;
          }
          const required: number = desiredSize.width * desiredSize.height * 4;
          if (!this.makeRoom(required)) {
            this.waitForCapacity(load, required);
            return load;
          }
          pixels = await source.createPixelMap({ desiredSize, desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
        } finally {
          await source.release().catch((): void => {});
        }
      } finally {
        await fs.close(file).catch((): void => {});
      }
      const bytes: number = pixels.getPixelBytesNumber();
      if (!this.mayLoad(id, path, epoch, visible, load)) {
        return load;
      }
      if (bytes <= 0) {
        load.failed = true;
        return load;
      }
      if (!this.makeRoom(bytes)) {
        this.waitForCapacity(load, bytes);
        return load;
      }
      const bitmap: ThumbnailBitmap = new ThumbnailBitmap(pixels, bytes);
      this.bytes += bytes;
      load.lease = this.retain(path, bitmap);
      pixels = undefined;
    } catch (err) {
      load.failed = this.mayLoad(id, path, epoch, visible, load);
    } finally {
      if (pixels !== undefined) {
        await pixels.release().catch((): void => {});
      }
    }
    return load;
  }

  private makeRoom(required: number): boolean {
    if (required > this.byteBudget) {
      return false;
    }
    for (const path of this.items.keys()) {
      if (this.bytes + required <= this.byteBudget && this.items.size < CACHE_LIMIT) {
        return true;
      }
      const entry: ThumbnailBitmap | undefined = this.items.get(path);
      if (entry !== undefined && entry.users === 0) {
        this.evict(path, entry);
      }
    }
    return this.bytes + required <= this.byteBudget && this.items.size < CACHE_LIMIT;
  }

  private retain(path: string, entry: ThumbnailBitmap): ThumbnailLease {
    entry.users++;
    this.items.delete(path);
    this.items.set(path, entry);
    return new ThumbnailLease(entry.pixels, (): void => {
      entry.users--;
      if (entry.users === 0) {
        if (entry.discardOnRelease) {
          this.evict(path, entry);
        }
        this.capacityVersion++;
        this.wake(this.capacityWaiters);
      }
    });
  }

  private evict(path: string, entry: ThumbnailBitmap): void {
    this.items.delete(path);
    this.bytes -= entry.bytes;
    entry.pixels.release().catch((): void => {});
  }
}
