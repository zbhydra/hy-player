import { common } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  MediaItem, MediaKind, OpenOptions, PlaybackSnapshot, PlayerCommand, PlayerCommandKind,
  PlayerErrorStage, PlayerEvent, PlayerEventKind, PlayerEventListener, PlayerState, SubtitleSpec
} from '../core/player/PlayerTypes';
import { AvPlayerCallbacks, AvPlayerEngine, PlaybackStartGate } from './AvPlayerEngine';
import { MediaSourceResolver } from './MediaSourceResolver';
import { SeekableByteSource } from '../core/player/SeekableByteSource';
import { NetworkProxy } from '../features/network/NetworkProxy';
import { NetworkConsentError } from '../features/privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlayerController';
const RESUME_SAVE_INTERVAL_MS: number = 1000;
const SEEK_WAITER_TOLERANCE_MS: number = 500;

class SeekWaiter {
  id: number = -1; target: number = 0; timer: number = -1; settled: boolean = false;
  isCancelled: () => boolean = (): boolean => false;
  resolve: (ok: boolean) => void = (): void => {};
}

export class PlayerController {
  private engine: AvPlayerEngine;
  private resolver: MediaSourceResolver;
  private listeners: PlayerEventListener[] = [];
  private queueValue: MediaItem[] = [];
  private currentIndexValue: number = -1;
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
  private idleWaiters: Set<() => void> = new Set<() => void>();
  private playIntentSeq: number = 0;
  private sessionEditSeq: number = 0;

  constructor(context: common.UIAbilityContext) {
    this.resolver = new MediaSourceResolver(context, (url: string): SeekableByteSource | undefined =>
      NetworkProxy.instance().rangeSourceFor(url));
    const noop = (): void => {};
    const callbacks: AvPlayerCallbacks = {
      onState: noop, onError: noop, onTime: noop, onVideoSize: noop, onFirstFrame: noop,
      onTracks: noop, onRate: noop, onLog: noop, onRenderClear: noop, onSurfaceRebound: noop,
      onSeekDone: (id: number, _req: number, actualMs: number): void => { this.resolveSeekWaiters(id, actualMs); this.wakeIdleWaiters(); },
      onSeekFailed: (id: number): void => { this.failSeekWaiter(id); this.wakeIdleWaiters(); }
    };
    this.engine = new AvPlayerEngine(callbacks, this.resolver);
    this.engine.setEventListener((e: PlayerEvent): void => this.onEngineEvent(e));
    this.snapshotValue = this.engine.snapshot();
  }

  get state(): PlayerState { return this.snapshotValue.state; }
  get currentItem(): MediaItem | undefined { return this.currentItemValue; }
  get queue(): MediaItem[] { return this.queueValue.slice(); }
  get currentIndex(): number { return this.currentIndexValue; }
  get playbackIntent(): number { return this.playIntentSeq + this.sessionEditSeq; }
  get engineState(): string { return this.engine.avState; }

  addListener(l: PlayerEventListener): void { if (this.listeners.indexOf(l) < 0) { this.listeners.push(l); } }
  removeListener(l: PlayerEventListener): void { const i = this.listeners.indexOf(l); if (i >= 0) { this.listeners.splice(i, 1); } }
  snapshot(): PlaybackSnapshot { return this.refreshSnapshotFromEngine(this.engine.snapshot()); }
  isSourceTransitioning(): boolean { return this.engine.isSourceTransitioning(); }
  ownsFileDescriptor(fd: number): boolean { return this.engine.ownsFileDescriptor(fd); }
  canReportProgress(): boolean { return this.startupGate === undefined || this.startupGate.started; }

  private async enqueue<T>(task: () => Promise<T>): Promise<T> {
    const prev: Promise<void> = this.opTail;
    let releaseGate: () => void = (): void => {};
    this.opTail = new Promise<void>((r: () => void): void => { releaseGate = r; });
    await prev;
    try { return await task(); } finally { releaseGate(); }
  }

