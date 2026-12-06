import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MediaItem, MediaSpec, PlaybackSnapshot, PlayerState, StreamHint } from '../../core/player/PlayerTypes';
import { isPlaylistUrlAlias, parsePlaylistUrl, PlaylistUrl } from '../../core/player/PlaylistUrl';
import { PlaylistOrder } from '../../core/player/PlaylistShuffle';
import { LibraryRepository, MediaEntry, Playlist } from '../../data/LibraryRepository';
import { QueueRetentionStore, RetainedQueue } from '../../data/QueueRetentionStore';
import { AppSettings, SettingsRepository } from '../../data/SettingsRepository';
import { DirectMediaFile, directMediaId, isDirectMediaId } from '../folders/DirectMedia';
import { FolderAccessService } from '../folders/FolderAccessService';
import { CredentialStore } from '../network/CredentialStore';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { stripExtension } from './Formatters';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from '../player/WindowPlaybackAdmission';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import type { AuthorizedHlsSelection } from '../share/AuthorizedHlsSelection';

const DOMAIN: number = 0x0000;
const TAG: string = 'LibraryPlayback';
const PROGRESS_INTERVAL_MS: number = 5000;
const MAX_PLAYLIST_ITEMS: number = 10000;
const FILE_MISSING: number = 13900002;

export type PlaybackPresentation = (params: Record<string, Object>) => Promise<void>;

export class PlaybackQueueItem {
  id: string = '';
  title: string = '';
  /** Original file name with extension; used for container inference. */
  fileName: string = '';
  path: string = '';
  durationMs: number = 0;
  startPositionMs: number = 0;
}

export class PlaybackLaunchRequest {
  items: PlaybackQueueItem[] = [];
  playlistIds: string[] = [];
  persistentPlaylistId: string | null = '';
  retainedOrder: PlaylistOrder | undefined = undefined;
  index: number = 0;
  defaultSpeed: number = 1.0;
  urlSource: PlaybackUrlSource | undefined = undefined;
  liveItem: MediaItem | undefined = undefined;
  /** Present when items form a queue of direct files; checked before each switch. */
  canOpenIndex: ((index: number) => boolean) | undefined = undefined;
  checkedHls: AuthorizedHlsSelection | undefined = undefined;
  canStart: (() => boolean) | undefined = undefined;
  onStarted: (() => void) | undefined = undefined;
}

export class PlaybackUrlSource {
  url: string = '';
  title: string = '';
  startPositionMs: number = 0;
  hls: boolean = false;
  libraryItemId: string = '';
  libraryAlias: string = '';
}

export class PlaylistLinkCredentialError extends Error {
  constructor() {
    super('Playlist link is unavailable');
  }
}

class PendingPlayback {
  consumed: boolean = false;
  request: PlaybackLaunchRequest;
  canLaunch: () => boolean;
  unwatchSelection: (() => void) | undefined = undefined;

  constructor(request: PlaybackLaunchRequest, canLaunch: () => boolean) {
    this.request = request;
    this.canLaunch = canLaunch;
  }
}

export class OpenedPlaybackItem {
  mediaItem: MediaItem;
  file: fs.File;
  size: number;
  /** Local path for read-only helpers (drag preview); never logged. */
  path: string;
  private closeResult: Promise<boolean> | undefined = undefined;

  constructor(mediaItem: MediaItem, file: fs.File, size: number, path: string = '') {
    this.mediaItem = mediaItem;
    this.file = file;
    this.size = size;
    this.path = path;
  }

  async close(): Promise<void> {
    await this.closeVerified();
  }

  closeVerified(): Promise<boolean> {
    if (this.closeResult === undefined) {
      this.closeResult = this.closeFile();
    }
    return this.closeResult;
  }

  private async closeFile(): Promise<boolean> {
    try {
      await fs.close(this.file);
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'playback fd close failed');
      return false;
    }
  }
}

export class ResolvedPlaylistItem {
  readonly item: MediaItem;
  readonly beforeOpen: () => boolean;
  readonly localFile: OpenedPlaybackItem | undefined;

  constructor(item: MediaItem, beforeOpen: () => boolean, localFile?: OpenedPlaybackItem) {
    this.item = item;
    this.beforeOpen = beforeOpen;
    this.localFile = localFile;
  }
}

