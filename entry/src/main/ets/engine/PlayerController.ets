import { common } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  CheckedHlsAuthorization,
  MediaItem,
  MediaKind,
  OpenOptions,
  PlaybackSnapshot,
  PlayerCommand,
  PlayerCommandKind,
  PlayerErrorStage,
  PlayerEvent,
  PlayerEventKind,
  PlayerEventListener,
  PlayerState,
  SubtitleSpec
} from '../core/player/PlayerTypes';
import { PlayerMetricsSnapshot } from '../core/metrics/PlayerMetrics';
import { AvPlayerCallbacks, AvPlayerEngine, PlaybackStartGate } from './AvPlayerEngine';
import { MediaSourceResolver } from './MediaSourceResolver';
import { SeekableByteSource } from '../core/player/SeekableByteSource';
import { PlaylistOrder, PlaylistShuffle, ShuffleNavigation, ShuffleTarget } from '../core/player/PlaylistShuffle';
import { NetworkProxy } from '../features/network/NetworkProxy';
import { NetworkConsentError } from '../features/privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlayerController';
const RESUME_SAVE_INTERVAL_MS: number = 1000;
const SEEK_WAITER_TOLERANCE_MS: number = 500;

class SeekWaiter {
  id: number = -1;
  target: number = 0;
  timer: number = -1;
  isCancelled: () => boolean = (): boolean => false;
  resolve: (ok: boolean) => void = (ok: boolean): void => {};
}

export class PlaylistQueueSnapshot {
  ids: string[] = [];
  currentId: string = '';
  revision: number = 0;
  order: PlaylistOrder = PlaylistOrder.SEQUENTIAL;
  shuffleNextIds: string[] = [];
}

export class PlaylistRemoval {
  removed: number = 0;
  retiredCurrent: boolean = false;
  nextIndex: number = -1;
  nextShuffle: ShuffleNavigation | undefined = undefined;
}

/**
 * App-facing playback controller frozen by W2-F1.
 *
 * Owns one Engine A instance, an in-memory queue, command serialization,
 * listener fan-out, and in-memory resume positions. Auto-next-episode is
 * intentionally absent (F4). Commands are serialized; state always comes from
 * Engine A events, never from command return values.
 */
export class PlayerController {
  private engine: AvPlayerEngine;
  private resolver: MediaSourceResolver;
  private listeners: PlayerEventListener[] = [];
  private queueValue: (MediaItem | string)[] = [];
  private readonly playlistIndices: Map<string, number> = new Map<string, number>();
  private readonly playlistShuffle: PlaylistShuffle = new PlaylistShuffle();
  private retiringPlaylistItem: boolean = false;
  private currentIndexValue: number = -1;
  private playlistRevisionValue: number = 0;
  private lastOpenStartMs: number = 0;
  private progressSeenForOpen: boolean = false;
  private seekIntentSet: boolean = false;
  private lastOpenEngineIntent: number = 0;
  private currentItemValue: MediaItem | undefined = undefined;
  private startupGate: PlaybackStartGate | undefined = undefined;
  private snapshotValue: PlaybackSnapshot = new PlaybackSnapshot();
  private resumePositions: Map<string, number> = new Map<string, number>();
  private lastResumeSaveAtMs: number = 0;
  private wantsPlay: boolean = false;
  private readyPlayIssued: boolean = false;
  private released: boolean = false;
  private releaseCompleted: boolean = false;
  private releaseInFlight: Promise<void> | undefined = undefined;
  private opTail: Promise<void> = Promise.resolve();
  private seekWaiters: SeekWaiter[] = [];
  private playIntentSeq: number = 0;
  private hlsSourceIntent: number = 0;
  private pendingHls: CheckedHlsAuthorization | undefined = undefined;
  private sessionEditSeq: number = 0;


  constructor(context: common.UIAbilityContext) {
    this.resolver = new MediaSourceResolver(context, (url: string): SeekableByteSource | undefined => {
      return NetworkProxy.instance().rangeSourceFor(url);
    });
    const callbacks: AvPlayerCallbacks = {
      onState: (state: string, reason: string, source: string): void => {
        hilog.info(DOMAIN, TAG, 'engine state=%{public}s reason=%{public}s source=%{public}s',
          state, reason, source);
      },
      onError: (code: number, stage: string): void => {
        hilog.error(DOMAIN, TAG, 'engine error code=%{public}d stage=%{public}s', code, stage);
      },
      onTime: (positionMs: number, durationMs: number): void => {
        // UI updates flow through the PlayerEvent snapshot; avoid duplicate state churn.
      },
      onSeekDone: (requestId: number, requestedMs: number, actualMs: number): void => {
        hilog.info(DOMAIN, TAG, 'seekDone id=%{public}d requested=%{public}dms actual=%{public}dms',
          requestId, requestedMs, actualMs);
        this.resolveSeekWaiters(requestId, actualMs);
      },
      onSeekFailed: (requestId: number, requestedMs: number, code: number): void => {
        hilog.warn(DOMAIN, TAG, 'seek failed id=%{public}d requested=%{public}dms code=%{public}d',
          requestId, requestedMs, code);
        this.failSeekWaiter(requestId);
      },
      onVideoSize: (width: number, height: number): void => {
        hilog.info(DOMAIN, TAG, 'videoSize=%{public}dx%{public}d', width, height);
      },
      onFirstFrame: (): void => {
        hilog.info(DOMAIN, TAG, '%{public}s', 'first frame');
      },
      onTracks: (lines: string[]): void => {
        hilog.info(DOMAIN, TAG, 'tracks=%{public}d', lines.length);
      },
      onRate: (rate: number): void => {
        hilog.info(DOMAIN, TAG, 'rate=%{public}f', rate);
      },
      onLog: (line: string): void => {
        // Engine already logs via hilog; controller does not mirror every line.
      },
      onRenderClear: (reason: string): void => {
        hilog.info(DOMAIN, TAG, 'render clear reason=%{public}s', reason);
      },
      onSurfaceRebound: (surfaceId: string, epoch: number, state: string): void => {
        hilog.info(DOMAIN, TAG, 'surface rebound epoch=%{public}d state=%{public}s len=%{public}d',
          epoch, state, surfaceId.length);
      }
    };
    this.engine = new AvPlayerEngine(callbacks, this.resolver);
    this.engine.setEventListener((event: PlayerEvent): void => {
      this.onEngineEvent(event);
    });
    this.snapshotValue = this.engine.snapshot();
  }

