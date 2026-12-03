/**
 * Handoff from the network browser to the frozen PlayerPage.
 *
 * PlayerPage accepts only a plain URL route param (no headers). WebDAV with
 * Basic auth therefore goes through the loopback NetworkProxy, which injects
 * the Authorization header upstream; anonymous WebDAV and DLNA res URLs go
 * direct. The authenticated upstream URL and credentials stay inside the
 * network feature.
 */

import { ApplicationStateChangeCallback, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { UIContext } from '@kit.ArkUI';
import { url, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MediaItem, MediaSpec, StreamHint } from '../../core/player/PlayerTypes';
import { LibraryPlayback, PlaybackLaunchRequest } from '../library/PlaybackHandoff';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from '../player/WindowPlaybackAdmission';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { HttpRangeInfo, NetworkFailure, NetworkFailureKind, RemoteEntry, WebDavServerRecord } from './NetworkTypes';
import { WebDavClient, WebDavRequest } from './WebDavClient';
import { NetworkProxy } from './NetworkProxy';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkPlayback';

export class NetworkPlaybackResult {
  ok: boolean = false;
  message: string = '';
  warning: string = '';
  failureKind?: NetworkFailureKind;
  statusCode?: number;

  static success(warning: string = ''): NetworkPlaybackResult {
    const result: NetworkPlaybackResult = new NetworkPlaybackResult();
    result.ok = true;
    result.warning = warning;
    return result;
  }

  static failure(message: string, kind?: NetworkFailureKind, statusCode?: number): NetworkPlaybackResult {
    const result: NetworkPlaybackResult = new NetworkPlaybackResult();
    result.ok = false;
    result.message = message;
    result.failureKind = kind;
    result.statusCode = statusCode;
    return result;
  }
}

class NetworkAppStateCallback extends ApplicationStateChangeCallback {
  onApplicationForeground(): void {
    // No-op; the proxy is only stopped when the whole app backgrounds.
  }

  onApplicationBackground(): void {
    NetworkPlayback.stopProxy().catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'proxy stop on background failed code=%{public}d', err.code);
    });
  }
}

export class NetworkPlayback {
  private static appStateRegistered: boolean = false;
  private static appStateCallback: ApplicationStateChangeCallback | undefined = undefined;
  private static generation: number = 0;