const pendingRequests: Map<string, PendingPlayback> = new Map<string, PendingPlayback>();
let nextHandoffId: number = 0;
let lastReportAt: number = 0;
let lastReportId: string = '';

/** Transfers a playback request in memory. The page owns any opened file descriptors. */
export class LibraryPlayback {
  static async resumeQueue(context: UIContext, queue: RetainedQueue): Promise<boolean> {
    const store: QueueRetentionStore = QueueRetentionStore.instance();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const repo: LibraryRepository = LibraryRepository.instance();
    const canStart = (): boolean => {
      if (session < 0 || lock.foregroundSession() !== session || consent.networkEpoch() !== epoch ||
        !store.canResume(queue)) {
        return false;
      }
      const entry: MediaEntry | undefined = repo.findEntry(queue.currentId);
      return entry !== undefined && store.isEligible(entry);
    };
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.playlistIds = queue.ids.slice();
    request.index = request.playlistIds.indexOf(queue.currentId);
    if (request.index < 0 || !canStart()) {
      return false;
    }
    request.defaultSpeed = SettingsRepository.instance().settings.defaultSpeed;
    request.persistentPlaylistId = queue.persistentPlaylistId;
    request.retainedOrder = queue.order;
    request.canStart = canStart;
    return LibraryPlayback.routeInWindow(context, request, { 'from': 'library' }, canStart,
      WindowPlaybackAdmission.routeOrigin(context));
  }

  static async launchPlaylist(context: UIContext, entries: MediaEntry[], clicked: MediaEntry,
    persistentPlaylistId: string = ''):
    Promise<boolean> {
    const repo: LibraryRepository = LibraryRepository.instance();
    const latest: MediaEntry | undefined = repo.findEntry(clicked.id);
    const playlist: Playlist | undefined = persistentPlaylistId.length > 0 ?
      repo.findPlaylist(persistentPlaylistId) : undefined;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (latest === undefined || !LibraryPlayback.canQueue(latest) || session < 0 ||
      (persistentPlaylistId.length > 0 && playlist?.itemIds.includes(clicked.id) !== true)) {
      return false;
    }
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    if (latest.playbackAlias.length > 0 && !consent.allowsNetwork()) {
      throw new NetworkConsentError();
    }
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.defaultSpeed = SettingsRepository.instance().settings.defaultSpeed;
    request.persistentPlaylistId = playlist?.id ?? '';
    const members: Set<string> | undefined = playlist === undefined ? undefined : new Set<string>(playlist.itemIds);
    const ids: Set<string> = new Set<string>();
    for (const entry of entries) {
      if (ids.size >= MAX_PLAYLIST_ITEMS) {
        break;
      }
      if ((members === undefined || members.has(entry.id)) && LibraryPlayback.canQueue(entry)) {
        ids.add(entry.id);
      }
    }
    request.playlistIds = Array.from(ids);
    request.index = request.playlistIds.indexOf(clicked.id);
    if (request.index < 0) {
      return false;
    }
    const active = (): boolean => {
      const current: MediaEntry | undefined = repo.findEntry(clicked.id);
      return lock.foregroundSession() === session && current !== undefined && LibraryPlayback.canQueue(current) &&
        (current.playbackAlias.length === 0 || consent.allowsNetwork()) &&
        (playlist === undefined || repo.findPlaylist(playlist.id)?.itemIds.includes(clicked.id) === true);
    };
    return LibraryPlayback.routeInWindow(context, request, { 'from': 'library' }, active,
      WindowPlaybackAdmission.routeOrigin(context));
  }

