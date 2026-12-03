import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo, systemDateTime, zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import BuildProfile from 'entry/BuildProfile';
import { PlaybackDiagnosticCapture, PlaybackDiagnosticScope } from '../../core/metrics/PlaybackDiagnostics';

export const PLAYBACK_DIAGNOSTICS_PAGE: string = 'pages/PlaybackDiagnosticsPage';
export const DIAGNOSTIC_MANIFEST: string = 'manifest.json';
export const DIAGNOSTIC_DEVICE: string = 'device.json';
export const DIAGNOSTIC_PLAYBACK: string = 'playback.jsonl';

const TAG: string = 'PlaybackDiagnosticExport';
const CACHE_FOLDER: string = 'playback-diagnostics';
const CACHE_TTL_MS: number = 7 * 24 * 60 * 60 * 1000;
const EXPORT_WINDOW_MS: number = 60000;
const MAX_EXPORT_ATTEMPTS: number = 3;
const MAX_BYTES: number = 256 * 1024;
const FILE_NOT_FOUND: number = 13900002;
const FILE_EXISTS: number = 13900015;
const ZIP_CAPABILITY: string = 'SystemCapability.BundleManager.Zlib';
const FOLDER_SELECTION: string = 'SystemCapability.FileManagement.UserFileService.FolderSelection';

enum DiagnosticFormat {
  ZIP = 'zip',
  JSONL = 'jsonl'
}

export enum PlaybackDiagnosticResult {
  SAVED,
  SAVED_JSONL,
  CANCELLED,
  RATE_LIMITED,
  FAILED
}

export class PlaybackDiagnosticSaveGuard {
  readonly canPrepare: () => boolean;
  readonly onPickerOpening: () => void;
  readonly awaitCommit: () => Promise<boolean>;
  readonly canCommit: () => boolean;

  constructor(canPrepare: () => boolean, onPickerOpening: () => void,
    awaitCommit: () => Promise<boolean>, canCommit: () => boolean) {
    this.canPrepare = canPrepare;
    this.onPickerOpening = onPickerOpening;
    this.awaitCommit = awaitCommit;
    this.canCommit = canCommit;
  }
}

class DiagnosticManifest {
  readonly kind: string = 'manifest';
  readonly schemaVersion: number = 1;
  readonly redactionVersion: number = 1;
  readonly scope: PlaybackDiagnosticScope;
  readonly format: DiagnosticFormat;
  readonly playbackEvents: number;
  readonly droppedPlaybackEvents: number;
  readonly files: string[];

  constructor(scope: PlaybackDiagnosticScope, format: DiagnosticFormat, capture: PlaybackDiagnosticCapture) {
    this.scope = scope;
    this.format = format;
    const detailed: boolean = scope === PlaybackDiagnosticScope.DETAILED;
    this.playbackEvents = detailed ? capture.eventCount : 0;
    this.droppedPlaybackEvents = detailed ? capture.droppedEvents : 0;
    this.files = format === DiagnosticFormat.ZIP ?
      [DIAGNOSTIC_MANIFEST, DIAGNOSTIC_DEVICE, DIAGNOSTIC_PLAYBACK] : [];
  }
}

class DiagnosticDevice {
  readonly kind: string = 'device';
  readonly appVersionCode: number = BuildProfile.VERSION_CODE;
  readonly sdkApiLevel: number = deviceInfo.sdkApiVersion;
}

export class PlaybackDiagnosticExport {
  private static readonly shared: PlaybackDiagnosticExport = new PlaybackDiagnosticExport();
  private readonly attempts: number[] = [];
  private saving: boolean = false;
  private backgroundSequence: number = 0;
  private lockedForegroundSequence: number = 0;

  static instance(): PlaybackDiagnosticExport {
    return PlaybackDiagnosticExport.shared;
  }

  onAppBackground(): void {
    this.backgroundSequence++;
  }

  onAppForeground(needsLock: boolean): void {
    if (needsLock) {
      this.lockedForegroundSequence++;
    }
  }

  backgroundTransitions(): number {
    return this.backgroundSequence;
  }

  lockedForegroundTransitions(): number {
    return this.lockedForegroundSequence;
  }

