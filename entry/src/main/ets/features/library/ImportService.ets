import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, ListFileOptions, fileShare, fileUri, picker, statfs } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { DEBUG_DIAGNOSTICS_ENABLED } from '../../core/DebugBuild';
import {
  ImportedEntryCommit, LibraryRepository, MediaEntry, MediaType, PlaylistImportCommit
} from '../../data/LibraryRepository';
import { fingerprintFor } from './MediaFingerprint';
import { MetadataService } from './MetadataService';
import { PlaylistLocalFile } from './PlaylistMediaFolder';
import {
  extensionOf,
  isSupportedMediaFile,
  mediaTypeFromName,
  nowMonthFolder,
  sanitizeBaseName,
  stripExtension
} from './Formatters';

const DOMAIN: number = 0x0000;
const TAG: string = 'ImportService';
const CHUNK_SIZE: number = 1024 * 1024;
const FREE_SPACE_RESERVE: number = 100 * 1024 * 1024;
const MAX_FOLDER_FILES: number = 300;
const MAX_FOLDER_DEPTH: number = 8;

export class ImportJobState {
  id: string = '';
  mediaId: string = '';
  name: string = '';
  state: string = 'queued';
  progress: number = 0;
  detailKey: string = '';
  detailCode: number = 0;
}

export class ImportSnapshot {
  active: boolean = false;
  total: number = 0;
  done: number = 0;
  failed: number = 0;
  skipped: number = 0;
  cancelRequested: boolean = false;
  currentMediaId: string = '';
  currentName: string = '';
  currentProgress: number = 0;
  errorKey: string = '';
  errorCode: number = 0;
}

export type ImportListener = () => void;

class ImportCancelledError extends Error {
  constructor() {
    super('import cancelled');
    this.name = 'ImportCancelledError';
  }
}

function importFailureKey(code: number): string {
  if (code === 201 || code === 13900001 || code === 13900012) {
    return 'permission';
  }
  return 'copy';
}

function cloneJob(job: ImportJobState): ImportJobState {
  const copy: ImportJobState = new ImportJobState();
  copy.id = job.id;
  copy.mediaId = job.mediaId;
  copy.name = job.name;
  copy.state = job.state;
  copy.progress = job.progress;
  copy.detailKey = job.detailKey;
  copy.detailCode = job.detailCode;
  return copy;
}

/**
 * Picker -> sandbox copy pipeline. Files are copied into filesDir/media with a
 * .part temp file. The sandbox copy is the playback source after the library
 * commit. Failed or cancelled imports remove the copy they created.
 */
export class ImportService {
  private static instanceValue: ImportService | undefined = undefined;

  static instance(): ImportService {
    if (ImportService.instanceValue === undefined) {
      ImportService.instanceValue = new ImportService();
    }
    return ImportService.instanceValue;
  }