  static async launch(context: UIContext, entries: MediaEntry[], clicked: MediaEntry, contextMessage: string = '',
    canLaunch?: () => boolean, present?: PlaybackPresentation, originGuard?: () => boolean): Promise<boolean> {
    const repo: LibraryRepository = LibraryRepository.instance();
    const settings: SettingsRepository = SettingsRepository.instance();
    const routeOrigin = WindowPlaybackAdmission.routeOrigin(context);
    const origin = (): boolean => originGuard?.() !== false && routeOrigin();
    if (clicked.playbackAlias.length > 0) {
      return LibraryPlayback.launchNetwork(context, clicked, settings.settings, origin, canLaunch);
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const sandboxPath: string = clicked.sandboxPath;
    const active = (): boolean => {
      const latest: MediaEntry | undefined = repo.findEntry(clicked.id);
      return session >= 0 && lock.foregroundSession() === session && latest !== undefined && !latest.missing && latest.sandboxPath === sandboxPath && latest.playbackAlias.length === 0 && canLaunch?.() !== false;
    };
    if (!active()) {
      return false;
    }
    // Folder scans decide whether an original is missing; here it may only lack an active grant.
    const direct: boolean = isDirectMediaId(clicked.id);
    let exists: boolean = false;
    try {
      if (direct) {
        await FolderAccessService.instance().ensureAccess(sandboxPath);
      }
      exists = await fs.access(sandboxPath);
    } catch (err) {
      exists = false;
    }
    if (!exists) {
      if (!direct) {
        repo.markMissing(clicked.id, true);
      }
      return false;
    }
    const request: PlaybackLaunchRequest = LibraryPlayback.buildRequest(entries, clicked, settings.settings);
    if (request.items.length === 0) {
      return false;
    }
    request.canOpenIndex = (index: number): boolean => {
      const item: MediaEntry | undefined = repo.findEntry(request.items[index]?.id ?? '');
      return item !== undefined && LibraryPlayback.canQueue(item) && item.playbackAlias.length === 0 &&
        item.sandboxPath === request.items[index].path;
    };
    const params: Record<string, Object> = {
      'from': 'library',
      'index': request.index,
      'queueSize': request.items.length,
      'hint': contextMessage
    };
    const routed: boolean = await LibraryPlayback.routeInWindow(context, request, params, active, origin, present);
    if (routed) {
      repo.markOpened(clicked.id);
    }
    return routed;
  }

  /** Plays a granted file in place. It is never copied. */
  static async launchDirect(context: UIContext, files: DirectMediaFile[], file: DirectMediaFile): Promise<boolean> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => session >= 0 && lock.foregroundSession() === session;
    if (!active()) {
      return false;
    }
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.defaultSpeed = SettingsRepository.instance().settings.defaultSpeed;
    const queue: DirectMediaFile[] = files.filter((item: DirectMediaFile): boolean => item.mediaType === file.mediaType);
    request.index = queue.findIndex((item: DirectMediaFile): boolean => item.location === file.location);
    if (request.index < 0) {
      return false;
    }
    request.items = queue.map((item: DirectMediaFile): PlaybackQueueItem => LibraryPlayback.directSourceFor(item));
    request.items[request.index].startPositionMs = LibraryPlayback.savedPosition(request.items[request.index].id);
    request.canOpenIndex = (index: number): boolean => index >= 0 && index < queue.length;
    const routed: boolean = await LibraryPlayback.routeInWindow(context, request, { 'from': 'folders' }, active,
      WindowPlaybackAdmission.routeOrigin(context));
    if (routed) {
      LibraryRepository.instance().markOpened(directMediaId(file.location));
    }
    return routed;
  }

  /** Where playback of a library item should continue now. */
  static savedPosition(id: string): number {
    const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(id);
    return entry === undefined ? 0 :
      LibraryPlayback.startPosition(entry, SettingsRepository.instance().settings.autoResume);
  }

  static directSourceFor(file: DirectMediaFile, title: string = ''): PlaybackQueueItem {
    const item: PlaybackQueueItem = new PlaybackQueueItem();
    item.id = directMediaId(file.location);
    item.title = title.length > 0 ? title : stripExtension(file.name);
    item.fileName = file.name;
    item.path = file.location;
    return item;
  }