  private refreshSnapshotFromEngine(base: PlaybackSnapshot): PlaybackSnapshot {
    const item: MediaItem | undefined = this.currentItemValue;
    if (item !== undefined) { base.itemId = item.id; base.title = item.title; }
    base.queueIndex = this.currentIndexValue; base.queueLength = this.queueValue.length;
    this.snapshotValue = base;
    return base;
  }

  private onEngineEvent(event: PlayerEvent): void {
    if (this.startupGate?.started === true) { this.startupGate = undefined; }
    const snap: PlaybackSnapshot = this.refreshSnapshotFromEngine(event.snapshot);
    if (event.kind === PlayerEventKind.STATE) {
      if (snap.state === PlayerState.PREPARING && this.engine.isSourceTransitioning()) {
        this.progressSeenForOpen = false; this.seekIntentSet = false; this.readyPlayIssued = false;
      }
      if (snap.state === PlayerState.READY) {
        if (this.wantsPlay && !this.readyPlayIssued) { this.readyPlayIssued = true; this.engine.play(); }
      } else if (snap.state === PlayerState.PLAYING) {
        this.wantsPlay = true; this.readyPlayIssued = true; this.maybeSaveResumePosition(snap, false);
      } else if (snap.state === PlayerState.PAUSED) {
        this.wantsPlay = false; this.maybeSaveResumePosition(snap, false);
      } else if (snap.state === PlayerState.ENDED) {
        this.wantsPlay = false; this.saveResumePosition(0);
      } else if (snap.state === PlayerState.ERROR) {
        this.wantsPlay = false; this.maybeSaveResumePosition(snap, true);
      }
      this.wakeIdleWaiters();
    } else if (event.kind === PlayerEventKind.TIME) {
      this.progressSeenForOpen = true; this.maybeSaveResumePosition(snap, false);
    } else if (event.kind === PlayerEventKind.ENDED) {
      this.wantsPlay = false;
    } else if (event.kind === PlayerEventKind.ERROR) {
      this.wantsPlay = false;
      if (event.error?.stage === PlayerErrorStage.SEEK) { this.failSeekWaiters(); }
      this.wakeIdleWaiters();
    }
    this.notifyListeners(event, snap);
  }

  private notifyListeners(event: PlayerEvent, snap: PlaybackSnapshot): void {
    const out: PlayerEvent = { kind: event.kind, snapshot: snap, message: event.message, error: event.error, trackIndex: event.trackIndex };
    for (const l of this.listeners.slice()) {
      try { l(out); } catch (err) { hilog.error(DOMAIN, TAG, 'listener failed code=%{public}d', (err as BusinessError).code ?? 0); }
    }
  }

  private saveResumePosition(positionMs: number): void {
    const item: MediaItem | undefined = this.currentItemValue;
    if (item === undefined || item.spec.isLive() || !Number.isFinite(positionMs)) { return; }
    this.resumePositions.set(item.id, Math.max(0, Math.round(positionMs)));
    this.lastResumeSaveAtMs = Date.now();
  }

  private maybeSaveResumePosition(snap: PlaybackSnapshot, force: boolean): void {
    if (this.currentItemValue === undefined || snap.state === PlayerState.ENDED || this.shouldSkipUnstartedSave(snap.positionMs)) { return; }
    if (!force && Date.now() - this.lastResumeSaveAtMs < RESUME_SAVE_INTERVAL_MS) { return; }
    this.saveResumePosition(snap.positionMs);
  }

  private shouldSkipUnstartedSave(positionMs: number): boolean {
    if (!this.canReportProgress() || this.engine.isSourceTransitioning()) { return true; }
    return !(this.progressSeenForOpen || this.seekIntentSet) && Math.round(positionMs) <= 0;
  }

  setQueue(items: MediaItem[], startIndex: number = 0): void {
    this.queueValue = items.slice();
    this.currentIndexValue = items.length === 0 ? -1 : Math.max(0, Math.min(startIndex, items.length - 1));
  }

  async openItemAt(index: number): Promise<void> {
    if (index < 0 || index >= this.queueValue.length) { throw new Error('queue index out of range: ' + index); }
    await this.openItem(this.queueValue[index]);
  }

