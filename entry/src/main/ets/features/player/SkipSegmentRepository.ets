/**
 * P-12 manual intro/outro marks. One JSON document in filesDir keyed by the
 * library item id; no titles, paths or URLs are stored or logged.
 *
 * A mark is a pair of millisecond offsets. Intro/outro may be set
 * independently. Writes use tmp+fsync then a renamed .bak swap; a load
 * failure is fail-closed (marks hidden, saving refused) so a corrupt file is
 * never overwritten silently.
 */

import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { LibraryRepository } from '../../data/LibraryRepository';

const DOMAIN: number = 0x0000;
const TAG: string = 'SkipSegment';
const FILE_NAME: string = 'skip_segments.json';
const MAX_ITEMS: number = 10000;
const MAX_MARK_MS: number = 86400000;
const MIN_SEGMENT_MS: number = 500;

export const SKIP_OK: string = 'ok';
export const SKIP_IO: string = 'io';
export const SKIP_LOAD: string = 'load';
export const SKIP_INVALID: string = 'invalid';
export const SKIP_LIMIT: string = 'limit';

export class SkipSegment {
  itemId: string = '';
  introStartMs: number = -1;
  introEndMs: number = -1;
  outroStartMs: number = -1;
  outroEndMs: number = -1;
  updatedAt: number = 0;
}

class SkipData {
  version: number = 1;
  segments: SkipSegment[] = [];
}

function validPair(startMs: number, endMs: number): boolean {
  return Number.isFinite(startMs) && Number.isFinite(endMs) &&
    startMs >= 0 && endMs >= startMs + MIN_SEGMENT_MS && endMs <= MAX_MARK_MS;
}

export class SkipSegmentRepository {
  private static instanceValue: SkipSegmentRepository | undefined = undefined;

