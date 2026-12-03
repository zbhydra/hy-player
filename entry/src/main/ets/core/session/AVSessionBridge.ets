import { common, WantAgent, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyEvent } from '@kit.InputKit';
import { LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import { PlaybackSnapshot } from '../player/PlayerTypes';
import {
  clampSpeed,
  mapPlaybackState,
  SESSION_TAG,
  stableAssetId
} from './SessionTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'AVSessionBridge';

/**
 * Commands the bridge forwards to the app. PlaybackSessionService implements
 * this sink; the bridge itself never touches AVPlayer directly.
 */
export interface SessionCommandSink {
  onSessionPlay(): void;
  onSessionPause(): void;
  onSessionStop(): void;
  onSessionSeek(positionMs: number): void;
  onSessionFastForward(skipMs?: number): void;
  onSessionRewind(skipMs?: number): void;
  onSessionSetSpeed(rate: number): void;
  onSessionKeyEvent(event: KeyEvent): void;
}

/**
 * Owns the one AVSession of the UIAbility (research 09 C-01/C-02/C-03).
 *
 * A bound player supplies metadata and state before the session is activated.
 * A failure never blocks local playback; PlaybackSessionService falls back to
 * foreground-only playback and records the error.
 */
export class AVSessionBridge {
  private context: common.UIAbilityContext;
  private sink: SessionCommandSink;
  private sessionValue: avSession.AVSession | undefined = undefined;
  private activeValue: boolean = false;
  private commandsRegistered: boolean = false;
  private lastMetadataSignature: string = '';
  private lastPushedSpeed: number = -1;
  private lastErrorText: string = '';
  private operationChain: Promise<void> = Promise.resolve();
  private bindingRevision: number = 0;

  constructor(context: common.UIAbilityContext, sink: SessionCommandSink) {
    this.context = context;
    this.sink = sink;
  }

  isActive(): boolean {
    return this.activeValue;
  }

  getSession(): avSession.AVSession | undefined {
    return this.sessionValue;
  }

  lastError(): string {
    return this.lastErrorText;
  }

  private enqueue(operation: () => Promise<void>): Promise<void> {
    this.operationChain = this.operationChain.then(operation).catch((err: BusinessError): void => {
      this.recordError('session operation', err);
    });
    return this.operationChain;
  }

  private recordError(stage: string, error: BusinessError): void {
    const code: number = typeof error.code === 'number' ? error.code : -1;
    this.lastErrorText = stage + ' code=' + code;
    hilog.warn(DOMAIN, TAG, '%{public}s failed code=%{public}d', stage, code);
  }

  private async ensureSession(): Promise<avSession.AVSession> {
    let session: avSession.AVSession | undefined = this.sessionValue;
    if (session === undefined) {
      if (deviceInfo.sdkApiVersion >= 22) {
        try {
          session = await avSession.getAVSession(this.context);
          hilog.info(DOMAIN, TAG, '%{public}s', 'reused existing AVSession');
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.info(DOMAIN, TAG, 'getAVSession unavailable code=%{public}d, creating new session',
            e.code);
        }
      }
      if (session === undefined) {
        session = await avSession.createAVSession(this.context, SESSION_TAG, 'video');
        hilog.info(DOMAIN, TAG, '%{public}s', 'created AVSession type=video');
      }
      this.sessionValue = session;
    }
    if (!this.commandsRegistered) {
      this.registerCommands(session);
      this.commandsRegistered = true;
      await this.setLaunchAbility(session);
      if (deviceInfo.sdkApiVersion >= 24) {
        try {
          await session.setBackgroundPlayMode(avSession.BackgroundPlayMode.ENABLE_BACKGROUND_PLAY);
          hilog.info(DOMAIN, TAG, '%{public}s', 'setBackgroundPlayMode ENABLE_BACKGROUND_PLAY');
        } catch (err) {
          this.recordError('setBackgroundPlayMode', err as BusinessError);
        }
      }
    }
    return session;
  }

  private registerCommands(session: avSession.AVSession): void {
    session.on('play', (): void => {
      this.sink.onSessionPlay();
    });
    session.on('pause', (): void => {
      this.sink.onSessionPause();
    });
    session.on('stop', (): void => {
      this.sink.onSessionStop();
    });
    session.on('seek', (time: number): void => {
      this.sink.onSessionSeek(time);
    });
    session.on('fastForward', (time?: number): void => {
      this.sink.onSessionFastForward(time);
    });
    session.on('rewind', (time?: number): void => {
      this.sink.onSessionRewind(time);
    });
    session.on('setSpeed', (speed: number): void => {
      this.sink.onSessionSetSpeed(speed);
    });
    session.on('handleKeyEvent', (event: KeyEvent): void => {
      this.sink.onSessionKeyEvent(event);
    });
    hilog.info(DOMAIN, TAG, '%{public}s',
      'commands registered: play/pause/stop/seek/fastForward/rewind/setSpeed/handleKeyEvent');
  }

  private async setLaunchAbility(session: avSession.AVSession): Promise<void> {
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{
          bundleName: this.context.abilityInfo.bundleName,
          abilityName: this.context.abilityInfo.name
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 6001,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await wantAgent.getWantAgent(info);
      await session.setLaunchAbility(agent);
      hilog.info(DOMAIN, TAG, '%{public}s', 'setLaunchAbility ok');
    } catch (err) {
      this.recordError('setLaunchAbility', err as BusinessError);
    }
  }

  /**
   * Metadata is sent only when the identity/title/duration changes. Cover art
   * is intentionally omitted (nullable); the system shows the app icon.
   */
  private async updateMetadata(session: avSession.AVSession, snapshot: PlaybackSnapshot): Promise<void> {
    // Private library items must not leak their title/artist into the media
    // center, lock screen or notification. The asset id stays stable so
    // session controls keep working; only display metadata is masked.
    const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(snapshot.itemId);
    const isPrivate: boolean = entry !== undefined && entry.privateItem;
    const displayTitle: string = isPrivate ? '私密媒体' : (snapshot.title.length > 0 ? snapshot.title : 'HyPlayer');
    const signature: string = snapshot.itemId + '|' + displayTitle + '|' +
      (isPrivate ? 'private' : 'public') + '|' + snapshot.durationMs;
    if (signature === this.lastMetadataSignature) {
      return;
    }
    const metadata: avSession.AVMetadata = {
      assetId: stableAssetId(snapshot.itemId),
      title: displayTitle,
      artist: isPrivate ? '' : 'HyPlayer'
    };
    if (snapshot.durationMs > 0) {
      metadata.duration = snapshot.durationMs;
    }
    if (await this.writeMetadata(session, metadata)) {
      this.lastMetadataSignature = signature;
      hilog.info(DOMAIN, TAG, 'metadata private=%{public}s duration=%{public}d',
        isPrivate ? 'true' : 'false', snapshot.durationMs);
    }
  }

  private async writeMetadata(session: avSession.AVSession, metadata: avSession.AVMetadata): Promise<boolean> {
    try {
      await session.setAVMetadata(metadata);
      return true;
    } catch (err) {
      this.recordError('setAVMetadata', err as BusinessError);
      return false;
    }
  }

  private async writeState(session: avSession.AVSession, state: avSession.AVPlaybackState): Promise<void> {
    try {
      await session.setAVPlaybackState(state);
    } catch (err) {
      this.recordError('setAVPlaybackState', err as BusinessError);
    }
  }

  /** One queue orders metadata, playback state and the session lifecycle. */
  pushPlaybackState(snapshot: PlaybackSnapshot, volume: number, muted: boolean): Promise<void> {
    const revision: number = this.bindingRevision;
    const speed: number = clampSpeed(snapshot.speed);
    const state: avSession.AVPlaybackState = {
      state: mapPlaybackState(snapshot),
      speed: speed,
      position: {
        elapsedTime: Math.max(0, Math.round(snapshot.positionMs)),
        updateTime: Date.now()
      },
      volume: Math.max(0, Math.min(1, volume)),
      maxVolume: 1,
      muted: muted
    };
    if (snapshot.durationMs > 0) {
      state.duration = snapshot.durationMs;
    }
    if (snapshot.videoWidth > 0 && snapshot.videoHeight > 0) {
      state.videoWidth = snapshot.videoWidth;
      state.videoHeight = snapshot.videoHeight;
    }
    if (snapshot.bufferedPercent >= 0 && snapshot.durationMs > 0) {
      state.bufferedTime = Math.round(snapshot.durationMs * snapshot.bufferedPercent / 100);
    }
    return this.enqueue(async (): Promise<void> => {
      if (revision !== this.bindingRevision || snapshot.itemId.length === 0) {
        return;
      }
      const session: avSession.AVSession = await this.ensureSession();
      if (revision !== this.bindingRevision) {
        return;
      }
      await this.updateMetadata(session, snapshot);
      if (revision !== this.bindingRevision) {
        return;
      }
      await this.writeState(session, state);
      if (Math.abs(speed - this.lastPushedSpeed) > 0.001) {
        this.lastPushedSpeed = speed;
        hilog.info(DOMAIN, TAG, 'session speed=%{public}s', speed.toFixed(2));
      }
      if (!this.activeValue && revision === this.bindingRevision && this.lastMetadataSignature.length > 0) {
        await session.activate();
        this.activeValue = true;
        hilog.info(DOMAIN, TAG, 'AVSession activated tag=%{public}s api=%{public}d',
          SESSION_TAG, deviceInfo.sdkApiVersion);
      }
    });
  }

  endPlayback(): Promise<void> {
    this.bindingRevision++;
    return this.enqueue(async (): Promise<void> => {
      this.lastMetadataSignature = '';
      this.lastPushedSpeed = -1;
      const session: avSession.AVSession | undefined = this.sessionValue;
      if (session === undefined) {
        return;
      }
      await this.writeMetadata(session, { assetId: 'hy-idle', title: '', artist: '', duration: 0 });
      await this.writeState(session, {
        state: avSession.PlaybackState.PLAYBACK_STATE_IDLE,
        speed: 1,
        position: { elapsedTime: 0, updateTime: Date.now() },
        duration: 0,
        bufferedTime: 0,
        videoWidth: 0,
        videoHeight: 0
      });
      if (this.activeValue) {
        await session.deactivate();
        this.activeValue = false;
        hilog.info(DOMAIN, TAG, '%{public}s', 'AVSession deactivated');
      }
    });
  }

  destroy(): Promise<void> {
    this.bindingRevision++;
    return this.enqueue(async (): Promise<void> => {
      const session: avSession.AVSession | undefined = this.sessionValue;
      if (session !== undefined) {
        await session.destroy();
        hilog.info(DOMAIN, TAG, '%{public}s', 'AVSession destroyed');
      }
      this.sessionValue = undefined;
      this.activeValue = false;
      this.commandsRegistered = false;
    });
  }
}