  async openItem(item: MediaItem, startOverrideMs: number = -1, beforeOpen?: () => boolean, startup?: PlaybackStartGate): Promise<void> {
    if (this.released) { throw new Error('controller released'); }
    const networkEpoch: number = PrivacyConsentService.instance().networkEpoch();
    if (item.spec.kind === MediaKind.URL && networkEpoch < 0 && startup === undefined) { throw new NetworkConsentError(); }
    this.playIntentSeq++;
    await this.enqueue((): Promise<void> => this.openItemInQueue(item, startOverrideMs, true, networkEpoch, beforeOpen, startup));
  }

  private async openItemInQueue(item: MediaItem, startOverrideMs: number, playWhenReady: boolean = true,
    networkEpoch: number = PrivacyConsentService.instance().networkEpoch(), beforeOpen?: () => boolean,
    startup?: PlaybackStartGate): Promise<void> {
    if (this.released) { return; }
    const gate: PlaybackStartGate | undefined = startup ?? (item === this.currentItemValue && !this.canReportProgress() ? this.startupGate : undefined);
    if (gate !== undefined && !gate.verify()) { return; }
    if (item.spec.kind === MediaKind.URL && gate === undefined && !PrivacyConsentService.instance().isCurrent(networkEpoch)) {
      throw new NetworkConsentError();
    }
    if (beforeOpen !== undefined && !beforeOpen()) { return; }
    const outgoing: PlaybackSnapshot = this.snapshot();
    if (outgoing.avState !== 'stopped' && !this.shouldSkipUnstartedSave(outgoing.positionMs)) {
      this.saveResumePosition(outgoing.state === PlayerState.ENDED ? 0 : outgoing.positionMs);
    }
    this.engine.recordCommand('open'); this.engine.markSourceTransition();
    const qIdx: number = this.queueValue.indexOf(item);
    if (qIdx >= 0) { this.currentIndexValue = qIdx; }
    this.currentItemValue = item; this.startupGate = gate;
    const startMs: number = item.spec.isLive() ? 0 : (startOverrideMs >= 0 ? Math.max(0, Math.round(startOverrideMs)) :
      (item.startPositionMs > 0 ? item.startPositionMs : (this.resumePositions.get(item.id) ?? 0)));
    this.lastOpenStartMs = startMs; this.progressSeenForOpen = false; this.seekIntentSet = false;
    this.wantsPlay = playWhenReady; this.readyPlayIssued = false;
    try {
      const p: Promise<void> = this.engine.open(item.spec, new OpenOptions(false, startMs), networkEpoch, undefined, gate);
      this.lastOpenEngineIntent = this.engine.getOpenIntentSeq();
      await p;
    } catch (err) { this.wantsPlay = false; throw err as Error; }
  }

  async retry(): Promise<void> {
    if (this.currentItemValue !== undefined) { await this.openItem(this.currentItemValue, this.retryPositionMs()); }
  }

  retryPositionMs(): number {
    let target: number = this.snapshot().positionMs;
    if (this.engine.isSourceTransitioning() || !this.progressSeenForOpen) {
      target = this.lastOpenStartMs;
      if (!this.seekIntentSet) {
        const engineTarget: number = this.engine.getRequestedStartPositionMs();
        target = this.engine.getOpenIntentSeq() > this.lastOpenEngineIntent ? engineTarget : Math.max(target, engineTarget);
      }
    }
    return Math.max(0, Math.round(target));
  }

  async play(): Promise<void> {
    if (this.released) { return; }
    const intent: number = ++this.playIntentSeq;
    const cancelled = (): boolean => this.released || intent !== this.playIntentSeq;
    await this.enqueue(async (): Promise<void> => {
      if (cancelled()) { return; }
      this.engine.recordCommand('play');
      const item: MediaItem | undefined = this.currentItemValue;
      if (this.engine.avState === 'stopped' && item !== undefined) {
        await this.openItemInQueue(item, this.resumePositions.get(item.id) ?? this.lastOpenStartMs);
        return;
      }
      if (this.snapshotValue.state === PlayerState.ENDED) {
        if (item?.spec.isLive() === true) { await this.openItemInQueue(item, 0); return; }
        let zeroConfirmed: boolean = false;
        if (this.engine.getSeekRecoveryPositionMs() < 0 && await this.waitSeekIdle(2000, cancelled, false)) {
          this.engine.recordCommand('seek', 'target_ms=0');
          zeroConfirmed = await this.seekAndConfirm(0, 2000, cancelled);
        }
        if (cancelled()) { return; }
        if (!zeroConfirmed) {
          if (item !== undefined && this.engine.getSeekRecoveryPositionMs() >= 0) { await this.openItemInQueue(item, 0); }
          return;
        }
      }
      this.wantsPlay = true; this.engine.play();
    });
  }

