import { common } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Action, KeyCode, KeyEvent } from '@kit.InputKit';
import { PlayerController } from '../../engine/PlayerController';
import {
  PlaybackSnapshot,
  PlayerCommand,
  PlayerCommandKind,
  PlayerEvent,
  PlayerEventKind,
  PlayerEventListener,
  PlayerState
} from '../player/PlayerTypes';
import { AVSessionBridge, SessionCommandSink } from './AVSessionBridge';
import { BackgroundTaskController } from './BackgroundTaskController';
import {
  DUCK_GAIN,
  hasAudioTrack,
  hasPlaybackIntent,
  SKIP_INTERVAL_MS,
  snapshotSummary,
  STATE_PUSH_INTERVAL_MS
} from './SessionTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlaybackSession';
const HEARTBEAT_INTERVAL_MS: number = 5000;
const KEY_DEDUPE_MS: number = 300;

/**
 * App-wide playback session owner (W2-F6).
 *
 * Responsibilities:
 * - one AVSession (create/activate/metadata/state/commands) via AVSessionBridge
 * - one AUDIO_PLAYBACK continuous task via BackgroundTaskController
 * - bind the existing PlayerController without changing PlayerPage semantics
 * - audio-focus coordination with AvPlayerEngine: FORCE/SHARE pause is already
 *   applied by the engine, so this service never issues a duplicate pause;
 *   DUCK/MUTE are applied as application gain because the engine does not
 *   handle those hints.
 *
 * PlayerPage binds/unbinds its controller on page lifecycle (F6 handoff), so
 * normal UI playback owns the system session and background task. SessionProbe
 * is a build-time-gated evidence harness only.
 */
export class PlaybackSessionService implements SessionCommandSink {
  private static instanceValue: PlaybackSessionService | undefined = undefined;

  static getInstance(): PlaybackSessionService {
    if (PlaybackSessionService.instanceValue === undefined) {
      PlaybackSessionService.instanceValue = new PlaybackSessionService();
    }
    return PlaybackSessionService.instanceValue;
  }

  private bridge: AVSessionBridge | undefined = undefined;
  private background: BackgroundTaskController | undefined = undefined;
  private controller: PlayerController | undefined = undefined;
  private listener: PlayerEventListener | undefined = undefined;
  private initPromise: Promise<void> | undefined = undefined;
  private taskChain: Promise<void> = Promise.resolve();

  private lastSnapshot: PlaybackSnapshot = new PlaybackSnapshot();
  private userVolume: number = 1;
  private ducked: boolean = false;
  private mutedByFocus: boolean = false;
  private foreground: boolean = true;
  private lastStatePushAt: number = 0;
  private lastHeartbeatAt: number = 0;
  private lastCommandAtMs: number = 0;
  private lastKeyHandledAtMs: number = 0;
  private lastCommandName: string = 'none';
  private diagnosticsText: string = 'uninitialized';

  async init(context: common.UIAbilityContext): Promise<void> {
    const pending: Promise<void> | undefined = this.initPromise;
    if (pending !== undefined) {
      return pending;
    }
    this.initPromise = this.doInit(context);
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    const background: BackgroundTaskController = new BackgroundTaskController(context, (reason: string): void => {
      this.onContinuousTaskLost(reason);
    });
    this.background = background;
    this.bridge = new AVSessionBridge(context, this);
    await background.init();
    this.pushState(true);
    this.updateDiagnostics();
  }

  /**
   * Binds the controller created by PlayerPage. Binding is idempotent and
   * replaces a previous controller after unbinding it.
   */
  bindController(controller: PlayerController): void {
    if (this.controller === controller) {
      return;
    }
    if (this.controller !== undefined) {
      this.unbindController(this.controller);
    }
    this.controller = controller;
    this.listener = (event: PlayerEvent): void => {
      if (this.controller === controller) {
        this.onPlayerEvent(event);
      }
    };
    controller.addListener(this.listener);
    this.lastSnapshot = controller.snapshot();
    hilog.info(DOMAIN, TAG, 'controller bound %{public}s', snapshotSummary(this.lastSnapshot));
    this.pushState(true);
    this.evaluateBackgroundTask('controller-bound');
    this.updateDiagnostics();
  }