  private static async launchNetwork(context: UIContext, entry: MediaEntry, settings: AppSettings,
    origin: () => boolean, canLaunch?: () => boolean): Promise<boolean> {
    if (!isPlaylistUrlAlias(entry.playbackAlias) || entry.missing) {
      return false;
    }
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    if (epoch < 0) {
      throw new NetworkConsentError();
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const repo: LibraryRepository = LibraryRepository.instance();
    const active = (): boolean => {
      if (!consent.isCurrent(epoch) || session < 0 || lock.foregroundSession() !== session ||
        canLaunch?.() === false) {
        return false;
      }
      const latest: MediaEntry | undefined = repo.findEntry(entry.id);
      return latest?.playbackAlias === entry.playbackAlias && !latest.missing;
    };
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.urlSource = LibraryPlayback.urlSourceFor(entry, settings.autoResume);
    request.defaultSpeed = settings.defaultSpeed;
    request.canStart = active;
    request.onStarted = (): void => repo.markOpened(entry.id);
    const params: Record<string, Object> = { 'from': 'library' };
    const routed: boolean = await LibraryPlayback.routeInWindow(context, request, params, active, origin);
    if (!routed && !consent.isCurrent(epoch)) {
      throw new NetworkConsentError();
    }
    return routed;
  }

  static async resolvePlaylistItem(id: string, active: () => boolean, localOnly: boolean = false):
    Promise<ResolvedPlaylistItem | undefined> {
    const repo: LibraryRepository = LibraryRepository.instance();
    const entry: MediaEntry | undefined = repo.findEntry(id);
    if (!active() || entry === undefined || !LibraryPlayback.canQueue(entry) ||
      (localOnly && !QueueRetentionStore.instance().isEligible(entry))) {
      return undefined;
    }
    const stillAvailable = (): boolean => {
      if (!active()) {
        return false;
      }
      const current: MediaEntry | undefined = repo.findEntry(id);
      return current !== undefined && LibraryPlayback.canQueue(current) &&
        current.sandboxPath === entry.sandboxPath && current.playbackAlias === entry.playbackAlias &&
        current.fingerprint === entry.fingerprint;
    };
    const resume: boolean = SettingsRepository.instance().settings.autoResume;
    if (entry.playbackAlias.length > 0) {
      const consent: PrivacyConsentService = PrivacyConsentService.instance();
      const epoch: number = consent.networkEpoch();
      if (epoch < 0) {
        throw new NetworkConsentError();
      }
      const canStart = (): boolean => {
        if (!stillAvailable()) {
          return false;
        }
        if (!consent.isCurrent(epoch)) {
          throw new NetworkConsentError();
        }
        return true;
      };
      const source: PlaybackUrlSource = LibraryPlayback.urlSourceFor(entry, resume);
      const resolved: MediaItem | undefined = await LibraryPlayback.resolveNetworkItem(source,
        (): boolean => stillAvailable() && consent.isCurrent(epoch));
      return canStart() && resolved !== undefined ? new ResolvedPlaylistItem(resolved, canStart) : undefined;
    }
    try {
      const opened: OpenedPlaybackItem | undefined =
        await LibraryPlayback.openItem(LibraryPlayback.fileSourceFor(entry, resume), stillAvailable, localOnly);
      return opened === undefined ? undefined : new ResolvedPlaylistItem(opened.mediaItem, stillAvailable, opened);
    } catch (err) {
      if ((err as BusinessError).code === FILE_MISSING) {
        if (stillAvailable() && !isDirectMediaId(entry.id)) {
          repo.markMissing(entry.id, true);
        }
        return undefined;
      }
      throw err as Error;
    }
  }

  private static urlSourceFor(entry: MediaEntry, autoResume: boolean): PlaybackUrlSource {
    const source: PlaybackUrlSource = new PlaybackUrlSource();
    source.title = entry.title;
    source.libraryItemId = entry.id;
    source.libraryAlias = entry.playbackAlias;
    source.startPositionMs = LibraryPlayback.startPosition(entry, autoResume);
    return source;
  }

  static async resolveNetworkItem(source: PlaybackUrlSource, active: () => boolean): Promise<MediaItem | undefined> {
    if (source.libraryItemId.length === 0 || !active() || !isPlaylistUrlAlias(source.libraryAlias)) {
      return undefined;
    }
    let target: string | undefined;
    try {
      target = await CredentialStore.instance().getPersistent(source.libraryAlias);
    } catch (err) {
      if (!active()) {
        return undefined;
      }
      throw new PlaylistLinkCredentialError();
    }
    if (!active()) {
      return undefined;
    }
    if (target === undefined) {
      throw new PlaylistLinkCredentialError();
    }
    const link: PlaylistUrl | undefined = parsePlaylistUrl(target);
    if (link?.secure !== true || link.alias !== source.libraryAlias) {
      throw new PlaylistLinkCredentialError();
    }
    const hint: StreamHint = link.extension === 'm3u8' ? StreamHint.HLS : StreamHint.PROGRESSIVE;
    const title: string = source.title.length > 0 ? source.title : link.title;
    const spec: MediaSpec = MediaSpec.url(target, title, undefined, hint);
    spec.stableKey = source.libraryItemId;
    return new MediaItem(source.libraryItemId, title, spec, source.startPositionMs);
  }

  static async routeInWindow(context: UIContext, request: PlaybackLaunchRequest, params: Record<string, Object>,
    canStart: () => boolean, origin: () => boolean, present?: PlaybackPresentation): Promise<boolean> {
    const admission: WindowPlaybackAdmission | undefined = WindowPlaybackAdmission.fromContext(context);
    const owner: WindowPlaybackOwner | undefined = await admission?.reserve(canStart, present !== undefined, origin);
    if (admission === undefined || owner === undefined) {
      return false;
    }
    if (!origin()) {
      admission.cancelReservation(owner);
      return false;
    }
    return LibraryPlayback.routeReserved(admission, owner, request, params, present ??
      ((routeParams: Record<string, Object>): Promise<void> =>
        context.getRouter().pushUrl({ url: 'pages/PlayerPage', params: routeParams })));
  }

  static async routeReserved(admission: WindowPlaybackAdmission, owner: WindowPlaybackOwner,
    request: PlaybackLaunchRequest, params: Record<string, Object>, present: PlaybackPresentation): Promise<boolean> {
    const previousCanStart: (() => boolean) | undefined = request.canStart;
    const canStart = (): boolean => admission.isCurrent(owner) && previousCanStart?.() !== false && owner.canStart();
    request.canStart = canStart;
    const routed: boolean = await LibraryPlayback.route(request, params, canStart,
      (routeParams: Record<string, Object>): Promise<void> => {
        const handoffId: string = routeParams['handoffId'] as string;
        if (!admission.bindRoute(owner, routeParams, (): void => LibraryPlayback.retireHandoff(handoffId))) {
          return Promise.reject(new Error('Playback route expired'));
        }
        return present(routeParams);
      });
    if (!routed) {
      admission.cancelReservation(owner);
    }
    return routed;
  }

  private static retireHandoff(handoffId: string): void {
    const pending: PendingPlayback | undefined = pendingRequests.get(handoffId);
    pendingRequests.delete(handoffId);
    pending?.unwatchSelection?.();
    pending?.request.checkedHls?.retire();
  }

  private static async route(request: PlaybackLaunchRequest, params: Record<string, Object>, canLaunch: () => boolean,
    navigate: (routeParams: Record<string, Object>) => Promise<void>): Promise<boolean> {
    if (!canLaunch()) {
      return false;
    }
    const handoffId: string = (++nextHandoffId).toString();
    const pending: PendingPlayback = new PendingPlayback(request, canLaunch);
    params['handoffId'] = handoffId;
    pendingRequests.set(handoffId, pending);
    pending.unwatchSelection = request.checkedHls?.onRetired((): void => {
      pendingRequests.delete(handoffId);
    });
    try {
      await navigate(params);
      if (pending.consumed || (pendingRequests.has(handoffId) && canLaunch())) {
        return true;
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'route PlayerPage failed code=%{public}d', e.code);
    }
    pendingRequests.delete(handoffId);
    pending.unwatchSelection?.();
    return false;
  }

  private static buildRequest(entries: MediaEntry[], clicked: MediaEntry,
    settings: AppSettings): PlaybackLaunchRequest {
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.defaultSpeed = settings.defaultSpeed;
    let clickedIndex: number = 0;
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      if (!LibraryPlayback.isVideoOrAudio(entry) || entry.mediaType !== clicked.mediaType || entry.missing ||
        entry.playbackAlias.length > 0) {
        continue;
      }
      if (entry.id === clicked.id) {
        clickedIndex = request.items.length;
      }
      request.items.push(LibraryPlayback.fileSourceFor(entry, settings.autoResume));
    }
    request.index = clickedIndex;
    return request;
  }

