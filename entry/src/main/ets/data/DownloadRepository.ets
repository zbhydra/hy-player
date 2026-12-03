import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DownloadErrorKey, DownloadFailure, DownloadRecord, DownloadState } from '../features/download/DownloadTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'DownloadRepository';
const DOWNLOAD_VERSION: number = 1;
const DOWNLOAD_FILE: string = 'downloads.json';

class DownloadData {
  version: number = DOWNLOAD_VERSION;
  tasks: DownloadRecord[] = [];
}

export type DownloadListener = () => void;

function stringOr(value: string, fallback: string): string {
  return typeof value === 'string' ? value : fallback;
}

function numberOr(value: number, fallback: number): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function stateValid(value: string): boolean {
  return value === DownloadState.QUEUED || value === DownloadState.RUNNING ||
    value === DownloadState.PAUSED || value === DownloadState.COMPLETED ||
    value === DownloadState.FAILED;
}

function safeId(value: string): boolean {
  if (!value.startsWith('dl') || value.length < 3 || value.length > 64) {
    return false;
  }
  for (let i = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    const digit: boolean = code >= 48 && code <= 57;
    const lower: boolean = code >= 97 && code <= 122;
    if (!digit && !lower) {
      return false;
    }
  }
  return true;
}

function safeExtension(value: string): boolean {
  if (value.length === 0) {
    return true;
  }
  if (value.length > 8) {
    return false;
  }
  for (let i = 0; i < value.length; i++) {
    const code: number = value.charCodeAt(i);
    const digit: boolean = code >= 48 && code <= 57;
    const lower: boolean = code >= 97 && code <= 122;
    if (!digit && !lower) {
      return false;
    }
  }
  return true;
}

function downloadPathMatches(record: DownloadRecord, path: string, offlineDir: string, stagingDir: string): boolean {
  if (!safeId(record.id) || !safeExtension(record.extension)) {
    return false;
  }
  const name: string = downloadBaseName(record);
  return (offlineDir.length > 0 && path === offlineDir + '/' + name) ||
    (stagingDir.length > 0 && (path === stagingDir + '/' + name ||
      path === stagingDir + '/' + name + '.part' || path === stagingDir + '/' + name + '.incoming'));
}

function downloadBaseName(record: DownloadRecord): string {
  return record.id + '.' + (record.extension.length > 0 ? record.extension : 'bin');
}

function cloneRecord(source: DownloadRecord): DownloadRecord {
  const copy: DownloadRecord = new DownloadRecord();
  copy.id = source.id;
  copy.title = source.title;
  copy.fileName = source.fileName;
  copy.url = source.url;
  copy.filePath = source.filePath;
  copy.state = source.state;
  copy.bytes = source.bytes;
  copy.total = source.total;
  copy.errorKey = source.errorKey;
  copy.errorCode = source.errorCode;
  copy.createdAt = source.createdAt;
  copy.updatedAt = source.updatedAt;
  copy.completedAt = source.completedAt;
  copy.mediaId = source.mediaId;
  copy.sha256 = source.sha256;
  copy.expectedSha256 = source.expectedSha256;
  copy.mime = source.mime;
  copy.mediaType = source.mediaType;
  copy.extension = source.extension;
  copy.source = source.source;
  copy.transport = source.transport;
  copy.resumeEtag = source.resumeEtag;
  copy.finalizePending = source.finalizePending;
  copy.removePending = source.removePending;
  copy.interrupted = source.interrupted;
  copy.retryCount = source.retryCount;
  return copy;
}

