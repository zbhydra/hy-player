import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { recoverBackupSync, writeTextAtomicSync } from '../../data/AtomicFile';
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

function cloneSegment(src: SkipSegment): SkipSegment {
  const c: SkipSegment = new SkipSegment();
  c.itemId = src.itemId;
  c.introStartMs = src.introStartMs;
  c.introEndMs = src.introEndMs;
  c.outroStartMs = src.outroStartMs;
  c.outroEndMs = src.outroEndMs;
  c.updatedAt = src.updatedAt;
  return c;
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
  private byItem: Map<string, SkipSegment> = new Map<string, SkipSegment>();
  private loaded: boolean = false;
  private loadFailed: boolean = false;

  private path(): string {
    const dir: string = this.repo.filesDirPath();
    return dir.length > 0 ? dir + '/' + FILE_NAME : '';
  }

  private rebuildIndex(): void {
    this.byItem.clear();
    for (let i = 0; i < this.data.segments.length; i++) {
      this.byItem.set(this.data.segments[i].itemId, this.data.segments[i]);
    }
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
      const parsed: SkipData = JSON.parse(fs.readTextSync(filePath)) as SkipData;
      if (parsed === null || parsed === undefined || parsed.version !== 1 ||
        !Array.isArray(parsed.segments) || parsed.segments.length > MAX_ITEMS) {
        this.loadFailed = true;
        return false;
      }
      const sanitized: SkipData = new SkipData();
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < parsed.segments.length; i++) {
        const raw: SkipSegment = parsed.segments[i];
        if (raw === null || raw === undefined || typeof raw.itemId !== 'string' ||
          raw.itemId.length === 0 || raw.itemId.length > 128 ||
          typeof raw.updatedAt !== 'number' || !Number.isFinite(raw.updatedAt) ||
          typeof raw.introStartMs !== 'number' || typeof raw.introEndMs !== 'number' ||
          typeof raw.outroStartMs !== 'number' || typeof raw.outroEndMs !== 'number' ||
          !Number.isFinite(raw.introStartMs) || !Number.isFinite(raw.introEndMs) ||
          !Number.isFinite(raw.outroStartMs) || !Number.isFinite(raw.outroEndMs) ||
          seen.has(raw.itemId)) {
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
          (introUnset && outroUnset) ||
          (!introUnset && !outroUnset && introEnd > outroStart)) {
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
      this.rebuildIndex();
      this.loaded = true;
      this.loadFailed = false;
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'skip load failed code=%{public}d', (err as BusinessError).code);
      this.loaded = false;
      this.loadFailed = true;
      return false;
    }
  }

  private persist(): boolean {
    const filePath: string = this.path();
    if (filePath.length === 0) {
      return false;
    }
    try {
      return writeTextAtomicSync(filePath, JSON.stringify(this.data), true);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'skip save failed code=%{public}d', (err as BusinessError).code);
      return false;
    }
  }

  hasLoadFailure(): boolean { return !this.ensureLoaded(); }

  get(itemId: string): SkipSegment | undefined {
    if (itemId.length === 0 || !this.ensureLoaded()) {
      return undefined;
    }
    const found: SkipSegment | undefined = this.byItem.get(itemId);
    return found !== undefined ? cloneSegment(found) : undefined;
  }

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
      (!outroUnset && !validPair(outroStart, outroEnd)) ||
      (!introUnset && !outroUnset && introEnd > outroStart)) {
      return SKIP_INVALID;
    }
    if (introUnset && outroUnset) {
      return this.clear(itemId);
    }
    const snapshot: SkipSegment[] = this.data.segments.map(cloneSegment);
    let target: SkipSegment | undefined = this.byItem.get(itemId);
    if (target === undefined) {
      if (this.data.segments.length >= MAX_ITEMS) {
        return SKIP_LIMIT;
      }
      target = new SkipSegment();
      target.itemId = itemId;
      this.data.segments.push(target);
      this.byItem.set(itemId, target);
    }
    target.introStartMs = introStart;
    target.introEndMs = introEnd;
    target.outroStartMs = outroStart;
    target.outroEndMs = outroEnd;
    target.updatedAt = Date.now();
    if (!this.persist()) {
      this.data.segments = snapshot;
      this.rebuildIndex();
      return SKIP_IO;
    }
    return SKIP_OK;
  }

  clear(itemId: string): string {
    if (!this.ensureLoaded()) {
      return SKIP_LOAD;
    }
    if (!this.byItem.has(itemId)) {
      return SKIP_OK;
    }
    const snapshot: SkipSegment[] = this.data.segments;
    this.data.segments = this.data.segments.filter((s: SkipSegment): boolean => s.itemId !== itemId);
    this.rebuildIndex();
    if (!this.persist()) {
      this.data.segments = snapshot;
      this.rebuildIndex();
      return SKIP_IO;
    }
    return SKIP_OK;
  }
}
