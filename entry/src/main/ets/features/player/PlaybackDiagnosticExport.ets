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

enum DiagnosticFormat { ZIP = 'zip', JSONL = 'jsonl' }
export enum PlaybackDiagnosticResult { SAVED, SAVED_JSONL, CANCELLED, RATE_LIMITED, FAILED }

export class PlaybackDiagnosticSaveGuard {
  readonly canPrepare: () => boolean; readonly onPickerOpening: () => void;
  readonly awaitCommit: () => Promise<boolean>; readonly canCommit: () => boolean;
  constructor(canPrepare: () => boolean, onPickerOpening: () => void,
    awaitCommit: () => Promise<boolean>, canCommit: () => boolean) {
    this.canPrepare = canPrepare; this.onPickerOpening = onPickerOpening;
    this.awaitCommit = awaitCommit; this.canCommit = canCommit;
  }
}

class DiagnosticManifest {
  readonly kind: string = 'manifest'; readonly schemaVersion: number = 1; readonly redactionVersion: number = 1;
  readonly scope: PlaybackDiagnosticScope; readonly format: DiagnosticFormat;
  readonly playbackEvents: number; readonly droppedPlaybackEvents: number; readonly files: string[];
  constructor(scope: PlaybackDiagnosticScope, format: DiagnosticFormat, capture: PlaybackDiagnosticCapture) {
    this.scope = scope; this.format = format;
    const detailed: boolean = scope === PlaybackDiagnosticScope.DETAILED;
    this.playbackEvents = detailed ? capture.eventCount : 0;
    this.droppedPlaybackEvents = detailed ? capture.droppedEvents : 0;
    this.files = format === DiagnosticFormat.ZIP ? [DIAGNOSTIC_MANIFEST, DIAGNOSTIC_DEVICE, DIAGNOSTIC_PLAYBACK] : [];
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

  static instance(): PlaybackDiagnosticExport { return PlaybackDiagnosticExport.shared; }
  onAppBackground(): void { this.backgroundSequence++; }
  onAppForeground(needsLock: boolean): void { if (needsLock) { this.lockedForegroundSequence++; } }
  backgroundTransitions(): number { return this.backgroundSequence; }
  lockedForegroundTransitions(): number { return this.lockedForegroundSequence; }

  async prune(cacheDir: string): Promise<void> {
    if (cacheDir.length === 0) { return; }
    const root: string = cacheDir + '/' + CACHE_FOLDER;
    const cutoff: number = Date.now() - CACHE_TTL_MS;
    try {
      for (const name of await fs.listFile(root)) {
        const m: RegExpExecArray | null = /^export-([0-9]{13})-[a-zA-Z0-9]{6}$/.exec(name);
        if (m !== null && Number(m[1]) <= cutoff) { try { await fs.rmdir(root + '/' + name); } catch (_) {} }
      }
    } catch (_) {}
  }

  async save(context: common.UIAbilityContext, capture: PlaybackDiagnosticCapture, scope: PlaybackDiagnosticScope,
    guard: PlaybackDiagnosticSaveGuard): Promise<PlaybackDiagnosticResult> {
    if (!guard.canPrepare()) { return PlaybackDiagnosticResult.CANCELLED; }
    if (scope !== PlaybackDiagnosticScope.BASIC && scope !== PlaybackDiagnosticScope.DETAILED) { return PlaybackDiagnosticResult.FAILED; }
    if (this.saving) { return PlaybackDiagnosticResult.RATE_LIMITED; }
    this.saving = true;
    let workDir: string | undefined;
    try {
      if (context.cacheDir.length === 0) { return PlaybackDiagnosticResult.FAILED; }
      const now: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
      while (this.attempts.length > 0 && now - this.attempts[0] >= EXPORT_WINDOW_MS) { this.attempts.shift(); }
      if (this.attempts.length >= MAX_EXPORT_ATTEMPTS) { return PlaybackDiagnosticResult.RATE_LIMITED; }
      this.attempts.push(now);
      const root: string = context.cacheDir + '/' + CACHE_FOLDER;
      await this.prune(context.cacheDir);
      try { await fs.mkdir(root, true); } catch (err) {
        if ((err as BusinessError).code !== FILE_EXISTS) { return PlaybackDiagnosticResult.FAILED; }
      }
      if (!guard.canPrepare()) { return PlaybackDiagnosticResult.CANCELLED; }
      workDir = await fs.mkdtemp(root + '/export-' + Date.now() + '-XXXXXX');
      const format: DiagnosticFormat = await this.prepare(workDir, capture, scope);
      if (!guard.canPrepare()) { return PlaybackDiagnosticResult.CANCELLED; }
      const name: string = 'hyplayer-playback-diagnostics.' + format;
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = [name];
      const deferCreation: boolean = deviceInfo.sdkApiVersion >= 23 && canIUse(FOLDER_SELECTION);
      if (deferCreation) { options.autoCreateEmptyFile = false; }
      guard.onPickerOpening();
      const uris: string[] = await new picker.DocumentViewPicker(context).save(options);
      if (uris.length === 0 || !(await guard.awaitCommit())) { return PlaybackDiagnosticResult.CANCELLED; }
      if (!(await this.copyToUserFile(workDir + '/' + name, uris[0], deferCreation, guard))) { return PlaybackDiagnosticResult.CANCELLED; }
      return format === DiagnosticFormat.ZIP ? PlaybackDiagnosticResult.SAVED : PlaybackDiagnosticResult.SAVED_JSONL;
    } catch (err) {
      hilog.warn(0, TAG, 'diagnostic export failed code=%{public}d', (err as BusinessError).code ?? -1);
      return PlaybackDiagnosticResult.FAILED;
    } finally {
      if (workDir !== undefined) { try { await fs.rmdir(workDir); } catch (_) {} }
      this.saving = false;
    }
  }

  private async prepare(dir: string, capture: PlaybackDiagnosticCapture, scope: PlaybackDiagnosticScope): Promise<DiagnosticFormat> {
    const device: string = JSON.stringify(new DiagnosticDevice());
    const playback: string = capture.playback(scope);
    const manifest: string = JSON.stringify(new DiagnosticManifest(scope, DiagnosticFormat.ZIP, capture));
    const enc: util.TextEncoder = new util.TextEncoder();
    const body: Uint8Array[] = [enc.encodeInto(manifest), enc.encodeInto(device), enc.encodeInto(playback)];
    if (body[0].byteLength + body[1].byteLength + body[2].byteLength > MAX_BYTES) { throw new Error('Diagnostic export exceeds the size limit'); }
    if (canIUse(ZIP_CAPABILITY)) {
      const files: string[] = [dir + '/' + DIAGNOSTIC_MANIFEST, dir + '/' + DIAGNOSTIC_DEVICE, dir + '/' + DIAGNOSTIC_PLAYBACK];
      for (let i = 0; i < files.length; i++) { await this.writeFile(files[i], body[i]); }
      try {
        const zip: string = dir + '/hyplayer-playback-diagnostics.zip';
        await zlib.compressFiles(files, zip, { level: zlib.CompressLevel.COMPRESS_LEVEL_BEST_SPEED });
        const st: fs.Stat = await fs.stat(zip);
        if (st.size > 0 && st.size <= MAX_BYTES) { return DiagnosticFormat.ZIP; }
      } catch (_) {}
    }
    const jsonl: Uint8Array = enc.encodeInto(JSON.stringify(new DiagnosticManifest(scope, DiagnosticFormat.JSONL, capture)) + '\n' + device + '\n' + playback);
    if (jsonl.byteLength > MAX_BYTES) { throw new Error('Diagnostic export exceeds the size limit'); }
    await this.writeFile(dir + '/hyplayer-playback-diagnostics.jsonl', jsonl);
    return DiagnosticFormat.JSONL;
  }

  private async writeFile(path: string, bytes: Uint8Array): Promise<void> {
    const file: fs.File = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      const data: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      if (await fs.write(file.fd, data) !== bytes.byteLength) { throw new Error('Incomplete diagnostic file'); }
    } finally { await fs.close(file); }
  }

