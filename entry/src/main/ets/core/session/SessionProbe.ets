import { common, Want } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PlayerController } from '../../engine/PlayerController';
import { MediaItem, MediaSpec, PlaybackSnapshot, PlayerState } from '../player/PlayerTypes';
import { PlaybackSessionService } from './PlaybackSessionService';

const DOMAIN: number = 0x0000;
const TAG: string = 'F6Probe';
const DEFAULT_HTTP_URL: string = 'https://media.w3.org/2010/05/sintel/trailer.mp4';
const DEFAULT_RAWFILE: string = 'sample_audio_90s.mp3';

/**
 * Build-time isolation for the dev harness. Production builds MUST keep this
 * false: an arbitrary Want parameter alone must never create a second
 * PlayerController/AVPlayer next to the real PlayerPage. Evidence builds that
 * need the probe can temporarily flip this constant and rebuild; the shipped
 * HAP keeps it false.
 */
export const F6_PROBE_ENABLED: boolean = false;

/**
 * Dev-only harness for W2-F6 evidence. It is inert unless F6_PROBE_ENABLED is
 * true AND EntryAbility is started with f6Command in the Want parameters. It
 * exercises the same PlaybackSessionService/AVSession/background-task path
 * that PlayerPage uses; it is not a second production player.
 */
export class SessionProbe {
  private static controller: PlayerController | undefined = undefined;
  private static item: MediaItem | undefined = undefined;

