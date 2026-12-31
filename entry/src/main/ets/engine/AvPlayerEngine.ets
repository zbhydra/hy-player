import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  MediaKind, MediaSpec, OpenOptions, PlaybackError, PlaybackSnapshot, PlayerErrorStage,
  PlayerEvent, PlayerEventKind, PlayerEventListener, PlayerState, SubtitleKind, SubtitleSpec,
  TrackInfo, TrackKind, classifyPlaybackError
} from '../core/player/PlayerTypes';
import { EmbeddedSubtitleState } from '../core/player/EmbeddedSubtitleState';
import { ByteReadFailure, SeekableByteSource } from '../core/player/SeekableByteSource';
import { PlayerMetrics, PlayerMetricsSnapshot } from '../core/metrics/PlayerMetrics';
import { HttpsOriginVerification } from './HttpsOriginVerification';
import { mediaReadErrorCode, MediaResolveError, MediaSourceResolver, ResolvedMedia } from './MediaSourceResolver';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { SubtitleHtmlParser } from '../features/subtitles/SubtitleTextUtil';
import { SubtitleLimits, SubtitleLine } from '../features/subtitles/SubtitleTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'AvProbe';
const LOSS_RESUME_WATCHDOG_MS: number = 1500;
const DISPLAY_HOLD_MAX_MS: number = 5000;
const ERROR_DEDUPE_MS: number = 1000;
const LOADER_ERROR_EVENT_GRACE_MS: number = 150;
const CONCRETE_ERROR_GRACE_MS: number = 5000;
const SUBTITLE_CONFIRM_TIMEOUT_MS: number = 2000;
const SUBTITLE_RECOVERY_LIMIT: number = 2;

enum SubtitleSelectionResult { CONFIRMED, REJECTED, TIMED_OUT, CANCELLED }

interface SurfacePlaybackSource {
  player: media.AVPlayer;
  spec: MediaSpec;
  intent: number;
  generation: number;
}

class SubtitleTrackAttempt {
  readonly index: number;
  readonly deselectIndex: number;
  readonly recovery: boolean;
  readonly result: Promise<SubtitleSelectionResult>;
  resolve: (result: SubtitleSelectionResult) => void = (): void => {};
  timer: number = -1;
  accepted: boolean = false;
  confirmed: boolean = false;
  sawConflict: boolean = false;

  constructor(index: number, deselectIndex: number, recovery: boolean) {
    this.index = index; this.deselectIndex = deselectIndex; this.recovery = recovery;
    this.result = new Promise<SubtitleSelectionResult>((r: (res: SubtitleSelectionResult) => void): void => { this.resolve = r; });
  }
}

class SubtitleSelectionIntent {
  readonly player: media.AVPlayer;
  readonly generation: number;
  readonly openIntent: number;
  readonly sourceEpoch: number;
  readonly consentEpoch: number;
  readonly previous: number;
  desired: number;
  recoveriesLeft: number = SUBTITLE_RECOVERY_LIMIT;
  attempt: SubtitleTrackAttempt | undefined = undefined;

  constructor(player: media.AVPlayer, generation: number, openIntent: number, sourceEpoch: number,
    consentEpoch: number, previous: number, desired: number) {
    this.player = player; this.generation = generation; this.openIntent = openIntent;
    this.sourceEpoch = sourceEpoch; this.consentEpoch = consentEpoch;
    this.previous = previous; this.desired = desired;
  }
}

export class PlaybackStartGate {
  assigned: boolean = false;
  started: boolean = false;
  denied: boolean = false;
  cleanupScheduled: boolean = false;
  failure: Error | undefined = undefined;
  private readonly authorize: () => boolean;
  private readonly onStarted: () => void;
  readonly onBlocked: () => void;

  constructor(authorize: () => boolean, onStarted: () => void, onBlocked: () => void) {
    this.authorize = authorize; this.onStarted = onStarted; this.onBlocked = onBlocked;
  }

  verify(): boolean {
    if (this.started || this.denied) { return this.started; }
    try { if (this.authorize()) { return true; } } catch (err) { this.failure = err as Error; }
    this.denied = true;
    return false;
  }

  confirmStarted(): void { this.assigned = true; this.started = true; this.onStarted(); }
}

export class AvPlayerEngine {
  private originVerification: HttpsOriginVerification | undefined = undefined;
  private player: media.AVPlayer | undefined = undefined;
  private callbacks: AvPlayerCallbacks;
  private resolver: MediaSourceResolver | undefined = undefined;
  private eventListener: PlayerEventListener | undefined = undefined;
  private released: boolean = false;
  private closeRequested: boolean = false;
  private releaseFailed: boolean = false;
  private releaseInFlight: Promise<void> | undefined = undefined;
  private sourceLabel: string = 'none';
  private lastState: string = 'idle';
  private appState: PlayerState = PlayerState.IDLE;
  private currentSpec: MediaSpec | undefined = undefined;
  private seekableFallbackSpec: MediaSpec | undefined = undefined;
  private networkEpoch: number = -1;
  private unwatchNetwork: (() => void) | undefined = undefined;
  private ownedResolved: ResolvedMedia | undefined = undefined;
  private nativeFd: number = -1;
  private startupGate: PlaybackStartGate | undefined = undefined;
  private startupIntent: number = -1;
  private pendingSubtitle: SubtitleSpec | undefined = undefined;
  private lastError: PlaybackError | undefined = undefined;
  private lastErrorAtMs: number = 0;
  private errorStageHint: PlayerErrorStage = PlayerErrorStage.UNKNOWN;

  private surfaceId: string = '';
  private surfaceLeaseId: string = '';
  private surfaceEpoch: number = 0;
  private surfaceFenceEpoch: number = 0;
  private leaseMaxEpoch: Map<string, number> = new Map<string, number>();
  private leaseLostEpoch: Map<string, number> = new Map<string, number>();
  private surfaceApplied: boolean = false;
  private surfaceValid: boolean = false;
  private surfaceLost: boolean = false;

  private resumeAfterSurfaceLost: boolean = false;
  private lossPauseInFlight: boolean = false;
  private lossWatchdogId: number = -1;
  private lostSurfaceSource: SurfacePlaybackSource | undefined = undefined;
  private surfaceRecoveryPending: SurfacePlaybackSource | undefined = undefined;
  private surfaceRecoveryAttempts: number = 0;

  private autoPlay: boolean = true;
  private prepareCalled: boolean = false;
  private pendingSeekMs: number = -1;
  private seekRequestSeq: number = 0;
  private pendingSeekRequestId: number = -1;
  private positionBeforeSeekMs: number = 0;
  private timedOutSeekPositionMs: number = -1;
  private recreateBeforeNextOpen: boolean = false;
  private seekFaulted: boolean = false;
  private sourceTransitioning: boolean = false;
  private sourcePhase: string = 'idle';
  private openIntentSeq: number = 0;
  private activeOpenIntent: number = 0;
  private initializedIntent: number = -1;
  private requestedStartMs: number = 0;
  private sourceAssigned: boolean = false;
  private pendingStartMs: number = 0;
  private displayHoldMs: number = -1;
  private displayHoldSetAt: number = 0;

  private positionMs: number = 0;
  private durationMs: number = -1;
  private bufferedPercent: number = -1;
  private lastBufferingLogMs: number = 0;
  private videoW: number = 0;
  private videoH: number = 0;
  private videoScaleTypeValue: media.VideoScaleType = media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT;
  private speedValue: number = 1;
  private firstFrameRendered: boolean = false;
  private tracks: TrackInfo[] = [];
  private embedded: EmbeddedSubtitleState = new EmbeddedSubtitleState();
  private subtitleIntent: SubtitleSelectionIntent | undefined = undefined;
  private subtitleSourceEpoch: number = 0;
  private subtitleObservationSeq: number = 0;
  private observedSubtitleTrack: number | undefined = undefined;
  private lastConfirmedSubtitleTrack: number = -1;
  private subtitleSubscriptionOwner: media.AVPlayer | undefined = undefined;
  private subtitleSubscription: ((info: media.SubtitleInfo) => void) | undefined = undefined;
  private buffering: boolean = false;
  private seeking: boolean = false;
  private scrubbingActive: boolean = false;
  private lastScrubTargetMs: number = -1;
  private queuedScrubMs: number = -1;
  private userPaused: boolean = false;
  private pausedByFocus: boolean = false;
  private wasPlayingBeforeFocus: boolean = false;
  private audioInterruptText: string = 'none';

  private createInFlight: Promise<media.AVPlayer> | undefined = undefined;
  private opTail: Promise<void> = Promise.resolve();
  private metrics: PlayerMetrics = new PlayerMetrics();
  private sourceGeneration: number = 0;

  constructor(callbacks: AvPlayerCallbacks, resolver?: MediaSourceResolver) {
    this.callbacks = callbacks; this.resolver = resolver;
  }

  get state(): PlayerState { return this.appState; }
  get avState(): string { return this.player !== undefined ? this.player.state : this.lastState; }
  get currentSource(): string { return this.sourceLabel; }
  get videoWidth(): number { return this.videoW; }
  get videoHeight(): number { return this.videoH; }
  ownsFileDescriptor(fd: number): boolean { return this.nativeFd >= 0 && this.nativeFd === fd; }
  setEventListener(listener: PlayerEventListener | undefined): void { this.eventListener = listener; }
  getMetricsSnapshot(): PlayerMetricsSnapshot { return this.metrics.snapshot(); }
  formatSummary(): string { return this.metrics.formatSummary(); }
  recordCommand(kind: string, detail: string = ''): void { this.metrics.onCommand(kind, detail, this.sourceGeneration); }
  isSeekPending(): boolean { return this.seeking || this.seekFaulted; }
  getSeekRecoveryPositionMs(): number { return this.timedOutSeekPositionMs; }
  isSourceTransitioning(): boolean { return this.sourceTransitioning; }
  getRequestedStartPositionMs(): number { return this.requestedStartMs; }
  getOpenIntentSeq(): number { return this.openIntentSeq; }

  private isActivePlayer(p: media.AVPlayer): boolean { return !this.released && !this.closeRequested && this.player === p; }

  private log(line: string): void { hilog.info(DOMAIN, TAG, '%{public}s', line); this.callbacks.onLog(line); }

  private logError(stage: string, err: BusinessError): void {
    const code: number = typeof err.code === 'number' ? err.code : -1;
    this.log('ERROR stage=' + stage + ' code=' + code);
    this.callbacks.onError(code, stage);
  }

  private emit(kind: PlayerEventKind, message: string = '', error?: PlaybackError, trackIndex: number = -1): void {
    if (this.sourceTransitioning && kind !== PlayerEventKind.ERROR &&
      !(kind === PlayerEventKind.STATE && (this.sourcePhase === 'open' || this.appState === PlayerState.ERROR))) { return; }
    const listener: PlayerEventListener | undefined = this.eventListener;
    if (listener === undefined) { return; }
    listener({ kind, snapshot: this.snapshot(), message, error, trackIndex });
  }

  private setState(next: PlayerState, detail: string = ''): void {
    if (this.appState === next) { return; }
    const previous: PlayerState = this.appState;
    this.appState = next;
    this.metrics.onStateChange(previous, next, this.sourceGeneration);
    this.emit(PlayerEventKind.STATE, detail);
  }

  snapshot(): PlaybackSnapshot {
    const snap: PlaybackSnapshot = new PlaybackSnapshot();
    snap.state = this.appState; snap.avState = this.lastState; snap.sourceLabel = this.sourceLabel;
    const spec: MediaSpec | undefined = this.currentSpec;
    if (spec !== undefined) { snap.itemId = spec.key(); snap.title = spec.title; snap.live = spec.isLive(); }
    snap.positionMs = this.positionMs;
    snap.displayPositionMs = this.displayHoldMs >= 0 && !this.sourceTransitioning &&
      Date.now() - this.displayHoldSetAt < DISPLAY_HOLD_MAX_MS && this.appState !== PlayerState.IDLE &&
      this.appState !== PlayerState.ERROR && this.appState !== PlayerState.ENDED ? this.displayHoldMs : this.positionMs;
    snap.durationMs = this.durationMs; snap.bufferedPercent = this.bufferedPercent;
    snap.speed = this.speedValue; snap.videoWidth = this.videoW; snap.videoHeight = this.videoH;
    snap.firstFrameRendered = this.firstFrameRendered;
    snap.surfaceBound = this.surfaceValid && this.surfaceApplied; snap.surfaceLost = this.surfaceLost;
    snap.surfaceEpoch = this.surfaceEpoch; snap.surfaceLeaseId = this.surfaceLeaseId;
    snap.tracks = this.tracks.slice();
    snap.embeddedSubtitle = this.embedded.snapshot(this.positionMs, spec?.isDash() === true);
    snap.error = this.lastError; snap.audioInterrupt = this.audioInterruptText;
    snap.buffering = this.buffering; snap.seekInFlight = this.seeking; snap.userPaused = this.userPaused;
    return snap;
  }

