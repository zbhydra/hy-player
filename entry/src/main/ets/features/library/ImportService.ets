import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, statfs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { ImportedEntryCommit, LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { fingerprintFor } from './MediaFingerprint';
import { MetadataService } from './MetadataService';
import { isSupportedMediaFile, mediaTypeFromName, nowMonthFolder, sanitizeBaseName, stripExtension } from './Formatters';

const DOMAIN: number = 0x0000;
const TAG: string = 'ImportService';
const CHUNK_SIZE: number = 1024 * 1024;
const FREE_SPACE_RESERVE: number = 100 * 1024 * 1024;

export class ImportJobState {
  id: string = ''; mediaId: string = ''; name: string = ''; state: string = 'queued';
  progress: number = 0; detailKey: string = ''; detailCode: number = 0;
}

export class ImportSnapshot {
  active: boolean = false; total: number = 0; done: number = 0; failed: number = 0; skipped: number = 0;
  cancelRequested: boolean = false; currentMediaId: string = ''; currentName: string = '';
  currentProgress: number = 0; errorKey: string = ''; errorCode: number = 0;
}

export type ImportListener = () => void;

class ImportCancelledError extends Error {
  constructor() { super('import cancelled'); this.name = 'ImportCancelledError'; }
}

function importFailureKey(code: number): string {
  return (code === 201 || code === 13900001 || code === 13900012) ? 'permission' : 'copy';
}

function cloneJob(j: ImportJobState): ImportJobState {
  const c: ImportJobState = new ImportJobState();
  c.id = j.id; c.mediaId = j.mediaId; c.name = j.name; c.state = j.state;
  c.progress = j.progress; c.detailKey = j.detailKey; c.detailCode = j.detailCode;
  return c;
}

export class ImportService {
  private static instanceValue: ImportService | undefined = undefined;
  static instance(): ImportService {
    if (ImportService.instanceValue === undefined) { ImportService.instanceValue = new ImportService(); }
    return ImportService.instanceValue;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private repo: LibraryRepository = LibraryRepository.instance();
  private metadata: MetadataService = MetadataService.instance();
  private jobsValue: ImportJobState[] = [];
  private state: ImportSnapshot = new ImportSnapshot();
  private listeners: ImportListener[] = [];
  private cancelRequested: boolean = false;

  setContext(context: common.UIAbilityContext): void { this.context = context; }
  addListener(l: ImportListener): void { if (this.listeners.indexOf(l) < 0) { this.listeners.push(l); } }
  removeListener(l: ImportListener): void { const i: number = this.listeners.indexOf(l); if (i >= 0) { this.listeners.splice(i, 1); } }
  isActive(): boolean { return this.state.active; }
  jobs(): ImportJobState[] { return this.jobsValue.map(cloneJob); }

  snapshot(): ImportSnapshot {
    const s: ImportSnapshot = this.state;
    const c: ImportSnapshot = new ImportSnapshot();
    c.active = s.active; c.total = s.total; c.done = s.done; c.failed = s.failed; c.skipped = s.skipped;
    c.cancelRequested = s.cancelRequested; c.currentMediaId = s.currentMediaId; c.currentName = s.currentName;
    c.currentProgress = s.currentProgress; c.errorKey = s.errorKey; c.errorCode = s.errorCode;
    return c;
  }

  private notify(): void {
    for (const l of this.listeners.slice()) { try { l(); } catch (_err) { hilog.warn(DOMAIN, TAG, 'import listener failed'); } }
  }

  cancel(): void {
    if (!this.state.active) { return; }
    this.cancelRequested = true; this.state.cancelRequested = true; this.notify();
  }

  private pushJob(name: string): ImportJobState {
    const job: ImportJobState = new ImportJobState();
    job.id = 'j' + Date.now().toString(36) + Math.floor(Math.random() * 1000).toString(36);
    job.name = name;
    this.jobsValue.push(job);
    if (this.jobsValue.length > 80) { this.jobsValue.shift(); }
    return job;
  }

  async importPaths(paths: string[]): Promise<string[]> {
    if (paths.length === 0 || this.state.active) { return []; }
    const imported: string[] = [];
    this.state = new ImportSnapshot();
    this.state.active = true; this.state.total = paths.length;
    this.jobsValue = []; this.cancelRequested = false; this.notify();
    try {
      for (const uri of paths) {
        if (this.cancelRequested) {
          const j: ImportJobState = this.pushJob(this.displayName(uri));
          j.state = 'cancelled'; j.detailKey = 'cancelled'; continue;
        }
        this.state.currentMediaId = ''; this.state.currentName = this.displayName(uri); this.state.currentProgress = 0;
        if (await this.importOne(uri)) { imported.push(uri); }
      }
    } finally {
      this.state.active = false; this.state.currentMediaId = ''; this.state.currentName = '';
      this.state.currentProgress = 0; this.cancelRequested = false; this.notify();
    }
    return imported;
  }

  private async importOne(uri: string): Promise<boolean> {
    const fileName: string = this.displayName(uri);
    const job: ImportJobState = this.pushJob(fileName);
    const isActive = (): boolean => !this.cancelRequested;
    this.notify();
    const mediaType: string = mediaTypeFromName(fileName);
    if (!isSupportedMediaFile(fileName)) {
      job.state = 'skipped'; job.detailKey = 'unsupported'; this.state.skipped++; this.notify(); return false;
    }
    let sourceFile: fs.File | undefined = undefined;
    let destFile: fs.File | undefined = undefined;
    let partPath: string = '';
    let destPath: string = '';
    let promoted: boolean = false;
    let committed: boolean = false;
    try {
      let size: number = 0;
      let mtime: number = 0;
      try {
        const st: fs.Stat = await fs.stat(uri);
        if (st.isDirectory()) {
          job.state = 'skipped'; job.detailKey = 'folderSkipped'; this.state.skipped++; this.notify(); return false;
        }
        size = st.size; mtime = st.mtime;
      } catch (_statErr) {}
      const dup: MediaEntry | undefined = size > 0 ? this.repo.findDuplicate(fileName, size, uri) : undefined;
      if (dup !== undefined) {
        job.mediaId = dup.id; this.state.currentMediaId = dup.id;
        if (!dup.missing) { job.state = 'skipped'; job.detailKey = 'duplicate'; this.state.skipped++; return false; }
      }
      let free: number = -1;
      try { free = await statfs.getFreeSize(this.repo.mediaDirPath()); } catch (_err) {}
      if (free < size + FREE_SPACE_RESERVE) {
        job.state = 'failed'; job.detailKey = 'space'; this.state.failed++; this.notify(); return false;
      }
      const id: string = 'm' + util.generateRandomUUID(false);
      const destDir: string = this.repo.mediaDirPath() + '/' + nowMonthFolder();
      try { if (!(await fs.access(destDir))) { await fs.mkdir(destDir, true); } } catch (_err) {}
      destPath = destDir + '/' + id + '_' + sanitizeBaseName(fileName);
      partPath = destPath + '.part';
      if (!isActive()) { throw new ImportCancelledError(); }
      sourceFile = await fs.open(uri, fs.OpenMode.READ_ONLY);
      destFile = await fs.open(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      job.state = 'copying'; job.progress = 0; this.notify();
      const copied: number = await this.copyStream(sourceFile.fd, destFile.fd, size, job, isActive);
      await fs.fsync(destFile.fd);
      await fs.close(destFile); destFile = undefined;
      await fs.close(sourceFile); sourceFile = undefined;
      if (!isActive()) { throw new ImportCancelledError(); }
      if ((size > 0 && copied !== size) || copied <= 0) { throw new Error('invalid copied size'); }
      await fs.rename(partPath, destPath);
      promoted = true;
      const entry: MediaEntry = new MediaEntry();
      entry.id = id; entry.fileName = fileName; entry.title = stripExtension(fileName);
      entry.sandboxPath = destPath; entry.sourceUri = uri; entry.mediaType = mediaType;
      entry.size = size > 0 ? size : copied; entry.mtime = mtime; entry.dateAdded = Date.now();
      entry.fingerprint = await fingerprintFor(fileName, entry.size, mtime, uri);
      entry.metadataState = mediaType === MediaType.SUBTITLE ? 1 : 0;
      committed = await this.commitCopy(entry, job, isActive);
      return committed;
    } catch (err) {
      let key: string = 'copy';
      let code: number = 0;
      if (err instanceof ImportCancelledError || !isActive()) { key = 'cancelled'; job.state = 'cancelled'; }
      else if (err instanceof Error) {
        code = (err as BusinessError).code ?? 0; key = importFailureKey(code); job.state = 'failed';
        hilog.warn(DOMAIN, TAG, 'import failed code=%{public}d', code);
      } else { job.state = 'failed'; }
      job.detailKey = key; job.detailCode = code;
      if (job.state === 'failed') { this.state.failed++; }
      return false;
    } finally {
      if (sourceFile !== undefined) { await fs.close(sourceFile).catch((): void => {}); }
      if (destFile !== undefined) { await fs.close(destFile).catch((): void => {}); }
      if (!committed && (promoted ? destPath : partPath).length > 0) {
        const p: string = promoted ? destPath : partPath;
        try { if (await fs.access(p)) { await fs.unlink(p); } } catch (_err) {}
      }
      this.notify();
    }
  }

  private async commitCopy(entry: MediaEntry, job: ImportJobState, isActive: () => boolean): Promise<boolean> {
    const commit: ImportedEntryCommit = await this.repo.commitImportedEntry(entry, isActive);
    const saved: MediaEntry | undefined = commit.entry;
    if (saved === undefined) {
      if (commit.error === 'cancelled') { throw new ImportCancelledError(); }
      job.state = 'failed'; job.detailKey = 'save'; this.state.failed++; return false;
    }
    job.mediaId = saved.id; this.state.currentMediaId = saved.id;
    if (commit.duplicate) { job.state = 'skipped'; job.detailKey = 'duplicate'; this.state.skipped++; return false; }
    job.state = 'done'; job.progress = 100; job.detailKey = ''; this.state.done++;
    try { this.metadata.enqueue(saved); } catch (_err) {}
    return true;
  }

  private async copyStream(srcFd: number, dstFd: number, total: number, job: ImportJobState, isActive: () => boolean): Promise<number> {
    const buffer: ArrayBuffer = new ArrayBuffer(CHUNK_SIZE);
    let copied: number = 0;
    while (true) {
      if (!isActive()) { throw new ImportCancelledError(); }
      const read: number = await fs.read(srcFd, buffer);
      if (read <= 0) { break; }
      let written: number = 0;
      while (written < read) {
        const count: number = await fs.write(dstFd, written === 0 ? buffer : buffer.slice(written, read), { length: read - written });
        if (count <= 0) { throw new Error('write returned 0'); }
        written += count;
      }
      copied += read;
      const progress: number = total > 0 ? Math.min(99, Math.floor(copied * 100 / total)) : 50;
      if (progress !== job.progress) { job.progress = progress; this.state.currentProgress = progress; this.notify(); }
    }
    return copied;
  }

  private displayName(uri: string): string {
    try {
      const name: string = new fileUri.FileUri(uri).name;
      if (name.length > 0) { return decodeURIComponent(name); }
    } catch (_err) {}
    const tail: string = uri.substring(uri.lastIndexOf('/') + 1);
    try { return decodeURIComponent(tail); } catch (_err) { return tail; }
  }
}