function normalizeRecord(raw: DownloadRecord, offlineDir: string, stagingDir: string): DownloadRecord {
  const record: DownloadRecord = new DownloadRecord();
  record.id = stringOr(raw.id, '');
  record.title = stringOr(raw.title, '');
  record.fileName = stringOr(raw.fileName, '');
  record.url = stringOr(raw.url, '');
  record.filePath = stringOr(raw.filePath, '');
  record.state = stringOr(raw.state, DownloadState.FAILED);
  if (!stateValid(record.state)) {
    record.state = DownloadState.FAILED;
  }
  record.bytes = numberOr(raw.bytes, 0);
  record.total = numberOr(raw.total, 0);
  if (record.bytes < 0) {
    record.bytes = 0;
  }
  if (record.total < 0) {
    record.total = 0;
  }
  record.errorKey = stringOr(raw.errorKey, '');
  record.errorCode = numberOr(raw.errorCode, 0);
  record.createdAt = numberOr(raw.createdAt, 0);
  record.updatedAt = numberOr(raw.updatedAt, 0);
  record.completedAt = numberOr(raw.completedAt, 0);
  record.mediaId = stringOr(raw.mediaId, '');
  record.sha256 = stringOr(raw.sha256, '');
  record.expectedSha256 = stringOr(raw.expectedSha256, '');
  record.mime = stringOr(raw.mime, '');
  record.mediaType = stringOr(raw.mediaType, '');
  record.extension = stringOr(raw.extension, '');
  record.source = stringOr(raw.source, '');
  record.transport = stringOr(raw.transport, '');
  record.resumeEtag = stringOr(raw.resumeEtag, '');
  record.finalizePending = raw.finalizePending === true;
  record.removePending = raw.removePending === true;
  record.interrupted = raw.interrupted === true;
  record.retryCount = numberOr(raw.retryCount, 0);
  if (!safeId(record.id)) {
    record.id = 'dl' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    record.state = DownloadState.FAILED;
    record.errorKey = 'path';
    record.filePath = '';
    record.finalizePending = false;
    record.removePending = false;
  }
  if (!safeExtension(record.extension)) {
    record.extension = 'bin';
  }
  if (record.filePath.length > 0 && !downloadPathMatches(record, record.filePath, offlineDir, stagingDir)) {
    record.filePath = '';
    record.state = DownloadState.FAILED;
    record.errorKey = 'path';
    record.finalizePending = false;
    record.removePending = false;
  }
  if (record.state === DownloadState.COMPLETED && record.filePath.length === 0) {
    record.state = DownloadState.FAILED;
    record.errorKey = 'file';
  }
  return record;
}

/**
 * JSON-file backed download queue. The media library stays the source of truth
 * for playable offline entries; this document only tracks transfer state and
 * never stores auth headers. Writes are temp-file + rename and serialized.
 */
export class DownloadRepository {
  private static instanceValue: DownloadRepository | undefined = undefined;

  static instance(): DownloadRepository {
    if (DownloadRepository.instanceValue === undefined) {
      DownloadRepository.instanceValue = new DownloadRepository();
    }
    return DownloadRepository.instanceValue;
  }

