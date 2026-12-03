import { hilog } from '@kit.PerformanceAnalysisKit';
import { PlaybackDiagnostics } from './PlaybackDiagnostics';

/**
 * W2-F7 playback metrics/diagnostics.
 *
 * Design constraints:
 * - Single-writer: every method is called from the engine/controller thread
 *   (ArkTS UI thread); AVPlayer callbacks are dispatched there as well. No
 *   cross-thread mutable state and no locks are needed. snapshot() returns a
 *   detached copy for readers/overlays.
 * - Low overhead: only lifecycle/command boundaries are recorded. There is no
 *   per-frame instrumentation and no allocation in timeUpdate/buffering
 *   percent paths. Latency samples use fixed-size rings (64 entries).
 * - Privacy: the module stores the source *type* only (rawfile/url/hls/fd).
 *   File names, URLs, query strings and headers are never recorded. Error
 *   text is redacted before it is stored or logged.
 * - Logs are structured and start with the `HYMETRIC` prefix so they can be
 *   filtered with `hilog -T HYMETRIC`.
 */

const DOMAIN: number = 0x0000;
const TAG: string = 'HYMETRIC';
const RING_CAPACITY: number = 64;
const MAX_ERROR_TEXT: number = 160;

/** Redacts URLs, file URIs and absolute paths from diagnostic text. */
export function sanitizeMetricsText(text: string): string {
  if (text.length === 0) {
    return '';
  }
  let clean: string = text;
  clean = clean.replace(/https?:\/\/[^\s]+/g, '<url>');
  clean = clean.replace(/file:\/\/[^\s]+/g, '<path>');
  clean = clean.replace(/rawfile:[^\s]+/g, 'rawfile:<redacted>');
  clean = clean.replace(/[A-Za-z]:\\[^\s]+/g, '<path>');
  if (clean.length > MAX_ERROR_TEXT) {
    clean = clean.substring(0, MAX_ERROR_TEXT) + '...';
  }
  return clean;
}

/**
 * Immutable-by-convention diagnostics snapshot. Produced on demand by
 * PlayerMetrics.snapshot(); never mutated by the metrics hot path.
 */
export class PlayerMetricsSnapshot {
  engine: string = 'A';
  generation: number = 0;
  sourceType: string = 'none';
  state: string = 'idle';
  openedAtMs: number = 0;
  initializedAtMs: number = 0;
  preparedAtMs: number = 0;
  firstFrameAtMs: number = 0;
  playingAtMs: number = 0;
  openToSourceMs: number = -1;
  openToInitializedMs: number = -1;
  openToPreparedMs: number = -1;
  openToFirstFrameMs: number = -1;
  openToPlayingMs: number = -1;
  durationMs: number = -1;
  videoWidth: number = 0;
  videoHeight: number = 0;
  trackCount: number = 0;
  stateChanges: number = 0;
  seekRequests: number = 0;
  seekDone: number = 0;
  seekFailed: number = 0;
  seekLatencyLastMs: number = -1;
  seekLatencyMinMs: number = -1;
  seekLatencyMaxMs: number = -1;
  seekLatencyAvgMs: number = -1;
  seekLatencyP50Ms: number = -1;
  speedRequests: number = 0;
  speedDone: number = 0;
  speedFailed: number = 0;
  speedLatencyLastMs: number = -1;
  speedLatencyP50Ms: number = -1;
  bufferingCount: number = 0;
  rebufferCount: number = 0;
  bufferTotalMs: number = 0;
  rebufferTotalMs: number = 0;
  buffering: boolean = false;
  errorCount: number = 0;
  lastErrorCode: number = 0;
  lastErrorStage: string = 'none';
  lastErrorCategory: string = 'none';
  lastErrorMessage: string = '';
  commandOpen: number = 0;
  commandPlay: number = 0;
  commandPause: number = 0;
  commandSeek: number = 0;
  commandSpeed: number = 0;
}

export class PlayerMetrics {
  private engineValue: string = 'A';
  private generationValue: number = 0;
  private sourceTypeValue: string = 'none';
  private stateValue: string = 'idle';

