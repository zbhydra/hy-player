import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { recoverBackupSync, writeTextAtomic } from './AtomicFile';
import { DownloadErrorKey, DownloadFailure, DownloadRecord, DownloadState } from '../features/download/DownloadTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'DownloadRepository';
const DOWNLOAD_VERSION: number = 1;
const DOWNLOAD_FILE: string = 'downloads.json';

class DownloadData { version: number = DOWNLOAD_VERSION; tasks: DownloadRecord[] = []; }
export type DownloadListener = () => void;

const strOr = (v: string, fb: string): string => typeof v === 'string' ? v : fb;
const numOr = (v: number, fb: number): number => typeof v === 'number' && Number.isFinite(v) ? v : fb;
const isLowerAlnum = (v: string): boolean => /^[a-z0-9]*$/.test(v);
const safeId = (v: string): boolean => v.startsWith('dl') && v.length >= 3 && v.length <= 64 && isLowerAlnum(v);
const safeExt = (v: string): boolean => v.length <= 8 && isLowerAlnum(v);
const baseName = (r: DownloadRecord): string => r.id + '.' + (r.extension.length > 0 ? r.extension : 'bin');

function downloadPathMatches(r: DownloadRecord, path: string, offlineDir: string, stagingDir: string): boolean {
  if (!safeId(r.id) || !safeExt(r.extension)) { return false; }
  const name: string = baseName(r);
  return (offlineDir.length > 0 && path === offlineDir + '/' + name) ||
    (stagingDir.length > 0 && (path === stagingDir + '/' + name ||
      path === stagingDir + '/' + name + '.part' || path === stagingDir + '/' + name + '.incoming'));
}

function cloneRecord(s: DownloadRecord): DownloadRecord {
  const c: DownloadRecord = new DownloadRecord();
  c.id = s.id; c.title = s.title; c.fileName = s.fileName; c.url = s.url; c.filePath = s.filePath;
  c.state = s.state; c.bytes = s.bytes; c.total = s.total; c.errorKey = s.errorKey; c.errorCode = s.errorCode;
  c.createdAt = s.createdAt; c.updatedAt = s.updatedAt; c.completedAt = s.completedAt; c.mediaId = s.mediaId;
  c.sha256 = s.sha256; c.expectedSha256 = s.expectedSha256; c.mime = s.mime; c.mediaType = s.mediaType;
  c.extension = s.extension; c.source = s.source; c.transport = s.transport; c.resumeEtag = s.resumeEtag;
  c.finalizePending = s.finalizePending; c.removePending = s.removePending; c.interrupted = s.interrupted; c.retryCount = s.retryCount;
  return c;
}

function normalizeRecord(raw: DownloadRecord, offlineDir: string, stagingDir: string): DownloadRecord {
  const r: DownloadRecord = new DownloadRecord();
  r.id = strOr(raw.id, ''); r.title = strOr(raw.title, ''); r.fileName = strOr(raw.fileName, '');
  r.url = strOr(raw.url, ''); r.filePath = strOr(raw.filePath, '');
  const st: string = strOr(raw.state, DownloadState.FAILED);
  r.state = (st === DownloadState.QUEUED || st === DownloadState.RUNNING || st === DownloadState.PAUSED ||
    st === DownloadState.COMPLETED || st === DownloadState.FAILED) ? st : DownloadState.FAILED;
  r.bytes = Math.max(0, numOr(raw.bytes, 0)); r.total = Math.max(0, numOr(raw.total, 0));
  r.errorKey = strOr(raw.errorKey, ''); r.errorCode = numOr(raw.errorCode, 0);
  r.createdAt = numOr(raw.createdAt, 0); r.updatedAt = numOr(raw.updatedAt, 0); r.completedAt = numOr(raw.completedAt, 0);
  r.mediaId = strOr(raw.mediaId, ''); r.sha256 = strOr(raw.sha256, ''); r.expectedSha256 = strOr(raw.expectedSha256, '');
  r.mime = strOr(raw.mime, ''); r.mediaType = strOr(raw.mediaType, ''); r.extension = strOr(raw.extension, '');
  r.source = strOr(raw.source, ''); r.transport = strOr(raw.transport, ''); r.resumeEtag = strOr(raw.resumeEtag, '');
  r.finalizePending = raw.finalizePending === true; r.removePending = raw.removePending === true;
  r.interrupted = raw.interrupted === true; r.retryCount = numOr(raw.retryCount, 0);
  if (!safeId(r.id)) {
    r.id = 'dl' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    r.state = DownloadState.FAILED; r.errorKey = 'path'; r.filePath = ''; r.finalizePending = false; r.removePending = false;
  }
  if (!safeExt(r.extension)) { r.extension = 'bin'; }
  if (r.filePath.length > 0 && !downloadPathMatches(r, r.filePath, offlineDir, stagingDir)) {
    r.filePath = ''; r.state = DownloadState.FAILED; r.errorKey = 'path'; r.finalizePending = false; r.removePending = false;
  }
  if (r.state === DownloadState.COMPLETED && r.filePath.length === 0) { r.state = DownloadState.FAILED; r.errorKey = 'file'; }
  return r;
}

