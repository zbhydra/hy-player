import { hilog } from '@kit.PerformanceAnalysisKit';
import { PlaybackDiagnostics } from './PlaybackDiagnostics';

const DOMAIN: number = 0x0000;
const TAG: string = 'HYMETRIC';
const RING_CAPACITY: number = 64;
const MAX_ERROR_TEXT: number = 160;

export function sanitizeMetricsText(text: string): string {
  if (text.length === 0) { return ''; }
  const clean: string = text.replace(/https?:\/\/[^\s]+/g, '<url>').replace(/file:\/\/[^\s]+/g, '<path>')
    .replace(/rawfile:[^\s]+/g, 'rawfile:<redacted>').replace(/[A-Za-z]:\\[^\s]+/g, '<path>');
  return clean.length > MAX_ERROR_TEXT ? clean.substring(0, MAX_ERROR_TEXT) + '...' : clean;
}

export class PlayerMetricsSnapshot {
  engine: string = 'A'; generation: number = 0; sourceType: string = 'none'; state: string = 'idle';
  openedAtMs: number = 0; initializedAtMs: number = 0; preparedAtMs: number = 0; firstFrameAtMs: number = 0; playingAtMs: number = 0;
  openToSourceMs: number = -1; openToInitializedMs: number = -1; openToPreparedMs: number = -1; openToFirstFrameMs: number = -1; openToPlayingMs: number = -1;
  durationMs: number = -1; videoWidth: number = 0; videoHeight: number = 0; trackCount: number = 0; stateChanges: number = 0;
  seekRequests: number = 0; seekDone: number = 0; seekFailed: number = 0;
  seekLatencyLastMs: number = -1; seekLatencyMinMs: number = -1; seekLatencyMaxMs: number = -1; seekLatencyAvgMs: number = -1; seekLatencyP50Ms: number = -1;
  speedRequests: number = 0; speedDone: number = 0; speedFailed: number = 0; speedLatencyLastMs: number = -1; speedLatencyP50Ms: number = -1;
  bufferingCount: number = 0; rebufferCount: number = 0; bufferTotalMs: number = 0; rebufferTotalMs: number = 0; buffering: boolean = false;
  errorCount: number = 0; lastErrorCode: number = 0; lastErrorStage: string = 'none'; lastErrorCategory: string = 'none'; lastErrorMessage: string = '';
  commandOpen: number = 0; commandPlay: number = 0; commandPause: number = 0; commandSeek: number = 0; commandSpeed: number = 0;
}

export class PlayerMetrics {
  private s: PlayerMetricsSnapshot = new PlayerMetricsSnapshot();
  private openRequestedAtMs: number = 0;
  private seekPendingAtMs: number = -1;
  private seekLatencySumMs: number = 0;
  private seekLatencyRing: number[] = new Array<number>(RING_CAPACITY).fill(-1);
  private speedPendingAtMs: number = -1;
  private speedLatencyRing: number[] = new Array<number>(RING_CAPACITY).fill(-1);
  private bufferStartAtMs: number = 0;
  private bufferIsRebuffer: boolean = false;

  beginOpen(sourceType: string, engine: string): number {
    const now: number = Date.now();
    if (this.s.buffering) { this.closeBuffer(now); }
    this.s.generation++; this.s.engine = engine; this.s.sourceType = sourceType; this.s.state = 'opening';
    this.openRequestedAtMs = now;
    this.s.openedAtMs = 0; this.s.initializedAtMs = 0; this.s.preparedAtMs = 0; this.s.firstFrameAtMs = 0; this.s.playingAtMs = 0;
    this.s.durationMs = -1; this.s.videoWidth = 0; this.s.videoHeight = 0; this.s.trackCount = 0; this.s.stateChanges = 0;
    this.seekPendingAtMs = -1; this.speedPendingAtMs = -1;
    return this.s.generation;
  }

  sourceOpened(gen: number): void { if (gen === this.s.generation) { this.s.openedAtMs = Date.now(); } }
  onInitialized(gen: number): void { if (gen === this.s.generation && this.s.initializedAtMs === 0) { this.s.initializedAtMs = Date.now(); } }
  onPrepared(gen: number, durationMs: number, width: number, height: number): void {
    if (gen !== this.s.generation || this.s.preparedAtMs > 0) { return; }
    this.s.preparedAtMs = Date.now(); this.s.durationMs = durationMs; this.s.videoWidth = width; this.s.videoHeight = height;
  }
  onFirstFrame(gen: number): void { if (gen === this.s.generation && this.s.firstFrameAtMs === 0) { this.s.firstFrameAtMs = Date.now(); } }
  onPlaying(gen: number): void { if (gen === this.s.generation && this.s.playingAtMs === 0) { this.s.playingAtMs = Date.now(); } }
  onTracks(count: number, gen: number): void { if (gen === this.s.generation) { this.s.trackCount = count; } }
  onEnded(gen: number): void { if (gen === this.s.generation) { this.logSummary('ended'); } }