  // Per-source timeline (absolute wall-clock ms; 0 = not reached).
  private openRequestedAtMs: number = 0;
  private sourceOpenedAtMs: number = 0;
  private initializedAtMs: number = 0;
  private preparedAtMs: number = 0;
  private firstFrameAtMs: number = 0;
  private playingAtMs: number = 0;
  private durationMs: number = -1;
  private videoWidth: number = 0;
  private videoHeight: number = 0;
  private trackCount: number = 0;
  private stateChanges: number = 0;

  // Seek: one in-flight request at a time (engine serializes/dedupes).
  private seekRequests: number = 0;
  private seekDone: number = 0;
  private seekFailed: number = 0;
  private seekPendingAtMs: number = -1;
  private seekPendingTargetMs: number = -1;
  private seekLatencyLastMs: number = -1;
  private seekLatencyMinMs: number = -1;
  private seekLatencyMaxMs: number = -1;
  private seekLatencySumMs: number = 0;
  private seekLatencyRing: number[] = [];

  // Speed: request -> playbackRateDone/speedDone.
  private speedRequests: number = 0;
  private speedDone: number = 0;
  private speedFailed: number = 0;
  private speedPendingAtMs: number = -1;
  private speedPendingRate: number = 0;
  private speedLatencyLastMs: number = -1;
  private speedLatencyRing: number[] = [];

  // Buffering/rebuffering.
  private bufferingCount: number = 0;
  private rebufferCount: number = 0;
  private bufferTotalMs: number = 0;
  private rebufferTotalMs: number = 0;
  private bufferingValue: boolean = false;
  private bufferStartAtMs: number = 0;
  private bufferIsRebuffer: boolean = false;

  // Errors.
  private errorCount: number = 0;
  private lastErrorCode: number = 0;
  private lastErrorStage: string = 'none';
  private lastErrorCategory: string = 'none';
  private lastErrorMessage: string = '';

  // Controller command counters.
  private commandOpen: number = 0;
  private commandPlay: number = 0;
  private commandPause: number = 0;
  private commandSeek: number = 0;
  private commandSpeed: number = 0;

  constructor() {
    for (let i = 0; i < RING_CAPACITY; i++) {
      this.seekLatencyRing.push(-1);
      this.speedLatencyRing.push(-1);
    }
  }

  /**
   * Starts a new source generation. Called when the engine actually begins
   * processing an open (after command serialization). Cumulative counters are
   * preserved; the per-source timeline and in-flight request state are reset.
   */
  beginOpen(sourceType: string, engine: string): number {
    const now: number = Date.now();
    if (this.bufferingValue) {
      this.closeBuffer(now, 'source-change');
    }
    this.generationValue++;
    this.engineValue = engine;
    this.sourceTypeValue = sourceType;
    this.stateValue = 'opening';
    this.openRequestedAtMs = now;
    this.sourceOpenedAtMs = 0;
    this.initializedAtMs = 0;
    this.preparedAtMs = 0;
    this.firstFrameAtMs = 0;
    this.playingAtMs = 0;
    this.durationMs = -1;
    this.videoWidth = 0;
    this.videoHeight = 0;
    this.trackCount = 0;
    this.stateChanges = 0;
    this.seekPendingAtMs = -1;
    this.seekPendingTargetMs = -1;
    this.speedPendingAtMs = -1;
    this.speedPendingRate = 0;
    this.log('event=open_request gen=' + this.generationValue + ' engine=' + engine +
      ' src=' + sourceType);
    return this.generationValue;
  }

  /** The resolver finished and the engine is assigning the source to AVPlayer. */
  sourceOpened(generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.sourceOpenedAtMs = Date.now();
    this.log('event=source_ready gen=' + generation +
      ' open_to_source_ms=' + this.elapsed(this.openRequestedAtMs, this.sourceOpenedAtMs));
  }