  get state(): PlayerState {
    return this.snapshotValue.state;
  }

  get currentItem(): MediaItem | undefined {
    return this.currentItemValue;
  }

  get queue(): MediaItem[] {
    const resolved: MediaItem[] = [];
    for (const item of this.queueValue) {
      if (typeof item !== 'string') {
        resolved.push(item);
      }
    }
    return resolved;
  }

  get currentIndex(): number {
    return this.currentIndexValue;
  }

  /** Revision observed by automatic completion, including queued session edits. */
  get playbackIntent(): number {
    return this.playIntentSeq + this.sessionEditSeq;
  }

  get engineState(): string {
    return this.engine.avState;
  }

  /** W2-F7 diagnostics: detached metrics snapshot for F2's debug overlay. */
  getMetricsSnapshot(): PlayerMetricsSnapshot {
    return this.engine.getMetricsSnapshot();
  }

  /** W2-F7 diagnostics: human-readable summary for F2's debug overlay. */
  formatSummary(): string {
    return this.engine.formatSummary();
  }

  addListener(listener: PlayerEventListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: PlayerEventListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  private log(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', line);
  }

  private setWantsPlay(value: boolean, reason: string): void {
    if (this.wantsPlay === value) {
      return;
    }
    this.wantsPlay = value;
    this.log('wantsPlay=' + value + ' reason=' + reason);
  }

  private async enqueue<T>(task: () => Promise<T>): Promise<T> {
    const previous: Promise<void> = this.opTail;
    let releaseGate: () => void = () => {};
    this.opTail = new Promise<void>((resolve: () => void) => {
      releaseGate = resolve;
    });
    await previous;
    try {
      return await task();
    } finally {
      releaseGate();
    }
  }

  private refreshSnapshotFromEngine(base: PlaybackSnapshot): PlaybackSnapshot {
    const snap: PlaybackSnapshot = base;
    const item: MediaItem | undefined = this.currentItemValue;
    if (item !== undefined) {
      snap.itemId = item.id;
      snap.title = item.title;
    }
    snap.queueIndex = this.currentIndexValue;
    snap.queueLength = this.queueValue.length;
    this.snapshotValue = snap;
    return snap;
  }

  snapshot(): PlaybackSnapshot {
    const snap: PlaybackSnapshot = this.engine.snapshot();
    return this.refreshSnapshotFromEngine(snap);
  }

  isSourceTransitioning(): boolean {
    return this.engine.isSourceTransitioning();
  }

  ownsFileDescriptor(fd: number): boolean {
    return this.engine.ownsFileDescriptor(fd);
  }

  canReportProgress(): boolean {
    return this.startupGate === undefined || this.startupGate.started;
  }

  private onEngineEvent(event: PlayerEvent): void {
    if (this.startupGate?.started === true) {
      this.startupGate = undefined;
    }
    const snap: PlaybackSnapshot = this.refreshSnapshotFromEngine(event.snapshot);
    if (event.kind === PlayerEventKind.STATE) {
      if (snap.state === PlayerState.PREPARING && this.engine.isSourceTransitioning()) {
        this.progressSeenForOpen = false;
        this.seekIntentSet = false;
        this.readyPlayIssued = false;
      }
      this.onStateEvent(snap);
    } else if (event.kind === PlayerEventKind.TIME) {
      this.progressSeenForOpen = true;
      this.maybeSaveResumePosition(snap, false);
    } else if (event.kind === PlayerEventKind.ENDED) {
      this.setWantsPlay(false, 'event-ended');
    } else if (event.kind === PlayerEventKind.ERROR) {
      this.setWantsPlay(false, 'event-error');
      if (event.error !== undefined && event.error.stage === PlayerErrorStage.SEEK) {
        this.failSeekWaiters();
      }
    }
    this.notifyListeners(event, snap);
  }

  private onStateEvent(snap: PlaybackSnapshot): void {
    if (snap.state === PlayerState.READY) {
      this.log('READY wantsPlay=' + this.wantsPlay + ' playIssued=' + this.readyPlayIssued);
      if (this.wantsPlay && !this.readyPlayIssued) {
        this.readyPlayIssued = true;
        this.log('READY + wantsPlay => play');
        this.engine.play();
      }
    } else if (snap.state === PlayerState.PLAYING) {
      this.setWantsPlay(true, 'state-playing');
      this.readyPlayIssued = true;
      this.maybeSaveResumePosition(snap, false);
    } else if (snap.state === PlayerState.PAUSED) {
      this.setWantsPlay(false, 'state-paused');
      this.maybeSaveResumePosition(snap, false);
    } else if (snap.state === PlayerState.ENDED) {
      this.setWantsPlay(false, 'state-ended');
      this.saveResumePosition(0);
    } else if (snap.state === PlayerState.ERROR) {
      this.setWantsPlay(false, 'state-error');
      this.maybeSaveResumePosition(snap, true);
    }
  }

  private notifyListeners(event: PlayerEvent, snap: PlaybackSnapshot): void {
    const outbound: PlayerEvent = {
      kind: event.kind,
      snapshot: snap,
      message: event.message,
      error: event.error,
      trackIndex: event.trackIndex
    };
    const snapshotListeners: PlayerEventListener[] = this.listeners.slice();
    for (let i = 0; i < snapshotListeners.length; i++) {
      try {
        snapshotListeners[i](outbound);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.error(DOMAIN, TAG, 'listener failed code=%{public}d', e.code);
      }
    }
  }

  private saveResumePosition(positionMs: number): void {
    const item: MediaItem | undefined = this.currentItemValue;
    if (item === undefined || item.spec.isLive()) {
      return;
    }
    const clamped: number = Math.max(0, Math.round(positionMs));
    this.resumePositions.set(item.id, clamped);
    this.lastResumeSaveAtMs = Date.now();
  }

  private maybeSaveResumePosition(snap: PlaybackSnapshot, force: boolean): void {
    if (this.currentItemValue === undefined || snap.state === PlayerState.ENDED) {
      return;
    }
    if (this.shouldSkipUnstartedSave(snap.positionMs)) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastResumeSaveAtMs < RESUME_SAVE_INTERVAL_MS) {
      return;
    }
    this.saveResumePosition(snap.positionMs);
  }