  private context: common.UIAbilityContext | undefined = undefined;
  private repo: LibraryRepository = LibraryRepository.instance();
  private metadata: MetadataService = MetadataService.instance();
  private jobsValue: ImportJobState[] = [];
  private state: ImportSnapshot = new ImportSnapshot();
  private listeners: ImportListener[] = [];
  private cancelRequested: boolean = false;

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  addListener(listener: ImportListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: ImportListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  snapshot(): ImportSnapshot {
    const copy: ImportSnapshot = new ImportSnapshot();
    copy.active = this.state.active;
    copy.total = this.state.total;
    copy.done = this.state.done;
    copy.failed = this.state.failed;
    copy.skipped = this.state.skipped;
    copy.cancelRequested = this.state.cancelRequested;
    copy.currentMediaId = this.state.currentMediaId;
    copy.currentName = this.state.currentName;
    copy.currentProgress = this.state.currentProgress;
    copy.errorKey = this.state.errorKey;
    copy.errorCode = this.state.errorCode;
    return copy;
  }

  jobs(): ImportJobState[] {
    const result: ImportJobState[] = [];
    for (let i = 0; i < this.jobsValue.length; i++) {
      result.push(cloneJob(this.jobsValue[i]));
    }
    return result;
  }

  isActive(): boolean {
    return this.state.active;
  }

  private notify(): void {
    const listeners: ImportListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'import listener failed');
      }
    }
  }

  private resetBatch(total: number): void {
    this.state = new ImportSnapshot();
    this.state.active = true;
    this.state.total = total;
    this.jobsValue = [];
    this.cancelRequested = false;
    this.notify();
  }

  private finishBatch(): void {
    this.state.active = false;
    this.state.currentMediaId = '';
    this.state.currentName = '';
    this.state.currentProgress = 0;
    this.cancelRequested = false;
    this.notify();
  }

  cancel(): void {
    if (!this.state.active) {
      return;
    }
    this.cancelRequested = true;
    this.state.cancelRequested = true;
    this.notify();
  }

  private pushJob(name: string): ImportJobState {
    const job: ImportJobState = new ImportJobState();
    job.id = 'j' + Date.now().toString(36) + Math.floor(Math.random() * 1000).toString(36);
    job.name = name;
    job.state = 'queued';
    this.jobsValue.push(job);
    if (this.jobsValue.length > 80) {
      this.jobsValue.shift();
    }
    return job;
  }

  private failBatch(key: string, code: number): void {
    this.state.errorKey = key;
    this.state.errorCode = code;
    this.finishBatch();
  }

  /** Document picker: FILE mode or FOLDER mode (folder contents are copied flat). */
  async pickDocuments(folderMode: boolean): Promise<void> {
    if (this.state.active) {
      return;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      this.failBatch('picker', 0);
      return;
    }
    try {
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = folderMode ? 1 : 100;
      options.selectMode = folderMode ? picker.DocumentSelectMode.FOLDER : picker.DocumentSelectMode.FILE;
      if (!folderMode) {
        options.fileSuffixFilters = [
          '视频|.mp4,.mkv,.mov,.ts,.m4v,.webm,.avi',
          '音频|.mp3,.flac,.m4a,.aac,.wav,.ogg,.opus',
          '字幕|.srt,.ass,.ssa,.vtt,.smi,.sub,.ttml'
        ];
      }
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      if (folderMode) {
        await this.importFolderUris(uris);
      } else {
        await this.importUris(uris);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'document picker failed code=%{public}d', e.code);
      if (e.code === 13900012 || e.code === 201) {
        this.failBatch('permission', e.code);
      } else {
        this.failBatch('picker', e.code);
      }
    }
  }

  async pickPhotos(): Promise<void> {
    if (this.state.active) {
      return;
    }
    try {
      const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE;
      options.maxSelectNumber = 50;
      options.isOriginalSupported = true;
      const result: photoAccessHelper.PhotoSelectResult = await photoPicker.select(options);
      if (result.photoUris.length === 0) {
        return;
      }
      await this.importUris(result.photoUris);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'photo picker failed code=%{public}d', e.code);
      this.failBatch(e.code === 201 || e.code === 13900012 ? 'permission' : 'photoPicker', e.code);
    }
  }

  async pickAudio(): Promise<void> {
    if (this.state.active) {
      return;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      this.failBatch('picker', 0);
      return;
    }
    try {
      const audioPicker: picker.AudioViewPicker = new picker.AudioViewPicker(context);
      const options: picker.AudioSelectOptions = new picker.AudioSelectOptions();
      options.maxSelectNumber = 50;
      const uris: string[] = await audioPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      await this.importUris(uris);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'audio picker failed code=%{public}d', e.code);
      this.failBatch(e.code === 201 || e.code === 13900012 ? 'permission' : 'picker', e.code);
    }
  }

  private async importFolderUris(uris: string[]): Promise<void> {
    const files: string[] = [];
    for (let i = 0; i < uris.length; i++) {
      const root: string = uris[i];
      await this.persistPermission(root);
      try {
        await this.collectFolder(root, 0, files);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'folder listing failed code=%{public}d', e.code);
        this.resetBatch(1);
        const job: ImportJobState = this.pushJob(root);
        job.state = 'failed';
        job.detailKey = 'folder';
        job.detailCode = e.code;
        this.state.failed = 1;
        this.finishBatch();
        return;
      }
    }
    if (files.length === 0) {
      this.resetBatch(1);
      const job: ImportJobState = this.pushJob('');
      job.state = 'skipped';
      job.detailKey = 'folderEmpty';
      this.state.skipped = 1;
      this.finishBatch();
      return;
    }
    await this.importUris(files);
  }

  private async collectFolder(root: string, depth: number, output: string[]): Promise<void> {
    if (depth > MAX_FOLDER_DEPTH || output.length >= MAX_FOLDER_FILES) {
      return;
    }
    const base: string = this.directoryUri(root);
    const listOptions: ListFileOptions = { listNum: 500 };
    const names: string[] = await fs.listFile(root, listOptions);
    for (let i = 0; i < names.length && output.length < MAX_FOLDER_FILES; i++) {
      const name: string = names[i];
      const encoded: string = base + encodeURIComponent(name);
      const raw: string = base + name;
      let childUri: string = encoded;
      let info: fs.Stat | undefined = undefined;
      try {
        info = await fs.stat(encoded);
      } catch (err) {
        try {
          info = await fs.stat(raw);
          childUri = raw;
        } catch (rawErr) {
          hilog.warn(DOMAIN, TAG, 'folder child stat failed');
        }
      }
      if (info === undefined) {
        continue;
      }
      if (info.isDirectory()) {
        await this.collectFolder(childUri, depth + 1, output);
      } else if (info.isFile() && isSupportedMediaFile(name)) {
        output.push(childUri);
      }
    }
  }

  private directoryUri(uri: string): string {
    try {
      const full: string = new fileUri.FileUri(uri).getFullDirectoryUri();
      if (full.endsWith('/')) {
        return full;
      }
      return full + '/';
    } catch (err) {
      return uri.endsWith('/') ? uri : uri + '/';
    }
  }

  private async persistPermission(uri: string): Promise<boolean> {
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      await fileShare.persistPermission([policy]);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      // 201 = permission not declared; 13900001/13900042/PolicyErrorCode may
      // mean this URI cannot be persisted. The sandbox copy still works.
      hilog.info(DOMAIN, TAG, 'persistPermission skipped code=%{public}d', e.code);
      return false;
    }
  }

  /** L-18: import already-downloaded sandbox files (Wi-Fi inbox). */
  async importPaths(paths: string[]): Promise<string[]> {
    if (paths.length === 0 || this.state.active) {
      return [];
    }
    return this.importUris(paths);
  }

  private async importUris(uris: string[]): Promise<string[]> {
    const imported: string[] = [];
    if (this.state.active) {
      return imported;
    }
    this.resetBatch(uris.length);
    try {
      for (let i = 0; i < uris.length; i++) {
        if (this.cancelRequested) {
          const cancelledJob: ImportJobState = this.pushJob(this.displayName(uris[i]));
          cancelledJob.state = 'cancelled';
          cancelledJob.detailKey = 'cancelled';
          continue;
        }
        this.state.currentMediaId = '';
        this.state.currentName = this.displayName(uris[i]);
        this.state.currentProgress = 0;
        const ok: boolean = await this.importOne(uris[i]);
        if (ok) {
          imported.push(uris[i]);
        }
      }
    } finally {
      this.finishBatch();
    }
    return imported;
  }

  async commitPlaylistFiles(name: string, sources: (PlaylistLocalFile | string)[], isOpen: () => boolean,
    onProgress: (processed: number) => void, onCommit: () => void): Promise<PlaylistImportCommit> {
    const failure: PlaylistImportCommit = new PlaylistImportCommit();
    if (this.state.active) {
      failure.error = 'copyBusy';
      return failure;
    }
    if (!isOpen()) {
      failure.error = 'cancelled';
      return failure;
    }
    const ids: string[] = [];
    this.resetBatch(sources.filter((source: PlaylistLocalFile | string): boolean => typeof source !== 'string').length);
    const isActive = (): boolean => isOpen() && !this.cancelRequested;
    try {
      for (let index: number = 0; index < sources.length && isActive(); index++) {
        const source: PlaylistLocalFile | string = sources[index];
        if (typeof source === 'string') {
          ids.push(source);
        } else {
          const job: ImportJobState = new ImportJobState();
          this.state.currentProgress = 0;
          await this.importOne(source.uri, source, isOpen, job);
          const entry: MediaEntry | undefined = job.mediaId.length > 0 ? this.repo.findEntry(job.mediaId) : undefined;
          if (entry !== undefined && this.repo.canImportPlaylistEntry(entry) &&
            (job.state === 'done' || job.detailKey === 'duplicate')) {
            ids.push(entry.id);
          } else {
            failure.copyFailures++;
          }
        }
        if (isActive()) {
          onProgress(index + 1);
        }
      }
      if (!isActive() || ids.length === 0) {
        failure.error = isActive() ? 'copy' : 'cancelled';
        return failure;
      }
      onCommit();
      const result: PlaylistImportCommit = await this.repo.commitImportedPlaylist(name, ids, isActive);
      result.copyFailures = failure.copyFailures;
      return result;
    } finally {
      this.finishBatch();
    }
  }

  private async importOne(uri: string, playlistSource?: PlaylistLocalFile, isOpen?: () => boolean,
    existingJob?: ImportJobState): Promise<boolean> {
    const fileName: string = playlistSource?.name ?? this.displayName(uri);
    const job: ImportJobState = existingJob ?? this.pushJob(fileName);
    const isActive = (): boolean => !this.cancelRequested && (isOpen === undefined || isOpen());
    this.notify();
    const mediaType: string = mediaTypeFromName(fileName);
    if (!isSupportedMediaFile(fileName)) {
      job.state = 'skipped';
      job.detailKey = 'unsupported';
      this.state.skipped++;
      this.notify();
      return false;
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
      if (playlistSource !== undefined) {
        sourceFile = await playlistSource.open(isActive);
        const sourceStat: fs.Stat = await fs.stat(sourceFile.fd);
        if (!playlistSource.matches(sourceStat)) {
          throw new Error('playlist source changed');
        }
        size = sourceStat.size;
        mtime = sourceStat.mtime;
      } else {
        try {
          const sourceStat: fs.Stat = await fs.stat(uri);
          if (sourceStat.isDirectory()) {
            job.state = 'skipped';
            job.detailKey = 'folderSkipped';
            this.state.skipped++;
            this.notify();
            return false;
          }
          size = sourceStat.size;
          mtime = sourceStat.mtime;
        } catch (statErr) {
          const e: BusinessError = statErr as BusinessError;
          hilog.info(DOMAIN, TAG, 'source stat unavailable code=%{public}d, copy will verify', e.code);
        }
      }
      const duplicate: MediaEntry | undefined = playlistSource === undefined ?
        (size > 0 ? this.repo.findDuplicate(fileName, size, uri) : undefined) :
        this.repo.findPlaylistMediaDuplicate(uri, size, mtime);
      if (duplicate !== undefined) {
        if (playlistSource !== undefined && duplicate.privateItem) {
          throw new Error('playlist source unavailable');
        }
        this.linkJobToMedia(job, duplicate, playlistSource === undefined);
        if (!duplicate.missing) {
          this.skipDuplicate(job);
          return false;
        }
      }
      const free: number = await this.freeSpace();
      if (free > 0 && free < size + FREE_SPACE_RESERVE) {
        job.state = 'failed';
        job.detailKey = 'space';
        this.state.failed++;
        this.notify();
        return false;
      }
      const id: string = this.newId();
      const destDir: string = this.repo.mediaDirPath() + '/' + nowMonthFolder();
      await this.ensureDir(destDir);
      destPath = destDir + '/' + id + '_' + sanitizeBaseName(fileName);
      partPath = destPath + '.part';
      if (!isActive()) {
        throw new ImportCancelledError();
      }
      if (sourceFile === undefined) {
        sourceFile = await fs.open(uri, fs.OpenMode.READ_ONLY);
      }
      destFile = await fs.open(partPath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      job.state = 'copying';
      job.progress = 0;
      this.notify();
      const copied: number = await this.copyStream(sourceFile.fd, destFile.fd, size, job, isActive,
        playlistSource !== undefined);
      if (playlistSource !== undefined && !playlistSource.matches(await fs.stat(sourceFile.fd))) {
        throw new Error('playlist source changed');
      }
      await fs.fsync(destFile.fd);
      await fs.close(destFile);
      destFile = undefined;
      await fs.close(sourceFile);
      sourceFile = undefined;
      if (!isActive()) {
        throw new ImportCancelledError();
      }
      if (size > 0 && copied !== size) {
        throw new Error('size mismatch copied=' + copied + ' expected=' + size);
      }
      if (copied <= 0) {
        throw new Error('empty media file');
      }
      await fs.rename(partPath, destPath);
      promoted = true;
      const entry: MediaEntry = new MediaEntry();
      entry.id = id;
      entry.fileName = fileName;
      entry.title = stripExtension(fileName);
      entry.sandboxPath = destPath;
      entry.sourceUri = uri;
      entry.mediaType = mediaType;
      entry.size = size > 0 ? size : copied;
      entry.mtime = mtime;
      entry.dateAdded = Date.now();
      entry.fingerprint = await fingerprintFor(fileName, entry.size, mtime, uri);
      entry.sourcePersisted = playlistSource === undefined && await this.persistPermission(uri);
      entry.metadataState = 0;
      if (mediaType === MediaType.SUBTITLE) {
        entry.metadataState = 1;
      }
      committed = await this.commitCopy(entry, job, playlistSource !== undefined, isActive);
      return committed;
    } catch (err) {
      let key: string = 'copy';
      let code: number = 0;
      if (err instanceof ImportCancelledError || !isActive()) {
        key = 'cancelled';
        job.state = 'cancelled';
      } else if (err instanceof Error) {
        const business: BusinessError = err as BusinessError;
        code = business.code !== undefined ? business.code : 0;
        key = importFailureKey(code);
        job.state = 'failed';
        hilog.warn(DOMAIN, TAG, 'import failed code=%{public}d', code);
      } else {
        job.state = 'failed';
      }
      job.detailKey = key;
      job.detailCode = code;
      if (job.state === 'failed') {
        this.state.failed++;
      }
      return false;
    } finally {
      try {
        if (sourceFile !== undefined) {
          await fs.close(sourceFile);
        }
      } catch (closeErr) {
        hilog.warn(DOMAIN, TAG, 'source close failed');
      }
      try {
        if (destFile !== undefined) {
          await fs.close(destFile);
        }
      } catch (closeErr) {
        hilog.warn(DOMAIN, TAG, 'dest close failed');
      }
      if (!committed) {
        await this.cleanupCopy(promoted ? destPath : partPath);
      }
      this.notify();
    }
  }

  private linkJobToMedia(job: ImportJobState, entry: MediaEntry, publish: boolean = true): void {
    job.mediaId = entry.id;
    if (publish) {
      this.state.currentMediaId = entry.id;
    }
  }

  private skipDuplicate(job: ImportJobState): void {
    job.state = 'skipped';
    job.detailKey = 'duplicate';
    this.state.skipped++;
  }

  private async commitCopy(entry: MediaEntry, job: ImportJobState, playlistSource: boolean,
    isActive: () => boolean): Promise<boolean> {
    const commit: ImportedEntryCommit = playlistSource ? await this.repo.commitPlaylistMediaEntry(entry, isActive) :
      await this.repo.commitImportedEntry(entry, isActive);
    const saved: MediaEntry | undefined = commit.entry;
    if (saved === undefined) {
      if (commit.error === 'cancelled') {
        throw new ImportCancelledError();
      }
      job.state = 'failed';
      job.detailKey = 'save';
      this.state.failed++;
      return false;
    }
    this.linkJobToMedia(job, saved, !playlistSource);
    if (commit.duplicate) {
      this.skipDuplicate(job);
      return false;
    }
    job.state = 'done';
    job.progress = 100;
    job.detailKey = '';
    this.state.done++;
    try {
      this.metadata.enqueue(saved);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'import metadata scheduling failed');
    }
    return true;
  }

  private async copyStream(sourceFd: number, destFd: number, total: number,
    job: ImportJobState, isActive: () => boolean = (): boolean => !this.cancelRequested,
    enforceSize: boolean = false): Promise<number> {
    const buffer: ArrayBuffer = new ArrayBuffer(CHUNK_SIZE);
    let copied: number = 0;
    while (true) {
      if (!isActive()) {
        throw new ImportCancelledError();
      }
      const read: number = await fs.read(sourceFd, buffer);
      if (read <= 0) {
        break;
      }
      if (enforceSize && copied + read > total) {
        throw new Error('playlist source size changed');
      }
      const chunk: ArrayBuffer = buffer.slice(0, read);
      let written: number = 0;
      while (written < read) {
        const part: ArrayBuffer = chunk.slice(written);
        const count: number = await fs.write(destFd, part);
        if (count <= 0) {
          throw new Error('write returned 0');
        }
        written += count;
      }
      copied += read;
      const progress: number = total > 0 ? Math.min(99, Math.floor(copied * 100 / total)) : 50;
      if (progress !== job.progress) {
        job.progress = progress;
        this.state.currentProgress = progress;
        this.notify();
      }
    }
    return copied;
  }

  private async cleanupCopy(path: string): Promise<void> {
    if (path.length === 0) {
      return;
    }
    try {
      const exists: boolean = await fs.access(path);
      if (exists) {
        await fs.unlink(path);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'import copy cleanup failed');
    }
  }

  private async freeSpace(): Promise<number> {
    try {
      return await statfs.getFreeSize(this.repo.mediaDirPath());
    } catch (err) {
      return -1;
    }
  }

  private async ensureDir(path: string): Promise<void> {
    try {
      const exists: boolean = await fs.access(path);
      if (!exists) {
        await fs.mkdir(path, true);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'ensure import dir failed');
    }
  }

  private newId(): string {
    return 'm' + util.generateRandomUUID(false);
  }

  private displayName(uri: string): string {
    try {
      const name: string = new fileUri.FileUri(uri).name;
      if (name.length > 0) {
        return decodeURIComponent(name);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'uri name parse failed');
    }
    const slash: number = uri.lastIndexOf('/');
    const tail: string = slash >= 0 ? uri.substring(slash + 1) : uri;
    try {
      return decodeURIComponent(tail);
    } catch (decodeErr) {
      return tail;
    }
  }

  /**
   * Test affordance permitted by the F4/F5 task when the system picker cannot
   * be automated: copy a packaged rawfile through the normal sandbox and
   * metadata path. The UI labels these buttons as "non-Picker sample" and they
   * are not a substitute for Document/Photo/Audio picker evidence.
   */
  async importRawfileSample(kind: string = 'video'): Promise<void> {
    if (!DEBUG_DIAGNOSTICS_ENABLED || this.state.active) {
      return;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      this.failBatch('picker', 0);
      return;
    }
    const audio: boolean = kind === 'audio';
    const rawName: string = audio ? 'sample_audio_90s.mp3' : 'sample_video_75s.mp4';
    const fileName: string = rawName;
    const sourceTag: string = 'rawfile:' + rawName;
    this.resetBatch(1);
    const job: ImportJobState = this.pushJob(fileName);
    let partPath: string = '';
    let destPath: string = '';
    let promoted: boolean = false;
    let committed: boolean = false;
    try {
      const content: Uint8Array = await context.resourceManager.getRawFileContent(rawName);
      const bytes: ArrayBuffer = content.buffer.slice(content.byteOffset, content.byteOffset + content.byteLength);
      const existing: MediaEntry | undefined = this.repo.findDuplicate(fileName, bytes.byteLength, sourceTag);
      if (existing !== undefined) {
        this.linkJobToMedia(job, existing);
        if (!existing.missing) {
          this.skipDuplicate(job);
          return;
        }
      }
      const id: string = this.newId();
      const destDir: string = this.repo.mediaDirPath() + '/' + nowMonthFolder();
      await this.ensureDir(destDir);
      destPath = destDir + '/' + id + '_' + fileName;
      partPath = destPath + '.part';
      const dst: fs.File = await fs.open(partPath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (await fs.write(dst.fd, bytes) !== bytes.byteLength) {
          throw new Error('sample write incomplete');
        }
        await fs.fsync(dst.fd);
      } finally {
        await fs.close(dst);
      }
      await fs.rename(partPath, destPath);
      promoted = true;
      const entry: MediaEntry = new MediaEntry();
      entry.id = id;
      entry.fileName = fileName;
      entry.title = audio ? '示例音频（非 Picker）' : '示例视频（非 Picker）';
      entry.sandboxPath = destPath;
      entry.sourceUri = sourceTag;
      entry.mediaType = audio ? MediaType.AUDIO : MediaType.VIDEO;
      entry.size = bytes.byteLength;
      entry.mtime = Date.now();
      entry.dateAdded = Date.now();
      entry.fingerprint = await fingerprintFor(fileName, entry.size, entry.mtime, sourceTag);
      entry.sourcePersisted = false;
      entry.metadataState = 0;
      committed = await this.commitCopy(entry, job, false, (): boolean => !this.cancelRequested);
      if (committed) {
        hilog.info(DOMAIN, TAG, 'sample import done kind=%{public}s bytes=%{public}d', kind, entry.size);
      }
    } catch (err) {
      if (err instanceof ImportCancelledError) {
        job.state = 'cancelled';
        job.detailKey = 'cancelled';
      } else {
        const e: BusinessError = err as BusinessError;
        job.state = 'failed';
        job.detailKey = importFailureKey(e.code !== undefined ? e.code : 0);
        job.detailCode = e.code !== undefined ? e.code : 0;
        this.state.failed = 1;
        hilog.error(DOMAIN, TAG, 'sample import failed code=%{public}d', e.code);
      }
    } finally {
      if (!committed) {
        await this.cleanupCopy(promoted ? destPath : partPath);
      }
      this.finishBatch();
    }
  }
}