  onInitialized(generation: number): void {
    if (generation !== this.generationValue || this.initializedAtMs > 0) {
      return;
    }
    this.initializedAtMs = Date.now();
    this.log('event=initialized gen=' + generation +
      ' open_to_initialized_ms=' + this.elapsed(this.openRequestedAtMs, this.initializedAtMs));
  }

  onPrepared(generation: number, durationMs: number, width: number, height: number): void {
    if (generation !== this.generationValue || this.preparedAtMs > 0) {
      return;
    }
    this.preparedAtMs = Date.now();
    this.durationMs = durationMs;
    this.videoWidth = width;
    this.videoHeight = height;
    this.log('event=prepared gen=' + generation +
      ' open_to_prepared_ms=' + this.elapsed(this.openRequestedAtMs, this.preparedAtMs) +
      ' duration_ms=' + durationMs + ' video=' + width + 'x' + height);
  }

  onFirstFrame(generation: number): void {
    if (generation !== this.generationValue || this.firstFrameAtMs > 0) {
      return;
    }
    this.firstFrameAtMs = Date.now();
    this.log('event=first_frame gen=' + generation +
      ' open_to_first_frame_ms=' + this.elapsed(this.openRequestedAtMs, this.firstFrameAtMs));
  }

  onPlaying(generation: number): void {
    if (generation !== this.generationValue || this.playingAtMs > 0) {
      return;
    }
    this.playingAtMs = Date.now();
    this.log('event=playing gen=' + generation +
      ' open_to_playing_ms=' + this.elapsed(this.openRequestedAtMs, this.playingAtMs));
  }

  onStateChange(previous: string, next: string, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.stateValue = next;
    this.stateChanges++;
    PlaybackDiagnostics.instance().recordState(this.engineValue, previous, next);
    this.log('event=state from=' + previous + ' to=' + next + ' gen=' + generation);
  }

  onSeekRequest(targetMs: number, reason: string, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.seekRequests++;
    this.seekPendingAtMs = Date.now();
    this.seekPendingTargetMs = targetMs;
    PlaybackDiagnostics.instance().recordSeekRequest(this.engineValue);
    this.log('event=seek_request gen=' + generation + ' target_ms=' + targetMs +
      ' reason=' + reason);
  }

  onSeekDone(actualMs: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    const now: number = Date.now();
    let latency: number = -1;
    const requestedTarget: number = this.seekPendingTargetMs;
    if (this.seekPendingAtMs >= 0) {
      latency = this.elapsed(this.seekPendingAtMs, now);
      this.recordSeekLatency(latency);
    }
    this.seekPendingAtMs = -1;
    this.seekPendingTargetMs = -1;
    this.seekDone++;
    PlaybackDiagnostics.instance().recordSeekDone(this.engineValue, latency);
    this.log('event=seek_done gen=' + generation + ' target_ms=' + requestedTarget +
      ' actual_ms=' + actualMs + ' latency_ms=' + latency);
  }

  onSeekFailed(code: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.seekPendingAtMs = -1;
    this.seekPendingTargetMs = -1;
    this.seekFailed++;
    PlaybackDiagnostics.instance().recordSeekFailed(this.engineValue, code);
    this.log('event=seek_failed gen=' + generation + ' code=' + code);
  }

  onSpeedRequest(rate: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.speedRequests++;
    this.speedPendingAtMs = Date.now();
    this.speedPendingRate = rate;
    this.log('event=speed_request gen=' + generation + ' rate=' + rate);
  }

  onSpeedDone(rate: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    if (this.speedPendingAtMs < 0) {
      // AVPlayer also reports the internal 1.0x reset after prepare; that is
      // not a user setSpeed request and must not skew latency statistics.
      return;
    }
    const now: number = Date.now();
    const requestedRate: number = this.speedPendingRate;
    const latency: number = this.elapsed(this.speedPendingAtMs, now);
    this.speedLatencyLastMs = latency;
    this.pushRing(this.speedLatencyRing, latency, this.speedDone);
    this.speedPendingAtMs = -1;
    this.speedPendingRate = 0;
    this.speedDone++;
    this.log('event=speed_done gen=' + generation + ' rate=' + rate +
      ' requested_rate=' + requestedRate + ' latency_ms=' + latency);
  }

