import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { url } from '@kit.ArkTS';
import { connection, http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';

const NETWORK_INFO_TIMEOUT_MS: number = 1000;
const DNS_TIMEOUT_MS: number = 3500;
const HEAD_TIMEOUT_MS: number = 5000;
const HEAD_CONNECT_TIMEOUT_MS: number = 3000;
const DNS_SLOW_MS: number = 1000;
const HEAD_SLOW_MS: number = 2000;
const MAX_HEAD_BYTES: number = 8192;
const MAX_ADDRESS_COUNT: number = 8;

export enum DiagnosticBearer {
  UNKNOWN = 'unknown',
  NONE = 'none',
  WIFI = 'wifi',
  CELLULAR = 'cellular',
  ETHERNET = 'ethernet',
  VPN = 'vpn',
  OTHER = 'other'
}

export enum DiagnosticOutcome {
  NOT_TESTED = 'notTested',
  NORMAL = 'normal',
  SLOW = 'slow',
  FAILED = 'failed',
  SKIPPED = 'skipped'
}

export enum DiagnosticIssue {
  DNS = 'dns',
  TIMEOUT = 'timeout',
  TLS = 'tls',
  PERMISSION = 'permission',
  CONNECT = 'connect',
  REDIRECT = 'redirect',
  AUTH = 'auth',
  FORBIDDEN = 'forbidden',
  NOT_FOUND = 'notFound',
  HEAD_UNSUPPORTED = 'headUnsupported',
  HTTP = 'http',
  UNAVAILABLE = 'unavailable',
  UNKNOWN = 'unknown'
}

export class DiagnosticNetwork {
  bearer: DiagnosticBearer = DiagnosticBearer.UNKNOWN;
  internet?: boolean;
  validated?: boolean;
  metered?: boolean;
  issue?: DiagnosticIssue;
  code?: number;
}

export class DiagnosticNetworkDetails {
  addresses: string[] = [];
  dns: string[] = [];
}

export class DiagnosticHttpTimings {
  tcpConnectedMs?: number;
  tlsConnectedMs?: number;
  firstByteMs?: number;
  completeMs?: number;
}

export class DiagnosticCheck {
  outcome: DiagnosticOutcome = DiagnosticOutcome.NOT_TESTED;
  issue?: DiagnosticIssue;
  durationMs?: number;
  status?: number;
  code?: number;
  timings?: DiagnosticHttpTimings;
}

export class NetworkDiagnosticReport {
  schemaVersion: number = 1;
  network: DiagnosticNetwork = new DiagnosticNetwork();
  dns: DiagnosticCheck = new DiagnosticCheck();
  head: DiagnosticCheck = new DiagnosticCheck();
}

class DiagnosticEnded extends Error {}
class DiagnosticTimedOut extends Error {}

export class DiagnosticCancellation {
  cancelled: boolean = false;
  private listeners: Set<() => void> = new Set<() => void>();

  onCancel(listener: () => void): () => void {
    if (this.cancelled) {
      listener();
      return (): void => {};
    }
    this.listeners.add(listener);
    return (): void => {
      this.listeners.delete(listener);
    };
  }

  cancel(): void {
    this.cancelled = true;
    const listeners: (() => void)[] = Array.from(this.listeners);
    this.listeners.clear();
    listeners.forEach((listener: () => void): void => {
      try {
        listener();
      } catch (_) {
      }
    });
  }
}

// Pending DNS and connection metadata calls have no SDK cancellation handle.
// The deadline releases their caller and prevents any later stage from starting.
async function withDeadline<T>(parent: DiagnosticCancellation, limitMs: number,
  task: (cancel: DiagnosticCancellation) => Promise<T>): Promise<T> {
  if (parent.cancelled) {
    throw new DiagnosticEnded();
  }
  const current: DiagnosticCancellation = new DiagnosticCancellation();
  let timer: number = 0;
  let unsubscribe: () => void = (): void => {};
  const deadline: Promise<T> = new Promise<T>((_resolve, reject): void => {
    timer = setTimeout((): void => reject(new DiagnosticTimedOut()), limitMs);
    unsubscribe = parent.onCancel((): void => reject(new DiagnosticEnded()));
  });
  try {
    return await Promise.race([deadline, task(current)]);
  } finally {
    unsubscribe();
    clearTimeout(timer);
    current.cancel();
  }
}

export function diagnosticUrl(value: string): url.URL | undefined {
  const text: string = value.trim();
  const authority: RegExpMatchArray | null = text.match(/^https:\/\/([^/?]+)/i);
  if (text.length > 8192 || authority === null || authority[1].indexOf('@') >= 0 ||
    /[\u0000-\u001f\u007f\\#]/.test(text)) {
    return undefined;
  }
  try {
    const target: url.URL = new url.URL(text);
    if (target.protocol === 'https:' && target.hostname.length > 0 &&
      target.username.length === 0 && target.password.length === 0) {
      return target;
    }
  } catch (_) {
  }
  return undefined;
}

function now(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
}

function usableTiming(value: number): number | undefined {
  return Number.isFinite(value) && value > 0 ? Math.round(value) : undefined;
}

function timings(tcp: number, tls: number, first: number, complete: number): DiagnosticHttpTimings | undefined {
  const result: DiagnosticHttpTimings = new DiagnosticHttpTimings();
  result.tcpConnectedMs = usableTiming(tcp);
  result.tlsConnectedMs = usableTiming(tls);
  result.firstByteMs = usableTiming(first);
  result.completeMs = usableTiming(complete);
  if (result.tcpConnectedMs === undefined && result.tlsConnectedMs === undefined &&
    result.firstByteMs === undefined && result.completeMs === undefined) {
    return undefined;
  }
  return result;
}

function setFailure(check: DiagnosticCheck, issue: DiagnosticIssue, code?: number): void {
  check.outcome = DiagnosticOutcome.FAILED;
  check.issue = issue;
  check.code = code;
}

function diagnosticErrorCode(error: BusinessError): number | undefined {
  return Number.isSafeInteger(error.code) && error.code > 0 ? error.code : undefined;
}

function platformIssue(code: number | undefined, fallback: DiagnosticIssue): DiagnosticIssue {
  switch (code) {
    case 201:
      return DiagnosticIssue.PERMISSION;
    case 801:
      return DiagnosticIssue.UNAVAILABLE;
    case 2300006:
    case 1007900006:
      return DiagnosticIssue.DNS;
    case 2300007:
    case 1007900007:
      return DiagnosticIssue.CONNECT;
    case 2300028:
    case 1007900028:
      return DiagnosticIssue.TIMEOUT;
    case 2300047:
    case 1007900047:
      return DiagnosticIssue.REDIRECT;
    case 2300035:
    case 2300058:
    case 2300060:
    case 2300077:
    case 1007900035:
    case 1007900058:
    case 1007900060:
    case 1007900077:
      return DiagnosticIssue.TLS;
    default:
      return fallback;
  }
}

function httpIssue(status: number): DiagnosticIssue {
  if (status >= 300 && status < 400) {
    return DiagnosticIssue.REDIRECT;
  }
  switch (status) {
    case 401:
      return DiagnosticIssue.AUTH;
    case 403:
      return DiagnosticIssue.FORBIDDEN;
    case 404:
      return DiagnosticIssue.NOT_FOUND;
    case 405:
    case 501:
      return DiagnosticIssue.HEAD_UNSUPPORTED;
    default:
      return DiagnosticIssue.HTTP;
  }
}

function bearerOf(types: connection.NetBearType[]): DiagnosticBearer {
  if (types.indexOf(connection.NetBearType.BEARER_VPN) >= 0) {
    return DiagnosticBearer.VPN;
  }
  if (types.indexOf(connection.NetBearType.BEARER_WIFI) >= 0) {
    return DiagnosticBearer.WIFI;
  }
  if (types.indexOf(connection.NetBearType.BEARER_CELLULAR) >= 0) {
    return DiagnosticBearer.CELLULAR;
  }
  if (types.indexOf(connection.NetBearType.BEARER_ETHERNET) >= 0) {
    return DiagnosticBearer.ETHERNET;
  }
  return DiagnosticBearer.OTHER;
}

class HeadResponse {
  status: number;
  timings?: DiagnosticHttpTimings;

  constructor(status: number, timings?: DiagnosticHttpTimings) {
    this.status = status;
    this.timings = timings;
  }
}

export class NetworkDiagnostics {
  static async readNetwork(cancel: DiagnosticCancellation): Promise<DiagnosticNetwork> {
    const result: DiagnosticNetwork = new DiagnosticNetwork();
    try {
      return await withDeadline(cancel, NETWORK_INFO_TIMEOUT_MS,
        async (active: DiagnosticCancellation): Promise<DiagnosticNetwork> => {
          const handle: connection.NetHandle = await connection.getDefaultNet();
          if (active.cancelled) {
            throw new DiagnosticEnded();
          }
          if (handle.netId === 0) {
            result.bearer = DiagnosticBearer.NONE;
            return result;
          }
          const caps: connection.NetCapabilities = await connection.getNetCapabilities(handle);
          if (active.cancelled) {
            throw new DiagnosticEnded();
          }
          const current: connection.NetHandle = await connection.getDefaultNet();
          if (active.cancelled || current.netId !== handle.netId) {
            return result;
          }
          result.bearer = bearerOf(caps.bearerTypes);
          if (caps.networkCap !== undefined) {
            result.internet = caps.networkCap.indexOf(connection.NetCap.NET_CAPABILITY_INTERNET) >= 0;
            if (caps.networkCap.indexOf(connection.NetCap.NET_CAPABILITY_CHECKING_CONNECTIVITY) < 0) {
              result.validated = caps.networkCap.indexOf(connection.NetCap.NET_CAPABILITY_VALIDATED) >= 0;
            }
            result.metered = caps.networkCap.indexOf(connection.NetCap.NET_CAPABILITY_NOT_METERED) < 0;
          }
          return result;
        });
    } catch (err) {
      if (err instanceof DiagnosticTimedOut) {
        result.issue = DiagnosticIssue.TIMEOUT;
      } else if (!(err instanceof DiagnosticEnded)) {
        const code: number | undefined = diagnosticErrorCode(err as BusinessError);
        result.issue = platformIssue(code, DiagnosticIssue.UNKNOWN);
        result.code = code;
      }
      return result;
    }
  }

  static async readNetworkDetails(cancel: DiagnosticCancellation): Promise<DiagnosticNetworkDetails | undefined> {
    return await withDeadline(cancel, NETWORK_INFO_TIMEOUT_MS,
      async (active: DiagnosticCancellation): Promise<DiagnosticNetworkDetails | undefined> => {
        const handle: connection.NetHandle = await connection.getDefaultNet();
        if (handle.netId === 0 || active.cancelled) {
          return undefined;
        }
        const info: connection.ConnectionProperties = await connection.getConnectionProperties(handle);
        if (active.cancelled) {
          return undefined;
        }
        const current: connection.NetHandle = await connection.getDefaultNet();
        if (active.cancelled || current.netId !== handle.netId) {
          return undefined;
        }
        const result: DiagnosticNetworkDetails = new DiagnosticNetworkDetails();
        result.addresses = info.linkAddresses.slice(0, MAX_ADDRESS_COUNT)
          .map((link: connection.LinkAddress): string => link.address.address);
        result.dns = info.dnses.slice(0, MAX_ADDRESS_COUNT).map((item: connection.NetAddress): string => item.address);
        return result;
      });
  }

  static async run(source: string, cancel: DiagnosticCancellation): Promise<NetworkDiagnosticReport | undefined> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const target: url.URL | undefined = diagnosticUrl(source);
    if (epoch < 0 || target === undefined || cancel.cancelled) {
      return undefined;
    }
    const unsubscribe: () => void = consent.onRevoked((): void => cancel.cancel());
    try {
      const report: NetworkDiagnosticReport = new NetworkDiagnosticReport();
      report.network = await NetworkDiagnostics.readNetwork(cancel);
      if (!consent.isCurrent(epoch) || cancel.cancelled) {
        return undefined;
      }
      if (report.network.bearer !== DiagnosticBearer.NONE) {
        report.dns = await NetworkDiagnostics.resolve(target.hostname, cancel);
        if (!consent.isCurrent(epoch) || cancel.cancelled) {
          return undefined;
        }
        report.head = await NetworkDiagnostics.head(target.href, epoch, cancel);
      }
      return consent.isCurrent(epoch) && !cancel.cancelled ? report : undefined;
    } finally {
      unsubscribe();
    }
  }

  private static async resolve(host: string, cancel: DiagnosticCancellation): Promise<DiagnosticCheck> {
    const result: DiagnosticCheck = new DiagnosticCheck();
    if (host.indexOf(':') >= 0 || /^\d+\.\d+\.\d+\.\d+$/.test(host)) {
      result.outcome = DiagnosticOutcome.SKIPPED;
      return result;
    }
    const started: number = now();
    try {
      const addresses: connection.NetAddress[] = await withDeadline(cancel, DNS_TIMEOUT_MS,
        (): Promise<connection.NetAddress[]> => connection.getAddressesByName(host));
      result.durationMs = Math.max(0, now() - started);
      if (addresses.length === 0) {
        setFailure(result, DiagnosticIssue.DNS);
      } else {
        result.outcome = result.durationMs >= DNS_SLOW_MS ? DiagnosticOutcome.SLOW : DiagnosticOutcome.NORMAL;
      }
    } catch (err) {
      result.durationMs = Math.max(0, now() - started);
      const code: number | undefined = diagnosticErrorCode(err as BusinessError);
      setFailure(result, err instanceof DiagnosticTimedOut ? DiagnosticIssue.TIMEOUT :
        platformIssue(code, DiagnosticIssue.DNS), code);
    }
    return result;
  }

  private static async head(target: string, epoch: number, cancel: DiagnosticCancellation): Promise<DiagnosticCheck> {
    const result: DiagnosticCheck = new DiagnosticCheck();
    if (deviceInfo.sdkApiVersion < 23 && !canIUse('SystemCapability.Collaboration.RemoteCommunication')) {
      setFailure(result, DiagnosticIssue.UNAVAILABLE);
      return result;
    }
    const started: number = now();
    try {
      const response: HeadResponse = await withDeadline(cancel, HEAD_TIMEOUT_MS,
        (active: DiagnosticCancellation): Promise<HeadResponse> => deviceInfo.sdkApiVersion >= 23 ?
          NetworkDiagnostics.headNetStack(target, epoch, active) : NetworkDiagnostics.headRcp(target, active));
      result.durationMs = Math.max(0, now() - started);
      result.timings = response.timings;
      if (!Number.isInteger(response.status) || response.status < 100 || response.status > 599) {
        setFailure(result, DiagnosticIssue.UNKNOWN);
      } else {
        result.status = response.status;
        if (response.status >= 200 && response.status < 300) {
          result.outcome = result.durationMs >= HEAD_SLOW_MS ? DiagnosticOutcome.SLOW : DiagnosticOutcome.NORMAL;
        } else {
          setFailure(result, httpIssue(response.status));
        }
      }
    } catch (err) {
      result.durationMs = Math.max(0, now() - started);
      const code: number | undefined = diagnosticErrorCode(err as BusinessError);
      setFailure(result, err instanceof DiagnosticTimedOut ? DiagnosticIssue.TIMEOUT :
        platformIssue(code, DiagnosticIssue.UNKNOWN), code);
    }
    return result;
  }

  private static async headNetStack(target: string, epoch: number,
    cancel: DiagnosticCancellation): Promise<HeadResponse> {
    const response: http.HttpResponse = await requestWithConsent(target, {
      method: http.RequestMethod.HEAD,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false,
      usingProxy: false,
      maxRedirects: 0,
      maxLimit: MAX_HEAD_BYTES,
      connectTimeout: HEAD_CONNECT_TIMEOUT_MS,
      readTimeout: HEAD_TIMEOUT_MS
    }, epoch, (listener: () => void): (() => void) => cancel.onCancel(listener));
    const timing: http.PerformanceTiming | undefined = response.performanceTiming;
    return new HeadResponse(response.responseCode as number, timing === undefined ? undefined :
      timings(timing.tcpTiming, timing.tlsTiming, timing.firstReceiveTiming, timing.totalFinishTiming));
  }

  private static async headRcp(target: string, cancel: DiagnosticCancellation): Promise<HeadResponse> {
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: {
        proxy: 'no-proxy',
        transfer: {
          autoRedirect: false,
          timeout: { connectMs: HEAD_CONNECT_TIMEOUT_MS, transferMs: HEAD_TIMEOUT_MS }
        },
        tracing: { httpEventsHandler: { onDataReceive: (_data: ArrayBuffer): number => 0 } }
      }
    });
    let closed: boolean = false;
    const close = (): void => {
      if (!closed) {
        closed = true;
        try {
          session.close();
        } catch (_) {
        }
      }
    };
    const unsubscribe: () => void = cancel.onCancel(close);
    try {
      const response: rcp.Response = await session.fetch(new rcp.Request(target, 'HEAD'));
      const info: rcp.TimeInfo | undefined = response.timeInfo;
      return new HeadResponse(response.statusCode, info === undefined ? undefined :
        timings(info.connectTimeMs, info.tlsHandshakeTimeMs, info.startTransferTimeMs, info.totalTimeMs));
    } finally {
      unsubscribe();
      close();
    }
  }
}