  static async handle(context: common.UIAbilityContext, want: Want): Promise<void> {
    if (!F6_PROBE_ENABLED) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'probe disabled in this build; f6Command ignored');
      return;
    }
    const command: string = SessionProbe.wantString(want, 'f6Command');
    if (command.length === 0) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'handle command=%{public}s', command);
    if (command === 'start') {
      await SessionProbe.start(context, want);
    } else if (command === 'status') {
      await SessionProbe.status();
    } else if (command === 'release') {
      await SessionProbe.release();
    } else if (command === 'shutdown') {
      await SessionProbe.release();
      await PlaybackSessionService.getInstance().shutdown();
    } else if (command === 'sessionPlay') {
      await SessionProbe.sendSessionCommand('play');
    } else if (command === 'sessionPause') {
      await SessionProbe.sendSessionCommand('pause');
    } else if (command === 'sessionStop') {
      await SessionProbe.sendSessionCommand('stop');
    } else if (command === 'sessionSeek') {
      await SessionProbe.sendSessionCommand('seek', SessionProbe.wantNumber(want, 'f6SeekMs', 30000));
    } else if (command === 'sessionSpeed') {
      await SessionProbe.sendSessionCommand('setSpeed', SessionProbe.wantNumber(want, 'f6Rate', 1.5));
    } else if (command === 'play' || command === 'pause' || command === 'stop' ||
      command === 'seek' || command === 'speed') {
      await SessionProbe.directCommand(command, want);
    } else {
      hilog.warn(DOMAIN, TAG, 'unknown f6Command=%{public}s', command);
    }
  }

  private static ensureController(context: common.UIAbilityContext): PlayerController {
    let controller: PlayerController | undefined = SessionProbe.controller;
    if (controller === undefined) {
      controller = new PlayerController(context);
      SessionProbe.controller = controller;
      PlaybackSessionService.getInstance().bindController(controller);
      hilog.info(DOMAIN, TAG, '%{public}s', 'probe controller created and bound');
    }
    return controller;
  }

  private static async start(context: common.UIAbilityContext, want: Want): Promise<void> {
    await PlaybackSessionService.getInstance().init(context);
    const controller: PlayerController = SessionProbe.ensureController(context);
    const source: string = SessionProbe.wantString(want, 'f6Source');
    let spec: MediaSpec;
    let label: string;
    if (source === 'http') {
      const url: string = SessionProbe.wantString(want, 'f6Url');
      const target: string = url.length > 0 ? url : DEFAULT_HTTP_URL;
      spec = MediaSpec.url(target, 'F6 HTTP probe');
      label = 'http';
    } else {
      const rawfile: string = SessionProbe.wantString(want, 'f6Rawfile');
      const name: string = rawfile.length > 0 ? rawfile : DEFAULT_RAWFILE;
      spec = MediaSpec.rawfile(name, 'F6 local probe');
      label = 'rawfile:' + name;
    }
    const item: MediaItem = new MediaItem('f6-probe-' + label, 'F6 session probe', spec);
    SessionProbe.item = item;
    controller.setQueue([item], 0);
    try {
      await controller.openItem(item);
      hilog.info(DOMAIN, TAG, 'probe open requested source=%{public}s', label);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'probe open failed code=%{public}d message=%{public}s',
        e.code, e.message);
    }
    await SessionProbe.delay(800);
    await SessionProbe.status();
    SessionProbe.scheduleAutoCommands(want);
  }

  private static scheduleAutoCommands(want: Want): void {
    const pauseMs: number = SessionProbe.wantNumber(want, 'f6AutoPauseMs', 0);
    if (pauseMs > 0) {
      setTimeout((): void => {
        SessionProbe.sendSessionCommand('pause').catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'auto pause failed code=%{public}d', err.code);
        });
      }, pauseMs);
    }
    const playMs: number = SessionProbe.wantNumber(want, 'f6AutoPlayMs', 0);
    if (playMs > 0) {
      setTimeout((): void => {
        SessionProbe.sendSessionCommand('play').catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'auto play failed code=%{public}d', err.code);
        });
      }, playMs);
    }
    const seekMs: number = SessionProbe.wantNumber(want, 'f6AutoSeekMs', 0);
    if (seekMs > 0) {
      setTimeout((): void => {
        SessionProbe.sendSessionCommand('seek',
          SessionProbe.wantNumber(want, 'f6AutoSeekTargetMs', 30000))
          .catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'auto seek failed code=%{public}d', err.code);
          });
      }, seekMs);
    }
    const speedMs: number = SessionProbe.wantNumber(want, 'f6AutoSpeedMs', 0);
    if (speedMs > 0) {
      setTimeout((): void => {
        SessionProbe.sendSessionCommand('setSpeed',
          SessionProbe.wantNumber(want, 'f6AutoRate', 1.5))
          .catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'auto speed failed code=%{public}d', err.code);
          });
      }, speedMs);
    }
    const statusMs: number = SessionProbe.wantNumber(want, 'f6AutoStatusMs', 0);
    if (statusMs > 0) {
      setTimeout((): void => {
        SessionProbe.status().catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'auto status failed code=%{public}d', err.code);
        });
      }, statusMs);
    }
  }

  private static async directCommand(command: string, want: Want): Promise<void> {
    const controller: PlayerController | undefined = SessionProbe.controller;
    if (controller === undefined) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'direct command without controller');
      return;
    }
    if (command === 'play') {
      await controller.play();
    } else if (command === 'pause') {
      await controller.pause();
    } else if (command === 'stop') {
      await controller.stop();
    } else if (command === 'seek') {
      await controller.seek(SessionProbe.wantNumber(want, 'f6SeekMs', 30000));
    } else if (command === 'speed') {
      await controller.setSpeed(SessionProbe.wantNumber(want, 'f6Rate', 1.5));
    }
    await SessionProbe.delay(300);
    await SessionProbe.status();
  }

  private static async sendSessionCommand(command: avSession.AVControlCommandType,
    parameter?: number): Promise<void> {
    const session: avSession.AVSession | undefined = PlaybackSessionService.getInstance().getSession();
    if (session === undefined) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'session command skipped: no session');
      return;
    }
    let sessionController: avSession.AVSessionController | undefined = undefined;
    try {
      const controller: avSession.AVSessionController = await session.getController();
      sessionController = controller;
      const valid: Array<avSession.AVControlCommandType> = await controller.getValidCommands();
      hilog.info(DOMAIN, TAG, 'session valid commands=%{public}s', valid.join(','));
      const control: avSession.AVControlCommand = { command: command };
      if (parameter !== undefined) {
        control.parameter = parameter;
      }
      await controller.sendControlCommand(control);
      hilog.info(DOMAIN, TAG, 'session command sent command=%{public}s parameter=%{public}s',
        command, parameter !== undefined ? String(parameter) : 'none');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'session command failed command=%{public}s code=%{public}d message=%{public}s',
        command, e.code, e.message);
    } finally {
      // A controller obtained through getController() is a client handle and
      // must be destroyed; the session itself stays alive.
      if (sessionController !== undefined) {
        try {
          await sessionController.destroy();
          hilog.info(DOMAIN, TAG, '%{public}s', 'session controller destroyed');
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'session controller destroy failed code=%{public}d message=%{public}s',
            e.code, e.message);
        }
      }
    }
    await SessionProbe.delay(500);
    await SessionProbe.status();
  }

  private static async status(): Promise<void> {
    const service: PlaybackSessionService = PlaybackSessionService.getInstance();
    hilog.info(DOMAIN, TAG, 'service %{public}s', service.diagnostics());
    const controller: PlayerController | undefined = SessionProbe.controller;
    if (controller !== undefined) {
      const snapshot: PlaybackSnapshot = controller.snapshot();
      hilog.info(DOMAIN, TAG,
        'player state=%{public}s pos=%{public}dms dur=%{public}dms speed=%{public}s tracks=%{public}d userPaused=%{public}s focus=%{public}s',
        snapshot.state, Math.round(snapshot.positionMs), snapshot.durationMs, snapshot.speed.toFixed(2),
        snapshot.tracks.length, snapshot.userPaused ? 'true' : 'false', snapshot.audioInterrupt);
    }
    const session: avSession.AVSession | undefined = service.getSession();
    if (session === undefined) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'status: no AVSession');
      return;
    }
    let sessionController: avSession.AVSessionController | undefined = undefined;
    try {
      const controller: avSession.AVSessionController = await session.getController();
      sessionController = controller;
      const playback: avSession.AVPlaybackState = await controller.getAVPlaybackState();
      const metadata: avSession.AVMetadata = await controller.getAVMetadata();
      const stateValue: avSession.PlaybackState | undefined = playback.state;
      const position: avSession.PlaybackPosition | undefined = playback.position;
      const elapsed: number = position !== undefined ? position.elapsedTime : -1;
      const speed: number = playback.speed !== undefined ? playback.speed : -1;
      const title: string = metadata.title !== undefined ? metadata.title : '';
      hilog.info(DOMAIN, TAG,
        'session state=%{public}d pos=%{public}dms speed=%{public}s title=%{public}s asset=%{public}s',
        stateValue !== undefined ? stateValue : -1, elapsed, speed.toFixed(2), title, metadata.assetId);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'status query failed code=%{public}d message=%{public}s',
        e.code, e.message);
    } finally {
      if (sessionController !== undefined) {
        try {
          await sessionController.destroy();
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'status controller destroy failed code=%{public}d', e.code);
        }
      }
    }
  }

  private static async release(): Promise<void> {
    const controller: PlayerController | undefined = SessionProbe.controller;
    if (controller === undefined) {
      hilog.info(DOMAIN, TAG, '%{public}s', 'release: no probe controller');
      return;
    }
    try {
      await controller.stop();
      await controller.release();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'probe release failed code=%{public}d message=%{public}s',
        e.code, e.message);
    }
    PlaybackSessionService.getInstance().unbindController(controller);
    SessionProbe.controller = undefined;
    SessionProbe.item = undefined;
    hilog.info(DOMAIN, TAG, '%{public}s', 'probe released');
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, ms);
    });
  }

  private static wantString(want: Want, key: string): string {
    const parameters: Record<string, Object> | undefined = want.parameters;
    if (parameters === undefined) {
      return '';
    }
    const value: Object | undefined = parameters[key];
    if (value === undefined) {
      return '';
    }
    return String(value);
  }

  private static wantNumber(want: Want, key: string, fallback: number): number {
    const text: string = SessionProbe.wantString(want, key);
    if (text.length === 0) {
      return fallback;
    }
    const parsed: number = Number(text);
    if (Number.isNaN(parsed)) {
      return fallback;
    }
    return parsed;
  }
}