  onSpeedFailed(code: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.speedPendingAtMs = -1;
    this.speedPendingRate = 0;
    this.speedFailed++;
    this.log('event=speed_failed gen=' + generation + ' code=' + code);
  }

  onBufferingStart(generation: number): void {
    if (generation !== this.generationValue || this.bufferingValue) {
      return;
    }
    this.bufferingValue = true;
    this.bufferStartAtMs = Date.now();
    this.bufferIsRebuffer = this.firstFrameAtMs > 0 || this.playingAtMs > 0;
    this.bufferingCount++;
    if (this.bufferIsRebuffer) {
      this.rebufferCount++;
    }
    this.log('event=buffer_start gen=' + generation +
      ' kind=' + (this.bufferIsRebuffer ? 'rebuffer' : 'initial') +
      ' count=' + this.bufferingCount + ' rebuffer_count=' + this.rebufferCount);
  }

  onBufferingEnd(generation: number): void {
    if (generation !== this.generationValue || !this.bufferingValue) {
      return;
    }
    this.closeBuffer(Date.now(), 'avplayer');
    this.log('event=buffer_end gen=' + generation +
      ' total_buffer_ms=' + this.bufferTotalMs +
      ' total_rebuffer_ms=' + this.rebufferTotalMs);
  }

  onError(code: number, stage: string, category: string, message: string, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.errorCount++;
    this.lastErrorCode = code;
    this.lastErrorStage = stage;
    this.lastErrorCategory = category;
    this.lastErrorMessage = sanitizeMetricsText(message);
    PlaybackDiagnostics.instance().recordError(this.engineValue, code, stage, category);
    // Structured log intentionally omits the raw message; snapshot carries a
    // redacted copy for the debug overlay.
    this.log('event=error gen=' + generation + ' code=' + code + ' stage=' + stage +
      ' category=' + category + ' count=' + this.errorCount);
  }

  onTracks(count: number, generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.trackCount = count;
    this.log('event=tracks gen=' + generation + ' count=' + count);
  }

  onCommand(kind: string, detail: string, generation: number): void {
    if (kind === 'open') {
      this.commandOpen++;
    } else if (kind === 'play') {
      this.commandPlay++;
    } else if (kind === 'pause') {
      this.commandPause++;
    } else if (kind === 'seek') {
      this.commandSeek++;
    } else if (kind === 'speed') {
      this.commandSpeed++;
    }
    const suffix: string = detail.length > 0 ? ' ' + detail : '';
    this.log('event=cmd name=' + kind + suffix + ' gen=' + generation);
  }

  onEnded(generation: number): void {
    if (generation !== this.generationValue) {
      return;
    }
    this.logSummary('ended');
  }

  /** Structured single-line summary, used by logs and debug overlays. */
  formatSummaryLine(): string {
    const snap: PlayerMetricsSnapshot = this.snapshot();
    return 'event=summary engine=' + snap.engine + ' gen=' + snap.generation +
      ' src=' + snap.sourceType + ' state=' + snap.state +
      ' open_init=' + this.fmt(snap.openToInitializedMs) +
      ' open_prepared=' + this.fmt(snap.openToPreparedMs) +
      ' open_first_frame=' + this.fmt(snap.openToFirstFrameMs) +
      ' open_playing=' + this.fmt(snap.openToPlayingMs) +
      ' duration_ms=' + snap.durationMs +
      ' video=' + snap.videoWidth + 'x' + snap.videoHeight +
      ' tracks=' + snap.trackCount +
      ' seek=' + snap.seekRequests + '/' + snap.seekDone + '/' + snap.seekFailed +
      ' seek_p50=' + this.fmt(snap.seekLatencyP50Ms) +
      ' seek_last=' + this.fmt(snap.seekLatencyLastMs) +
      ' seek_min_max=' + this.fmt(snap.seekLatencyMinMs) + '/' + this.fmt(snap.seekLatencyMaxMs) +
      ' speed=' + snap.speedRequests + '/' + snap.speedDone + '/' + snap.speedFailed +
      ' speed_p50=' + this.fmt(snap.speedLatencyP50Ms) +
      ' buffer=' + snap.bufferingCount + ' rebuffer=' + snap.rebufferCount +
      ' buffer_ms=' + snap.bufferTotalMs + ' rebuffer_ms=' + snap.rebufferTotalMs +
      ' errors=' + snap.errorCount +
      ' last_error=' + snap.lastErrorCode + '/' + snap.lastErrorStage + '/' + snap.lastErrorCategory +
      ' cmd=' + snap.commandOpen + '/' + snap.commandPlay + '/' + snap.commandPause + '/' +
      snap.commandSeek + '/' + snap.commandSpeed;
  }

