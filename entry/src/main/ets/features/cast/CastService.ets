import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PlaybackSessionService } from '../../core/session/PlaybackSessionService';
import { stableAssetId } from '../../core/session/SessionTypes';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { CastMediaProxy, CastProxySource, mimeForFileName } from './CastMediaProxy';
import { DlnaCastClient, DlnaDevice, DlnaPositionInfo } from './DlnaCastClient';

const DOMAIN: number = 0x0000;
const TAG: string = 'CastService';

export enum CastBackendKind {
  NONE = 'none',
  SYSTEM = 'system',
  DLNA = 'dlna'
}

export class CastMediaInput {
  itemId: string = '';
  title: string = '';
  fileName: string = '';
  path: string = '';
  fd: number = -1;
  offset: number = 0;
  size: number = 0;
  url: string = '';
  hasAuthHeaders: boolean = false;
  durationMs: number = 0;
  positionMs: number = 0;
  isAudio: boolean = false;
  isLive: boolean = false;
}

export class CastStatusSnapshot {
  active: boolean = false;
  connecting: boolean = false;
  backend: CastBackendKind = CastBackendKind.NONE;
  deviceName: string = '';
  deviceDetail: string = '';
  remotePlaying: boolean = false;
  remotePositionMs: number = 0;
  remoteDurationMs: number = 0;
  scanningDlna: boolean = false;
  dlnaDevices: DlnaDevice[] = [];
  shareUrl: string = '';
  errorText: string = '';
}

export interface CastHostAdapter {
  readMediaInput: () => CastMediaInput | undefined;
  pauseLocalForCast: () => void;
  onCastStatusChanged: (status: CastStatusSnapshot) => void;
  onCastEnded: (resumePositionMs: number, message: string) => void;
}

function isRemoteCastDevice(info: avSession.OutputDeviceInfo | undefined): avSession.DeviceInfo | undefined {
  if (info === undefined || info.devices === undefined || info.devices.length === 0) { return undefined; }
  for (const d of info.devices) {
    if (d.castCategory === avSession.AVCastCategory.CATEGORY_REMOTE) { return d; }
    const proto: number = d.supportedProtocols ?? 0;
    if ((proto & (avSession.ProtocolType.TYPE_CAST_PLUS_STREAM | avSession.ProtocolType.TYPE_DLNA)) !== 0) {
      return d;
    }
  }
  return undefined;
}

export class CastService {
  private host: CastHostAdapter;
  private proxy: CastMediaProxy = new CastMediaProxy();
  private backend: CastBackendKind = CastBackendKind.NONE;
  private connecting: boolean = false;
  private deviceName: string = '';
  private deviceDetail: string = '';
  private remotePlaying: boolean = false;
  private remotePositionMs: number = 0;
  private remoteDurationMs: number = 0;
  private scanningDlna: boolean = false;
  private dlnaDevices: DlnaDevice[] = [];
  private activeDlna: DlnaDevice | undefined = undefined;
  private dlnaPollTimer: number = -1;
  private castController: avSession.AVCastController | undefined = undefined;
  private shareUrl: string = '';
  private errorText: string = '';
  private disposed: boolean = false;
  private castEpoch: number = 0;
  private outputListener: ((state: avSession.ConnectionState, device: avSession.OutputDeviceInfo) => void) | undefined = undefined;

