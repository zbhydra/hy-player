import { ErrorCategory, PlayerErrorStage, PlayerState } from '../player/PlayerTypes';

const MAX_EVENTS: number = 256;
const MAX_LATENCY_MS: number = 120000;

export enum PlaybackDiagnosticScope {
  BASIC = 'basic',
  DETAILED = 'detailed'
}

enum DiagnosticEngine {
  A = 'A',
  B = 'B',
  C = 'C',
  UNKNOWN = 'unknown'
}

enum DiagnosticKind {
  STATE = 'state',
  ERROR = 'error',
  SEEK_REQUEST = 'seek_request',
  SEEK_DONE = 'seek_done',
  SEEK_FAILED = 'seek_failed'
}

const STATES: string[] = [
  PlayerState.IDLE, PlayerState.PREPARING, PlayerState.READY, PlayerState.PLAYING,
  PlayerState.PAUSED, PlayerState.BUFFERING, PlayerState.SEEKING, PlayerState.ENDED,
  PlayerState.ERROR, PlayerState.RELEASING, PlayerState.RELEASED
];
const CATEGORIES: string[] = [
  ErrorCategory.RETRY, ErrorCategory.FALLBACK, ErrorCategory.USER_ACTION, ErrorCategory.FATAL
];
const STAGES: string[] = [
  PlayerErrorStage.OPEN, PlayerErrorStage.PREPARE, PlayerErrorStage.PLAY, PlayerErrorStage.PAUSE,
  PlayerErrorStage.SEEK, PlayerErrorStage.TRACK, PlayerErrorStage.SUBTITLE, PlayerErrorStage.SURFACE,
  PlayerErrorStage.RELEASE, PlayerErrorStage.UNKNOWN
];

class DiagnosticEvent {
  readonly kind: DiagnosticKind;
  readonly engine: DiagnosticEngine;
  from?: PlayerState;
  state?: PlayerState;
  category?: ErrorCategory;
  stage?: PlayerErrorStage;
  code?: number;
  latencyMs?: number;

  constructor(kind: DiagnosticKind, engine: DiagnosticEngine) {
    this.kind = kind;
    this.engine = engine;
  }
}

class DiagnosticSummary {
  readonly kind: string = 'summary';
  engine: DiagnosticEngine = DiagnosticEngine.UNKNOWN;
  state: PlayerState = PlayerState.IDLE;
  stateChanges: number = 0;
  errors: number = 0;
  seekRequests: number = 0;
  seekCompleted: number = 0;
  seekFailed: number = 0;
  lastSeekLatencyMs?: number;
  lastError?: DiagnosticEvent;
}

class CapturedPlaybackDiagnostics {
  readonly eventCount: number;
  readonly droppedEvents: number;
  private readonly summary: string;
  private readonly events: string[];

  constructor(summary: string, events: string[], droppedEvents: number) {
    this.summary = summary;
    this.events = events;
    this.eventCount = events.length;
    this.droppedEvents = droppedEvents;
  }

  playback(scope: PlaybackDiagnosticScope): string {
    if (scope !== PlaybackDiagnosticScope.DETAILED || this.eventCount === 0) {
      return this.summary + '\n';
    }
    return this.summary + '\n' + this.events.join('\n') + '\n';
  }
}

export type PlaybackDiagnosticCapture = CapturedPlaybackDiagnostics;

// Keep only typed playback metadata in memory. The export page takes a detached snapshot.
export class PlaybackDiagnostics {
  private static readonly shared: PlaybackDiagnostics = new PlaybackDiagnostics();
  private readonly summary: DiagnosticSummary = new DiagnosticSummary();
  private readonly events: DiagnosticEvent[] = [];
  private next: number = 0;
  private dropped: number = 0;

  static instance(): PlaybackDiagnostics {
    return PlaybackDiagnostics.shared;
  }

  recordState(engine: string, previous: string, next: string): void {
    if (!STATES.includes(next)) {
      return;
    }
    const event: DiagnosticEvent = new DiagnosticEvent(DiagnosticKind.STATE, this.engine(engine));
    if (STATES.includes(previous)) {
      event.from = previous as PlayerState;
    }
    event.state = next as PlayerState;
    this.summary.state = event.state;
    this.summary.stateChanges++;
    this.append(event);
  }

  recordError(engine: string, code: number, stage: string, category: string): void {
    if (!CATEGORIES.includes(category)) {
      return;
    }
    const event: DiagnosticEvent = new DiagnosticEvent(DiagnosticKind.ERROR, this.engine(engine));
    event.category = category as ErrorCategory;
    event.stage = STAGES.includes(stage) ? stage as PlayerErrorStage : PlayerErrorStage.UNKNOWN;
    event.code = this.errorCode(code);
    this.summary.errors++;
    this.summary.lastError = event;
    this.append(event);
  }

  recordSeekRequest(engine: string): void {
    this.summary.seekRequests++;
    this.append(new DiagnosticEvent(DiagnosticKind.SEEK_REQUEST, this.engine(engine)));
  }

  recordSeekDone(engine: string, latencyMs: number): void {
    const event: DiagnosticEvent = new DiagnosticEvent(DiagnosticKind.SEEK_DONE, this.engine(engine));
    if (Number.isFinite(latencyMs) && latencyMs >= 0) {
      event.latencyMs = Math.min(MAX_LATENCY_MS, Math.round(latencyMs));
      this.summary.lastSeekLatencyMs = event.latencyMs;
    }
    this.summary.seekCompleted++;
    this.append(event);
  }

  recordSeekFailed(engine: string, code: number): void {
    const event: DiagnosticEvent = new DiagnosticEvent(DiagnosticKind.SEEK_FAILED, this.engine(engine));
    event.code = this.errorCode(code);
    this.summary.seekFailed++;
    this.append(event);
  }

  capture(): PlaybackDiagnosticCapture {
    const lines: string[] = [];
    const start: number = this.events.length === MAX_EVENTS ? this.next : 0;
    for (let i = 0; i < this.events.length; i++) {
      lines.push(JSON.stringify(this.events[(start + i) % MAX_EVENTS]));
    }
    return new CapturedPlaybackDiagnostics(JSON.stringify(this.summary), lines, this.dropped);
  }

  private append(event: DiagnosticEvent): void {
    this.summary.engine = event.engine;
    if (this.events.length < MAX_EVENTS) {
      this.events.push(event);
    } else {
      this.events[this.next] = event;
      this.dropped++;
    }
    this.next = (this.next + 1) % MAX_EVENTS;
  }

  private engine(value: string): DiagnosticEngine {
    switch (value) {
      case DiagnosticEngine.A:
        return DiagnosticEngine.A;
      case DiagnosticEngine.B:
        return DiagnosticEngine.B;
      case DiagnosticEngine.C:
        return DiagnosticEngine.C;
      default:
        return DiagnosticEngine.UNKNOWN;
    }
  }

  private errorCode(code: number): number {
    return Number.isInteger(code) && code >= -2147483648 && code <= 2147483647 ? code : -1;
  }
}