  async prune(cacheDir: string): Promise<void> {
    if (cacheDir.length === 0) {
      return;
    }
    const root: string = this.cacheRoot(cacheDir);
    const cutoff: number = Date.now() - CACHE_TTL_MS;
    try {
      const names: string[] = await fs.listFile(root);
      for (let i = 0; i < names.length; i++) {
        const match: RegExpExecArray | null = /^export-([0-9]{13})-[a-zA-Z0-9]{6}$/.exec(names[i]);
        if (match !== null && Number(match[1]) <= cutoff) {
          await this.remove(root + '/' + names[i]);
        }
      }
    } catch (_) {
      // The cache directory is created on the first export.
    }
  }

  async save(context: common.UIAbilityContext, capture: PlaybackDiagnosticCapture, scope: PlaybackDiagnosticScope,
    guard: PlaybackDiagnosticSaveGuard): Promise<PlaybackDiagnosticResult> {
    if (!guard.canPrepare()) {
      return PlaybackDiagnosticResult.CANCELLED;
    }
    if (scope !== PlaybackDiagnosticScope.BASIC && scope !== PlaybackDiagnosticScope.DETAILED) {
      return PlaybackDiagnosticResult.FAILED;
    }
    if (this.saving) {
      return PlaybackDiagnosticResult.RATE_LIMITED;
    }
    this.saving = true;
    let workDir: string | undefined;
    try {
      if (context.cacheDir.length === 0) {
        return PlaybackDiagnosticResult.FAILED;
      }
      if (!this.reserveAttempt()) {
        return PlaybackDiagnosticResult.RATE_LIMITED;
      }
      const root: string = this.cacheRoot(context.cacheDir);
      await this.prune(context.cacheDir);
      try {
        await fs.mkdir(root, true);
      } catch (err) {
        if ((err as BusinessError).code !== FILE_EXISTS) {
          hilog.warn(0, TAG, 'diagnostic cache unavailable code=%{public}d', (err as BusinessError).code ?? -1);
          return PlaybackDiagnosticResult.FAILED;
        }
      }
      if (!guard.canPrepare()) {
        return PlaybackDiagnosticResult.CANCELLED;
      }
      workDir = await fs.mkdtemp(root + '/export-' + Date.now() + '-XXXXXX');
      const format: DiagnosticFormat = await this.prepare(workDir, capture, scope);
      if (!guard.canPrepare()) {
        return PlaybackDiagnosticResult.CANCELLED;
      }
      const name: string = 'hyplayer-playback-diagnostics.' + format;
      const dialog: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [name];
      const deferCreation: boolean = deviceInfo.sdkApiVersion >= 23 && canIUse(FOLDER_SELECTION);
      if (deferCreation) {
        options.autoCreateEmptyFile = false;
      }
      guard.onPickerOpening();
      const uris: string[] = await dialog.save(options);
      if (uris.length === 0 || !(await guard.awaitCommit())) {
        return PlaybackDiagnosticResult.CANCELLED;
      }
      if (!(await this.copyToUserFile(workDir + '/' + name, uris[0], deferCreation, guard))) {
        return PlaybackDiagnosticResult.CANCELLED;
      }
      return format === DiagnosticFormat.ZIP ? PlaybackDiagnosticResult.SAVED : PlaybackDiagnosticResult.SAVED_JSONL;
    } catch (err) {
      hilog.warn(0, TAG, 'diagnostic export failed code=%{public}d', (err as BusinessError).code ?? -1);
      return PlaybackDiagnosticResult.FAILED;
    } finally {
      if (workDir !== undefined) {
        await this.remove(workDir);
      }
      this.saving = false;
    }
  }

  private reserveAttempt(): boolean {
    const now: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
    while (this.attempts.length > 0 && now - this.attempts[0] >= EXPORT_WINDOW_MS) {
      this.attempts.shift();
    }
    if (this.attempts.length >= MAX_EXPORT_ATTEMPTS) {
      return false;
    }
    this.attempts.push(now);
    return true;
  }

