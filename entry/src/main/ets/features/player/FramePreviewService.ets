import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'FramePreview';

const CACHE_LIMIT: number = 24;
const PREVIEW_WIDTH: number = 320;
const PREVIEW_HEIGHT: number = 180;
const CACHE_BUCKET_MS: number = 1000;
// ArkUI may still render the previous Image for a short time after the state
// is cleared; never free a cached PixelMap in the same task as the close.
const FRAME_RELEASE_DELAY_MS: number = 1000;

export type FramePreviewSink = (frame: image.PixelMap | undefined,
  atMs: number, token: number) => boolean;

/**
 * Single-instance AVImageGenerator for the drag preview.
 *
 * The generator opens its own read-only fd: the SDK explicitly forbids sharing
 * a resource handle with the AVPlayer that is reading the same file.
 * Requests are serialized; while a frame is in flight only the newest target
 * is kept, and stale results are cached but never delivered.
 */
export class FramePreviewService {
  private generator: media.AVImageGenerator | undefined = undefined;
  private file: fs.File | undefined = undefined;
  private path: string = '';
  private disposed: boolean = true;
  private opening: boolean = false;
  private openSeq: number = 0;
  private epoch: number = 0;
  private inFlight: boolean = false;
  private pendingMs: number = -1;
  private pendingToken: number = 0;
  private pendingSink: FramePreviewSink | undefined = undefined;
  private latestRequestedMs: number = -1;
  private latestToken: number = 0;
  private cache: Map<number, image.PixelMap> = new Map<number, image.PixelMap>();
  private order: number[] = [];
  private lastDeliveredKey: number = -1;
  private previousDeliveredKey: number = -1;

  isReady(): boolean {
    return !this.disposed && this.generator !== undefined;
  }