  async pause(): Promise<void> {
    if (this.released) { return; }
    this.playIntentSeq++;
    await this.enqueue(async (): Promise<void> => { this.engine.recordCommand('pause'); this.wantsPlay = false; this.engine.pause(); });
  }

  async togglePlayPause(): Promise<void> {
    const st: PlayerState = this.snapshotValue.state;
    if (st === PlayerState.PLAYING || st === PlayerState.BUFFERING) { await this.pause(); } else { await this.play(); }
  }

  seek(positionMs: number, isCancelled: () => boolean = (): boolean => false): Promise<boolean> {
    this.engine.endScrub();
    return this.seekVerified(positionMs, 2500, isCancelled);
  }

  scrubSeek(positionMs: number): void {
    if (!this.released && Number.isFinite(positionMs)) { this.engine.scrubSeek(positionMs); }
  }

  endScrub(): void {
    if (!this.released) { this.engine.endScrub(); }
  }

  private settleWaiter(w: SeekWaiter, ok: boolean): void {
    if (w.settled) { return; }
    w.settled = true;
    if (w.timer >= 0) { clearTimeout(w.timer); w.timer = -1; }
    w.resolve(ok);
  }

  private resolveSeekWaiters(requestId: number, actualMs: number): void {
    this.seekWaiters = this.seekWaiters.filter((w: SeekWaiter): boolean => {
      if (w.id !== requestId && w.id !== -1) { return true; }
      this.settleWaiter(w, Math.abs(actualMs - w.target) <= SEEK_WAITER_TOLERANCE_MS && !w.isCancelled());
      return false;
    });
  }

  private failSeekWaiter(requestId: number): void {
    this.seekWaiters = this.seekWaiters.filter((w: SeekWaiter): boolean => {
      if (w.id !== requestId && w.id !== -1) { return true; }
      this.settleWaiter(w, false); return false;
    });
  }

  private failSeekWaiters(): void {
    const list: SeekWaiter[] = this.seekWaiters; this.seekWaiters = [];
    for (const w of list) { this.settleWaiter(w, false); }
  }

  private wakeIdleWaiters(): void { for (const cb of Array.from(this.idleWaiters)) { cb(); } }

