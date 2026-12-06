import { url } from '@kit.ArkTS';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { PlayerErrorStage } from '../core/player/PlayerTypes';
import { requestWithConsent } from '../features/privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { MediaResolveError } from './MediaSourceResolver';

const VERIFY_TIMEOUT_MS: number = 5000;
const CONNECT_TIMEOUT_MS: number = 3000;
const HEAD_LIMIT_BYTES: number = 8192;
const NETSTACK_REDIRECT_LIMIT: number = 2300047;

function originOf(value: string): string {
  const text: string = value.trim();
  const authority: RegExpMatchArray | null = text.match(/^https:\/\/([^/?#]+)/i);
  if (authority === null || authority[1].includes('@') || /[\x00-\x20\x7f\\]/.test(text)) {
    throw new MediaResolveError(401, PlayerErrorStage.OPEN, 'Invalid HTTPS media URL');
  }
  try {
    const parsed: url.URL = new url.URL(text);
    if (parsed.protocol === 'https:' && parsed.hostname.length > 0 &&
      parsed.username.length === 0 && parsed.password.length === 0) {
      return parsed.origin + '/';
    }
  } catch (_) {
  }
  throw new MediaResolveError(401, PlayerErrorStage.OPEN, 'Invalid HTTPS media URL');
}

function openErrorCode(code: number): number {
  switch (code) {
    case 2300060:
    case 1007900060:
      return 5411010;
    case 2300035:
    case 2300058:
    case 2300077:
    case 1007900035:
    case 1007900058:
    case 1007900077:
      return 5411009;
    case 2300006:
    case 1007900006:
      return 5411001;
    case 2300028:
    case 1007900028:
      return 5411002;
    case 201:
      return 5411005;
    case 801:
    case NETSTACK_REDIRECT_LIMIT:
    case 1007900047:
      return 5411011;
    default:
      return 5411003;
  }
}

/** Admission check for the origin of a native HTTPS source. AVPlayer opens its own connection afterwards. */
export class HttpsOriginVerification {
  private deadlineMs: number = 0;
  private active: (() => boolean) | undefined = undefined;
  private cancelled: boolean = false;
  private interrupt: (() => void) | undefined = undefined;
  private closeTransport: (() => void) | undefined = undefined;

  cancel(): void {
    this.cancelled = true;
    this.abortPending();
  }

  private abortPending(): void {
    this.interrupt?.();
    const close: (() => void) | undefined = this.closeTransport;
    this.closeTransport = undefined;
    try {
      close?.();
    } catch (_) {
    }
  }

  private onCancel(close: () => void): () => void {
    if (this.cancelled || systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) >= this.deadlineMs) {
      close();
      return (): void => {};
    }
    this.closeTransport = close;
    return (): void => {
      if (this.closeTransport === close) {
        this.closeTransport = undefined;
      }
    };
  }

  private requireRemainingMs(): number {
    const remaining: number = Math.floor(this.deadlineMs - systemDateTime.getUptime(systemDateTime.TimeType.STARTUP));
    if (!(remaining > 0)) {
      throw new MediaResolveError(5411002, PlayerErrorStage.OPEN, 'HTTPS origin verification timed out');
    }
    return remaining;
  }

  private isStillActive(): boolean {
    return !this.cancelled && this.active?.() === true;
  }

  canCommit(): boolean {
    if (!this.isStillActive()) {
      return false;
    }
    this.requireRemainingMs();
    return true;
  }

  async verify(target: string, epoch: number, isCurrent: () => boolean): Promise<boolean> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const active = (): boolean => isCurrent() && consent.isCurrent(epoch);
    if (this.cancelled || !active()) {
      return false;
    }
    this.deadlineMs = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) + VERIFY_TIMEOUT_MS;
    this.active = active;
    const origin: string = originOf(target);
    const interrupted: Promise<number> = new Promise<number>((resolve: (status: number) => void): void => {
      this.interrupt = (): void => resolve(0);
    });
    const timer: number = setTimeout((): void => this.abortPending(), this.requireRemainingMs());
    const unsubscribe: () => void = consent.onRevoked((): void => this.cancel());
    try {
      const headPromise: Promise<number> = this.head(origin, epoch);
      headPromise.catch((): void => {});
      const status: number = await Promise.race([interrupted, headPromise]);
      if (!this.canCommit()) {
        return false;
      }
      // The status comes from a response with system CA validation and redirection disabled.
      if (!Number.isInteger(status) || status < 200 || status > 599) {
        throw new MediaResolveError(5411011, PlayerErrorStage.OPEN, 'HTTPS origin did not return a final response');
      }
      return true;
    } catch (err) {
      if (!this.isStillActive()) {
        return false;
      }
      if (err instanceof MediaResolveError) {
        throw err;
      }
      const code: number = openErrorCode((err as BusinessError).code);
      throw new MediaResolveError(code, PlayerErrorStage.OPEN, 'HTTPS origin verification failed');
    } finally {
      clearTimeout(timer);
      unsubscribe();
      this.interrupt = undefined;
    }
  }

  private async head(origin: string, epoch: number): Promise<number> {
    if (!this.canCommit()) {
      return 0;
    }
    if (deviceInfo.sdkApiVersion >= 23) {
      try {
        const remaining: number = this.requireRemainingMs();
        const response: http.HttpResponse = await requestWithConsent(origin, {
          method: http.RequestMethod.HEAD,
          remoteValidation: 'system',
          maxRedirects: 0,
          usingProxy: false,
          usingCache: false,
          connectTimeout: Math.min(CONNECT_TIMEOUT_MS, remaining),
          readTimeout: remaining,
          maxLimit: HEAD_LIMIT_BYTES
        }, epoch, (close: () => void): (() => void) => this.onCancel(close));
        return this.canCommit() ? response.responseCode as number : 0;
      } catch (err) {
        if (!this.canCommit()) {
          return 0;
        }
        // NetStack can report a valid no-follow redirect as an error. Require an actual response from RCP.
        if ((err as BusinessError).code !== NETSTACK_REDIRECT_LIMIT) {
          throw err as Error;
        }
      }
    }
    if (!this.canCommit()) {
      return 0;
    }
    if (!canIUse('SystemCapability.Collaboration.RemoteCommunication')) {
      throw new MediaResolveError(5411011, PlayerErrorStage.OPEN, 'HTTPS origin verification is unavailable');
    }
    const session: rcp.Session = rcp.createSession();
    let closed: boolean = false;
    const close = (): void => {
      if (!closed) {
        closed = true;
        session.close();
      }
    };
    const unsubscribe: () => void = this.onCancel(close);
    try {
      if (!this.canCommit()) {
        return 0;
      }
      const request: rcp.Request = new rcp.Request(origin, 'HEAD');
      const remaining: number = this.requireRemainingMs();
      request.configuration = {
        proxy: 'no-proxy',
        security: { remoteValidation: 'system' },
        transfer: {
          autoRedirect: false,
          timeout: { connectMs: Math.min(CONNECT_TIMEOUT_MS, remaining), transferMs: remaining }
        },
        tracing: { httpEventsHandler: { onDataReceive: (_data: ArrayBuffer): number => 0 } }
      };
      const response: rcp.Response = await session.fetch(request);
      return this.canCommit() ? response.statusCode : 0;
    } finally {
      unsubscribe();
      close();
    }
  }
}