  private shouldSkipUnstartedSave(positionMs: number): boolean {
    if (!this.canReportProgress() || this.engine.isSourceTransitioning()) {
      return true;
    }
    if (this.progressSeenForOpen) {
      return false;
    }
    if (this.seekIntentSet) {
      // A deliberate seek is a real position intent even before playback.
      return false;
    }
    return Math.round(positionMs) <= 0;
  }

  private startPositionFor(item: MediaItem): number {
    if (item.startPositionMs > 0) {
      return item.startPositionMs;
    }
    const saved: number | undefined = this.resumePositions.get(item.id);
    return saved !== undefined ? saved : 0;
  }

  setQueue(items: MediaItem[], startIndex: number = 0): void {
    this.replaceQueue(items, startIndex);
  }

  setPlaylistQueue(ids: string[], startIndex: number): void {
    this.replaceQueue(ids, startIndex);
  }

  playlistIdAt(index: number): string {
    const entry: MediaItem | string | undefined = this.queueValue[index];
    return typeof entry === 'string' ? entry : '';
  }

  playlistIndexOf(id: string): number {
    return this.playlistIndices.get(id) ?? -1;
  }

  get playlistRevision(): number {
    return this.playlistRevisionValue;
  }

  get playlistOrder(): PlaylistOrder {
    return this.playlistShuffle.order;
  }

  setPlaylistOrder(order: PlaylistOrder, revision: number): boolean {
    const current: string = this.playlistIdAt(this.currentIndexValue);
    if (this.released || this.retiringPlaylistItem || revision !== this.playlistRevisionValue || current.length === 0 ||
      order === this.playlistOrder) {
      return false;
    }
    this.playlistShuffle.setOrder(order, current);
    this.playlistRevisionValue++;
    return true;
  }

  shuffleNavigation(direction: number, wrap: boolean): ShuffleNavigation | undefined {
    if (this.playlistOrder !== PlaylistOrder.SHUFFLE || (direction !== -1 && direction !== 1)) {
      return undefined;
    }
    return this.playlistShuffle.navigation(direction, wrap, this.playlistIdAt(this.currentIndexValue));
  }

  recordPlaylistStart(item: MediaItem, target?: ShuffleTarget): void {
    if (this.currentItemValue === item && this.playlistIdAt(this.currentIndexValue) === item.id) {
      this.playlistShuffle.started(item.id, target);
    }
  }

  playlistSnapshot(): PlaylistQueueSnapshot {
    const snapshot: PlaylistQueueSnapshot = new PlaylistQueueSnapshot();
    snapshot.revision = this.playlistRevisionValue;
    snapshot.currentId = this.playlistIdAt(this.currentIndexValue);
    snapshot.order = this.playlistOrder;
    for (const item of this.queueValue) {
      if (typeof item === 'string') {
        snapshot.ids.push(item);
      }
    }
    const navigation: ShuffleNavigation | undefined = this.shuffleNavigation(1, true);
    if (navigation !== undefined) {
      for (let next: ShuffleTarget | undefined = navigation.take(); next !== undefined; next = navigation.take()) {
        snapshot.shuffleNextIds.push(next.id);
      }
    }
    return snapshot;
  }

