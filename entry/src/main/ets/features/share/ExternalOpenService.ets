import { common, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ImportedEntryCommit, LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { SettingsRepository } from '../../data/SettingsRepository';
import {
  LibraryPlayback,
  PlaybackLaunchRequest,
  PlaybackQueueItem,
  PlaybackUrlSource
} from '../library/PlaybackHandoff';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from '../player/WindowPlaybackAdmission';
import { MetadataService } from '../library/MetadataService';
import { extensionOf, mediaTypeFromName, nowMonthFolder, sanitizeBaseName } from '../library/Formatters';
import { LockNavigator } from '../privacy/LockNavigator';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { AuthorizedHlsSelection } from './AuthorizedHlsSelection';
import { ExternalOpenParser } from './ExternalOpenParser';
import {
  ExternalOpenDecision,
  ExternalOpenError,
  ExternalOpenKind,
  ExternalOpenParseResult,
  ExternalOpenRequest
} from './ExternalOpenTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'ExternalOpen';
const CHUNK_SIZE: number = 1024 * 1024;
const MAX_QUEUE: number = 8;
const DEFERRED: string = 'deferred';

class QueuedOpen {
  request: ExternalOpenRequest;
  confirmed: boolean = false;
  networkDeferred: boolean = false;

  constructor(request: ExternalOpenRequest) {
    this.request = request;
  }
}

class LocalOpen {
  error: string;
  entry: MediaEntry | undefined;

  constructor(error: string, entry?: MediaEntry) {
    this.error = error;
    this.entry = entry;
  }
}

export class ExternalOpenService {
  private static instanceValue: ExternalOpenService | undefined = undefined;

  static instance(): ExternalOpenService {
    if (ExternalOpenService.instanceValue === undefined) {
      ExternalOpenService.instanceValue = new ExternalOpenService();
    }
    return ExternalOpenService.instanceValue;
  }

  private queue: QueuedOpen[] = [];
  private lastError: string = ExternalOpenError.NONE;
  private processing: boolean = false;
  private listener: (() => void) | undefined = undefined;
  private repo: LibraryRepository = LibraryRepository.instance();
  private lock: PrivacyLockService = PrivacyLockService.instance();
  private checkedHls: AuthorizedHlsSelection | undefined = undefined;

  setListener(listener: (() => void) | undefined): void {
    this.listener = listener;
  }

  onLifecycleChanged(): void {
    this.checkedHls?.contextCurrent();
    this.listener?.();
  }

  acceptWant(want: Want): void {
    const wantUri: string = typeof want.uri === 'string' ? want.uri : '';
    const parameters: Record<string, Object> | undefined = want.parameters;
    const parameterUrl: string = parameters !== undefined && typeof parameters['url'] === 'string' ?
      parameters['url'] as string : '';
    const parameterUri: string = parameters !== undefined && typeof parameters['uri'] === 'string' ?
      parameters['uri'] as string : '';
    if (wantUri.length === 0 && parameterUrl.length === 0 && parameterUri.length === 0) {
      return;
    }
    try {
      const result: ExternalOpenParseResult = ExternalOpenParser.parseWant(want);
      if (result.ok && result.request !== undefined) {
        if (this.queue.length >= MAX_QUEUE) {
          // The head may be visible in a confirmation or paused by the app lock.
          this.queue.splice(1, 1);
        }
        this.queue.push(new QueuedOpen(result.request));
        hilog.info(DOMAIN, TAG, 'external open queued kind=%{public}s', result.request.kind);
      } else {
        this.lastError = result.error.length > 0 ? result.error : ExternalOpenError.INVALID;
        hilog.info(DOMAIN, TAG, 'external open rejected reason=%{public}s', this.lastError);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'want parse failed code=%{public}d', e.code ?? 0);
      this.lastError = ExternalOpenError.INVALID;
    }
    this.listener?.();
  }

  canProcess(): boolean {
    return this.listener !== undefined && this.lock.foregroundSession() >= 0 && !LockNavigator.blocksExternalOpen();
  }

  takeError(): string {
    if (!this.canProcess()) {
      return ExternalOpenError.NONE;
    }
    const error: string = this.lastError;
    this.lastError = ExternalOpenError.NONE;
    return error;
  }

  async processPending(context: common.UIAbilityContext, uiContext: UIContext,
    confirm: (request: ExternalOpenRequest) => Promise<ExternalOpenDecision>): Promise<void> {
    if (this.processing) {
      return;
    }
    const listener: (() => void) | undefined = this.listener;
    this.processing = true;
    try {
      while (this.queue.length > 0 && this.canProcess() && listener === this.listener) {
        if (this.queue[0].networkDeferred && !PrivacyConsentService.instance().allowsNetwork()) {
          const readyIndex: number = this.queue.findIndex((open: QueuedOpen): boolean => !open.networkDeferred);
          if (readyIndex < 0) {
            break;
          }
          const ready: QueuedOpen = this.queue.splice(readyIndex, 1)[0];
          this.queue.unshift(ready);
        }
        const session: number = this.lock.foregroundSession();
        const active = (): boolean => this.canProcess() && session === this.lock.foregroundSession() &&
          listener === this.listener;
        const pending: QueuedOpen = this.queue[0];
        const error: string = await this.processOne(context, uiContext, pending, confirm, active);
        if (error === DEFERRED) {
          // A fast foreground return may occur while the old copy is unwinding.
          if (session !== this.lock.foregroundSession() || pending.networkDeferred) {
            continue;
          }
          break;
        }
        this.queue.shift();
        if (error !== ExternalOpenError.NONE) {
          this.lastError = error;
          hilog.warn(DOMAIN, TAG, 'external open failed reason=%{public}s', error);
        }
      }
    } finally {
      this.processing = false;
      if (listener !== this.listener) {
        this.listener?.();
      }
    }
  }

  private async processOne(context: common.UIAbilityContext, uiContext: UIContext, pending: QueuedOpen,
    confirm: (request: ExternalOpenRequest) => Promise<ExternalOpenDecision>,
    active: () => boolean): Promise<string> {
    const request: ExternalOpenRequest = pending.request;
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const network: boolean = request.kind === ExternalOpenKind.NETWORK;
    const epoch: number = consent.networkEpoch();
    if (network && epoch < 0) {
      return pending.networkDeferred ? DEFERRED : ExternalOpenError.NETWORK_DISABLED;
    }
    pending.networkDeferred = false;
    if (!pending.confirmed) {
      const decision: ExternalOpenDecision = await confirm(request);
      if (!active() || decision === ExternalOpenDecision.DEFER) {
        return DEFERRED;
      }
      if (decision === ExternalOpenDecision.CANCEL) {
        return ExternalOpenError.NONE;
      }
      if (decision === ExternalOpenDecision.FAILED) {
        return ExternalOpenError.ROUTE;
      }
      if (decision === ExternalOpenDecision.OPEN_HLS_VOD) {
        if (!network) {
          return ExternalOpenError.UNSUPPORTED_TYPE;
        }
        const checked: string = await this.routeCheckedHls(uiContext, request, epoch, active);
        pending.networkDeferred = checked === DEFERRED && !consent.isCurrent(epoch);
        return checked;
      }
      pending.confirmed = true;
    }
    if (network) {
      if (!consent.isCurrent(epoch)) {
        return ExternalOpenError.NETWORK_DISABLED;
      }
      const outcome: string = await this.routeNetwork(uiContext, request, active, (): boolean => consent.isCurrent(epoch));
      if (outcome === DEFERRED && !consent.isCurrent(epoch)) {
        pending.networkDeferred = true;
        pending.confirmed = false;
      }
      return outcome;
    }
    return this.openLocal(context, uiContext, pending, active);
  }

  private async openLocal(context: common.UIAbilityContext, uiContext: UIContext, pending: QueuedOpen,
    active: () => boolean): Promise<string> {
    const resolved: LocalOpen = await this.resolveLocal(context, pending.request, active);
    if (!active()) {
      return DEFERRED;
    }
    if (resolved.entry === undefined) {
      return resolved.error;
    }
    return this.handoffLocal(uiContext, resolved.entry, pending, active);
  }

  private async resolveLocal(context: common.UIAbilityContext, request: ExternalOpenRequest,
    active: () => boolean): Promise<LocalOpen> {
    const fileName: string = request.target;
    const mediaType: string = mediaTypeFromName(fileName);
    if (mediaType !== MediaType.VIDEO && mediaType !== MediaType.AUDIO) {
      return new LocalOpen(ExternalOpenError.UNSUPPORTED_TYPE);
    }

    let sourceFile: fs.File | undefined = undefined;
    let destFile: fs.File | undefined = undefined;
    let cleanupPath: string = '';
    try {
      await this.repo.init(context);
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      const stat: fs.Stat = await fs.stat(request.uri);
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      if (stat.isDirectory()) {
        return new LocalOpen(ExternalOpenError.UNSUPPORTED_TYPE);
      }
      if (stat.size <= 0) {
        return new LocalOpen(ExternalOpenError.INVALID);
      }
      const findMatch = (): MediaEntry | undefined => this.repo.findDuplicate(fileName, stat.size, request.uri);
      const duplicate: MediaEntry | undefined = findMatch();
      if (duplicate?.privateItem === true) {
        return new LocalOpen(ExternalOpenError.PRIVATE);
      }
      if (duplicate !== undefined && !duplicate.missing) {
        const exists: boolean = await fs.access(duplicate.sandboxPath);
        if (!active()) {
          return new LocalOpen(DEFERRED);
        }
        const current: MediaEntry | undefined = this.repo.findEntry(duplicate.id);
        if (current?.privateItem === true) {
          return new LocalOpen(ExternalOpenError.PRIVATE);
        }
        if (current !== undefined && current.sandboxPath === duplicate.sandboxPath && !current.missing) {
          if (exists) {
            return new LocalOpen(ExternalOpenError.NONE, current);
          }
          this.repo.markMissing(current.id, true);
        }
      }

      const id: string = 'x' + Date.now().toString(36) + Math.floor(Math.random() * 1000000).toString(36);
      const dir: string = this.repo.mediaDirPath() + '/' + nowMonthFolder();
      if (!(await fs.access(dir))) {
        try {
          await fs.mkdir(dir, true);
        } catch (err) {
          if (!(await fs.access(dir))) {
            throw err as Error;
          }
        }
      }
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      const destPath: string = dir + '/' + id + '_' + sanitizeBaseName(fileName);
      const partPath: string = destPath + '.part';
      sourceFile = await fs.open(request.uri, fs.OpenMode.READ_ONLY);
      destFile = await fs.open(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      cleanupPath = partPath;
      const copied: number = await ExternalOpenService.copyStream(sourceFile.fd, destFile.fd, active);
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      if (copied !== stat.size) {
        return new LocalOpen(ExternalOpenError.COPY);
      }
      await fs.fsync(destFile.fd);
      await fs.close(destFile);
      destFile = undefined;
      await fs.close(sourceFile);
      sourceFile = undefined;
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      await fs.rename(partPath, destPath);
      cleanupPath = destPath;
      if (!active()) {
        return new LocalOpen(DEFERRED);
      }
      if (findMatch()?.privateItem === true) {
        return new LocalOpen(ExternalOpenError.PRIVATE);
      }

      const created: MediaEntry = new MediaEntry();
      created.id = id;
      created.fileName = fileName;
      created.title = request.title.length > 0 ? request.title : ExternalOpenService.titleOf(fileName);
      created.sandboxPath = destPath;
      created.sourceUri = request.uri;
      created.mediaType = mediaType;
      created.size = stat.size;
      created.mtime = stat.mtime;
      created.dateAdded = Date.now();
      const committed: ImportedEntryCommit = await this.repo.commitImportedEntry(created,
        (): boolean => active() && findMatch()?.privateItem !== true);
      const entry: MediaEntry | undefined = committed.entry;
      if (entry === undefined) {
        if (committed.error === 'cancelled') {
          return new LocalOpen(!active() ? DEFERRED : ExternalOpenError.PRIVATE);
        }
        return new LocalOpen(ExternalOpenError.COPY);
      }
      if (!committed.duplicate) {
        cleanupPath = '';
        MetadataService.instance().enqueue(entry);
        hilog.info(DOMAIN, TAG, 'external file imported type=%{public}s bytes=%{public}d', mediaType, stat.size);
      }
      return new LocalOpen(ExternalOpenError.NONE, entry);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'external file import failed code=%{public}d', e.code ?? 0);
      if (e.code === 201 || e.code === 13900001 || e.code === 13900012) {
        return new LocalOpen(ExternalOpenError.PERMISSION);
      }
      return new LocalOpen(ExternalOpenError.COPY);
    } finally {
      await ExternalOpenService.closeFile(sourceFile);
      await ExternalOpenService.closeFile(destFile);
      if (cleanupPath.length > 0) {
        try {
          await fs.unlink(cleanupPath);
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'external import cleanup failed code=%{public}d', e.code);
        }
      }
    }
  }

  private async handoffLocal(uiContext: UIContext, entry: MediaEntry, pending: QueuedOpen,
    active: () => boolean): Promise<string> {
    const mayOpen = (): boolean => {
      const current: MediaEntry | undefined = this.repo.findEntry(entry.id);
      return current !== undefined && !current.privateItem && !current.missing &&
        current.sandboxPath === entry.sandboxPath;
    };
    if (!mayOpen()) {
      return this.repo.findEntry(entry.id)?.privateItem ? ExternalOpenError.PRIVATE : ExternalOpenError.COPY;
    }
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.defaultSpeed = SettingsRepository.instance().settings.defaultSpeed;
    let startupError: string = ExternalOpenError.NONE;
    let started: boolean = false;
    request.canStart = (): boolean => {
      if (startupError.length > 0) {
        return false;
      }
      if (started) {
        return active() && mayOpen();
      }
      if (!active()) {
        startupError = DEFERRED;
        this.requeueInterrupted(pending);
        return false;
      }
      if (!mayOpen()) {
        startupError = this.repo.findEntry(entry.id)?.privateItem ?
          ExternalOpenError.PRIVATE : ExternalOpenError.COPY;
        if (this.queue.indexOf(pending) < 0) {
          this.lastError = startupError;
          this.listener?.();
        }
        return false;
      }
      return true;
    };
    request.onStarted = (): void => {
      started = true;
      this.repo.markOpened(entry.id);
    };
    const item: PlaybackQueueItem = new PlaybackQueueItem();
    item.id = entry.id;
    item.title = entry.title;
    item.fileName = entry.fileName;
    item.path = entry.sandboxPath;
    item.durationMs = entry.durationMs;
    item.startPositionMs = pending.request.startMs;
    request.items.push(item);
    const error: string = await this.routeToPlayer(uiContext, request, active, mayOpen);
    if (startupError.length > 0) {
      return startupError;
    }
    if (error === ExternalOpenError.ROUTE && !mayOpen()) {
      return this.repo.findEntry(entry.id)?.privateItem ? ExternalOpenError.PRIVATE : ExternalOpenError.COPY;
    }
    return error;
  }

  private requeueInterrupted(pending: QueuedOpen): void {
    if (this.queue.indexOf(pending) >= 0) {
      return;
    }
    if (this.queue.length >= MAX_QUEUE) {
      this.queue.pop();
    }
    // A different request may already own the head of the draining queue.
    this.queue.splice(this.processing ? 1 : 0, 0, pending);
    this.listener?.();
  }

  private async routeNetwork(uiContext: UIContext, request: ExternalOpenRequest,
    active: () => boolean, networkAllowed: () => boolean): Promise<string> {
    const launch: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    const source: PlaybackUrlSource = new PlaybackUrlSource();
    source.url = request.uri;
    source.title = request.title;
    source.startPositionMs = request.startMs;
    source.hls = request.uri.toLowerCase().indexOf('.m3u8') >= 0;
    launch.urlSource = source;
    const result: string = await this.routeToPlayer(uiContext, launch, active, networkAllowed, true);
    return result === DEFERRED || networkAllowed() ? result : ExternalOpenError.NETWORK_DISABLED;
  }

  private async routeCheckedHls(uiContext: UIContext, request: ExternalOpenRequest, epoch: number,
    active: () => boolean): Promise<string> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    if (!consent.isCurrent(epoch)) {
      return ExternalOpenError.NETWORK_DISABLED;
    }
    const selection: AuthorizedHlsSelection | undefined =
      AuthorizedHlsSelection.confirm(request.uri, request.title, request.startMs, epoch);
    if (selection === undefined) {
      return ExternalOpenError.UNSUPPORTED_TYPE;
    }
    this.checkedHls?.retire();
    this.checkedHls = selection;
    selection.onRetired((): void => {
      if (this.checkedHls === selection) {
        this.checkedHls = undefined;
      }
    });
    const launch: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    launch.checkedHls = selection;
    const result: string = await this.routeToPlayer(uiContext, launch, active, (): boolean => selection.canHandoff(), true);
    if (result !== ExternalOpenError.NONE) {
      selection.retire();
    }
    return result === DEFERRED || consent.isCurrent(epoch) ? result : ExternalOpenError.NETWORK_DISABLED;
  }

  private async routeToPlayer(uiContext: UIContext, request: PlaybackLaunchRequest, active: () => boolean,
    canOpen: () => boolean = (): boolean => true, deferOnRevocation: boolean = false): Promise<string> {
    if (!active()) {
      return DEFERRED;
    }
    if (!canOpen()) {
      return ExternalOpenError.ROUTE;
    }
    const denied = (): string => !active() || (deferOnRevocation && !canOpen()) ?
      DEFERRED : ExternalOpenError.ROUTE;
    const admission: WindowPlaybackAdmission | undefined = WindowPlaybackAdmission.fromContext(uiContext);
    // A privacy lock must remain able to cover the window during a slow player release.
    const owner: WindowPlaybackOwner | undefined = await admission?.reserve((): boolean => active() && canOpen());
    if (admission === undefined || owner === undefined) {
      return denied();
    }
    if (!active() || !canOpen()) {
      admission.cancelReservation(owner);
      return denied();
    }
    if (!LockNavigator.beginExternalRoute()) {
      admission.cancelReservation(owner);
      return DEFERRED;
    }
    let routed: boolean = false;
    try {
      const navigation = uiContext.getRouter();
      const state = navigation.getState();
      if (state?.name === 'PrivacyLockPage') {
        return DEFERRED;
      }
      routed = await LibraryPlayback.routeReserved(admission, owner, request, { 'from': 'openwith' },
        (params: Record<string, Object>): Promise<void> => {
          if (state?.name === 'PlayerPage') {
            return navigation.replaceUrl({ url: 'pages/PlayerPage', params: params });
          }
          return navigation.pushUrl({ url: 'pages/PlayerPage', params: params });
        });
      if (routed) {
        return ExternalOpenError.NONE;
      }
      return denied();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'external route failed code=%{public}d', e.code ?? 0);
      return denied();
    } finally {
      if (!routed) {
        admission.cancelReservation(owner);
      }
      LockNavigator.endExternalRoute();
    }
  }

  private static titleOf(fileName: string): string {
    const ext: string = extensionOf(fileName);
    return ext.length > 0 ? fileName.substring(0, fileName.length - ext.length - 1) : fileName;
  }

  private static async closeFile(file: fs.File | undefined): Promise<void> {
    if (file !== undefined) {
      try {
        await fs.close(file);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'external file close failed code=%{public}d', e.code);
      }
    }
  }

  private static async copyStream(sourceFd: number, destFd: number, active: () => boolean): Promise<number> {
    const buffer: ArrayBuffer = new ArrayBuffer(CHUNK_SIZE);
    let copied: number = 0;
    while (active()) {
      const read: number = await fs.read(sourceFd, buffer);
      if (read <= 0) {
        break;
      }
      const chunk: ArrayBuffer = buffer.slice(0, read);
      let written: number = 0;
      while (active() && written < read) {
        const count: number = await fs.write(destFd, chunk.slice(written));
        if (count <= 0) {
          throw new Error('External media write returned zero');
        }
        written += count;
      }
      copied += written;
    }
    return copied;
  }
}
