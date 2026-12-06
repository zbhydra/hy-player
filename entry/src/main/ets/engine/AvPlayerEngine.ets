import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  MediaKind,
  MediaSpec,
  OpenOptions,
  PlaybackError,
  PlaybackSnapshot,
  PlayerErrorStage,
  PlayerEvent,
  PlayerEventKind,
  PlayerEventListener,
  PlayerState,
  SubtitleKind,
  SubtitleSpec,
  TrackInfo,
  TrackKind,
  classifyPlaybackError
} from '../core/player/PlayerTypes';
import { PlaybackEngine } from '../core/player/PlaybackEngine';
import { EmbeddedSubtitleState } from '../core/player/EmbeddedSubtitleState';
import { ByteReadFailure, SeekableByteSource } from '../core/player/SeekableByteSource';
import { PlayerMetrics, PlayerMetricsSnapshot } from '../core/metrics/PlayerMetrics';
import { HttpsOriginVerification } from './HttpsOriginVerification';
import { mediaReadErrorCode, MediaResolveError, MediaSourceResolver, ResolvedMedia } from './MediaSourceResolver';
import { CheckedHlsSession, supportsCheckedHlsPlayback } from './CheckedHlsSession';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { SubtitleHtmlParser } from '../features/subtitles/SubtitleTextUtil';
import { SubtitleLimits, SubtitleLine } from '../features/subtitles/SubtitleTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'AvProbe';

const LOSS_RESUME_WATCHDOG_MS: number = 1500;
const DISPLAY_HOLD_MAX_MS: number = 5000;
const ERROR_DEDUPE_MS: number = 1000;
const LOADER_ERROR_EVENT_GRACE_MS: number = 150;
// A concrete source error (e.g. 5411007/404) is followed by a generic
// prepare() rejection (5400102). Keep the concrete error visible for this
// window instead of letting the generic fallback overwrite it.
const CONCRETE_ERROR_GRACE_MS: number = 5000;

const SUBTITLE_CONFIRM_TIMEOUT_MS: number = 2000;
const SUBTITLE_RECOVERY_LIMIT: number = 2;

enum SubtitleSelectionResult {
  CONFIRMED,
  REJECTED,
  TIMED_OUT,
  CANCELLED
}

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
    this.index = index;
    this.deselectIndex = deselectIndex;
    this.recovery = recovery;
    this.result = new Promise<SubtitleSelectionResult>((resolve: (result: SubtitleSelectionResult) => void): void => {
      this.resolve = resolve;
    });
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
    this.player = player;
    this.generation = generation;
    this.openIntent = openIntent;
    this.sourceEpoch = sourceEpoch;
    this.consentEpoch = consentEpoch;
    this.previous = previous;
    this.desired = desired;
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
    this.authorize = authorize;
    this.onStarted = onStarted;
    this.onBlocked = onBlocked;
  }

  verify(): boolean {
    if (this.started || this.denied) {
      return this.started;
    }
    try {
      if (this.authorize()) {
        return true;
      }
    } catch (err) {
      this.failure = err as Error;
    }
    this.denied = true;
    return false;
  }

  confirmStarted(): void {
    this.assigned = true;
    this.started = true;
    this.onStarted();
  }
}

/**
 * Engine A production wrapper around media.AVPlayer.
 *
 * F1 evolution of the S2/S3 probe engine:
 * - source open via MediaSpec (rawfile/fd/url + headers/HLS) while keeping the
 *   legacy openFd/openUrl/openHls probes;
 * - application PlayerState / snapshot / listener contract for F2-F5;
 * - SurfaceLease token + epoch fence; a lost surface clears the cached id and
 *   stale attach/loss events are rejected;
 * - the loss->pause->rebind race resumes playback only after the pause settled;
 * - error/source-switch/stop/reset/release clear residual frames via blackout
 *   callbacks and report classified PlaybackError values.
 *
 * Create/release serialization from S3 (enqueue + createInFlight + close
 * request fence) is preserved unchanged.
 */
export class AvPlayerEngine implements PlaybackEngine {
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
  private checkedHlsSession: CheckedHlsSession | undefined = undefined;
  private checkedHlsIntent: number = -1;
  private openingCheckedHls: boolean = false;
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

  // Surface token/epoch fence. leaseId + epoch are shared with SurfaceLease.
  private surfaceId: string = '';
  private surfaceLeaseId: string = '';
  private surfaceEpoch: number = 0;
  private surfaceFenceEpoch: number = 0;
  private surfaceApplied: boolean = false;
  private surfaceValid: boolean = false;
  private surfaceLost: boolean = false;

  // Surface loss -> pause -> rebind race handling.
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
  /** True once the current AVPlayer may hold a source; switches recreate it. */
  private sourceAssigned: boolean = false;
  private pendingStartMs: number = 0;
  /** Display-only target of a pending seek or resume start; -1 when none. Never read by playback logic. */
  private displayHoldMs: number = -1;
  /** A hold older than this is ignored, so a seek that never reports back cannot freeze the display. */
  private displayHoldSetAt: number = 0;
  private lastLogSecond: number = -1;

  private positionMs: number = 0;
  private durationMs: number = -1;
  private bufferedPercent: number = -1;
  private lastBufferingLogMs: number = 0;
  private videoW: number = 0;
  private videoH: number = 0;
  // Aspect-preserving contain by default. AVPlayer's FIT mode (0) stretches
  // the picture to the surface and is deliberately not used.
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
  private userPaused: boolean = false;
  private pausedByFocus: boolean = false;
  private wasPlayingBeforeFocus: boolean = false;
  private audioInterruptText: string = 'none';

  private createInFlight: Promise<media.AVPlayer> | undefined = undefined;
  private opTail: Promise<void> = Promise.resolve();
  private metrics: PlayerMetrics = new PlayerMetrics();
  private sourceGeneration: number = 0;

  constructor(callbacks: AvPlayerCallbacks, resolver?: MediaSourceResolver) {
    this.callbacks = callbacks;
    this.resolver = resolver;
  }

  /** Application player state (F2-F5 contract). */
  get state(): PlayerState {
    return this.appState;
  }

  /** Raw AVPlayer state; kept for S2/S3 probe pages. */
  get avState(): string {
    return this.player !== undefined ? this.player.state : this.lastState;
  }

  get currentSource(): string {
    return this.sourceLabel;
  }

  ownsFileDescriptor(fd: number): boolean {
    return this.nativeFd >= 0 && this.nativeFd === fd;
  }

  setEventListener(listener: PlayerEventListener | undefined): void {
    this.eventListener = listener;
  }

  /** W2-F7 diagnostics: structured snapshot of the current source generation. */
  getMetricsSnapshot(): PlayerMetricsSnapshot {
    return this.metrics.snapshot();
  }

  /** W2-F7 diagnostics: human-readable summary for a debug overlay. */
  formatSummary(): string {
    return this.metrics.formatSummary();
  }

  /** W2-F7 additive hook for controller-level command counters. */
  recordCommand(kind: string, detail: string = ''): void {
    this.metrics.onCommand(kind, detail, this.sourceGeneration);
  }

  private log(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', line);
    this.callbacks.onLog(line);
  }

  private logError(stage: string, err: BusinessError): void {
    const code: number = typeof err.code === 'number' ? err.code : -1;
    this.log('ERROR stage=' + stage + ' code=' + code);
    this.callbacks.onError(code, stage);
  }

  private emit(kind: PlayerEventKind, message: string = '', error?: PlaybackError,
    trackIndex: number = -1): void {
    if (this.sourceTransitioning && kind !== PlayerEventKind.ERROR &&
      !(kind === PlayerEventKind.STATE &&
        (this.sourcePhase === 'open' || this.appState === PlayerState.ERROR))) {
      return;
    }
    const listener: PlayerEventListener | undefined = this.eventListener;
    if (listener === undefined) {
      return;
    }
    const event: PlayerEvent = {
      kind: kind,
      snapshot: this.snapshot(),
      message: message,
      error: error,
      trackIndex: trackIndex
    };
    listener(event);
  }

  private setState(next: PlayerState, detail: string = ''): void {
    if (this.appState === next) {
      return;
    }
    const previous: PlayerState = this.appState;
    this.appState = next;
    this.metrics.onStateChange(previous, next, this.sourceGeneration);
    this.log('PLAYER state ' + previous + ' -> ' + next + (detail.length > 0 ? ' ' + detail : ''));
    this.emit(PlayerEventKind.STATE, detail);
  }

  snapshot(): PlaybackSnapshot {
    const snap: PlaybackSnapshot = new PlaybackSnapshot();
    snap.state = this.appState;
    snap.avState = this.lastState;
    snap.sourceLabel = this.sourceLabel;
    const spec: MediaSpec | undefined = this.currentSpec;
    if (spec !== undefined) {
      snap.itemId = spec.key();
      snap.title = spec.title;
      snap.live = spec.isLive();
    }
    snap.positionMs = this.positionMs;
    snap.displayPositionMs = this.displayHoldMs >= 0 && !this.sourceTransitioning &&
      Date.now() - this.displayHoldSetAt < DISPLAY_HOLD_MAX_MS && this.appState !== PlayerState.IDLE &&
      this.appState !== PlayerState.ERROR && this.appState !== PlayerState.ENDED ? this.displayHoldMs : this.positionMs;
    snap.durationMs = this.durationMs;
    snap.bufferedPercent = this.bufferedPercent;
    snap.speed = this.speedValue;
    snap.videoWidth = this.videoW;
    snap.videoHeight = this.videoH;
    snap.firstFrameRendered = this.firstFrameRendered;
    snap.surfaceBound = this.surfaceValid && this.surfaceApplied;
    snap.surfaceLost = this.surfaceLost;
    snap.surfaceEpoch = this.surfaceEpoch;
    snap.surfaceLeaseId = this.surfaceLeaseId;
    snap.tracks = this.tracks.slice();
    snap.embeddedSubtitle = this.embedded.snapshot(this.positionMs, spec?.isDash() === true);
    snap.error = this.lastError;
    snap.audioInterrupt = this.audioInterruptText;
    snap.buffering = this.buffering;
    snap.seekInFlight = this.seeking;
    snap.userPaused = this.userPaused;
    return snap;
  }

  /**
   * Serializes open/reset/stop/release on one engine instance. Release marks
   * closeRequested first, then queues teardown behind operations already in
   * flight, so a Release followed immediately by a new Open cannot leave a
   * second unmanaged AVPlayer behind (S2/S3 invariant).
   */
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

  private ensurePlayer(): Promise<media.AVPlayer> {
    const existing: media.AVPlayer | undefined = this.player;
    if (existing !== undefined) {
      return Promise.resolve(existing);
    }
    if (this.released || this.closeRequested) {
      return Promise.reject(new Error('engine closed'));
    }
    const inFlight: Promise<media.AVPlayer> | undefined = this.createInFlight;
    if (inFlight !== undefined) {
      return inFlight;
    }
    const creation: Promise<media.AVPlayer> = this.createPlayerGuarded();
    this.createInFlight = creation;
    return creation;
  }

  private async createPlayerGuarded(): Promise<media.AVPlayer> {
    try {
      const created: media.AVPlayer = await media.createAVPlayer();
      if (this.released || this.closeRequested) {
        // The engine was released while createAVPlayer was in flight. Release
        // the just-created instance instead of publishing it to this.player.
        this.log('createAVPlayer discarded: engine closed during creation');
        try {
          await created.release();
          this.log('discarded AVPlayer released');
        } catch (err) {
          this.log('discarded AVPlayer release failed code=' + (err as BusinessError).code);
        }
        throw new Error('engine closed during createAVPlayer');
      }
      this.player = created;
      this.lastState = created.state;
      this.registerEvents(created);
      this.log('createAVPlayer ok state=' + created.state + ' surfaces=' + this.surfaceValid);
      this.callbacks.onState(created.state, 'CREATED', this.sourceLabel);
      if (this.surfaceValid && this.surfaceId.length > 0) {
        this.tryApplySurface(created);
      }
      return created;
    } finally {
      this.createInFlight = undefined;
    }
  }

  private registerEvents(p: media.AVPlayer): void {
    p.on('stateChange', (state: media.AVPlayerState, reason: media.StateChangeReason) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.onAvStateChanged(p, state, this.reasonText(reason));
    });