  editPlaylistItem(id: string, neighborId: string, revision: number): boolean {
    const currentId: string = this.playlistIdAt(this.currentIndexValue);
    if (this.released || this.retiringPlaylistItem || revision !== this.playlistRevisionValue ||
      (id === currentId && neighborId.length === 0) || id === neighborId) {
      return false;
    }
    const from: number = this.queueValue.indexOf(id);
    const to: number = this.queueValue.indexOf(neighborId);
    if (from < 0 || (neighborId.length > 0 && to < 0)) {
      return false;
    }
    // Update the order, current index and the pending switch fence in one turn.
    this.queueValue.splice(from, 1);
    if (neighborId.length > 0) {
      this.queueValue.splice(to, 0, id);
    } else {
      this.playlistShuffle.remove(id);
    }
    this.refreshPlaylistIndices();
    this.currentIndexValue = this.playlistIndexOf(currentId);
    this.playlistRevisionValue++;
    return true;
  }

  async removePlaylistItems(ids: string[], revision: number, canCommit: () => boolean): Promise<PlaylistRemoval> {
    const result: PlaylistRemoval = new PlaylistRemoval();
    if (this.released || this.retiringPlaylistItem || revision !== this.playlistRevisionValue || !canCommit()) {
      return result;
    }
    const removed: Set<string> = new Set<string>(ids.filter((id: string): boolean => this.playlistIndexOf(id) >= 0));
    if (removed.size === 0) {
      return result;
    }
    const currentId: string = this.playlistIdAt(this.currentIndexValue);
    if (!removed.has(currentId)) {
      this.applyPlaylistRemoval(removed, currentId);
      this.playlistRevisionValue++;
      result.removed = removed.size;
      return result;
    }

    this.retiringPlaylistItem = true;
    const retireRevision: number = ++this.playlistRevisionValue;
    const retiredIndex: number = this.currentIndexValue;
    this.playIntentSeq++;
    this.hlsSourceIntent++;
    this.engine.retireCheckedHls(true);
    try {
      return await this.enqueue(async (): Promise<PlaylistRemoval> => {
        if (this.released || this.playlistRevisionValue !== retireRevision || !canCommit()) {
          return result;
        }
        this.setWantsPlay(false, 'queue-remove');
        this.failSeekWaiters();
        await this.engine.reset(undefined, -1, true);
        if (this.released || this.playlistRevisionValue !== retireRevision) {
          return result;
        }
        let nextIndex: number = 0;
        for (let index: number = 0; index < retiredIndex; index++) {
          if (!removed.has(this.playlistIdAt(index))) {
            nextIndex++;
          }
        }
        this.currentItemValue = undefined;
        this.startupGate = undefined;
        this.lastOpenStartMs = 0;
        this.progressSeenForOpen = false;
        this.seekIntentSet = false;
        this.readyPlayIssued = false;
        this.applyPlaylistRemoval(removed, '');
        result.removed = removed.size;
        result.retiredCurrent = true;
        result.nextIndex = nextIndex < this.queueValue.length ? nextIndex : -1;
        if (this.playlistOrder === PlaylistOrder.SHUFFLE && this.playlistIndices.size > 0) {
          result.nextShuffle = this.playlistShuffle.navigation(1, true, '', currentId);
        }
        const snapshot: PlaybackSnapshot = this.snapshot();
        const event: PlayerEvent = {
          kind: PlayerEventKind.STATE, snapshot, message: 'queue-item-removed', error: undefined, trackIndex: -1
        };
        this.notifyListeners(event, snapshot);
        return result;
      });
    } finally {
      this.retiringPlaylistItem = false;
    }
  }

  private applyPlaylistRemoval(removed: Set<string>, currentId: string): void {
    this.queueValue = this.queueValue.filter((item: MediaItem | string): boolean =>
      typeof item !== 'string' || !removed.has(item));
    this.playlistShuffle.removeItems(removed);
    this.refreshPlaylistIndices();
    this.currentIndexValue = this.playlistIndexOf(currentId);
  }

  private replaceQueue(items: (MediaItem | string)[], startIndex: number): void {
    this.queueValue = items.slice();
    this.refreshPlaylistIndices();
    this.playlistShuffle.reset(Array.from(this.playlistIndices.keys()));
    this.playlistRevisionValue++;
    if (items.length === 0) {
      this.currentIndexValue = -1;
      return;
    }
    this.currentIndexValue = Math.max(0, Math.min(startIndex, items.length - 1));
  }

  private refreshPlaylistIndices(): void {
    this.playlistIndices.clear();
    for (let index: number = 0; index < this.queueValue.length; index++) {
      const item: MediaItem | string = this.queueValue[index];
      if (typeof item === 'string' && !this.playlistIndices.has(item)) {
        this.playlistIndices.set(item, index);
      }
    }
  }

  async openItemAt(index: number): Promise<void> {
    if (index < 0 || index >= this.queueValue.length) {
      throw new Error('queue index out of range: ' + index);
    }
    // openItem() publishes the index in the same queued step that commits the
    // item identity; see the duplicate-object caveat there.
    const item: MediaItem | string = this.queueValue[index];
    if (typeof item === 'string') {
      throw new Error('playlist item needs a source');
    }
    await this.openItem(item);
  }