  /** Human-readable multi-line summary for a future F2 debug overlay. */
  formatSummary(): string {
    const snap: PlayerMetricsSnapshot = this.snapshot();
    const lines: string[] = [];
    lines.push('engine=' + snap.engine + ' gen=' + snap.generation + ' src=' + snap.sourceType +
      ' state=' + snap.state);
    lines.push('open: init=' + this.fmt(snap.openToInitializedMs) +
      ' prepared=' + this.fmt(snap.openToPreparedMs) +
      ' firstFrame=' + this.fmt(snap.openToFirstFrameMs) +
      ' playing=' + this.fmt(snap.openToPlayingMs));
    lines.push('media: duration=' + snap.durationMs + 'ms video=' + snap.videoWidth + 'x' +
      snap.videoHeight + ' tracks=' + snap.trackCount);
    lines.push('seek: n=' + snap.seekRequests + ' done=' + snap.seekDone + ' fail=' +
      snap.seekFailed + ' last=' + this.fmt(snap.seekLatencyLastMs) +
      ' p50=' + this.fmt(snap.seekLatencyP50Ms) +
      ' min/max=' + this.fmt(snap.seekLatencyMinMs) + '/' + this.fmt(snap.seekLatencyMaxMs));
    lines.push('speed: n=' + snap.speedRequests + ' done=' + snap.speedDone + ' fail=' +
      snap.speedFailed + ' last=' + this.fmt(snap.speedLatencyLastMs) +
      ' p50=' + this.fmt(snap.speedLatencyP50Ms));
    lines.push('buffer: n=' + snap.bufferingCount + ' rebuffer=' + snap.rebufferCount +
      ' total=' + snap.bufferTotalMs + 'ms rebufferTotal=' + snap.rebufferTotalMs + 'ms');
    lines.push('errors: n=' + snap.errorCount + ' last=' + snap.lastErrorCode + '/' +
      snap.lastErrorStage + '/' + snap.lastErrorCategory);
    return lines.join('\n');
  }

  logSummary(reason: string): void {
    this.log('reason=' + reason + ' ' + this.formatSummaryLine());
  }