  private async prepare(dir: string, capture: PlaybackDiagnosticCapture,
    scope: PlaybackDiagnosticScope): Promise<DiagnosticFormat> {
    const device: string = JSON.stringify(new DiagnosticDevice());
    const playback: string = capture.playback(scope);
    const manifest: string = JSON.stringify(new DiagnosticManifest(scope, DiagnosticFormat.ZIP, capture));
    const encoder: util.TextEncoder = new util.TextEncoder();
    const body: Uint8Array[] = [encoder.encodeInto(manifest), encoder.encodeInto(device), encoder.encodeInto(playback)];
    if (body[0].byteLength + body[1].byteLength + body[2].byteLength > MAX_BYTES) {
      throw new Error('Diagnostic export exceeds the size limit');
    }
    if (canIUse(ZIP_CAPABILITY)) {
      const files: string[] = [dir + '/' + DIAGNOSTIC_MANIFEST, dir + '/' + DIAGNOSTIC_DEVICE,
        dir + '/' + DIAGNOSTIC_PLAYBACK];
      for (let i = 0; i < files.length; i++) {
        await this.writeFile(files[i], body[i]);
      }
      try {
        const zip: string = dir + '/hyplayer-playback-diagnostics.zip';
        await zlib.compressFiles(files, zip, { level: zlib.CompressLevel.COMPRESS_LEVEL_BEST_SPEED });
        const stat: fs.Stat = await fs.stat(zip);
        if (stat.size > 0 && stat.size <= MAX_BYTES) {
          return DiagnosticFormat.ZIP;
        }
      } catch (_) {
        // The same records can be saved as JSON Lines if compression fails.
      }
    }
    const header: string = JSON.stringify(new DiagnosticManifest(scope, DiagnosticFormat.JSONL, capture));
    const jsonl: Uint8Array = encoder.encodeInto(header + '\n' + device + '\n' + playback);
    if (jsonl.byteLength > MAX_BYTES) {
      throw new Error('Diagnostic export exceeds the size limit');
    }
    await this.writeFile(dir + '/hyplayer-playback-diagnostics.jsonl', jsonl);
    return DiagnosticFormat.JSONL;
  }

  private async writeFile(path: string, bytes: Uint8Array): Promise<void> {
    const file: fs.File = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      const data: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      if (await fs.write(file.fd, data) !== bytes.byteLength) {
        throw new Error('Incomplete diagnostic file');
      }
    } finally {
      await fs.close(file);
    }
  }

  private async copyToUserFile(source: string, uri: string, deferCreation: boolean,
    guard: PlaybackDiagnosticSaveGuard): Promise<boolean> {
    if (!guard.canCommit()) {
      return false;
    }
    let file: fs.File;
    let openedForCreation: boolean = false;
    try {
      file = await fs.open(uri, fs.OpenMode.READ_WRITE);
    } catch (err) {
      if (!guard.canCommit()) {
        return false;
      }
      const code: number = (err as BusinessError).code ?? -1;
      if (!deferCreation || code !== FILE_NOT_FOUND) {
        hilog.warn(0, TAG, 'diagnostic destination open failed code=%{public}d', code);
        throw new Error('Could not open diagnostic destination');
      }
      // Recheck existence in the same turn as creation in case the destination appeared during the async open.
      try {
        file = fs.openSync(uri, fs.OpenMode.READ_WRITE);
      } catch (openError) {
        if ((openError as BusinessError).code !== FILE_NOT_FOUND) {
          throw new Error('Could not recheck diagnostic destination');
        }
        file = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        openedForCreation = true;
      }
    }
    let restoreEmpty: boolean = false;
    try {
      restoreEmpty = openedForCreation && this.isEmptyRegularFile(file.fd);
      if (!guard.canCommit()) {
        return false;
      }
      await fs.copyFile(source, file.fd);
      await fs.fsync(file.fd);
      return true;
    } catch (err) {
      if (restoreEmpty && guard.canCommit()) {
        try {
          fs.truncateSync(file.fd, 0);
        } catch (cleanupError) {
          hilog.warn(0, TAG, 'diagnostic rollback failed code=%{public}d', (cleanupError as BusinessError).code ?? -1);
        }
      }
      hilog.warn(0, TAG, 'diagnostic destination write failed code=%{public}d', (err as BusinessError).code ?? -1);
      throw new Error('Could not write diagnostic report');
    } finally {
      await fs.close(file);
    }
  }

  private isEmptyRegularFile(fd: number): boolean {
    try {
      const state: fs.Stat = fs.statSync(fd);
      return state.isFile() && state.size === 0;
    } catch (_) {
      return false;
    }
  }

  private cacheRoot(cacheDir: string): string {
    return cacheDir + '/' + CACHE_FOLDER;
  }

  private async remove(dir: string): Promise<void> {
    try {
      await fs.rmdir(dir);
    } catch (_) {
      // A later sweep can remove a cache directory that is still in use.
    }
  }
}