  private data: DownloadData = new DownloadData();
  private storePath: string = '';
  private offlineDir: string = '';
  private stagingDir: string = '';
  private ready: boolean = false;
  private initPromise: Promise<void> | undefined = undefined;
  private listeners: DownloadListener[] = [];
  private writeTail: Promise<void> = Promise.resolve();
  private lastWriteAt: number = 0;

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise !== undefined) {
      return this.initPromise;
    }
    this.initPromise = this.doInit(context).catch((err: Error): void => {
      this.initPromise = undefined;
      throw err;
    });
    return this.initPromise;
  }

  isReady(): boolean {
    return this.ready;
  }

  offlineDirPath(): string {
    return this.offlineDir;
  }

  offlinePath(record: DownloadRecord): string {
    return this.offlineDir + '/' + downloadBaseName(record);
  }

  stagingPath(record: DownloadRecord, stream: boolean): string {
    return this.stagingDir + '/' + downloadBaseName(record) + (stream ? '.part' : '');
  }

  incomingPath(record: DownloadRecord): string {
    return this.stagingDir + '/' + downloadBaseName(record) + '.incoming';
  }

  ownsPath(record: DownloadRecord, path: string): boolean {
    return downloadPathMatches(record, path, this.offlineDir, this.stagingDir);
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    this.storePath = context.filesDir + '/' + DOWNLOAD_FILE;
    // Keep offline copies inside mediaDir so LibraryRepository's existing
    // sandbox deletion path also covers a user deleting the library entry.
    this.offlineDir = context.filesDir + '/media/offline';
    this.stagingDir = context.filesDir;
    await this.ensureDir(this.offlineDir);
    await this.ensureDir(this.stagingDir);
    await this.loadFromDisk();
    await this.cleanTemp();
    this.ready = true;
    this.notify();
  }

  private async ensureDir(path: string): Promise<void> {
    try {
      const exists: boolean = await fs.access(path);
      if (!exists) {
        await fs.mkdir(path, true);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'ensureDir failed code=%{public}d', e.code);
    }
  }

  private async loadFromDisk(): Promise<void> {
    try {
      const exists: boolean = await fs.access(this.storePath);
      if (!exists) {
        return;
      }
      const text: string = await fs.readText(this.storePath);
      const parsed: DownloadData = JSON.parse(text) as DownloadData;
      if (parsed === null || parsed.version !== DOWNLOAD_VERSION || !Array.isArray(parsed.tasks)) {
        throw new DownloadFailure(DownloadErrorKey.SAVE);
      }
      const data: DownloadData = new DownloadData();
      const ids: Set<string> = new Set<string>();
      for (let i = 0; i < parsed.tasks.length; i++) {
        const item: DownloadRecord = parsed.tasks[i];
        if (item === null || item === undefined || typeof item !== 'object') {
          continue;
        }
        const record: DownloadRecord = normalizeRecord(item, this.offlineDir, this.stagingDir);
        if (!ids.has(record.id)) {
          ids.add(record.id);
          data.tasks.push(record);
        }
      }
      this.data = data;
      hilog.info(DOMAIN, TAG, 'downloads loaded count=%{public}d', this.data.tasks.length);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'downloads read failed code=%{public}d', e.code);
      throw new DownloadFailure(DownloadErrorKey.SAVE);
    }
  }

  private async cleanTemp(): Promise<void> {
    const path: string = this.storePath + '.tmp';
    try {
      if (await fs.access(path)) {
        await fs.unlink(path);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'downloads temp cleanup failed');
    }
  }

  private async writeData(tasks: DownloadRecord[]): Promise<void> {
    if (this.storePath.length === 0) {
      throw new DownloadFailure(DownloadErrorKey.SAVE);
    }
    const snapshot: DownloadData = new DownloadData();
    snapshot.tasks = tasks;
    const bytes: Uint8Array = new util.TextEncoder().encodeInto(JSON.stringify(snapshot));
    const tmpPath: string = this.storePath + '.tmp';
    try {
      const file: fs.File = await fs.open(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (await fs.write(file.fd, bytes.buffer) !== bytes.byteLength) {
          throw new DownloadFailure(DownloadErrorKey.SAVE);
        }
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      await fs.rename(tmpPath, this.storePath);
      this.lastWriteAt = Date.now();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'downloads save failed code=%{public}d', e.code);
      await this.cleanTemp();
      throw new DownloadFailure(DownloadErrorKey.SAVE);
    }
  }

  private queueWrite(write: () => Promise<void>): Promise<void> {
    const result: Promise<void> = this.writeTail.then(write);
    this.writeTail = result.catch((): void => {});
    return result;
  }

  scheduleSave(): void {
    this.saveNow().catch((): void => {});
  }

  /** Progress persistence is throttled by the service; forced for state edges. */
  saveNow(): Promise<void> {
    return this.queueWrite((): Promise<void> => this.writeData(this.data.tasks));
  }

  addListener(listener: DownloadListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: DownloadListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  notify(): void {
    const listeners: DownloadListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'download listener failed');
      }
    }
  }

  list(): DownloadRecord[] {
    const result: DownloadRecord[] = [];
    for (let i = 0; i < this.data.tasks.length; i++) {
      result.push(cloneRecord(this.data.tasks[i]));
    }
    result.sort((left: DownloadRecord, right: DownloadRecord): number => {
      return right.updatedAt - left.updatedAt;
    });
    return result;
  }

  /** Service-only live view; callers must not hand it to UI state. */
  refs(): DownloadRecord[] {
    return this.data.tasks;
  }

  find(id: string): DownloadRecord | undefined {
    for (let i = 0; i < this.data.tasks.length; i++) {
      if (this.data.tasks[i].id === id) {
        return this.data.tasks[i];
      }
    }
    return undefined;
  }

  count(): number {
    return this.data.tasks.length;
  }

  activeCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.data.tasks.length; i++) {
      const state: string = this.data.tasks[i].state;
      if (state === DownloadState.RUNNING || state === DownloadState.QUEUED ||
        state === DownloadState.PAUSED) {
        count++;
      }
    }
    return count;
  }

  completedCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.data.tasks.length; i++) {
      if (this.data.tasks[i].state === DownloadState.COMPLETED) {
        count++;
      }
    }
    return count;
  }

  addAndSave(record: DownloadRecord): Promise<void> {
    return this.queueWrite(async (): Promise<void> => {
      const tasks: DownloadRecord[] = this.data.tasks.concat([record]);
      await this.writeData(tasks);
      this.data.tasks = tasks;
      this.notify();
    });
  }

  updateAndSave(record: DownloadRecord, update: (next: DownloadRecord) => void): Promise<void> {
    return this.queueWrite(async (): Promise<void> => {
      const index: number = this.data.tasks.indexOf(record);
      if (index < 0) {
        throw new DownloadFailure(DownloadErrorKey.INTERRUPTED);
      }
      const next: DownloadRecord = cloneRecord(record);
      update(next);
      const tasks: DownloadRecord[] = this.data.tasks.slice();
      tasks[index] = next;
      await this.writeData(tasks);
      this.data.tasks = tasks;
      this.notify();
    });
  }

  removeAndSave(ids: string[]): Promise<void> {
    const removed: Set<string> = new Set<string>(ids);
    return this.queueWrite(async (): Promise<void> => {
      const tasks: DownloadRecord[] = this.data.tasks.filter((record: DownloadRecord): boolean => !removed.has(record.id));
      await this.writeData(tasks);
      this.data.tasks = tasks;
      this.notify();
    });
  }

  lastPersistedAt(): number {
    return this.lastWriteAt;
  }
}