export class DownloadRepository {
  private static instanceValue: DownloadRepository | undefined = undefined;
  static instance(): DownloadRepository {
    if (DownloadRepository.instanceValue === undefined) { DownloadRepository.instanceValue = new DownloadRepository(); }
    return DownloadRepository.instanceValue;
  }

  private data: DownloadData = new DownloadData();
  private byId: Map<string, DownloadRecord> = new Map<string, DownloadRecord>();
  private storePath: string = ''; private offlineDir: string = ''; private stagingDir: string = '';
  private ready: boolean = false; private initPromise: Promise<void> | undefined = undefined;
  private listeners: DownloadListener[] = []; private writeTail: Promise<void> = Promise.resolve();
  private lastWriteAt: number = 0;

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise === undefined) {
      this.initPromise = this.doInit(context).catch((err: Error): void => { this.initPromise = undefined; throw err; });
    }
    return this.initPromise;
  }

  isReady(): boolean { return this.ready; }
  offlineDirPath(): string { return this.offlineDir; }
  offlinePath(r: DownloadRecord): string { return this.offlineDir + '/' + baseName(r); }
  stagingPath(r: DownloadRecord, stream: boolean): string { return this.stagingDir + '/' + baseName(r) + (stream ? '.part' : ''); }
  incomingPath(r: DownloadRecord): string { return this.stagingDir + '/' + baseName(r) + '.incoming'; }
  ownsPath(r: DownloadRecord, path: string): boolean { return downloadPathMatches(r, path, this.offlineDir, this.stagingDir); }
  scheduleSave(): void { this.saveNow().catch((): void => {}); }
  saveNow(): Promise<void> { return this.queueWrite((): Promise<void> => this.writeData(this.data.tasks)); }
  addListener(l: DownloadListener): void { if (this.listeners.indexOf(l) < 0) { this.listeners.push(l); } }
  removeListener(l: DownloadListener): void { const i: number = this.listeners.indexOf(l); if (i >= 0) { this.listeners.splice(i, 1); } }
  notify(): void { for (const l of this.listeners.slice()) { try { l(); } catch (_err) {} } }
  refs(): DownloadRecord[] { return this.data.tasks; }
  find(id: string): DownloadRecord | undefined { return this.byId.get(id); }
  count(): number { return this.data.tasks.length; }
  lastPersistedAt(): number { return this.lastWriteAt; }

  list(): DownloadRecord[] {
    return this.data.tasks.map(cloneRecord).sort((a: DownloadRecord, b: DownloadRecord): number => b.updatedAt - a.updatedAt);
  }
  activeCount(): number {
    return this.data.tasks.filter((r: DownloadRecord): boolean =>
      r.state === DownloadState.RUNNING || r.state === DownloadState.QUEUED || r.state === DownloadState.PAUSED).length;
  }
  completedCount(): number { return this.data.tasks.filter((r: DownloadRecord): boolean => r.state === DownloadState.COMPLETED).length; }

  private rebuildIndex(): void {
    this.byId.clear();
    for (const r of this.data.tasks) { this.byId.set(r.id, r); }
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    this.storePath = context.filesDir + '/' + DOWNLOAD_FILE;
    this.offlineDir = context.filesDir + '/media/offline';
    this.stagingDir = context.filesDir;
    for (const d of [this.offlineDir, this.stagingDir]) {
      try { if (!(await fs.access(d))) { await fs.mkdir(d, true); } } catch (_err) {}
    }
    recoverBackupSync(this.storePath);
    try {
      if (await fs.access(this.storePath)) {
        const parsed: DownloadData = JSON.parse(await fs.readText(this.storePath)) as DownloadData;
        if (parsed === null || parsed.version !== DOWNLOAD_VERSION || !Array.isArray(parsed.tasks)) {
          throw new DownloadFailure(DownloadErrorKey.SAVE);
        }
        const data: DownloadData = new DownloadData();
        const ids: Set<string> = new Set<string>();
        for (const item of parsed.tasks) {
          if (item === null || item === undefined || typeof item !== 'object') { continue; }
          const rec: DownloadRecord = normalizeRecord(item, this.offlineDir, this.stagingDir);
          if (!ids.has(rec.id)) { ids.add(rec.id); data.tasks.push(rec); }
        }
        this.data = data; this.rebuildIndex();
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'downloads read failed code=%{public}d', (err as BusinessError).code);
      throw new DownloadFailure(DownloadErrorKey.SAVE);
    }
    this.ready = true; this.notify();
  }

  private async writeData(tasks: DownloadRecord[]): Promise<void> {
    if (this.storePath.length === 0) { throw new DownloadFailure(DownloadErrorKey.SAVE); }
    const snap: DownloadData = new DownloadData(); snap.tasks = tasks;
    try { await writeTextAtomic(this.storePath, JSON.stringify(snap)); this.lastWriteAt = Date.now(); }
    catch (err) { hilog.error(DOMAIN, TAG, 'downloads save failed code=%{public}d', (err as BusinessError).code); throw new DownloadFailure(DownloadErrorKey.SAVE); }
  }

  private queueWrite(write: () => Promise<void>): Promise<void> {
    const res: Promise<void> = this.writeTail.then(write);
    this.writeTail = res.catch((): void => {});
    return res;
  }

  addAndSave(record: DownloadRecord): Promise<void> {
    return this.queueWrite(async (): Promise<void> => {
      const tasks: DownloadRecord[] = this.data.tasks.concat([record]);
      await this.writeData(tasks); this.data.tasks = tasks; this.byId.set(record.id, record); this.notify();
    });
  }

  updateAndSave(record: DownloadRecord, update: (next: DownloadRecord) => void): Promise<void> {
    return this.queueWrite(async (): Promise<void> => {
      const idx: number = this.data.tasks.indexOf(record);
      if (idx < 0) { throw new DownloadFailure(DownloadErrorKey.INTERRUPTED); }
      const next: DownloadRecord = cloneRecord(record);
      update(next);
      const tasks: DownloadRecord[] = this.data.tasks.slice(); tasks[idx] = next;
      await this.writeData(tasks); this.data.tasks = tasks; this.byId.set(next.id, next); this.notify();
    });
  }

  removeAndSave(ids: string[]): Promise<void> {
    const removed: Set<string> = new Set<string>(ids);
    return this.queueWrite(async (): Promise<void> => {
      const tasks: DownloadRecord[] = this.data.tasks.filter((r: DownloadRecord): boolean => !removed.has(r.id));
      await this.writeData(tasks); this.data.tasks = tasks; this.rebuildIndex(); this.notify();
    });
  }
}
