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
  UNKNOWN = 'unknown', NONE = 'none', WIFI = 'wifi', CELLULAR = 'cellular',
  ETHERNET = 'ethernet', VPN = 'vpn', OTHER = 'other'
}
export enum DiagnosticOutcome {
  NOT_TESTED = 'notTested', NORMAL = 'normal', SLOW = 'slow', FAILED = 'failed', SKIPPED = 'skipped'
}
export enum DiagnosticIssue {
  DNS = 'dns', TIMEOUT = 'timeout', TLS = 'tls', PERMISSION = 'permission', CONNECT = 'connect',
  REDIRECT = 'redirect', AUTH = 'auth', FORBIDDEN = 'forbidden', NOT_FOUND = 'notFound',
  HEAD_UNSUPPORTED = 'headUnsupported', HTTP = 'http', UNAVAILABLE = 'unavailable', UNKNOWN = 'unknown'
}

export class DiagnosticNetwork {
  bearer: DiagnosticBearer = DiagnosticBearer.UNKNOWN;
  internet?: boolean; validated?: boolean; metered?: boolean; issue?: DiagnosticIssue; code?: number;
}
export class DiagnosticNetworkDetails { addresses: string[] = []; dns: string[] = []; }
export class DiagnosticHttpTimings { tcpConnectedMs?: number; tlsConnectedMs?: number; firstByteMs?: number; completeMs?: number; }
export class DiagnosticCheck {
  outcome: DiagnosticOutcome = DiagnosticOutcome.NOT_TESTED;
  issue?: DiagnosticIssue; durationMs?: number; status?: number; code?: number; timings?: DiagnosticHttpTimings;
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
    if (this.cancelled) { listener(); return (): void => {}; }
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  cancel(): void {
    this.cancelled = true;
    const list: (() => void)[] = Array.from(this.listeners);
    this.listeners.clear();
    list.forEach((l: () => void): void => { try { l(); } catch (_) {} });
  }
}

async function withDeadline<T>(parent: DiagnosticCancellation, limitMs: number,
  task: (cancel: DiagnosticCancellation) => Promise<T>): Promise<T> {
  if (parent.cancelled) { throw new DiagnosticEnded(); }
  const current: DiagnosticCancellation = new DiagnosticCancellation();
  let timer: number = 0;
  let unsubscribe: () => void = (): void => {};
  const deadline: Promise<T> = new Promise<T>((_resolve, reject): void => {
    timer = setTimeout((): void => reject(new DiagnosticTimedOut()), limitMs);
    unsubscribe = parent.onCancel((): void => reject(new DiagnosticEnded()));
  });
  try { return await Promise.race([deadline, task(current)]); }
  finally { unsubscribe(); clearTimeout(timer); current.cancel(); }
}

