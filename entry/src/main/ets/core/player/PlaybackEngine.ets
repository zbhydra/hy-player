import {
  MediaSpec,
  OpenOptions,
  PlaybackSnapshot,
  PlayerEventListener,
  PlayerState,
  SubtitleSpec
} from './PlayerTypes';

/**
 * Playback engine contract frozen by W2-F1 for F2-F5.
 *
 * Engine A (AvPlayerEngine) is the only M1 implementation. Commands are
 * serialized by the caller (PlayerController) and the engine; state is
 * reported from AVPlayer events, never from command return values.
 *
 * Surface contract: attachSurface only accepts the current lease token/epoch.
 * A loss must be reported before rebinding; stale (leaseId, epoch) pairs are
 * rejected and never written back to AVPlayer.surfaceId.
 */
export interface PlaybackEngine {
  readonly state: PlayerState;
  readonly avState: string;

  open(spec: MediaSpec, options?: OpenOptions): Promise<void>;
  play(): void;
  pause(): void;
  seek(targetMs: number): void;
  setSpeed(rate: number): void;
  selectTrack(trackIndex: number): Promise<void>;
  addSubtitle(spec: SubtitleSpec): Promise<void>;
  reset(): Promise<void>;
  release(): Promise<void>;

  snapshot(): PlaybackSnapshot;
  setEventListener(listener: PlayerEventListener | undefined): void;

  attachSurface(surfaceId: string, epoch: number, leaseId?: string): boolean;
  detachSurface(surfaceId: string, epoch: number, leaseId?: string, reason?: string): void;
}