  onStateChange(previous: string, next: string, gen: number): void {
    if (gen !== this.s.generation) { return; }
    this.s.state = next; this.s.stateChanges++;
    PlaybackDiagnostics.instance().recordState(this.s.engine, previous, next);
  }

  onSeekRequest(_targetMs: number, _reason: string, gen: number): void {
    if (gen !== this.s.generation) { return; }
    this.s.seekRequests++; this.seekPendingAtMs = Date.now();
    PlaybackDiagnostics.instance().recordSeekRequest(this.s.engine);
  }

  onSeekDone(_actualMs: number, gen: number): void {
    if (gen !== this.s.generation) { return; }
    let latency: number = -1;
    if (this.seekPendingAtMs >= 0) {
      latency = Math.max(0, Date.now() - this.seekPendingAtMs);
      this.s.seekLatencyLastMs = latency; this.seekLatencySumMs += latency;
      if (this.s.seekLatencyMinMs < 0 || latency < this.s.seekLatencyMinMs) { this.s.seekLatencyMinMs = latency; }
      if (latency > this.s.seekLatencyMaxMs) { this.s.seekLatencyMaxMs = latency; }
      this.seekLatencyRing[this.s.seekDone % RING_CAPACITY] = latency;
    }
    this.seekPendingAtMs = -1; this.s.seekDone++;
    PlaybackDiagnostics.instance().recordSeekDone(this.s.engine, latency);
  }

  onSeekFailed(code: number, gen: number): void {
    if (gen !== this.s.generation) { return; }
    this.seekPendingAtMs = -1; this.s.seekFailed++;
    PlaybackDiagnostics.instance().recordSeekFailed(this.s.engine, code);
  }

  onSpeedRequest(_rate: number, gen: number): void { if (gen === this.s.generation) { this.s.speedRequests++; this.speedPendingAtMs = Date.now(); } }
  onSpeedDone(_rate: number, gen: number): void {
    if (gen !== this.s.generation || this.speedPendingAtMs < 0) { return; }
    const latency: number = Math.max(0, Date.now() - this.speedPendingAtMs);
    this.s.speedLatencyLastMs = latency; this.speedLatencyRing[this.s.speedDone % RING_CAPACITY] = latency;
    this.speedPendingAtMs = -1; this.s.speedDone++;
  }
  onSpeedFailed(_code: number, gen: number): void { if (gen === this.s.generation) { this.speedPendingAtMs = -1; this.s.speedFailed++; } }

  onBufferingStart(gen: number): void {
    if (gen !== this.s.generation || this.s.buffering) { return; }
    this.s.buffering = true; this.bufferStartAtMs = Date.now();
    this.bufferIsRebuffer = this.s.firstFrameAtMs > 0 || this.s.playingAtMs > 0;
    this.s.bufferingCount++;
    if (this.bufferIsRebuffer) { this.s.rebufferCount++; }
  }
  onBufferingEnd(gen: number): void { if (gen === this.s.generation && this.s.buffering) { this.closeBuffer(Date.now()); } }

  onError(code: number, stage: string, category: string, message: string, gen: number): void {
    if (gen !== this.s.generation) { return; }
    this.s.errorCount++; this.s.lastErrorCode = code; this.s.lastErrorStage = stage;
    this.s.lastErrorCategory = category; this.s.lastErrorMessage = sanitizeMetricsText(message);
    PlaybackDiagnostics.instance().recordError(this.s.engine, code, stage, category);
  }

  onCommand(kind: string, _detail: string, _gen: number): void {
    if (kind === 'open') { this.s.commandOpen++; } else if (kind === 'play') { this.s.commandPlay++; }
    else if (kind === 'pause') { this.s.commandPause++; } else if (kind === 'seek') { this.s.commandSeek++; }
    else if (kind === 'speed') { this.s.commandSpeed++; }
  }

  formatSummaryLine(): string {
    const s: PlayerMetricsSnapshot = this.snapshot();
    return 'event=summary engine=' + s.engine + ' gen=' + s.generation + ' src=' + s.sourceType + ' state=' + s.state +
      ' open_init=' + this.fmt(s.openToInitializedMs) + ' open_prepared=' + this.fmt(s.openToPreparedMs) +
      ' open_first_frame=' + this.fmt(s.openToFirstFrameMs) + ' open_playing=' + this.fmt(s.openToPlayingMs) +
      ' duration_ms=' + s.durationMs + ' video=' + s.videoWidth + 'x' + s.videoHeight + ' tracks=' + s.trackCount +
      ' seek=' + s.seekRequests + '/' + s.seekDone + '/' + s.seekFailed + ' seek_p50=' + this.fmt(s.seekLatencyP50Ms) +
      ' buffer=' + s.bufferingCount + ' rebuffer=' + s.rebufferCount + ' errors=' + s.errorCount;
  }

