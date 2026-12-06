import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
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
  networkEpoch: number = -1; stopped: boolean = false; stream: DownloadStream | undefined = undefined;
  netId: number = 0; lastProgressAt: number = 0;
}

export class DownloadService {
  private static instanceValue: DownloadService | undefined = undefined;
  static instance(): DownloadService {
    if (DownloadService.instanceValue === undefined) { DownloadService.instanceValue = new DownloadService(); }
    return DownloadService.instanceValue;
  }

  private repo: DownloadRepository = DownloadRepository.instance();
  private library: LibraryRepository = LibraryRepository.instance();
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

  constructor() { this.consent.onRevoked((): void => this.revokeNetwork()); }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise === undefined) {
      this.initPromise = this.doInit(context).catch((err: Error): void => { this.initPromise = undefined; throw err; });
    }
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    await this.repo.init(context);
    await this.library.init(context);
    const stale: DownloadRecord[] = [];
    let interrupted: boolean = false;
    for (const r of this.repo.refs().slice()) {
      if (r.state === DownloadState.RUNNING || r.state === DownloadState.QUEUED) {
        r.state = DownloadState.PAUSED; r.interrupted = true; r.errorKey = DownloadErrorKey.INTERRUPTED; interrupted = true;
      }
      await this.deleteIncoming(r);
      await this.reconcileRecord(r, stale).catch((err: Error): void => this.reportReconcileError(r, err));
    }
    if (this.library.isReady()) {
      const expired: string[] = stale.filter((r: DownloadRecord): boolean => !this.hasLinkedEntry(r)).map((r: DownloadRecord): string => r.id);
      if (expired.length > 0) { await this.repo.removeAndSave(expired).catch((): void => {}); }
    }
    if (interrupted) {
      try { await this.repo.saveNow(); } catch (_err) {
        this.repo.refs().forEach((r: DownloadRecord): void => { if (r.state !== DownloadState.COMPLETED && r.interrupted) { r.errorKey = DownloadErrorKey.SAVE; } });
      }
    }
    this.library.addListener((): void => { this.repo.notify(); this.refresh().catch((): void => {}); });
    this.initDone = true; this.repo.notify();
  }

  isReady(): boolean { return this.initDone; }
  addListener(l: () => void): void { this.repo.addListener(l); }
  removeListener(l: () => void): void { this.repo.removeListener(l); }
  activeCount(): number { return this.initDone ? this.repo.activeCount() : 0; }

  records(): DownloadRecord[] {
    if (!this.initDone) { return []; }
    const list: DownloadRecord[] = this.repo.list();
    const ids: string[] = [];
    list.forEach((r: DownloadRecord): void => {
      const mid: string = this.mediaId(r);
      ids.push(mid);
      if (r.mediaId.length > 0 && r.mediaId !== mid) { ids.push(r.mediaId); }
    });
    const entries: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    this.library.entriesByIds(ids).forEach((e: MediaEntry): void => { entries.set(e.id, e); });
    return list.filter((r: DownloadRecord): boolean => this.visible(r, entries.get(this.mediaId(r)), entries.get(r.mediaId)));
  }

  canAccess(id: string): boolean {
    const r: DownloadRecord | undefined = this.repo.find(id);
    if (!this.initDone || r === undefined) { return false; }
    const exp: MediaEntry | undefined = this.library.findEntry(this.mediaId(r));
    const lnk: MediaEntry | undefined = r.mediaId.length > 0 && r.mediaId !== this.mediaId(r) ? this.library.findEntry(r.mediaId) : exp;
    return this.visible(r, exp, lnk);
  }

  private visible(r: DownloadRecord, exp: MediaEntry | undefined, lnk: MediaEntry | undefined): boolean {
    return exp !== undefined || lnk !== undefined || (r.completedAt <= 0 && r.state !== DownloadState.COMPLETED);
  }

  async playbackEntry(id: string): Promise<MediaEntry | undefined> {
    await this.reconcileId(id);
    const r: DownloadRecord | undefined = this.repo.find(id);
    return (r !== undefined && r.state === DownloadState.COMPLETED && !r.removePending && this.canAccess(id)) ? this.matchedEntry(r) : undefined;
  }

  canPlay(id: string, path: string): boolean {
    const r: DownloadRecord | undefined = this.repo.find(id);
    return r !== undefined && r.state === DownloadState.COMPLETED && !r.removePending &&
      r.filePath === path && this.canAccess(id) && this.matchedEntry(r) !== undefined;
  }

  refresh(): Promise<void> {
    if (!this.initDone) { return Promise.resolve(); }
    if (this.reconciliation !== undefined) { this.reconcileAgain = true; return this.reconciliation; }
    this.reconciliation = this.reconcileChanges().finally((): void => { this.reconciliation = undefined; });
    return this.reconciliation;
  }

  private async reconcileChanges(): Promise<void> {
    do {
      this.reconcileAgain = false;
      const list: DownloadRecord[] = this.repo.refs().filter((r: DownloadRecord): boolean =>
        r.state === DownloadState.COMPLETED || r.completedAt > 0 || r.finalizePending || r.removePending);
      await Promise.all(list.map(async (r: DownloadRecord): Promise<void> => {
        try { await this.reconcileId(r.id); } catch (err) { this.reportReconcileError(r, err as Error); }
      }));
    } while (this.reconcileAgain);
  }

  private async reconcileId(id: string): Promise<void> {
    const release: () => void = await this.acquireLock(id);
    try {
      const r: DownloadRecord | undefined = this.repo.find(id);
      if (r !== undefined && r.state !== DownloadState.RUNNING) { await this.reconcileRecord(r); }
    } finally { release(); }
  }

  private mediaId(r: DownloadRecord): string { return 'dl-' + r.id; }

  private matchedEntry(r: DownloadRecord): MediaEntry | undefined {
    const e: MediaEntry | undefined = this.library.findEntry(this.mediaId(r));
    return (e === undefined || e.missing || e.sandboxPath !== this.repo.offlinePath(r) || (r.mediaId.length > 0 && r.mediaId !== e.id)) ? undefined : e;
  }

  private async reconcileRecord(r: DownloadRecord, stale?: DownloadRecord[]): Promise<void> {
    if (r.removePending) { await this.finishRemoval(r); return; }
    const entry: MediaEntry | undefined = this.matchedEntry(r);
    if (entry !== undefined && (r.finalizePending || r.state === DownloadState.COMPLETED || r.transport.length > 0)) {
      const size: number = await this.fileSize(entry.sandboxPath);
      const cur: MediaEntry | undefined = this.matchedEntry(r);
      if (cur !== undefined && size > 0 && size === cur.size && (r.total <= 0 || r.total === size)) {
        if (r.state !== DownloadState.COMPLETED || r.filePath !== entry.sandboxPath || r.mediaId !== entry.id || r.finalizePending) {
          await this.saveCompletion(r, cur, size);
        }
        return;
      }
    }
    if (r.finalizePending) {
      const target: string = this.repo.offlinePath(r);
      const tSz: number = await this.fileSize(target);
      const sSz: number = r.filePath !== target && this.repo.ownsPath(r, r.filePath) ? await this.fileSize(r.filePath) : 0;
      if (r.total <= 0 || (tSz !== r.total && sSz !== r.total)) {
        r.finalizePending = false; r.state = DownloadState.FAILED; r.errorKey = DownloadErrorKey.FILE;
        r.bytes = 0; r.total = 0; r.updatedAt = Date.now();
        await this.saveState(r);
      }
    } else if ((r.state === DownloadState.COMPLETED || r.completedAt > 0) && await this.isStaleCompletion(r)) {
      if (stale === undefined) { await this.repo.removeAndSave([r.id]); } else { stale.push(r); }
    } else if (r.state === DownloadState.COMPLETED) {
      r.completedAt = r.completedAt > 0 ? r.completedAt : Date.now();
      r.state = DownloadState.FAILED; r.errorKey = DownloadErrorKey.FILE; r.updatedAt = Date.now();
      this.repo.notify(); await this.repo.saveNow();
    }
  }

  private hasLinkedEntry(r: DownloadRecord): boolean {
    const exp: string = this.mediaId(r);
    return this.library.findEntry(exp) !== undefined || (r.mediaId.length > 0 && r.mediaId !== exp && this.library.findEntry(r.mediaId) !== undefined);
  }

  private async isStaleCompletion(r: DownloadRecord): Promise<boolean> {
    if (!this.library.isReady() || this.hasLinkedEntry(r) || !this.repo.ownsPath(r, r.filePath)) { return false; }
    const off: string = this.repo.offlinePath(r);
    for (const p of [off, off + '.part', this.repo.stagingPath(r, false), this.repo.stagingPath(r, true), this.repo.incomingPath(r)]) {
      try { await fs.lstat(p); return false; } catch (err) { if ((err as BusinessError).code !== FILE_NOT_FOUND) { return false; } }
    }
    return this.library.isReady() && !this.hasLinkedEntry(r);
  }

  private reportReconcileError(r: DownloadRecord, err: Error): void {
    if (this.repo.find(r.id) !== r) { return; }
    if ((r.finalizePending || r.removePending) && r.state !== DownloadState.RUNNING) {
      r.state = DownloadState.FAILED; r.errorKey = err instanceof DownloadFailure ? err.key : DownloadErrorKey.FILE;
      this.repo.notify();
    }
  }

  async offlineFreeSpace(): Promise<number> {
    try { return await statfs.getFreeSize(this.repo.offlineDirPath()); } catch (_err) { return 0; }
  }

  async enqueue(input: DownloadRequest): Promise<DownloadRecord> {
    const epoch: number = this.consent.networkEpoch();
    this.checkNetworkConsent(epoch);
    if (!this.initDone) { throw new DownloadFailure(DownloadErrorKey.INTERRUPTED); }
    const v = validateDownload(input);
    const checksum: string = normalizeChecksum(input.expectedSha256);
    const free: number = await this.offlineFreeSpace();
    if (free < (input.size > 0 ? input.size + FREE_SPACE_RESERVE : UNKNOWN_SIZE_RESERVE)) {
      throw new DownloadFailure(DownloadErrorKey.SPACE);
    }
    const release: () => void = await this.acquireLock(ENQUEUE_LOCK);
    try {
      await this.checkDuplicate(v.url);
      this.checkNetworkConsent(epoch);
      if (this.repo.refs().filter((t: DownloadRecord): boolean =>
        t.completedAt <= 0 || t.state === DownloadState.COMPLETED || this.hasLinkedEntry(t)).length >= MAX_TASKS) {
        throw new DownloadFailure(DownloadErrorKey.TASK_LIMIT);
      }
      const now: number = Date.now();
      const r: DownloadRecord = new DownloadRecord();
      do { r.id = 'dl' + now.toString(36) + Math.floor(Math.random() * 1000000).toString(36); }
      while (this.repo.find(r.id) !== undefined || this.library.findEntry(this.mediaId(r)) !== undefined);
      r.title = v.title; r.fileName = v.fileName; r.url = v.url; r.extension = v.extension;
      r.filePath = this.repo.stagingPath(r, true);
      if (!this.repo.ownsPath(r, r.filePath)) { throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE); }
      r.createdAt = now; r.updatedAt = now; r.expectedSha256 = checksum;
      r.mime = v.mime; r.mediaType = v.mediaType; r.source = input.source;
      await this.repo.addAndSave(r);
      if (!this.consent.isCurrent(epoch)) {
        await this.pauseRun(r.id, DownloadErrorKey.NETWORK_DISABLED);
        throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED);
      }
      if (input.header !== undefined && Object.keys(input.header).length > 0) { this.headers.set(r.id, input.header); }
      this.pump();
      return r;
    } finally { release(); }
  }

  private async checkDuplicate(url: string, except: string = ''): Promise<void> {
    for (const item of this.repo.refs().filter((r: DownloadRecord): boolean => r.id !== except && r.url === url)) {
      await this.reconcileId(item.id);
      const r: DownloadRecord | undefined = this.repo.find(item.id);
      if (r !== undefined && (r.state !== DownloadState.FAILED || r.finalizePending || r.removePending)) {
        throw new DownloadFailure(DownloadErrorKey.DUPLICATE);
      }
    }
  }

  private async acquireLock(id: string): Promise<() => void> {
    const prev: Promise<void> = this.locks.get(id) ?? Promise.resolve();
    let release: () => void = (): void => {};
    const cur: Promise<void> = new Promise<void>((resolve: () => void): void => { release = resolve; });
    const tail: Promise<void> = prev.then((): Promise<void> => cur);
    this.locks.set(id, tail);
    await prev;
    return (): void => { release(); if (this.locks.get(id) === tail) { this.locks.delete(id); } };
  }

  private pump(): void {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0 || this.consentStop !== undefined || !this.initDone || this.runs.size >= MAX_CONCURRENT) { return; }
    const queued: DownloadRecord[] = this.repo.refs().filter((r: DownloadRecord): boolean => r.state === DownloadState.QUEUED && !this.runs.has(r.id));
    queued.sort((a: DownloadRecord, b: DownloadRecord): number => a.createdAt - b.createdAt);
    for (let i = 0; i < queued.length && this.runs.size < MAX_CONCURRENT; i++) {
      const r: DownloadRecord = queued[i];
      const run: DownloadRun = new DownloadRun();
      run.networkEpoch = epoch;
      this.runs.set(r.id, run);
      this.start(r, run).catch((err: Error): Promise<void> => this.failRun(r, run, err)).finally((): void => {
        if (this.runs.get(r.id) === run) { this.runs.delete(r.id); }
        this.pump();
      }).catch((): void => {});
    }
  }

  private running(r: DownloadRecord, run: DownloadRun): boolean {
    return this.repo.find(r.id) === r && r.state === DownloadState.RUNNING &&
      this.runs.get(r.id) === run && !run.stopped && this.consent.isCurrent(run.networkEpoch);
  }

  private async start(r: DownloadRecord, run: DownloadRun): Promise<void> {
    const release: () => void = await this.acquireLock(r.id);
    try {
      if (r.state !== DownloadState.QUEUED || this.repo.find(r.id) !== r || run.stopped || !this.consent.isCurrent(run.networkEpoch)) { return; }
      r.state = DownloadState.RUNNING; r.errorKey = ''; r.errorCode = 0; r.interrupted = false; r.updatedAt = Date.now();
      this.repo.notify(); await this.repo.saveNow();
    } finally { release(); }
    if (r.finalizePending) { await this.finalize(r, run); } else { await this.receiveStream(r, run); }
  }

  private async receiveStream(r: DownloadRecord, run: DownloadRun): Promise<void> {
    const partial: string = this.repo.stagingPath(r, true);
    const incoming: string = this.repo.incomingPath(r);
    const auth: Record<string, string> | undefined = this.headers.get(r.id);
    let canRange: boolean = auth === undefined;
    let partBytes: number = 0; let partTotal: number = 0; let etag: string = '';
    const release: () => void = await this.acquireLock(r.id);
    try {
      if (!this.running(r, run)) { return; }
      if (canRange && r.transport === 'stream' && r.filePath === partial && strongEtag(r.resumeEtag) && Number.isSafeInteger(r.total) && r.total > 0) {
        const actual: number = await this.fileSize(partial);
        if (actual > 0 && actual <= r.total) { partBytes = actual; partTotal = r.total; etag = r.resumeEtag; }
      }
      if (etag.length === 0 && r.resumeEtag.length > 0) { r.resumeEtag = ''; await this.repo.saveNow(); }
      r.filePath = partial; r.transport = 'stream'; r.bytes = partBytes; r.total = partTotal; r.resumeEtag = etag;
      await this.deleteIncoming(r);
    } finally { release(); }

    while (this.running(r, run) && (partTotal === 0 || partBytes < partTotal)) {
      const netId: number = await this.eligibleWifi();
      if (!this.running(r, run)) { return; }
      if (netId === 0 || (run.netId > 0 && run.netId !== netId)) { await this.pauseRun(r.id, DownloadErrorKey.WIFI, run); return; }
      run.netId = netId;
      const header: Record<string, string> = this.streamHeaders(auth);
      const end: number = canRange ? Math.min(Number.MAX_SAFE_INTEGER, partBytes + RANGE_CHUNK_BYTES - 1) : -1;
      if (canRange) { header['Range'] = 'bytes=' + partBytes + '-' + end; if (etag.length > 0) { header['If-Range'] = etag; } }
      const stream: DownloadStream = new DownloadStream();
      run.stream = stream;
      const res: DownloadResponse = await stream.receive(r.url, incoming, header,
        (bytes: number, total: number, ranged: boolean): void => this.progress(r, run, (ranged ? partBytes : 0) + bytes, total));
      const finish: () => void = await this.acquireLock(r.id);
      try {
        if (!this.running(r, run)) { return; }
        run.stream = undefined;
        const reason: string = this.responseError(res);
        if (reason.length > 0) { throw new DownloadFailure(reason); }
        if (res.bytes <= 0 || await this.fileSize(incoming) !== res.bytes) { throw new DownloadFailure(DownloadErrorKey.SIZE); }
        if (res.status === 206) {
          const range: DownloadRange | undefined = responseRange(res, partBytes, end, etag, partTotal);
          if (range === undefined) {
            if (partBytes === 0 && canRange) { canRange = false; await this.deleteIncoming(r); continue; }
            throw new DownloadFailure(DownloadErrorKey.SIZE);
          }
          if (partBytes === 0) { await this.replacePartial(r, partial, incoming); }
          else { await this.appendRange(partial, incoming, partBytes, res.bytes); await this.deleteIncoming(r); }
          partBytes += res.bytes; partTotal = range.total; etag = range.etag;
        } else {
          if (res.headers['content-range'] !== undefined ||
            (res.headers['content-length'] !== undefined && responseLength(res.headers) !== res.bytes)) {
            throw new DownloadFailure(DownloadErrorKey.SIZE);
          }
          await this.replacePartial(r, partial, incoming);
          partBytes = res.bytes; partTotal = res.bytes; etag = '';
        }
        r.resumeEtag = etag; r.bytes = partBytes; r.total = partTotal; r.updatedAt = Date.now();
        await this.repo.saveNow(); this.repo.notify();
      } finally { finish(); }
    }
    run.netId = 0;
    await this.finalize(r, run);
  }

  private streamHeaders(auth: Record<string, string> | undefined): Record<string, string> {
    const h: Record<string, string> = { 'Accept-Encoding': 'identity' };
    if (auth !== undefined) {
      for (const k of Object.keys(auth)) {
        const f: string = k.toLowerCase();
        if (f !== 'accept-encoding' && f !== 'range' && f !== 'if-range') { h[k] = auth[k]; }
      }
    }
    return h;
  }

  private responseError(res: DownloadResponse): string {
    if (res.status !== 200 && res.status !== 206) { return this.errorKeyFor(res.status); }
    const t: string = (res.headers['content-type'] ?? '').toLowerCase();
    if (t.includes('mpegurl')) { return DownloadErrorKey.HLS; }
    if (t.includes('dash+xml')) { return DownloadErrorKey.DASH; }
    return isIdentityResponse(res.headers) ? '' : DownloadErrorKey.SIZE;
  }

  private async replacePartial(r: DownloadRecord, partial: string, incoming: string): Promise<void> {
    if (r.resumeEtag.length > 0) { r.resumeEtag = ''; r.bytes = 0; r.total = 0; await this.repo.saveNow(); }
    await fs.rename(incoming, partial);
  }

  private async appendRange(partial: string, incoming: string, base: number, bytes: number): Promise<void> {
    if (await this.fileSize(partial) !== base) { throw new DownloadFailure(DownloadErrorKey.SIZE); }
    const src: fs.File = await fs.open(incoming, fs.OpenMode.READ_ONLY);
    try {
      const dst: fs.File = await fs.open(partial, fs.OpenMode.WRITE_ONLY | fs.OpenMode.APPEND);
      try {
        const buf: ArrayBuffer = new ArrayBuffer(256 * 1024);
        let off: number = 0;
        while (off < bytes) {
          const cnt: number = await fs.read(src.fd, buf, { offset: off, length: Math.min(buf.byteLength, bytes - off) });
          if (cnt <= 0 || await fs.write(dst.fd, buf, { length: cnt }) !== cnt) { throw new DownloadFailure(DownloadErrorKey.FILE); }
          off += cnt;
        }
        await fs.fsync(dst.fd);
      } finally { await fs.close(dst); }
    } finally { await fs.close(src); }
  }

  private progress(r: DownloadRecord, run: DownloadRun, bytes: number, total: number): void {
    if (!this.running(r, run)) { return; }
    r.bytes = Math.max(0, bytes);
    if (r.resumeEtag.length === 0 && total > 0) { r.total = total; }
    const now: number = Date.now();
    if (now - run.lastProgressAt >= PROGRESS_NOTIFY_MS) { run.lastProgressAt = now; this.repo.notify(); }
  }

  private async finalize(r: DownloadRecord, run: DownloadRun): Promise<void> {
    const release: () => void = await this.acquireLock(r.id);
    try {
      if (!this.running(r, run)) { return; }
      const target: string = this.repo.offlinePath(r);
      let filePath: string = r.filePath;
      if (r.finalizePending && this.repo.ownsPath(r, filePath) && await this.fileSize(filePath) !== r.total) { filePath = target; }
      if (!this.repo.ownsPath(r, filePath) || !this.canAccess(r.id)) { throw new DownloadFailure(DownloadErrorKey.FILE); }
      const size: number = await this.fileSize(filePath);
      if (size <= 0 || (r.total > 0 && size !== r.total)) { throw new DownloadFailure(DownloadErrorKey.SIZE); }
      let digest: string;
      try { digest = (await hash.hash(filePath, 'sha256')).toLowerCase(); } catch (_err) { throw new DownloadFailure(DownloadErrorKey.FILE); }
      const req: string = r.finalizePending ? r.sha256 : r.expectedSha256;
      if (req.length > 0 && digest !== req) {
        if (!r.finalizePending && r.retryCount === 0) {
          await this.deleteFile(r, filePath);
          await this.repo.updateAndSave(r, (next: DownloadRecord): void => { this.queueRecord(next, true); next.retryCount = 1; });
          return;
        }
        throw new DownloadFailure(DownloadErrorKey.CHECKSUM);
      }
      if (!r.finalizePending) {
        r.bytes = size; r.total = size; r.sha256 = digest; r.resumeEtag = ''; r.finalizePending = true;
        try { await this.repo.saveNow(); } catch (err) { r.finalizePending = false; throw err as Error; }
      }
      if (!this.canAccess(r.id)) { throw new DownloadFailure(DownloadErrorKey.INTERRUPTED); }
      if (filePath !== target) { await fs.rename(filePath, target); }
      r.filePath = target;
      const entry: MediaEntry = new MediaEntry();
      entry.id = this.mediaId(r); entry.fileName = r.fileName; entry.title = stripExtension(r.fileName) || r.title;
      entry.sandboxPath = target; entry.sourceUri = fileUri.getUriFromPath(target);
      entry.mediaType = r.mediaType || mediaTypeFromName(r.fileName);
      entry.size = size; entry.mtime = Date.now(); entry.dateAdded = entry.mtime;
      entry.fingerprint = await fingerprintFor(r.fileName, size, entry.mtime, entry.sourceUri);
      const commit: ImportedEntryCommit = await this.library.commitOfflineEntry(entry);
      if (commit.entry === undefined || commit.entry.id !== entry.id || commit.entry.sandboxPath !== target) {
        throw new DownloadFailure(DownloadErrorKey.LIBRARY);
      }
      await this.saveCompletion(r, commit.entry, size);
      this.headers.delete(r.id);
      MetadataService.instance().enqueue(commit.entry);
    } finally { release(); }
  }

  private saveCompletion(r: DownloadRecord, entry: MediaEntry, size: number): Promise<void> {
    return this.repo.updateAndSave(r, (n: DownloadRecord): void => {
      n.filePath = entry.sandboxPath; n.mediaId = entry.id; n.bytes = size; n.total = size;
      n.state = DownloadState.COMPLETED; n.completedAt = n.completedAt > 0 ? n.completedAt : Date.now();
      n.updatedAt = n.completedAt; n.errorKey = ''; n.errorCode = 0;
      n.interrupted = false; n.finalizePending = false; n.resumeEtag = '';
    });
  }

  private async failRun(r: DownloadRecord, run: DownloadRun, err: Error): Promise<void> {
    const release: () => void = await this.acquireLock(r.id);
    try {
      if (!this.running(r, run)) { return; }
      const code: number = (err as BusinessError).code ?? 0;
      const key: string = err instanceof DownloadFailure ? err.key : this.errorKeyFor(code);
      hilog.warn(DOMAIN, TAG, 'download failed id=%{public}s reason=%{public}s code=%{public}d', r.id, key, code);
      await this.deleteIncoming(r);
      r.state = key === DownloadErrorKey.NETWORK || key === DownloadErrorKey.WIFI ? DownloadState.PAUSED : DownloadState.FAILED;
      r.errorKey = key; r.errorCode = code;
      if (r.transport === 'stream' && !r.finalizePending) { r.bytes = await this.checkpointBytes(r).catch((): number => 0); }
      r.updatedAt = Date.now();
      await this.saveState(r);
    } finally { release(); }
  }

  private errorKeyFor(code: number): string {
    if (code === 403 || code === 401) { return DownloadErrorKey.HTTP_403; }
    if (code === 404) { return DownloadErrorKey.HTTP_404; }
    if (code >= 500 && code <= 599) { return DownloadErrorKey.SERVER; }
    if (code === 416) { return DownloadErrorKey.SIZE; }
    if (code === 13400001 || (code >= 13900001 && code < 14000000)) { return DownloadErrorKey.FILE; }
    if (code === 13400002) { return DownloadErrorKey.PATH; }
    if (code === 13400003) { return DownloadErrorKey.SERVICE; }
    if (code === 0 || code === 201 || code === 2300006 || code === 2300007 ||
      code === 2300018 || code === 2300028 || code === 2300055 || code === 2300056) { return DownloadErrorKey.NETWORK; }
    return DownloadErrorKey.UNKNOWN;
  }

  async pause(id: string): Promise<boolean> { return this.pauseRun(id); }

  private async pauseRun(id: string, reason: string = '', expectedRun?: DownloadRun): Promise<boolean> {
    const activeRun: DownloadRun | undefined = this.runs.get(id);
    if (activeRun !== undefined && (expectedRun === undefined || activeRun === expectedRun)) {
      activeRun.stopped = true; activeRun.stream?.stop(reason);
    }
    const release: () => void = await this.acquireLock(id);
    try {
      const r: DownloadRecord | undefined = this.repo.find(id);
      const run: DownloadRun | undefined = this.runs.get(id);
      const revoked: boolean = reason === DownloadErrorKey.NETWORK_DISABLED;
      if (r === undefined || (r.state !== DownloadState.RUNNING && r.state !== DownloadState.QUEUED) ||
        (!revoked && expectedRun === undefined && !this.canAccess(id)) || (expectedRun !== undefined && run !== expectedRun)) { return false; }
      this.stopRun(run);
      await this.deleteIncoming(r);
      r.state = DownloadState.PAUSED; r.errorKey = reason; r.updatedAt = Date.now();
      try {
        if (r.transport === 'stream' && !r.finalizePending) { r.bytes = await this.checkpointBytes(r); }
      } catch (err) {
        r.errorKey = DownloadErrorKey.FILE; r.bytes = 0; await this.saveState(r); throw err as Error;
      }
      await this.saveState(r);
      return true;
    } finally { release(); }
  }

  async resume(id: string): Promise<boolean> { return this.requeue(id, DownloadState.PAUSED); }
  async retry(id: string): Promise<boolean> { return this.requeue(id, DownloadState.FAILED); }

  private async requeue(id: string, fromState: string): Promise<boolean> {
    const epoch: number = this.consent.networkEpoch();
    this.checkNetworkConsent(epoch);
    const serial: () => void = await this.acquireLock(ENQUEUE_LOCK);
    try {
      const initial: DownloadRecord | undefined = this.repo.find(id);
      if (initial === undefined || !this.canAccess(id)) { return false; }
      await this.checkDuplicate(initial.url, id);
      const release: () => void = await this.acquireLock(id);
      try {
        const r: DownloadRecord | undefined = this.repo.find(id);
        if (r === undefined || r.state !== fromState || r.removePending || !this.canAccess(id)) { return false; }
        const canResume: boolean = r.finalizePending || await this.eligibleWifi() !== 0;
        this.checkNetworkConsent(epoch);
        if (!canResume) { throw new DownloadFailure(DownloadErrorKey.WIFI); }
        if (!this.canAccess(id)) { return false; }
        if (r.completedAt > 0) { await this.detachEntry(r); }
        await this.repo.updateAndSave(r, (n: DownloadRecord): void => {
          this.queueRecord(n, (n.errorKey === DownloadErrorKey.SIZE || n.errorKey === DownloadErrorKey.CHECKSUM || n.completedAt > 0) && !n.finalizePending);
        });
        if (!this.consent.isCurrent(epoch)) {
          const q: DownloadRecord | undefined = this.repo.find(id);
          if (q !== undefined && q.state === DownloadState.QUEUED) {
            q.state = DownloadState.PAUSED; q.errorKey = DownloadErrorKey.NETWORK_DISABLED; await this.saveState(q);
          }
          throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED);
        }
        this.pump();
        return true;
      } finally { release(); }
    } finally { serial(); }
  }

  private queueRecord(r: DownloadRecord, clear: boolean): void {
    r.state = DownloadState.QUEUED; r.completedAt = 0; r.errorKey = ''; r.errorCode = 0;
    r.interrupted = false; r.retryCount = 0; r.updatedAt = Date.now();
    if (clear) { r.resumeEtag = ''; r.bytes = 0; r.total = 0; }
  }

  async cancel(id: string): Promise<void> { await this.remove(id); }

  async remove(id: string): Promise<void> {
    this.stopRun(this.runs.get(id));
    const release: () => void = await this.acquireLock(id);
    try {
      const r: DownloadRecord | undefined = this.repo.find(id);
      if (r === undefined || !this.canAccess(id)) { return; }
      this.stopRun(this.runs.get(id));
      if (r.state === DownloadState.RUNNING || r.state === DownloadState.QUEUED) { r.state = DownloadState.PAUSED; r.updatedAt = Date.now(); }
      if (!r.removePending) {
        r.removePending = true;
        try { await this.saveState(r); } catch (err) { r.removePending = false; this.repo.notify(); throw err as Error; }
      }
      try { await this.finishRemoval(r); } catch (err) { this.reportReconcileError(r, err as Error); throw err as Error; }
    } finally { release(); this.pump(); }
  }

  private async finishRemoval(r: DownloadRecord): Promise<void> {
    try { await this.detachEntry(r); } catch (err) { r.removePending = false; await this.saveState(r); throw err as Error; }
    for (const p of [this.repo.incomingPath(r), this.repo.stagingPath(r, true), this.repo.stagingPath(r, false), this.repo.offlinePath(r)]) {
      await this.deleteFile(r, p);
    }
    this.headers.delete(r.id);
    await this.repo.removeAndSave([r.id]);
  }

  private async detachEntry(r: DownloadRecord): Promise<void> {
    const err: string = await this.library.removeOfflineEntry(this.mediaId(r), this.repo.offlinePath(r));
    if (err.length > 0) { throw new DownloadFailure(err === 'private' ? DownloadErrorKey.INTERRUPTED : DownloadErrorKey.LIBRARY); }
  }

  private stopRun(run: DownloadRun | undefined): void { if (run !== undefined) { run.stopped = true; run.stream?.stop(); } }

  private async saveState(r: DownloadRecord): Promise<void> {
    try { await this.repo.saveNow(); } catch (err) { r.errorKey = DownloadErrorKey.SAVE; throw err as Error; } finally { this.repo.notify(); }
  }

  private async checkpointBytes(r: DownloadRecord): Promise<number> {
    if (!strongEtag(r.resumeEtag) || r.filePath !== this.repo.stagingPath(r, true)) { return 0; }
    const sz: number = await this.fileSize(r.filePath);
    return sz <= r.total ? sz : 0;
  }

  private async fileSize(path: string): Promise<number> {
    try { const st: fs.Stat = await fs.stat(path); return st.isFile() ? st.size : 0; }
    catch (err) { if ((err as BusinessError).code === FILE_NOT_FOUND) { return 0; } throw new DownloadFailure(DownloadErrorKey.FILE); }
  }

  private async deleteFile(r: DownloadRecord, path: string): Promise<void> {
    if (!this.repo.ownsPath(r, path)) { throw new DownloadFailure(DownloadErrorKey.PATH); }
    try { if (await fs.access(path)) { await fs.unlink(path); } }
    catch (err) { if ((err as BusinessError).code !== FILE_NOT_FOUND) { throw new DownloadFailure(DownloadErrorKey.FILE); } }
  }

  private async deleteIncoming(r: DownloadRecord): Promise<void> {
    try { await this.deleteFile(r, this.repo.incomingPath(r)); } catch (_err) {}
  }

  private async eligibleWifi(): Promise<number> {
    if (!this.consent.allowsNetwork()) { return 0; }
    if (this.networkReady === undefined) { this.networkReady = this.watchNetwork(); }
    const monitor: Promise<boolean> = this.networkReady;
    if (!await monitor) { if (this.networkReady === monitor) { this.networkReady = undefined; } return 0; }
    return this.wifiNetId();
  }

  private async wifiNetId(): Promise<number> {
    try {
      const h: connection.NetHandle = await connection.getDefaultNet();
      if (h.netId <= 0) { return 0; }
      const caps: connection.NetCapabilities = await connection.getNetCapabilities(h);
      const b: connection.NetBearType[] = caps.bearerTypes;
      const f: connection.NetCap[] = caps.networkCap ?? [];
      if (b.includes(connection.NetBearType.BEARER_WIFI) && !b.includes(connection.NetBearType.BEARER_CELLULAR) &&
        !b.includes(connection.NetBearType.BEARER_VPN) && f.includes(connection.NetCap.NET_CAPABILITY_NOT_METERED) &&
        (await connection.getDefaultNet()).netId === h.netId) { return h.netId; }
    } catch (_err) {}
    return 0;
  }

  private async watchNetwork(): Promise<boolean> {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) { return false; }
    try {
      const net: connection.NetConnection = connection.createNetConnection();
      net.on('netLost', (h: connection.NetHandle): void => this.pauseStreamsOnNetwork(h.netId));
      net.on('netUnavailable', (): void => this.pauseStreamsOnNetwork(0));
      net.on('netBlockStatusChange', (s: connection.NetBlockStatusInfo): void => { if (s.blocked) { this.pauseStreamsOnNetwork(s.netHandle.netId); } });
      net.on('netAvailable', (): void => this.verifyNetwork());
      net.on('netCapabilitiesChange', (): void => this.verifyNetwork());
      const ready: boolean = await new Promise<boolean>((resolve: (v: boolean) => void): void => {
        net.register((err: BusinessError): void => resolve(err === undefined || err === null || err.code === 0));
      });
      if (ready && this.consent.isCurrent(epoch)) { this.network = net; return true; }
      if (ready) { net.unregister((): void => {}); }
      return false;
    } catch (_err) { return false; }
  }

  private verifyNetwork(): void {
    if (!this.consent.allowsNetwork()) { return; }
    const active: Map<string, DownloadRun> = new Map<string, DownloadRun>(this.runs);
    this.wifiNetId().then((netId: number): void => {
      active.forEach((run: DownloadRun, id: string): void => {
        if (run.netId > 0 && run.netId !== netId && this.runs.get(id) === run) { this.pauseStreamForWifi(id, run); }
      });
    }).catch((): void => {});
  }

  private pauseStreamsOnNetwork(netId: number): void {
    this.runs.forEach((run: DownloadRun, id: string): void => {
      if (run.netId > 0 && (netId === 0 || run.netId === netId)) { this.pauseStreamForWifi(id, run); }
    });
  }

  private pauseStreamForWifi(id: string, run: DownloadRun): void {
    run.stream?.stop(DownloadErrorKey.WIFI);
    this.pauseRun(id, DownloadErrorKey.WIFI, run).catch((): void => {});
  }

  private checkNetworkConsent(epoch: number): void {
    if (!this.consent.isCurrent(epoch)) { throw new DownloadFailure(DownloadErrorKey.NETWORK_DISABLED); }
  }

  private revokeNetwork(): void {
    const mon: connection.NetConnection | undefined = this.network;
    this.network = undefined; this.networkReady = undefined;
    if (mon !== undefined) { try { mon.unregister((): void => {}); } catch (_err) {} }
    const tasks: Promise<boolean>[] = [];
    this.repo.refs().forEach((r: DownloadRecord): void => {
      if (r.state === DownloadState.RUNNING || r.state === DownloadState.QUEUED) {
        this.runs.get(r.id)?.stream?.stop(DownloadErrorKey.NETWORK_DISABLED);
        tasks.push(this.pauseRun(r.id, DownloadErrorKey.NETWORK_DISABLED).catch((): boolean => false));
      }
    });
    const stop: Promise<void> = (this.consentStop ?? Promise.resolve()).then(async (): Promise<void> => { await Promise.all(tasks); });
    this.consentStop = stop;
    stop.then((): void => { if (this.consentStop === stop) { this.consentStop = undefined; this.pump(); } });
  }
}
