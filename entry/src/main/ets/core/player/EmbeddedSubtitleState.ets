export class EmbeddedSubtitleCue {
  readonly text: string;
  readonly startMs: number;
  readonly endMs: number;

  constructor(text: string, startMs: number, endMs: number) {
    this.text = text;
    this.startMs = startMs;
    this.endMs = endMs;
  }

  contains(positionMs: number): boolean {
    return this.startMs <= positionMs && positionMs < this.endMs;
  }
}

export class EmbeddedSubtitleSnapshot {
  trackIndex: number = -1;
  selecting: boolean = false;
  waitingForText: boolean = false;
  hasTimedText: boolean = false;
  blocksExternal: boolean = false;
  cue: EmbeddedSubtitleCue | undefined = undefined;
}

const MAX_CUE_CHARS: number = 2000;
const CUE_LOOKAHEAD_MS: number = 2000;
const NO_TEXT_PROGRESS_MS: number = 2000;

export class EmbeddedSubtitleState {
  epoch: number = 0;
  trackIndex: number = -1;
  pendingTrack: number = -1;
  selecting: boolean = false;
  private pendingConfirmed: boolean = false;
  private cue: EmbeddedSubtitleCue | undefined = undefined;
  private upcomingCue: EmbeddedSubtitleCue | undefined = undefined;
  private seekTarget: number = -1;
  private seekRequestId: number = -1;
  private startPosition: number = 0;
  private hasDisplayableCue: boolean = false;

  private clearCues(): void {
    this.cue = undefined;
    this.upcomingCue = undefined;
    this.hasDisplayableCue = false;
  }

  reset(): void {
    this.epoch++;
    this.trackIndex = -1;
    this.pendingTrack = -1;
    this.selecting = false;
    this.pendingConfirmed = false;
    this.seekTarget = -1;
    this.seekRequestId = -1;
    this.clearCues();
  }

  beginSelection(index: number): void {
    this.epoch++;
    this.trackIndex = -1;
    this.selecting = true;
    this.pendingTrack = index;
    this.pendingConfirmed = false;
    this.clearCues();
  }

  confirmPending(index: number): boolean {
    if (!this.selecting || index !== this.pendingTrack || index < 0 || this.pendingConfirmed) {
      return false;
    }
    this.pendingConfirmed = true;
    return true;
  }

  invalidatePendingCue(): void {
    this.epoch++;
    this.pendingConfirmed = false;
    this.clearCues();
  }

  finishSelection(index: number, positionMs: number): void {
    if (!this.pendingConfirmed || this.pendingTrack !== index) {
      this.clearCues();
    }
    this.epoch++;
    this.trackIndex = index;
    this.pendingTrack = -1;
    this.pendingConfirmed = false;
    this.selecting = false;
    this.startPosition = positionMs;
  }

  beginSeek(requestId: number, targetMs: number): void {
    this.epoch++;
    this.seekRequestId = requestId;
    this.seekTarget = targetMs;
    this.clearCues();
  }

  finishSeek(requestId: number, positionMs: number): void {
    if (requestId < 0 || requestId !== this.seekRequestId) {
      return;
    }
    if (!this.cue?.contains(positionMs)) {
      this.clearCues();
    }
    this.seekTarget = -1;
    this.seekRequestId = -1;
    this.startPosition = positionMs;
  }

  cancelSeek(requestId: number, positionMs: number): void {
    if (requestId >= 0 && requestId === this.seekRequestId) {
      this.epoch++;
      this.clearCues();
      this.finishSeek(requestId, positionMs);
    }
  }

  acceptsEvents(): boolean {
    return this.selecting ? this.pendingConfirmed : this.trackIndex >= 0;
  }

  accept(epoch: number, text: string | undefined, startMs: number | undefined,
    durationMs: number | undefined, positionMs: number): boolean {
    if (epoch !== this.epoch || !this.acceptsEvents()) {
      return false;
    }
    const boundedText: string | undefined = text?.slice(0, MAX_CUE_CHARS);
    const expectedPosition: number = this.seekTarget >= 0 ? this.seekTarget : positionMs;
    if (boundedText !== undefined && boundedText.trim().length === 0) {
      if (this.cue === undefined || expectedPosition < this.cue.endMs) {
        return false;
      }
      this.cue = undefined;
      return true;
    }
    if (boundedText === undefined || startMs === undefined || durationMs === undefined ||
      !Number.isFinite(startMs) || startMs < 0 || !Number.isFinite(durationMs) ||
      durationMs <= 0) {
      return false;
    }
    const endMs: number = startMs + durationMs;
    if (!Number.isFinite(endMs) || expectedPosition >= endMs ||
      startMs > expectedPosition + (this.seekTarget >= 0 ? 0 : CUE_LOOKAHEAD_MS)) {
      return false;
    }
    this.advanceCues(expectedPosition);
    if (startMs > expectedPosition) {
      if (this.upcomingCue !== undefined && this.upcomingCue.startMs < startMs) {
        return false;
      }
      this.upcomingCue = new EmbeddedSubtitleCue(boundedText, startMs, endMs);
      return true;
    }
    if (this.cue !== undefined && startMs < this.cue.startMs) {
      return false;
    }
    this.cue = new EmbeddedSubtitleCue(boundedText, startMs, endMs);
    return true;
  }

  private advanceCues(positionMs: number): void {
    const upcoming: EmbeddedSubtitleCue | undefined = this.upcomingCue;
    if (upcoming !== undefined && positionMs >= upcoming.startMs) {
      this.upcomingCue = undefined;
      if (upcoming.contains(positionMs)) {
        this.cue = upcoming;
      }
    }
    if (this.cue !== undefined && positionMs >= this.cue.endMs) {
      this.cue = undefined;
    }
  }

  snapshot(positionMs: number, isDash: boolean): EmbeddedSubtitleSnapshot {
    const result: EmbeddedSubtitleSnapshot = new EmbeddedSubtitleSnapshot();
    result.trackIndex = this.trackIndex;
    result.selecting = this.selecting;
    if (!this.selecting && this.trackIndex >= 0 && this.seekTarget < 0) {
      this.advanceCues(positionMs);
      if (this.cue?.contains(positionMs)) {
        result.cue = this.cue;
        // Keep the selected source through gaps once a cue has reached its display window.
        this.hasDisplayableCue = true;
      }
      result.hasTimedText = this.hasDisplayableCue;
      result.blocksExternal = isDash && result.hasTimedText;
      result.waitingForText = !this.hasDisplayableCue && this.cue === undefined && this.upcomingCue === undefined &&
        positionMs >= this.startPosition + NO_TEXT_PROGRESS_MS;
    }
    return result;
  }
}