  constructor(host: CastHostAdapter) {
    this.host = host;
    this.outputListener = (state: avSession.ConnectionState, device: avSession.OutputDeviceInfo): void => {
      this.onOutputDeviceChanged(state, device).catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'outputDeviceChange error code=%{public}d', err.code ?? -1);
      });
    };
    PlaybackSessionService.getInstance().addOutputDeviceListener(this.outputListener);
  }

  snapshot(): CastStatusSnapshot {
    const s: CastStatusSnapshot = new CastStatusSnapshot();
    s.active = this.backend !== CastBackendKind.NONE;
    s.connecting = this.connecting;
    s.backend = this.backend;
    s.deviceName = this.deviceName;
    s.deviceDetail = this.deviceDetail;
    s.remotePlaying = this.remotePlaying;
    s.remotePositionMs = this.remotePositionMs;
    s.remoteDurationMs = this.remoteDurationMs;
    s.scanningDlna = this.scanningDlna;
    s.dlnaDevices = this.dlnaDevices.slice();
    s.shareUrl = this.shareUrl;
    s.errorText = this.errorText;
    return s;
  }

  private emit(): void {
    if (!this.disposed) { this.host.onCastStatusChanged(this.snapshot()); }
  }

  private networkAllowed(): boolean {
    return PrivacyConsentService.instance().networkEpoch() >= 0;
  }

  async prepareSystemCast(): Promise<void> {
    await PlaybackSessionService.getInstance().prepareForCast();
  }

  async scanDlnaDevices(): Promise<void> {
    if (this.disposed || this.scanningDlna) { return; }
    if (!this.networkAllowed()) {
      this.errorText = '当前为仅本地模式，请在设置中开启网络访问后再搜索局域网设备';
      this.emit();
      return;
    }
    this.scanningDlna = true;
    this.errorText = '';
    this.emit();
    try {
      const found: DlnaDevice[] = await DlnaCastClient.discover(2200);
      if (this.disposed) { return; }
      this.dlnaDevices = found;
    } catch (err) {
      if (!this.disposed) { this.errorText = '搜索 DLNA 设备失败：' + String(err); }
    } finally {
      this.scanningDlna = false;
      this.emit();
    }
  }

  private async resolveCastableUri(media: CastMediaInput): Promise<string> {
    if (media.url.length > 0 && /^https?:\/\//i.test(media.url) && !media.hasAuthHeaders) {
      return media.url;
    }
    if (media.path.length > 0 || media.fd >= 0) {
      if (!this.networkAllowed()) {
        throw new Error('本地文件投屏需在设置中开启局域网访问权限');
      }
      const src: CastProxySource = new CastProxySource();
      src.assetId = stableAssetId(media.itemId.length > 0 ? media.itemId : media.title);
      src.fileName = media.fileName.length > 0 ? media.fileName : (media.isAudio ? 'audio.mp3' : 'video.mp4');
      src.mime = mimeForFileName(src.fileName);
      src.path = media.path;
      src.fd = media.fd;
      src.offset = media.offset;
      src.size = media.size;
      const url: string = await this.proxy.start(src);
      this.shareUrl = url;
      return url;
    }
    if (media.hasAuthHeaders) {
      throw new Error('当前源包含自定义鉴权头，暂不支持直接投屏');
    }
    throw new Error('当前片源暂不支持投屏');
  }

  async generateShareUrl(): Promise<string> {
    const media: CastMediaInput | undefined = this.host.readMediaInput();
    if (media === undefined) { throw new Error('当前无正在播放的媒体'); }
    const uri: string = await this.resolveCastableUri(media);
    this.shareUrl = uri;
    this.errorText = '';
    this.emit();
    return uri;
  }

  private async onOutputDeviceChanged(state: avSession.ConnectionState, device: avSession.OutputDeviceInfo): Promise<void> {
    if (this.disposed) { return; }
    const remote: avSession.DeviceInfo | undefined = isRemoteCastDevice(device);
    if (state === avSession.ConnectionState.STATE_CONNECTING && remote !== undefined) {
      this.connecting = true;
      this.deviceName = remote.deviceName.length > 0 ? remote.deviceName : '鸿蒙投播设备';
      this.deviceDetail = '系统投播连接中…';
      this.errorText = '';
      this.emit();
      return;
    }
    if (state === avSession.ConnectionState.STATE_CONNECTED && remote !== undefined) {
      await this.startSystemCast(remote);
      return;
    }
    if (this.backend === CastBackendKind.SYSTEM && (state === avSession.ConnectionState.STATE_DISCONNECTED || remote === undefined)) {
      await this.cleanupSystemCast(true, '已断开投屏，回到本机播放');
    } else if (this.connecting && state === avSession.ConnectionState.STATE_DISCONNECTED) {
      this.connecting = false;
      this.deviceName = '';
      this.deviceDetail = '';
      this.emit();
    }
  }

  private async startSystemCast(remote: avSession.DeviceInfo): Promise<void> {
    const epoch: number = ++this.castEpoch;
    if (this.backend === CastBackendKind.DLNA) { await this.stopDlnaInternal(false); }
    const media: CastMediaInput | undefined = this.host.readMediaInput();
    if (media === undefined) {
      this.connecting = false; this.errorText = '当前无正在播放的媒体'; this.emit(); return;
    }
    this.connecting = true;
    this.deviceName = remote.deviceName.length > 0 ? remote.deviceName : '鸿蒙投播设备';
    this.deviceDetail = remote.modelName !== undefined && remote.modelName.length > 0 ? remote.modelName : '华为 Cast+ / 系统投播';
    this.errorText = '';
    this.emit();
    try {
      const session: avSession.AVSession | undefined = await PlaybackSessionService.getInstance().prepareForCast();
      if (session === undefined || this.disposed || epoch !== this.castEpoch) { return; }
      const mediaUri: string = await this.resolveCastableUri(media);
      if (this.disposed || epoch !== this.castEpoch) { return; }
      const ctrl: avSession.AVCastController = await session.getAVCastController();
      if (this.disposed || epoch !== this.castEpoch) {
        try { await ctrl.release(); } catch {}
        return;
      }
      this.releaseCastController();
      this.castController = ctrl;
      this.host.pauseLocalForCast();
      this.remotePositionMs = Math.max(0, Math.round(media.positionMs));
      this.remoteDurationMs = Math.max(0, Math.round(media.durationMs));
      this.bindSystemCastEvents(ctrl, epoch);

      const desc: avSession.AVMediaDescription = {
        assetId: stableAssetId(media.itemId.length > 0 ? media.itemId : media.title),
        title: media.title.length > 0 ? media.title : 'HyPlayer',
        artist: 'HyPlayer',
        mediaUri: mediaUri,
        mediaType: media.isAudio ? 'AUDIO' : 'VIDEO',
        duration: media.durationMs > 0 ? Math.round(media.durationMs) : 0,
        startPosition: media.positionMs > 0 ? Math.round(media.positionMs) : 0
      };
      const item: avSession.AVQueueItem = { itemId: 0, description: desc };
      try { await ctrl.prepare(item); } catch {}
      await ctrl.start(item);
      if (this.disposed || epoch !== this.castEpoch) { return; }
      this.backend = CastBackendKind.SYSTEM;
      this.connecting = false;
      this.remotePlaying = true;
      this.emit();
    } catch (err) {
      if (epoch !== this.castEpoch) { return; }
      this.connecting = false;
      this.errorText = err instanceof Error ? err.message : '系统投屏启动失败';
      await this.cleanupSystemCast(false, '');
      this.emit();
    }
  }

  private bindSystemCastEvents(ctrl: avSession.AVCastController, epoch: number): void {
    try {
      ctrl.on('playbackStateChange', 'all', (st: avSession.AVPlaybackState): void => {
        if (this.disposed || epoch !== this.castEpoch) { return; }
        if (st.state !== undefined) {
          this.remotePlaying = st.state === avSession.PlaybackState.PLAYBACK_STATE_PLAY ||
            st.state === avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
        }
        if (st.position !== undefined && Number.isFinite(st.position.elapsedTime) && st.position.elapsedTime >= 0) {
          this.remotePositionMs = Math.round(st.position.elapsedTime);
        }
        if (st.duration !== undefined && Number.isFinite(st.duration) && st.duration > 0) {
          this.remoteDurationMs = Math.round(st.duration);
        }
        this.emit();
      });
    } catch {}
    try {
      ctrl.on('error', (err: BusinessError): void => {
        if (this.disposed || epoch !== this.castEpoch) { return; }
        hilog.warn(DOMAIN, TAG, 'system cast error code=%{public}d', err.code ?? -1);
        this.errorText = '投屏播放异常，已切回本机';
        this.cleanupSystemCast(true, '投屏异常，已回到本机播放').catch((): void => {});
      });
    } catch {}
  }

  private releaseCastController(): void {
    const ctrl: avSession.AVCastController | undefined = this.castController;
    this.castController = undefined;
    if (ctrl !== undefined) {
      try { ctrl.off('playbackStateChange'); } catch {}
      try { ctrl.off('error'); } catch {}
      ctrl.release().catch((): void => {});
    }
  }

  private async cleanupSystemCast(notifyHost: boolean, message: string): Promise<void> {
    const resumeMs: number = this.remotePositionMs;
    this.releaseCastController();
    this.backend = CastBackendKind.NONE;
    this.connecting = false;
    this.remotePlaying = false;
    this.deviceName = '';
    this.deviceDetail = '';
    await this.proxy.stop();
    this.shareUrl = '';
    this.emit();
    if (notifyHost && !this.disposed) { this.host.onCastEnded(resumeMs, message); }
  }

  async castToDlna(device: DlnaDevice): Promise<void> {
    const epoch: number = ++this.castEpoch;
    if (this.backend === CastBackendKind.SYSTEM) {
      await PlaybackSessionService.getInstance().stopCasting();
      await this.cleanupSystemCast(false, '');
    } else if (this.backend === CastBackendKind.DLNA) {
      await this.stopDlnaInternal(false);
    }
    const media: CastMediaInput | undefined = this.host.readMediaInput();
    if (media === undefined) {
      this.errorText = '当前无正在播放的媒体'; this.emit(); return;
    }
    this.connecting = true;
    this.deviceName = device.name;
    this.deviceDetail = device.model.length > 0 ? ('DLNA · ' + device.model) : ('DLNA · ' + device.host);
    this.errorText = '';
    this.emit();
    try {
      const uri: string = await this.resolveCastableUri(media);
      if (this.disposed || epoch !== this.castEpoch) { return; }
      const mime: string = mimeForFileName(media.fileName.length > 0 ? media.fileName : uri);
      this.host.pauseLocalForCast();
      await DlnaCastClient.playMedia(device, uri, media.title, mime, media.positionMs, media.isAudio);
      if (this.disposed || epoch !== this.castEpoch) { return; }
      this.activeDlna = device;
      this.backend = CastBackendKind.DLNA;
      this.connecting = false;
      this.remotePlaying = true;
      this.remotePositionMs = Math.max(0, Math.round(media.positionMs));
      this.remoteDurationMs = Math.max(0, Math.round(media.durationMs));
      this.startDlnaPolling(device, epoch);
      this.emit();
    } catch (err) {
      if (epoch !== this.castEpoch) { return; }
      this.connecting = false;
      this.deviceName = '';
      this.deviceDetail = '';
      this.errorText = err instanceof Error ? err.message : 'DLNA 投屏失败';
      await this.proxy.stop();
      this.shareUrl = '';
      this.emit();
    }
  }

  private startDlnaPolling(device: DlnaDevice, epoch: number): void {
    this.stopDlnaPolling();
    this.dlnaPollTimer = setInterval((): void => {
      if (this.disposed || epoch !== this.castEpoch || this.backend !== CastBackendKind.DLNA) {
        this.stopDlnaPolling(); return;
      }
      DlnaCastClient.getPositionInfo(device).then((info: DlnaPositionInfo): void => {
        if (this.disposed || epoch !== this.castEpoch) { return; }
        if (info.positionMs >= 0) { this.remotePositionMs = info.positionMs; }
        if (info.durationMs > 0) { this.remoteDurationMs = info.durationMs; }
        this.emit();
      }).catch((): void => {});
    }, 3000);
  }

  private stopDlnaPolling(): void {
    if (this.dlnaPollTimer >= 0) { clearInterval(this.dlnaPollTimer); this.dlnaPollTimer = -1; }
  }

  private async stopDlnaInternal(notifyHost: boolean): Promise<void> {
    const resumeMs: number = this.remotePositionMs;
    this.stopDlnaPolling();
    const dev: DlnaDevice | undefined = this.activeDlna;
    this.activeDlna = undefined;
    this.backend = CastBackendKind.NONE;
    this.connecting = false;
    this.remotePlaying = false;
    this.deviceName = '';
    this.deviceDetail = '';
    if (dev !== undefined) { try { await DlnaCastClient.stop(dev); } catch {} }
    await this.proxy.stop();
    this.shareUrl = '';
    this.emit();
    if (notifyHost && !this.disposed) { this.host.onCastEnded(resumeMs, '已退出投屏，回到本机播放'); }
  }

  async toggleRemotePlayPause(): Promise<void> {
    if (this.backend === CastBackendKind.SYSTEM && this.castController !== undefined) {
      const cmd: avSession.AVCastControlCommand = { command: this.remotePlaying ? 'pause' : 'play' };
      try {
        await this.castController.sendControlCommand(cmd);
        this.remotePlaying = !this.remotePlaying;
        this.emit();
      } catch {}
      return;
    }
    if (this.backend === CastBackendKind.DLNA && this.activeDlna !== undefined) {
      try {
        if (this.remotePlaying) { await DlnaCastClient.pause(this.activeDlna); this.remotePlaying = false; }
        else { await DlnaCastClient.play(this.activeDlna); this.remotePlaying = true; }
        this.emit();
      } catch {}
    }
  }

  async seekRemoteBy(deltaMs: number): Promise<void> {
    const dur: number = this.remoteDurationMs;
    const raw: number = this.remotePositionMs + deltaMs;
    const target: number = dur > 0 ? Math.max(0, Math.min(raw, dur)) : Math.max(0, raw);
    if (this.backend === CastBackendKind.SYSTEM && this.castController !== undefined) {
      try {
        await this.castController.sendControlCommand({ command: 'seek', parameter: target });
        this.remotePositionMs = target;
        this.emit();
      } catch {}
      return;
    }
    if (this.backend === CastBackendKind.DLNA && this.activeDlna !== undefined) {
      try {
        await DlnaCastClient.seek(this.activeDlna, target);
        this.remotePositionMs = target;
        this.emit();
      } catch {}
    }
  }

  async stopCast(): Promise<void> {
    this.castEpoch++;
    if (this.backend === CastBackendKind.SYSTEM) {
      await PlaybackSessionService.getInstance().stopCasting();
      await this.cleanupSystemCast(true, '已退出投屏，回到本机播放');
      return;
    }
    if (this.backend === CastBackendKind.DLNA) {
      await this.stopDlnaInternal(true);
      return;
    }
    await this.proxy.stop();
    this.shareUrl = '';
    this.connecting = false;
    this.emit();
  }

  dispose(): void {
    if (this.disposed) { return; }
    this.disposed = true;
    this.castEpoch++;
    this.stopDlnaPolling();
    if (this.outputListener !== undefined) {
      PlaybackSessionService.getInstance().removeOutputDeviceListener(this.outputListener);
      this.outputListener = undefined;
    }
    if (this.backend === CastBackendKind.SYSTEM) {
      this.releaseCastController();
      PlaybackSessionService.getInstance().stopCasting().catch((): void => {});
    } else if (this.backend === CastBackendKind.DLNA && this.activeDlna !== undefined) {
      const dev: DlnaDevice = this.activeDlna;
      this.activeDlna = undefined;
      DlnaCastClient.stop(dev).catch((): void => {});
    }
    this.proxy.stop().catch((): void => {});
  }
}