  async openItem(item: MediaItem, startOverrideMs: number = -1, beforeOpen?: () => boolean,
    startup?: PlaybackStartGate): Promise<void> {
    if (this.released) {
      throw new Error('controller released');
    }
    const networkEpoch: number = PrivacyConsentService.instance().networkEpoch();
    if (item.spec.kind === MediaKind.URL && networkEpoch < 0 && startup === undefined) {
      throw new NetworkConsentError();
    }
    this.playIntentSeq++;
    const sourceIntent: number = ++this.hlsSourceIntent;
    this.engine.retireCheckedHls(true);
    const selection: CheckedHlsAuthorization | undefined = item.spec.checkedHls;
    if (this.pendingHls !== selection) {
      this.pendingHls?.retire?.();
    }
    this.pendingHls = selection;
    try {
      await this.enqueue(async (): Promise<void> => {
        if (selection !== undefined && sourceIntent !== this.hlsSourceIntent) {
          return;
        }
        await this.openItemInQueue(item, startOverrideMs, true, networkEpoch, beforeOpen, startup);
      });
    } finally {
      if (sourceIntent === this.hlsSourceIntent) {
        this.pendingHls = undefined;
      }
    }
  }

  private async openItemInQueue(item: MediaItem, startOverrideMs: number, playWhenReady: boolean = true,
    networkEpoch: number = PrivacyConsentService.instance().networkEpoch(), beforeOpen?: () => boolean,
    startup?: PlaybackStartGate): Promise<void> {
    const sourceIntent: number = this.hlsSourceIntent;
    if (this.released) {
      return;
    }
    const gate: PlaybackStartGate | undefined = startup ??
      (item === this.currentItemValue && !this.canReportProgress() ? this.startupGate : undefined);
    if (gate !== undefined && !gate.verify()) {
      return;
    }
    if (item.spec.kind === MediaKind.URL && gate === undefined &&
      !PrivacyConsentService.instance().isCurrent(networkEpoch)) {
      throw new NetworkConsentError();
    }
    if (beforeOpen !== undefined && !beforeOpen()) {
      return;
    }
    const outgoing: PlaybackSnapshot = this.snapshot();
    if (outgoing.avState !== 'stopped' && !this.shouldSkipUnstartedSave(outgoing.positionMs)) {
      this.saveResumePosition(outgoing.state === PlayerState.ENDED ? 0 : outgoing.positionMs);
    }
    this.engine.recordCommand('open');
    // Retire the outgoing player's events before publishing the new identity.
    this.engine.markSourceTransition();
    if (item.spec.checkedHls !== undefined && (this.released || sourceIntent !== this.hlsSourceIntent)) {
      return;
    }
    const queueIndex: number = this.playlistIndices.size > 0 ? this.playlistIndexOf(item.id) :
      this.queueValue.indexOf(item);
    if (queueIndex >= 0) {
      this.currentIndexValue = queueIndex;
    }
    const outgoingHls: CheckedHlsAuthorization | undefined = this.currentItemValue?.spec.checkedHls;
    if (outgoingHls !== item.spec.checkedHls) {
      outgoingHls?.retire?.();
    }
    this.currentItemValue = item;
    this.startupGate = gate;
    let startMs: number = 0;
    if (!item.spec.isLive()) {
      startMs = startOverrideMs >= 0 ? Math.max(0, Math.round(startOverrideMs)) : this.startPositionFor(item);
    }
    this.lastOpenStartMs = startMs;
    this.progressSeenForOpen = false;
    this.seekIntentSet = false;
    this.setWantsPlay(playWhenReady, 'open-item');
    this.readyPlayIssued = false;
    this.log('open item start=' + startMs + 'ms source=' + item.spec.logLabel());
    try {
      const openPromise: Promise<void> =
        this.engine.open(item.spec, new OpenOptions(false, startMs), networkEpoch, undefined, gate);
      this.lastOpenEngineIntent = this.engine.getOpenIntentSeq();
      await openPromise;
    } catch (err) {
      this.log('open failed code=' + (err as BusinessError).code);
      this.setWantsPlay(false, 'open-failed');
      throw err as Error;
    }
  }

  async retry(): Promise<void> {
    const item: MediaItem | undefined = this.currentItemValue;
    if (item !== undefined) {
      await this.openItem(item, this.retryPositionMs());
    }
  }

  retryPositionMs(): number {
    let target: number = this.snapshot().positionMs;
    if (this.engine.isSourceTransitioning() || !this.progressSeenForOpen) {
      target = this.lastOpenStartMs;
      if (!this.seekIntentSet) {
        const engineIntent: number = this.engine.getOpenIntentSeq();
        const engineTarget: number = this.engine.getRequestedStartPositionMs();
        if (engineIntent > this.lastOpenEngineIntent) {
          target = engineTarget;
        } else {
          target = Math.max(target, engineTarget);
        }
      }
    }
    // An explicit 0 must not fall through to startPositionFor()/resume map.
    return Math.max(0, Math.round(target));
  }

