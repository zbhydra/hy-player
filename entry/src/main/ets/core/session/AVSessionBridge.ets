import { common, WantAgent, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeyEvent } from '@kit.InputKit';
import { PlaybackSnapshot } from '../player/PlayerTypes';
import { clampSpeed, mapPlaybackState, SESSION_TAG, stableAssetId } from './SessionTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'AVSessionBridge';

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

export type OutputDeviceChangeListener = (state: avSession.ConnectionState, device: avSession.OutputDeviceInfo) => void;

export class AVSessionBridge {
  private context: common.UIAbilityContext;
  private sink: SessionCommandSink;
  private sessionValue: avSession.AVSession | undefined = undefined;
  private activeValue: boolean = false;
  private commandsRegistered: boolean = false;
  private outputDeviceListeners: Set<OutputDeviceChangeListener> = new Set<OutputDeviceChangeListener>();
  private lastMetadataSignature: string = '';
  private lastErrorText: string = '';
  private operationChain: Promise<void> = Promise.resolve();
  private bindingRevision: number = 0;
  private stateRevision: number = 0;

  constructor(context: common.UIAbilityContext, sink: SessionCommandSink) {
    this.context = context;
    this.sink = sink;
  }

  isActive(): boolean { return this.activeValue; }
  getSession(): avSession.AVSession | undefined { return this.sessionValue; }
  lastError(): string { return this.lastErrorText; }

  addOutputDeviceListener(listener: OutputDeviceChangeListener): void { this.outputDeviceListeners.add(listener); }
  removeOutputDeviceListener(listener: OutputDeviceChangeListener): void { this.outputDeviceListeners.delete(listener); }

  async prepareForCast(): Promise<avSession.AVSession | undefined> {
    try {
      const session: avSession.AVSession = await this.ensureSession();
      if (!this.activeValue) {
        await session.activate();
        this.activeValue = true;
      }
      return session;
    } catch { return this.sessionValue; }
  }

  async stopCasting(): Promise<void> {
    const s: avSession.AVSession | undefined = this.sessionValue;
    if (s === undefined) { return; }
    try { await s.stopCasting(); } catch {}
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
        try { session = await avSession.getAVSession(this.context); } catch (_err) {}
      }
      if (session === undefined) {
        session = await avSession.createAVSession(this.context, SESSION_TAG, 'video');
      }
      this.sessionValue = session;
    }
    if (!this.commandsRegistered) {
      this.registerCommands(session);
      this.commandsRegistered = true;
      await this.setLaunchAbility(session);
      const castExtras: Record<string, Object> = { 'requireAbilityList': ['url-cast'] };
      try { await session.setExtras(castExtras); } catch {}
      try {
        session.on('outputDeviceChange', (state: avSession.ConnectionState, device: avSession.OutputDeviceInfo): void => {
          this.outputDeviceListeners.forEach((cb: OutputDeviceChangeListener): void => cb(state, device));
        });
      } catch {}
      if (deviceInfo.sdkApiVersion >= 24) {
        try {
          await session.setBackgroundPlayMode(avSession.BackgroundPlayMode.ENABLE_BACKGROUND_PLAY);
        } catch (err) {
          this.recordError('setBackgroundPlayMode', err as BusinessError);
        }
      }
    }
    return session;
  }

  private registerCommands(session: avSession.AVSession): void {
    session.on('play', (): void => { this.sink.onSessionPlay(); });
    session.on('pause', (): void => { this.sink.onSessionPause(); });
    session.on('stop', (): void => { this.sink.onSessionStop(); });
    session.on('seek', (time: number): void => { this.sink.onSessionSeek(time); });
    session.on('fastForward', (time?: number): void => { this.sink.onSessionFastForward(time); });
    session.on('rewind', (time?: number): void => { this.sink.onSessionRewind(time); });
    session.on('setSpeed', (speed: number): void => { this.sink.onSessionSetSpeed(speed); });
    session.on('handleKeyEvent', (event: KeyEvent): void => { this.sink.onSessionKeyEvent(event); });
  }

  private async setLaunchAbility(session: avSession.AVSession): Promise<void> {
    try {
      const agent: WantAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 6001,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      await session.setLaunchAbility(agent);
    } catch (err) {
      this.recordError('setLaunchAbility', err as BusinessError);
    }
  }

  private async updateMetadata(session: avSession.AVSession, snapshot: PlaybackSnapshot): Promise<void> {
    const title: string = snapshot.title.length > 0 ? snapshot.title : 'HyPlayer';
    const signature: string = snapshot.itemId + '|' + title + '|' + snapshot.durationMs;
    if (signature === this.lastMetadataSignature) {
      return;
    }
    const metadata: avSession.AVMetadata = {
      assetId: stableAssetId(snapshot.itemId),
      title: title,
      artist: 'HyPlayer',
      filter: avSession.ProtocolType.TYPE_CAST_PLUS_STREAM | avSession.ProtocolType.TYPE_DLNA
    };
    if (snapshot.durationMs > 0) {
      metadata.duration = snapshot.durationMs;
    }
    let ok: boolean = await this.writeMetadata(session, metadata);
    if (!ok) {
      const fallback: avSession.AVMetadata = { assetId: metadata.assetId, title: title, artist: 'HyPlayer' };
      if (snapshot.durationMs > 0) { fallback.duration = snapshot.durationMs; }
      ok = await this.writeMetadata(session, fallback);
    }
    if (ok) {
      this.lastMetadataSignature = signature;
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

  pushPlaybackState(snapshot: PlaybackSnapshot, volume: number, muted: boolean): Promise<void> {
    const revision: number = this.bindingRevision;
    const stateRev: number = ++this.stateRevision;
    const safeVol: number = Number.isFinite(volume) ? Math.max(0, Math.min(1, volume)) : 1;
    const state: avSession.AVPlaybackState = {
      state: mapPlaybackState(snapshot),
      speed: clampSpeed(snapshot.speed),
      position: { elapsedTime: Math.max(0, Math.round(snapshot.positionMs)), updateTime: Date.now() },
      volume: safeVol,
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
      if (revision !== this.bindingRevision || stateRev !== this.stateRevision || snapshot.itemId.length === 0) {
        return;
      }
      const session: avSession.AVSession = await this.ensureSession();
      if (revision !== this.bindingRevision || stateRev !== this.stateRevision) {
        return;
      }
      await this.updateMetadata(session, snapshot);
      if (revision !== this.bindingRevision || stateRev !== this.stateRevision) {
        return;
      }
      await this.writeState(session, state);
      if (!this.activeValue && revision === this.bindingRevision && this.lastMetadataSignature.length > 0) {
        await session.activate();
        this.activeValue = true;
      }
    });
  }

  endPlayback(): Promise<void> {
    this.bindingRevision++;
    this.stateRevision++;
    return this.enqueue(async (): Promise<void> => {
      this.lastMetadataSignature = '';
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
      }
    });
  }

  destroy(): Promise<void> {
    this.bindingRevision++;
    this.stateRevision++;
    return this.enqueue(async (): Promise<void> => {
      if (this.sessionValue !== undefined) {
        await this.sessionValue.destroy();
      }
      this.sessionValue = undefined;
      this.activeValue = false;
      this.commandsRegistered = false;
    });
  }
}