  static instance(): SkipSegmentRepository {
    if (SkipSegmentRepository.instanceValue === undefined) {
      SkipSegmentRepository.instanceValue = new SkipSegmentRepository();
    }
    return SkipSegmentRepository.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private data: SkipData = new SkipData();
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
      if (!fs.accessSync(this.path()) && fs.accessSync(this.backupPath())) {
        fs.renameSync(this.backupPath(), this.path());
      }
      if (!fs.accessSync(this.path())) {
        this.loadFailed = false;
        return true;
      }
      const parsed: SkipData = JSON.parse(fs.readTextSync(this.path())) as SkipData;
      if (parsed === null || parsed === undefined || parsed.version !== 1 ||
        !Array.isArray(parsed.segments)) {
        this.loaded = false;
        this.loadFailed = true;
        return false;
      }
      if (parsed.segments.length > MAX_ITEMS) {
        this.loaded = false;
        this.loadFailed = true;
        return false;
      }
      const sanitized: SkipData = new SkipData();
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < parsed.segments.length; i++) {
        const raw: SkipSegment = parsed.segments[i];
        // Fail closed on any malformed record: silently dropping it and then
        // saving would destroy the user's original document.
        if (raw === null || raw === undefined || typeof raw.itemId !== 'string' ||
          raw.itemId.length === 0 || raw.itemId.length > 128 ||
          typeof raw.updatedAt !== 'number' || !Number.isFinite(raw.updatedAt) ||
          typeof raw.introStartMs !== 'number' || typeof raw.introEndMs !== 'number' ||
          typeof raw.outroStartMs !== 'number' || typeof raw.outroEndMs !== 'number' ||
          !Number.isFinite(raw.introStartMs) || !Number.isFinite(raw.introEndMs) ||
          !Number.isFinite(raw.outroStartMs) || !Number.isFinite(raw.outroEndMs) ||
          seen.has(raw.itemId)) {
          this.loaded = false;
          this.loadFailed = true;
          return false;
        }
        const introUnset: boolean = raw.introStartMs === -1 && raw.introEndMs === -1;
        const outroUnset: boolean = raw.outroStartMs === -1 && raw.outroEndMs === -1;
        const introStart: number = introUnset ? -1 : Math.round(raw.introStartMs);
        const introEnd: number = introUnset ? -1 : Math.round(raw.introEndMs);
        const outroStart: number = outroUnset ? -1 : Math.round(raw.outroStartMs);
        const outroEnd: number = outroUnset ? -1 : Math.round(raw.outroEndMs);
        if ((!introUnset && !validPair(introStart, introEnd)) ||
          (!outroUnset && !validPair(outroStart, outroEnd)) ||
          (introUnset && outroUnset)) {
          this.loaded = false;
          this.loadFailed = true;
          return false;
        }
        const entry: SkipSegment = new SkipSegment();
        entry.itemId = raw.itemId;
        entry.introStartMs = introStart;
        entry.introEndMs = introEnd;
        entry.outroStartMs = outroStart;
        entry.outroEndMs = outroEnd;
        entry.updatedAt = Math.max(0, Math.round(raw.updatedAt));
        sanitized.segments.push(entry);
        seen.add(raw.itemId);
      }
      this.data = sanitized;
      this.loadFailed = false;
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'skip load failed code=%{public}d', e.code);
      this.loaded = false;
      this.loadFailed = true;
      return false;
    }
  }

  private persist(): boolean {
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
      } catch (renameErr) {
        // Keep the previous committed document as .bak; never delete the
        // only remaining valid copy.
        try {
          if (fs.accessSync(this.backupPath())) {
            if (!fs.accessSync(this.path())) {
              return false;
            }
            fs.unlinkSync(this.backupPath());
          }
          if (fs.accessSync(this.path())) {
            fs.renameSync(this.path(), this.backupPath());
          }
          fs.renameSync(tmp, this.path());
          return true;
        } catch (swapErr) {
          try {
            if (!fs.accessSync(this.path()) && fs.accessSync(this.backupPath())) {
              fs.renameSync(this.backupPath(), this.path());
            }
          } catch (restoreErr) {
            hilog.warn(DOMAIN, TAG, 'skip restore failed');
          }
          return false;
        }
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'skip save failed code=%{public}d', e.code);
      if (file !== undefined) {
        try {
          fs.closeSync(file);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'skip close failed');
        }
      }
      return false;
    }
  }

  hasLoadFailure(): boolean {
    return this.ensureLoaded() ? false : true;
  }

  get(itemId: string): SkipSegment | undefined {
    if (itemId.length === 0 || !this.ensureLoaded()) {
      return undefined;
    }
    for (let i = 0; i < this.data.segments.length; i++) {
      if (this.data.segments[i].itemId === itemId) {
        const copy: SkipSegment = new SkipSegment();
        copy.itemId = this.data.segments[i].itemId;
        copy.introStartMs = this.data.segments[i].introStartMs;
        copy.introEndMs = this.data.segments[i].introEndMs;
        copy.outroStartMs = this.data.segments[i].outroStartMs;
        copy.outroEndMs = this.data.segments[i].outroEndMs;
        copy.updatedAt = this.data.segments[i].updatedAt;
        return copy;
      }
    }
    return undefined;
  }

  private cloneAll(): SkipSegment[] {
    const result: SkipSegment[] = [];
    for (let i = 0; i < this.data.segments.length; i++) {
      const source: SkipSegment = this.data.segments[i];
      const copy: SkipSegment = new SkipSegment();
      copy.itemId = source.itemId;
      copy.introStartMs = source.introStartMs;
      copy.introEndMs = source.introEndMs;
      copy.outroStartMs = source.outroStartMs;
      copy.outroEndMs = source.outroEndMs;
      copy.updatedAt = source.updatedAt;
      result.push(copy);
    }
    return result;
  }

  /**
   * Saves both pairs. Pass -1/-1 for "not set". A pair that is present but
   * invalid rejects the whole update so a typo cannot persist a backwards
   * segment.
   */
  save(itemId: string, introStartMs: number, introEndMs: number,
    outroStartMs: number, outroEndMs: number): string {
    if (!this.ensureLoaded()) {
      return SKIP_LOAD;
    }
    if (itemId.length === 0 || itemId.length > 128) {
      return SKIP_INVALID;
    }
    const introUnset: boolean = introStartMs === -1 && introEndMs === -1;
    const outroUnset: boolean = outroStartMs === -1 && outroEndMs === -1;
    const introStart: number = introUnset ? -1 : Math.round(introStartMs);
    const introEnd: number = introUnset ? -1 : Math.round(introEndMs);
    const outroStart: number = outroUnset ? -1 : Math.round(outroStartMs);
    const outroEnd: number = outroUnset ? -1 : Math.round(outroEndMs);
    if ((!introUnset && !validPair(introStart, introEnd)) ||
      (!outroUnset && !validPair(outroStart, outroEnd))) {
      return SKIP_INVALID;
    }
    if (introUnset && outroUnset) {
      return this.clear(itemId);
    }
    const snapshot: SkipSegment[] = this.cloneAll();
    let target: SkipSegment | undefined = undefined;
    for (let i = 0; i < this.data.segments.length; i++) {
      if (this.data.segments[i].itemId === itemId) {
        target = this.data.segments[i];
        break;
      }
    }
    if (target === undefined) {
      if (this.data.segments.length >= MAX_ITEMS) {
        return SKIP_LIMIT;
      }
      target = new SkipSegment();
      target.itemId = itemId;
      this.data.segments.push(target);
    }
    target.introStartMs = introStart;
    target.introEndMs = introEnd;
    target.outroStartMs = outroStart;
    target.outroEndMs = outroEnd;
    target.updatedAt = Date.now();
    if (!this.persist()) {
      this.data.segments = snapshot;
      return SKIP_IO;
    }
    return SKIP_OK;
  }

  clear(itemId: string): string {
    if (!this.ensureLoaded()) {
      return SKIP_LOAD;
    }
    const kept: SkipSegment[] = [];
    let found: boolean = false;
    for (let i = 0; i < this.data.segments.length; i++) {
      if (this.data.segments[i].itemId === itemId) {
        found = true;
      } else {
        kept.push(this.data.segments[i]);
      }
    }
    if (!found) {
      return SKIP_OK;
    }
    const snapshot: SkipSegment[] = this.data.segments;
    this.data.segments = kept;
    if (!this.persist()) {
      this.data.segments = snapshot;
      return SKIP_IO;
    }
    return SKIP_OK;
  }
}