  async play(): Promise<void> {
    if (this.released) {
      return;
    }
    const intent: number = ++this.playIntentSeq;
    const cancelled = (): boolean => this.released || intent !== this.playIntentSeq;
    await this.enqueue(async (): Promise<void> => {
      if (cancelled()) {
        return;
      }
      this.engine.recordCommand('play');
      const item: MediaItem | undefined = this.currentItemValue;
      if (this.engine.avState === 'stopped' && item !== undefined) {
        const stoppedAt: number | undefined = this.resumePositions.get(item.id);
        await this.openItemInQueue(item, stoppedAt !== undefined ? stoppedAt : this.lastOpenStartMs);
        return;
      }
      if (this.snapshotValue.state === PlayerState.ENDED) {
        if (item?.spec.isLive() === true) {
          await this.openItemInQueue(item, 0);
          return;
        }
        let zeroConfirmed: boolean = false;
        if (this.engine.getSeekRecoveryPositionMs() < 0 && await this.waitSeekIdle(2000, cancelled, false)) {
          this.engine.recordCommand('seek', 'target_ms=0');
          zeroConfirmed = await this.seekAndConfirm(0, 2000, cancelled);
        }
        if (cancelled()) {
          return;
        }
        if (!zeroConfirmed) {
          if (item !== undefined && this.engine.getSeekRecoveryPositionMs() >= 0) {
            await this.openItemInQueue(item, 0);
          }
          return;
        }
      }
      this.setWantsPlay(true, 'command-play');
      this.engine.play();
    });
  }

  async pause(): Promise<void> {
    if (this.released) {
      return;
    }
    this.playIntentSeq++;
    await this.enqueue(async (): Promise<void> => {
      this.engine.recordCommand('pause');
      this.setWantsPlay(false, 'command-pause');
      this.engine.pause();
    });
  }

  async togglePlayPause(): Promise<void> {
    const state: PlayerState = this.snapshotValue.state;
    if (state === PlayerState.PLAYING || state === PlayerState.BUFFERING) {
      await this.pause();
    } else {
      await this.play();
    }
  }

  seek(positionMs: number, isCancelled: () => boolean = (): boolean => false): Promise<boolean> {
    return this.seekVerified(positionMs, 2500, isCancelled);
  }

  private resolveSeekWaiters(requestId: number, actualMs: number): void {
    const kept: SeekWaiter[] = [];
    for (let i = 0; i < this.seekWaiters.length; i++) {
      const waiter: SeekWaiter = this.seekWaiters[i];
      if (waiter.id !== requestId) {
        kept.push(waiter);
        continue;
      }
      if (waiter.timer >= 0) {
        clearTimeout(waiter.timer);
      }
      const landed: boolean = Math.abs(actualMs - waiter.target) <= SEEK_WAITER_TOLERANCE_MS;
      waiter.resolve(landed && !waiter.isCancelled());
    }
    this.seekWaiters = kept;
  }

  private failSeekWaiter(requestId: number): void {
    const kept: SeekWaiter[] = [];
    for (let i = 0; i < this.seekWaiters.length; i++) {
      if (this.seekWaiters[i].id !== requestId) {
        kept.push(this.seekWaiters[i]);
        continue;
      }
      if (this.seekWaiters[i].timer >= 0) {
        clearTimeout(this.seekWaiters[i].timer);
      }
      this.seekWaiters[i].resolve(false);
    }
    this.seekWaiters = kept;
  }

  private failSeekWaiters(): void {
    const waiters: SeekWaiter[] = this.seekWaiters;
    this.seekWaiters = [];
    for (let i = 0; i < waiters.length; i++) {
      if (waiters[i].timer >= 0) {
        clearTimeout(waiters[i].timer);
      }
      waiters[i].resolve(false);
    }
  }