  /**
   * Stop the loopback proxy when the whole application goes to background.
   * The listener is process-scoped and registered once; it intentionally does
   * not fire when PlayerPage is pushed (same foreground process).
   */
  static initAppState(context: common.UIAbilityContext): void {
    if (NetworkPlayback.appStateRegistered) {
      return;
    }
    const callback: ApplicationStateChangeCallback = new NetworkAppStateCallback();
    try {
      context.getApplicationContext().on('applicationStateChange', callback);
      NetworkPlayback.appStateCallback = callback;
      NetworkPlayback.appStateRegistered = true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'app state listener failed code=%{public}d', e.code);
    }
  }

  static async playFlvLive(context: UIContext, value: string, isCurrent: () => boolean): Promise<NetworkPlaybackResult> {
    const origin = WindowPlaybackAdmission.routeOrigin(context);
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (epoch < 0 || session < 0 || !isCurrent()) {
      return NetworkPlaybackResult.failure('Live launch cancelled', NetworkFailureKind.CANCELLED);
    }
    const target: string = value.trim();
    const parts: RegExpMatchArray | null = target.match(/^https?:\/\/([^/?#]+)[^#]*$/i);
    if (target.length > 8192 || parts === null || parts[1].includes('@') ||
      /[\x00-\x20\x7f\\]|%(?![0-9a-f]{2})|%(?:00|0a|0d)/i.test(target)) {
      return NetworkPlaybackResult.failure('Invalid FLV live URL', NetworkFailureKind.PARSE);
    }
    let parsed: url.URL;
    try {
      parsed = new url.URL(target);
      if (parsed.hostname.length === 0 || parsed.username.length > 0 || parsed.password.length > 0) {
        return NetworkPlaybackResult.failure('Invalid FLV live URL', NetworkFailureKind.PARSE);
      }
    } catch (err) {
      return NetworkPlaybackResult.failure('Invalid FLV live URL', NetworkFailureKind.PARSE);
    }
    if (parsed.protocol !== 'https:') {
      return NetworkPlaybackResult.failure('FLV live source requires HTTPS', NetworkFailureKind.FORBIDDEN, 5411012);
    }
    const stopping: Promise<void> = NetworkPlayback.stopProxy();
    const generation: number = NetworkPlayback.generation;
    await stopping;
    const active = (): boolean => generation === NetworkPlayback.generation && isCurrent() &&
      consent.isCurrent(epoch) && lock.foregroundSession() === session;
    const spec: MediaSpec = MediaSpec.url(target, parsed.hostname, undefined, StreamHint.HTTP_FLV_LIVE);
    spec.stableKey = 'flv-live:' + util.generateRandomUUID(false);
    const request: PlaybackLaunchRequest = new PlaybackLaunchRequest();
    request.liveItem = new MediaItem(spec.stableKey, spec.title, spec);
    request.canStart = active;
    const routed: boolean = await LibraryPlayback.routeInWindow(context, request, { 'from': 'network' }, active, origin);
    return routed ? NetworkPlaybackResult.success() : NetworkPlaybackResult.failure('Could not open PlayerPage',
      active() ? NetworkFailureKind.NETWORK : NetworkFailureKind.CANCELLED);
  }

  static async playWebDav(context: UIContext, server: WebDavServerRecord, entry: RemoteEntry,
    isCurrent: () => boolean): Promise<NetworkPlaybackResult> {
    const origin = WindowPlaybackAdmission.routeOrigin(context);
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (epoch < 0 || session < 0 || !isCurrent()) {
      return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
    }
    if (entry.isDir) {
      return NetworkPlaybackResult.failure('请选择文件而不是目录', NetworkFailureKind.UNSUPPORTED);
    }
    if (!entry.playable) {
      return NetworkPlaybackResult.failure(entry.unsupportedReason.length > 0 ?
        entry.unsupportedReason : '暂不支持该文件格式', NetworkFailureKind.UNSUPPORTED);
    }
    const proxy: NetworkProxy = NetworkProxy.instance();
    const stopping: Promise<void> = NetworkPlayback.stopProxy();
    const generation: number = NetworkPlayback.generation;
    const active: () => boolean = (): boolean => generation === NetworkPlayback.generation && isCurrent() &&
      consent.isCurrent(epoch) && session >= 0 && lock.foregroundSession() === session;
    let file: WebDavRequest;
    let probe: HttpRangeInfo;
    let usesProxy: boolean;
    let mediaId: string | undefined;
    try {
      await stopping;
      if (!active()) {
        return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
      }
      file = await WebDavClient.authorize(server, entry.url, active);
      if (!active()) {
        return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
      }
      usesProxy = file.headers['Authorization'] !== undefined;
      mediaId = usesProxy ? NetworkPlayback.webDavMediaId(server.id, file.pathname) : undefined;
      probe = await WebDavClient.probe(file, active);
    } catch (err) {
      if (err instanceof NetworkFailure) {
        return NetworkPlaybackResult.failure(err.message, err.kind, err.statusCode);
      }
      return NetworkPlaybackResult.failure('无法读取 WebDAV 文件信息', NetworkFailureKind.NETWORK);
    }
    if (!active()) {
      return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
    }
    let playerUrl: string = file.url;
    if (usesProxy) {
      try {
        playerUrl = await proxy.start(file.url, file.headers, entry.name, probe, active);
      } catch (err) {
        if (err instanceof NetworkFailure) {
          return NetworkPlaybackResult.failure(err.message, err.kind, err.statusCode);
        }
        return NetworkPlaybackResult.failure('无法启动本地播放代理', NetworkFailureKind.PROXY);
      }
    }
    if (!active()) {
      if (usesProxy) {
        await proxy.stop(playerUrl);
      }
      return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
    }
    const params: Record<string, Object> = {
      'url': playerUrl,
      'title': entry.name,
      'directPlaybackId': generation,
      'networkConsentEpoch': epoch,
      'startPositionMs': 0
    };
    if (mediaId !== undefined) {
      params['networkMediaId'] = mediaId;
    }
    try {
      if (!await NetworkPlayback.openDirect(context, params, active, origin)) {
        if (usesProxy) {
          await proxy.stop(playerUrl);
        }
        return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
      }
      return NetworkPlaybackResult.success(probe.acceptRanges ? '' : '服务器未声明 Range 支持，精确拖动可能失败');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'push PlayerPage failed code=%{public}d', e.code);
      if (usesProxy) {
        await proxy.stop(playerUrl);
      }
      return NetworkPlaybackResult.failure('无法打开播放页');
    }
  }

  private static webDavMediaId(serverId: string, pathname: string): string {
    const path: string = pathname.replace(/%[0-9a-f]{2}/gi, (escape: string): string => {
      const char: string = String.fromCharCode(parseInt(escape.substring(1), 16));
      return /^[A-Za-z0-9._~-]$/.test(char) ? char : escape.toUpperCase();
    });
    const input: string = JSON.stringify([serverId, path]);
    const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: new util.TextEncoder().encodeInto(input) });
    const bytes: Uint8Array = digest.digestSync().data;
    let id: string = 'webdav:';
    for (let i = 0; i < bytes.length; i++) {
      id += bytes[i].toString(16).padStart(2, '0');
    }
    return id;
  }

  static async playDlna(context: UIContext, entry: RemoteEntry, isCurrent: () => boolean): Promise<NetworkPlaybackResult> {
    const origin = WindowPlaybackAdmission.routeOrigin(context);
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (entry.isDir) {
      return NetworkPlaybackResult.failure('请选择媒体文件而不是容器', NetworkFailureKind.UNSUPPORTED);
    }
    if (!entry.playable || entry.url.length === 0) {
      return NetworkPlaybackResult.failure(entry.unsupportedReason.length > 0 ?
        entry.unsupportedReason : '该条目没有可播放的 HTTP 资源', NetworkFailureKind.UNSUPPORTED);
    }
    const protocol: string = entry.protocolInfo.toLowerCase();
    if (protocol.length > 0 && protocol.indexOf('http-get') < 0 && protocol.indexOf('https-get') < 0) {
      return NetworkPlaybackResult.failure('该条目不是 HTTP 可拉流资源（协议不支持）', NetworkFailureKind.UNSUPPORTED);
    }
    const stopping: Promise<void> = NetworkPlayback.stopProxy();
    const generation: number = NetworkPlayback.generation;
    const active = (): boolean => generation === NetworkPlayback.generation && isCurrent() &&
      consent.isCurrent(epoch) && session >= 0 && lock.foregroundSession() === session;
    await stopping;
    if (!active()) {
      return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
    }
    const params: Record<string, Object> = {
      'url': entry.url,
      'title': entry.name,
      'directPlaybackId': generation,
      'networkConsentEpoch': epoch,
      'startPositionMs': 0
    };
    try {
      if (!await NetworkPlayback.openDirect(context, params, active, origin)) {
        return NetworkPlaybackResult.failure('播放请求已取消', NetworkFailureKind.CANCELLED);
      }
      return NetworkPlaybackResult.success('');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'push PlayerPage failed code=%{public}d', e.code);
      return NetworkPlaybackResult.failure('无法打开播放页');
    }
  }

  private static async openDirect(context: UIContext, params: Record<string, Object>, canStart: () => boolean,
    origin: () => boolean): Promise<boolean> {
    const admission: WindowPlaybackAdmission | undefined = WindowPlaybackAdmission.fromContext(context);
    const owner: WindowPlaybackOwner | undefined = await admission?.reserve(canStart, false, origin);
    if (admission === undefined || owner === undefined) {
      return false;
    }
    let submitted: boolean = false;
    try {
      if (!origin() || !admission.bindRoute(owner, params)) {
        return false;
      }
      await context.getRouter().pushUrl({ url: 'pages/PlayerPage', params: params });
      submitted = admission.isCurrent(owner);
      return submitted;
    } finally {
      if (!submitted) {
        admission.cancelReservation(owner);
      }
    }
  }

  /** Called when the network tab is torn down or a new source replaces the old one. */
  static async stopProxy(): Promise<void> {
    NetworkPlayback.generation++;
    await NetworkProxy.instance().stop();
  }
}