  private async enqueue<T>(task: () => Promise<T>): Promise<T> {
    const previous: Promise<void> = this.opTail;
    let releaseGate: () => void = (): void => {};
    this.opTail = new Promise<void>((r: () => void): void => { releaseGate = r; });
    await previous;
    try { return await task(); } finally { releaseGate(); }
  }

  private ensurePlayer(): Promise<media.AVPlayer> {
    if (this.player !== undefined) { return Promise.resolve(this.player); }
    if (this.released || this.closeRequested) { return Promise.reject(new Error('engine closed')); }
    if (this.createInFlight !== undefined) { return this.createInFlight; }
    const creation: Promise<media.AVPlayer> = this.createPlayerGuarded();
    this.createInFlight = creation;
    return creation;
  }

  private async createPlayerGuarded(): Promise<media.AVPlayer> {
    try {
      const created: media.AVPlayer = await media.createAVPlayer();
      if (this.released || this.closeRequested) {
        await created.release().catch((): void => {});
        throw new Error('engine closed during createAVPlayer');
      }
      this.player = created; this.lastState = created.state;
      this.registerEvents(created);
      this.callbacks.onState(created.state, 'CREATED', this.sourceLabel);
      if (this.surfaceValid && this.surfaceId.length > 0) { this.tryApplySurface(created); }
      return created;
    } finally { this.createInFlight = undefined; }
  }