export function diagnosticUrl(value: string): url.URL | undefined {
  const text: string = value.trim();
  const authority: RegExpMatchArray | null = text.match(/^https:\/\/([^/?]+)/i);
  if (text.length > 8192 || authority === null || authority[1].indexOf('@') >= 0 ||
    /[\u0000-\u001f\u007f\\#]/.test(text)) { return undefined; }
  try {
    const target: url.URL = new url.URL(text);
    if (target.protocol === 'https:' && target.hostname.length > 0 &&
      target.username.length === 0 && target.password.length === 0) { return target; }
  } catch (_) {}
  return undefined;
}

const PLATFORM_ISSUES: Map<number, DiagnosticIssue> = new Map<number, DiagnosticIssue>([
  [201, DiagnosticIssue.PERMISSION], [801, DiagnosticIssue.UNAVAILABLE],
  [2300006, DiagnosticIssue.DNS], [1007900006, DiagnosticIssue.DNS],
  [2300007, DiagnosticIssue.CONNECT], [1007900007, DiagnosticIssue.CONNECT],
  [2300028, DiagnosticIssue.TIMEOUT], [1007900028, DiagnosticIssue.TIMEOUT],
  [2300047, DiagnosticIssue.REDIRECT], [1007900047, DiagnosticIssue.REDIRECT],
  [2300035, DiagnosticIssue.TLS], [2300058, DiagnosticIssue.TLS], [2300060, DiagnosticIssue.TLS], [2300077, DiagnosticIssue.TLS],
  [1007900035, DiagnosticIssue.TLS], [1007900058, DiagnosticIssue.TLS], [1007900060, DiagnosticIssue.TLS], [1007900077, DiagnosticIssue.TLS]
]);

function now(): number { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP); }
function usableTiming(v: number): number | undefined { return Number.isFinite(v) && v > 0 ? Math.round(v) : undefined; }
function diagnosticErrorCode(err: BusinessError): number | undefined { return Number.isSafeInteger(err.code) && err.code > 0 ? err.code : undefined; }
function platformIssue(code: number | undefined, fallback: DiagnosticIssue): DiagnosticIssue {
  return (code !== undefined ? PLATFORM_ISSUES.get(code) : undefined) ?? fallback;
}
function setFailure(check: DiagnosticCheck, issue: DiagnosticIssue, code?: number): void {
  check.outcome = DiagnosticOutcome.FAILED; check.issue = issue; check.code = code;
}

function timings(tcp: number, tls: number, first: number, complete: number): DiagnosticHttpTimings | undefined {
  const r: DiagnosticHttpTimings = new DiagnosticHttpTimings();
  r.tcpConnectedMs = usableTiming(tcp); r.tlsConnectedMs = usableTiming(tls);
  r.firstByteMs = usableTiming(first); r.completeMs = usableTiming(complete);
  return r.tcpConnectedMs === undefined && r.tlsConnectedMs === undefined &&
    r.firstByteMs === undefined && r.completeMs === undefined ? undefined : r;
}

function httpIssue(status: number): DiagnosticIssue {
  if (status >= 300 && status < 400) { return DiagnosticIssue.REDIRECT; }
  if (status === 401) { return DiagnosticIssue.AUTH; }
  if (status === 403) { return DiagnosticIssue.FORBIDDEN; }
  if (status === 404) { return DiagnosticIssue.NOT_FOUND; }
  return (status === 405 || status === 501) ? DiagnosticIssue.HEAD_UNSUPPORTED : DiagnosticIssue.HTTP;
}

function bearerOf(types: connection.NetBearType[]): DiagnosticBearer {
  if (types.indexOf(connection.NetBearType.BEARER_VPN) >= 0) { return DiagnosticBearer.VPN; }
  if (types.indexOf(connection.NetBearType.BEARER_WIFI) >= 0) { return DiagnosticBearer.WIFI; }
  if (types.indexOf(connection.NetBearType.BEARER_CELLULAR) >= 0) { return DiagnosticBearer.CELLULAR; }
  return types.indexOf(connection.NetBearType.BEARER_ETHERNET) >= 0 ? DiagnosticBearer.ETHERNET : DiagnosticBearer.OTHER;
}

class HeadResponse {
  status: number; timings?: DiagnosticHttpTimings;
  constructor(status: number, timings?: DiagnosticHttpTimings) { this.status = status; this.timings = timings; }
}

export class NetworkDiagnostics {
  static async readNetwork(cancel: DiagnosticCancellation): Promise<DiagnosticNetwork> {
    const result: DiagnosticNetwork = new DiagnosticNetwork();
    try {
      return await withDeadline(cancel, NETWORK_INFO_TIMEOUT_MS, async (active: DiagnosticCancellation): Promise<DiagnosticNetwork> => {
        const handle: connection.NetHandle = await connection.getDefaultNet();
        if (active.cancelled) { throw new DiagnosticEnded(); }
        if (handle.netId === 0) { result.bearer = DiagnosticBearer.NONE; return result; }
        const caps: connection.NetCapabilities = await connection.getNetCapabilities(handle);
        if (active.cancelled) { throw new DiagnosticEnded(); }
        if ((await connection.getDefaultNet()).netId !== handle.netId || active.cancelled) { return result; }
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
      if (err instanceof DiagnosticTimedOut) { result.issue = DiagnosticIssue.TIMEOUT; }
      else if (!(err instanceof DiagnosticEnded)) {
        const code: number | undefined = diagnosticErrorCode(err as BusinessError);
        result.issue = platformIssue(code, DiagnosticIssue.UNKNOWN); result.code = code;
      }
      return result;
    }
  }

  static async readNetworkDetails(cancel: DiagnosticCancellation): Promise<DiagnosticNetworkDetails | undefined> {
    return await withDeadline(cancel, NETWORK_INFO_TIMEOUT_MS, async (active: DiagnosticCancellation): Promise<DiagnosticNetworkDetails | undefined> => {
      const handle: connection.NetHandle = await connection.getDefaultNet();
      if (handle.netId === 0 || active.cancelled) { return undefined; }
      const info: connection.ConnectionProperties = await connection.getConnectionProperties(handle);
      if (active.cancelled || (await connection.getDefaultNet()).netId !== handle.netId || active.cancelled) { return undefined; }
      const r: DiagnosticNetworkDetails = new DiagnosticNetworkDetails();
      r.addresses = info.linkAddresses.slice(0, MAX_ADDRESS_COUNT).map((l: connection.LinkAddress): string => l.address.address);
      r.dns = info.dnses.slice(0, MAX_ADDRESS_COUNT).map((item: connection.NetAddress): string => item.address);
      return r;
    });
  }

  static async run(source: string, cancel: DiagnosticCancellation): Promise<NetworkDiagnosticReport | undefined> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const target: url.URL | undefined = diagnosticUrl(source);
    if (epoch < 0 || target === undefined || cancel.cancelled) { return undefined; }
    const unsubscribe: () => void = consent.onRevoked((): void => cancel.cancel());
    try {
      const report: NetworkDiagnosticReport = new NetworkDiagnosticReport();
      report.network = await NetworkDiagnostics.readNetwork(cancel);
      if (!consent.isCurrent(epoch) || cancel.cancelled) { return undefined; }
      if (report.network.bearer !== DiagnosticBearer.NONE) {
        report.dns = await NetworkDiagnostics.resolve(target.hostname, cancel);
        if (!consent.isCurrent(epoch) || cancel.cancelled) { return undefined; }
        report.head = await NetworkDiagnostics.head(target.href, epoch, cancel);
      }
      return consent.isCurrent(epoch) && !cancel.cancelled ? report : undefined;
    } finally { unsubscribe(); }
  }

  private static async resolve(host: string, cancel: DiagnosticCancellation): Promise<DiagnosticCheck> {
    const r: DiagnosticCheck = new DiagnosticCheck();
    if (host.indexOf(':') >= 0 || /^\d+\.\d+\.\d+\.\d+$/.test(host)) { r.outcome = DiagnosticOutcome.SKIPPED; return r; }
    const started: number = now();
    try {
      const addrs: connection.NetAddress[] = await withDeadline(cancel, DNS_TIMEOUT_MS,
        (): Promise<connection.NetAddress[]> => connection.getAddressesByName(host));
      r.durationMs = Math.max(0, now() - started);
      if (addrs.length === 0) { setFailure(r, DiagnosticIssue.DNS); }
      else { r.outcome = r.durationMs >= DNS_SLOW_MS ? DiagnosticOutcome.SLOW : DiagnosticOutcome.NORMAL; }
    } catch (err) {
      r.durationMs = Math.max(0, now() - started);
      const code: number | undefined = diagnosticErrorCode(err as BusinessError);
      setFailure(r, err instanceof DiagnosticTimedOut ? DiagnosticIssue.TIMEOUT : platformIssue(code, DiagnosticIssue.DNS), code);
    }
    return r;
  }

  private static async head(target: string, epoch: number, cancel: DiagnosticCancellation): Promise<DiagnosticCheck> {
    const r: DiagnosticCheck = new DiagnosticCheck();
    if (deviceInfo.sdkApiVersion < 23 && !canIUse('SystemCapability.Collaboration.RemoteCommunication')) {
      setFailure(r, DiagnosticIssue.UNAVAILABLE); return r;
    }
    const started: number = now();
    try {
      const res: HeadResponse = await withDeadline(cancel, HEAD_TIMEOUT_MS, (active: DiagnosticCancellation): Promise<HeadResponse> =>
        deviceInfo.sdkApiVersion >= 23 ? NetworkDiagnostics.headNetStack(target, epoch, active) : NetworkDiagnostics.headRcp(target, active));
      r.durationMs = Math.max(0, now() - started); r.timings = res.timings;
      if (!Number.isInteger(res.status) || res.status < 100 || res.status > 599) { setFailure(r, DiagnosticIssue.UNKNOWN); }
      else {
        r.status = res.status;
        if (res.status >= 200 && res.status < 300) { r.outcome = r.durationMs >= HEAD_SLOW_MS ? DiagnosticOutcome.SLOW : DiagnosticOutcome.NORMAL; }
        else { setFailure(r, httpIssue(res.status)); }
      }
    } catch (err) {
      r.durationMs = Math.max(0, now() - started);
      const code: number | undefined = diagnosticErrorCode(err as BusinessError);
      setFailure(r, err instanceof DiagnosticTimedOut ? DiagnosticIssue.TIMEOUT : platformIssue(code, DiagnosticIssue.UNKNOWN), code);
    }
    return r;
  }

  private static async headNetStack(target: string, epoch: number, cancel: DiagnosticCancellation): Promise<HeadResponse> {
    const res: http.HttpResponse = await requestWithConsent(target, {
      method: http.RequestMethod.HEAD, expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false, usingProxy: false, maxRedirects: 0, maxLimit: MAX_HEAD_BYTES,
      connectTimeout: HEAD_CONNECT_TIMEOUT_MS, readTimeout: HEAD_TIMEOUT_MS
    }, epoch, (l: () => void): (() => void) => cancel.onCancel(l));
    const t: http.PerformanceTiming | undefined = res.performanceTiming;
    return new HeadResponse(res.responseCode as number, t === undefined ? undefined :
      timings(t.tcpTiming, t.tlsTiming, t.firstReceiveTiming, t.totalFinishTiming));
  }

  private static async headRcp(target: string, cancel: DiagnosticCancellation): Promise<HeadResponse> {
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: {
        proxy: 'no-proxy',
        transfer: { autoRedirect: false, timeout: { connectMs: HEAD_CONNECT_TIMEOUT_MS, transferMs: HEAD_TIMEOUT_MS } },
        tracing: { httpEventsHandler: { onDataReceive: (_data: ArrayBuffer): number => 0 } }
      }
    });
    let closed: boolean = false;
    const close = (): void => { if (!closed) { closed = true; try { session.close(); } catch (_) {} } };
    const unsubscribe: () => void = cancel.onCancel(close);
    try {
      const res: rcp.Response = await session.fetch(new rcp.Request(target, 'HEAD'));
      const i: rcp.TimeInfo | undefined = res.timeInfo;
      return new HeadResponse(res.statusCode, i === undefined ? undefined :
        timings(i.connectTimeMs, i.tlsHandshakeTimeMs, i.startTransferTimeMs, i.totalTimeMs));
    } finally { unsubscribe(); close(); }
  }
}
