import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { MediaEntry, MediaType, MetadataUpdate } from '../../data/LibraryRepository';
import { readMediaDetails, writeAlbumCover, writeVideoFrame } from '../library/ThumbnailRenderer';
import { DirectMediaFile, directMediaId } from './DirectMedia';

const MAX_CACHED: number = 1000;

/** The file is no longer the scanned one. Not a decoding failure. */
class ThumbnailSkipped extends Error {
}

class ThumbnailJob {
  file: DirectMediaFile;
  target: string;
  callbacks: Set<(uri: string) => void> = new Set<(uri: string) => void>();
  /** The running attempt lost its last row; it must not count as a failure. */
  cancelled: boolean = false;

  constructor(file: DirectMediaFile, target: string) {
    this.file = file;
    this.target = target;
  }
}

/** Renders covers one at a time for rows on screen. The results live in the app cache. */
export class DirectThumbnailService {
  private static value: DirectThumbnailService = new DirectThumbnailService();

  static instance(): DirectThumbnailService {
    return DirectThumbnailService.value;
  }

  private dir: string = '';
  private jobs: Map<string, ThumbnailJob> = new Map<string, ThumbnailJob>();
  private failed: Set<string> = new Set<string>();
  private running: boolean = false;
  private visible: boolean = false;
  private foreground: boolean = true;
  private covered: boolean = false;

  /** Covers are rendered only while the list is on screen, never behind playback. */
  setVisible(visible: boolean): void {
    this.visible = visible;
    this.run();
  }

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    this.run();
  }

  /** True while something, such as the full-screen inline player, covers the list. */
  setCovered(covered: boolean): void {
    this.covered = covered;
    this.run();
  }

  private get paused(): boolean {
    return this.covered || !this.visible || !this.foreground;
  }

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
      this.prune();
    } catch (err) {
      // Rows keep their placeholder.
    }
  }

  /** Returns a cancel function. The callback receives an image URI, or is never called. */
  request(file: DirectMediaFile, callback: (uri: string) => void): () => void {
    const target: string = this.targetFor(file);
    if (target.length === 0 || this.failed.has(target)) {
      return (): void => {};
    }
    let job: ThumbnailJob | undefined = this.jobs.get(target);
    if (job === undefined) {
      job = new ThumbnailJob(file, target);
      this.jobs.set(target, job);
    }
    const active: ThumbnailJob = job;
    active.callbacks.add(callback);
    this.run();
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

  private async run(): Promise<void> {
    if (this.running) {
      return;
    }
    this.running = true;
    try {
      while (this.jobs.size > 0 && !this.paused) {
        const job: ThumbnailJob = Array.from(this.jobs.values())[0];
        if (job.callbacks.size === 0) {
          this.jobs.delete(job.target);
          continue;
        }
        job.cancelled = false;
        let interrupted: boolean = false;
        const wanted = (): boolean => {
          interrupted = interrupted || job.cancelled || this.paused;
          return !interrupted;
        };
        let uri: string = '';
        let skipped: boolean = false;
        try {
          if (await fs.access(job.target) || (await this.renderVerified(job.file, job.target, wanted)).length > 0) {
            uri = fileUri.getUriFromPath(job.target);
          }
        } catch (err) {
          // Recorded below unless the attempt was interrupted or skipped.
          skipped = err instanceof ThumbnailSkipped;
        }
        if (skipped) {
          this.jobs.delete(job.target);
          continue;
        }
        if (uri.length === 0 && !wanted()) {
          // Paused work resumes later; a row that came back gets another attempt.
          continue;
        }
        this.jobs.delete(job.target);
        if (uri.length === 0) {
          this.failed.add(job.target);
        } else {
          for (const callback of Array.from(job.callbacks)) {
            callback(uri);
          }
        }
      }
    } finally {
      this.running = false;
    }
  }

  /** A cached cover always belongs to the size and time in its name. */
  private async renderVerified(file: DirectMediaFile, target: string, wanted: () => boolean): Promise<string> {
    const result: string = await this.render(file, target, wanted);
    if (result.length > 0) {
      let same: boolean = false;
      try {
        const info: fs.Stat = await fs.stat(file.location);
        same = info.size === file.size && info.mtime === file.mtime;
      } catch (err) {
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
      const update: MetadataUpdate = new MetadataUpdate();
      const dup: fs.File = fs.dup(source.fd);
      try {
        const extractor: media.AVMetadataExtractor = await media.createAVMetadataExtractor();
        try {
          const descriptor: media.AVFileDescriptor = { fd: dup.fd, offset: 0, length: size };
          extractor.fdSrc = descriptor;
          await readMediaDetails(extractor, update);
          if (file.mediaType === MediaType.AUDIO) {
            return wanted() ? await writeAlbumCover(extractor, false, target, wanted) : '';
          }
        } finally {
          await extractor.release().catch((): void => {});
        }
      } finally {
        await fs.close(dup).catch((): void => {});
      }
      return wanted() ? await writeVideoFrame(source, size, new MediaEntry(), update, false, target, wanted) : '';
    } finally {
      await fs.close(source).catch((): void => {});
    }
  }

  private prune(): void {
    const names: string[] = fs.listFileSync(this.dir);
    if (names.length <= MAX_CACHED) {
      return;
    }
    const paths: string[] = names.map((name: string): string => this.dir + '/' + name);
    const times: Map<string, number> = new Map<string, number>();
    for (const path of paths) {
      times.set(path, fs.statSync(path).mtime);
    }
    paths.sort((a: string, b: string): number => (times.get(a) ?? 0) - (times.get(b) ?? 0));
    for (const path of paths.slice(0, paths.length - MAX_CACHED / 2)) {
      fs.unlinkSync(path);
    }
  }
}