  private static fileSourceFor(entry: MediaEntry, autoResume: boolean): PlaybackQueueItem {
    const item: PlaybackQueueItem = new PlaybackQueueItem();
    item.id = entry.id;
    item.title = entry.title;
    item.fileName = entry.fileName;
    item.path = entry.sandboxPath;
    item.durationMs = entry.durationMs;
    item.startPositionMs = LibraryPlayback.startPosition(entry, autoResume);
    return item;
  }

  private static canQueue(entry: MediaEntry): boolean {
    return entry.id.length > 0 && LibraryPlayback.isVideoOrAudio(entry) && !entry.missing &&
      (entry.playbackAlias.length > 0 ? isPlaylistUrlAlias(entry.playbackAlias) : entry.sandboxPath.length > 0);
  }

  private static startPosition(entry: MediaEntry, autoResume: boolean): number {
    if (!autoResume || entry.completed) {
      return 0;
    }
    if (entry.positionMs > 0 && entry.durationMs > 0 && entry.positionMs < entry.durationMs * 0.95) {
      return entry.positionMs;
    }
    return 0;
  }

  private static isVideoOrAudio(entry: MediaEntry): boolean {
    return entry.mediaType === 'video' || entry.mediaType === 'audio';
  }

  static consume(handoffId: string): PlaybackLaunchRequest | undefined {
    const pending: PendingPlayback | undefined = pendingRequests.get(handoffId);
    if (pending === undefined) {
      return undefined;
    }
    pendingRequests.delete(handoffId);
    pending.unwatchSelection?.();
    if (!pending.canLaunch()) {
      pending.request.checkedHls?.retire();
      return undefined;
    }
    pending.consumed = true;
    return pending.request;
  }