  unbindController(controller?: PlayerController): void {
    const current: PlayerController | undefined = this.controller;
    if (current === undefined || (controller !== undefined && current !== controller)) {
      return;
    }
    const listener: PlayerEventListener | undefined = this.listener;
    if (listener !== undefined) {
      current.removeListener(listener);
    }
    this.controller = undefined;
    this.listener = undefined;
    this.lastSnapshot = new PlaybackSnapshot();
    this.ducked = false;
    this.mutedByFocus = false;
    this.lastStatePushAt = 0;
    this.lastHeartbeatAt = 0;
    this.lastCommandAtMs = 0;
    this.lastKeyHandledAtMs = 0;
    this.lastCommandName = 'none';
    hilog.info(DOMAIN, TAG, '%{public}s', 'controller unbound');
    const bridge: AVSessionBridge | undefined = this.bridge;
    if (bridge !== undefined) {
      bridge.endPlayback().then((): void => {
        this.updateDiagnostics();
      });
    }
    this.evaluateBackgroundTask('controller-unbound');
    this.updateDiagnostics();
  }

  onAppForeground(): void {
    this.foreground = true;
    hilog.info(DOMAIN, TAG, '%{public}s', 'app foreground');
    this.evaluateBackgroundTask('foreground');
  }

  onAppBackground(): void {
    this.foreground = false;
    hilog.info(DOMAIN, TAG, '%{public}s', 'app background');
    const snapshot: PlaybackSnapshot = this.lastSnapshot;
    if (snapshot.state === PlayerState.PLAYING && !hasAudioTrack(snapshot)) {
      // Video-only sources are not kept alive in the background. Engine A
      // cannot pause video while keeping audio; for a source without an audio
      // track the honest policy is to pause instead of decoding video blindly.
      hilog.info(DOMAIN, TAG, '%{public}s',
        'background video without audio track -> pause (no fake background playback)');
      this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PAUSE, 'background-no-audio'));
      this.enqueueTaskOp(async (): Promise<void> => {
        const background: BackgroundTaskController | undefined = this.background;
        if (background !== undefined) {
          await background.stop('background-no-audio');
        }
      });
      return;
    }
    this.evaluateBackgroundTask('background');
  }

  async shutdown(): Promise<void> {
    hilog.info(DOMAIN, TAG, '%{public}s', 'shutdown requested');
    this.unbindController();
    const bridge: AVSessionBridge | undefined = this.bridge;
    this.bridge = undefined;
    await this.taskChain;
    const background: BackgroundTaskController | undefined = this.background;
    if (background !== undefined) {
      await background.shutdown();
    }
    if (bridge !== undefined) {
      await bridge.destroy();
    }
    this.background = undefined;
    this.initPromise = undefined;
    this.updateDiagnostics();
  }

  getSession(): avSession.AVSession | undefined {
    const bridge: AVSessionBridge | undefined = this.bridge;
    if (bridge === undefined) {
      return undefined;
    }
    return bridge.getSession();
  }

  /** UI handoff: keep the duck baseline in sync with the user's app volume. */
  notifyUserVolume(volume: number): void {
    this.userVolume = Math.max(0, Math.min(1, volume));
    if (!this.ducked && !this.mutedByFocus) {
      const controller: PlayerController | undefined = this.controller;
      if (controller !== undefined) {
        controller.setVolume(this.userVolume);
      }
    }
    hilog.info(DOMAIN, TAG, 'user volume=%{public}s ducked=%{public}s muted=%{public}s',
      this.userVolume.toFixed(2), this.ducked ? 'true' : 'false', this.mutedByFocus ? 'true' : 'false');
    this.pushState(true);
  }

  diagnostics(): string {
    return this.diagnosticsText;
  }

  // ---------------------------------------------------------------------
  // Session command sink
  // ---------------------------------------------------------------------

  onSessionPlay(): void {
    this.noteCommand('play');
    this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PLAY, 'session-play'));
  }

  onSessionPause(): void {
    this.noteCommand('pause');
    this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PAUSE, 'session-pause'));
  }

  onSessionStop(): void {
    this.noteCommand('stop');
    this.dispatchCommand(new PlayerCommand(PlayerCommandKind.STOP, 'session-stop'));
  }

  onSessionSeek(positionMs: number): void {
    this.noteCommand('seek:' + Math.round(positionMs));
    this.dispatchCommand(PlayerCommand.seek(Math.max(0, Math.round(positionMs)), 'session-seek'));
  }

  onSessionFastForward(skipMs?: number): void {
    const delta: number = this.skipInterval(skipMs);
    this.noteCommand('fastForward:' + delta);
    this.seekRelative(delta, 'session-fastForward');
  }

  onSessionRewind(skipMs?: number): void {
    const delta: number = this.skipInterval(skipMs);
    this.noteCommand('rewind:' + delta);
    this.seekRelative(-delta, 'session-rewind');
  }

  onSessionSetSpeed(rate: number): void {
    this.noteCommand('setSpeed:' + rate);
    this.dispatchCommand(PlayerCommand.setSpeed(rate, 'session-setSpeed'));
  }

  onSessionKeyEvent(event: KeyEvent): void {
    if (event.action !== Action.DOWN) {
      return;
    }
    const code: number = event.key.code;
    const now: number = Date.now();
    if (now - this.lastCommandAtMs < KEY_DEDUPE_MS) {
      hilog.info(DOMAIN, TAG, 'key code=%{public}d ignored: command callback already handled', code);
      return;
    }
    if (now - this.lastKeyHandledAtMs < KEY_DEDUPE_MS) {
      hilog.info(DOMAIN, TAG, 'key code=%{public}d ignored: duplicate key', code);
      return;
    }
    let kind: PlayerCommandKind | undefined = undefined;
    if (code === KeyCode.KEYCODE_MEDIA_PLAY_PAUSE) {
      const state: PlayerState = this.lastSnapshot.state;
      kind = (state === PlayerState.PLAYING || state === PlayerState.BUFFERING)
        ? PlayerCommandKind.PAUSE : PlayerCommandKind.PLAY;
    } else if (code === KeyCode.KEYCODE_MEDIA_PLAY) {
      kind = PlayerCommandKind.PLAY;
    } else if (code === KeyCode.KEYCODE_MEDIA_PAUSE) {
      kind = PlayerCommandKind.PAUSE;
    } else if (code === KeyCode.KEYCODE_MEDIA_STOP) {
      kind = PlayerCommandKind.STOP;
    } else if (code === KeyCode.KEYCODE_MEDIA_FAST_FORWARD) {
      this.lastKeyHandledAtMs = now;
      this.noteCommand('media-key:fast-forward');
      this.seekRelative(SKIP_INTERVAL_MS, 'media-key-fastForward');
      return;
    } else if (code === KeyCode.KEYCODE_MEDIA_REWIND) {
      this.lastKeyHandledAtMs = now;
      this.noteCommand('media-key:rewind');
      this.seekRelative(-SKIP_INTERVAL_MS, 'media-key-rewind');
      return;
    } else {
      hilog.info(DOMAIN, TAG, 'unhandled media key code=%{public}d', code);
      return;
    }
    this.lastKeyHandledAtMs = now;
    this.noteCommand('media-key:' + code);
    this.dispatchCommand(new PlayerCommand(kind, 'media-key'));
  }

  private skipInterval(skipMs?: number): number {
    if (skipMs !== undefined && Number.isFinite(skipMs) && skipMs > 0) {
      // The HarmonyOS media panel passes the skip interval in seconds (15 for
      // its "15s" buttons) while some SDK docs describe milliseconds; accept
      // both without letting a small value collapse into a no-op seek.
      return Math.round(skipMs <= 300 ? skipMs * 1000 : skipMs);
    }
    return SKIP_INTERVAL_MS;
  }

  private seekRelative(deltaMs: number, reason: string): void {
    const target: number = Math.max(0, Math.round(this.lastSnapshot.positionMs + deltaMs));
    this.dispatchCommand(PlayerCommand.seek(target, reason));
  }

  // ---------------------------------------------------------------------
  // Player event handling
  // ---------------------------------------------------------------------

  private onPlayerEvent(event: PlayerEvent): void {
    this.lastSnapshot = event.snapshot;
    const now: number = Date.now();
    if (event.kind === PlayerEventKind.TIME) {
      this.pushState(false);
      if (now - this.lastHeartbeatAt >= HEARTBEAT_INTERVAL_MS) {
        this.lastHeartbeatAt = now;
        hilog.info(DOMAIN, TAG, 'heartbeat %{public}s bg=%{public}s task=%{public}s',
          snapshotSummary(event.snapshot), this.foreground ? 'false' : 'true',
          this.backgroundRunning() ? 'running' : 'stopped');
      }
    } else if (event.kind === PlayerEventKind.AUDIO_INTERRUPT) {
      this.handleAudioFocus(event.message, event.snapshot);
      this.pushState(true);
      this.evaluateBackgroundTask('audio-interrupt');
    } else if (event.kind === PlayerEventKind.STATE) {
      this.pushState(true);
      this.evaluateBackgroundTask('state:' + event.snapshot.state);
    } else if (event.kind === PlayerEventKind.TRACKS) {
      this.pushState(true);
      this.evaluateBackgroundTask('tracks');
    } else if (event.kind === PlayerEventKind.SPEED ||
      event.kind === PlayerEventKind.FIRST_FRAME ||
      event.kind === PlayerEventKind.VIDEO_SIZE) {
      this.pushState(true);
    } else if (event.kind === PlayerEventKind.BUFFERING) {
      // Keep the continuous task alive across rebuffering; if the user paused
      // during the stall, hasPlaybackIntent() is false and the task stops.
      this.pushState(true);
      this.evaluateBackgroundTask('buffering');
    } else if (event.kind === PlayerEventKind.ENDED || event.kind === PlayerEventKind.ERROR) {
      this.pushState(true);
      this.evaluateBackgroundTask('terminal:' + event.kind);
    }
    this.updateDiagnostics();
  }

  private handleAudioFocus(text: string, snapshot: PlaybackSnapshot): void {
    hilog.info(DOMAIN, TAG, 'audio focus %{public}s userPaused=%{public}s',
      text, snapshot.userPaused ? 'true' : 'false');
    if (text.indexOf('hint=4') >= 0) {
      this.setDucked(true, 'focus-duck');
    } else if (text.indexOf('hint=5') >= 0) {
      this.setDucked(false, 'focus-unduck');
    } else if (text.indexOf('hint=6') >= 0) {
      this.setMutedByFocus(true, 'focus-mute');
    } else if (text.indexOf('hint=7') >= 0) {
      this.setMutedByFocus(false, 'focus-unmute');
    } else if (text.indexOf('hint=2') >= 0 || text.indexOf('hint=3') >= 0) {
      // FORCE/SHARE pause/stop is applied by AvPlayerEngine.on('audioInterrupt').
      // Do not call controller.pause() here: that would be a duplicate pause and
      // could clear the engine's pausedByFocus resume intent.
      hilog.info(DOMAIN, TAG, '%{public}s',
        'focus pause/stop delegated to AvPlayerEngine; no duplicate pause');
    } else if (text.indexOf('hint=1') >= 0) {
      hilog.info(DOMAIN, TAG, '%{public}s',
        'focus resume delegated to AvPlayerEngine (userPaused wins)');
    }
  }

  private setDucked(value: boolean, reason: string): void {
    if (this.ducked === value) {
      return;
    }
    this.ducked = value;
    this.applyFocusVolume(reason);
  }

  private setMutedByFocus(value: boolean, reason: string): void {
    if (this.mutedByFocus === value) {
      return;
    }
    this.mutedByFocus = value;
    this.applyFocusVolume(reason);
  }

  private applyFocusVolume(reason: string): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      hilog.info(DOMAIN, TAG, 'focus volume %{public}s skipped: no controller', reason);
      return;
    }
    const volume: number = this.effectiveVolume();
    controller.setVolume(volume);
    hilog.info(DOMAIN, TAG, 'focus volume %{public}s volume=%{public}s', reason, volume.toFixed(2));
    this.pushState(true);
  }

  private effectiveVolume(): number {
    if (this.mutedByFocus) {
      return 0;
    }
    if (this.ducked) {
      return this.userVolume * DUCK_GAIN;
    }
    return this.userVolume;
  }

  // ---------------------------------------------------------------------
  // Background task policy
  // ---------------------------------------------------------------------

  private backgroundRunning(): boolean {
    const background: BackgroundTaskController | undefined = this.background;
    return background !== undefined && background.isRunning();
  }

  private shouldRunBackgroundTask(): boolean {
    const snapshot: PlaybackSnapshot = this.lastSnapshot;
    if (this.controller === undefined || !hasPlaybackIntent(snapshot)) {
      return false;
    }
    if (!hasAudioTrack(snapshot)) {
      return false;
    }
    const bridge: AVSessionBridge | undefined = this.bridge;
    return bridge !== undefined && bridge.isActive();
  }

  private evaluateBackgroundTask(reason: string): void {
    this.enqueueTaskOp(async (): Promise<void> => {
      const background: BackgroundTaskController | undefined = this.background;
      if (background === undefined) {
        return;
      }
      if (this.shouldRunBackgroundTask()) {
        const started: boolean = await background.start(reason);
        if (!started) {
          hilog.warn(DOMAIN, TAG, 'background task not running reason=%{public}s error=%{public}s',
            reason, background.lastError());
        }
      } else {
        await background.stop(reason);
      }
    });
  }

  private enqueueTaskOp(op: () => Promise<void>): void {
    this.taskChain = this.taskChain.then(op).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'background task operation failed code=%{public}d', err.code);
    });
  }

  private onContinuousTaskLost(reason: string): void {
    hilog.warn(DOMAIN, TAG, 'continuous task lost: %{public}s', reason);
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      this.updateDiagnostics();
      return;
    }
    controller.saveProgress();
    controller.pause().catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'pause after task loss failed code=%{public}d', err.code);
    });
    this.lastSnapshot = controller.snapshot();
    this.pushState(true);
    this.updateDiagnostics();
  }

  // ---------------------------------------------------------------------
  // Session state/metadata push and command dispatch
  // ---------------------------------------------------------------------

  private pushState(force: boolean): void {
    const bridge: AVSessionBridge | undefined = this.bridge;
    const controller: PlayerController | undefined = this.controller;
    if (bridge === undefined || controller === undefined || this.lastSnapshot.itemId.length === 0) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastStatePushAt < STATE_PUSH_INTERVAL_MS) {
      return;
    }
    this.lastStatePushAt = now;
    const volume: number = this.effectiveVolume();
    const wasActive: boolean = bridge.isActive();
    bridge.pushPlaybackState(this.lastSnapshot, volume, this.mutedByFocus || volume <= 0).then((): void => {
      if (this.controller === controller && this.bridge === bridge) {
        if (!wasActive && bridge.isActive()) {
          this.evaluateBackgroundTask('session-active');
        }
        this.updateDiagnostics();
      }
    });
  }

  private noteCommand(name: string): void {
    this.lastCommandAtMs = Date.now();
    this.lastCommandName = name;
    hilog.info(DOMAIN, TAG, 'AVSession command received: %{public}s', name);
  }

  private dispatchCommand(command: PlayerCommand): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      hilog.warn(DOMAIN, TAG, 'command dropped (no controller) kind=%{public}s', command.kind);
      return;
    }
    controller.dispatch(command).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'command dispatch failed kind=%{public}s code=%{public}d',
        command.kind, err.code);
    });
  }

  private updateDiagnostics(): void {
    const snapshot: PlaybackSnapshot = this.lastSnapshot;
    const bridge: AVSessionBridge | undefined = this.bridge;
    const background: BackgroundTaskController | undefined = this.background;
    this.diagnosticsText = 'session=' + (bridge !== undefined && bridge.isActive() ? 'active' : 'inactive') +
      ' ' + snapshotSummary(snapshot) +
      ' task=' + (background !== undefined && background.isRunning() ? 'running' : 'stopped') +
      ' bg=' + (this.foreground ? 'false' : 'true') +
      ' ducked=' + (this.ducked ? 'true' : 'false') +
      ' mutedByFocus=' + (this.mutedByFocus ? 'true' : 'false') +
      ' userVolume=' + this.userVolume.toFixed(2) +
      ' lastCommand=' + this.lastCommandName +
      ' sessionError=' + (bridge !== undefined ? bridge.lastError() : '') +
      ' taskError=' + (background !== undefined ? background.lastError() : '');
  }
}