  snapshot(): PlayerMetricsSnapshot {
    const snap: PlayerMetricsSnapshot = new PlayerMetricsSnapshot();
    snap.engine = this.engineValue;
    snap.generation = this.generationValue;
    snap.sourceType = this.sourceTypeValue;
    snap.state = this.stateValue;
    snap.openedAtMs = this.sourceOpenedAtMs;
    snap.initializedAtMs = this.initializedAtMs;
    snap.preparedAtMs = this.preparedAtMs;
    snap.firstFrameAtMs = this.firstFrameAtMs;
    snap.playingAtMs = this.playingAtMs;
    snap.openToSourceMs = this.delta(this.openRequestedAtMs, this.sourceOpenedAtMs);
    snap.openToInitializedMs = this.delta(this.openRequestedAtMs, this.initializedAtMs);
    snap.openToPreparedMs = this.delta(this.openRequestedAtMs, this.preparedAtMs);
    snap.openToFirstFrameMs = this.delta(this.openRequestedAtMs, this.firstFrameAtMs);
    snap.openToPlayingMs = this.delta(this.openRequestedAtMs, this.playingAtMs);
    snap.durationMs = this.durationMs;
    snap.videoWidth = this.videoWidth;
    snap.videoHeight = this.videoHeight;
    snap.trackCount = this.trackCount;
    snap.stateChanges = this.stateChanges;
    snap.seekRequests = this.seekRequests;
    snap.seekDone = this.seekDone;
    snap.seekFailed = this.seekFailed;
    snap.seekLatencyLastMs = this.seekLatencyLastMs;
    snap.seekLatencyMinMs = this.seekLatencyMinMs;
    snap.seekLatencyMaxMs = this.seekLatencyMaxMs;
    snap.seekLatencyAvgMs = this.seekDone > 0 ?
      Math.round(this.seekLatencySumMs / this.seekDone) : -1;
    snap.seekLatencyP50Ms = this.p50(this.seekLatencyRing, this.seekDone);
    snap.speedRequests = this.speedRequests;
    snap.speedDone = this.speedDone;
    snap.speedFailed = this.speedFailed;
    snap.speedLatencyLastMs = this.speedLatencyLastMs;
    snap.speedLatencyP50Ms = this.p50(this.speedLatencyRing, this.speedDone);
    snap.bufferingCount = this.bufferingCount;
    snap.rebufferCount = this.rebufferCount;
    snap.bufferTotalMs = this.bufferTotalMs;
    snap.rebufferTotalMs = this.rebufferTotalMs;
    snap.buffering = this.bufferingValue;
    snap.errorCount = this.errorCount;
    snap.lastErrorCode = this.lastErrorCode;
    snap.lastErrorStage = this.lastErrorStage;
    snap.lastErrorCategory = this.lastErrorCategory;
    snap.lastErrorMessage = this.lastErrorMessage;
    snap.commandOpen = this.commandOpen;
    snap.commandPlay = this.commandPlay;
    snap.commandPause = this.commandPause;
    snap.commandSeek = this.commandSeek;
    snap.commandSpeed = this.commandSpeed;
    return snap;
  }

  private closeBuffer(now: number, reason: string): void {
    if (!this.bufferingValue) {
      return;
    }
    const duration: number = this.elapsed(this.bufferStartAtMs, now);
    this.bufferTotalMs += duration;
    if (this.bufferIsRebuffer) {
      this.rebufferTotalMs += duration;
    }
    this.log('event=buffer_end reason=' + reason + ' duration_ms=' + duration +
      ' total_buffer_ms=' + this.bufferTotalMs + ' total_rebuffer_ms=' + this.rebufferTotalMs);
    this.bufferingValue = false;
    this.bufferIsRebuffer = false;
  }

  private recordSeekLatency(latency: number): void {
    this.seekLatencyLastMs = latency;
    this.seekLatencySumMs += latency;
    if (this.seekLatencyMinMs < 0 || latency < this.seekLatencyMinMs) {
      this.seekLatencyMinMs = latency;
    }
    if (latency > this.seekLatencyMaxMs) {
      this.seekLatencyMaxMs = latency;
    }
    this.pushRing(this.seekLatencyRing, latency, this.seekDone);
  }

  private pushRing(ring: number[], value: number, count: number): void {
    ring[count % RING_CAPACITY] = value;
  }

  private p50(ring: number[], count: number): number {
    const size: number = Math.min(count, RING_CAPACITY);
    if (size <= 0) {
      return -1;
    }
    const values: number[] = [];
    for (let i = 0; i < size; i++) {
      values.push(ring[i]);
    }
    values.sort((a: number, b: number): number => a - b);
    return values[Math.floor((size - 1) * 0.5)];
  }

  private delta(startMs: number, endMs: number): number {
    if (startMs <= 0 || endMs <= 0) {
      return -1;
    }
    return Math.max(0, endMs - startMs);
  }

  private elapsed(startMs: number, endMs: number): number {
    if (startMs <= 0) {
      return -1;
    }
    return Math.max(0, endMs - startMs);
  }

  private fmt(value: number): string {
    return value >= 0 ? value + 'ms' : 'n/a';
  }

  private log(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'HYMETRIC ' + line);
  }
}