  private async copyToUserFile(source: string, uri: string, deferCreation: boolean, guard: PlaybackDiagnosticSaveGuard): Promise<boolean> {
    if (!guard.canCommit()) { return false; }
    let file: fs.File;
    let openedForCreation: boolean = false;
    try {
      file = await fs.open(uri, fs.OpenMode.READ_WRITE);
    } catch (err) {
      if (!guard.canCommit()) { return false; }
      const code: number = (err as BusinessError).code ?? -1;
      if (!deferCreation || code !== FILE_NOT_FOUND) { throw new Error('Could not open diagnostic destination'); }
      try { file = fs.openSync(uri, fs.OpenMode.READ_WRITE); }
      catch (openErr) {
        if ((openErr as BusinessError).code !== FILE_NOT_FOUND) { throw new Error('Could not recheck diagnostic destination'); }
        file = fs.openSync(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        openedForCreation = true;
      }
    }
    let restoreEmpty: boolean = false;
    try {
      try { const st: fs.Stat = fs.statSync(file.fd); restoreEmpty = openedForCreation && st.isFile() && st.size === 0; } catch (_) {}
      if (!guard.canCommit()) { return false; }
      await fs.copyFile(source, file.fd);
      await fs.fsync(file.fd);
      return true;
    } catch (err) {
      if (restoreEmpty && guard.canCommit()) { try { fs.truncateSync(file.fd, 0); } catch (_) {} }
      hilog.warn(0, TAG, 'diagnostic destination write failed code=%{public}d', (err as BusinessError).code ?? -1);
      throw new Error('Could not write diagnostic report');
    } finally { await fs.close(file); }
  }
}
