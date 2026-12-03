import { avSession } from '@kit.AVSessionKit';
import { PlaybackSnapshot, PlayerState, TrackKind } from '../player/PlayerTypes';

/**
 * Shared AVSession constants and pure mapping helpers (W2-F6).
 *
 * The session is deliberately owned outside the player page: one UIAbility can
 * create only one AVSession, so PlaybackSessionService is the single owner and
 * PlayerPage only binds/unbinds its controller (see F6 handoff).
 */

/** Stable tag used by system diagnostics; never contains paths or user data. */
export const SESSION_TAG: string = 'hyplayer.video';

/** AVSession media type for the video player. */
export const SESSION_TYPE: string = 'video';

/** Duck gain applied on INTERRUPT_HINT_DUCK when the app owns the decision. */
export const DUCK_GAIN: number = 0.2;

/** Default skip interval for session fastForward/rewind and media keys. */
export const SKIP_INTERVAL_MS: number = 15000;

/** Position push interval to the system (<=1 Hz, research 09 C-01). */
export const STATE_PUSH_INTERVAL_MS: number = 1000;

/**
 * Non-reversible short asset id. AVSession metadata must not expose raw paths,
 * URLs, tokens or file descriptors.
 */
export function stableAssetId(key: string): string {
  let hash: number = 5381;
  for (let i = 0; i < key.length; i++) {
    hash = (((hash << 5) + hash) ^ key.charCodeAt(i)) | 0;
  }
  const unsigned: number = hash >>> 0;
  return 'hy-' + unsigned.toString(16);
}

export function clampSpeed(rate: number): number {
  if (!Number.isFinite(rate) || rate <= 0) {
    return 1;
  }
  return Math.max(0.125, Math.min(4, rate));
}

/**
 * Engine A reports tracks in prepared/playing. An empty list means "not known
 * yet" and must not be treated as audio: the background task only starts after
 * a real audio track is observed.
 */
export function hasAudioTrack(snapshot: PlaybackSnapshot): boolean {
  for (let i = 0; i < snapshot.tracks.length; i++) {
    if (snapshot.tracks[i].kind === TrackKind.AUDIO) {
      return true;
    }
  }
  return false;
}

/**
 * Playback intent for the continuous task: buffering and seeking are
 * transitional states of an active playback, so the task must stay alive
 * across them instead of being suspended and re-requested. A user pause
 * (userPaused=true) wins over the state and stops the task.
 */
export function hasPlaybackIntent(snapshot: PlaybackSnapshot): boolean {
  if (snapshot.userPaused) {
    return false;
  }
  return snapshot.state === PlayerState.PLAYING ||
    snapshot.state === PlayerState.SEEKING ||
    snapshot.state === PlayerState.BUFFERING;
}

export function mapPlaybackState(snapshot: PlaybackSnapshot): avSession.PlaybackState {
  if (snapshot.state === PlayerState.PREPARING || snapshot.state === PlayerState.READY) {
    return avSession.PlaybackState.PLAYBACK_STATE_PREPARE;
  }
  if (snapshot.state === PlayerState.PLAYING) {
    return avSession.PlaybackState.PLAYBACK_STATE_PLAY;
  }
  if (snapshot.state === PlayerState.PAUSED) {
    return avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
  }
  if (snapshot.state === PlayerState.BUFFERING) {
    return avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
  }
  if (snapshot.state === PlayerState.SEEKING) {
    return snapshot.userPaused
      ? avSession.PlaybackState.PLAYBACK_STATE_PAUSE
      : avSession.PlaybackState.PLAYBACK_STATE_PLAY;
  }
  if (snapshot.state === PlayerState.ENDED) {
    return avSession.PlaybackState.PLAYBACK_STATE_COMPLETED;
  }
  if (snapshot.state === PlayerState.ERROR) {
    return avSession.PlaybackState.PLAYBACK_STATE_ERROR;
  }
  if (snapshot.state === PlayerState.RELEASING || snapshot.state === PlayerState.RELEASED) {
    return avSession.PlaybackState.PLAYBACK_STATE_STOP;
  }
  if (snapshot.state === PlayerState.IDLE) {
    return snapshot.itemId.length > 0
      ? avSession.PlaybackState.PLAYBACK_STATE_STOP
      : avSession.PlaybackState.PLAYBACK_STATE_IDLE;
  }
  return avSession.PlaybackState.PLAYBACK_STATE_IDLE;
}

export function snapshotSummary(snapshot: PlaybackSnapshot): string {
  return 'state=' + snapshot.state +
    ' pos=' + Math.round(snapshot.positionMs) + 'ms' +
    ' dur=' + snapshot.durationMs + 'ms' +
    ' speed=' + snapshot.speed +
    ' tracks=' + snapshot.tracks.length +
    ' audio=' + (hasAudioTrack(snapshot) ? 'true' : 'false') +
    ' userPaused=' + (snapshot.userPaused ? 'true' : 'false') +
    ' focus=' + snapshot.audioInterrupt;
}