  /** Runs inside the command queue and blocks it until this request settles. */
  private seekAndConfirm(target: number, timeoutMs: number,
    isCancelled: () => boolean): Promise<boolean> {
    this.failSeekWaiters();
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      const waiter: SeekWaiter = new SeekWaiter();
      waiter.target = target;
      waiter.isCancelled = isCancelled;
      waiter.resolve = resolve;
      waiter.timer = setTimeout((): void => {
        this.engine.timeoutSeek(waiter.id);
        this.failSeekWaiter(waiter.id);
      }, timeoutMs);
      this.seekWaiters.push(waiter);
      waiter.id = this.engine.seekExact(target);
      if (waiter.id < 0) {
        this.failSeekWaiter(waiter.id);
      }
    });
  }

  private async waitSeekIdle(timeoutMs: number, isCancelled: () => boolean, restoring: boolean): Promise<boolean> {
    const started: number = Date.now();
    while (this.engine.isSeekPending() || (restoring && this.snapshotValue.state === PlayerState.PREPARING)) {
      if (isCancelled() || this.released) {
        return false;
      }
      if (Date.now() - started > timeoutMs) {
        this.engine.timeoutSeek();
        return false;
      }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 100);
      });
    }
    return !isCancelled();
  }

  private enqueueSeekConfirmed(target: number, timeoutMs: number,
    isCancelled: () => boolean, allowReopen: boolean): Promise<boolean> {
    return this.enqueue(async (): Promise<boolean> => {
      if (isCancelled() || this.released || this.currentItemValue?.spec.isLive() === true) {
        return false;
      }
      const item: MediaItem | undefined = this.currentItemValue;
      const recoveryPosition: number = this.engine.getSeekRecoveryPositionMs();
      const restoring: boolean = recoveryPosition >= 0 && item !== undefined && allowReopen;
      if (recoveryPosition >= 0 && !restoring) {
        return false;
      }
      if (restoring && item !== undefined) {
        try {
          await this.openItemInQueue(item, recoveryPosition, this.wantsPlay);
        } catch (err) {
          return false;
        }
      }
      if (!await this.waitSeekIdle(2500, isCancelled, restoring)) {
        return false;
      }
      const duration: number = this.snapshotValue.durationMs;
      const effectiveTarget: number = duration > 0 ? Math.max(0, Math.min(target, duration - 200)) : target;
      this.engine.recordCommand('seek', 'target_ms=' + effectiveTarget);
      const confirmed: boolean = await this.seekAndConfirm(effectiveTarget, timeoutMs, isCancelled);
      if (confirmed) {
        this.lastOpenStartMs = this.engine.snapshot().positionMs;
        this.seekIntentSet = true;
      }
      return confirmed;
    });
  }

  /**
   * Seeks and waits for this exact engine request id (seekDone/onSeekFailed/
   * timeout). All seeks, including ordinary ones, share the command queue so
   * two engine seek requests are never in flight at once.
   */
  async seekVerified(positionMs: number, timeoutMs: number = 2500,
    isCancelled: () => boolean = (): boolean => false, allowReopen: boolean = true): Promise<boolean> {
    if (this.released || !Number.isFinite(positionMs)) {
      return false;
    }
    const target: number = Math.max(0, Math.round(positionMs));
    return this.enqueueSeekConfirmed(target, timeoutMs, isCancelled, allowReopen);
  }

  private async playVerified(timeoutMs: number, isCancelled: () => boolean): Promise<boolean> {
    if (isCancelled()) {
      return false;
    }
    const ok: boolean = await this.enqueue(async (): Promise<boolean> => {
      if (isCancelled() || this.released) {
        return false;
      }
      return this.engine.playAndWait(timeoutMs);
    });
    if (!ok || isCancelled()) {
      return false;
    }
    const state: string = this.snapshotValue.state as string;
    return state !== 'error' && state !== 'ended';
  }

  /**
   * Completed-state undo: verify a zero seek, wait for the underlying play
   * promise to settle in a non-ended state, then verify the seek back.
   */
  async replayVerified(positionMs: number, timeoutMs: number = 5000,
    isCancelled: () => boolean = (): boolean => false, allowReopen: boolean = true): Promise<boolean> {
    if (this.released || isCancelled()) {
      return false;
    }
    const intent: number = this.playIntentSeq;
    const cancelled = (): boolean => isCancelled() || intent !== this.playIntentSeq;
    const zeroOk: boolean = await this.seekVerified(0, 2000, cancelled, allowReopen);
    const zeroState: string = this.snapshotValue.state as string;
    if (!zeroOk || cancelled() || zeroState === 'error') {
      return false;
    }
    const playOk: boolean = await this.playVerified(2500, cancelled);
    if (!playOk || cancelled()) {
      return false;
    }
    const target: number = Math.max(0, Math.round(positionMs));
    if (target <= 1) {
      return true;
    }
    const ok: boolean = await this.seekVerified(target, timeoutMs, cancelled, allowReopen);
    if (!ok || cancelled()) {
      return false;
    }
    const finalState: string = this.snapshotValue.state as string;
    return finalState !== 'error' && finalState !== 'ended';
  }

  seekBy(deltaMs: number): Promise<boolean> {
    return this.seek(this.snapshotValue.positionMs + deltaMs);
  }

  async setSpeed(rate: number): Promise<void> {
    if (this.released) {
      return;
    }
    await this.enqueue(async (): Promise<void> => {
      this.engine.recordCommand('speed', 'rate=' + rate);
      this.engine.setSpeed(rate);
    });
  }

  /** F2 additive passthrough: application-gain volume (0..1). */
  setVolume(volume: number): void {
    if (this.released) {
      return;
    }
    this.engine.setVolume(volume);
  }

  /** F2 additive passthrough: AVPlayer video scale type (contain/crop). */
  setVideoScaleType(type: media.VideoScaleType): void {
    if (this.released) {
      return;
    }
    this.engine.setVideoScaleType(type);
  }

  async selectTrack(trackIndex: number): Promise<void> {
    if (this.released) {
      return;
    }
    await this.enqueue(async (): Promise<void> => {
      await this.engine.selectTrack(trackIndex);
    });
  }

  async selectEmbeddedSubtitle(trackIndex: number): Promise<void> {
    const item: MediaItem | undefined = this.currentItemValue;
    if (this.released || item === undefined) {
      throw new Error('当前无法切换内嵌字幕');
    }
    await this.engine.selectEmbeddedSubtitle(trackIndex);
    if (this.released || item !== this.currentItemValue) {
      throw new Error('片源已切换');
    }
  }

  async addSubtitle(spec: SubtitleSpec): Promise<void> {
    if (this.released) {
      return;
    }
    await this.enqueue(async (): Promise<void> => {
      await this.engine.addSubtitle(spec);
    });
  }

  attachSurface(surfaceId: string, epoch: number, leaseId: string = ''): boolean {
    if (this.released) {
      return false;
    }
    const accepted: boolean = this.engine.attachSurface(surfaceId, epoch, leaseId);
    this.log('surface attach accepted=' + accepted + ' epoch=' + epoch + ' lease=' + leaseId);
    return accepted;
  }

  detachSurface(surfaceId: string, epoch: number, leaseId: string = '', reason: string = 'lost'): void {
    if (this.released) {
      return;
    }
    this.engine.detachSurface(surfaceId, epoch, leaseId, reason);
    this.log('surface detach epoch=' + epoch + ' lease=' + leaseId + ' reason=' + reason);
  }

  private retireHlsSelection(): void {
    const pending: CheckedHlsAuthorization | undefined = this.pendingHls;
    this.pendingHls = undefined;
    const current: CheckedHlsAuthorization | undefined = this.currentItemValue?.spec.checkedHls;
    if (pending !== current) {
      pending?.retire?.();
    }
    current?.retire?.();
  }

  async stop(): Promise<void> {
    if (this.released) {
      return;
    }
    this.playIntentSeq++;
    this.hlsSourceIntent++;
    this.engine.retireCheckedHls();
    this.retireHlsSelection();
    await this.enqueue(async (): Promise<void> => {
      this.setWantsPlay(false, 'command-stop');
      const snapshot: PlaybackSnapshot = this.snapshot();
      if (snapshot.avState !== 'stopped' && !this.shouldSkipUnstartedSave(snapshot.positionMs)) {
        this.saveResumePosition(snapshot.state === PlayerState.ENDED ? 0 : snapshot.positionMs);
      }
      await this.engine.stop();
    });
  }

  async reset(): Promise<void> {
    if (this.released) {
      return;
    }
    this.playIntentSeq++;
    this.hlsSourceIntent++;
    this.engine.retireCheckedHls();
    this.retireHlsSelection();
    await this.enqueue(async (): Promise<void> => {
      this.setWantsPlay(false, 'command-reset');
      await this.engine.reset();
      this.snapshotValue = this.refreshSnapshotFromEngine(this.engine.snapshot());
    });
  }

  /** Debounced position flush for lifecycle/exit paths. */
  saveProgress(): void {
    const snapshot: PlaybackSnapshot = this.snapshot();
    if (snapshot.state === PlayerState.ENDED || this.shouldSkipUnstartedSave(snapshot.positionMs)) {
      return;
    }
    this.saveResumePosition(snapshot.positionMs);
  }

  async dispatch(command: PlayerCommand): Promise<void> {
    if (command.kind === PlayerCommandKind.RELEASE) {
      await this.release();
      return;
    }
    if (this.released) {
      this.log('command dropped: controller released kind=' + command.kind);
      return;
    }
    if (command.kind === PlayerCommandKind.OPEN) {
      const item: MediaItem | undefined = command.item;
      if (item !== undefined) {
        await this.openItem(item);
      }
      return;
    }
    if (command.kind === PlayerCommandKind.PLAY) {
      await this.play();
    } else if (command.kind === PlayerCommandKind.PAUSE) {
      await this.pause();
    } else if (command.kind === PlayerCommandKind.SEEK) {
      this.sessionEditSeq++;
      await this.seek(command.positionMs);
    } else if (command.kind === PlayerCommandKind.SET_SPEED) {
      this.sessionEditSeq++;
      await this.setSpeed(command.rate);
    } else if (command.kind === PlayerCommandKind.SELECT_TRACK) {
      await this.selectTrack(command.trackIndex);
    } else if (command.kind === PlayerCommandKind.ADD_SUBTITLE) {
      const subtitle: SubtitleSpec | undefined = command.subtitle;
      if (subtitle !== undefined) {
        await this.addSubtitle(subtitle);
      }
    } else if (command.kind === PlayerCommandKind.STOP) {
      await this.stop();
    } else if (command.kind === PlayerCommandKind.RESET) {
      await this.reset();
    } else if (command.kind === PlayerCommandKind.RECOVER_SURFACE) {
      await this.retry();
    }
  }

  release(): Promise<void> {
    if (this.releaseInFlight !== undefined) {
      return this.releaseInFlight;
    }
    if (this.releaseCompleted) {
      return Promise.resolve();
    }
    let finish: () => void = () => {};
    let fail: (error: Error) => void = (_error: Error): void => {};
    const attempt = new Promise<void>((resolve: () => void, reject: (error: Error) => void): void => {
      finish = resolve;
      fail = reject;
    });
    this.releaseInFlight = attempt;
    this.releaseOnce().then((): void => {
      this.releaseCompleted = true;
      this.releaseInFlight = undefined;
      finish();
    }, (error: Error): void => {
      this.releaseInFlight = undefined;
      fail(error);
    });
    return attempt;
  }

  private async releaseOnce(): Promise<void> {
    if (!this.released) {
      this.released = true;
      this.setWantsPlay(false, 'controller-release');
      this.saveProgress();
      this.log('release requested');
    }
    const releasing: Promise<void> = this.engine.release();
    this.retireHlsSelection();
    await releasing;
    this.snapshotValue = this.engine.snapshot();
    const event: PlayerEvent = {
      kind: PlayerEventKind.STATE,
      snapshot: this.snapshotValue,
      message: 'controller-release',
      error: undefined,
      trackIndex: -1
    };
    this.notifyListeners(event, this.snapshotValue);
    this.listeners = [];
  }
}