    p.on('error', (err: BusinessError) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.onPlayerError(p, err);
    });

    p.on('timeUpdate', (timeMs: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning || p.state === 'stopped') {
        return;
      }
      this.positionMs = Math.round(timeMs);
      if (!this.seeking) {
        this.displayHoldMs = -1;
      }
      const durationMs: number = this.readDuration(p);
      if (durationMs > 0) {
        this.durationMs = durationMs;
      }
      this.callbacks.onTime(this.positionMs, this.durationMs);
      this.emit(PlayerEventKind.TIME, 'position=' + this.positionMs);
      const second: number = Math.floor(timeMs / 1000);
      if (second !== this.lastLogSecond) {
        this.lastLogSecond = second;
        this.log('timeUpdate position=' + Math.round(timeMs) + 'ms duration=' + this.durationMs + 'ms');
      }
    });

    p.on('seekDone', (timeMs: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning || !this.canUseCurrentSource()) {
        return;
      }
      this.onSeekDone(p, Math.round(timeMs));
    });

    p.on('videoSizeChange', (width: number, height: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.videoW = width;
      this.videoH = height;
      this.log('videoSizeChange ' + width + 'x' + height);
      this.callbacks.onVideoSize(width, height);
      this.emit(PlayerEventKind.VIDEO_SIZE, width + 'x' + height);
    });

    p.on('startRenderFrame', () => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.firstFrameRendered = true;
      this.surfaceRecoveryAttempts = 0;
      this.metrics.onFirstFrame(this.sourceGeneration);
      this.log('startRenderFrame (first frame handed to display module)');
      this.callbacks.onFirstFrame();
      this.emit(PlayerEventKind.FIRST_FRAME, 'first-frame');
    });

    p.on('audioInterrupt', (info: audio.InterruptEvent) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.onAudioInterrupt(p, info);
    });

    p.on('bufferingUpdate', (infoType: media.BufferingInfoType, value: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.onBufferingUpdate(p, infoType, value);
    });

    p.on('trackChange', (index: number, isSelected: boolean) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning || this.activeOpenIntent !== this.openIntentSeq || !this.canUseCurrentSource()) {
        return;
      }
      this.log('trackChange index=' + index + ' selected=' + isSelected);
      this.onSubtitleTrackChange(index, isSelected);
      this.refreshTracksSoon(p);
    });

    p.on('trackInfoUpdate', () => {
      if (this.player === p && !this.released && !this.closeRequested && !this.sourceTransitioning) {
        this.refreshTracksSoon(p);
      }
    });

    p.on('speedDone', (speed: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.speedValue = speed;
      this.metrics.onSpeedDone(speed, this.sourceGeneration);
      this.log('speedDone value=' + speed);
      this.emit(PlayerEventKind.SPEED, 'speed=' + speed);
    });

    p.on('playbackRateDone', (rate: number) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning) {
        return;
      }
      this.speedValue = rate;
      this.metrics.onSpeedDone(rate, this.sourceGeneration);
      this.log('playbackRateDone rate=' + rate);
      this.callbacks.onRate(rate);
      this.emit(PlayerEventKind.SPEED, 'rate=' + rate);
    });
  }

  private reasonText(reason: media.StateChangeReason): string {
    if (reason === media.StateChangeReason.USER) {
      return 'USER';
    }
    if (reason === media.StateChangeReason.BACKGROUND) {
      return 'BACKGROUND';
    }
    return 'UNKNOWN(' + reason + ')';
  }

  private mapAvState(state: string): PlayerState {
    if (state === 'idle') {
      return PlayerState.IDLE;
    }
    if (state === 'initialized') {
      return PlayerState.PREPARING;
    }
    if (state === 'prepared') {
      return PlayerState.READY;
    }
    if (state === 'playing') {
      return PlayerState.PLAYING;
    }
    if (state === 'paused') {
      return PlayerState.PAUSED;
    }
    if (state === 'completed') {
      return PlayerState.ENDED;
    }
    if (state === 'stopped') {
      return PlayerState.IDLE;
    }
    if (state === 'error') {
      return PlayerState.ERROR;
    }
    if (state === 'released') {
      return PlayerState.RELEASED;
    }
    return this.appState;
  }

  private onAvStateChanged(p: media.AVPlayer, state: media.AVPlayerState, reasonText: string,
    awaitLoaderError: boolean = true): void {
    if (this.ownedResolved?.checkedHls?.isCurrent() === false && state !== 'idle' && state !== 'stopped') {
      return;
    }
    if (this.sourceTransitioning && state !== 'initialized' &&
      !(state === 'error' && this.sourcePhase === 'open' &&
        this.activeOpenIntent === this.openIntentSeq)) {
      this.log('stateChange ignored during source transition state=' + state);
      return;
    }
    if ((state === 'prepared' || state === 'playing') && !this.mayStartPendingSource()) {
      return;
    }
    if (state === 'error' && awaitLoaderError && this.ownedResolved?.loader !== undefined) {
      if (!this.canUseCurrentSource()) {
        return;
      }
      const failure: ByteReadFailure | undefined = this.ownedResolved.loader.failure();
      if (failure !== undefined) {
        this.onSeekableReadFailure(p, this.activeOpenIntent, failure);
        return;
      }
      if (this.ownedResolved.loader.canFallback()) {
        // The state event can precede the error code that decides whether a retry is allowed.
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
    this.log('stateChange ' + state + ' reason=' + reasonText);
    this.callbacks.onState(state, reasonText, this.sourceLabel);

    if (state === 'initialized') {
      if (this.sourcePhase === 'failed') {
        this.log('initialized ignored: source open already failed');
        return;
      }
      if (this.initializedIntent !== this.openIntentSeq) {
        this.log('initialized ignored: no source assigned for latest intent=' +
          this.openIntentSeq + ' assigned=' + this.initializedIntent);
        return;
      }
      if (p.state !== 'initialized') {
        this.log('initialized ignored: avState advanced to ' + p.state);
        return;
      }
      if (this.activeOpenIntent !== this.openIntentSeq) {
        this.log('initialized ignored: superseded open intent=' + this.activeOpenIntent +
          ' latest=' + this.openIntentSeq);
        return;
      }
      if (!this.mayStartPendingSource()) {
        return;
      }
      // Consume this fence: duplicate initialized callbacks for the same
      // assignment must not re-run applyInitialized/handleInitialized.
      this.initializedIntent = -1;
      // The new source is now committed; old-source events stop here.
      this.sourceTransitioning = false;
      this.sourcePhase = 'idle';
      this.metrics.onInitialized(this.sourceGeneration);
      if (!this.seeking && !this.buffering) {
        this.setState(PlayerState.PREPARING);
      }
      this.handleInitialized(p);
    } else if (state === 'prepared') {
      // Configure audio mode/surface/tracks first: the READY event may trigger
      // PlayerController.play(), and audioInterruptMode must be set before play.
      this.handlePrepared(p);
      this.metrics.onPrepared(this.sourceGeneration, this.durationMs, this.videoW, this.videoH);
      if (!this.seeking && !this.buffering && this.appState === PlayerState.PREPARING) {
        this.setState(PlayerState.READY);
      }
    } else if (state === 'playing') {
      const startup: PlaybackStartGate | undefined = this.pendingStartup();
      if (startup !== undefined) {
        this.startupGate = undefined;
        try {
          startup.confirmStarted();
        } catch (err) {
          this.logError('notify playback started', err as BusinessError);
        }
      }
      this.userPaused = false;
      this.metrics.onPlaying(this.sourceGeneration);
      if (!this.seeking && !this.buffering) {
        this.setState(PlayerState.PLAYING);
      }
      this.settleResumeAfterSurfaceLoss(p, 'playing-state');
    } else if (state === 'paused') {
      this.lossPauseInFlight = false;
      if (!this.seeking && !this.buffering) {
        this.setState(PlayerState.PAUSED);
      }
      this.settleResumeAfterSurfaceLoss(p, 'paused-state');
    } else if (state === 'completed') {
      this.clearEmbeddedSubtitles();
      this.displayHoldMs = -1;
      this.log('completed position=' + this.positionOf(p) + 'ms');
      this.resumeAfterSurfaceLost = false;
      this.clearLossWatchdog();
      this.setState(PlayerState.ENDED);
      this.emit(PlayerEventKind.ENDED, 'completed');
      this.metrics.onEnded(this.sourceGeneration);
    } else if (state === 'stopped') {
      this.clearEmbeddedSubtitles();
      this.log('AVPlayer stopped');
      this.seeking = false;
      this.displayHoldMs = -1;
      this.pendingSeekMs = -1;
      this.pendingSeekRequestId = -1;
      this.buffering = false;
      this.resumeAfterSurfaceLost = false;
      this.clearLossWatchdog();
      this.setState(PlayerState.IDLE, 'stopped');
      this.notifyRenderClear('stopped');
    } else if (state === 'error') {
      this.clearEmbeddedSubtitles();
      this.log('AVPlayer entered error state');
      this.errorStageHint = this.errorStageForState();
      this.setState(PlayerState.ERROR);
      this.notifyRenderClear('error');
      if (this.surfaceLost) {
        this.markSurfaceRecoveryPending('stateChange-error-after-surface-loss');
      }
    }
    // Do not emit a second STATE from the raw avState here: during reset the
    // app state may still be ENDED, which would incorrectly clear play intent.
  }

  private handleInitialized(p: media.AVPlayer): void {
    const initializedGeneration: number = this.sourceGeneration;
    this.applyInitialized(p, initializedGeneration).catch((err: BusinessError) => {
      if (this.released || this.closeRequested || this.player !== p ||
        initializedGeneration !== this.sourceGeneration) {
        return;
      }
      this.logError('applyInitialized', err);
    });
  }

  private async applyInitialized(p: media.AVPlayer, generation: number): Promise<void> {
    const initializedIntent: number = this.activeOpenIntent;
    if (this.released || this.closeRequested || this.player !== p ||
      this.sourceTransitioning || initializedIntent !== this.openIntentSeq ||
      generation !== this.sourceGeneration) {
      return;
    }
    try {
      const rendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MOVIE,
        rendererFlags: 0
      };
      p.audioRendererInfo = rendererInfo;
      this.log('audioRendererInfo usage=MOVIE rendererFlags=0');
    } catch (err) {
      this.logError('set audioRendererInfo', err as BusinessError);
    }
    await this.applyPendingSubtitle(p);
    if (this.released || this.closeRequested || this.player !== p ||
      this.sourceTransitioning || initializedIntent !== this.openIntentSeq ||
      generation !== this.sourceGeneration || p.state !== 'initialized' || !this.canUseCurrentSource() ||
      !this.mayStartPendingSource()) {
      return;
    }
    this.tryApplySurface(p);
    if (!this.prepareCalled && this.mayStartPendingSource()) {
      this.prepareCalled = true;
      const prepareGeneration: number = this.sourceGeneration;
      const prepareIntent: number = this.activeOpenIntent;
      this.log('prepare() call');
      p.prepare().then(() => {
        if (this.released || this.closeRequested || this.player !== p) {
          return;
        }
        this.log('prepare() promise resolved state=' + p.state);
      }).catch((err: BusinessError) => {
        if (this.released || this.closeRequested || this.player !== p) {
          return;
        }
        if (this.sourceTransitioning || prepareIntent !== this.openIntentSeq ||
          prepareGeneration !== this.sourceGeneration) {
          this.log('prepare() rejection ignored: stale source/generation/intent');
          return;
        }
        if (this.trySeekableFallback(p, err.code)) {
          return;
        }
        this.logError('prepare', err);
        this.createAndReportError(5400102, PlayerErrorStage.PREPARE, err.message);
      });
    }
  }

  private async applyPendingSubtitle(p: media.AVPlayer): Promise<void> {
    const subtitleGeneration: number = this.sourceGeneration;
    const subtitleIntent: number = this.activeOpenIntent;
    const spec: SubtitleSpec | undefined = this.pendingSubtitle;
    if (spec === undefined) {
      return;
    }
    if (p.state !== 'initialized') {
      this.log('subtitle deferred: avState=' + p.state);
      return;
    }
    this.pendingSubtitle = undefined;
    try {
      if (spec.kind === SubtitleKind.FD) {
        await p.addSubtitleFromFd(spec.fd, spec.offset, spec.length);
        this.log('addSubtitleFromFd ok');
      } else {
        await p.addSubtitleFromUrl(spec.url);
        this.log('addSubtitleFromUrl ok');
      }
      if (this.released || this.closeRequested || this.player !== p ||
        subtitleIntent !== this.openIntentSeq ||
        subtitleGeneration !== this.sourceGeneration) {
        return;
      }
      this.emit(PlayerEventKind.TRACKS, 'subtitle-added');
    } catch (err) {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (subtitleIntent !== this.openIntentSeq ||
        subtitleGeneration !== this.sourceGeneration || this.sourceTransitioning) {
        this.log('subtitle add rejection ignored: stale source generation');
        return;
      }
      const e: BusinessError = err as BusinessError;
      const error: PlaybackError = classifyPlaybackError(e.code, PlayerErrorStage.SUBTITLE, e.message);
      this.lastError = error;
      this.log('subtitle add failed code=' + e.code);
      this.emit(PlayerEventKind.ERROR, 'subtitle-add-failed', error);
    }
  }

  private handlePrepared(p: media.AVPlayer): void {
    if (this.released || this.closeRequested || this.player !== p) {
      return;
    }
    this.durationMs = this.readDuration(p);
    this.videoW = this.readWidth(p);
    this.videoH = this.readHeight(p);
    this.log('prepared duration=' + this.durationMs + 'ms video=' + this.videoW + 'x' + this.videoH);
    try {
      p.audioInterruptMode = audio.InterruptMode.SHARE_MODE;
      this.log('audioInterruptMode SHARE_MODE');
    } catch (err) {
      this.logError('set audioInterruptMode', err as BusinessError);
    }
    this.tryApplySurface(p);
    try {
      p.videoScaleType = this.videoScaleTypeValue;
      this.log('videoScaleType=' + this.videoScaleTypeValue);
    } catch (err) {
      this.logError('set videoScaleType', err as BusinessError);
    }
    // New source defaults to 1.0x; AVPlayer retains playbackRate across reset.
    try {
      this.speedValue = 1;
      p.setPlaybackRate(1.0);
      this.log('setPlaybackRate(1.0) reset for new source');
    } catch (err) {
      this.logError('reset playbackRate', err as BusinessError);
    }
    this.callbacks.onVideoSize(this.videoW, this.videoH);
    this.emit(PlayerEventKind.VIDEO_SIZE, this.videoW + 'x' + this.videoH);
    this.refreshTracksSoon(p);

    if (this.pendingSeekMs >= 0) {
      const target: number = this.pendingSeekMs;
      this.pendingSeekMs = -1;
      this.seekInternal(p, target, 'pending-seek', false, false);
    } else if (this.pendingStartMs > 0) {
      const start: number = this.pendingStartMs;
      this.pendingStartMs = 0;
      if (this.seekInternal(p, start, 'resume-position', false, false) < 0) {
        this.displayHoldMs = -1;
      }
    }
    if (this.autoPlay) {
      this.autoPlay = false;
      this.playInternal('auto-play');
    }
  }

  private onSeekDone(p: media.AVPlayer, actualMs: number): void {
    const requestId: number = this.pendingSeekRequestId;
    if (requestId < 0) {
      return;
    }
    const requestedMs: number = this.pendingSeekMs;
    this.pendingSeekMs = -1;
    this.pendingSeekRequestId = -1;
    this.seeking = false;
    this.displayHoldMs = -1;
    this.positionMs = actualMs >= 0 ? actualMs : this.positionOf(p);
    this.embedded.finishSeek(requestId, this.positionMs);
    const next: PlayerState = this.buffering ? PlayerState.BUFFERING : this.mapAvState(p.state);
    this.setState(next, 'seek-done actual=' + actualMs + 'ms');
    this.metrics.onSeekDone(actualMs, this.sourceGeneration);
    this.log('seekDone requested=' + actualMs + 'ms actual=' + this.positionOf(p) + 'ms state=' + p.state);
    this.callbacks.onSeekDone(requestId, requestedMs >= 0 ? requestedMs : actualMs, actualMs);
    this.emit(PlayerEventKind.TIME, 'seek-done');
  }

  private onBufferingUpdate(p: media.AVPlayer, infoType: media.BufferingInfoType, value: number): void {
    const now: number = Date.now();
    if (infoType === media.BufferingInfoType.BUFFERING_START) {
      this.log('bufferingUpdate START value=' + value);
      this.lastBufferingLogMs = now;
      this.buffering = true;
      this.metrics.onBufferingStart(this.sourceGeneration);
      if (!this.seeking && (this.appState === PlayerState.PLAYING || this.appState === PlayerState.PAUSED)) {
        this.setState(PlayerState.BUFFERING, 'buffer-start');
      }
      this.emit(PlayerEventKind.BUFFERING, 'start');
    } else if (infoType === media.BufferingInfoType.BUFFERING_END) {
      this.log('bufferingUpdate END value=' + value);
      this.lastBufferingLogMs = now;
      this.buffering = false;
      this.metrics.onBufferingEnd(this.sourceGeneration);
      // Do not surface READY from buffering END: AVPlayer may emit it before
      // stateChange(prepared), which would let callers play before
      // audioInterruptMode/videoScaleType are configured.
      if (!this.seeking && this.appState === PlayerState.BUFFERING) {
        this.setState(this.mapAvState(p.state), 'buffer-end');
      }
      this.emit(PlayerEventKind.BUFFERING, 'end');
    } else if (infoType === media.BufferingInfoType.BUFFERING_PERCENT) {
      this.bufferedPercent = value;
      if (now - this.lastBufferingLogMs >= 1000) {
        this.lastBufferingLogMs = now;
        this.log('bufferingUpdate PERCENT value=' + value);
        this.emit(PlayerEventKind.BUFFERING, 'percent=' + value);
      }
    } else if (infoType === media.BufferingInfoType.CACHED_DURATION) {
      this.bufferedPercent = value;
      if (now - this.lastBufferingLogMs >= 2000) {
        this.lastBufferingLogMs = now;
        this.log('bufferingUpdate CACHED_DURATION value=' + value);
      }
    }
  }

  private onAudioInterrupt(p: media.AVPlayer, info: audio.InterruptEvent): void {
    this.audioInterruptText = 'event=' + info.eventType + ' force=' + info.forceType +
      ' hint=' + info.hintType;
    this.log('audioInterrupt ' + this.audioInterruptText);
    this.emit(PlayerEventKind.AUDIO_INTERRUPT, this.audioInterruptText);
    if (info.eventType === audio.InterruptType.INTERRUPT_TYPE_BEGIN) {
      if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
        info.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP) {
        this.wasPlayingBeforeFocus = this.appState === PlayerState.PLAYING || p.state === 'playing';
        this.pausedByFocus = this.wasPlayingBeforeFocus;
        if (info.forceType === audio.InterruptForceType.INTERRUPT_SHARE && p.state === 'playing') {
          this.log('audioInterrupt SHARE: request pause');
          this.pauseInternal('audio-focus');
        } else {
          this.log('audioInterrupt FORCE: system pause observed, waiting stateChange');
        }
      }
    } else if (info.eventType === audio.InterruptType.INTERRUPT_TYPE_END) {
      if (info.hintType === audio.InterruptHint.INTERRUPT_HINT_RESUME) {
        if (this.pausedByFocus && !this.userPaused && this.wasPlayingBeforeFocus) {
          this.log('audioInterrupt END resume');
          this.pausedByFocus = false;
          this.wasPlayingBeforeFocus = false;
          this.playInternal('audio-focus-resume');
        } else {
          this.log('audioInterrupt END ignored: userPaused=' + this.userPaused +
            ' pausedByFocus=' + this.pausedByFocus);
          this.pausedByFocus = false;
          this.wasPlayingBeforeFocus = false;
        }
      }
    }
  }

  private onPlayerError(p: media.AVPlayer, err: BusinessError): void {
    if (this.sourceTransitioning && (this.sourcePhase !== 'open' ||
      this.activeOpenIntent !== this.openIntentSeq)) {
      this.log('on(error) ignored during source transition code=' + err.code);
      return;
    }
    if ((this.ownedResolved?.loader !== undefined || this.ownedResolved?.checkedHls !== undefined) &&
      !this.canUseCurrentSource()) {
      return;
    }
    const readFailure: ByteReadFailure | undefined = this.ownedResolved?.loader?.failure();
    if (readFailure !== undefined) {
      this.onSeekableReadFailure(p, this.activeOpenIntent, readFailure);
      return;
    }
    let stage: PlayerErrorStage = this.errorStageForState();
    if (stage === PlayerErrorStage.UNKNOWN) {
      stage = this.errorStageHint;
    }
    const lost: SurfacePlaybackSource | undefined = this.lostSurfaceSource;
    if (err.code === 401 && this.surfaceLost && lost?.player === p && this.matchesSurfaceSource(lost)) {
      stage = PlayerErrorStage.SURFACE;
    }
    const message: string = this.ownedResolved?.checkedHls === undefined ? err.message : '';
    let error: PlaybackError = classifyPlaybackError(err.code, stage, message);
    if (this.surfaceLost && error.userMessageKey === 'player.error.unknown') {
      error = classifyPlaybackError(err.code, PlayerErrorStage.SURFACE, message);
    }
    const surfaceRecovery: boolean = error.userMessageKey === 'player.error.surface';
    if (!surfaceRecovery && this.trySeekableFallback(p, err.code)) {
      return;
    }
    this.lastError = error;
    this.lastErrorAtMs = Date.now();
    this.displayHoldMs = -1;
    this.metrics.onError(error.code, error.stage, error.category, error.message,
      this.sourceGeneration);
    this.log('on(error) code=' + err.code + ' stage=' + error.stage);
    this.notifyRenderClear('error');
    if (surfaceRecovery) {
      this.markSurfaceRecoveryPending('error-event-surface');
    } else {
      this.surfaceRecoveryPending = undefined;
    }
    if (p.state === 'error') {
      this.lastState = 'error';
      this.setState(PlayerState.ERROR, 'error code=' + err.code);
    }
    this.callbacks.onError(err.code, error.stage);
    this.emit(PlayerEventKind.ERROR, 'code=' + err.code, error);
  }

  private trySeekableFallback(p: media.AVPlayer, code: number, settingMediaSource: boolean = false): boolean {
    const spec: MediaSpec | undefined = this.currentSpec;
    const source: SeekableByteSource | undefined = this.ownedResolved?.byteSource;
    const state: PlayerState = this.appState;
    const isLoading: boolean = state === PlayerState.PREPARING;
    const canResume: boolean = state === PlayerState.READY || state === PlayerState.PLAYING ||
      state === PlayerState.PAUSED || state === PlayerState.BUFFERING || state === PlayerState.SEEKING;
    const incompatible: boolean = code === 801 || code === 5400103 || code === 5400106 || code === 5411011 ||
      (settingMediaSource && (code === 401 || code === 5400102 || code === -1));
    if (this.closeRequested || this.player !== p || this.activeOpenIntent !== this.openIntentSeq ||
      (!isLoading && !canResume) || !incompatible || this.surfaceLost || spec === undefined || source === undefined ||
      this.seekableFallbackSpec === spec || !this.canUseCurrentSource() ||
      this.ownedResolved?.loader?.canFallback() !== true) {
      return false;
    }
    const seekId: number = this.pendingSeekRequestId;
    const seekTarget: number = this.pendingSeekMs;
    let start: number = isLoading ? this.pendingStartMs : this.positionMs;
    if (seekTarget >= 0) {
      start = seekTarget;
    } else if (this.timedOutSeekPositionMs >= 0) {
      start = this.timedOutSeekPositionMs;
    }
    const options: OpenOptions = new OpenOptions(this.autoPlay && !this.userPaused, start, this.pendingSubtitle);
    const epoch: number = this.networkEpoch;
    this.seekableFallbackSpec = spec;
    this.log('WebDAV range loader failed, reopening the proxy source code=' + code + ' start_ms=' + start);
    this.markSourceTransition(true);
    this.open(spec, options, epoch, source, this.pendingStartup()).catch((): void => {});
    if (seekId >= 0) {
      this.callbacks.onSeekFailed?.(seekId, seekTarget, code);
    }
    return true;
  }

  private onSeekableReadFailure(p: media.AVPlayer, intent: number, failure: ByteReadFailure): void {
    if (this.closeRequested || this.player !== p || intent !== this.openIntentSeq || !this.canUseCurrentSource() ||
      this.ownedResolved?.loader?.failure() !== failure) {
      return;
    }
    const code: number = mediaReadErrorCode(failure);
    if (this.trySeekableFallback(p, code)) {
      return;
    }
    this.reportMediaReadFailure(p, code);
  }

  private onCheckedHlsReadFailure(p: media.AVPlayer, intent: number, failure: ByteReadFailure): void {
    if (!this.closeRequested && this.player === p && intent === this.openIntentSeq &&
      this.ownedResolved?.checkedHls?.isCurrent() === true) {
      this.retireCheckedHls();
      this.reportMediaReadFailure(p, mediaReadErrorCode(failure));
    }
  }

  private reportMediaReadFailure(p: media.AVPlayer, code: number): void {
    const stage: PlayerErrorStage = this.errorStageForState();
    this.sourcePhase = 'failed';
    this.sourceTransitioning = true;
    this.displayHoldMs = -1;
    this.initializedIntent = -1;
    this.lastState = p.state;
    this.ownedResolved?.loader?.dispose();
    this.reportError(classifyPlaybackError(code, stage === PlayerErrorStage.UNKNOWN ? this.errorStageHint : stage, ''));
    this.setState(PlayerState.ERROR, 'media-read-failed');
    this.notifyRenderClear('error');
  }

  private errorStageForState(): PlayerErrorStage {
    if (this.appState === PlayerState.PREPARING) {
      return PlayerErrorStage.PREPARE;
    }
    if (this.appState === PlayerState.PLAYING || this.appState === PlayerState.PAUSED ||
      this.appState === PlayerState.BUFFERING) {
      return PlayerErrorStage.PLAY;
    }
    if (this.appState === PlayerState.SEEKING) {
      return PlayerErrorStage.SEEK;
    }
    return PlayerErrorStage.UNKNOWN;
  }

  private createAndReportError(code: number, stage: PlayerErrorStage, message: string): void {
    const now: number = Date.now();
    if (code === 5400102 && this.lastError !== undefined &&
      this.lastError.code !== 5400102 &&
      now - this.lastErrorAtMs < CONCRETE_ERROR_GRACE_MS) {
      this.log('generic error suppressed code=5400102 kept=' + this.lastError.code +
        ' stage=' + this.lastError.stage + ' ageMs=' + (now - this.lastErrorAtMs));
      return;
    }
    const error: PlaybackError = classifyPlaybackError(code, stage, message);
    this.lastError = error;
    this.lastErrorAtMs = now;
    this.metrics.onError(error.code, error.stage, error.category, error.message,
      this.sourceGeneration);
    this.callbacks.onError(code, stage);
    this.emit(PlayerEventKind.ERROR, error.friendlyText, error);
  }

  /** Any open-task failure must surface as ERROR even when it happens before
   *  beginOpen(), otherwise the transition would suppress every later event. */
  private failOpenAttempt(err: Error, openIntent: number): void {
    if (openIntent !== this.openIntentSeq) {
      this.log('open failure ignored: superseded intent=' + openIntent +
        ' latest=' + this.openIntentSeq);
      return;
    }
    this.sourcePhase = 'failed';
    this.initializedIntent = -1;
    let error: PlaybackError;
    if (err instanceof MediaResolveError) {
      error = (err as MediaResolveError).playerError;
    } else {
      const e: BusinessError = err as BusinessError;
      error = classifyPlaybackError(typeof e.code === 'number' ? e.code : -1,
        PlayerErrorStage.OPEN, e.message);
    }
    const alreadyReported: boolean = this.appState === PlayerState.ERROR &&
      this.lastError !== undefined && this.lastError.code === error.code;
    if (!alreadyReported) {
      this.reportError(error);
    }
    if (this.appState !== PlayerState.ERROR) {
      this.setState(PlayerState.ERROR, 'open-failed');
    }
    this.notifyRenderClear('error');
  }

  private reportError(error: PlaybackError): void {
    const now: number = Date.now();
    if (this.lastError !== undefined && this.lastError.code === error.code &&
      now - this.lastErrorAtMs < ERROR_DEDUPE_MS) {
      this.log('error deduped code=' + error.code + ' stage=' + error.stage);
      return;
    }
    this.lastErrorAtMs = now;
    this.lastError = error;
    this.metrics.onError(error.code, error.stage, error.category, error.message,
      this.sourceGeneration);
    this.log('PLAYER error code=' + error.code + ' category=' + error.category + ' stage=' + error.stage);
    this.emit(PlayerEventKind.ERROR, error.friendlyText, error);
  }

  private refreshTracksSoon(p: media.AVPlayer): void {
    const trackIntent: number = this.activeOpenIntent;
    setTimeout((): void => {
      if (trackIntent !== this.openIntentSeq || !this.canSelectSubtitleOn(p)) {
        return;
      }
      this.refreshTracks(p);
    }, 120);
  }

  private async refreshTracks(p: media.AVPlayer): Promise<void> {
    const generation: number = this.sourceGeneration;
    const trackIntent: number = this.activeOpenIntent;
    if (!this.canSelectSubtitleOn(p)) {
      return;
    }
    try {
      const descriptions: media.MediaDescription[] = await p.getTrackDescription();
      if (trackIntent !== this.openIntentSeq || generation !== this.sourceGeneration || !this.canSelectSubtitleOn(p)) {
        return;
      }
      let selected: number[] = [];
      try {
        selected = await p.getSelectedTracks();
      } catch (err) {
        selected = [];
      }
      if (trackIntent !== this.openIntentSeq || generation !== this.sourceGeneration || !this.canSelectSubtitleOn(p)) {
        return;
      }
      this.tracks = this.parseTracks(descriptions, selected);
      this.metrics.onTracks(this.tracks.length, this.sourceGeneration);
      const lines: string[] = [];
      for (let i = 0; i < this.tracks.length; i++) {
        lines.push(this.tracks[i].summary());
      }
      this.log('getTrackDescription count=' + this.tracks.length);
      this.callbacks.onTracks(lines);
      this.emit(PlayerEventKind.TRACKS, 'count=' + this.tracks.length);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.log('getTrackDescription failed code=' + e.code);
    }
  }

  private parseTracks(descriptions: media.MediaDescription[], selected: number[]): TrackInfo[] {
    const tracks: TrackInfo[] = [];
    for (let i = 0; i < descriptions.length; i++) {
      const description: media.MediaDescription = descriptions[i];
      const track: TrackInfo = new TrackInfo();
      track.index = this.numField(description[media.MediaDescriptionKey.MD_KEY_TRACK_INDEX]);
      track.kindCode = this.numField(description[media.MediaDescriptionKey.MD_KEY_TRACK_TYPE]);
      track.mime = this.textField(description[media.MediaDescriptionKey.MD_KEY_CODEC_MIME]);
      track.language = this.textField(description[media.MediaDescriptionKey.MD_KEY_LANGUAGE]);
      track.name = this.textField(description[media.MediaDescriptionKey.MD_KEY_TRACK_NAME]);
      track.width = this.numField(description[media.MediaDescriptionKey.MD_KEY_WIDTH]);
      track.height = this.numField(description[media.MediaDescriptionKey.MD_KEY_HEIGHT]);
      // F10a: media-info/frame-step fields. Missing keys stay -1 ("unknown"),
      // never 0, so the UI can distinguish "not exposed" from a real value.
      track.bitrate = this.numField(description[media.MediaDescriptionKey.MD_KEY_BITRATE]);
      // SDK 26 documents MD_KEY_FRAME_RATE as "frames per 100 seconds"
      // (e.g. 1500 = 15 fps); normalize to fps for frame-step/media info.
      const rawFrameRate: number =
        this.numField(description[media.MediaDescriptionKey.MD_KEY_FRAME_RATE]);
      track.frameRate = rawFrameRate > 0 ? rawFrameRate / 100 : -1;
      track.sampleRate = this.numField(description[media.MediaDescriptionKey.MD_KEY_AUD_SAMPLE_RATE]);
      track.channelCount = this.numField(description[media.MediaDescriptionKey.MD_KEY_AUD_CHANNEL_COUNT]);
      track.sampleDepth = this.numField(description[media.MediaDescriptionKey.MD_KEY_AUD_SAMPLE_DEPTH]);
      track.hdrType = this.numField(description[media.MediaDescriptionKey.MD_KEY_HDR_TYPE]);
      track.originalWidth = this.numField(description[media.MediaDescriptionKey.MD_KEY_ORIGINAL_WIDTH]);
      track.originalHeight = this.numField(description[media.MediaDescriptionKey.MD_KEY_ORIGINAL_HEIGHT]);
      track.kind = this.trackKindOf(track.kindCode);
      track.selected = track.kind === TrackKind.SUBTITLE ?
        this.embedded.trackIndex === track.index : selected.indexOf(track.index) >= 0;
      tracks.push(track);
    }
    return tracks;
  }

  private trackKindOf(kindCode: number): TrackKind {
    if (kindCode === media.MediaType.MEDIA_TYPE_AUD) {
      return TrackKind.AUDIO;
    }
    if (kindCode === media.MediaType.MEDIA_TYPE_VID) {
      return TrackKind.VIDEO;
    }
    if (kindCode === media.MediaType.MEDIA_TYPE_SUBTITLE) {
      return TrackKind.SUBTITLE;
    }
    return TrackKind.UNKNOWN;
  }

  private numField(value: Object): number {
    if (value === undefined || value === null) {
      return -1;
    }
    const parsed: number = Number(value);
    return Number.isFinite(parsed) ? parsed : -1;
  }

  private textField(value: Object): string {
    if (value === undefined || value === null) {
      return '-';
    }
    const text: string = String(value);
    return text.length > 0 ? text : '-';
  }

  private readDuration(p: media.AVPlayer): number {
    if (this.currentSpec?.isLive() === true) {
      return -1;
    }
    try {
      return p.duration;
    } catch (err) {
      return -1;
    }
  }

  private readWidth(p: media.AVPlayer): number {
    try {
      return p.width;
    } catch (err) {
      return 0;
    }
  }

  private readHeight(p: media.AVPlayer): number {
    try {
      return p.height;
    } catch (err) {
      return 0;
    }
  }

  private positionOf(p: media.AVPlayer): number {
    try {
      const position: number = p.getPlaybackPosition();
      if (position >= 0) {
        return Math.round(position);
      }
    } catch (err) {
      // getPlaybackPosition is only valid from prepared onward; fall back below.
    }
    try {
      return Math.round(p.currentTime);
    } catch (err) {
      return this.positionMs;
    }
  }

  private notifyRenderClear(reason: string): void {
    this.log('RENDER clear reason=' + reason);
    const cb: ((reason: string) => void) | undefined = this.callbacks.onRenderClear;
    if (cb !== undefined) {
      cb(reason);
    }
  }

  // ---------------------------------------------------------------------
  // Source open
  // ---------------------------------------------------------------------

  private beginOpen(sourceKind: string, generation: number): void {
    this.clearEmbeddedSubtitles();
    this.sourceTransitioning = true;
    this.sourcePhase = 'open';
    this.sourceAssigned = true;
    this.sourceGeneration = generation;
    this.metrics.sourceOpened(generation);
    this.sourceLabel = sourceKind;
    this.lastError = undefined;
    this.lastErrorAtMs = 0;
    this.errorStageHint = PlayerErrorStage.UNKNOWN;
    this.prepareCalled = false;
    this.surfaceApplied = false;
    // autoPlay is set by the caller (legacy probes set true, PlayerController
    // opens with autoPlay=false and issues play on READY).
    this.pendingSeekMs = -1;
    this.pendingStartMs = 0;
    this.seeking = false;
    this.displayHoldMs = -1;
    this.buffering = false;
    this.firstFrameRendered = false;
    this.positionMs = 0;
    this.durationMs = -1;
    this.bufferedPercent = -1;
    this.videoW = 0;
    this.videoH = 0;
    this.speedValue = 1;
    this.tracks = [];
    this.userPaused = false;
    this.pausedByFocus = false;
    this.wasPlayingBeforeFocus = false;
    this.resumeAfterSurfaceLost = false;
    this.lossPauseInFlight = false;
    this.clearLossWatchdog();
    this.lostSurfaceSource = undefined;
    this.surfaceRecoveryPending = undefined;
    this.surfaceRecoveryAttempts = 0;
    this.setState(PlayerState.PREPARING, 'open ' + sourceKind);
    this.log('open source kind=' + sourceKind);
  }

  /** Drop an AVPlayer that still has a seek in flight; old events die with
   * the instance instead of being attributed to a new source request. */
  private async recreateAfterAbandonedSeek(p: media.AVPlayer): Promise<media.AVPlayer> {
    this.clearEmbeddedSubtitles();
    this.log('recreate AVPlayer for new source');
    // Keep the surface lease/id but clear all applied/render state so the new
    // instance can bind the same surface from initialized/prepared.
    this.notifyRenderClear('abandoned-seek');
    this.surfaceApplied = false;
    this.prepareCalled = false;
    this.firstFrameRendered = false;
    this.buffering = false;
    this.tracks = [];
    this.recreateBeforeNextOpen = true;
    this.player = undefined;
    this.pendingSeekMs = -1;
    this.pendingSeekRequestId = -1;
    this.seeking = false;
    this.displayHoldMs = -1;
    try {
      await p.release();
    } catch (err) {
      // Do not lose ownership of an instance that still may be reading the
      // source; abort the source switch instead of creating a second player.
      this.player = p;
      this.sourceAssigned = true;
      this.recreateBeforeNextOpen = true;
      this.seeking = true;
      this.seekFaulted = true;
      this.log('abandoned AVPlayer release failed code=' + (err as BusinessError).code);
      throw err as Error;
    }
    this.nativeFd = -1;
    this.recreateBeforeNextOpen = false;
    this.seekFaulted = false;
    this.timedOutSeekPositionMs = -1;
    this.sourceAssigned = false;
    return this.ensurePlayer();
  }

  private async resetForNewSource(p: media.AVPlayer): Promise<media.AVPlayer> {
    this.ownedResolved?.loader?.dispose();
    this.sourceTransitioning = true;
    this.sourcePhase = 'reset';
    this.initializedIntent = -1;
    this.resetPlaybackFieldsForNewSource();
    this.setState(PlayerState.IDLE, 'reset-for-source');
    if (this.sourceAssigned || this.seeking || this.recreateBeforeNextOpen) {
      return this.recreateAfterAbandonedSeek(p);
    }
    // Blackout first: reset() may leave the last decoded frame on the surface.
    this.notifyRenderClear('source-switch');
    this.pendingSeekMs = -1;
    this.pendingStartMs = 0;
    this.seeking = false;
    this.buffering = false;
    this.resumeAfterSurfaceLost = false;
    this.lossPauseInFlight = false;
    this.clearLossWatchdog();
    this.firstFrameRendered = false;
    this.surfaceApplied = false;
    this.prepareCalled = false;
    this.surfaceApplied = false;
    this.tracks = [];
    this.lastError = undefined;
    this.lastErrorAtMs = 0;
    if (p.state !== 'idle') {
      this.log('reset() before new source, state=' + p.state);
      await p.reset();
      this.log('reset() resolved state=' + p.state);
    }
    return p;
  }

  private async releaseOwnedSource(): Promise<void> {
    this.unwatchNetwork?.();
    this.unwatchNetwork = undefined;
    this.networkEpoch = -1;
    this.nativeFd = -1;
    const owned: ResolvedMedia | undefined = this.ownedResolved;
    this.ownedResolved = undefined;
    if (owned !== undefined) {
      await owned.release();
    }
  }

  private requireNetwork(epoch: number): void {
    if (!PrivacyConsentService.instance().isCurrent(epoch)) {
      throw new MediaResolveError(5411005, PlayerErrorStage.OPEN, 'Network access is disabled');
    }
  }

  private canUseCurrentSource(): boolean {
    return (this.unwatchNetwork === undefined || PrivacyConsentService.instance().isCurrent(this.networkEpoch)) &&
      this.ownedResolved?.checkedHls?.isCurrent() !== false;
  }

  private pendingStartup(): PlaybackStartGate | undefined {
    return this.activeOpenIntent === this.openIntentSeq && this.startupIntent === this.activeOpenIntent ?
      this.startupGate : undefined;
  }

  private mayStartPendingSource(): boolean {
    const startup: PlaybackStartGate | undefined = this.pendingStartup();
    if (startup === undefined || startup.verify()) {
      return true;
    }
    if (!startup.cleanupScheduled) {
      startup.cleanupScheduled = true;
      const intent: number = this.activeOpenIntent;
      this.autoPlay = false;
      this.userPaused = true;
      this.initializedIntent = -1;
      this.markSourceTransition();
      this.reset(this.unwatchNetwork, intent).then((): void => {
        startup.onBlocked();
      }).catch((err: BusinessError): void => {
        this.logError('cancel startup', err);
        startup.onBlocked();
      });
    }
    return false;
  }

  private cancelUnassignedOpen(): void {
    this.currentSpec = undefined;
    this.startupGate = undefined;
    this.initializedIntent = -1;
    this.sourceAssigned = false;
    this.sourceTransitioning = false;
    this.sourcePhase = 'idle';
    this.displayHoldMs = -1;
    this.setState(PlayerState.IDLE, 'startup-cancelled');
  }

  private watchNetworkSource(epoch: number): Promise<void> {
    this.requireNetwork(epoch);
    this.networkEpoch = epoch;
    let wake: () => void = (): void => {};
    const revoked: Promise<void> = new Promise<void>((resolve: () => void): void => { wake = resolve; });
    const unsubscribe: () => void = PrivacyConsentService.instance().onRevoked((): void => {
      if (this.unwatchNetwork !== unsubscribe) {
        return;
      }
      this.autoPlay = false;
      this.userPaused = true;
      this.clearEmbeddedSubtitles();
      this.emit(PlayerEventKind.SUBTITLE, 'network-revoked');
      wake();
      if (this.mayStartPendingSource()) {
        this.reset(unsubscribe).catch((): void => {});
      }
    });
    this.unwatchNetwork = unsubscribe;
    return revoked;
  }

  private nextOpenIntent(): number {
    this.originVerification?.cancel();
    this.retireCheckedHls();
    return ++this.openIntentSeq;
  }

  /** A source command may need to cancel a read before reaching either playback queue. */
  retireCheckedHls(pendingOnly: boolean = false): void {
    if (!pendingOnly || this.openingCheckedHls) {
      this.checkedHlsIntent = -1;
      this.openingCheckedHls = false;
      const session: CheckedHlsSession | undefined = this.checkedHlsSession;
      this.checkedHlsSession = undefined;
      session?.retire();
      if (pendingOnly && session !== undefined && this.ownedResolved?.checkedHls === session) {
        this.markSourceTransition();
        this.reset(this.unwatchNetwork, this.activeOpenIntent).catch((): void => {});
      }
    }
  }

  private usesHttps(target: string): boolean {
    return target.trim().toLowerCase().startsWith('https:');
  }

  private async verifyHttpsOrigin(target: string, epoch: number,
    isCurrent: () => boolean): Promise<HttpsOriginVerification | undefined> {
    const verification: HttpsOriginVerification = new HttpsOriginVerification();
    this.originVerification = verification;
    return await verification.verify(target, epoch, isCurrent) ? verification : undefined;
  }

  private async discardUnassignedOrigin(openIntent: number): Promise<void> {
    if (!this.closeRequested && openIntent === this.openIntentSeq) {
      this.cancelUnassignedOpen();
    }
    await this.releaseOwnedSource();
  }

  /** F1 production open through MediaSourceResolver. */
  async open(spec: MediaSpec, options?: OpenOptions,
    networkEpoch: number = PrivacyConsentService.instance().networkEpoch(), fallbackSource?: SeekableByteSource,
    startup?: PlaybackStartGate): Promise<void> {
    const openIntent: number = this.nextOpenIntent();
    const checked: boolean = spec.checkedHls !== undefined;
    if (checked) {
      this.checkedHlsIntent = openIntent;
      this.openingCheckedHls = true;
    }
    let checkedSession: CheckedHlsSession | undefined = undefined;
    const retiredChecked = (): boolean => checked &&
      (this.checkedHlsIntent !== openIntent || checkedSession?.isRetired() === true);
    this.startupGate = startup;
    this.startupIntent = openIntent;
    this.ownedResolved?.loader?.dispose();
    const authorizedFallback = (): boolean => fallbackSource === undefined ||
      (fallbackSource.isCurrent() && PrivacyConsentService.instance().isCurrent(networkEpoch));
    this.requestedStartMs = options !== undefined ?
      Math.max(0, Math.round(options.startPositionMs)) : 0;
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        throw new Error('engine closed');
      }
      if (openIntent !== this.openIntentSeq || retiredChecked()) {
        this.log('open superseded before start intent=' + openIntent +
          ' latest=' + this.openIntentSeq);
        return;
      }
      if (!authorizedFallback()) {
        const owner: (() => void) | undefined = this.unwatchNetwork;
        if (owner !== undefined && this.canUseCurrentSource()) {
          this.reset(owner).catch((): void => {});
        }
        return;
      }
      this.activeOpenIntent = openIntent;
      try {
      if (spec.kind === MediaKind.URL && startup === undefined) {
        this.requireNetwork(networkEpoch);
      }
      if (checked && !supportsCheckedHlsPlayback()) {
        throw new MediaResolveError(801, PlayerErrorStage.OPEN, 'Checked HLS playback is unavailable');
      }
      const sourceKind: string = spec.logLabel();
      const generation: number = this.metrics.beginOpen(sourceKind, 'A');
      this.sourceGeneration = generation;
      const resolver: MediaSourceResolver | undefined = this.resolver;
      // Intent identity: keep the snapshot aligned with the caller's committed
      // item even if reset/resolve/release fails before beginOpen().
      this.currentSpec = spec;
      if (resolver === undefined) {
        const message: string = 'engine has no MediaSourceResolver; use openFd/openUrl/openHls probes';
        this.createAndReportError(5400102, PlayerErrorStage.OPEN, message);
        throw new Error(message);
      }
      let p: media.AVPlayer = await this.ensurePlayer();
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after ensurePlayer');
        return;
      }
      p = await this.resetForNewSource(p);
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after reset');
        return;
      }
      await this.releaseOwnedSource();
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after release');
        return;
      }
      if (startup !== undefined && !startup.verify()) {
        this.cancelUnassignedOpen();
        return;
      }
      const openOptions: OpenOptions = options !== undefined ? options : new OpenOptions();
      this.autoPlay = openOptions.autoPlay;
      if (openOptions.subtitle !== undefined) {
        this.pendingSubtitle = openOptions.subtitle;
      }
      try {
        if (retiredChecked()) {
          this.cancelUnassignedOpen();
          return;
        }
        if (spec.checkedHls !== undefined) {
          const current = (): boolean => !this.closeRequested && openIntent === this.openIntentSeq &&
            this.checkedHlsIntent === openIntent && this.player === p && this.currentSpec === spec &&
            (startup === undefined || startup.verify());
          checkedSession = new CheckedHlsSession(spec.checkedHls, networkEpoch, current, (): void => {
            if (this.ownedResolved?.checkedHls === checkedSession && openIntent === this.openIntentSeq &&
              !this.closeRequested) {
              this.markSourceTransition();
              this.reset(this.unwatchNetwork, openIntent).catch((): void => {});
            }
          });
          this.checkedHlsSession = checkedSession;
        }
        const resolved: ResolvedMedia = await resolver.resolve(spec, this.seekableFallbackSpec !== spec, checkedSession);
        if (this.closeRequested || !authorizedFallback()) {
          await resolved.release();
          return;
        }
        if (openIntent !== this.openIntentSeq) {
          this.log('open superseded after resolve');
          await resolved.release();
          return;
        }
        if (retiredChecked() || checkedSession?.isCurrent() === false) {
          this.cancelUnassignedOpen();
          await resolved.release();
          return;
        }
        if (startup !== undefined && !startup.verify()) {
          this.cancelUnassignedOpen();
          await resolved.release();
          return;
        }
        if (resolved.kind === MediaKind.URL && !PrivacyConsentService.instance().isCurrent(networkEpoch)) {
          await resolved.release();
          this.requireNetwork(networkEpoch);
        }
        let origin: HttpsOriginVerification | undefined = undefined;
        if (resolved.kind === MediaKind.URL && resolved.byteSource === undefined && resolved.checkedHls === undefined &&
          this.usesHttps(resolved.url)) {
          const current = (): boolean => !this.closeRequested && openIntent === this.openIntentSeq &&
            this.player === p && this.resolver === resolver && this.currentSpec === spec && authorizedFallback() &&
            (startup === undefined || startup.verify());
          try {
            origin = await this.verifyHttpsOrigin(resolved.url, networkEpoch, current);
            if (origin !== undefined && !origin.canCommit()) {
              origin = undefined;
            }
          } catch (err) {
            await resolved.release();
            throw err as Error;
          }
          if (origin === undefined) {
            if (!this.closeRequested && openIntent === this.openIntentSeq) {
              this.cancelUnassignedOpen();
            }
            await resolved.release();
            return;
          }
        }
        this.ownedResolved = resolved;
        this.beginOpen(sourceKind, generation);
        // beginOpen() resets pendingStartMs, so the resume target must be
        // captured after it (F4 continue-watching / surface recovery reopen).
        this.pendingStartMs = spec.isLive() ? 0 : Math.max(0, openOptions.startPositionMs);
        this.displayHoldMs = this.pendingStartMs > 0 ? this.pendingStartMs : -1;
        this.displayHoldSetAt = Date.now();
        this.initializedIntent = openIntent;
        if (startup !== undefined && !startup.verify()) {
          this.cancelUnassignedOpen();
          await this.releaseOwnedSource();
          return;
        }
        if (resolved.kind === MediaKind.FD || resolved.kind === MediaKind.RAWFILE) {
          if (resolved.length <= 0) {
            throw new MediaResolveError(5400108, PlayerErrorStage.OPEN,
              'fd source requires a positive length');
          }
          const src: media.AVFileDescriptor = {
            fd: resolved.fd,
            offset: resolved.offset,
            length: resolved.length
          };
          this.log('set fdSrc offset=' + resolved.offset +
            ' length=' + resolved.length);
          if (openIntent !== this.openIntentSeq) {
            this.log('open superseded before fdSrc');
            return;
          }
          try {
            p.fdSrc = src;
          } finally {
            if (p.state !== 'idle') {
              this.nativeFd = src.fd;
            }
          }
          this.nativeFd = src.fd;
          if (startup !== undefined) {
            startup.assigned = true;
          }
        } else if (resolved.useMediaSource) {
          const revoked: Promise<void> = this.watchNetworkSource(networkEpoch);
          const source: media.MediaSource = resolver.createMediaSource(resolved, (failure: ByteReadFailure): void => {
            if (checked) {
              this.onCheckedHlsReadFailure(p, openIntent, failure);
            } else {
              this.onSeekableReadFailure(p, openIntent, failure);
            }
          });
          const stopped: Promise<void> | undefined = resolved.checkedHls?.stopped ?? resolved.loader?.stopped;
          this.log('setMediaSource kind=' + sourceKind + (resolved.loader === undefined ? '' : ' seekable'));
          if (resolved.checkedHls?.isCurrent() === false) {
            await this.discardUnassignedOrigin(openIntent);
            return;
          }
          if (origin !== undefined && !origin.canCommit()) {
            await this.discardUnassignedOrigin(openIntent);
            return;
          }
          const assignment: Promise<void> = p.setMediaSource(source);
          await Promise.race(stopped === undefined ? [assignment, revoked] : [assignment, revoked, stopped]);
          if (!PrivacyConsentService.instance().isCurrent(networkEpoch) || retiredChecked() ||
            resolved.checkedHls?.isCurrent() === false) {
            return;
          }
          if (openIntent !== this.openIntentSeq) {
            this.log('open superseded after setMediaSource');
            return;
          }
          if (startup !== undefined && !startup.denied) {
            startup.assigned = true;
          }
          this.log('setMediaSource resolved state=' + p.state);
        } else {
          if (openIntent !== this.openIntentSeq) {
            this.log('open superseded before url');
            return;
          }
          this.watchNetworkSource(networkEpoch);
          this.log('set url source');
          if (origin !== undefined && !origin.canCommit()) {
            await this.discardUnassignedOrigin(openIntent);
            return;
          }
          p.url = resolved.url;
          if (startup !== undefined) {
            startup.assigned = true;
          }
        }
      } catch (err) {
        const error: BusinessError = err as BusinessError;
        if (retiredChecked()) {
          if (!this.closeRequested && openIntent === this.openIntentSeq && !this.sourceAssigned) {
            this.cancelUnassignedOpen();
          }
          return;
        }
        if (this.closeRequested || openIntent !== this.openIntentSeq ||
          this.trySeekableFallback(p, typeof error.code === 'number' ? error.code : -1, true)) {
          return;
        }
        this.failOpenAttempt(err as Error, openIntent);
        throw err as Error;
      }
      } catch (err) {
        if (!this.closeRequested) {
          this.failOpenAttempt(err as Error, openIntent);
        }
        throw err as Error;
      } finally {
        if (checked && this.checkedHlsIntent === openIntent) {
          this.openingCheckedHls = false;
          if (this.ownedResolved?.checkedHls !== checkedSession || this.sourcePhase === 'failed') {
            this.retireCheckedHls();
          }
        }
        this.originVerification = undefined;
      }
    });
  }

  /** Probe-compatible fd open (caller owns the fd). */
  async openFd(fd: number, offset: number, length: number, label: string): Promise<void> {
    const openIntent: number = this.nextOpenIntent();
    this.requestedStartMs = 0;
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        throw new Error('engine closed');
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded before start intent=' + openIntent +
          ' latest=' + this.openIntentSeq);
        return;
      }
      this.activeOpenIntent = openIntent;
      try {
      const generation: number = this.metrics.beginOpen('fd', 'A');
      this.sourceGeneration = generation;
      this.currentSpec = MediaSpec.fd(fd, offset, length, label);
      let p: media.AVPlayer = await this.ensurePlayer();
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after ensurePlayer');
        return;
      }
      p = await this.resetForNewSource(p);
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after reset');
        return;
      }
      await this.releaseOwnedSource();
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after release');
        return;
      }
      this.pendingStartMs = 0;
      this.autoPlay = true;
      this.beginOpen('fd', generation);
      this.initializedIntent = openIntent;
      const src: media.AVFileDescriptor = { fd: fd, offset: offset, length: length };
      this.log('set fdSrc offset=' + offset + ' length=' + length);
      p.fdSrc = src;
      } catch (err) {
        if (!this.closeRequested) {
          this.failOpenAttempt(err as Error, openIntent);
        }
        throw err as Error;
      }
    });
  }

  /** Probe-compatible URL open (plain AVPlayer.url). */
  async openUrl(url: string, label: string): Promise<void> {
    const epoch: number = PrivacyConsentService.instance().networkEpoch();
    const openIntent: number = this.nextOpenIntent();
    this.requestedStartMs = 0;
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        throw new Error('engine closed');
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded before start intent=' + openIntent +
          ' latest=' + this.openIntentSeq);
        return;
      }
      this.activeOpenIntent = openIntent;
      try {
      this.requireNetwork(epoch);
      const generation: number = this.metrics.beginOpen('url', 'A');
      this.sourceGeneration = generation;
      this.currentSpec = MediaSpec.url(url, label);
      let p: media.AVPlayer = await this.ensurePlayer();
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after ensurePlayer');
        return;
      }
      p = await this.resetForNewSource(p);
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after reset');
        return;
      }
      await this.releaseOwnedSource();
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after release');
        return;
      }
      let origin: HttpsOriginVerification | undefined = undefined;
      if (this.usesHttps(url)) {
        const current = (): boolean => !this.closeRequested && openIntent === this.openIntentSeq && this.player === p;
        origin = await this.verifyHttpsOrigin(url, epoch, current);
        if (origin === undefined || !origin.canCommit()) {
          if (current()) {
            this.cancelUnassignedOpen();
          }
          return;
        }
      }
      this.pendingStartMs = 0;
      this.autoPlay = true;
      this.beginOpen('url', generation);
      this.initializedIntent = openIntent;
      this.watchNetworkSource(epoch);
      this.log('set url source');
      if (origin !== undefined && !origin.canCommit()) {
        await this.discardUnassignedOrigin(openIntent);
        return;
      }
      p.url = url;
      } catch (err) {
        if (!this.closeRequested) {
          this.failOpenAttempt(err as Error, openIntent);
        }
        throw err as Error;
      } finally {
        this.originVerification = undefined;
      }
    });
  }

  /** Probe-compatible HLS open (MediaSource, no MIME per S2 finding). */
  async openHls(url: string, label: string): Promise<void> {
    const epoch: number = PrivacyConsentService.instance().networkEpoch();
    const openIntent: number = this.nextOpenIntent();
    this.requestedStartMs = 0;
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        throw new Error('engine closed');
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded before start intent=' + openIntent +
          ' latest=' + this.openIntentSeq);
        return;
      }
      this.activeOpenIntent = openIntent;
      try {
      this.requireNetwork(epoch);
      const generation: number = this.metrics.beginOpen('hls', 'A');
      this.sourceGeneration = generation;
      this.currentSpec = MediaSpec.url(url, label);
      let p: media.AVPlayer = await this.ensurePlayer();
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after ensurePlayer');
        return;
      }
      p = await this.resetForNewSource(p);
      if (this.closeRequested) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after reset');
        return;
      }
      await this.releaseOwnedSource();
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after release');
        return;
      }
      let origin: HttpsOriginVerification | undefined = undefined;
      if (this.usesHttps(url)) {
        const current = (): boolean => !this.closeRequested && openIntent === this.openIntentSeq && this.player === p;
        origin = await this.verifyHttpsOrigin(url, epoch, current);
        if (origin === undefined || !origin.canCommit()) {
          if (current()) {
            this.cancelUnassignedOpen();
          }
          return;
        }
      }
      this.pendingStartMs = 0;
      this.autoPlay = true;
      this.beginOpen('hls', generation);
      this.initializedIntent = openIntent;
      const revoked: Promise<void> = this.watchNetworkSource(epoch);
      const source: media.MediaSource = media.createMediaSourceWithUrl(url);
      this.log('setMediaSource kind=hls');
      if (origin !== undefined && !origin.canCommit()) {
        await this.discardUnassignedOrigin(openIntent);
        return;
      }
      await Promise.race([p.setMediaSource(source), revoked]);
      if (!PrivacyConsentService.instance().isCurrent(epoch)) {
        return;
      }
      if (openIntent !== this.openIntentSeq) {
        this.log('open superseded after setMediaSource');
        return;
      }
      this.log('setMediaSource resolved state=' + p.state);
      } catch (err) {
        if (!this.closeRequested) {
          this.failOpenAttempt(err as Error, openIntent);
        }
        throw err as Error;
      } finally {
        this.originVerification = undefined;
      }
    });
  }

  // ---------------------------------------------------------------------
  // Surface token/epoch fence and loss/rebind recovery
  // ---------------------------------------------------------------------

  /** Probe-compatible attach without lease token (unmanaged epoch). */
  setSurfaceId(surfaceId: string, epoch: number = 0): void {
    this.attachSurface(surfaceId, epoch, '');
  }

  attachSurface(surfaceId: string, epoch: number, leaseId: string = ''): boolean {
    if (this.released || this.closeRequested) {
      this.log('SURFACE attach rejected: engine closed');
      return false;
    }
    if (surfaceId.length === 0) {
      this.detachSurface('', epoch, leaseId, 'empty-attach');
      return false;
    }
    const managed: boolean = leaseId.length > 0 && epoch > 0;
    if (managed) {
      if (this.surfaceLeaseId.length > 0 && leaseId !== this.surfaceLeaseId) {
        if (this.surfaceValid) {
          this.log('SURFACE attach rejected: lease token changed while bound old=' +
            this.surfaceLeaseId + ' new=' + leaseId + ' epoch=' + epoch);
          return false;
        }
        this.surfaceLeaseId = leaseId;
        this.surfaceFenceEpoch = 0;
        this.log('SURFACE lease token switched to ' + leaseId);
      } else if (this.surfaceLeaseId.length === 0) {
        this.surfaceLeaseId = leaseId;
      }
      if (epoch < this.surfaceFenceEpoch) {
        this.log('SURFACE attach rejected: stale epoch=' + epoch + ' fence=' +
          this.surfaceFenceEpoch + ' lease=' + leaseId + ' idLen=' + surfaceId.length);
        return false;
      }
      if (epoch === this.surfaceFenceEpoch && this.surfaceLost) {
        this.log('SURFACE attach rejected: loss epoch already consumed epoch=' + epoch +
          ' lease=' + leaseId);
        return false;
      }
      if (epoch === this.surfaceFenceEpoch && this.surfaceValid && surfaceId !== this.surfaceId) {
        this.log('SURFACE attach rejected: same epoch different surfaceId epoch=' + epoch +
          ' lease=' + leaseId + ' idLen=' + surfaceId.length);
        return false;
      }
      this.surfaceFenceEpoch = epoch;
      this.surfaceEpoch = epoch;
    } else {
      if (this.surfaceLost && this.surfaceValid) {
        // A valid surface is authoritative; ignore a stale unmanaged loss marker.
        this.surfaceLost = false;
      }
      this.surfaceEpoch = epoch > 0 ? epoch : this.surfaceEpoch + 1;
    }
    const same: boolean = surfaceId === this.surfaceId;
    this.surfaceId = surfaceId;
    this.surfaceValid = true;
    this.surfaceLost = false;
    this.lostSurfaceSource = undefined;
    if (!same) {
      this.surfaceApplied = false;
    }
    this.log('SURFACE attach idLen=' + surfaceId.length + ' lease=' +
      (leaseId.length > 0 ? leaseId : '-') + ' epoch=' + this.surfaceEpoch +
      ' fence=' + this.surfaceFenceEpoch + ' same=' + (same ? 'true' : 'false'));
    const p: media.AVPlayer | undefined = this.player;
    if (p !== undefined) {
      this.tryApplySurface(p);
      this.scheduleSurfaceRecovery('surface-attached');
    }
    this.emit(PlayerEventKind.SURFACE, 'attach epoch=' + this.surfaceEpoch);
    return true;
  }

  /** Probe-compatible loss without lease token (unmanaged epoch). */
  handleSurfaceLost(surfaceId: string, epoch: number = 0): void {
    this.detachSurface(surfaceId, epoch, '', 'surface-lost');
  }

  detachSurface(surfaceId: string, epoch: number, leaseId: string = '', reason: string = 'lost'): void {
    if (this.released || this.closeRequested) {
      return;
    }
    const p: media.AVPlayer | undefined = this.player;
    const playerState: string = p !== undefined ? p.state : 'none';
    const managed: boolean = leaseId.length > 0 && epoch > 0;
    if (managed) {
      if (this.surfaceLeaseId.length > 0 && leaseId !== this.surfaceLeaseId) {
        this.log('SURFACE loss rejected: lease token mismatch old=' + this.surfaceLeaseId +
          ' new=' + leaseId + ' epoch=' + epoch);
        return;
      }
      if (epoch < this.surfaceFenceEpoch) {
        this.log('SURFACE loss rejected: stale epoch=' + epoch + ' fence=' +
          this.surfaceFenceEpoch + ' lease=' + leaseId);
        return;
      }
      if (this.surfaceLost && epoch === this.surfaceFenceEpoch) {
        this.log('SURFACE loss duplicate ignored epoch=' + epoch + ' lease=' + leaseId);
        return;
      }
      if (surfaceId.length > 0 && this.surfaceId.length > 0 && surfaceId !== this.surfaceId) {
        this.log('SURFACE loss rejected: stale surface id epoch=' + epoch +
          ' lease=' + leaseId + ' idLen=' + surfaceId.length);
        return;
      }
      this.surfaceFenceEpoch = epoch;
      this.surfaceEpoch = epoch;
    } else {
      this.surfaceEpoch = this.surfaceEpoch + 1;
      if (this.surfaceLost) {
        this.log('SURFACE loss duplicate ignored (unmanaged)');
        return;
      }
    }
    const hadSurface: boolean = this.surfaceValid;
    if (hadSurface) {
      const ownsSurface: boolean = managed ? leaseId === this.surfaceLeaseId : surfaceId === this.surfaceId;
      const spec: MediaSpec | undefined = this.currentSpec;
      this.lostSurfaceSource =
        ownsSurface && p !== undefined && spec !== undefined && this.activeOpenIntent === this.openIntentSeq ?
          { player: p, spec, intent: this.activeOpenIntent, generation: this.sourceGeneration } : undefined;
    }
    this.surfaceId = '';
    this.surfaceApplied = false;
    this.surfaceValid = false;
    this.surfaceLost = true;
    this.log('SURFACE lost cached surfaceId cleared reason=' + reason + ' idLen=' +
      surfaceId.length + ' lease=' + (leaseId.length > 0 ? leaseId : '-') +
      ' epoch=' + this.surfaceEpoch + ' playerState=' + playerState);
    this.notifyRenderClear('surface-lost');
    this.emit(PlayerEventKind.SURFACE, 'lost epoch=' + this.surfaceEpoch);
    if (p === undefined) {
      this.resumeAfterSurfaceLost = false;
      return;
    }
    if (p.state === 'playing') {
      const wasUserPaused: boolean = this.userPaused;
      this.resumeAfterSurfaceLost = !wasUserPaused;
      this.log('SURFACE lost while playing: pause for rebind, resumeAfterLoss=' +
        this.resumeAfterSurfaceLost);
      this.pauseForSurfaceLoss(p);
    } else if (p.state === 'paused') {
      this.resumeAfterSurfaceLost = false;
      this.log('SURFACE lost while paused: no auto resume');
    } else if (p.state === 'prepared') {
      this.resumeAfterSurfaceLost = false;
      this.log('SURFACE lost while prepared: rebind will re-attach without play');
    } else {
      this.resumeAfterSurfaceLost = false;
      this.log('SURFACE lost state=' + p.state + '; no auto resume');
    }
    if (hadSurface && p.state === 'error') {
      this.markSurfaceRecoveryPending('loss-observed-error-state');
    }
  }

  private pauseForSurfaceLoss(p: media.AVPlayer): void {
    this.lossPauseInFlight = true;
    this.armLossWatchdog(p);
    p.pause().then(() => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.lossPauseInFlight = false;
      this.log('SURFACE loss pause completed state=' + p.state);
      this.settleResumeAfterSurfaceLoss(p, 'loss-pause-completed');
    }).catch((err: BusinessError) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.lossPauseInFlight = false;
      this.log('SURFACE loss pause failed code=' + err.code + ' state=' + p.state);
      if (p.state === 'paused' || (p.state === 'playing' && this.surfaceApplied)) {
        this.settleResumeAfterSurfaceLoss(p, 'loss-pause-failed');
      }
    });
  }

  private armLossWatchdog(p: media.AVPlayer): void {
    if (!this.resumeAfterSurfaceLost || this.lossWatchdogId >= 0) {
      return;
    }
    this.lossWatchdogId = setTimeout((): void => {
      this.lossWatchdogId = -1;
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.log('SURFACE loss resume watchdog fired state=' + p.state +
        ' surfaceApplied=' + this.surfaceApplied + ' pauseInFlight=' + this.lossPauseInFlight);
      this.settleResumeAfterSurfaceLoss(p, 'watchdog');
    }, LOSS_RESUME_WATCHDOG_MS);
  }

  private clearLossWatchdog(): void {
    if (this.lossWatchdogId >= 0) {
      clearTimeout(this.lossWatchdogId);
      this.lossWatchdogId = -1;
    }
  }

  /**
   * The S3 F1 precondition: never clear resume intent before the loss pause
   * settled, and never call play() while the pause is still in flight.
   */
  private settleResumeAfterSurfaceLoss(p: media.AVPlayer, source: string): void {
    if (!this.resumeAfterSurfaceLost) {
      return;
    }
    if (!this.surfaceValid || !this.surfaceApplied || this.surfaceLost) {
      this.log('SURFACE resume waiting for valid surface source=' + source +
        ' valid=' + this.surfaceValid + ' applied=' + this.surfaceApplied +
        ' lost=' + this.surfaceLost);
      return;
    }
    if (this.lossPauseInFlight) {
      this.log('SURFACE resume waiting for loss pause source=' + source + ' state=' + p.state);
      this.armLossWatchdog(p);
      return;
    }
    const state: media.AVPlayerState = p.state;
    if (state === 'paused' || state === 'prepared') {
      this.resumeAfterSurfaceLost = false;
      this.clearLossWatchdog();
      this.log('SURFACE resume after pause+rebind source=' + source + ' state=' + state);
      this.playInternal('surface-rebind-resume');
    } else if (state === 'playing') {
      this.resumeAfterSurfaceLost = false;
      this.clearLossWatchdog();
      this.log('SURFACE already playing after rebind; no extra play source=' + source);
    } else {
      this.log('SURFACE resume deferred source=' + source + ' state=' + state);
    }
  }

  private matchesSurfaceSource(source: SurfacePlaybackSource): boolean {
    return this.player === source.player && this.currentSpec === source.spec &&
      this.sourceGeneration === source.generation && this.activeOpenIntent === source.intent &&
      this.openIntentSeq === source.intent;
  }

  private markSurfaceRecoveryPending(reason: string): void {
    const player: media.AVPlayer | undefined = this.player;
    const spec: MediaSpec | undefined = this.currentSpec;
    if (player === undefined || spec === undefined || this.activeOpenIntent !== this.openIntentSeq ||
      (this.lastError !== undefined && this.lastError.userMessageKey !== 'player.error.surface')) {
      return;
    }
    this.surfaceRecoveryPending = { player, spec, intent: this.activeOpenIntent, generation: this.sourceGeneration };
    this.log('SURFACE recovery pending reason=' + reason + ' lease=' +
      (this.surfaceLeaseId.length > 0 ? this.surfaceLeaseId : '-') + ' epoch=' + this.surfaceEpoch);
  }

  private scheduleSurfaceRecovery(reason: string): void {
    const source: SurfacePlaybackSource | undefined = this.surfaceRecoveryPending;
    if (source === undefined || !this.surfaceValid) {
      return;
    }
    this.surfaceRecoveryPending = undefined;
    if (!this.matchesSurfaceSource(source)) {
      return;
    }
    if (this.surfaceRecoveryAttempts >= 1) {
      this.log('SURFACE recovery skipped: already attempted once');
      return;
    }
    this.surfaceRecoveryAttempts++;
    const recoveryEpoch: number = this.surfaceEpoch;
    const targetMs: number = this.positionMs;
    const shouldPlay: boolean = this.resumeAfterSurfaceLost;
    this.log('SURFACE recovery scheduled reason=' + reason + ' target=' + targetMs +
      'ms shouldPlay=' + shouldPlay + ' (reset+reopen, no createAVPlayer)');
    setTimeout((): void => {
      if (this.released || this.closeRequested || this.sourceTransitioning || !this.surfaceValid ||
        recoveryEpoch !== this.surfaceEpoch || !this.matchesSurfaceSource(source) ||
        (this.lastError !== undefined && this.lastError.userMessageKey !== 'player.error.surface')) {
        this.log('SURFACE recovery skipped: source changed or transitioning');
        return;
      }
      this.log('SURFACE recovery start: reset+reopen same AVPlayer');
      this.open(source.spec, new OpenOptions(shouldPlay, targetMs), PrivacyConsentService.instance().networkEpoch(),
        undefined, this.pendingStartup()).catch((err: BusinessError) => {
        this.log('SURFACE recovery reopen failed code=' + err.code);
      });
    }, 0);
  }

  private tryApplySurface(p: media.AVPlayer): boolean {
    if (!this.surfaceValid || this.surfaceId.length === 0) {
      this.log('SURFACE apply skipped: cached surface is invalid/empty');
      return false;
    }
    if (this.surfaceApplied) {
      return false;
    }
    const state: media.AVPlayerState = p.state;
    const allowed: boolean = state === 'initialized' || state === 'prepared' || state === 'playing' ||
      state === 'paused' || state === 'completed' || state === 'stopped';
    if (!allowed) {
      this.log('SURFACE apply deferred: state=' + state + ' epoch=' + this.surfaceEpoch +
        ' lease=' + (this.surfaceLeaseId.length > 0 ? this.surfaceLeaseId : '-'));
      return false;
    }
    try {
      p.surfaceId = this.surfaceId;
      this.surfaceApplied = true;
      this.surfaceLost = false;
      const wasLost: boolean = this.resumeAfterSurfaceLost;
      this.log('surfaceId bound state=' + state + ' epoch=' + this.surfaceEpoch +
        ' lease=' + (this.surfaceLeaseId.length > 0 ? this.surfaceLeaseId : '-') +
        (wasLost ? ' (rebind-resume-pending)' : ''));
      const reboundCb: ((surfaceId: string, epoch: number, state: string) => void) | undefined =
        this.callbacks.onSurfaceRebound;
      if (reboundCb !== undefined) {
        reboundCb(this.surfaceId, this.surfaceEpoch, state);
      }
      this.emit(PlayerEventKind.SURFACE, 'bound state=' + state + ' epoch=' + this.surfaceEpoch);
      this.settleResumeAfterSurfaceLoss(p, 'surface-applied');
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.surfaceApplied = false;
      this.logError('set surfaceId', e);
      if (!this.sourceTransitioning) {
        this.createAndReportError(e.code, PlayerErrorStage.SURFACE, e.message);
      }
      return false;
    }
  }

  // ---------------------------------------------------------------------
  // Commands
  // ---------------------------------------------------------------------

  private isControllable(state: media.AVPlayerState): boolean {
    return state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed';
  }

  private playInternal(reason: string): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !this.canUseCurrentSource()) {
      this.log('play skipped: no player reason=' + reason);
      return;
    }
    const state: media.AVPlayerState = p.state;
    if (state !== 'prepared' && state !== 'paused' && state !== 'completed') {
      this.log('play skipped: state=' + state + ' reason=' + reason);
      return;
    }
    if (!this.mayStartPendingSource()) {
      return;
    }
    this.userPaused = false;
    this.pausedByFocus = false;
    if (state === 'completed') {
      this.log('play() in completed state: SDK restarts from 0 reason=' + reason);
    }
    this.log('play() call state=' + state + ' reason=' + reason);
    const playGeneration: number = this.sourceGeneration;
    const playIntent: number = this.activeOpenIntent;
    p.play().then(() => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.log('play() promise resolved state=' + p.state);
    }).catch((err: BusinessError) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning || playIntent !== this.openIntentSeq ||
        playGeneration !== this.sourceGeneration) {
        this.log('play() rejection ignored: stale source/generation/intent');
        return;
      }
      if (this.trySeekableFallback(p, err.code)) {
        return;
      }
      this.logError('play', err);
      this.createAndReportError(err.code, PlayerErrorStage.PLAY, err.message);
    });
  }

  play(): void {
    this.playInternal('user');
  }

  /** Plays and waits for the underlying AVPlayer play promise. */
  playAndWait(timeoutMs: number = 2500): Promise<boolean> {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || !this.canUseCurrentSource()) {
      return Promise.resolve(false);
    }
    const state: media.AVPlayerState = p.state;
    if (state !== 'prepared' && state !== 'paused' && state !== 'completed') {
      return Promise.resolve(false);
    }
    if (!this.mayStartPendingSource()) {
      return Promise.resolve(false);
    }
    this.userPaused = false;
    this.pausedByFocus = false;
    const playGeneration: number = this.sourceGeneration;
    const playIntent: number = this.activeOpenIntent;
    return new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      let settled: boolean = false;
      const timer: number = setTimeout((): void => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(false);
      }, timeoutMs);
      p.play().then((): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        if (this.released || this.closeRequested || this.player !== p ||
          this.sourceTransitioning || playIntent !== this.openIntentSeq ||
          playGeneration !== this.sourceGeneration) {
          resolve(false);
          return;
        }
        resolve(p.state === 'playing' || p.state === 'paused' || p.state === 'completed');
      }).catch((err: BusinessError): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        if (this.released || this.closeRequested || this.player !== p) {
          resolve(false);
          return;
        }
        if (this.sourceTransitioning || playIntent !== this.openIntentSeq ||
          playGeneration !== this.sourceGeneration) {
          resolve(false);
          return;
        }
        if (this.trySeekableFallback(p, err.code)) {
          resolve(false);
          return;
        }
        this.logError('play', err);
        this.createAndReportError(err.code, PlayerErrorStage.PLAY, err.message);
        resolve(false);
      });
    });
  }

  private pauseInternal(reason: string): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      this.log('pause skipped: no player reason=' + reason);
      return;
    }
    if (p.state !== 'playing') {
      this.log('pause skipped: state=' + p.state + ' reason=' + reason);
      return;
    }
    this.log('pause() call reason=' + reason);
    const pauseGeneration: number = this.sourceGeneration;
    const pauseIntent: number = this.activeOpenIntent;
    p.pause().then(() => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      this.log('pause() promise resolved state=' + p.state + ' reason=' + reason);
    }).catch((err: BusinessError) => {
      if (this.released || this.closeRequested || this.player !== p) {
        return;
      }
      if (this.sourceTransitioning || pauseIntent !== this.openIntentSeq ||
        pauseGeneration !== this.sourceGeneration) {
        this.log('pause() rejection ignored: stale source/generation/intent');
        return;
      }
      this.logError('pause', err);
      this.createAndReportError(err.code, PlayerErrorStage.PAUSE, err.message);
    });
  }

  pause(): void {
    this.userPaused = true;
    this.resumeAfterSurfaceLost = false;
    this.lossPauseInFlight = false;
    this.clearLossWatchdog();
    this.pauseInternal('user');
  }

  private seekInternal(p: media.AVPlayer, targetMs: number, reason: string, clampToDuration: boolean,
    trackState: boolean): number {
    if (this.sourceTransitioning || !this.canUseCurrentSource() || this.currentSpec?.isLive() === true) {
      return -1;
    }
    let target: number = targetMs;
    let duration: number = this.readDuration(p);
    if (clampToDuration && duration > 0) {
      target = Math.max(0, Math.min(target, duration - 200));
    }
    target = Math.max(0, Math.round(target));
    const requestId: number = ++this.seekRequestSeq;
    this.pendingSeekMs = target;
    this.pendingSeekRequestId = requestId;
    this.displayHoldMs = target;
    this.displayHoldSetAt = Date.now();
    this.positionBeforeSeekMs = trackState ? this.positionMs : target;
    this.seeking = true;
    this.embedded.beginSeek(requestId, target);
    this.bindEmbeddedSubtitles(p);
    this.emit(PlayerEventKind.SUBTITLE, 'seek-started');
    if (trackState) {
      this.setState(PlayerState.SEEKING, 'seek target=' + target + ' reason=' + reason);
    }
    this.log('seek(' + target + ', SEEK_CLOSEST) from=' + this.positionOf(p) + 'ms duration=' +
      duration + 'ms reason=' + reason);
    this.metrics.onSeekRequest(target, reason, this.sourceGeneration);
    try {
      p.seek(target, media.SeekMode.SEEK_CLOSEST);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      if (this.trySeekableFallback(p, e.code) || this.sourceTransitioning) {
        return -1;
      }
      this.pendingSeekMs = -1;
      this.pendingSeekRequestId = -1;
      this.seeking = false;
      this.displayHoldMs = -1;
      this.embedded.cancelSeek(requestId, this.positionOf(p));
      this.bindEmbeddedSubtitles(p);
      this.metrics.onSeekFailed(e.code, this.sourceGeneration);
      this.setState(this.mapAvState(p.state), 'seek-failed');
      this.logError('seek', e);
      if (this.callbacks.onSeekFailed !== undefined) {
        this.callbacks.onSeekFailed(requestId, target, e.code);
      }
      if (!this.sourceTransitioning) {
        this.createAndReportError(e.code, PlayerErrorStage.SEEK, e.message);
      }
      return -1;
    }
    return this.sourceTransitioning ? -1 : requestId;
  }

  seek(targetMs: number): number {
    if (this.currentSpec?.isLive() === true) {
      return -1;
    }
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      this.log('seek skipped: no player');
      return -1;
    }
    if (this.seekFaulted) {
      this.log('seek skipped: previous seek unresolved');
      return -1;
    }
    if (p.state === 'initialized') {
      this.pendingStartMs = Math.max(0, targetMs);
      this.displayHoldMs = this.pendingStartMs;
      this.displayHoldSetAt = Date.now();
      this.log('seek deferred to prepared target=' + targetMs);
      return -1;
    }
    if (!this.isControllable(p.state)) {
      this.log('seek skipped: state=' + p.state);
      return -1;
    }
    const rounded: number = Math.max(0, Math.round(targetMs));
    if (this.seeking && this.pendingSeekMs === rounded) {
      this.log('seek ignored: duplicate target=' + rounded + 'ms while seeking');
      return -1;
    }
    return this.seekInternal(p, targetMs, 'user', true, true);
  }

  isSeekPending(): boolean {
    return this.seeking || this.seekFaulted;
  }

  getSeekRecoveryPositionMs(): number {
    return this.timedOutSeekPositionMs;
  }

  timeoutSeek(requestId: number = this.pendingSeekRequestId): void {
    const p: media.AVPlayer | undefined = this.player;
    if (p === undefined || this.sourceTransitioning || requestId < 0 || requestId !== this.pendingSeekRequestId) {
      return;
    }
    // The SDK callback has no request ID. Retire this player before sending another seek.
    this.timedOutSeekPositionMs = this.positionBeforeSeekMs;
    this.seekFaulted = true;
    this.recreateBeforeNextOpen = true;
    this.pendingSeekMs = -1;
    this.pendingSeekRequestId = -1;
    this.seeking = false;
    this.displayHoldMs = -1;
    this.embedded.cancelSeek(requestId, this.positionOf(p));
    this.bindEmbeddedSubtitles(p);
    this.setState(this.buffering ? PlayerState.BUFFERING : this.mapAvState(p.state), 'seek-timeout');
  }

  /**
   * Begin a source transition synchronously, before the caller commits its own
   * item identity. The open task itself may wait behind engine work; without
   * this mark, events from the outgoing player could be attributed to the new
   * item during that gap.
   */
  markSourceTransition(keepPosition: boolean = false): void {
    this.ownedResolved?.loader?.dispose();
    this.sourceTransitioning = true;
    this.sourcePhase = 'pending';
    if (keepPosition) {
      this.clearEmbeddedSubtitles();
      return;
    }
    this.resetPlaybackFieldsForNewSource();
    // The outgoing player may keep decoding briefly; subscribers must not see
    // its position under the incoming item in this window.
    this.setState(PlayerState.IDLE, 'source-transition');
  }

  isSourceTransitioning(): boolean {
    return this.sourceTransitioning;
  }

  getRequestedStartPositionMs(): number {
    return this.requestedStartMs;
  }

  getOpenIntentSeq(): number {
    return this.openIntentSeq;
  }

  /** Clear fields that belong to the outgoing source before any await. */
  private resetPlaybackFieldsForNewSource(): void {
    this.clearEmbeddedSubtitles();
    this.positionMs = 0;
    this.displayHoldMs = -1;
    this.durationMs = -1;
    this.bufferedPercent = -1;
    this.videoW = 0;
    this.videoH = 0;
    this.firstFrameRendered = false;
    this.tracks = [];
    this.buffering = false;
    this.lastError = undefined;
    this.lastErrorAtMs = 0;
    this.speedValue = 1;
    this.lastLogSecond = -1;
  }

  /**
   * Seek used by controller-confirmed requests: never leaves a deferred
   * pendingStartMs behind, because a failed verification must have no
   * positioning side effect.
   */
  seekExact(targetMs: number): number {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined || this.seekFaulted) {
      return -1;
    }
    if (!this.isControllable(p.state)) {
      this.log('seek exact rejected: state=' + p.state);
      return -1;
    }
    const rounded: number = Math.max(0, Math.round(targetMs));
    if (this.seeking && this.pendingSeekMs === rounded) {
      this.log('seek exact ignored: duplicate target=' + rounded + 'ms');
      return -1;
    }
    return this.seekInternal(p, rounded, 'verified', true, true);
  }

  /** S2/S3 probe helper: relative seek. */
  seekTo(targetMs: number): void {
    this.seek(targetMs);
  }

  seekBy(deltaMs: number): void {
    this.seek(this.currentPosition() + deltaMs);
  }

  currentPosition(): number {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      return this.positionMs;
    }
    const position: number = this.positionOf(p);
    if (position >= 0) {
      this.positionMs = position;
    }
    return this.positionMs;
  }

  get videoWidth(): number {
    return this.videoW;
  }

  get videoHeight(): number {
    return this.videoH;
  }

  setRate(rate: number): void {
    this.setSpeed(rate);
  }

  /** Applies and remembers the AVPlayer scale type for the current/next source. */
  setVideoScaleType(type: media.VideoScaleType): void {
    this.videoScaleTypeValue = type;
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      this.log('setVideoScaleType stored: no player type=' + type);
      return;
    }
    try {
      p.videoScaleType = type;
      this.log('videoScaleType=' + type);
    } catch (err) {
      this.logError('set videoScaleType', err as BusinessError);
    }
  }

  setSpeed(rate: number): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      this.log('setSpeed skipped: no player');
      return;
    }
    if (!this.isControllable(p.state)) {
      this.log('setSpeed skipped: state=' + p.state);
      return;
    }
    const clamped: number = Math.max(0.125, Math.min(4, rate));
    this.log('setPlaybackRate(' + clamped + ') call state=' + p.state);
    this.metrics.onSpeedRequest(clamped, this.sourceGeneration);
    try {
      p.setPlaybackRate(clamped);
      this.speedValue = clamped;
      this.emit(PlayerEventKind.SPEED, 'request=' + clamped);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.metrics.onSpeedFailed(e.code, this.sourceGeneration);
      this.logError('setPlaybackRate', e);
      if (!this.sourceTransitioning) {
        this.createAndReportError(e.code, PlayerErrorStage.PLAY, e.message);
      }
    }
  }

  /**
   * F2 interface completion: application-gain volume for the right-half
   * vertical gesture (research G-05: AVPlayer.setVolume, not system volume).
   * Additive only; no existing playback semantics change.
   */
  setVolume(volume: number): void {
    const p: media.AVPlayer | undefined = this.player;
    if (this.released || this.closeRequested || p === undefined) {
      this.log('setVolume skipped: no player');
      return;
    }
    if (!this.isControllable(p.state)) {
      this.log('setVolume skipped: state=' + p.state);
      return;
    }
    const clamped: number = Math.max(0, Math.min(1, volume));
    try {
      p.setVolume(clamped);
      this.log('setVolume(' + clamped.toFixed(2) + ') call state=' + p.state);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.logError('setVolume', e);
    }
  }

  selectTrack(trackIndex: number): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      const p: media.AVPlayer | undefined = this.player;
      if (this.released || this.closeRequested || p === undefined) {
        throw new Error('engine closed');
      }
      if (trackIndex < 0) {
        throw new Error('invalid track index=' + trackIndex);
      }
      const state: media.AVPlayerState = p.state;
      if (state !== 'prepared' && state !== 'playing' && state !== 'paused') {
        const error: PlaybackError = classifyPlaybackError(5400102, PlayerErrorStage.TRACK,
          'selectTrack not allowed in state=' + state);
        this.reportError(error);
        throw new Error(error.friendlyText);
      }
      try {
        this.log('selectTrack index=' + trackIndex + ' state=' + state);
        await p.selectTrack(trackIndex);
        this.log('selectTrack accepted index=' + trackIndex);
        this.refreshTracksSoon(p);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        const error: PlaybackError = classifyPlaybackError(e.code, PlayerErrorStage.TRACK, e.message);
        this.reportError(error);
        throw err as Error;
      }
    });
  }

  private unbindEmbeddedSubtitles(): void {
    const owner: media.AVPlayer | undefined = this.subtitleSubscriptionOwner;
    const callback: ((info: media.SubtitleInfo) => void) | undefined = this.subtitleSubscription;
    this.subtitleSubscriptionOwner = undefined;
    this.subtitleSubscription = undefined;
    if (owner !== undefined && callback !== undefined) {
      try {
        owner.off('subtitleUpdate', callback);
      } catch (err) {
        this.log('subtitle off code=' + (err as BusinessError).code);
      }
    }
  }

  private clearEmbeddedSubtitles(): void {
    const intent: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    this.subtitleIntent = undefined;
    this.subtitleSourceEpoch++;
    this.observedSubtitleTrack = undefined;
    this.lastConfirmedSubtitleTrack = -1;
    if (intent !== undefined) {
      this.cancelSubtitleAttempt(intent);
    }
    this.embedded.reset();
    this.unbindEmbeddedSubtitles();
  }

  private canSelectSubtitleOn(p: media.AVPlayer): boolean {
    return this.player === p && !this.released && !this.closeRequested && !this.sourceTransitioning &&
      this.activeOpenIntent === this.openIntentSeq && this.canUseCurrentSource() &&
      (p.state === 'prepared' || p.state === 'playing' || p.state === 'paused');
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
    const mayRender: boolean = this.embedded.acceptsEvents();
    if (intent === undefined || intent.player !== p || !this.ownsSubtitleIntent(intent) || !mayRender) {
      return;
    }
    const epoch: number = this.embedded.epoch;
    const callback: (info: media.SubtitleInfo) => void = (info: media.SubtitleInfo): void => {
      if (this.subtitleSubscription !== callback || !this.ownsSubtitleIntent(intent) ||
        info === undefined || info === null) {
        return;
      }
      const positionMs: number = this.positionOf(p);
      const raw: string | undefined = info.text;
      const text: string | undefined = raw === undefined ? undefined : SubtitleHtmlParser.parse(
        raw.slice(0, SubtitleLimits.MAX_CUE_CHARS), false).lines.map((line: SubtitleLine): string => line.plainText()).join('\n');
      if (this.embedded.accept(epoch, text, info.startTime, info.duration, positionMs)) {
        if (!this.seeking) {
          this.positionMs = positionMs;
        }
        this.emit(PlayerEventKind.SUBTITLE, 'cue-updated');
      }
    };
    try {
      p.on('subtitleUpdate', callback);
      this.subtitleSubscription = callback;
      this.subtitleSubscriptionOwner = p;
    } catch (err) {
      this.log('subtitle on code=' + (err as BusinessError).code);
    }
  }

  private isSubtitleTrack(index: number): boolean {
    return index >= 0 && this.tracks.some((track: TrackInfo): boolean =>
      track.kind === TrackKind.SUBTITLE && track.index === index);
  }

  private onSubtitleTrackChange(index: number, isSelected: boolean): void {
    const intent: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    if (intent === undefined || !this.ownsSubtitleIntent(intent) || !this.isSubtitleTrack(index)) {
      return;
    }
    if (isSelected) {
      this.subtitleObservationSeq++;
      this.recordSubtitleTrack(intent, index);
    } else if (this.observedSubtitleTrack === index ||
      (this.observedSubtitleTrack === undefined && intent.attempt?.deselectIndex === index)) {
      this.subtitleObservationSeq++;
      this.recordSubtitleTrack(intent, -1);
    }
  }

  private async checkSelectedSubtitle(intent: SubtitleSelectionIntent): Promise<void> {
    if (!this.ownsSubtitleIntent(intent)) {
      return;
    }
    const observation: number = ++this.subtitleObservationSeq;
    try {
      const indexes: number[] = await intent.player.getSelectedTracks();
      if (!this.ownsSubtitleIntent(intent) || observation !== this.subtitleObservationSeq) {
        return;
      }
      // The SDK only guarantees audio/video indexes here. Use an explicitly reported subtitle index.
      const subtitleIndexes: number[] = indexes.filter((index: number): boolean => this.isSubtitleTrack(index));
      if (subtitleIndexes.length === 1) {
        this.recordSubtitleTrack(intent, subtitleIndexes[0]);
      }
    } catch (err) {
      if (this.ownsSubtitleIntent(intent)) {
        this.log('getSelectedTracks code=' + (err as BusinessError).code);
      }
    }
  }

  private recordSubtitleTrack(intent: SubtitleSelectionIntent, index: number): void {
    this.observedSubtitleTrack = index;
    const attempt: SubtitleTrackAttempt | undefined = intent.attempt;
    if (attempt !== undefined) {
      if (index === attempt.index) {
        attempt.confirmed = true;
        if (!attempt.recovery && this.embedded.confirmPending(index)) {
          this.bindEmbeddedSubtitles(intent.player);
        }
        if (attempt.accepted) {
          this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.CONFIRMED);
        }
      } else {
        attempt.sawConflict = true;
        if (attempt.confirmed) {
          attempt.confirmed = false;
          this.embedded.invalidatePendingCue();
          this.bindEmbeddedSubtitles(intent.player);
        }
      }
      return;
    }
    if (index === intent.desired) {
      if (this.embedded.trackIndex !== index) {
        this.applyConfirmedSubtitle(intent, index, 'track-reconciled');
      }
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
    const p: media.AVPlayer = intent.player;
    const position: number = this.positionOf(p);
    if (!this.seeking) {
      this.positionMs = position;
    }
    this.lastConfirmedSubtitleTrack = index;
    this.embedded.finishSelection(index, position);
    this.bindEmbeddedSubtitles(p);
    this.emit(PlayerEventKind.SUBTITLE, reason);
  }

  private cancelSubtitleAttempt(intent: SubtitleSelectionIntent): void {
    const attempt: SubtitleTrackAttempt | undefined = intent.attempt;
    if (attempt !== undefined) {
      intent.attempt = undefined;
      clearTimeout(attempt.timer);
      attempt.resolve(SubtitleSelectionResult.CANCELLED);
    }
  }

  private finishSubtitleAttempt(intent: SubtitleSelectionIntent, attempt: SubtitleTrackAttempt,
    result: SubtitleSelectionResult): void {
    if (intent.attempt !== attempt) {
      return;
    }
    intent.attempt = undefined;
    clearTimeout(attempt.timer);
    if (!this.ownsSubtitleIntent(intent)) {
      attempt.resolve(SubtitleSelectionResult.CANCELLED);
      return;
    }
    attempt.resolve(result);
    if (result === SubtitleSelectionResult.CONFIRMED) {
      this.applyConfirmedSubtitle(intent, attempt.index, attempt.recovery ? 'track-restored' : 'track-selected');
      this.refreshTracksSoon(intent.player);
      return;
    }
    this.embedded.finishSelection(-1, this.positionOf(intent.player));
    this.bindEmbeddedSubtitles(intent.player);
    if (!attempt.recovery) {
      intent.desired = intent.previous;
    }
    this.emit(PlayerEventKind.SUBTITLE, 'track-unconfirmed');
    if (!attempt.recovery || (attempt.sawConflict && this.observedSubtitleTrack !== intent.desired)) {
      this.recoverSubtitleTrack(intent, !attempt.recovery);
    }
  }

  private async recoverSubtitleTrack(intent: SubtitleSelectionIntent, verifyPrevious: boolean = false): Promise<void> {
    // Leave the native track-change dispatch before starting another selection.
    await Promise.resolve();
    const deselectIndex: number = this.observedSubtitleTrack ?? -1;
    if (!this.ownsSubtitleIntent(intent) || intent.attempt !== undefined || intent.recoveriesLeft <= 0 ||
      (!verifyPrevious && this.observedSubtitleTrack === intent.desired) ||
      (intent.desired >= 0 ? !this.isSubtitleTrack(intent.desired) : deselectIndex < 0)) {
      return;
    }
    intent.recoveriesLeft--;
    this.issueSubtitleAttempt(intent, deselectIndex, true);
  }

  private issueSubtitleAttempt(intent: SubtitleSelectionIntent, deselectIndex: number,
    recovery: boolean): Promise<SubtitleSelectionResult> {
    const attempt: SubtitleTrackAttempt = new SubtitleTrackAttempt(intent.desired, deselectIndex, recovery);
    intent.attempt = attempt;
    this.embedded.beginSelection(attempt.index);
    this.bindEmbeddedSubtitles(intent.player);
    this.emit(PlayerEventKind.SUBTITLE, 'track-selecting');
    if (!this.ownsSubtitleIntent(intent) || intent.attempt !== attempt) {
      this.cancelSubtitleAttempt(intent);
      return attempt.result;
    }
    attempt.timer = setTimeout((): void => {
      this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.TIMED_OUT);
    }, SUBTITLE_CONFIRM_TIMEOUT_MS);
    const nativeFailure = (err: BusinessError): void => {
      if (this.ownsSubtitleIntent(intent) && intent.attempt === attempt) {
        this.log('subtitle select code=' + err.code);
        this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.REJECTED);
      }
    };
    try {
      const p: media.AVPlayer = intent.player;
      const operation: Promise<void> = attempt.index >= 0 ? p.selectTrack(attempt.index) : p.deselectTrack(deselectIndex);
      operation.then((): void => {
        if (!this.isSubtitleSourceCurrent(intent)) {
          return;
        }
        if (this.subtitleIntent === intent && intent.attempt === attempt) {
          attempt.accepted = true;
          if (attempt.confirmed) {
            this.finishSubtitleAttempt(intent, attempt, SubtitleSelectionResult.CONFIRMED);
            return;
          }
        }
        // A late native operation can change the actual track. Recheck the latest intent for this source.
        const current: SubtitleSelectionIntent | undefined = this.subtitleIntent;
        if (current !== undefined) {
          this.checkSelectedSubtitle(current);
        }
      }).catch(nativeFailure);
    } catch (err) {
      nativeFailure(err as BusinessError);
    }
    return attempt.result;
  }

  async selectEmbeddedSubtitle(trackIndex: number): Promise<void> {
    const p: media.AVPlayer | undefined = this.player;
    if (p === undefined || !this.canSelectSubtitleOn(p)) {
      throw new Error('当前无法切换内嵌字幕');
    }
    if (trackIndex !== -1 && !this.isSubtitleTrack(trackIndex)) {
      throw new Error('未找到内嵌字幕轨');
    }
    const previous: SubtitleSelectionIntent | undefined = this.subtitleIntent;
    if (previous !== undefined && previous.attempt === undefined && this.embedded.trackIndex === trackIndex &&
      previous.desired === trackIndex && (trackIndex >= 0 || this.observedSubtitleTrack === -1)) {
      return;
    }
    const intent: SubtitleSelectionIntent = new SubtitleSelectionIntent(p, this.sourceGeneration, this.openIntentSeq,
      this.subtitleSourceEpoch, this.unwatchNetwork === undefined ? -1 : this.networkEpoch,
      this.lastConfirmedSubtitleTrack, trackIndex);
    const deselectIndex: number = this.observedSubtitleTrack ?? previous?.attempt?.index ?? intent.previous;
    this.subtitleIntent = intent;
    if (previous !== undefined) {
      this.cancelSubtitleAttempt(previous);
    }
    this.embedded.cancelSeek(this.pendingSeekRequestId, this.positionOf(p));
    if (trackIndex < 0 && deselectIndex < 0) {
      this.embedded.finishSelection(-1, this.positionOf(p));
      this.unbindEmbeddedSubtitles();
      this.emit(PlayerEventKind.SUBTITLE, 'track-cleared');
      return;
    }
    const result: SubtitleSelectionResult = await this.issueSubtitleAttempt(intent, deselectIndex, false);
    if (!this.ownsSubtitleIntent(intent) || result === SubtitleSelectionResult.CANCELLED) {
      throw new Error('字幕选轨已取消');
    }
    if (result !== SubtitleSelectionResult.CONFIRMED) {
      throw new Error(result === SubtitleSelectionResult.TIMED_OUT ? '字幕选轨超时' : '无法切换内嵌字幕');
    }
  }

  addSubtitle(spec: SubtitleSpec): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        throw new Error('engine closed');
      }
      const p: media.AVPlayer | undefined = this.player;
      if (p === undefined || p.state === 'idle' || p.state === 'stopped') {
        this.pendingSubtitle = spec;
        this.log('subtitle queued kind=' + spec.kind);
        return;
      }
      if (p.state === 'initialized' && !this.prepareCalled) {
        this.pendingSubtitle = spec;
        await this.applyPendingSubtitle(p);
        return;
      }
      const error: PlaybackError = classifyPlaybackError(5400102, PlayerErrorStage.SUBTITLE,
        'addSubtitle must run before prepare; playback-time subtitle switch requires reset+reopen');
      this.pendingSubtitle = spec;
      this.reportError(error);
      throw new Error(error.friendlyText);
    });
  }

  async stop(): Promise<void> {
    this.originVerification?.cancel();
    this.retireCheckedHls();
    const current: media.AVPlayer | undefined = this.player;
    if ((this.ownedResolved?.loader !== undefined || this.ownedResolved?.checkedHls !== undefined) &&
      current !== undefined && !this.isControllable(current.state)) {
      await this.reset();
      return;
    }
    this.ownedResolved?.loader?.dispose();
    this.clearEmbeddedSubtitles();
    this.emit(PlayerEventKind.SUBTITLE, 'stop');
    await this.enqueue(async (): Promise<void> => {
      if (this.released || this.closeRequested) {
        this.log('stop skipped: engine closed');
        return;
      }
      const p: media.AVPlayer | undefined = this.player;
      if (p === undefined) {
        this.log('stop skipped: no player');
        return;
      }
      if (!this.isControllable(p.state)) {
        this.log('stop skipped: state=' + p.state);
        return;
      }
      if (this.seeking) {
        this.recreateBeforeNextOpen = true;
      }
      this.clearEmbeddedSubtitles();
      this.userPaused = true;
      this.log('stop() call');
      try {
        await p.stop();
        this.timedOutSeekPositionMs = -1;
        this.lastState = p.state;
        this.log('stop() resolved state=' + p.state);
        this.seeking = false;
        this.pendingSeekMs = -1;
        this.pendingSeekRequestId = -1;
        this.buffering = false;
        this.resumeAfterSurfaceLost = false;
        this.clearLossWatchdog();
        this.sourceAssigned = false;
        this.recreateBeforeNextOpen = true;
        this.setState(PlayerState.IDLE, 'stop');
        this.notifyRenderClear('stop');
      } catch (err) {
        if (!this.released) {
          this.logError('stop', err as BusinessError);
        }
      }
    });
  }

  private clearResetSource(): void {
    this.clearEmbeddedSubtitles();
    this.currentSpec = undefined;
    this.sourceLabel = 'none';
    this.sourceAssigned = false;
    this.sourceTransitioning = false;
    this.sourcePhase = 'idle';
    this.initializedIntent = -1;
    this.startupGate = undefined;
    this.pendingStartMs = 0;
    this.pendingSeekMs = -1;
    this.pendingSeekRequestId = -1;
    this.seeking = false;
    this.resetPlaybackFieldsForNewSource();
  }

  async reset(networkOwner?: () => void, startupIntent: number = -1, discardSource: boolean = false): Promise<void> {
    if ((networkOwner === undefined || this.unwatchNetwork === networkOwner) &&
      (startupIntent < 0 || startupIntent === this.openIntentSeq)) {
      this.originVerification?.cancel();
      this.retireCheckedHls();
      if (!discardSource) {
        this.clearEmbeddedSubtitles();
        const resolved: ResolvedMedia | undefined = this.ownedResolved;
        if (resolved?.loader !== undefined) {
          this.initializedIntent = -1;
          resolved.loader.dispose();
        }
      }
    }
    await this.enqueue(async (): Promise<void> => {
      if (startupIntent >= 0 && startupIntent !== this.openIntentSeq) {
        return;
      }
      if (networkOwner !== undefined && this.unwatchNetwork !== networkOwner) {
        return;
      }
      if (this.released || this.closeRequested) {
        if (discardSource) {
          throw new Error('player closed before source reset');
        }
        this.log('reset skipped: engine closed');
        return;
      }
      const p: media.AVPlayer | undefined = this.player;
      if (!discardSource) {
        this.clearEmbeddedSubtitles();
      }
      if (p === undefined) {
        this.log('reset skipped: no player');
        this.pendingSubtitle = undefined;
        if (discardSource) {
          this.clearResetSource();
          await this.releaseOwnedSource();
          this.setState(PlayerState.IDLE, 'reset');
        }
        return;
      }
      if (networkOwner !== undefined) {
        // A cancelled setMediaSource may still be settling while the AVPlayer reports idle.
        this.initializedIntent = -1;
        this.clearLossWatchdog();
        try {
          await this.recreateAfterAbandonedSeek(p);
        } catch (err) {
          await p.reset();
        }
        this.currentSpec = undefined;
        this.pendingSubtitle = undefined;
        await this.releaseOwnedSource();
        this.sourceTransitioning = false;
        this.sourcePhase = 'idle';
        this.setState(PlayerState.IDLE, 'network-disabled');
        return;
      }
      if (p.state === 'idle') {
        this.log('reset skipped: already idle');
        if (discardSource) {
          this.clearResetSource();
        }
        await this.releaseOwnedSource();
        this.currentSpec = undefined;
        this.pendingSubtitle = undefined;
        this.timedOutSeekPositionMs = -1;
        this.sourceAssigned = false;
        this.recreateBeforeNextOpen = true;
        if (startupIntent >= 0) {
          this.sourceTransitioning = false;
          this.sourcePhase = 'idle';
        }
        this.setState(PlayerState.IDLE, 'reset');
        return;
      }
      if (this.seeking) {
        this.recreateBeforeNextOpen = true;
      }
      this.log('reset() call state=' + p.state);
      if (!discardSource) {
        this.notifyRenderClear('reset');
      }
      try {
        await p.reset();
        if (discardSource) {
          this.clearResetSource();
          this.notifyRenderClear('reset');
        }
        this.prepareCalled = false;
        this.surfaceApplied = false;
        this.pendingSeekMs = -1;
        this.pendingSeekRequestId = -1;
        this.timedOutSeekPositionMs = -1;
        this.pendingStartMs = 0;
        this.seeking = false;
        this.displayHoldMs = -1;
        this.buffering = false;
        this.resumeAfterSurfaceLost = false;
        this.lossPauseInFlight = false;
        this.clearLossWatchdog();
        this.firstFrameRendered = false;
        this.tracks = [];
        this.lastError = undefined;
        this.lastErrorAtMs = 0;
        this.currentSpec = undefined;
        this.pendingSubtitle = undefined;
        this.sourceAssigned = false;
        this.recreateBeforeNextOpen = true;
        await this.releaseOwnedSource();
        if (startupIntent >= 0) {
          this.sourceTransitioning = false;
          this.sourcePhase = 'idle';
        }
        this.setState(PlayerState.IDLE, 'reset');
        this.log('reset() resolved state=' + p.state);
      } catch (err) {
        if (!this.released) {
          this.logError('reset', err as BusinessError);
        }
        if (discardSource) {
          throw err as Error;
        }
      }
    });
  }

  release(): Promise<void> {
    if (this.releaseInFlight !== undefined) {
      return this.releaseInFlight;
    }
    if (this.released || (this.closeRequested && !this.releaseFailed)) {
      return Promise.resolve();
    }
    let finish: () => void = () => {};
    let fail: (error: Error) => void = (_error: Error): void => {};
    const attempt = new Promise<void>((resolve: () => void, reject: (error: Error) => void): void => {
      finish = resolve;
      fail = reject;
    });
    // Release state notifications can call release() synchronously.
    this.releaseInFlight = attempt;
    this.releaseOnce().then((): void => {
      this.releaseInFlight = undefined;
      finish();
    }, (error: Error): void => {
      this.releaseInFlight = undefined;
      fail(error);
    });
    return attempt;
  }

  private async releaseOnce(): Promise<void> {
    if (this.closeRequested) {
      // A previous teardown kept the player/source after two failed release
      // attempts. Allow an explicit retry instead of a permanent dead end.
      this.releaseFailed = false;
      this.released = false;
      this.log('release() retry requested');
      await this.enqueue(async (): Promise<void> => {
        await this.teardown();
      });
      return;
    }
    // Stop new commands immediately, while teardown waits behind operations
    // that are already in flight (for example an Open awaiting createAVPlayer).
    this.closeRequested = true;
    this.originVerification?.cancel();
    this.retireCheckedHls();
    this.clearEmbeddedSubtitles();
    this.ownedResolved?.loader?.dispose();
    this.setState(PlayerState.RELEASING, 'release-requested');
    this.log('release() requested; queued behind in-flight operations');
    await this.enqueue(async (): Promise<void> => {
      await this.teardown();
    });
  }

  private async teardown(): Promise<void> {
    if (this.released) {
      return;
    }
    this.released = true;
    this.clearLossWatchdog();
    this.metrics.logSummary('release');
    const p: media.AVPlayer | undefined = this.player;
    this.player = undefined;
    this.lastState = 'released';
    this.sourceAssigned = false;
    this.currentSpec = undefined;
    this.startupGate = undefined;
    this.seekableFallbackSpec = undefined;
    this.pendingSubtitle = undefined;
    this.resumeAfterSurfaceLost = false;
    this.lossPauseInFlight = false;
    this.surfaceRecoveryPending = undefined;
    this.lostSurfaceSource = undefined;
    this.surfaceId = '';
    this.surfaceApplied = false;
    this.surfaceValid = false;
    this.surfaceLost = false;
    this.log('release() call');
    this.notifyRenderClear('release');
    if (p === undefined) {
      await this.releaseOwnedSource();
      this.setState(PlayerState.RELEASED, 'release');
      this.callbacks.onState('released', 'USER', this.sourceLabel);
      return;
    }
    try {
      p.off('stateChange');
      p.off('error');
      p.off('timeUpdate');
      p.off('seekDone');
      p.off('videoSizeChange');
      p.off('startRenderFrame');
      p.off('audioInterrupt');
      p.off('bufferingUpdate');
      p.off('trackChange');
      p.off('trackInfoUpdate');
      p.off('speedDone');
      p.off('playbackRateDone');
    } catch (err) {
      // Callback unregistration failure must not block release.
    }
    let released: boolean = false;
    let lastCode: number = -1;
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        await p.release();
        released = true;
        this.log('release() resolved attempt=' + attempt);
        break;
      } catch (err) {
        lastCode = (err as BusinessError).code;
        this.log('release() failed attempt=' + attempt + ' code=' + lastCode);
        if (attempt === 0) {
          // A transient release failure gets one bounded backoff retry; the
          // player stays detached/ignored by identity meanwhile.
          await new Promise<void>((resolve: () => void): void => {
            setTimeout(resolve, 150);
          });
        }
      }
    }
    if (!released) {
      // Still not released: the player may be reading the owned source/fd.
      // Keep both alive and surface the failure instead of closing a file in
      // active use. release() can be called again to retry teardown.
      this.player = p;
      this.sourceAssigned = true;
      this.recreateBeforeNextOpen = true;
      this.released = false;
      this.releaseFailed = true;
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