  private seekAndConfirm(target: number, timeoutMs: number, isCancelled: () => boolean): Promise<boolean> {
    this.failSeekWaiters();
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      const w: SeekWaiter = new SeekWaiter();
      w.target = target; w.isCancelled = isCancelled; w.resolve = resolve;
      w.timer = setTimeout((): void => { this.engine.timeoutSeek(w.id); this.failSeekWaiter(w.id); }, timeoutMs);
      this.seekWaiters.push(w);
      w.id = this.engine.seekExact(target);
      if (w.id < 0 && !w.settled) { this.failSeekWaiter(w.id); }
    });
  }

  private waitSeekIdle(timeoutMs: number, isCancelled: () => boolean, restoring: boolean): Promise<boolean> {
    const busy = (): boolean => this.engine.isSeekPending() || (restoring && this.snapshotValue.state === PlayerState.PREPARING);
    if (!busy()) { return Promise.resolve(!isCancelled() && !this.released); }
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      let done: boolean = false;
      const finish = (ok: boolean): void => {
        if (done) { return; }
        done = true; clearTimeout(timer); this.idleWaiters.delete(check); resolve(ok);
      };
      const check = (): void => {
        if (isCancelled() || this.released) { finish(false); } else if (!busy()) { finish(true); }
      };
      const timer: number = setTimeout((): void => { this.engine.timeoutSeek(); finish(false); }, timeoutMs);
      this.idleWaiters.add(check); check();
    });
  }

  async seekVerified(positionMs: number, timeoutMs: number = 2500,
    isCancelled: () => boolean = (): boolean => false, allowReopen: boolean = true): Promise<boolean> {
    if (this.released || !Number.isFinite(positionMs)) { return false; }
    const target: number = Math.max(0, Math.round(positionMs));
    return this.enqueue(async (): Promise<boolean> => {
      if (isCancelled() || this.released || this.currentItemValue?.spec.isLive() === true) { return false; }
      const item: MediaItem | undefined = this.currentItemValue;
      const recovery: number = this.engine.getSeekRecoveryPositionMs();
      const restoring: boolean = recovery >= 0 && item !== undefined && allowReopen;
      if (recovery >= 0 && !restoring) { return false; }
      if (restoring && item !== undefined) {
        try { await this.openItemInQueue(item, recovery, this.wantsPlay); } catch { return false; }
      }
      if (!await this.waitSeekIdle(2500, isCancelled, restoring)) { return false; }
      const dur: number = this.snapshotValue.durationMs;
      const eff: number = dur > 0 ? Math.max(0, Math.min(target, dur - 200)) : target;
      this.engine.recordCommand('seek', 'target_ms=' + eff);
      const confirmed: boolean = await this.seekAndConfirm(eff, timeoutMs, isCancelled);
      if (confirmed) { this.lastOpenStartMs = this.engine.snapshot().positionMs; this.seekIntentSet = true; }
      return confirmed;
    });
  }

  private async playVerified(timeoutMs: number, isCancelled: () => boolean): Promise<boolean> {
    if (isCancelled()) { return false; }
    const ok: boolean = await this.enqueue(async (): Promise<boolean> =>
      (isCancelled() || this.released) ? false : this.engine.playAndWait(timeoutMs));
    const st: PlayerState = this.snapshotValue.state;
    return ok && !isCancelled() && st !== PlayerState.ERROR && st !== PlayerState.ENDED;
  }

  async replayVerified(positionMs: number, timeoutMs: number = 5000,
    isCancelled: () => boolean = (): boolean => false, allowReopen: boolean = true): Promise<boolean> {
    if (this.released || isCancelled()) { return false; }
    const intent: number = this.playIntentSeq;
    const cancelled = (): boolean => isCancelled() || intent !== this.playIntentSeq;
    if (!await this.seekVerified(0, 2000, cancelled, allowReopen) || cancelled() || this.snapshotValue.state === PlayerState.ERROR) {
      return false;
    }
    if (!await this.playVerified(2500, cancelled) || cancelled()) { return false; }
    const target: number = Math.max(0, Math.round(positionMs));
    if (target <= 1) { return true; }
    const ok: boolean = await this.seekVerified(target, timeoutMs, cancelled, allowReopen);
    const st: PlayerState = this.snapshot().state;
    return ok && !cancelled() && st !== PlayerState.ERROR && st !== PlayerState.ENDED;
  }

  seekBy(deltaMs: number): Promise<boolean> { return this.seek(this.snapshotValue.positionMs + deltaMs); }
  async setSpeed(rate: number): Promise<void> {
    if (this.released) { return; }
    await this.enqueue(async (): Promise<void> => { this.engine.recordCommand('speed', 'rate=' + rate); this.engine.setSpeed(rate); });
  }
  setVolume(volume: number): void { if (!this.released) { this.engine.setVolume(volume); } }
  setVideoScaleType(type: media.VideoScaleType): void { if (!this.released) { this.engine.setVideoScaleType(type); } }
  async selectTrack(i: number): Promise<void> { if (!this.released) { await this.enqueue((): Promise<void> => this.engine.selectTrack(i)); } }
  async addSubtitle(spec: SubtitleSpec): Promise<void> { if (!this.released) { await this.enqueue((): Promise<void> => this.engine.addSubtitle(spec)); } }
  attachSurface(id: string, epoch: number, leaseId: string = ''): boolean { return !this.released && this.engine.attachSurface(id, epoch, leaseId); }
  detachSurface(id: string, epoch: number, leaseId: string = '', reason: string = 'lost'): void {
    if (!this.released) { this.engine.detachSurface(id, epoch, leaseId, reason); }
  }

  async selectEmbeddedSubtitle(trackIndex: number): Promise<void> {
    const item: MediaItem | undefined = this.currentItemValue;
    if (this.released || item === undefined) { throw new Error('当前无法切换内嵌字幕'); }
    await this.engine.selectEmbeddedSubtitle(trackIndex);
    if (this.released || item !== this.currentItemValue) { throw new Error('片源已切换'); }
  }

  async stop(): Promise<void> {
    if (this.released) { return; }
    this.playIntentSeq++;
    await this.enqueue(async (): Promise<void> => {
      this.wantsPlay = false;
      const snap: PlaybackSnapshot = this.snapshot();
      if (snap.avState !== 'stopped' && !this.shouldSkipUnstartedSave(snap.positionMs)) {
        this.saveResumePosition(snap.state === PlayerState.ENDED ? 0 : snap.positionMs);
      }
      await this.engine.stop();
    });
  }

  async reset(): Promise<void> {
    if (this.released) { return; }
    this.playIntentSeq++;
    await this.enqueue(async (): Promise<void> => {
      this.wantsPlay = false; await this.engine.reset();
      this.snapshotValue = this.refreshSnapshotFromEngine(this.engine.snapshot());
    });
  }

  saveProgress(): void {
    const snap: PlaybackSnapshot = this.snapshot();
    if (snap.state !== PlayerState.ENDED && !this.shouldSkipUnstartedSave(snap.positionMs)) { this.saveResumePosition(snap.positionMs); }
  }

  async dispatch(cmd: PlayerCommand): Promise<void> {
    if (cmd.kind === PlayerCommandKind.RELEASE) { await this.release(); return; }
    if (this.released) { return; }
    switch (cmd.kind) {
      case PlayerCommandKind.OPEN: if (cmd.item !== undefined) { await this.openItem(cmd.item); } break;
      case PlayerCommandKind.PLAY: await this.play(); break;
      case PlayerCommandKind.PAUSE: await this.pause(); break;
      case PlayerCommandKind.SEEK: this.sessionEditSeq++; await this.seek(cmd.positionMs); break;
      case PlayerCommandKind.SET_SPEED: this.sessionEditSeq++; await this.setSpeed(cmd.rate); break;
      case PlayerCommandKind.SELECT_TRACK: await this.selectTrack(cmd.trackIndex); break;
      case PlayerCommandKind.ADD_SUBTITLE: if (cmd.subtitle !== undefined) { await this.addSubtitle(cmd.subtitle); } break;
      case PlayerCommandKind.STOP: await this.stop(); break;
      case PlayerCommandKind.RESET: await this.reset(); break;
      case PlayerCommandKind.RECOVER_SURFACE: await this.retry(); break;
    }
  }

  release(): Promise<void> {
    if (this.releaseInFlight !== undefined) { return this.releaseInFlight; }
    if (this.releaseCompleted) { return Promise.resolve(); }
    let finish: () => void = (): void => {};
    let fail: (e: Error) => void = (): void => {};
    const attempt: Promise<void> = new Promise<void>((res: () => void, rej: (e: Error) => void): void => { finish = res; fail = rej; });
    this.releaseInFlight = attempt;
    this.releaseOnce().then((): void => { this.releaseCompleted = true; this.releaseInFlight = undefined; finish(); },
      (e: Error): void => { this.releaseInFlight = undefined; fail(e); });
    return attempt;
  }

  private async releaseOnce(): Promise<void> {
    if (!this.released) {
      this.released = true; this.wantsPlay = false;
      this.saveProgress(); this.failSeekWaiters(); this.wakeIdleWaiters();
    }
    await this.engine.release();
    this.snapshotValue = this.engine.snapshot();
    this.notifyListeners({ kind: PlayerEventKind.STATE, snapshot: this.snapshotValue, message: 'controller-release', error: undefined, trackIndex: -1 }, this.snapshotValue);
    this.listeners = [];
  }
}
