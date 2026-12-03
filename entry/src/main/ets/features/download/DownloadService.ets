import { common } from '@kit.AbilityKit';
import { BusinessError, request } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, hash, statfs } from '@kit.CoreFileKit';
import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DownloadRepository } from '../../data/DownloadRepository';
import { ImportedEntryCommit, LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import { fingerprintFor } from '../library/MediaFingerprint';
import { MetadataService } from '../library/MetadataService';
import { mediaTypeFromName, stripExtension } from '../library/Formatters';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import {
  DownloadRange, DownloadResponse, DownloadStream, isIdentityResponse,
  RANGE_CHUNK_BYTES, responseLength, responseRange, strongEtag
} from './DownloadStream';
import {
  DownloadErrorKey, DownloadFailure, DownloadRecord, DownloadRequest, DownloadState,
  normalizeChecksum, validateDownload
} from './DownloadTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'DownloadService';
const MAX_CONCURRENT: number = 2;
const MAX_TASKS: number = 100;
const FREE_SPACE_RESERVE: number = 50 * 1024 * 1024;
const UNKNOWN_SIZE_RESERVE: number = 100 * 1024 * 1024;
const PROGRESS_NOTIFY_MS: number = 250;
const FILE_NOT_FOUND: number = 13900002;
const ENQUEUE_LOCK: string = '';

class DownloadRun {
  networkEpoch: number = -1;
  stopped: boolean = false;
  stream: DownloadStream | undefined = undefined;
  systemTask: request.DownloadTask | undefined = undefined;
  finishSystem: (code: number) => void = (): void => {};
  netId: number = 0;
  lastProgressAt: number = 0;
}

export class DownloadService {
  private static instanceValue: DownloadService | undefined = undefined;

  static instance(): DownloadService {
    if (DownloadService.instanceValue === undefined) {
      DownloadService.instanceValue = new DownloadService();
    }
    return DownloadService.instanceValue;
  }

  private repo: DownloadRepository = DownloadRepository.instance();
  private library: LibraryRepository = LibraryRepository.instance();
  private context: common.UIAbilityContext | undefined = undefined;
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private consentStop: Promise<void> | undefined = undefined;
  private initPromise: Promise<void> | undefined = undefined;
  private initDone: boolean = false;
  private reconciliation: Promise<void> | undefined = undefined;
  private reconcileAgain: boolean = false;
  private network: connection.NetConnection | undefined = undefined;
  private networkReady: Promise<boolean> | undefined = undefined;
  private runs: Map<string, DownloadRun> = new Map<string, DownloadRun>();
  private headers: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();
  private locks: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  // The system download service rejects both staging targets on the API 26 emulator.
  private systemBroken: boolean = true;

  constructor() {
    this.consent.onRevoked((): void => this.revokeNetwork());
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise === undefined) {
      this.initPromise = this.doInit(context).catch((err: Error): void => {
        this.initPromise = undefined;
        throw err;
      });
    }
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    this.context = context;
    await this.repo.init(context);
    await this.library.init(context);
    const records: DownloadRecord[] = this.repo.refs().slice();
    const stale: DownloadRecord[] = [];
    let interrupted: boolean = false;
    for (let i = 0; i < records.length; i++) {
      const record: DownloadRecord = records[i];
      if (record.state === DownloadState.RUNNING || record.state === DownloadState.QUEUED) {
        record.state = DownloadState.PAUSED;
        record.interrupted = true;
        record.errorKey = DownloadErrorKey.INTERRUPTED;
        interrupted = true;
      }
      await this.deleteIncoming(record);
      await this.reconcileRecord(record, stale).catch((err: Error): void => this.reportReconcileError(record, err));
    }
    if (this.library.isReady()) {
      const expiredIds: string[] = stale.filter((record: DownloadRecord): boolean => !this.hasLinkedEntry(record))
        .map((record: DownloadRecord): string => record.id);
      if (expiredIds.length > 0) {
        await this.repo.removeAndSave(expiredIds).catch((): void => {});
      }
    }
    if (interrupted) {
      try {
        await this.repo.saveNow();
      } catch (err) {
        this.repo.refs().forEach((record: DownloadRecord): void => {
          if (record.state !== DownloadState.COMPLETED && record.interrupted) {
            record.errorKey = DownloadErrorKey.SAVE;
          }
        });
      }
    }
    this.library.addListener((): void => {
      this.repo.notify();
      this.refresh().catch((): void => {});
    });
    this.initDone = true;
    this.repo.notify();
  }

  isReady(): boolean {
    return this.initDone;
  }

  addListener(listener: () => void): void {
    this.repo.addListener(listener);
  }

  removeListener(listener: () => void): void {
    this.repo.removeListener(listener);
  }

  records(): DownloadRecord[] {
    if (!this.initDone) {
      return [];
    }
    const records: DownloadRecord[] = this.repo.list();
    const ids: string[] = [];
    records.forEach((record: DownloadRecord): void => {
      ids.push(this.mediaId(record));
      if (record.mediaId.length > 0 && record.mediaId !== this.mediaId(record)) {
        ids.push(record.mediaId);
      }
    });
    const entries: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    this.library.entriesByIds(ids).forEach((entry: MediaEntry): void => {
      entries.set(entry.id, entry);
    });
    return records.filter((record: DownloadRecord): boolean => {
      return this.visible(record, entries.get(this.mediaId(record)), entries.get(record.mediaId));
    });
  }

  activeCount(): number {
    return this.initDone ? this.repo.activeCount() : 0;
  }

  canAccess(id: string): boolean {
    const record: DownloadRecord | undefined = this.repo.find(id);
    if (!this.initDone || record === undefined) {
      return false;
    }
    const expected: MediaEntry | undefined = this.library.findEntry(this.mediaId(record));
    const linked: MediaEntry | undefined = record.mediaId.length > 0 && record.mediaId !== this.mediaId(record) ?
      this.library.findEntry(record.mediaId) : expected;
    return this.visible(record, expected, linked);
  }

  private visible(record: DownloadRecord, expected: MediaEntry | undefined, linked: MediaEntry | undefined): boolean {
    if (expected?.privateItem === true || linked?.privateItem === true) {
      return false;
    }
    // A deleted library item can no longer tell us whether its previous title was private.
    return expected !== undefined || linked !== undefined ||
      (record.completedAt <= 0 && record.state !== DownloadState.COMPLETED);
  }

  async playbackEntry(id: string): Promise<MediaEntry | undefined> {
    await this.reconcileId(id);
    const record: DownloadRecord | undefined = this.repo.find(id);
    if (record === undefined || record.state !== DownloadState.COMPLETED || record.removePending || !this.canAccess(id)) {
      return undefined;
    }
    return this.matchedEntry(record);
  }

  canPlay(id: string, path: string): boolean {
    const record: DownloadRecord | undefined = this.repo.find(id);
    return record !== undefined && record.state === DownloadState.COMPLETED && !record.removePending &&
      record.filePath === path &&
      this.canAccess(id) && this.matchedEntry(record) !== undefined;
  }

  refresh(): Promise<void> {
    if (!this.initDone) {
      return Promise.resolve();
    }
    if (this.reconciliation !== undefined) {
      this.reconcileAgain = true;
      return this.reconciliation;
    }
    this.reconciliation = this.reconcileChanges().finally((): void => {
      this.reconciliation = undefined;
    });
    return this.reconciliation;
  }

  private async reconcileChanges(): Promise<void> {
    do {
      this.reconcileAgain = false;
      await this.reconcileAll();
    } while (this.reconcileAgain);
  }

  private async reconcileAll(): Promise<void> {
    const records: DownloadRecord[] = this.repo.refs().filter((record: DownloadRecord): boolean =>
      record.state === DownloadState.COMPLETED || record.completedAt > 0 || record.finalizePending || record.removePending);
    await Promise.all(records.map(async (record: DownloadRecord): Promise<void> => {
      try {
        await this.reconcileId(record.id);
      } catch (err) {
        this.reportReconcileError(record, err as Error);
      }
    }));
  }

  private async reconcileId(id: string): Promise<void> {
    const release: () => void = await this.acquireLock(id);
    try {
      const record: DownloadRecord | undefined = this.repo.find(id);
      if (record !== undefined && record.state !== DownloadState.RUNNING) {
        await this.reconcileRecord(record);
      }
    } finally {
      release();
    }
  }

  private mediaId(record: DownloadRecord): string {
    return 'dl-' + record.id;
  }

  private matchedEntry(record: DownloadRecord): MediaEntry | undefined {
    const entry: MediaEntry | undefined = this.library.findEntry(this.mediaId(record));
    if (entry === undefined || entry.missing || entry.sandboxPath !== this.repo.offlinePath(record) ||
      (record.mediaId.length > 0 && record.mediaId !== entry.id)) {
      return undefined;
    }
    return entry;
  }

  private async reconcileRecord(record: DownloadRecord, stale?: DownloadRecord[]): Promise<void> {
    if (record.removePending) {
      await this.finishRemoval(record);
      return;
    }
    const entry: MediaEntry | undefined = this.matchedEntry(record);
    if (entry !== undefined && (record.finalizePending || record.state === DownloadState.COMPLETED ||
      record.transport.length > 0)) {
      const size: number = await this.fileSize(entry.sandboxPath);
      const current: MediaEntry | undefined = this.matchedEntry(record);
      if (current !== undefined && size > 0 && size === current.size &&
        (record.total <= 0 || record.total === size)) {
        if (record.state !== DownloadState.COMPLETED || record.filePath !== entry.sandboxPath ||
          record.mediaId !== entry.id || record.finalizePending) {
          await this.saveCompletion(record, current, size);
        }
        return;
      }
    }
    if (record.finalizePending) {
      const target: string = this.repo.offlinePath(record);
      const targetSize: number = await this.fileSize(target);
      const stagedSize: number = record.filePath !== target && this.repo.ownsPath(record, record.filePath) ?
        await this.fileSize(record.filePath) : 0;
      if (record.total <= 0 || (targetSize !== record.total && stagedSize !== record.total)) {
        record.finalizePending = false;
        record.state = DownloadState.FAILED;
        record.errorKey = DownloadErrorKey.FILE;
        record.bytes = 0;
        record.total = 0;
        record.updatedAt = Date.now();
        await this.saveState(record);
      }
    } else if ((record.state === DownloadState.COMPLETED || record.completedAt > 0) &&
      await this.isStaleCompletion(record)) {
      if (stale === undefined) {
        await this.repo.removeAndSave([record.id]);
      } else {
        stale.push(record);
      }
    } else if (record.state === DownloadState.COMPLETED) {
      record.completedAt = record.completedAt > 0 ? record.completedAt : Date.now();
      record.state = DownloadState.FAILED;
      record.errorKey = DownloadErrorKey.FILE;
      record.updatedAt = Date.now();
      this.repo.notify();
      await this.repo.saveNow();
    }
  }

  private hasLinkedEntry(record: DownloadRecord): boolean {
    const expected: string = this.mediaId(record);
    return this.library.findEntry(expected) !== undefined ||
      (record.mediaId.length > 0 && record.mediaId !== expected && this.library.findEntry(record.mediaId) !== undefined);
  }

  private async isStaleCompletion(record: DownloadRecord): Promise<boolean> {
    if (!this.library.isReady() || this.hasLinkedEntry(record) || !this.repo.ownsPath(record, record.filePath)) {
      return false;
    }
    const offlinePath: string = this.repo.offlinePath(record);
    const paths: string[] = [offlinePath, offlinePath + '.part', this.repo.stagingPath(record, false),
      this.repo.stagingPath(record, true), this.repo.incomingPath(record)];
    for (let i = 0; i < paths.length; i++) {
      try {
        await fs.lstat(paths[i]);
        return false;
      } catch (err) {
        if ((err as BusinessError).code !== FILE_NOT_FOUND) {
          return false;
        }
      }
    }
    return this.library.isReady() && !this.hasLinkedEntry(record);
  }

  private reportReconcileError(record: DownloadRecord, err: Error): void {
    if (this.repo.find(record.id) !== record) {
      return;
    }
    const key: string = err instanceof DownloadFailure ? err.key : DownloadErrorKey.FILE;
    hilog.warn(DOMAIN, TAG, 'reconcile failed id=%{public}s reason=%{public}s', record.id, key);
    if ((record.finalizePending || record.removePending) && record.state !== DownloadState.RUNNING) {
      record.state = DownloadState.FAILED;
      record.errorKey = key;
      this.repo.notify();
    }
  }

  async offlineFreeSpace(): Promise<number> {
    try {
      return await statfs.getFreeSize(this.repo.offlineDirPath());
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'could not check download storage');
      return 0;
    }
  }

  async enqueue(input: DownloadRequest): Promise<DownloadRecord> {
    const epoch: number = this.consent.networkEpoch();
    this.checkNetworkConsent(epoch);
    if (!this.initDone) {
      throw new DownloadFailure(DownloadErrorKey.INTERRUPTED);
    }
    const validated = validateDownload(input);
    const checksum: string = normalizeChecksum(input.expectedSha256);
    const free: number = await this.offlineFreeSpace();
    const needed: number = input.size > 0 ? input.size + FREE_SPACE_RESERVE : UNKNOWN_SIZE_RESERVE;
    if (free > 0 && free < needed) {
      throw new DownloadFailure(DownloadErrorKey.SPACE);
    }
    const release: () => void = await this.acquireLock(ENQUEUE_LOCK);
    try {
      await this.checkDuplicate(validated.url);
      this.checkNetworkConsent(epoch);
      const retained: DownloadRecord[] = this.repo.refs().filter((task: DownloadRecord): boolean =>
        task.completedAt <= 0 || task.state === DownloadState.COMPLETED || this.hasLinkedEntry(task));
      if (retained.length >= MAX_TASKS) {
        throw new DownloadFailure(DownloadErrorKey.TASK_LIMIT);
      }
      const now: number = Date.now();
      const record: DownloadRecord = new DownloadRecord();
      do {
        record.id = 'dl' + now.toString(36) + Math.floor(Math.random() * 1000000).toString(36);
      } while (this.repo.find(record.id) !== undefined || this.library.findEntry(this.mediaId(record)) !== undefined);
      record.title = validated.title;
      record.fileName = validated.fileName;
      record.url = validated.url;
      record.extension = validated.extension;
      record.filePath = this.repo.stagingPath(record, this.systemBroken);
      if (!this.repo.ownsPath(record, record.filePath)) {
        throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE);
      }
      record.createdAt = now;
      record.updatedAt = now;
      record.expectedSha256 = checksum;
      record.mime = validated.mime;
      record.mediaType = validated.mediaType;
      record.source = input.source;
      await this.repo.addAndSave(record);
      if (!this.consent.isCurrent(epoch)) {
        await this.pauseRun(record.id, DownloadErrorKey.NETWORK_DISABLED);
        throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED);
      }
      if (input.header !== undefined && Object.keys(input.header).length > 0) {
        this.headers.set(record.id, input.header);
      }
      this.pump();
      return record;
    } finally {
      release();
    }
  }

  private async checkDuplicate(url: string, except: string = ''): Promise<void> {
    const records: DownloadRecord[] = this.repo.refs().filter((record: DownloadRecord): boolean =>
      record.id !== except && record.url === url);
    for (let i = 0; i < records.length; i++) {
      const id: string = records[i].id;
      await this.reconcileId(id);
      const record: DownloadRecord | undefined = this.repo.find(id);
      if (record !== undefined && (record.state !== DownloadState.FAILED || record.finalizePending ||
        record.removePending)) {
        throw new DownloadFailure(DownloadErrorKey.DUPLICATE);
      }
    }
  }

  private async acquireLock(id: string): Promise<() => void> {
    const previous: Promise<void> = this.locks.get(id) ?? Promise.resolve();
    let release: () => void = (): void => {};
    const current: Promise<void> = new Promise<void>((resolve: () => void): void => {
      release = resolve;
    });
    const tail: Promise<void> = previous.then((): Promise<void> => current);
    this.locks.set(id, tail);
    await previous;
    return (): void => {
      release();
      if (this.locks.get(id) === tail) {
        this.locks.delete(id);
      }
    };
  }

  private pump(): void {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0 || this.consentStop !== undefined || !this.initDone || this.runs.size >= MAX_CONCURRENT) {
      return;
    }
    const queued: DownloadRecord[] = this.repo.refs().filter((record: DownloadRecord): boolean =>
      record.state === DownloadState.QUEUED && !this.runs.has(record.id));
    queued.sort((left: DownloadRecord, right: DownloadRecord): number => left.createdAt - right.createdAt);
    for (let i = 0; i < queued.length && this.runs.size < MAX_CONCURRENT; i++) {
      const record: DownloadRecord = queued[i];
      const run: DownloadRun = new DownloadRun();
      run.networkEpoch = epoch;
      this.runs.set(record.id, run);
      this.start(record, run).catch((err: Error): Promise<void> => {
        return this.failRun(record, run, err);
      }).finally((): void => {
        this.runs.delete(record.id);
        this.pump();
      }).catch((): void => {});
    }
  }

  private running(record: DownloadRecord, run: DownloadRun): boolean {
    return this.repo.find(record.id) === record && record.state === DownloadState.RUNNING &&
      this.runs.get(record.id) === run && !run.stopped && this.consent.isCurrent(run.networkEpoch);
  }

  private async start(record: DownloadRecord, run: DownloadRun): Promise<void> {
    const release: () => void = await this.acquireLock(record.id);
    try {
      if (record.state !== DownloadState.QUEUED || this.repo.find(record.id) !== record || run.stopped ||
        !this.consent.isCurrent(run.networkEpoch)) {
        return;
      }
      record.state = DownloadState.RUNNING;
      record.errorKey = '';
      record.errorCode = 0;
      record.interrupted = false;
      record.updatedAt = Date.now();
      this.repo.notify();
      await this.repo.saveNow();
    } finally {
      release();
    }
    if (record.finalizePending || (!this.systemBroken && await this.receiveSystem(record, run))) {
      await this.finalize(record, run);
    } else {
      await this.receiveStream(record, run);
    }
  }

  private async receiveSystem(record: DownloadRecord, run: DownloadRun): Promise<boolean> {
    const release: () => void = await this.acquireLock(record.id);
    let complete: Promise<number>;
    try {
      if (!this.running(record, run) || this.context === undefined) {
        return true;
      }
      record.transport = 'system';
      record.filePath = this.repo.stagingPath(record, false);
      await this.deleteFile(record, record.filePath);
      if (!this.running(record, run)) {
        return true;
      }
      const config: request.DownloadConfig = {
        url: record.url,
        enableMetered: false,
        enableRoaming: false,
        networkType: request.NETWORK_WIFI,
        header: this.headers.get(record.id),
        filePath: record.filePath,
        background: true,
        title: record.title,
        description: 'HyPlayer offline download'
      };
      try {
        run.systemTask = await request.downloadFile(this.context, config);
      } catch (err) {
        const code: number = (err as BusinessError).code;
        if (code === 13400001 || code === 13400002 || code === 13400003 || code === 401) {
          this.systemBroken = true;
          return false;
        }
        throw new DownloadFailure(this.errorKeyFor(code));
      }
      if (!this.running(record, run)) {
        await this.stopRun(run);
        return true;
      }
      const task: request.DownloadTask = run.systemTask;
      complete = new Promise<number>((resolve: (code: number) => void): void => {
        run.finishSystem = resolve;
      });
      task.on('progress', (received: number, total: number): void => this.progress(record, run, received, total));
      task.on('complete', (): void => run.finishSystem(0));
      task.on('fail', (code: number): void => run.finishSystem(code));
      task.getTaskInfo().then((info: request.DownloadInfo): void => {
        this.progress(record, run, info.downloadedBytes, info.downloadTotalBytes);
        if (info.status === request.SESSION_SUCCESSFUL) {
          run.finishSystem(0);
        } else if (info.status === request.SESSION_FAILED) {
          run.finishSystem(info.failedReason);
        }
      }).catch((): void => {});
    } finally {
      release();
    }
    const code: number = await complete;
    if (code !== 0 && this.running(record, run)) {
      throw new DownloadFailure(this.errorKeyFor(code));
    }
    return true;
  }

  private async receiveStream(record: DownloadRecord, run: DownloadRun): Promise<void> {
    const partial: string = this.repo.stagingPath(record, true);
    const incoming: string = this.repo.incomingPath(record);
    const auth: Record<string, string> | undefined = this.headers.get(record.id);
    let canRequestRange: boolean = auth === undefined;
    let partBytes: number = 0;
    let partTotal: number = 0;
    let etag: string = '';
    const release: () => void = await this.acquireLock(record.id);
    try {
      if (!this.running(record, run)) {
        return;
      }
      if (canRequestRange && record.transport === 'stream' && record.filePath === partial &&
        strongEtag(record.resumeEtag) && Number.isSafeInteger(record.total) && record.total > 0) {
        const actual: number = await this.fileSize(partial);
        if (actual > 0 && actual <= record.total) {
          partBytes = actual;
          partTotal = record.total;
          etag = record.resumeEtag;
        }
      }
      if (etag.length === 0 && record.resumeEtag.length > 0) {
        record.resumeEtag = '';
        await this.repo.saveNow();
      }
      record.filePath = partial;
      record.transport = 'stream';
      record.bytes = partBytes;
      record.total = partTotal;
      record.resumeEtag = etag;
      await this.deleteIncoming(record);
    } finally {
      release();
    }
    while (this.running(record, run) && (partTotal === 0 || partBytes < partTotal)) {
      const netId: number = await this.eligibleWifi();
      if (!this.running(record, run)) {
        return;
      }
      if (netId === 0 || (run.netId > 0 && run.netId !== netId)) {
        await this.pauseOnNetwork(record.id, run);
        return;
      }
      run.netId = netId;
      const header: Record<string, string> = this.streamHeaders(auth);
      const end: number = canRequestRange ? Math.min(Number.MAX_SAFE_INTEGER, partBytes + RANGE_CHUNK_BYTES - 1) : -1;
      if (canRequestRange) {
        header['Range'] = 'bytes=' + partBytes + '-' + end;
        if (etag.length > 0) {
          header['If-Range'] = etag;
        }
      }
      const stream: DownloadStream = new DownloadStream();
      run.stream = stream;
      const response: DownloadResponse = await stream.receive(record.url, incoming, header,
        (bytes: number, total: number, ranged: boolean): void => {
          this.progress(record, run, (ranged ? partBytes : 0) + bytes, total);
        });
      const finish: () => void = await this.acquireLock(record.id);
      try {
        if (!this.running(record, run)) {
          return;
        }
        run.stream = undefined;
        const reason: string = this.responseError(response);
        if (reason.length > 0) {
          throw new DownloadFailure(reason);
        }
        if (response.bytes <= 0 || await this.fileSize(incoming) !== response.bytes) {
          throw new DownloadFailure(DownloadErrorKey.SIZE);
        }
        if (response.status === 206) {
          const range: DownloadRange | undefined = responseRange(response, partBytes, end, etag, partTotal);
          if (range === undefined) {
            if (partBytes === 0 && canRequestRange) {
              canRequestRange = false;
              await this.deleteIncoming(record);
              continue;
            }
            throw new DownloadFailure(DownloadErrorKey.SIZE);
          }
          if (partBytes === 0) {
            await this.replacePartial(record, partial, incoming);
          } else {
            await this.appendRange(partial, incoming, partBytes, response.bytes);
            await this.deleteIncoming(record);
          }
          partBytes += response.bytes;
          partTotal = range.total;
          etag = range.etag;
        } else {
          const length: number = responseLength(response.headers);
          if (response.headers['content-range'] !== undefined ||
            (response.headers['content-length'] !== undefined && length !== response.bytes)) {
            throw new DownloadFailure(DownloadErrorKey.SIZE);
          }
          await this.replacePartial(record, partial, incoming);
          partBytes = response.bytes;
          partTotal = response.bytes;
          etag = '';
        }
        record.resumeEtag = etag;
        record.bytes = partBytes;
        record.total = partTotal;
        record.updatedAt = Date.now();
        await this.repo.saveNow();
        this.repo.notify();
      } finally {
        finish();
      }
    }
    run.netId = 0;
    await this.finalize(record, run);
  }

  private streamHeaders(auth: Record<string, string> | undefined): Record<string, string> {
    const headers: Record<string, string> = { 'Accept-Encoding': 'identity' };
    if (auth !== undefined) {
      Object.keys(auth).forEach((key: string): void => {
        const field: string = key.toLowerCase();
        if (field !== 'accept-encoding' && field !== 'range' && field !== 'if-range') {
          headers[key] = auth[key];
        }
      });
    }
    return headers;
  }

  private responseError(response: DownloadResponse): string {
    if (response.status !== 200 && response.status !== 206) {
      return this.errorKeyFor(response.status);
    }
    const type: string = (response.headers['content-type'] ?? '').toLowerCase();
    if (type.includes('mpegurl')) {
      return DownloadErrorKey.HLS;
    }
    if (type.includes('dash+xml')) {
      return DownloadErrorKey.DASH;
    }
    return isIdentityResponse(response.headers) ? '' : DownloadErrorKey.SIZE;
  }

  private async replacePartial(record: DownloadRecord, partial: string, incoming: string): Promise<void> {
    if (record.resumeEtag.length > 0) {
      // Invalidate the old validator before replacing its corresponding bytes.
      record.resumeEtag = '';
      record.bytes = 0;
      record.total = 0;
      await this.repo.saveNow();
    }
    await fs.rename(incoming, partial);
  }

  private async appendRange(partial: string, incoming: string, base: number, bytes: number): Promise<void> {
    if (await this.fileSize(partial) !== base) {
      throw new DownloadFailure(DownloadErrorKey.SIZE);
    }
    const source: fs.File = await fs.open(incoming, fs.OpenMode.READ_ONLY);
    try {
      const destination: fs.File = await fs.open(partial, fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
      try {
        const buffer: ArrayBuffer = new ArrayBuffer(256 * 1024);
        let offset: number = 0;
        while (offset < bytes) {
          const size: number = Math.min(buffer.byteLength, bytes - offset);
          const count: number = await fs.read(source.fd, buffer, { offset: offset, length: size });
          if (count <= 0 || await fs.write(destination.fd, buffer, { length: count }) !== count) {
            throw new DownloadFailure(DownloadErrorKey.FILE);
          }
          offset += count;
        }
        await fs.fsync(destination.fd);
      } finally {
        await fs.close(destination);
      }
    } finally {
      await fs.close(source);
    }
  }

  private progress(record: DownloadRecord, run: DownloadRun, bytes: number, total: number): void {
    if (!this.running(record, run)) {
      return;
    }
    record.bytes = Math.max(0, bytes);
    if (record.transport === 'system') {
      record.total = Math.max(0, total);
    } else if (record.resumeEtag.length === 0 && total > 0) {
      record.total = total;
    }
    const now: number = Date.now();
    if (now - run.lastProgressAt >= PROGRESS_NOTIFY_MS) {
      run.lastProgressAt = now;
      this.repo.notify();
    }
  }

  private async finalize(record: DownloadRecord, run: DownloadRun): Promise<void> {
    const release: () => void = await this.acquireLock(record.id);
    try {
      if (!this.running(record, run)) {
        return;
      }
      const target: string = this.repo.offlinePath(record);
      let filePath: string = record.filePath;
      if (record.finalizePending && this.repo.ownsPath(record, filePath) &&
        await this.fileSize(filePath) !== record.total) {
        filePath = target;
      }
      if (!this.repo.ownsPath(record, filePath) || !this.canAccess(record.id)) {
        throw new DownloadFailure(DownloadErrorKey.FILE);
      }
      const size: number = await this.fileSize(filePath);
      if (size <= 0 || (record.total > 0 && size !== record.total)) {
        throw new DownloadFailure(DownloadErrorKey.SIZE);
      }
      let digest: string;
      try {
        digest = (await hash.hash(filePath, 'sha256')).toLowerCase();
      } catch (err) {
        throw new DownloadFailure(DownloadErrorKey.FILE);
      }
      const required: string = record.finalizePending ? record.sha256 : record.expectedSha256;
      if (required.length > 0 && digest !== required) {
        if (!record.finalizePending && record.retryCount === 0) {
          await this.deleteFile(record, filePath);
          await this.repo.updateAndSave(record, (next: DownloadRecord): void => {
            this.queueRecord(next, true);
            next.retryCount = 1;
          });
          return;
        }
        throw new DownloadFailure(DownloadErrorKey.CHECKSUM);
      }
      if (!record.finalizePending) {
        record.bytes = size;
        record.total = size;
        record.sha256 = digest;
        record.resumeEtag = '';
        record.finalizePending = true;
        try {
          await this.repo.saveNow();
        } catch (err) {
          record.finalizePending = false;
          throw err as Error;
        }
      }
      if (!this.canAccess(record.id)) {
        throw new DownloadFailure(DownloadErrorKey.INTERRUPTED);
      }
      if (filePath !== target) {
        await fs.rename(filePath, target);
      }
      record.filePath = target;
      const entry: MediaEntry = await this.makeEntry(record, size);
      const commit: ImportedEntryCommit = await this.library.commitOfflineEntry(entry);
      if (commit.entry === undefined || commit.entry.id !== entry.id || commit.entry.sandboxPath !== target) {
        throw new DownloadFailure(DownloadErrorKey.LIBRARY);
      }
      await this.saveCompletion(record, commit.entry, size);
      this.headers.delete(record.id);
      MetadataService.instance().enqueue(commit.entry);
    } finally {
      release();
    }
  }

  private async makeEntry(record: DownloadRecord, size: number): Promise<MediaEntry> {
    const entry: MediaEntry = new MediaEntry();
    entry.id = this.mediaId(record);
    entry.fileName = record.fileName;
    const baseName: string = stripExtension(record.fileName);
    entry.title = baseName.length > 0 ? baseName : record.title;
    entry.sandboxPath = this.repo.offlinePath(record);
    entry.sourceUri = fileUri.getUriFromPath(entry.sandboxPath);
    entry.mediaType = record.mediaType.length > 0 ? record.mediaType : mediaTypeFromName(record.fileName);
    entry.size = size;
    entry.mtime = Date.now();
    entry.dateAdded = entry.mtime;
    entry.fingerprint = await fingerprintFor(record.fileName, size, entry.mtime, entry.sourceUri);
    return entry;
  }

  private saveCompletion(record: DownloadRecord, entry: MediaEntry, size: number): Promise<void> {
    return this.repo.updateAndSave(record, (next: DownloadRecord): void => {
      next.filePath = entry.sandboxPath;
      next.mediaId = entry.id;
      next.bytes = size;
      next.total = size;
      next.state = DownloadState.COMPLETED;
      next.completedAt = next.completedAt > 0 ? next.completedAt : Date.now();
      next.updatedAt = next.completedAt;
      next.errorKey = '';
      next.errorCode = 0;
      next.interrupted = false;
      next.finalizePending = false;
      next.resumeEtag = '';
    });
  }

  private async failRun(record: DownloadRecord, run: DownloadRun, err: Error): Promise<void> {
    const release: () => void = await this.acquireLock(record.id);
    try {
      if (!this.running(record, run)) {
        return;
      }
      const code: number = (err as BusinessError).code ?? 0;
      const key: string = err instanceof DownloadFailure ? err.key : this.errorKeyFor(code);
      hilog.warn(DOMAIN, TAG, 'download failed id=%{public}s reason=%{public}s code=%{public}d',
        record.id, key, code);
      await this.deleteIncoming(record);
      record.state = key === DownloadErrorKey.NETWORK || key === DownloadErrorKey.WIFI ?
        DownloadState.PAUSED : DownloadState.FAILED;
      record.errorKey = key;
      record.errorCode = code;
      if (record.transport === 'stream' && !record.finalizePending) {
        record.bytes = await this.checkpointBytes(record).catch((): number => 0);
      }
      record.updatedAt = Date.now();
      await this.saveState(record);
    } finally {
      release();
    }
  }

  private errorKeyFor(code: number): string {
    if (code === 403 || code === 401) {
      return DownloadErrorKey.HTTP_403;
    }
    if (code === 404) {
      return DownloadErrorKey.HTTP_404;
    }
    if (code >= 500 && code <= 599) {
      return DownloadErrorKey.SERVER;
    }
    if (code === 416) {
      return DownloadErrorKey.SIZE;
    }
    if (code === 13400001 || (code >= 13900001 && code < 14000000)) {
      return DownloadErrorKey.FILE;
    }
    if (code === 13400002) {
      return DownloadErrorKey.PATH;
    }
    if (code === 13400003) {
      return DownloadErrorKey.SERVICE;
    }
    if (code === 0 || code === 201 || code === 2300006 || code === 2300007 ||
      code === 2300018 || code === 2300028 || code === 2300055 || code === 2300056) {
      return DownloadErrorKey.NETWORK;
    }
    return DownloadErrorKey.UNKNOWN;
  }

  async pause(id: string): Promise<boolean> {
    return this.pauseRun(id);
  }

  private pauseOnNetwork(id: string, run: DownloadRun): Promise<boolean> {
    return this.pauseRun(id, DownloadErrorKey.WIFI, run);
  }

  private async pauseRun(id: string, reason: string = '', expectedRun?: DownloadRun): Promise<boolean> {
    const release: () => void = await this.acquireLock(id);
    try {
      const record: DownloadRecord | undefined = this.repo.find(id);
      const run: DownloadRun | undefined = this.runs.get(id);
      const revoked: boolean = reason === DownloadErrorKey.NETWORK_DISABLED;
      if (record === undefined || (record.state !== DownloadState.RUNNING &&
        !(revoked && record.state === DownloadState.QUEUED)) ||
        (!revoked && expectedRun === undefined && !this.canAccess(id)) ||
        (expectedRun !== undefined && run !== expectedRun)) {
        return false;
      }
      await this.stopRun(run);
      await this.deleteIncoming(record);
      record.state = DownloadState.PAUSED;
      record.errorKey = reason;
      record.updatedAt = Date.now();
      try {
        if (record.transport === 'stream' && !record.finalizePending) {
          record.bytes = await this.checkpointBytes(record);
        }
      } catch (err) {
        record.errorKey = DownloadErrorKey.FILE;
        record.bytes = 0;
        await this.saveState(record);
        throw err as Error;
      }
      await this.saveState(record);
      return true;
    } finally {
      release();
    }
  }

  async resume(id: string): Promise<boolean> {
    return this.requeue(id, DownloadState.PAUSED);
  }

  async retry(id: string): Promise<boolean> {
    return this.requeue(id, DownloadState.FAILED);
  }

  private async requeue(id: string, fromState: string): Promise<boolean> {
    const epoch: number = this.consent.networkEpoch();
    this.checkNetworkConsent(epoch);
    const serial: () => void = await this.acquireLock(ENQUEUE_LOCK);
    try {
      const initial: DownloadRecord | undefined = this.repo.find(id);
      if (initial === undefined || !this.canAccess(id)) {
        return false;
      }
      await this.checkDuplicate(initial.url, id);
      const release: () => void = await this.acquireLock(id);
      try {
        const record: DownloadRecord | undefined = this.repo.find(id);
        if (record === undefined || record.state !== fromState || record.removePending || !this.canAccess(id)) {
          return false;
        }
        const canResume: boolean = record.finalizePending || await this.eligibleWifi() !== 0;
        this.checkNetworkConsent(epoch);
        if (!canResume) {
          throw new DownloadFailure(DownloadErrorKey.WIFI);
        }
        if (!this.canAccess(id)) {
          return false;
        }
        if (record.completedAt > 0) {
          await this.detachEntry(record);
        }
        await this.repo.updateAndSave(record, (next: DownloadRecord): void => {
          this.queueRecord(next, (next.errorKey === DownloadErrorKey.SIZE ||
            next.errorKey === DownloadErrorKey.CHECKSUM || next.completedAt > 0) && !next.finalizePending);
        });
        if (!this.consent.isCurrent(epoch)) {
          const queued: DownloadRecord | undefined = this.repo.find(id);
          if (queued !== undefined && queued.state === DownloadState.QUEUED) {
            queued.state = DownloadState.PAUSED;
            queued.errorKey = DownloadErrorKey.NETWORK_DISABLED;
            await this.saveState(queued);
          }
          throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED);
        }
        this.pump();
        return true;
      } finally {
        release();
      }
    } finally {
      serial();
    }
  }

  private queueRecord(record: DownloadRecord, clearCheckpoint: boolean): void {
    record.state = DownloadState.QUEUED;
    record.completedAt = 0;
    record.errorKey = '';
    record.errorCode = 0;
    record.interrupted = false;
    record.retryCount = 0;
    record.updatedAt = Date.now();
    if (clearCheckpoint) {
      record.resumeEtag = '';
      record.bytes = 0;
      record.total = 0;
    }
  }

  async cancel(id: string): Promise<void> {
    await this.remove(id);
  }

  async remove(id: string): Promise<void> {
    const release: () => void = await this.acquireLock(id);
    try {
      const record: DownloadRecord | undefined = this.repo.find(id);
      if (record === undefined || !this.canAccess(id)) {
        return;
      }
      await this.stopRun(this.runs.get(id));
      if (record.state === DownloadState.RUNNING || record.state === DownloadState.QUEUED) {
        record.state = DownloadState.PAUSED;
        record.updatedAt = Date.now();
      }
      if (!record.removePending) {
        record.removePending = true;
        try {
          await this.saveState(record);
        } catch (err) {
          record.removePending = false;
          this.repo.notify();
          throw err as Error;
        }
      }
      try {
        await this.finishRemoval(record);
      } catch (err) {
        this.reportReconcileError(record, err as Error);
        throw err as Error;
      }
    } finally {
      release();
      this.pump();
    }
  }

  private async finishRemoval(record: DownloadRecord): Promise<void> {
    try {
      await this.detachEntry(record);
    } catch (err) {
      // The library still references the media after a rejected detach.
      record.removePending = false;
      await this.saveState(record);
      throw err as Error;
    }
    await this.deleteFile(record, this.repo.incomingPath(record));
    await this.deleteFile(record, this.repo.stagingPath(record, true));
    await this.deleteFile(record, this.repo.stagingPath(record, false));
    await this.deleteFile(record, this.repo.offlinePath(record));
    this.headers.delete(record.id);
    await this.repo.removeAndSave([record.id]);
  }

  private async detachEntry(record: DownloadRecord): Promise<void> {
    const error: string = await this.library.removeOfflineEntry(this.mediaId(record), this.repo.offlinePath(record));
    if (error.length > 0) {
      throw new DownloadFailure(error === 'private' ? DownloadErrorKey.INTERRUPTED : DownloadErrorKey.LIBRARY);
    }
  }

  private async stopRun(run: DownloadRun | undefined): Promise<void> {
    if (run === undefined) {
      return;
    }
    const task: request.DownloadTask | undefined = run.systemTask;
    if (task !== undefined) {
      if (!await task.delete()) {
        throw new DownloadFailure(DownloadErrorKey.SERVICE);
      }
      run.systemTask = undefined;
      run.finishSystem(0);
    }
    run.stopped = true;
    run.stream?.stop();
  }

  private async saveState(record: DownloadRecord): Promise<void> {
    try {
      await this.repo.saveNow();
    } catch (err) {
      record.errorKey = DownloadErrorKey.SAVE;
      throw err as Error;
    } finally {
      this.repo.notify();
    }
  }

  private async checkpointBytes(record: DownloadRecord): Promise<number> {
    if (!strongEtag(record.resumeEtag) || record.filePath !== this.repo.stagingPath(record, true)) {
      return 0;
    }
    const size: number = await this.fileSize(record.filePath);
    return size <= record.total ? size : 0;
  }

  private async fileSize(path: string): Promise<number> {
    try {
      const stat: fs.Stat = await fs.stat(path);
      return stat.isFile() ? stat.size : 0;
    } catch (err) {
      if ((err as BusinessError).code === FILE_NOT_FOUND) {
        return 0;
      }
      throw new DownloadFailure(DownloadErrorKey.FILE);
    }
  }

  private async deleteFile(record: DownloadRecord, path: string): Promise<void> {
    if (!this.repo.ownsPath(record, path)) {
      throw new DownloadFailure(DownloadErrorKey.PATH);
    }
    try {
      if (await fs.access(path)) {
        await fs.unlink(path);
      }
    } catch (err) {
      if ((err as BusinessError).code !== FILE_NOT_FOUND) {
        throw new DownloadFailure(DownloadErrorKey.FILE);
      }
    }
  }

  private async deleteIncoming(record: DownloadRecord): Promise<void> {
    try {
      await this.deleteFile(record, this.repo.incomingPath(record));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'incoming cleanup failed id=%{public}s', record.id);
    }
  }

  private async eligibleWifi(): Promise<number> {
    if (!this.consent.allowsNetwork()) {
      return 0;
    }
    if (this.networkReady === undefined) {
      this.networkReady = this.watchNetwork();
    }
    const monitor: Promise<boolean> = this.networkReady;
    if (!await monitor) {
      if (this.networkReady === monitor) {
        this.networkReady = undefined;
      }
      return 0;
    }
    return this.wifiNetId();
  }

  private async wifiNetId(): Promise<number> {
    try {
      const handle: connection.NetHandle = await connection.getDefaultNet();
      if (handle.netId <= 0) {
        return 0;
      }
      const caps: connection.NetCapabilities = await connection.getNetCapabilities(handle);
      const bearers: connection.NetBearType[] = caps.bearerTypes;
      const features: connection.NetCap[] = caps.networkCap ?? [];
      if (bearers.includes(connection.NetBearType.BEARER_WIFI) &&
        !bearers.includes(connection.NetBearType.BEARER_CELLULAR) &&
        !bearers.includes(connection.NetBearType.BEARER_VPN) &&
        features.includes(connection.NetCap.NET_CAPABILITY_NOT_METERED) &&
        (await connection.getDefaultNet()).netId === handle.netId) {
        return handle.netId;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'could not check download network');
    }
    return 0;
  }

  private async watchNetwork(): Promise<boolean> {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) {
      return false;
    }
    try {
      const net: connection.NetConnection = connection.createNetConnection();
      net.on('netLost', (handle: connection.NetHandle): void => this.pauseStreamsOnNetwork(handle.netId));
      net.on('netUnavailable', (): void => this.pauseStreamsOnNetwork(0));
      net.on('netBlockStatusChange', (status: connection.NetBlockStatusInfo): void => {
        if (status.blocked) {
          this.pauseStreamsOnNetwork(status.netHandle.netId);
        }
      });
      net.on('netAvailable', (): void => this.verifyNetwork());
      net.on('netCapabilitiesChange', (): void => this.verifyNetwork());
      const ready: boolean = await new Promise<boolean>((resolve: (value: boolean) => void): void => {
        net.register((err: BusinessError): void => resolve(err === undefined || err === null || err.code === 0));
      });
      if (ready && this.consent.isCurrent(epoch)) {
        this.network = net;
        return true;
      }
      if (ready) {
        net.unregister((): void => {});
      }
      return false;
    } catch (err) {
      return false;
    }
  }

  private verifyNetwork(): void {
    if (!this.consent.allowsNetwork()) {
      return;
    }
    const active: Map<string, DownloadRun> = new Map<string, DownloadRun>(this.runs);
    this.wifiNetId().then((netId: number): void => {
      active.forEach((run: DownloadRun, id: string): void => {
        if (run.netId > 0 && run.netId !== netId && this.runs.get(id) === run) {
          this.pauseStreamForWifi(id, run);
        }
      });
    }).catch((): void => {});
  }

  private pauseStreamsOnNetwork(netId: number): void {
    this.runs.forEach((run: DownloadRun, id: string): void => {
      if (run.netId > 0 && (netId === 0 || run.netId === netId)) {
        this.pauseStreamForWifi(id, run);
      }
    });
  }

  private pauseStreamForWifi(id: string, run: DownloadRun): void {
    run.stream?.stop(DownloadErrorKey.WIFI);
    this.pauseOnNetwork(id, run).catch((): void => {});
  }

  private checkNetworkConsent(epoch: number): void {
    if (!this.consent.isCurrent(epoch)) {
      throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED);
    }
  }

  private revokeNetwork(): void {
    const monitor: connection.NetConnection | undefined = this.network;
    this.network = undefined;
    this.networkReady = undefined;
    if (monitor !== undefined) {
      try {
        monitor.unregister((): void => {});
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'download network monitor stop failed');
      }
    }
    const tasks: Promise<boolean>[] = [];
    this.repo.refs().forEach((record: DownloadRecord): void => {
      if (record.state === DownloadState.RUNNING || record.state === DownloadState.QUEUED) {
        this.runs.get(record.id)?.stream?.stop(DownloadErrorKey.NETWORK_DISABLED);
        tasks.push(this.pauseRun(record.id, DownloadErrorKey.NETWORK_DISABLED).catch((): boolean => false));
      }
    });
    const previous: Promise<void> = this.consentStop ?? Promise.resolve();
    const stop: Promise<void> = previous.then(async (): Promise<void> => { await Promise.all(tasks); });
    this.consentStop = stop;
    stop.then((): void => {
      if (this.consentStop === stop) {
        this.consentStop = undefined;
        this.pump();
      }
    });
  }
}