  /** Opens a private fd for the given local file. Idempotent per path. */
  async open(path: string): Promise<boolean> {
    if (path.length === 0) {
      return false;
    }
    if (this.isReady() && this.path === path) {
      return true;
    }
    if (this.opening) {
      return false;
    }
    this.opening = true;
    const openToken: number = ++this.openSeq;
    this.epoch++;
    this.releaseResources();
    this.disposed = false;
    this.path = path;
    this.pendingMs = -1;
    this.pendingSink = undefined;
    this.latestRequestedMs = -1;
    this.latestToken = 0;
    let file: fs.File | undefined = undefined;
    let generator: media.AVImageGenerator | undefined = undefined;
    try {
      file = await fs.open(path, fs.OpenMode.READ_ONLY);
      const stat: fs.Stat = await fs.stat(file.fd);
      if (stat.size <= 0) {
        throw new Error('empty preview source');
      }
      generator = await media.createAVImageGenerator();
      if (this.disposed || openToken !== this.openSeq) {
        throw new Error('preview open superseded');
      }
      generator.fdSrc = { fd: file.fd, offset: 0, length: stat.size };
      this.file = file;
      this.generator = generator;
      if (openToken === this.openSeq) {
        this.opening = false;
      }
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'preview open failed code=%{public}d', e.code !== undefined ? e.code : -1);
      if (generator !== undefined) {
        generator.release().catch((): void => {});
      }
      if (file !== undefined) {
        fs.close(file).catch((): void => {});
      }
      if (openToken === this.openSeq) {
        this.opening = false;
      }
      return false;
    }
  }

  /**
   * Requests the frame closest to targetMs. Callback fires only for the newest
   * target/token (or with undefined on failure); older results are cached.
   */
  request(targetMs: number, token: number, sink: FramePreviewSink): void {
    if (!Number.isFinite(targetMs)) {
      sink(undefined, 0, token);
      return;
    }
    const ms: number = Math.max(0, Math.round(targetMs));
    if (!this.isReady()) {
      sink(undefined, ms, token);
      return;
    }
    this.latestRequestedMs = ms;
    this.latestToken = token;
    const key: number = this.keyOf(ms);
    const cached: image.PixelMap | undefined = this.getCached(key);
    if (cached !== undefined) {
      this.pendingMs = -1;
      this.pendingSink = undefined;
      if (sink(cached, key, token)) {
        this.previousDeliveredKey = this.lastDeliveredKey;
        this.lastDeliveredKey = key;
      }
      return;
    }
    if (this.inFlight) {
      this.pendingMs = ms;
      this.pendingToken = token;
      this.pendingSink = sink;
      return;
    }
    this.run(ms, token, sink);
  }

  release(): void {
    this.disposed = true;
    this.epoch++;
    this.openSeq++;
    this.opening = false;
    this.releaseResources();
    this.path = '';
    this.pendingMs = -1;
    this.pendingSink = undefined;
    this.latestRequestedMs = -1;
    this.latestToken = 0;
  }

  private releaseResources(): void {
    const generator: media.AVImageGenerator | undefined = this.generator;
    this.generator = undefined;
    if (generator !== undefined) {
      generator.release().catch((): void => {});
    }
    const file: fs.File | undefined = this.file;
    this.file = undefined;
    if (file !== undefined) {
      fs.close(file).catch((): void => {});
    }
    this.releaseCache();
    this.inFlight = false;
  }

  private releaseCache(): void {
    const frames: image.PixelMap[] = [];
    for (let i = 0; i < this.order.length; i++) {
      const frame: image.PixelMap | undefined = this.cache.get(this.order[i]);
      if (frame !== undefined) {
        frames.push(frame);
      }
    }
    this.cache.clear();
    this.order = [];
    this.lastDeliveredKey = -1;
    this.previousDeliveredKey = -1;
    if (frames.length === 0) {
      return;
    }
    setTimeout((): void => {
      for (let i = 0; i < frames.length; i++) {
        this.releaseFrame(frames[i]);
      }
    }, FRAME_RELEASE_DELAY_MS);
  }

  private releaseFrame(frame: image.PixelMap): void {
    try {
      frame.release();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'preview frame release failed');
    }
  }

  private keyOf(ms: number): number {
    return Math.max(0, Math.round(ms / CACHE_BUCKET_MS) * CACHE_BUCKET_MS);
  }

  private run(ms: number, token: number, sink: FramePreviewSink): void {
    const generator: media.AVImageGenerator | undefined = this.generator;
    if (generator === undefined || this.disposed) {
      sink(undefined, ms, token);
      return;
    }
    const epoch: number = this.epoch;
    this.inFlight = true;
    generator.fetchFrameByTime(ms * 1000, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
      { width: PREVIEW_WIDTH, height: PREVIEW_HEIGHT }).then((frame: image.PixelMap): void => {
      if (this.disposed || epoch !== this.epoch) {
        this.releaseFrame(frame);
        return;
      }
      this.put(ms, frame);
      if (this.latestRequestedMs === ms && this.latestToken === token) {
        if (sink(frame, this.keyOf(ms), token)) {
          this.previousDeliveredKey = this.lastDeliveredKey;
          this.lastDeliveredKey = this.keyOf(ms);
        }
      }
      this.finishRun(epoch);
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'preview fetch failed code=%{public}d',
        err.code !== undefined ? err.code : -1);
      if (!this.disposed && epoch === this.epoch &&
        this.latestRequestedMs === ms && this.latestToken === token) {
        sink(undefined, ms, token);
      }
      this.finishRun(epoch);
    });
  }

  private finishRun(epoch: number): void {
    if (this.disposed || epoch !== this.epoch) {
      return;
    }
    this.inFlight = false;
    const nextMs: number = this.pendingMs;
    const nextToken: number = this.pendingToken;
    const nextSink: FramePreviewSink | undefined = this.pendingSink;
    this.pendingMs = -1;
    this.pendingSink = undefined;
    if (nextMs < 0 || nextSink === undefined) {
      return;
    }
    const key: number = this.keyOf(nextMs);
    const cached: image.PixelMap | undefined = this.getCached(key);
    if (cached !== undefined) {
      if (nextSink(cached, key, nextToken)) {
        this.previousDeliveredKey = this.lastDeliveredKey;
        this.lastDeliveredKey = key;
      }
      return;
    }
    this.run(nextMs, nextToken, nextSink);
  }

  private getCached(key: number): image.PixelMap | undefined {
    const frame: image.PixelMap | undefined = this.cache.get(key);
    if (frame !== undefined) {
      this.order.splice(this.order.indexOf(key), 1);
      this.order.push(key);
    }
    return frame;
  }

  private put(ms: number, frame: image.PixelMap): void {
    const key: number = this.keyOf(ms);
    if (this.cache.has(key)) {
      this.releaseFrame(frame);
      return;
    }
    this.cache.set(key, frame);
    this.order.push(key);
    if (this.order.length > CACHE_LIMIT) {
      // The page may still be rendering either of the last two frames.
      const index: number = this.order.findIndex((cachedKey: number): boolean =>
        cachedKey !== this.lastDeliveredKey && cachedKey !== this.previousDeliveredKey);
      const oldest: number = this.order[index];
      this.order.splice(index, 1);
      const evicted: image.PixelMap | undefined = this.cache.get(oldest);
      this.cache.delete(oldest);
      if (evicted !== undefined) {
        this.releaseFrame(evicted);
      }
    }
  }
}