  formatSummary(): string {
    const s: PlayerMetricsSnapshot = this.snapshot();
    return [
      'engine=' + s.engine + ' gen=' + s.generation + ' src=' + s.sourceType + ' state=' + s.state,
      'open: init=' + this.fmt(s.openToInitializedMs) + ' prepared=' + this.fmt(s.openToPreparedMs) +
        ' firstFrame=' + this.fmt(s.openToFirstFrameMs) + ' playing=' + this.fmt(s.openToPlayingMs),
      'media: duration=' + s.durationMs + 'ms video=' + s.videoWidth + 'x' + s.videoHeight + ' tracks=' + s.trackCount,
      'seek: n=' + s.seekRequests + ' done=' + s.seekDone + ' fail=' + s.seekFailed + ' p50=' + this.fmt(s.seekLatencyP50Ms),
      'speed: n=' + s.speedRequests + ' done=' + s.speedDone + ' fail=' + s.speedFailed + ' p50=' + this.fmt(s.speedLatencyP50Ms),
      'buffer: n=' + s.bufferingCount + ' rebuffer=' + s.rebufferCount + ' total=' + s.bufferTotalMs + 'ms',
      'errors: n=' + s.errorCount + ' last=' + s.lastErrorCode + '/' + s.lastErrorStage + '/' + s.lastErrorCategory
    ].join('\n');
  }

  logSummary(reason: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'HYMETRIC reason=' + reason + ' ' + this.formatSummaryLine());
  }

  snapshot(): PlayerMetricsSnapshot {
    const a: PlayerMetricsSnapshot = this.s;
    const c: PlayerMetricsSnapshot = new PlayerMetricsSnapshot();
    c.engine = a.engine; c.generation = a.generation; c.sourceType = a.sourceType; c.state = a.state;
    c.openedAtMs = a.openedAtMs; c.initializedAtMs = a.initializedAtMs; c.preparedAtMs = a.preparedAtMs;
    c.firstFrameAtMs = a.firstFrameAtMs; c.playingAtMs = a.playingAtMs;
    c.openToSourceMs = this.delta(this.openRequestedAtMs, a.openedAtMs);
    c.openToInitializedMs = this.delta(this.openRequestedAtMs, a.initializedAtMs);
    c.openToPreparedMs = this.delta(this.openRequestedAtMs, a.preparedAtMs);
    c.openToFirstFrameMs = this.delta(this.openRequestedAtMs, a.firstFrameAtMs);
    c.openToPlayingMs = this.delta(this.openRequestedAtMs, a.playingAtMs);
    c.durationMs = a.durationMs; c.videoWidth = a.videoWidth; c.videoHeight = a.videoHeight;
    c.trackCount = a.trackCount; c.stateChanges = a.stateChanges;
    c.seekRequests = a.seekRequests; c.seekDone = a.seekDone; c.seekFailed = a.seekFailed;
    c.seekLatencyLastMs = a.seekLatencyLastMs; c.seekLatencyMinMs = a.seekLatencyMinMs; c.seekLatencyMaxMs = a.seekLatencyMaxMs;
    c.seekLatencyAvgMs = a.seekDone > 0 ? Math.round(this.seekLatencySumMs / a.seekDone) : -1;
    c.seekLatencyP50Ms = this.p50(this.seekLatencyRing, a.seekDone);
    c.speedRequests = a.speedRequests; c.speedDone = a.speedDone; c.speedFailed = a.speedFailed;
    c.speedLatencyLastMs = a.speedLatencyLastMs; c.speedLatencyP50Ms = this.p50(this.speedLatencyRing, a.speedDone);
    c.bufferingCount = a.bufferingCount; c.rebufferCount = a.rebufferCount;
    c.bufferTotalMs = a.bufferTotalMs; c.rebufferTotalMs = a.rebufferTotalMs; c.buffering = a.buffering;
    c.errorCount = a.errorCount; c.lastErrorCode = a.lastErrorCode; c.lastErrorStage = a.lastErrorStage;
    c.lastErrorCategory = a.lastErrorCategory; c.lastErrorMessage = a.lastErrorMessage;
    c.commandOpen = a.commandOpen; c.commandPlay = a.commandPlay; c.commandPause = a.commandPause;
    c.commandSeek = a.commandSeek; c.commandSpeed = a.commandSpeed;
    return c;
  }

  private closeBuffer(now: number): void {
    const dur: number = this.bufferStartAtMs > 0 ? Math.max(0, now - this.bufferStartAtMs) : 0;
    this.s.bufferTotalMs += dur;
    if (this.bufferIsRebuffer) { this.s.rebufferTotalMs += dur; }
    this.s.buffering = false; this.bufferIsRebuffer = false;
  }

  private p50(ring: number[], count: number): number {
    const size: number = Math.min(count, RING_CAPACITY);
    if (size <= 0) { return -1; }
    const vals: number[] = ring.slice(0, size).sort((a: number, b: number): number => a - b);
    return vals[Math.floor((size - 1) * 0.5)];
  }
  private delta(s: number, e: number): number { return s > 0 && e > 0 ? Math.max(0, e - s) : -1; }
  private fmt(v: number): string { return v >= 0 ? v + 'ms' : 'n/a'; }
}