  /** Opens the fd owned by the player page for one queue item. */
  static async openItem(item: PlaybackQueueItem,
    active: () => boolean = (): boolean => true, localOnly: boolean = false): Promise<OpenedPlaybackItem | undefined> {
    if (!active()) {
      return undefined;
    }
    if (isDirectMediaId(item.id)) {
      await FolderAccessService.instance().ensureAccess(item.path);
      if (!active()) {
        return undefined;
      }
    }
    const mode: number = localOnly ? fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW : fs.OpenMode.READ_ONLY;
    const file: fs.File = await fs.open(item.path, mode);
    let transferred: boolean = false;
    try {
      if (!active()) {
        return undefined;
      }
      const stat: fs.Stat = await fs.stat(file.fd);
      if (!active()) {
        return undefined;
      }
      const containerName: string = item.fileName.length > 0 ? item.fileName :
        (item.path.length > 0 ? item.path : item.title);
      const spec: MediaSpec = MediaSpec.fd(file.fd, 0, stat.size, item.title);
      spec.fileName = containerName;
      const mediaItem: MediaItem = new MediaItem(item.id, item.title, spec, item.startPositionMs);
      const opened: OpenedPlaybackItem = new OpenedPlaybackItem(mediaItem, file, stat.size, item.path);
      transferred = true;
      return opened;
    } finally {
      if (!transferred) {
        try {
          await fs.close(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'openItem rollback close failed');
        }
      }
    }
  }

  /**
   * Called by PlayerPage's controller listener. Writes at most once per 5s
   * unless force=true (pause/exit/ended). This is a listener consumer, not a
   * modification of PlayerController semantics.
   */
  static reportProgress(snapshot: PlaybackSnapshot, force: boolean): void {
    if (snapshot.itemId.length === 0) {
      return;
    }
    const repo: LibraryRepository = LibraryRepository.instance();
    const entry: MediaEntry | undefined = repo.findEntry(snapshot.itemId);
    if (entry === undefined) {
      return;
    }
    // Opening a source emits IDLE/READY snapshots at position 0 before the
    // start position is applied. Persisting those would erase the saved
    // resume point, so only playback-progress states may update the library.
    if (snapshot.state !== PlayerState.PLAYING &&
      snapshot.state !== PlayerState.PAUSED &&
      snapshot.state !== PlayerState.BUFFERING &&
      snapshot.state !== PlayerState.SEEKING &&
      snapshot.state !== PlayerState.ENDED) {
      return;
    }
    const completed: boolean = snapshot.state === PlayerState.ENDED;
    const now: number = Date.now();
    if (!force && snapshot.itemId === lastReportId && now - lastReportAt < PROGRESS_INTERVAL_MS) {
      return;
    }
    lastReportAt = now;
    lastReportId = snapshot.itemId;
    repo.updateProgress(entry.id, snapshot.positionMs, snapshot.durationMs > 0 ? snapshot.durationMs : entry.durationMs,
      completed);
  }

  static saveNow(snapshot: PlaybackSnapshot): void {
    LibraryPlayback.reportProgress(snapshot, true);
  }
}
