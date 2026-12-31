import { common } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Action, KeyCode, KeyEvent } from '@kit.InputKit';
import { PlayerController } from '../../engine/PlayerController';
import {
  PlaybackSnapshot, PlayerCommand, PlayerCommandKind, PlayerEvent, PlayerEventKind, PlayerEventListener, PlayerState
} from '../player/PlayerTypes';
import { AVSessionBridge, OutputDeviceChangeListener, SessionCommandSink } from './AVSessionBridge';
import { BackgroundTaskController } from './BackgroundTaskController';
import {
  DUCK_GAIN, hasAudioTrack, hasPlaybackIntent, SKIP_INTERVAL_MS, snapshotSummary, STATE_PUSH_INTERVAL_MS
} from './SessionTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlaybackSession';
const KEY_DEDUPE_MS: number = 300;

export class PlaybackSessionService implements SessionCommandSink {
  private static instanceValue: PlaybackSessionService | undefined = undefined;
  static getInstance(): PlaybackSessionService {
    if (PlaybackSessionService.instanceValue === undefined) { PlaybackSessionService.instanceValue = new PlaybackSessionService(); }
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
  private lastCommandAtMs: number = 0;
  private lastKeyHandledAtMs: number = 0;
  private lastCommandName: string = 'none';

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.initPromise === undefined) { this.initPromise = this.doInit(context); }
    return this.initPromise;
  }

  private async doInit(context: common.UIAbilityContext): Promise<void> {
    const bg: BackgroundTaskController = new BackgroundTaskController(context, (reason: string): void => this.onContinuousTaskLost(reason));
    this.background = bg;
    this.bridge = new AVSessionBridge(context, this);
    await bg.init();
    this.pushState(true);
  }

  bindController(controller: PlayerController): void {
    if (this.controller === controller) { return; }
    if (this.controller !== undefined) { this.unbindController(this.controller); }
    this.controller = controller;
    this.listener = (event: PlayerEvent): void => { if (this.controller === controller) { this.onPlayerEvent(event); } };
    controller.addListener(this.listener);
    this.lastSnapshot = controller.snapshot();
    this.pushState(true);
    this.evaluateBackgroundTask('controller-bound');
  }

  unbindController(controller?: PlayerController): void {
    const current: PlayerController | undefined = this.controller;
    if (current === undefined || (controller !== undefined && current !== controller)) { return; }
    if (this.listener !== undefined) { current.removeListener(this.listener); }
    this.controller = undefined; this.listener = undefined; this.lastSnapshot = new PlaybackSnapshot();
    this.ducked = false; this.mutedByFocus = false;
    this.lastStatePushAt = 0; this.lastCommandAtMs = 0; this.lastKeyHandledAtMs = 0; this.lastCommandName = 'none';
    this.bridge?.endPlayback();
    this.evaluateBackgroundTask('controller-unbound');
  }

  onAppForeground(): void { this.foreground = true; this.evaluateBackgroundTask('foreground'); }

  onAppBackground(): void {
    this.foreground = false;
    if (this.lastSnapshot.state === PlayerState.PLAYING && !hasAudioTrack(this.lastSnapshot)) {
      this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PAUSE, 'background-no-audio'));
      this.enqueueTaskOp(async (): Promise<void> => { if (this.background !== undefined) { await this.background.stop('background-no-audio'); } });
      return;
    }
    this.evaluateBackgroundTask('background');
  }

  async shutdown(): Promise<void> {
    this.unbindController();
    const bridge: AVSessionBridge | undefined = this.bridge;
    this.bridge = undefined;
    await this.taskChain;
    if (this.background !== undefined) { await this.background.shutdown(); }
    if (bridge !== undefined) { await bridge.destroy(); }
    this.background = undefined; this.initPromise = undefined;
  }

  getSession(): avSession.AVSession | undefined { return this.bridge?.getSession(); }
  addOutputDeviceListener(listener: OutputDeviceChangeListener): void { this.bridge?.addOutputDeviceListener(listener); }
  removeOutputDeviceListener(listener: OutputDeviceChangeListener): void { this.bridge?.removeOutputDeviceListener(listener); }
  prepareForCast(): Promise<avSession.AVSession | undefined> {
    return this.bridge !== undefined ? this.bridge.prepareForCast() : Promise.resolve(undefined);
  }
  stopCasting(): Promise<void> { return this.bridge !== undefined ? this.bridge.stopCasting() : Promise.resolve(); }

  notifyUserVolume(volume: number): void {
    if (!Number.isFinite(volume)) { return; }
    this.userVolume = Math.max(0, Math.min(1, volume));
    if (!this.ducked && !this.mutedByFocus) { this.controller?.setVolume(this.userVolume); }
    this.pushState(true);
  }

  diagnostics(): string {
    if (this.bridge === undefined && this.background === undefined) { return 'uninitialized'; }
    return 'session=' + (this.bridge?.isActive() ? 'active' : 'inactive') + ' ' + snapshotSummary(this.lastSnapshot) +
      ' task=' + (this.background?.isRunning() ? 'running' : 'stopped') + ' bg=' + (!this.foreground) +
      ' ducked=' + this.ducked + ' mutedByFocus=' + this.mutedByFocus + ' userVolume=' + this.userVolume.toFixed(2) +
      ' lastCommand=' + this.lastCommandName + ' sessionError=' + (this.bridge?.lastError() ?? '') +
      ' taskError=' + (this.background?.lastError() ?? '');
  }

  onSessionPlay(): void { this.noteCommand('play'); this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PLAY, 'session-play')); }
  onSessionPause(): void { this.noteCommand('pause'); this.dispatchCommand(new PlayerCommand(PlayerCommandKind.PAUSE, 'session-pause')); }
  onSessionStop(): void { this.noteCommand('stop'); this.dispatchCommand(new PlayerCommand(PlayerCommandKind.STOP, 'session-stop')); }
  onSessionSeek(positionMs: number): void {
    if (!Number.isFinite(positionMs)) { return; }
    const target: number = Math.max(0, Math.round(positionMs));
    this.noteCommand('seek:' + target);
    this.dispatchCommand(PlayerCommand.seek(target, 'session-seek'));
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
    if (!Number.isFinite(rate) || rate <= 0) { return; }
    this.noteCommand('setSpeed:' + rate);
    this.dispatchCommand(PlayerCommand.setSpeed(rate, 'session-setSpeed'));
  }

  onSessionKeyEvent(event: KeyEvent): void {
    if (event.action !== Action.DOWN) { return; }
    const now: number = Date.now();
    if (now - this.lastCommandAtMs < KEY_DEDUPE_MS || now - this.lastKeyHandledAtMs < KEY_DEDUPE_MS) { return; }
    const code: number = event.key.code;
    if (code === KeyCode.KEYCODE_MEDIA_FAST_FORWARD || code === KeyCode.KEYCODE_MEDIA_REWIND) {
      this.lastKeyHandledAtMs = now;
      const fwd: boolean = code === KeyCode.KEYCODE_MEDIA_FAST_FORWARD;
      this.noteCommand(fwd ? 'media-key:fast-forward' : 'media-key:rewind');
      this.seekRelative(fwd ? SKIP_INTERVAL_MS : -SKIP_INTERVAL_MS, fwd ? 'media-key-fastForward' : 'media-key-rewind');
      return;
    }
    const s: PlayerState = this.lastSnapshot.state;
    const kind: PlayerCommandKind | undefined = code === KeyCode.KEYCODE_MEDIA_PLAY_PAUSE ?
      ((s === PlayerState.PLAYING || s === PlayerState.BUFFERING) ? PlayerCommandKind.PAUSE : PlayerCommandKind.PLAY) :
      (code === KeyCode.KEYCODE_MEDIA_PLAY ? PlayerCommandKind.PLAY :
        (code === KeyCode.KEYCODE_MEDIA_PAUSE ? PlayerCommandKind.PAUSE :
          (code === KeyCode.KEYCODE_MEDIA_STOP ? PlayerCommandKind.STOP : undefined)));
    if (kind === undefined) { return; }
    this.lastKeyHandledAtMs = now;
    this.noteCommand('media-key:' + code);
    this.dispatchCommand(new PlayerCommand(kind, 'media-key'));
  }

  private skipInterval(skipMs?: number): number {
    return skipMs !== undefined && Number.isFinite(skipMs) && skipMs > 0 ?
      Math.round(skipMs <= 300 ? skipMs * 1000 : skipMs) : SKIP_INTERVAL_MS;
  }

  private seekRelative(deltaMs: number, reason: string): void {
    const pos: number = Number.isFinite(this.lastSnapshot.positionMs) ? this.lastSnapshot.positionMs : 0;
    this.dispatchCommand(PlayerCommand.seek(Math.max(0, Math.round(pos + deltaMs)), reason));
  }

  private onPlayerEvent(event: PlayerEvent): void {
    this.lastSnapshot = event.snapshot;
    const k: PlayerEventKind = event.kind;
    if (k === PlayerEventKind.TIME) { this.pushState(false); return; }
    if (k === PlayerEventKind.AUDIO_INTERRUPT) {
      const m: string = event.message;
      if (m.indexOf('hint=4') >= 0) { this.applyFocusFlag(true, this.mutedByFocus); }
      else if (m.indexOf('hint=5') >= 0) { this.applyFocusFlag(false, this.mutedByFocus); }
      else if (m.indexOf('hint=6') >= 0) { this.applyFocusFlag(this.ducked, true); }
      else if (m.indexOf('hint=7') >= 0) { this.applyFocusFlag(this.ducked, false); }
      this.pushState(true); this.evaluateBackgroundTask('audio-interrupt');
    } else if (k === PlayerEventKind.STATE || k === PlayerEventKind.TRACKS ||
      k === PlayerEventKind.BUFFERING || k === PlayerEventKind.ENDED || k === PlayerEventKind.ERROR) {
      this.pushState(true);
      this.evaluateBackgroundTask(k === PlayerEventKind.STATE ? 'state:' + event.snapshot.state : k);
    } else if (k === PlayerEventKind.SPEED || k === PlayerEventKind.FIRST_FRAME || k === PlayerEventKind.VIDEO_SIZE) {
      this.pushState(true);
    }
  }

  private applyFocusFlag(ducked: boolean, muted: boolean): void {
    if (this.ducked === ducked && this.mutedByFocus === muted) { return; }
    this.ducked = ducked; this.mutedByFocus = muted;
    if (this.controller !== undefined) { this.controller.setVolume(this.effectiveVolume()); this.pushState(true); }
  }

  private effectiveVolume(): number { return this.mutedByFocus ? 0 : (this.ducked ? this.userVolume * DUCK_GAIN : this.userVolume); }

  private evaluateBackgroundTask(reason: string): void {
    this.enqueueTaskOp(async (): Promise<void> => {
      const bg: BackgroundTaskController | undefined = this.background;
      if (bg === undefined) { return; }
      const shouldRun: boolean = this.controller !== undefined && hasPlaybackIntent(this.lastSnapshot) &&
        hasAudioTrack(this.lastSnapshot) && this.bridge !== undefined && this.bridge.isActive();
      if (shouldRun) { await bg.start(reason); } else { await bg.stop(reason); }
    });
  }

  private enqueueTaskOp(op: () => Promise<void>): void {
    this.taskChain = this.taskChain.then(op).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'background task failed code=%{public}d', err.code);
    });
  }

  private onContinuousTaskLost(reason: string): void {
    hilog.warn(DOMAIN, TAG, 'continuous task lost: %{public}s', reason);
    const c: PlayerController | undefined = this.controller;
    if (c === undefined) { return; }
    c.saveProgress(); c.pause().catch((): void => {});
    this.lastSnapshot = c.snapshot(); this.pushState(true);
  }

  private pushState(force: boolean): void {
    const bridge: AVSessionBridge | undefined = this.bridge;
    const ctrl: PlayerController | undefined = this.controller;
    if (bridge === undefined || ctrl === undefined || this.lastSnapshot.itemId.length === 0) { return; }
    const now: number = Date.now();
    if (!force && now - this.lastStatePushAt < STATE_PUSH_INTERVAL_MS) { return; }
    this.lastStatePushAt = now;
    const vol: number = this.effectiveVolume();
    const wasActive: boolean = bridge.isActive();
    bridge.pushPlaybackState(this.lastSnapshot, vol, this.mutedByFocus || vol <= 0).then((): void => {
      if (this.controller === ctrl && this.bridge === bridge && !wasActive && bridge.isActive()) {
        this.evaluateBackgroundTask('session-active');
      }
    });
  }

  private noteCommand(name: string): void { this.lastCommandAtMs = Date.now(); this.lastCommandName = name; }

  private dispatchCommand(command: PlayerCommand): void {
    this.controller?.dispatch(command).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'command failed kind=%{public}s code=%{public}d', command.kind, err.code);
    });
  }
}
