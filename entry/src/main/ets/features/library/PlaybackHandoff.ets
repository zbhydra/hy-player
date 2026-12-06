import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MediaItem, MediaSpec, PlaybackSnapshot, PlayerState } from '../../core/player/PlayerTypes';
import { LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import { AppSettings, SettingsRepository } from '../../data/SettingsRepository';
import { DirectMediaFile, directMediaId, isDirectMediaId } from '../folders/DirectMedia';
import { FolderAccessService } from '../folders/FolderAccessService';
import { stripExtension } from './Formatters';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from '../player/WindowPlaybackAdmission';
import { PrivacyLockService } from '../privacy/PrivacyLockService';

const DOMAIN: number = 0x0000;
const TAG: string = 'LibraryPlayback';
const PROGRESS_INTERVAL_MS: number = 5000;

export type PlaybackPresentation = (params: Record<string, Object>) => Promise<void>;

export class PlaybackQueueItem {
  id: string = ''; title: string = ''; fileName: string = ''; path: string = '';
  durationMs: number = 0; startPositionMs: number = 0;
}

export class PlaybackLaunchRequest {
  items: PlaybackQueueItem[] = []; index: number = 0; defaultSpeed: number = 1.0;
  urlSource: PlaybackUrlSource | undefined = undefined; liveItem: MediaItem | undefined = undefined;
  canOpenIndex: ((index: number) => boolean) | undefined = undefined;
  canStart: (() => boolean) | undefined = undefined; onStarted: (() => void) | undefined = undefined;
}

export class PlaybackUrlSource {
  url: string = ''; title: string = ''; startPositionMs: number = 0; hls: boolean = false; libraryItemId: string = '';
}

class PendingPlayback {
  consumed: boolean = false; request: PlaybackLaunchRequest; canLaunch: () => boolean;
  constructor(request: PlaybackLaunchRequest, canLaunch: () => boolean) { this.request = request; this.canLaunch = canLaunch; }
}

export class OpenedPlaybackItem {
  mediaItem: MediaItem; file: fs.File; size: number; path: string;
  private closeResult: Promise<boolean> | undefined = undefined;

  constructor(mediaItem: MediaItem, file: fs.File, size: number, path: string = '') {
    this.mediaItem = mediaItem; this.file = file; this.size = size; this.path = path;
  }
  async close(): Promise<void> { await this.closeVerified(); }
  closeVerified(): Promise<boolean> {
    if (this.closeResult === undefined) {
      this.closeResult = fs.close(this.file).then((): boolean => true).catch((): boolean => {
        hilog.warn(DOMAIN, TAG, 'playback fd close failed'); return false;
      });
    }
    return this.closeResult;
  }
}

const pendingRequests: Map<string, PendingPlayback> = new Map<string, PendingPlayback>();
let nextHandoffId: number = 0;
let lastReportAt: number = 0;
let lastReportId: string = '';

export class LibraryPlayback {
  static async launch(context: UIContext, entries: MediaEntry[], clicked: MediaEntry, contextMessage: string = '',
    canLaunch?: () => boolean, present?: PlaybackPresentation, originGuard?: () => boolean): Promise<boolean> {
    const repo: LibraryRepository = LibraryRepository.instance();
    const settings: SettingsRepository = SettingsRepository.instance();
    const routeOrigin = WindowPlaybackAdmission.routeOrigin(context);
    const origin = (): boolean => originGuard?.() !== false && routeOrigin();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const sandboxPath: string = clicked.sandboxPath;
    const active = (): boolean => {
      const latest: MediaEntry | undefined = repo.peekEntry(clicked.id);
      return session >= 0 && lock.foregroundSession() === session && latest !== undefined && !latest.missing &&
        latest.sandboxPath === sandboxPath && canLaunch?.() !== false;
    };
    if (!active()) { return false; }
    const direct: boolean = isDirectMediaId(clicked.id);
    let exists: boolean = false;
    try {
      if (direct) { await FolderAccessService.instance().ensureAccess(sandboxPath); }
      exists = await fs.access(sandboxPath);
    } catch (_err) { exists = false; }
    if (!exists) {
      if (!direct) { repo.markMissing(clicked.id, true); }
      return false;
    }
    const request: PlaybackLaunchRequest = LibraryPlayback.buildRequest(entries, clicked, settings.settings);
    if (request.items.length === 0) { return false; }
    request.canOpenIndex = (index: number): boolean => {
      const t: PlaybackQueueItem | undefined = request.items[index];
      const item: MediaEntry | undefined = t !== undefined ? repo.peekEntry(t.id) : undefined;
      return item !== undefined && item.id.length > 0 && LibraryPlayback.isVideoOrAudio(item) &&
        !item.missing && item.sandboxPath.length > 0 && item.sandboxPath === t!.path;
    };
    const params: Record<string, Object> = {
      'from': 'library', 'index': request.index, 'queueSize': request.items.length, 'hint': contextMessage
    };
    const routed: boolean = await LibraryPlayback.routeInWindow(context, request, params, active, origin, present);
    if (routed) { repo.markOpened(clicked.id); }
    return routed;
  }

  static async launchDirect(context: UIContext, files: DirectMediaFile[], file: DirectMediaFile): Promise<boolean> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => session >= 0 && lock.foregroundSession() === session;
    if (!active()) { return false; }
    const req: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    req.defaultSpeed = SettingsRepository.instance().settings.defaultSpeed;
    const queue: DirectMediaFile[] = files.filter((i: DirectMediaFile): boolean => i.mediaType === file.mediaType);
    req.index = queue.findIndex((i: DirectMediaFile): boolean => i.location === file.location);
    if (req.index < 0) { return false; }
    req.items = queue.map((i: DirectMediaFile): PlaybackQueueItem => LibraryPlayback.directSourceFor(i));
    req.items[req.index].startPositionMs = LibraryPlayback.savedPosition(req.items[req.index].id);
    req.canOpenIndex = (index: number): boolean => index >= 0 && index < queue.length;
    const routed: boolean = await LibraryPlayback.routeInWindow(context, req, { 'from': 'folders' }, active,
      WindowPlaybackAdmission.routeOrigin(context));
    if (routed) { LibraryRepository.instance().markOpened(directMediaId(file.location)); }
    return routed;
  }

  static savedPosition(id: string): number {
    const entry: MediaEntry | undefined = LibraryRepository.instance().peekEntry(id);
    return entry === undefined ? 0 : LibraryPlayback.startPosition(entry, SettingsRepository.instance().settings.autoResume);
  }

  static directSourceFor(file: DirectMediaFile, title: string = ''): PlaybackQueueItem {
    const item: PlaybackQueueItem = new PlaybackQueueItem();
    item.id = directMediaId(file.location);
    item.title = title.length > 0 ? title : stripExtension(file.name);
    item.fileName = file.name; item.path = file.location;
    return item;
  }

  static async routeInWindow(context: UIContext, request: PlaybackLaunchRequest, params: Record<string, Object>,
    canStart: () => boolean, origin: () => boolean, present?: PlaybackPresentation): Promise<boolean> {
    const admission: WindowPlaybackAdmission | undefined = WindowPlaybackAdmission.fromContext(context);
    const owner: WindowPlaybackOwner | undefined = await admission?.reserve(canStart, present !== undefined, origin);
    if (admission === undefined || owner === undefined) { return false; }
    if (!origin()) { admission.cancelReservation(owner); return false; }
    return LibraryPlayback.routeReserved(admission, owner, request, params, present ??
      ((p: Record<string, Object>): Promise<void> => context.getRouter().pushUrl({ url: 'pages/PlayerPage', params: p })));
  }

  static async routeReserved(admission: WindowPlaybackAdmission, owner: WindowPlaybackOwner,
    request: PlaybackLaunchRequest, params: Record<string, Object>, present: PlaybackPresentation): Promise<boolean> {
    const prev: (() => boolean) | undefined = request.canStart;
    const canStart = (): boolean => admission.isCurrent(owner) && prev?.() !== false && owner.canStart();
    request.canStart = canStart;
    if (!canStart()) { admission.cancelReservation(owner); return false; }
    const handoffId: string = (++nextHandoffId).toString();
    const pending: PendingPlayback = new PendingPlayback(request, canStart);
    params['handoffId'] = handoffId;
    pendingRequests.set(handoffId, pending);
    let routed: boolean = false;
    try {
      if (admission.bindRoute(owner, params, (): void => { pendingRequests.delete(handoffId); })) {
        await present(params);
        routed = pending.consumed || (pendingRequests.has(handoffId) && canStart());
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'route PlayerPage failed code=%{public}d', (err as BusinessError).code);
    }
    if (!routed) { pendingRequests.delete(handoffId); admission.cancelReservation(owner); }
    return routed;
  }

  private static buildRequest(entries: MediaEntry[], clicked: MediaEntry, settings: AppSettings): PlaybackLaunchRequest {
    const req: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    req.defaultSpeed = settings.defaultSpeed;
    for (const e of entries) {
      if (!LibraryPlayback.isVideoOrAudio(e) || e.mediaType !== clicked.mediaType || e.missing) { continue; }
      if (e.id === clicked.id) { req.index = req.items.length; }
      const item: PlaybackQueueItem = new PlaybackQueueItem();
      item.id = e.id; item.title = e.title; item.fileName = e.fileName; item.path = e.sandboxPath;
      item.durationMs = e.durationMs; item.startPositionMs = LibraryPlayback.startPosition(e, settings.autoResume);
      req.items.push(item);
    }
    return req;
  }

  private static startPosition(entry: MediaEntry, autoResume: boolean): number {
    return (autoResume && !entry.completed && entry.positionMs > 0 && entry.durationMs > 0 &&
      entry.positionMs < entry.durationMs * 0.95) ? entry.positionMs : 0;
  }

  private static isVideoOrAudio(entry: MediaEntry): boolean {
    return entry.mediaType === 'video' || entry.mediaType === 'audio';
  }

  static consume(handoffId: string): PlaybackLaunchRequest | undefined {
    const pending: PendingPlayback | undefined = pendingRequests.get(handoffId);
    if (pending === undefined) { return undefined; }
    pendingRequests.delete(handoffId);
    if (!pending.canLaunch()) { return undefined; }
    pending.consumed = true;
    return pending.request;
  }

  static async openItem(item: PlaybackQueueItem,
    active: () => boolean = (): boolean => true, localOnly: boolean = false): Promise<OpenedPlaybackItem | undefined> {
    if (!active()) { return undefined; }
    if (isDirectMediaId(item.id)) {
      await FolderAccessService.instance().ensureAccess(item.path);
      if (!active()) { return undefined; }
    }
    const mode: number = localOnly ? fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW : fs.OpenMode.READ_ONLY;
    const file: fs.File = await fs.open(item.path, mode);
    let transferred: boolean = false;
    try {
      if (!active()) { return undefined; }
      const stat: fs.Stat = await fs.stat(file.fd);
      if (!active()) { return undefined; }
      const spec: MediaSpec = MediaSpec.fd(file.fd, 0, stat.size, item.title);
      spec.fileName = item.fileName || item.path || item.title;
      const opened: OpenedPlaybackItem = new OpenedPlaybackItem(
        new MediaItem(item.id, item.title, spec, item.startPositionMs), file, stat.size, item.path);
      transferred = true;
      return opened;
    } finally {
      if (!transferred) { await fs.close(file).catch((): void => {}); }
    }
  }

  static reportProgress(snapshot: PlaybackSnapshot, force: boolean): void {
    if (snapshot.itemId.length === 0) { return; }
    if (snapshot.state !== PlayerState.PLAYING && snapshot.state !== PlayerState.PAUSED &&
      snapshot.state !== PlayerState.BUFFERING && snapshot.state !== PlayerState.SEEKING &&
      snapshot.state !== PlayerState.ENDED) { return; }
    const now: number = Date.now();
    if (!force && snapshot.itemId === lastReportId && now - lastReportAt < PROGRESS_INTERVAL_MS) { return; }
    const repo: LibraryRepository = LibraryRepository.instance();
    const entry: MediaEntry | undefined = repo.peekEntry(snapshot.itemId);
    if (entry === undefined) { return; }
    lastReportAt = now; lastReportId = snapshot.itemId;
    repo.updateProgress(entry.id, snapshot.positionMs, snapshot.durationMs > 0 ? snapshot.durationMs : entry.durationMs,
      snapshot.state === PlayerState.ENDED, force);
  }

  static saveNow(snapshot: PlaybackSnapshot): void { LibraryPlayback.reportProgress(snapshot, true); }
}