  private registerEvents(p: media.AVPlayer): void {
    p.on('stateChange', (state: media.AVPlayerState, reason: media.StateChangeReason) => {
      if (this.isActivePlayer(p)) { this.onAvStateChanged(p, state, this.reasonText(reason)); }
    });
    p.on('error', (err: BusinessError) => {
      if (this.isActivePlayer(p)) { this.onPlayerError(p, err); }
    });
    p.on('timeUpdate', (timeMs: number) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning || p.state === 'stopped' || !Number.isFinite(timeMs)) { return; }
      this.positionMs = Math.max(0, Math.round(timeMs));
      if (!this.seeking) { this.displayHoldMs = -1; }
      if (this.durationMs <= 0) {
        const d: number = this.readDuration(p);
        if (d > 0) { this.durationMs = d; }
      }
      this.callbacks.onTime(this.positionMs, this.durationMs);
      this.emit(PlayerEventKind.TIME, 'position=' + this.positionMs);
    });
    p.on('seekDone', (timeMs: number) => {
      if (this.isActivePlayer(p) && !this.sourceTransitioning && this.canUseCurrentSource()) {
        this.onSeekDone(p, Math.round(timeMs));
      }
    });
    p.on('videoSizeChange', (width: number, height: number) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning) { return; }
      this.videoW = width; this.videoH = height;
      this.callbacks.onVideoSize(width, height);
      this.emit(PlayerEventKind.VIDEO_SIZE, width + 'x' + height);
    });
    p.on('startRenderFrame', () => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning) { return; }
      this.firstFrameRendered = true; this.surfaceRecoveryAttempts = 0;
      this.metrics.onFirstFrame(this.sourceGeneration);
      this.callbacks.onFirstFrame();
      this.emit(PlayerEventKind.FIRST_FRAME, 'first-frame');
    });
    p.on('audioInterrupt', (info: audio.InterruptEvent) => {
      if (this.isActivePlayer(p) && !this.sourceTransitioning) { this.onAudioInterrupt(p, info); }
    });
    p.on('bufferingUpdate', (infoType: media.BufferingInfoType, value: number) => {
      if (this.isActivePlayer(p) && !this.sourceTransitioning) { this.onBufferingUpdate(p, infoType, value); }
    });
    p.on('trackChange', (index: number, isSelected: boolean) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning || this.activeOpenIntent !== this.openIntentSeq ||
        !this.canUseCurrentSource()) { return; }
      this.onSubtitleTrackChange(index, isSelected);
      this.refreshTracksSoon(p);
    });
    p.on('trackInfoUpdate', () => {
      if (this.isActivePlayer(p) && !this.sourceTransitioning) { this.refreshTracksSoon(p); }
    });
    p.on('speedDone', (speed: number) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning) { return; }
      this.speedValue = speed; this.metrics.onSpeedDone(speed, this.sourceGeneration);
      this.emit(PlayerEventKind.SPEED, 'speed=' + speed);
    });
    p.on('playbackRateDone', (rate: number) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning) { return; }
      this.speedValue = rate; this.metrics.onSpeedDone(rate, this.sourceGeneration);
      this.callbacks.onRate(rate); this.emit(PlayerEventKind.SPEED, 'rate=' + rate);
    });
  }

  private reasonText(reason: media.StateChangeReason): string {
    if (reason === media.StateChangeReason.USER) { return 'USER'; }
    return reason === media.StateChangeReason.BACKGROUND ? 'BACKGROUND' : 'UNKNOWN(' + reason + ')';
  }

  private mapAvState(state: string): PlayerState {
    if (state === 'idle' || state === 'stopped') { return PlayerState.IDLE; }
    if (state === 'initialized') { return PlayerState.PREPARING; }
    if (state === 'prepared') { return PlayerState.READY; }
    if (state === 'playing') { return PlayerState.PLAYING; }
    if (state === 'paused') { return PlayerState.PAUSED; }
    if (state === 'completed') { return PlayerState.ENDED; }
    if (state === 'error') { return PlayerState.ERROR; }
    return state === 'released' ? PlayerState.RELEASED : this.appState;
  }

  private onAvStateChanged(p: media.AVPlayer, state: media.AVPlayerState, reasonText: string,
    awaitLoaderError: boolean = true): void {
    if (this.sourceTransitioning && state !== 'initialized' &&
      !(state === 'error' && this.sourcePhase === 'open' && this.activeOpenIntent === this.openIntentSeq)) { return; }
    if ((state === 'prepared' || state === 'playing') && !this.mayStartPendingSource()) { return; }
    if (state === 'error' && awaitLoaderError && this.ownedResolved?.loader !== undefined) {
      if (!this.canUseCurrentSource()) { return; }
      const failure: ByteReadFailure | undefined = this.ownedResolved.loader.failure();
      if (failure !== undefined) { this.onSeekableReadFailure(p, this.activeOpenIntent, failure); return; }
      if (this.ownedResolved.loader.canFallback()) {
        const intent: number = this.activeOpenIntent;
        setTimeout((): void => {
          if (!this.closeRequested && this.player === p && p.state === 'error' &&
            intent === this.openIntentSeq && this.canUseCurrentSource()) {
            this.onAvStateChanged(p, state, reasonText, false);
          }
        }, LOADER_ERROR_EVENT_GRACE_MS);
        return;
      }
    }
    this.lastState = state;
    this.callbacks.onState(state, reasonText, this.sourceLabel);
    if (state === 'initialized') {
      if (this.sourcePhase === 'failed' || this.initializedIntent !== this.openIntentSeq || p.state !== 'initialized' ||
        this.activeOpenIntent !== this.openIntentSeq || !this.mayStartPendingSource()) { return; }
      this.initializedIntent = -1; this.sourceTransitioning = false; this.sourcePhase = 'idle';
      this.metrics.onInitialized(this.sourceGeneration);
      if (!this.seeking && !this.buffering) { this.setState(PlayerState.PREPARING); }
      this.handleInitialized(p);
    } else if (state === 'prepared') {
      this.handlePrepared(p);
      this.metrics.onPrepared(this.sourceGeneration, this.durationMs, this.videoW, this.videoH);
      if (!this.seeking && !this.buffering && this.appState === PlayerState.PREPARING) { this.setState(PlayerState.READY); }
    } else if (state === 'playing') {
      const startup: PlaybackStartGate | undefined = this.pendingStartup();
      if (startup !== undefined) {
        this.startupGate = undefined;
        try { startup.confirmStarted(); } catch (err) { this.logError('notify playback started', err as BusinessError); }
      }
      this.userPaused = false; this.metrics.onPlaying(this.sourceGeneration);
      if (!this.seeking && !this.buffering) { this.setState(PlayerState.PLAYING); }
      this.settleResumeAfterSurfaceLoss(p, 'playing-state');
    } else if (state === 'paused') {
      this.lossPauseInFlight = false;
      if (!this.seeking && !this.buffering) { this.setState(PlayerState.PAUSED); }
      this.settleResumeAfterSurfaceLoss(p, 'paused-state');
    } else if (state === 'completed') {
      this.clearEmbeddedSubtitles(); this.displayHoldMs = -1;
      this.resumeAfterSurfaceLost = false; this.clearLossWatchdog();
      this.setState(PlayerState.ENDED); this.emit(PlayerEventKind.ENDED, 'completed');
      this.metrics.onEnded(this.sourceGeneration);
    } else if (state === 'stopped') {
      this.clearEmbeddedSubtitles();
      this.seeking = false; this.displayHoldMs = -1; this.pendingSeekMs = -1; this.pendingSeekRequestId = -1;
      this.buffering = false; this.resumeAfterSurfaceLost = false; this.clearLossWatchdog();
      this.setState(PlayerState.IDLE, 'stopped'); this.notifyRenderClear('stopped');
    } else if (state === 'error') {
      this.clearEmbeddedSubtitles();
      this.errorStageHint = this.errorStageForState();
      this.setState(PlayerState.ERROR); this.notifyRenderClear('error');
      if (this.surfaceLost) { this.markSurfaceRecoveryPending('stateChange-error-after-surface-loss'); }
    }
  }

  private handleInitialized(p: media.AVPlayer): void {
    const gen: number = this.sourceGeneration;
    this.applyInitialized(p, gen).catch((err: BusinessError) => {
      if (this.isActivePlayer(p) && gen === this.sourceGeneration) { this.logError('applyInitialized', err); }
    });
  }

  private async applyInitialized(p: media.AVPlayer, generation: number): Promise<void> {
    const intent: number = this.activeOpenIntent;
    if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq || generation !== this.sourceGeneration) { return; }
    try { p.audioRendererInfo = { usage: audio.StreamUsage.STREAM_USAGE_MOVIE, rendererFlags: 0 }; }
    catch (err) { this.logError('set audioRendererInfo', err as BusinessError); }
    await this.applyPendingSubtitle(p);
    if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq ||
      generation !== this.sourceGeneration || p.state !== 'initialized' || !this.canUseCurrentSource() ||
      !this.mayStartPendingSource()) { return; }
    this.tryApplySurface(p);
    if (!this.prepareCalled && this.mayStartPendingSource()) {
      this.prepareCalled = true;
      const pGen: number = this.sourceGeneration; const pIntent: number = this.activeOpenIntent;
      p.prepare().catch((err: BusinessError) => {
        if (!this.isActivePlayer(p) || this.sourceTransitioning || pIntent !== this.openIntentSeq || pGen !== this.sourceGeneration) { return; }
        if (this.trySeekableFallback(p, err.code)) { return; }
        this.logError('prepare', err);
        this.createAndReportError(5400102, PlayerErrorStage.PREPARE, err.message);
      });
    }
  }

  private async applyPendingSubtitle(p: media.AVPlayer): Promise<void> {
    const gen: number = this.sourceGeneration; const intent: number = this.activeOpenIntent;
    const spec: SubtitleSpec | undefined = this.pendingSubtitle;
    if (spec === undefined || p.state !== 'initialized') { return; }
    this.pendingSubtitle = undefined;
    try {
      if (spec.kind === SubtitleKind.FD) { await p.addSubtitleFromFd(spec.fd, spec.offset, spec.length); }
      else { await p.addSubtitleFromUrl(spec.url); }
      if (!this.isActivePlayer(p) || intent !== this.openIntentSeq || gen !== this.sourceGeneration) { return; }
      this.emit(PlayerEventKind.TRACKS, 'subtitle-added');
    } catch (err) {
      if (!this.isActivePlayer(p) || intent !== this.openIntentSeq || gen !== this.sourceGeneration || this.sourceTransitioning) { return; }
      const e: BusinessError = err as BusinessError;
      const error: PlaybackError = classifyPlaybackError(e.code, PlayerErrorStage.SUBTITLE, e.message);
      this.lastError = error;
      this.emit(PlayerEventKind.ERROR, 'subtitle-add-failed', error);
    }
  }

  private handlePrepared(p: media.AVPlayer): void {
    if (!this.isActivePlayer(p)) { return; }
    this.durationMs = this.readDuration(p); this.videoW = this.readWidth(p); this.videoH = this.readHeight(p);
    try { p.audioInterruptMode = audio.InterruptMode.SHARE_MODE; } catch (err) { this.logError('set audioInterruptMode', err as BusinessError); }
    this.tryApplySurface(p);
    try { p.videoScaleType = this.videoScaleTypeValue; } catch (err) { this.logError('set videoScaleType', err as BusinessError); }
    try { this.speedValue = 1; p.setPlaybackRate(1.0); } catch (err) { this.logError('reset playbackRate', err as BusinessError); }
    this.callbacks.onVideoSize(this.videoW, this.videoH);
    this.emit(PlayerEventKind.VIDEO_SIZE, this.videoW + 'x' + this.videoH);
    this.refreshTracksSoon(p);
    if (this.pendingSeekMs >= 0) {
      const target: number = this.pendingSeekMs; this.pendingSeekMs = -1;
      this.seekInternal(p, target, 'pending-seek', false, false);
    } else if (this.pendingStartMs > 0) {
      const start: number = this.pendingStartMs; this.pendingStartMs = 0;
      if (this.seekInternal(p, start, 'resume-position', false, false) < 0) { this.displayHoldMs = -1; }
    }
    if (this.autoPlay) { this.autoPlay = false; this.playInternal('auto-play'); }
  }

  private onSeekDone(p: media.AVPlayer, actualMs: number): void {
    const requestId: number = this.pendingSeekRequestId;
    if (requestId < 0) { return; }
    const requestedMs: number = this.pendingSeekMs;
    this.pendingSeekMs = -1; this.pendingSeekRequestId = -1; this.seeking = false; this.displayHoldMs = -1;
    this.positionMs = actualMs >= 0 ? actualMs : this.positionOf(p);
    this.embedded.finishSeek(requestId, this.positionMs);
    this.setState(this.buffering ? PlayerState.BUFFERING : this.mapAvState(p.state), 'seek-done');
    this.metrics.onSeekDone(actualMs, this.sourceGeneration);
    this.callbacks.onSeekDone(requestId, requestedMs >= 0 ? requestedMs : actualMs, actualMs);
    this.emit(PlayerEventKind.TIME, 'seek-done');
    if (this.scrubbingActive && this.queuedScrubMs >= 0 && !this.sourceTransitioning && this.isControllable(p.state)) {
      const nextMs: number = this.queuedScrubMs;
      this.queuedScrubMs = -1; this.lastScrubTargetMs = nextMs;
      this.seekInternal(p, nextMs, 'scrub', true, false, media.SeekMode.SEEK_PREV_SYNC);
    }
  }

  private onBufferingUpdate(p: media.AVPlayer, infoType: media.BufferingInfoType, value: number): void {
    const now: number = Date.now();
    if (infoType === media.BufferingInfoType.BUFFERING_START) {
      this.lastBufferingLogMs = now; this.buffering = true;
      this.metrics.onBufferingStart(this.sourceGeneration);
      if (!this.seeking && (this.appState === PlayerState.PLAYING || this.appState === PlayerState.PAUSED)) {
        this.setState(PlayerState.BUFFERING, 'buffer-start');
      }
      this.emit(PlayerEventKind.BUFFERING, 'start');
    } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
      this.lastBufferingLogMs = now; this.buffering = false;
      this.metrics.onBufferingEnd(this.sourceGeneration);
      if (!this.seeking && this.appState === PlayerState.BUFFERING) { this.setState(this.mapAvState(p.state), 'buffer-end'); }
      this.emit(PlayerEventKind.BUFFERING, 'end');
    } else if (infoType === media.BufferingInfoType.BUFFERING_PERCENT) {
      if (Number.isFinite(value)) { this.bufferedPercent = Math.max(0, Math.min(100, Math.round(value))); }
      if (now - this.lastBufferingLogMs >= 1000) {
        this.lastBufferingLogMs = now;
        this.emit(PlayerEventKind.BUFFERING, 'percent=' + this.bufferedPercent);
      }
    } else if (infoType === media.BufferingInfoType.CACHED_DURATION) {
      if (Number.isFinite(value) && value >= 0 && this.durationMs > 0) {
        const coveredMs: number = Math.min(this.durationMs, Math.max(0, this.positionMs) + value);
        this.bufferedPercent = Math.max(0, Math.min(100, Math.round((coveredMs * 100) / this.durationMs)));
      }
    }
  }

  private onAudioInterrupt(p: media.AVPlayer, info: audio.InterruptEvent): void {
    this.audioInterruptText = 'event=' + info.eventType + ' force=' + info.forceType + ' hint=' + info.hintType;
    this.emit(PlayerEventKind.AUDIO_INTERRUPT, this.audioInterruptText);
    if (info.eventType === audio.InterruptType.INTERRUPT_TYPE_BEGIN) {
      if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE || info.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
        this.wasPlayingBeforeFocus = this.appState === PlayerState.PLAYING || p.state === 'playing';
        this.pausedByFocus = this.wasPlayingBeforeFocus;
        if (info.forceType === audio.InterruptForceType.INTERRUPT_SHARE && p.state === 'playing') { this.pauseInternal('audio-focus'); }
      }
    } else if (info.eventType === audio.InterruptType.INTERRUPT_TYPE_END &&
      info.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME) {
      const shouldResume: boolean = this.pausedByFocus && !this.userPaused && this.wasPlayingBeforeFocus;
      this.pausedByFocus = false; this.wasPlayingBeforeFocus = false;
      if (shouldResume) { this.playInternal('audio-focus-resume'); }
    }
  }

  private onPlayerError(p: media.AVPlayer, err: BusinessError): void {
    if (this.sourceTransitioning && (this.sourcePhase !== 'open' || this.activeOpenIntent !== this.openIntentSeq)) { return; }
    if (this.ownedResolved?.loader !== undefined && !this.canUseCurrentSource()) { return; }
    const readFailure: ByteReadFailure | undefined = this.ownedResolved?.loader?.failure();
    if (readFailure !== undefined) { this.onSeekableReadFailure(p, this.activeOpenIntent, readFailure); return; }
    let stage: PlayerErrorStage = this.errorStageForState();
    if (stage === PlayerErrorStage.UNKNOWN) { stage = this.errorStageHint; }
    const lost: SurfacePlaybackSource | undefined = this.lostSurfaceSource;
    if (err.code === 401 && this.surfaceLost && lost?.player === p && this.matchesSurfaceSource(lost)) {
      stage = PlayerErrorStage.SURFACE;
    }
    let error: PlaybackError = classifyPlaybackError(err.code, stage, err.message);
    if (this.surfaceLost && error.userMessageKey === 'player.error.unknown') {
      error = classifyPlaybackError(err.code, PlayerErrorStage.SURFACE, err.message);
    }
    const surfaceRecovery: boolean = error.userMessageKey === 'player.error.surface';
    if (!surfaceRecovery && this.trySeekableFallback(p, err.code)) { return; }
    const now: number = Date.now();
    if (err.code === 5400102 && this.lastError !== undefined && this.lastError.code !== 5400102 &&
      now - this.lastErrorAtMs < CONCRETE_ERROR_GRACE_MS) {
      this.log('on(error) kept concrete code=' + this.lastError.code + ' over 5400102');
      return;
    }
    this.lastError = error; this.lastErrorAtMs = now; this.displayHoldMs = -1;
    this.metrics.onError(error.code, error.stage, error.category, error.message, this.sourceGeneration);
    this.log('on(error) code=' + err.code + ' stage=' + error.stage);
    this.notifyRenderClear('error');
    if (surfaceRecovery) { this.markSurfaceRecoveryPending('error-event-surface'); } else { this.surfaceRecoveryPending = undefined; }
    if (p.state === 'error') { this.lastState = 'error'; this.setState(PlayerState.ERROR, 'error code=' + err.code); }
    this.callbacks.onError(err.code, error.stage);
    this.emit(PlayerEventKind.ERROR, 'code=' + err.code, error);
  }

  private trySeekableFallback(p: media.AVPlayer, code: number, settingMediaSource: boolean = false): boolean {
    const spec: MediaSpec | undefined = this.currentSpec;
    const source: SeekableByteSource | undefined = this.ownedResolved?.byteSource;
    const st: PlayerState = this.appState;
    const isLoading: boolean = st === PlayerState.PREPARING;
    const canResume: boolean = st === PlayerState.READY || st === PlayerState.PLAYING ||
      st === PlayerState.PAUSED || st === PlayerState.BUFFERING || st === PlayerState.SEEKING;
    const incompatible: boolean = code === 801 || code === 5400103 || code === 5400106 || code === 5411011 ||
      (settingMediaSource && (code === 401 || code === 5400102 || code === -1));
    if (this.closeRequested || this.player !== p || this.activeOpenIntent !== this.openIntentSeq ||
      (!isLoading && !canResume) || !incompatible || this.surfaceLost || spec === undefined || source === undefined ||
      this.seekableFallbackSpec === spec || !this.canUseCurrentSource() || this.ownedResolved?.loader?.canFallback() !== true) {
      return false;
    }
    const seekId: number = this.pendingSeekRequestId; const seekTarget: number = this.pendingSeekMs;
    let start: number = isLoading ? this.pendingStartMs : this.positionMs;
    if (seekTarget >= 0) { start = seekTarget; } else if (this.timedOutSeekPositionMs >= 0) { start = this.timedOutSeekPositionMs; }
    const options: OpenOptions = new OpenOptions(this.autoPlay && !this.userPaused, start, this.pendingSubtitle);
    const epoch: number = this.networkEpoch;
    this.seekableFallbackSpec = spec;
    this.markSourceTransition(true);
    this.open(spec, options, epoch, source, this.pendingStartup()).catch((): void => {});
    if (seekId >= 0) { this.callbacks.onSeekFailed?.(seekId, seekTarget, code); }
    return true;
  }

  private onSeekableReadFailure(p: media.AVPlayer, intent: number, failure: ByteReadFailure): void {
    if (this.closeRequested || this.player !== p || intent !== this.openIntentSeq || !this.canUseCurrentSource() ||
      this.ownedResolved?.loader?.failure() !== failure) { return; }
    const code: number = mediaReadErrorCode(failure);
    if (this.trySeekableFallback(p, code)) { return; }
    const stage: PlayerErrorStage = this.errorStageForState();
    this.sourcePhase = 'failed'; this.sourceTransitioning = true; this.displayHoldMs = -1;
    this.initializedIntent = -1; this.lastState = p.state;
    this.ownedResolved?.loader?.dispose();
    this.reportError(classifyPlaybackError(code, stage === PlayerErrorStage.UNKNOWN ? this.errorStageHint : stage, ''));
    this.setState(PlayerState.ERROR, 'media-read-failed');
    this.notifyRenderClear('error');
  }

  private errorStageForState(): PlayerErrorStage {
    if (this.appState === PlayerState.PREPARING) { return PlayerErrorStage.PREPARE; }
    if (this.appState === PlayerState.PLAYING || this.appState === PlayerState.PAUSED || this.appState === PlayerState.BUFFERING) {
      return PlayerErrorStage.PLAY;
    }
    return this.appState === PlayerState.SEEKING ? PlayerErrorStage.SEEK : PlayerErrorStage.UNKNOWN;
  }

  private createAndReportError(code: number, stage: PlayerErrorStage, message: string): void {
    const now: number = Date.now();
    if (code === 5400102 && this.lastError !== undefined && this.lastError.code !== 5400102 &&
      now - this.lastErrorAtMs < CONCRETE_ERROR_GRACE_MS) { return; }
    const error: PlaybackError = classifyPlaybackError(code, stage, message);
    this.lastError = error; this.lastErrorAtMs = now;
    this.metrics.onError(error.code, error.stage, error.category, error.message, this.sourceGeneration);
    this.callbacks.onError(code, stage);
    this.emit(PlayerEventKind.ERROR, error.friendlyText, error);
  }

  private failOpenAttempt(err: Error, openIntent: number): void {
    if (openIntent !== this.openIntentSeq) { return; }
    this.sourcePhase = 'failed'; this.initializedIntent = -1;
    let error: PlaybackError;
    if (err instanceof MediaResolveError) {
      error = (err as MediaResolveError).playerError;
    } else {
      const e: BusinessError = err as BusinessError;
      error = classifyPlaybackError(typeof e.code === 'number' ? e.code : -1, PlayerErrorStage.OPEN, e.message);
    }
    if (!(this.appState === PlayerState.ERROR && this.lastError !== undefined && this.lastError.code === error.code)) {
      this.reportError(error);
    }
    if (this.appState !== PlayerState.ERROR) { this.setState(PlayerState.ERROR, 'open-failed'); }
    this.notifyRenderClear('error');
  }

  private reportError(error: PlaybackError): void {
    const now: number = Date.now();
    if (this.lastError !== undefined && this.lastError.code === error.code && now - this.lastErrorAtMs < ERROR_DEDUPE_MS) { return; }
    this.lastErrorAtMs = now; this.lastError = error;
    this.metrics.onError(error.code, error.stage, error.category, error.message, this.sourceGeneration);
    this.emit(PlayerEventKind.ERROR, error.friendlyText, error);
  }

  private refreshTracksSoon(p: media.AVPlayer): void {
    const trackIntent: number = this.activeOpenIntent;
    setTimeout((): void => {
      if (trackIntent === this.openIntentSeq && this.canSelectSubtitleOn(p)) { this.refreshTracks(p); }
    }, 120);
  }

  private async refreshTracks(p: media.AVPlayer): Promise<void> {
    const gen: number = this.sourceGeneration; const intent: number = this.activeOpenIntent;
    if (!this.canSelectSubtitleOn(p)) { return; }
    try {
      const descriptions: media.MediaDescription[] = await p.getTrackDescription();
      if (intent !== this.openIntentSeq || gen !== this.sourceGeneration || !this.canSelectSubtitleOn(p)) { return; }
      let selected: number[] = [];
      try { selected = await p.getSelectedTracks(); } catch { selected = []; }
      if (intent !== this.openIntentSeq || gen !== this.sourceGeneration || !this.canSelectSubtitleOn(p)) { return; }
      this.tracks = this.parseTracks(descriptions, selected);
      this.metrics.onTracks(this.tracks.length, this.sourceGeneration);
      this.callbacks.onTracks(this.tracks.map((t: TrackInfo): string => t.summary()));
      this.emit(PlayerEventKind.TRACKS, 'count=' + this.tracks.length);
    } catch {}
  }

  private parseTracks(descriptions: media.MediaDescription[], selected: number[]): TrackInfo[] {
    return descriptions.map((d: media.MediaDescription): TrackInfo => {
      const t: TrackInfo = new TrackInfo();
      t.index = this.numField(d[media.MediaDescriptionKey.MD_KEY_TRACK_INDEX]);
      t.kindCode = this.numField(d[media.MediaDescriptionKey.MD_KEY_TRACK_TYPE]);
      t.mime = this.textField(d[media.MediaDescriptionKey.MD_KEY_CODEC_MIME]);
      t.language = this.textField(d[media.MediaDescriptionKey.MD_KEY_LANGUAGE]);
      t.name = this.textField(d[media.MediaDescriptionKey.MD_KEY_TRACK_NAME]);
      t.width = this.numField(d[media.MediaDescriptionKey.MD_KEY_WIDTH]);
      t.height = this.numField(d[media.MediaDescriptionKey.MD_KEY_HEIGHT]);
      t.bitrate = this.numField(d[media.MediaDescriptionKey.MD_KEY_BITRATE]);
      const rawFps: number = this.numField(d[media.MediaDescriptionKey.MD_KEY_FRAME_RATE]);
      t.frameRate = rawFps > 0 ? rawFps / 100 : -1;
      t.sampleRate = this.numField(d[media.MediaDescriptionKey.MD_KEY_AUD_SAMPLE_RATE]);
      t.channelCount = this.numField(d[media.MediaDescriptionKey.MD_KEY_AUD_CHANNEL_COUNT]);
      t.sampleDepth = this.numField(d[media.MediaDescriptionKey.MD_KEY_AUD_SAMPLE_DEPTH]);
      t.hdrType = this.numField(d[media.MediaDescriptionKey.MD_KEY_HDR_TYPE]);
      t.originalWidth = this.numField(d[media.MediaDescriptionKey.MD_KEY_ORIGINAL_WIDTH]);
      t.originalHeight = this.numField(d[media.MediaDescriptionKey.MD_KEY_ORIGINAL_HEIGHT]);
      t.kind = t.kindCode === media.MediaType.MEDIA_TYPE_AUD ? TrackKind.AUDIO :
        (t.kindCode === media.MediaType.MEDIA_TYPE_VID ? TrackKind.VIDEO :
          (t.kindCode === media.MediaType.MEDIA_TYPE_SUBTITLE ? TrackKind.SUBTITLE : TrackKind.UNKNOWN));
      t.selected = t.kind === TrackKind.SUBTITLE ? this.embedded.trackIndex === t.index : selected.indexOf(t.index) >= 0;
      return t;
    });
  }

  private numField(value: Object): number {
    if (value === undefined || value === null) { return -1; }
    const n: number = Number(value); return Number.isFinite(n) ? n : -1;
  }

  private textField(value: Object): string {
    if (value === undefined || value === null) { return '-'; }
    const s: string = String(value); return s.length > 0 ? s : '-';
  }

  private readDuration(p: media.AVPlayer): number {
    if (this.currentSpec?.isLive() === true) { return -1; }
    try { return p.duration; } catch { return -1; }
  }
  private readWidth(p: media.AVPlayer): number { try { return p.width; } catch { return 0; } }
  private readHeight(p: media.AVPlayer): number { try { return p.height; } catch { return 0; } }

  private positionOf(p: media.AVPlayer): number {
    try { const pos: number = p.getPlaybackPosition(); if (pos >= 0) { return Math.round(pos); } } catch {}
    try { return Math.round(p.currentTime); } catch { return this.positionMs; }
  }

  private notifyRenderClear(reason: string): void { this.firstFrameRendered = false; this.callbacks.onRenderClear?.(reason); }

  private beginOpen(sourceKind: string, generation: number): void {
    this.clearEmbeddedSubtitles();
    this.sourceTransitioning = true; this.sourcePhase = 'open'; this.sourceAssigned = true;
    this.sourceGeneration = generation; this.metrics.sourceOpened(generation); this.sourceLabel = sourceKind;
    this.lastError = undefined; this.lastErrorAtMs = 0; this.errorStageHint = PlayerErrorStage.UNKNOWN;
    this.prepareCalled = false; this.surfaceApplied = false;
    this.pendingSeekMs = -1; this.pendingStartMs = 0; this.seeking = false; this.displayHoldMs = -1;
    this.resetScrubState();
    this.buffering = false; this.firstFrameRendered = false; this.positionMs = 0; this.durationMs = -1;
    this.bufferedPercent = -1; this.videoW = 0; this.videoH = 0; this.speedValue = 1; this.tracks = [];
    this.userPaused = false; this.pausedByFocus = false; this.wasPlayingBeforeFocus = false;
    this.resumeAfterSurfaceLost = false; this.lossPauseInFlight = false; this.clearLossWatchdog();
    this.lostSurfaceSource = undefined; this.surfaceRecoveryPending = undefined; this.surfaceRecoveryAttempts = 0;
    this.setState(PlayerState.PREPARING, 'open ' + sourceKind);
  }

  private async recreateAfterAbandonedSeek(p: media.AVPlayer): Promise<media.AVPlayer> {
    this.clearEmbeddedSubtitles(); this.notifyRenderClear('abandoned-seek');
    this.surfaceApplied = false; this.prepareCalled = false; this.firstFrameRendered = false;
    this.buffering = false; this.tracks = []; this.recreateBeforeNextOpen = true; this.player = undefined;
    this.pendingSeekMs = -1; this.pendingSeekRequestId = -1; this.seeking = false; this.displayHoldMs = -1;
    this.resetScrubState();
    try { await p.release(); } catch (err) {
      this.player = p; this.sourceAssigned = true; this.recreateBeforeNextOpen = true;
      this.seeking = true; this.seekFaulted = true;
      throw err as Error;
    }
    this.nativeFd = -1; this.recreateBeforeNextOpen = false; this.seekFaulted = false;
    this.timedOutSeekPositionMs = -1; this.sourceAssigned = false;
    return this.ensurePlayer();
  }

  private async resetForNewSource(p: media.AVPlayer): Promise<media.AVPlayer> {
    this.ownedResolved?.loader?.dispose();
    this.sourceTransitioning = true; this.sourcePhase = 'reset'; this.initializedIntent = -1;
    this.resetPlaybackFieldsForNewSource();
    this.setState(PlayerState.IDLE, 'reset-for-source');
    if (this.sourceAssigned || this.seeking || this.recreateBeforeNextOpen) { return this.recreateAfterAbandonedSeek(p); }
    this.notifyRenderClear('source-switch');
    this.pendingSeekMs = -1; this.pendingStartMs = 0; this.seeking = false; this.buffering = false;
    this.resumeAfterSurfaceLost = false; this.lossPauseInFlight = false; this.clearLossWatchdog();
    this.firstFrameRendered = false; this.surfaceApplied = false; this.prepareCalled = false;
    this.tracks = []; this.lastError = undefined; this.lastErrorAtMs = 0;
    if (p.state !== 'idle') { await p.reset(); }
    return p;
  }

  private async releaseOwnedSource(): Promise<void> {
    this.unwatchNetwork?.(); this.unwatchNetwork = undefined;
    this.networkEpoch = -1; this.nativeFd = -1;
    const owned: ResolvedMedia | undefined = this.ownedResolved;
    this.ownedResolved = undefined;
    if (owned !== undefined) { await owned.release(); }
  }

  private requireNetwork(epoch: number): void {
    if (!PrivacyConsentService.instance().isCurrent(epoch)) {
      throw new MediaResolveError(5411005, PlayerErrorStage.OPEN, 'Network access is disabled');
    }
  }

  private canUseCurrentSource(): boolean {
    return this.unwatchNetwork === undefined || PrivacyConsentService.instance().isCurrent(this.networkEpoch);
  }

  private pendingStartup(): PlaybackStartGate | undefined {
    return this.activeOpenIntent === this.openIntentSeq && this.startupIntent === this.activeOpenIntent ?
      this.startupGate : undefined;
  }

  private mayStartPendingSource(): boolean {
    const startup: PlaybackStartGate | undefined = this.pendingStartup();
    if (startup === undefined || startup.verify()) { return true; }
    if (!startup.cleanupScheduled) {
      startup.cleanupScheduled = true;
      const intent: number = this.activeOpenIntent;
      this.autoPlay = false; this.userPaused = true; this.initializedIntent = -1;
      this.markSourceTransition();
      this.reset(this.unwatchNetwork, intent).then((): void => { startup.onBlocked(); })
        .catch((err: BusinessError): void => { this.logError('cancel startup', err); startup.onBlocked(); });
    }
    return false;
  }

  private cancelUnassignedOpen(): void {
    this.currentSpec = undefined; this.startupGate = undefined; this.initializedIntent = -1;
    this.sourceAssigned = false; this.sourceTransitioning = false; this.sourcePhase = 'idle';
    this.displayHoldMs = -1; this.setState(PlayerState.IDLE, 'startup-cancelled');
  }

  private watchNetworkSource(epoch: number): Promise<void> {
    this.requireNetwork(epoch);
    this.networkEpoch = epoch;
    let wake: () => void = (): void => {};
    const revoked: Promise<void> = new Promise<void>((r: () => void): void => { wake = r; });
    const unsubscribe: () => void = PrivacyConsentService.instance().onRevoked((): void => {
      if (this.unwatchNetwork !== unsubscribe) { return; }
      this.autoPlay = false; this.userPaused = true;
      this.clearEmbeddedSubtitles(); this.emit(PlayerEventKind.SUBTITLE, 'network-revoked');
      wake();
      if (this.mayStartPendingSource()) { this.reset(unsubscribe).catch((): void => {}); }
    });
    this.unwatchNetwork = unsubscribe;
    return revoked;
  }

  private nextOpenIntent(): number { this.originVerification?.cancel(); return ++this.openIntentSeq; }
  private usesHttps(target: string): boolean { return target.trim().toLowerCase().startsWith('https:'); }

  private async verifyHttpsOrigin(target: string, epoch: number, isCurrent: () => boolean): Promise<HttpsOriginVerification | undefined> {
    const verification: HttpsOriginVerification = new HttpsOriginVerification();
    this.originVerification = verification;
    return await verification.verify(target, epoch, isCurrent) ? verification : undefined;
  }

  private async discardUnassignedOrigin(openIntent: number): Promise<void> {
    if (!this.closeRequested && openIntent === this.openIntentSeq) { this.cancelUnassignedOpen(); }
    await this.releaseOwnedSource();
  }

  async open(spec: MediaSpec, options?: OpenOptions,
    networkEpoch: number = PrivacyConsentService.instance().networkEpoch(),
    fallbackSource?: SeekableByteSource, startup?: PlaybackStartGate): Promise<void> {
    const openIntent: number = this.nextOpenIntent();
    this.startupGate = startup; this.startupIntent = openIntent;
    this.ownedResolved?.loader?.dispose();
    const authorizedFallback = (): boolean => fallbackSource === undefined ||
      (fallbackSource.isCurrent() && PrivacyConsentService.instance().isCurrent(networkEpoch));
    const startRaw: number = options !== undefined ? options.startPositionMs : 0;
    this.requestedStartMs = Number.isFinite(startRaw) ? Math.max(0, Math.round(startRaw)) : 0;
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) { throw new Error('engine closed'); }
      if (openIntent !== this.openIntentSeq) { return; }
      if (!authorizedFallback()) {
        const owner: (() => void) | undefined = this.unwatchNetwork;
        if (owner !== undefined && this.canUseCurrentSource()) { this.reset(owner).catch((): void => {}); }
        return;
      }
      this.activeOpenIntent = openIntent;
      try {
        if (spec.kind === MediaKind.URL && startup === undefined) { this.requireNetwork(networkEpoch); }
        const sourceKind: string = spec.logLabel();
        const generation: number = this.metrics.beginOpen(sourceKind, 'A');
        this.sourceGeneration = generation;
        const resolver: MediaSourceResolver | undefined = this.resolver;
        this.currentSpec = spec;
        if (resolver === undefined) {
          this.createAndReportError(5400102, PlayerErrorStage.OPEN, 'engine has no MediaSourceResolver');
          throw new Error('engine has no MediaSourceResolver');
        }
        let p: media.AVPlayer = await this.ensurePlayer();
        if (this.closeRequested || openIntent !== this.openIntentSeq) { return; }
        p = await this.resetForNewSource(p);
        if (this.closeRequested || openIntent !== this.openIntentSeq) { return; }
        await this.releaseOwnedSource();
        if (openIntent !== this.openIntentSeq) { return; }
        if (startup !== undefined && !startup.verify()) { this.cancelUnassignedOpen(); return; }
        const openOptions: OpenOptions = options ?? new OpenOptions();
        this.autoPlay = openOptions.autoPlay;
        if (openOptions.subtitle !== undefined) { this.pendingSubtitle = openOptions.subtitle; }
        try {
          const resolved: ResolvedMedia = await resolver.resolve(spec, this.seekableFallbackSpec !== spec);
          if (this.closeRequested || !authorizedFallback() || openIntent !== this.openIntentSeq) { await resolved.release(); return; }
          if (startup !== undefined && !startup.verify()) { this.cancelUnassignedOpen(); await resolved.release(); return; }
          if (resolved.kind === MediaKind.URL && !PrivacyConsentService.instance().isCurrent(networkEpoch)) {
            await resolved.release(); this.requireNetwork(networkEpoch);
          }
          let origin: HttpsOriginVerification | undefined = undefined;
          if (resolved.kind === MediaKind.URL && resolved.byteSource === undefined && this.usesHttps(resolved.url)) {
            const current = (): boolean => !this.closeRequested && openIntent === this.openIntentSeq &&
              this.player === p && this.resolver === resolver && this.currentSpec === spec && authorizedFallback() &&
              (startup === undefined || startup.verify());
            try {
              origin = await this.verifyHttpsOrigin(resolved.url, networkEpoch, current);
              if (origin !== undefined && !origin.canCommit()) { origin = undefined; }
            } catch (err) { await resolved.release(); throw err as Error; }
            if (origin === undefined) {
              if (!this.closeRequested && openIntent === this.openIntentSeq) { this.cancelUnassignedOpen(); }
              await resolved.release(); return;
            }
          }
          this.ownedResolved = resolved;
          this.beginOpen(sourceKind, generation);
          const startPos: number = Number.isFinite(openOptions.startPositionMs) ? Math.max(0, Math.round(openOptions.startPositionMs)) : 0;
          this.pendingStartMs = spec.isLive() ? 0 : startPos;
          this.displayHoldMs = this.pendingStartMs > 0 ? this.pendingStartMs : -1;
          this.displayHoldSetAt = Date.now(); this.initializedIntent = openIntent;
          if (startup !== undefined && !startup.verify()) {
            this.cancelUnassignedOpen(); await this.releaseOwnedSource(); return;
          }
          if (resolved.kind === MediaKind.FD || resolved.kind === MediaKind.RAWFILE) {
            if (resolved.length <= 0) { throw new MediaResolveError(5400108, PlayerErrorStage.OPEN, 'fd source requires a positive length'); }
            const src: media.AVFileDescriptor = { fd: resolved.fd, offset: resolved.offset, length: resolved.length };
            if (openIntent !== this.openIntentSeq) { return; }
            try { p.fdSrc = src; } finally { if (p.state !== 'idle') { this.nativeFd = src.fd; } }
            this.nativeFd = src.fd;
            if (startup !== undefined) { startup.assigned = true; }
          } else if (resolved.useMediaSource) {
            const revoked: Promise<void> = this.watchNetworkSource(networkEpoch);
            const source: media.MediaSource = resolver.createMediaSource(resolved, (f: ByteReadFailure): void => {
              this.onSeekableReadFailure(p, openIntent, f);
            });
            const stopped: Promise<void> | undefined = resolved.loader?.stopped;
            if (origin !== undefined && !origin.canCommit()) { await this.discardUnassignedOrigin(openIntent); return; }
            const assignment: Promise<void> = p.setMediaSource(source);
            assignment.catch((): void => {});
            await Promise.race(stopped === undefined ? [assignment, revoked] : [assignment, revoked, stopped]);
            if (!PrivacyConsentService.instance().isCurrent(networkEpoch) || openIntent !== this.openIntentSeq) { return; }
            if (startup !== undefined && !startup.denied) { startup.assigned = true; }
          } else {
            if (openIntent !== this.openIntentSeq) { return; }
            this.watchNetworkSource(networkEpoch);
            if (origin !== undefined && !origin.canCommit()) { await this.discardUnassignedOrigin(openIntent); return; }
            p.url = resolved.url;
            if (startup !== undefined) { startup.assigned = true; }
          }
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          if (this.closeRequested || openIntent !== this.openIntentSeq ||
            this.trySeekableFallback(p, typeof e.code === 'number' ? e.code : -1, true)) { return; }
          this.failOpenAttempt(err as Error, openIntent);
          throw err as Error;
        }
      } catch (err) {
        if (!this.closeRequested) { this.failOpenAttempt(err as Error, openIntent); }
        throw err as Error;
      } finally { this.originVerification = undefined; }
    });
  }

  attachSurface(surfaceId: string, epoch: number, leaseId: string = ''): boolean {
    if (this.released || this.closeRequested) { return false; }
    if (surfaceId.length === 0) { this.detachSurface('', epoch, leaseId, 'empty-attach'); return false; }
    const managed: boolean = leaseId.length > 0 && Number.isFinite(epoch) && epoch > 0;
    if (managed) {
      if (this.surfaceLeaseId.length > 0 && leaseId !== this.surfaceLeaseId && this.surfaceValid) { return false; }
      const leaseMax: number = this.leaseMaxEpoch.get(leaseId) ?? 0;
      const leaseLost: number = this.leaseLostEpoch.get(leaseId) ?? 0;
      if (epoch < leaseMax || epoch === leaseLost) { return false; }
      if (leaseId === this.surfaceLeaseId && epoch === this.surfaceFenceEpoch && this.surfaceValid && surfaceId !== this.surfaceId) {
        return false;
      }
      if (this.surfaceLeaseId !== leaseId) { this.surfaceLeaseId = leaseId; }
      this.surfaceFenceEpoch = epoch; this.surfaceEpoch = epoch; this.leaseMaxEpoch.set(leaseId, epoch);
    } else {
      if (this.surfaceLost && this.surfaceValid) { this.surfaceLost = false; }
      this.surfaceEpoch = Number.isFinite(epoch) && epoch > 0 ? epoch : this.surfaceEpoch + 1;
    }
    const same: boolean = surfaceId === this.surfaceId;
    this.surfaceId = surfaceId; this.surfaceValid = true; this.surfaceLost = false; this.lostSurfaceSource = undefined;
    if (!same) { this.surfaceApplied = false; }
    const p: media.AVPlayer | undefined = this.player;
    if (p !== undefined) { this.tryApplySurface(p); this.scheduleSurfaceRecovery('surface-attached'); }
    this.emit(PlayerEventKind.SURFACE, 'attach epoch=' + this.surfaceEpoch);
    return true;
  }

  detachSurface(surfaceId: string, epoch: number, leaseId: string = '', reason: string = 'lost'): void {
    if (this.released || this.closeRequested) { return; }
    const p: media.AVPlayer | undefined = this.player;
    const managed: boolean = leaseId.length > 0 && Number.isFinite(epoch) && epoch > 0;
    if (managed) {
      const leaseMax: number = this.leaseMaxEpoch.get(leaseId) ?? 0;
      if (epoch < leaseMax) { return; }
      if (this.surfaceLeaseId.length === 0 && !this.surfaceValid) {
        this.leaseMaxEpoch.set(leaseId, epoch);
        this.leaseLostEpoch.set(leaseId, Math.max(this.leaseLostEpoch.get(leaseId) ?? 0, epoch));
        return;
      }
      if (this.surfaceLeaseId.length > 0 && leaseId !== this.surfaceLeaseId) { return; }
      if (this.surfaceLost && epoch === this.surfaceFenceEpoch) { return; }
      if (surfaceId.length > 0 && this.surfaceId.length > 0 && surfaceId !== this.surfaceId) { return; }
      this.surfaceFenceEpoch = epoch; this.surfaceEpoch = epoch;
      this.leaseMaxEpoch.set(leaseId, epoch); this.leaseLostEpoch.set(leaseId, epoch);
    } else {
      this.surfaceEpoch++;
      if (this.surfaceLost) { return; }
    }
    const hadSurface: boolean = this.surfaceValid;
    if (hadSurface) {
      const ownsSurface: boolean = managed ? leaseId === this.surfaceLeaseId : surfaceId === this.surfaceId;
      const spec: MediaSpec | undefined = this.currentSpec;
      this.lostSurfaceSource = ownsSurface && p !== undefined && spec !== undefined && this.activeOpenIntent === this.openIntentSeq ?
        { player: p, spec, intent: this.activeOpenIntent, generation: this.sourceGeneration } : undefined;
    }
    this.surfaceId = ''; this.surfaceApplied = false; this.surfaceValid = false; this.surfaceLost = true;
    this.notifyRenderClear('surface-lost');
    this.emit(PlayerEventKind.SURFACE, 'lost epoch=' + this.surfaceEpoch);
    if (p === undefined) { this.resumeAfterSurfaceLost = false; return; }
    if (p.state === 'playing') {
      this.resumeAfterSurfaceLost = !this.userPaused;
      this.pauseForSurfaceLoss(p);
    } else {
      this.resumeAfterSurfaceLost = false;
    }
    if (hadSurface && p.state === 'error') { this.markSurfaceRecoveryPending('loss-observed-error-state'); }
  }

  private pauseForSurfaceLoss(p: media.AVPlayer): void {
    this.lossPauseInFlight = true; this.armLossWatchdog(p);
    p.pause().then(() => {
      if (!this.isActivePlayer(p)) { return; }
      this.lossPauseInFlight = false; this.settleResumeAfterSurfaceLoss(p, 'loss-pause-completed');
    }).catch(() => {
      if (!this.isActivePlayer(p)) { return; }
      this.lossPauseInFlight = false;
      if (p.state === 'paused' || (p.state === 'playing' && this.surfaceApplied)) {
        this.settleResumeAfterSurfaceLoss(p, 'loss-pause-failed');
      }
    });
  }

  private armLossWatchdog(p: media.AVPlayer): void {
    if (!this.resumeAfterSurfaceLost || this.lossWatchdogId >= 0) { return; }
    this.lossWatchdogId = setTimeout((): void => {
      this.lossWatchdogId = -1;
      if (this.isActivePlayer(p)) { this.settleResumeAfterSurfaceLoss(p, 'watchdog'); }
    }, LOSS_RESUME_WATCHDOG_MS);
  }

  private clearLossWatchdog(): void {
    if (this.lossWatchdogId >= 0) { clearTimeout(this.lossWatchdogId); this.lossWatchdogId = -1; }
  }

  private settleResumeAfterSurfaceLoss(p: media.AVPlayer, source: string): void {
    if (!this.resumeAfterSurfaceLost || !this.surfaceValid || !this.surfaceApplied || this.surfaceLost) { return; }
    if (this.lossPauseInFlight) { this.armLossWatchdog(p); return; }
    const st: media.AVPlayerState = p.state;
    if (st === 'paused' || st === 'prepared') {
      this.resumeAfterSurfaceLost = false; this.clearLossWatchdog();
      this.playInternal('surface-rebind-resume');
    } else if (st === 'playing') {
      this.resumeAfterSurfaceLost = false; this.clearLossWatchdog();
    }
  }

  private matchesSurfaceSource(s: SurfacePlaybackSource): boolean {
    return this.player === s.player && this.currentSpec === s.spec && this.sourceGeneration === s.generation &&
      this.activeOpenIntent === s.intent && this.openIntentSeq === s.intent;
  }

  private markSurfaceRecoveryPending(_reason: string): void {
    const p: media.AVPlayer | undefined = this.player; const spec: MediaSpec | undefined = this.currentSpec;
    if (p === undefined || spec === undefined || this.activeOpenIntent !== this.openIntentSeq ||
      (this.lastError !== undefined && this.lastError.userMessageKey !== 'player.error.surface')) { return; }
    this.surfaceRecoveryPending = { player: p, spec, intent: this.activeOpenIntent, generation: this.sourceGeneration };
  }

  private scheduleSurfaceRecovery(_reason: string): void {
    const source: SurfacePlaybackSource | undefined = this.surfaceRecoveryPending;
    if (source === undefined || !this.surfaceValid) { return; }
    this.surfaceRecoveryPending = undefined;
    if (!this.matchesSurfaceSource(source) || this.surfaceRecoveryAttempts >= 1) { return; }
    this.surfaceRecoveryAttempts++;
    const recoveryEpoch: number = this.surfaceEpoch;
    const targetMs: number = this.positionMs;
    const shouldPlay: boolean = this.resumeAfterSurfaceLost;
    setTimeout((): void => {
      if (this.released || this.closeRequested || this.sourceTransitioning || !this.surfaceValid ||
        recoveryEpoch !== this.surfaceEpoch || !this.matchesSurfaceSource(source) ||
        (this.lastError !== undefined && this.lastError.userMessageKey !== 'player.error.surface')) { return; }
      this.open(source.spec, new OpenOptions(shouldPlay, targetMs), PrivacyConsentService.instance().networkEpoch(),
        undefined, this.pendingStartup()).catch((): void => {});
    }, 0);
  }

  private tryApplySurface(p: media.AVPlayer): boolean {
    if (!this.surfaceValid || this.surfaceId.length === 0 || this.surfaceApplied) { return false; }
    const st: media.AVPlayerState = p.state;
    if (st !== 'initialized' && st !== 'prepared' && st !== 'playing' && st !== 'paused' && st !== 'completed' && st !== 'stopped') {
      return false;
    }
    try {
      p.surfaceId = this.surfaceId;
      this.surfaceApplied = true; this.surfaceLost = false;
      this.callbacks.onSurfaceRebound?.(this.surfaceId, this.surfaceEpoch, st);
      this.emit(PlayerEventKind.SURFACE, 'bound state=' + st + ' epoch=' + this.surfaceEpoch);
      this.settleResumeAfterSurfaceLoss(p, 'surface-applied');
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.surfaceApplied = false; this.logError('set surfaceId', e);
      if (!this.sourceTransitioning) { this.createAndReportError(e.code, PlayerErrorStage.SURFACE, e.message); }
      return false;
    }
  }

  private isControllable(st: media.AVPlayerState): boolean {
    return st === 'prepared' || st === 'playing' || st === 'paused' || st === 'completed';
  }

  private playInternal(_reason: string): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !this.canUseCurrentSource()) { return; }
    if (p.state !== 'prepared' && p.state !== 'paused' && p.state !== 'completed') { return; }
    if (!this.mayStartPendingSource()) { return; }
    this.userPaused = false; this.pausedByFocus = false;
    const gen: number = this.sourceGeneration; const intent: number = this.activeOpenIntent;
    p.play().catch((err: BusinessError) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq || gen !== this.sourceGeneration) { return; }
      if (this.trySeekableFallback(p, err.code)) { return; }
      this.logError('play', err);
      this.createAndReportError(err.code, PlayerErrorStage.PLAY, err.message);
    });
  }

  play(): void { this.playInternal('user'); }

  playAndWait(timeoutMs: number = 2500): Promise<boolean> {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !this.canUseCurrentSource() ||
      (p.state !== 'prepared' && p.state !== 'paused' && p.state !== 'completed') || !this.mayStartPendingSource()) {
      return Promise.resolve(false);
    }
    this.userPaused = false; this.pausedByFocus = false;
    const gen: number = this.sourceGeneration; const intent: number = this.activeOpenIntent;
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      let settled: boolean = false;
      const done = (ok: boolean): void => { if (!settled) { settled = true; clearTimeout(timer); resolve(ok); } };
      const timer: number = setTimeout((): void => done(false), timeoutMs);
      p.play().then((): void => {
        if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq || gen !== this.sourceGeneration) {
          done(false); return;
        }
        done(p.state === 'playing' || p.state === 'paused' || p.state === 'completed');
      }).catch((err: BusinessError): void => {
        if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq || gen !== this.sourceGeneration ||
          this.trySeekableFallback(p, err.code)) { done(false); return; }
        this.logError('play', err); this.createAndReportError(err.code, PlayerErrorStage.PLAY, err.message);
        done(false);
      });
    });
  }

  private pauseInternal(_reason: string): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || p.state !== 'playing') { return; }
    const gen: number = this.sourceGeneration; const intent: number = this.activeOpenIntent;
    p.pause().catch((err: BusinessError) => {
      if (!this.isActivePlayer(p) || this.sourceTransitioning || intent !== this.openIntentSeq || gen !== this.sourceGeneration) { return; }
      this.logError('pause', err); this.createAndReportError(err.code, PlayerErrorStage.PAUSE, err.message);
    });
  }

  pause(): void {
    this.userPaused = true; this.resumeAfterSurfaceLost = false; this.lossPauseInFlight = false;
    this.clearLossWatchdog(); this.pauseInternal('user');
  }

  private seekInternal(p: media.AVPlayer, targetMs: number, reason: string, clampToDuration: boolean, trackState: boolean,
    mode: media.SeekMode = media.SeekMode.SEEK_CLOSEST): number {
    if (this.sourceTransitioning || !this.canUseCurrentSource() || this.currentSpec?.isLive() === true || !Number.isFinite(targetMs)) {
      return -1;
    }
    let target: number = targetMs;
    const duration: number = this.durationMs > 0 ? this.durationMs : this.readDuration(p);
    if (clampToDuration && duration > 0) { target = Math.max(0, Math.min(target, duration - 200)); }
    target = Math.max(0, Math.round(target));
    const requestId: number = ++this.seekRequestSeq;
    this.pendingSeekMs = target; this.pendingSeekRequestId = requestId;
    this.displayHoldMs = target; this.displayHoldSetAt = Date.now();
    this.positionBeforeSeekMs = trackState ? this.positionMs : target;
    this.seeking = true;
    this.embedded.beginSeek(requestId, target); this.bindEmbeddedSubtitles(p);
    this.emit(PlayerEventKind.SUBTITLE, 'seek-started');
    if (trackState) { this.setState(PlayerState.SEEKING, 'seek target=' + target); }
    this.metrics.onSeekRequest(target, reason, this.sourceGeneration);
    try {
      p.seek(target, mode);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      if (this.trySeekableFallback(p, e.code) || this.sourceTransitioning) { return -1; }
      this.pendingSeekMs = -1; this.pendingSeekRequestId = -1; this.seeking = false; this.displayHoldMs = -1;
      this.queuedScrubMs = -1;
      this.embedded.cancelSeek(requestId, this.positionOf(p)); this.bindEmbeddedSubtitles(p);
      this.metrics.onSeekFailed(e.code, this.sourceGeneration);
      this.setState(this.mapAvState(p.state), 'seek-failed');
      this.logError('seek', e); this.callbacks.onSeekFailed?.(requestId, target, e.code);
      if (!this.sourceTransitioning) { this.createAndReportError(e.code, PlayerErrorStage.SEEK, e.message); }
      return -1;
    }
    return this.sourceTransitioning ? -1 : requestId;
  }

  seek(targetMs: number): number {
    if (this.currentSpec?.isLive() === true || !Number.isFinite(targetMs)) { return -1; }
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || this.seekFaulted) { return -1; }
    if (p.state === 'initialized') {
      this.pendingStartMs = Math.max(0, Math.round(targetMs));
      this.displayHoldMs = this.pendingStartMs; this.displayHoldSetAt = Date.now();
      return -1;
    }
    if (!this.isControllable(p.state)) { return -1; }
    const rounded: number = Math.max(0, Math.round(targetMs));
    if (this.seeking && this.pendingSeekMs === rounded) { return -1; }
    return this.seekInternal(p, targetMs, 'user', true, true);
  }

  timeoutSeek(requestId: number = this.pendingSeekRequestId): void {
    const p: media.AVPlayer | undefined = this.player;
    if (p === undefined || this.sourceTransitioning || requestId < 0 || requestId !== this.pendingSeekRequestId) { return; }
    this.timedOutSeekPositionMs = this.positionBeforeSeekMs;
    this.seekFaulted = true; this.recreateBeforeNextOpen = true;
    this.pendingSeekMs = -1; this.pendingSeekRequestId = -1; this.seeking = false; this.displayHoldMs = -1;
    this.resetScrubState();
    this.embedded.cancelSeek(requestId, this.positionOf(p)); this.bindEmbeddedSubtitles(p);
    this.setState(this.buffering ? PlayerState.BUFFERING : this.mapAvState(p.state), 'seek-timeout');
  }

  markSourceTransition(keepPosition: boolean = false): void {
    this.ownedResolved?.loader?.dispose();
    this.sourceTransitioning = true; this.sourcePhase = 'pending';
    if (keepPosition) { this.clearEmbeddedSubtitles(); return; }
    this.resetPlaybackFieldsForNewSource();
    this.setState(PlayerState.IDLE, 'source-transition');
  }

  private resetPlaybackFieldsForNewSource(): void {
    this.clearEmbeddedSubtitles(); this.resetScrubState();
    this.positionMs = 0; this.displayHoldMs = -1; this.durationMs = -1; this.bufferedPercent = -1;
    this.videoW = 0; this.videoH = 0; this.firstFrameRendered = false; this.tracks = [];
    this.buffering = false; this.lastError = undefined; this.lastErrorAtMs = 0; this.speedValue = 1;
  }

  private resetScrubState(): void { this.scrubbingActive = false; this.lastScrubTargetMs = -1; this.queuedScrubMs = -1; }

  // Scrubbing keeps at most one SEEK_PREV_SYNC seek in flight: newer targets replace the queued one and go out from
  // onSeekDone, so drags never wait on loading and the release seek lands on the last position. SEEK_CONTINUOUS is
  // not used: a normal seek reaching media_service while seek(-1, SEEK_CONTINUOUS) is still queued cancels that exit,
  // and the dragging player deadlocks (no seekDone; release() never returns). Seen on API 26.
  scrubSeek(targetMs: number): void {
    if (this.currentSpec?.isLive() === true || !Number.isFinite(targetMs)) { return; }
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || this.sourceTransitioning || !this.canUseCurrentSource() ||
      p === undefined || this.seekFaulted || !this.isControllable(p.state)) { return; }
    const duration: number = this.durationMs > 0 ? this.durationMs : this.readDuration(p);
    let target: number = Math.max(0, Math.round(targetMs));
    if (duration > 0) { target = Math.min(target, Math.max(0, duration - 200)); }
    this.scrubbingActive = true;
    this.displayHoldMs = target; this.displayHoldSetAt = Date.now();
    if (this.seeking) { this.queuedScrubMs = target === this.pendingSeekMs ? -1 : target; return; }
    if (target === this.lastScrubTargetMs) { return; }
    this.queuedScrubMs = -1; this.lastScrubTargetMs = target;
    this.seekInternal(p, target, 'scrub', true, false, media.SeekMode.SEEK_PREV_SYNC);
  }

  endScrub(): void { this.resetScrubState(); }

  seekExact(targetMs: number): number {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || this.seekFaulted ||
      !Number.isFinite(targetMs) || !this.isControllable(p.state)) { return -1; }
    const rounded: number = Math.max(0, Math.round(targetMs));
    if (this.seeking && this.pendingSeekMs === rounded) { return -1; }
    return this.seekInternal(p, rounded, 'verified', true, true);
  }

  setVideoScaleType(type: media.VideoScaleType): void {
    this.videoScaleTypeValue = type;
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) { return; }
    try { p.videoScaleType = type; } catch (err) { this.logError('set videoScaleType', err as BusinessError); }
  }

  setSpeed(rate: number): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !Number.isFinite(rate) || !this.isControllable(p.state)) { return; }
    const clamped: number = Math.max(0.125, Math.min(4, rate));
    this.metrics.onSpeedRequest(clamped, this.sourceGeneration);
    try {
      p.setPlaybackRate(clamped); this.speedValue = clamped;
      this.emit(PlayerEventKind.SPEED, 'request=' + clamped);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.metrics.onSpeedFailed(e.code, this.sourceGeneration); this.logError('setPlaybackRate', e);
      if (!this.sourceTransitioning) { this.createAndReportError(e.code, PlayerErrorStage.PLAY, e.message); }
    }
  }

  setVolume(volume: number): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !Number.isFinite(volume) || !this.isControllable(p.state)) { return; }
    try { p.setVolume(Math.max(0, Math.min(1, volume))); } catch (err) { this.logError('setVolume', err as BusinessError); }
  }

  selectTrack(trackIndex: number): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      const p: media.AVPlayer | undefined = this.player;
      if (this.released || this.closeRequested || p === undefined) { throw new Error('engine closed'); }
      if (trackIndex < 0) { throw new Error('invalid track index=' + trackIndex); }
      if (p.state !== 'prepared' && p.state !== 'playing' && p.state !== 'paused') {
        const error: PlaybackError = classifyPlaybackError(5400102, PlayerErrorStage.TRACK, 'selectTrack not allowed');
        this.reportError(error); throw new Error(error.friendlyText);
      }
      try {
        await p.selectTrack(trackIndex); this.refreshTracksSoon(p);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        this.reportError(classifyPlaybackError(e.code, PlayerErrorStage.TRACK, e.message));
        throw err as Error;
      }
    });
  }

  private unbindEmbeddedSubtitles(): void {
    const owner: media.AVPlayer | undefined = this.subtitleSubscriptionOwner;
    const cb: ((info: media.SubtitleInfo) => void) | undefined = this.subtitleSubscription;
    this.subtitleSubscriptionOwner = undefined; this.subtitleSubscription = undefined;
    if (owner !== undefined && cb !== undefined) { try { owner.off('subtitleUpdate', cb); } catch {} }
  }

  private clearEmbeddedSubtitles(): void {
    const intent: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    this.subtitleIntent = undefined; this.subtitleSourceEpoch++;
    this.observedSubtitleTrack = undefined; this.lastConfirmedSubtitleTrack = -1;
    if (intent !== undefined) { this.cancelSubtitleAttempt(intent); }
    this.embedded.reset(); this.unbindEmbeddedSubtitles();
  }

  private canSelectSubtitleOn(p: media.AVPlayer): boolean {
    return this.isActivePlayer(p) && !this.sourceTransitioning && this.activeOpenIntent === this.openIntentSeq &&
      this.canUseCurrentSource() && (p.state === 'prepared' || p.state === 'playing' || p.state === 'paused');
  }

  private isSubtitleSourceCurrent(intent: SubtitleSelectionIntent): boolean {
    return this.canSelectSubtitleOn(intent.player) && intent.generation === this.sourceGeneration &&
      intent.openIntent === this.openIntentSeq && intent.sourceEpoch === this.subtitleSourceEpoch &&
      (intent.consentEpoch < 0 || PrivacyConsentService.instance().isCurrent(intent.consentEpoch));
  }

  private ownsSubtitleIntent(intent: SubtitleSelectionIntent): boolean {
    return this.subtitleIntent === intent && this.isSubtitleSourceCurrent(intent);
  }

  private bindEmbeddedSubtitles(p: media.AVPlayer): void {
    this.unbindEmbeddedSubtitles();
    const intent: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    if (intent === undefined || intent.player !== p || !this.ownsSubtitleIntent(intent) || !this.embedded.acceptsEvents()) { return; }
    const epoch: number = this.embedded.epoch;
    const callback = (info: media.SubtitleInfo): void => {
      if (this.subtitleSubscription !== callback || !this.ownsSubtitleIntent(intent) || info === undefined || info === null) { return; }
      const positionMs: number = this.positionOf(p);
      const raw: string | undefined = info.text;
      const text: string | undefined = raw === undefined ? undefined : SubtitleHtmlParser.parse(
        raw.slice(0, SubtitleLimits.MAX_CUE_CHARS), false).lines.map((line: SubtitleLine): string => line.plainText()).join('\n');
      if (this.embedded.accept(epoch, text, info.startTime, info.duration, positionMs)) {
        if (!this.seeking) { this.positionMs = positionMs; }
        this.emit(PlayerEventKind.SUBTITLE, 'cue-updated');
      }
    };
    try { p.on('subtitleUpdate', callback); this.subtitleSubscription = callback; this.subtitleSubscriptionOwner = p; } catch {}
  }

  private isSubtitleTrack(index: number): boolean {
    return index >= 0 && this.tracks.some((t: TrackInfo): boolean => t.kind === TrackKind.SUBTITLE && t.index === index);
  }

  private onSubtitleTrackChange(index: number, isSelected: boolean): void {
    const intent: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    if (intent === undefined || !this.ownsSubtitleIntent(intent) || !this.isSubtitleTrack(index)) { return; }
    if (isSelected) {
      this.subtitleObservationSeq++; this.recordSubtitleTrack(intent, index);
    } else if (this.observedSubtitleTrack === index ||
      (this.observedSubtitleTrack === undefined && intent.attempt?.deselectIndex === index)) {
      this.subtitleObservationSeq++; this.recordSubtitleTrack(intent, -1);
    }
  }

  private async checkSelectedSubtitle(intent: SubtitleSelectionIntent): Promise<void> {
    if (!this.ownsSubtitleIntent(intent)) { return; }
    const obs: number = ++this.subtitleObservationSeq;
    try {
      const indexes: number[] = await intent.player.getSelectedTracks();
      if (!this.ownsSubtitleIntent(intent) || obs !== this.subtitleObservationSeq) { return; }
      const subIndexes: number[] = indexes.filter((i: number): boolean => this.isSubtitleTrack(i));
      if (subIndexes.length === 1) { this.recordSubtitleTrack(intent, subIndexes[0]); }
    } catch {}
  }

  private recordSubtitleTrack(intent: SubtitleSelectionIntent, index: number): void {
    this.observedSubtitleTrack = index;
    const attempt: SubtitleTrackAttempt | undefined = intent.attempt;
    if (attempt !== undefined) {
      if (index === attempt.index) {
        attempt.confirmed = true;
        if (!attempt.recovery && this.embedded.confirmPending(index)) { this.bindEmbeddedSubtitles(intent.player); }
        if (attempt.accepted) { this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.CONFIRMED); }
      } else {
        attempt.sawConflict = true;
        if (attempt.confirmed) { attempt.confirmed = false; this.embedded.invalidatePendingCue(); this.bindEmbeddedSubtitles(intent.player); }
      }
      return;
    }
    if (index === intent.desired) {
      if (this.embedded.trackIndex !== index) { this.applyConfirmedSubtitle(intent, index, 'track-reconciled'); }
      return;
    }
    if (this.embedded.trackIndex >= 0) {
      this.embedded.finishSelection(-1, this.positionOf(intent.player));
      this.bindEmbeddedSubtitles(intent.player);
      this.emit(PlayerEventKind.SUBTITLE, 'track-changed');
    }
    this.recoverSubtitleTrack(intent);
  }

  private applyConfirmedSubtitle(intent: SubtitleSelectionIntent, index: number, reason: string): void {
    const position: number = this.positionOf(intent.player);
    if (!this.seeking) { this.positionMs = position; }
    this.lastConfirmedSubtitleTrack = index;
    this.embedded.finishSelection(index, position);
    this.bindEmbeddedSubtitles(intent.player);
    this.emit(PlayerEventKind.SUBTITLE, reason);
  }

  private cancelSubtitleAttempt(intent: SubtitleSelectionIntent): void {
    const attempt: SubtitleTrackAttempt | undefined = intent.attempt;
    if (attempt !== undefined) {
      intent.attempt = undefined; clearTimeout(attempt.timer); attempt.resolve(SubtitleSelectionResult.CANCELLED);
    }
  }

  private finishSubtitleAttempt(intent: SubtitleSelectionIntent, attempt: SubtitleTrackAttempt, result: SubtitleSelectionResult): void {
    if (intent.attempt !== attempt) { return; }
    intent.attempt = undefined; clearTimeout(attempt.timer);
    if (!this.ownsSubtitleIntent(intent)) { attempt.resolve(SubtitleSelectionResult.CANCELLED); return; }
    attempt.resolve(result);
    if (result === SubtitleSelectionResult.CONFIRMED) {
      this.applyConfirmedSubtitle(intent, attempt.index, attempt.recovery ? 'track-restored' : 'track-selected');
      this.refreshTracksSoon(intent.player); return;
    }
    this.embedded.finishSelection(-1, this.positionOf(intent.player)); this.bindEmbeddedSubtitles(intent.player);
    if (!attempt.recovery) { intent.desired = intent.previous; }
    this.emit(PlayerEventKind.SUBTITLE, 'track-unconfirmed');
    if (!attempt.recovery || (attempt.sawConflict && this.observedSubtitleTrack !== intent.desired)) {
      this.recoverSubtitleTrack(intent, !attempt.recovery);
    }
  }

  private async recoverSubtitleTrack(intent: SubtitleSelectionIntent, verifyPrevious: boolean = false): Promise<void> {
    await Promise.resolve();
    const deselectIndex: number = this.observedSubtitleTrack ?? -1;
    if (!this.ownsSubtitleIntent(intent) || intent.attempt !== undefined || intent.recoveriesLeft <= 0 ||
      (!verifyPrevious && this.observedSubtitleTrack === intent.desired) ||
      (intent.desired >= 0 ? !this.isSubtitleTrack(intent.desired) : deselectIndex < 0)) { return; }
    intent.recoveriesLeft--;
    this.issueSubtitleAttempt(intent, deselectIndex, true);
  }

  private issueSubtitleAttempt(intent: SubtitleSelectionIntent, deselectIndex: number,
    recovery: boolean): Promise<SubtitleSelectionResult> {
    const attempt: SubtitleTrackAttempt = new SubtitleTrackAttempt(intent.desired, deselectIndex, recovery);
    intent.attempt = attempt;
    this.embedded.beginSelection(attempt.index); this.bindEmbeddedSubtitles(intent.player);
    this.emit(PlayerEventKind.SUBTITLE, 'track-selecting');
    if (!this.ownsSubtitleIntent(intent) || intent.attempt !== attempt) { this.cancelSubtitleAttempt(intent); return attempt.result; }
    attempt.timer = setTimeout((): void => {
      this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.TIMED_OUT);
    }, SUBTITLE_CONFIRM_TIMEOUT_MS);
    const nativeFailure = (): void => {
      if (this.ownsSubtitleIntent(intent) && intent.attempt === attempt) {
        this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.REJECTED);
      }
    };
    try {
      const op: Promise<void> = attempt.index >= 0 ? intent.player.selectTrack(attempt.index) : intent.player.deselectTrack(deselectIndex);
      op.then((): void => {
        if (!this.isSubtitleSourceCurrent(intent)) { return; }
        if (this.subtitleIntent === intent && intent.attempt === attempt) {
          attempt.accepted = true;
          if (attempt.confirmed) { this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.CONFIRMED); return; }
        }
        if (this.subtitleIntent !== undefined) { this.checkSelectedSubtitle(this.subtitleIntent); }
      }).catch(nativeFailure);
    } catch { nativeFailure(); }
    return attempt.result;
  }

  async selectEmbeddedSubtitle(trackIndex: number): Promise<void> {
    const p: media.AVPlayer | undefined = this.player;
    if (p === undefined || !this.canSelectSubtitleOn(p)) { throw new Error('当前无法切换内嵌字幕'); }
    if (trackIndex !== -1 && !this.isSubtitleTrack(trackIndex)) { throw new Error('未找到内嵌字幕轨'); }
    const previous: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    if (previous !== undefined && previous.attempt === undefined && this.embedded.trackIndex === trackIndex &&
      previous.desired === trackIndex && (trackIndex >= 0 || this.observedSubtitleTrack === -1)) { return; }
    const intent: SubtitleSelectionIntent = new SubtitleSelectionIntent(p, this.sourceGeneration, this.openIntentSeq,
      this.subtitleSourceEpoch, this.unwatchNetwork === undefined ? -1 : this.networkEpoch, this.lastConfirmedSubtitleTrack, trackIndex);
    const deselectIndex: number = this.observedSubtitleTrack ?? previous?.attempt?.index ?? intent.previous;
    this.subtitleIntent = intent;
    if (previous !== undefined) { this.cancelSubtitleAttempt(previous); }
    this.embedded.cancelSeek(this.pendingSeekRequestId, this.positionOf(p));
    if (trackIndex < 0 && deselectIndex < 0) {
      this.embedded.finishSelection(-1, this.positionOf(p)); this.unbindEmbeddedSubtitles();
      this.emit(PlayerEventKind.SUBTITLE, 'track-cleared'); return;
    }
    const result: SubtitleSelectionResult = await this.issueSubtitleAttempt(intent, deselectIndex, false);
    if (!this.ownsSubtitleIntent(intent) || result === SubtitleSelectionResult.CANCELLED) { throw new Error('字幕选轨已取消'); }
    if (result !== SubtitleSelectionResult.CONFIRMED) {
      throw new Error(result === SubtitleSelectionResult.TIMED_OUT ? '字幕选轨超时' : '无法切换内嵌字幕');
    }
  }

  addSubtitle(spec: SubtitleSpec): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) { throw new Error('engine closed'); }
      const p: media.AVPlayer | undefined = this.player;
      if (p === undefined || p.state === 'idle' || p.state === 'stopped') { this.pendingSubtitle = spec; return; }
      if (p.state === 'initialized' && !this.prepareCalled) { this.pendingSubtitle = spec; await this.applyPendingSubtitle(p); return; }
      const error: PlaybackError = classifyPlaybackError(5400102, PlayerErrorStage.SUBTITLE, 'addSubtitle requires reset+reopen');
      this.pendingSubtitle = spec; this.reportError(error); throw new Error(error.friendlyText);
    });
  }

  async stop(): Promise<void> {
    this.originVerification?.cancel();
    const current: media.AVPlayer | undefined = this.player;
    if (this.ownedResolved?.loader !== undefined && current !== undefined && !this.isControllable(current.state)) {
      await this.reset(); return;
    }
    this.ownedResolved?.loader?.dispose(); this.clearEmbeddedSubtitles(); this.emit(PlayerEventKind.SUBTITLE, 'stop');
    await this.enqueue(async (): Promise<void> => {
      const p: media.AVPlayer | undefined = this.player;
      if (this.released || this.closeRequested || p === undefined || !this.isControllable(p.state)) { return; }
      if (this.seeking) { this.recreateBeforeNextOpen = true; }
      this.clearEmbeddedSubtitles(); this.userPaused = true;
      try {
        await p.stop();
        this.timedOutSeekPositionMs = -1; this.lastState = p.state;
        this.seeking = false; this.pendingSeekMs = -1; this.pendingSeekRequestId = -1;
        this.buffering = false; this.resumeAfterSurfaceLost = false; this.clearLossWatchdog();
        this.sourceAssigned = false; this.recreateBeforeNextOpen = true;
        this.setState(PlayerState.IDLE, 'stop'); this.notifyRenderClear('stop');
      } catch (err) { if (!this.released) { this.logError('stop', err as BusinessError); } }
    });
  }

  private clearResetSource(): void {
    this.clearEmbeddedSubtitles();
    this.currentSpec = undefined; this.sourceLabel = 'none'; this.sourceAssigned = false;
    this.sourceTransitioning = false; this.sourcePhase = 'idle'; this.initializedIntent = -1;
    this.startupGate = undefined; this.pendingStartMs = 0; this.pendingSeekMs = -1;
    this.pendingSeekRequestId = -1; this.seeking = false;
    this.resetPlaybackFieldsForNewSource();
  }

  async reset(networkOwner?: () => void, startupIntent: number = -1, discardSource: boolean = false): Promise<void> {
    if ((networkOwner === undefined || this.unwatchNetwork === networkOwner) &&
      (startupIntent < 0 || startupIntent === this.openIntentSeq)) {
      this.originVerification?.cancel();
      if (!discardSource) {
        this.clearEmbeddedSubtitles();
        if (this.ownedResolved?.loader !== undefined) { this.initializedIntent = -1; this.ownedResolved.loader.dispose(); }
      }
    }
    await this.enqueue(async (): Promise<void> => {
      if ((startupIntent >= 0 && startupIntent !== this.openIntentSeq) ||
        (networkOwner !== undefined && this.unwatchNetwork !== networkOwner)) { return; }
      if (this.released || this.closeRequested) {
        if (discardSource) { throw new Error('player closed before source reset'); }
        return;
      }
      const p: media.AVPlayer | undefined = this.player;
      if (!discardSource) { this.clearEmbeddedSubtitles(); }
      if (p === undefined) {
        this.pendingSubtitle = undefined;
        if (discardSource) { this.clearResetSource(); await this.releaseOwnedSource(); this.setState(PlayerState.IDLE, 'reset'); }
        return;
      }
      if (networkOwner !== undefined) {
        this.initializedIntent = -1; this.clearLossWatchdog();
        try { await this.recreateAfterAbandonedSeek(p); } catch { await p.reset(); }
        this.currentSpec = undefined; this.pendingSubtitle = undefined; await this.releaseOwnedSource();
        this.sourceTransitioning = false; this.sourcePhase = 'idle'; this.setState(PlayerState.IDLE, 'network-disabled');
        return;
      }
      if (p.state === 'idle') {
        if (discardSource) { this.clearResetSource(); }
        await this.releaseOwnedSource();
        this.currentSpec = undefined; this.pendingSubtitle = undefined; this.timedOutSeekPositionMs = -1;
        this.sourceAssigned = false; this.recreateBeforeNextOpen = true;
        if (startupIntent >= 0) { this.sourceTransitioning = false; this.sourcePhase = 'idle'; }
        this.setState(PlayerState.IDLE, 'reset'); return;
      }
      if (this.seeking) { this.recreateBeforeNextOpen = true; }
      if (!discardSource) { this.notifyRenderClear('reset'); }
      try {
        await p.reset();
        if (discardSource) { this.clearResetSource(); this.notifyRenderClear('reset'); }
        this.prepareCalled = false; this.surfaceApplied = false; this.pendingSeekMs = -1; this.pendingSeekRequestId = -1;
        this.timedOutSeekPositionMs = -1; this.pendingStartMs = 0; this.seeking = false; this.displayHoldMs = -1;
        this.buffering = false; this.resumeAfterSurfaceLost = false; this.lossPauseInFlight = false;
        this.clearLossWatchdog(); this.firstFrameRendered = false; this.tracks = [];
        this.lastError = undefined; this.lastErrorAtMs = 0; this.currentSpec = undefined; this.pendingSubtitle = undefined;
        this.sourceAssigned = false; this.recreateBeforeNextOpen = true;
        await this.releaseOwnedSource();
        if (startupIntent >= 0) { this.sourceTransitioning = false; this.sourcePhase = 'idle'; }
        this.setState(PlayerState.IDLE, 'reset');
      } catch (err) {
        if (!this.released) { this.logError('reset', err as BusinessError); }
        if (discardSource) { throw err as Error; }
      }
    });
  }

  release(): Promise<void> {
    if (this.releaseInFlight !== undefined) { return this.releaseInFlight; }
    if (this.released || (this.closeRequested && !this.releaseFailed)) { return Promise.resolve(); }
    let finish: () => void = (): void => {};
    let fail: (error: Error) => void = (): void => {};
    const attempt: Promise<void> = new Promise<void>((res: () => void, rej: (e: Error) => void): void => { finish = res; fail = rej; });
    this.releaseInFlight = attempt;
    this.releaseOnce().then((): void => { this.releaseInFlight = undefined; finish(); },
      (error: Error): void => { this.releaseInFlight = undefined; fail(error); });
    return attempt;
  }

  private async releaseOnce(): Promise<void> {
    if (this.closeRequested) {
      this.releaseFailed = false; this.released = false;
      await this.enqueue(async (): Promise<void> => { await this.teardown(); });
      return;
    }
    this.closeRequested = true; this.originVerification?.cancel();
    this.clearEmbeddedSubtitles(); this.ownedResolved?.loader?.dispose();
    this.setState(PlayerState.RELEASING, 'release-requested');
    await this.enqueue(async (): Promise<void> => { await this.teardown(); });
  }

  private async teardown(): Promise<void> {
    if (this.released) { return; }
    this.released = true; this.clearLossWatchdog(); this.metrics.logSummary('release');
    const p: media.AVPlayer | undefined = this.player;
    this.player = undefined; this.lastState = 'released'; this.sourceAssigned = false;
    this.currentSpec = undefined; this.startupGate = undefined; this.seekableFallbackSpec = undefined;
    this.pendingSubtitle = undefined; this.resumeAfterSurfaceLost = false; this.lossPauseInFlight = false;
    this.surfaceRecoveryPending = undefined; this.lostSurfaceSource = undefined;
    this.surfaceId = ''; this.surfaceApplied = false; this.surfaceValid = false; this.surfaceLost = false;
    this.notifyRenderClear('release');
    if (p === undefined) {
      await this.releaseOwnedSource(); this.setState(PlayerState.RELEASED, 'release');
      this.callbacks.onState('released', 'USER', this.sourceLabel); return;
    }
    try {
      p.off('stateChange'); p.off('error'); p.off('timeUpdate'); p.off('seekDone'); p.off('videoSizeChange');
      p.off('startRenderFrame'); p.off('audioInterrupt'); p.off('bufferingUpdate'); p.off('trackChange');
      p.off('trackInfoUpdate'); p.off('speedDone'); p.off('playbackRateDone');
    } catch {}
    let released: boolean = false;
    let lastCode: number = -1;
    for (let attempt = 0; attempt < 2; attempt++) {
      try { await p.release(); released = true; break; } catch (err) {
        lastCode = (err as BusinessError).code;
        if (attempt === 0) { await new Promise<void>((r: () => void): void => { setTimeout(r, 150); }); }
      }
    }
    if (!released) {
      this.player = p; this.sourceAssigned = true; this.recreateBeforeNextOpen = true;
      this.released = false; this.releaseFailed = true;
      throw new Error('AVPlayer release failed code=' + lastCode);
    }
    this.releaseFailed = false;
    await this.releaseOwnedSource();
    this.setState(PlayerState.RELEASED, 'release');
    this.callbacks.onState('released', 'USER', this.sourceLabel);
  }
}

export interface AvPlayerCallbacks {
  onState: (state: string, reason: string, source: string) => void;
  onError: (code: number, stage: string) => void;
  onTime: (positionMs: number, durationMs: number) => void;
  onSeekDone: (requestId: number, requestedMs: number, actualMs: number) => void;
  onSeekFailed?: (requestId: number, requestedMs: number, code: number) => void;
  onVideoSize: (width: number, height: number) => void;
  onFirstFrame: () => void;
  onTracks: (lines: string[]) => void;
  onRate: (rate: number) => void;
  onLog: (line: string) => void;
  onRenderClear?: (reason: string) => void;
  onSurfaceRebound?: (surfaceId: string, epoch: number, state: string) => void;
}
