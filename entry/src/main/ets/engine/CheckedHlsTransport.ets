import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { ByteRead, ByteReadError, ByteReadFailure } from '../core/player/SeekableByteSource';
import { httpHeader, parseHttpLength } from '../features/network/WebDavHttp';
import { requestWithConsent } from '../features/privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { HlsResource, HlsVodResourcePlan } from './HlsVodResourcePlan';

const KEY_BYTES: number = 16;
const SEGMENT_LIMIT: number = 2 * 1024 * 1024;
const PLAYLIST_LIMIT: number = 64 * 1024;
const CONNECT_MS: number = 8000;
const READ_MS: number = 15000;
const TRANSFER_MS: number = 30000;

type HlsHttpObject = 'playlist' | 'aes128-key' | 'mpegts';

export function supportsCheckedHlsTransport(): boolean {
  return deviceInfo.sdkApiVersion >= 23 && canIUse('SystemCapability.Communication.NetStack');
}

function now(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
}

export class CheckedHlsRead {
  private readonly deadline: number = now() + TRANSFER_MS;
  private failure: ByteReadFailure | undefined = undefined;
  private stop: (() => void) | undefined = undefined;

  private onCancel(stop: () => void): () => void {
    if (this.failure !== undefined) {
      stop();
      return (): void => {};
    }
    this.stop = stop;
    return (): void => {
      if (this.stop === stop) {
        this.stop = undefined;
      }
    };
  }

  cancel(failure: ByteReadFailure): void {
    if (this.failure !== undefined) {
      return;
    }
    this.failure = failure;
    const stop: (() => void) | undefined = this.stop;
    this.stop = undefined;
    try {
      stop?.();
    } catch (err) {
      // The read is invalidated even if the native handle has already closed.
    }
  }

  startTimer(current: () => boolean): number {
    return setTimeout((): void => this.cancel(ByteReadFailure.TIMEOUT), this.remainingTime(current));
  }

  remainingTime(current: () => boolean): number {
    if (!current()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    if (this.failure !== undefined) {
      throw new ByteReadError(this.failure);
    }
    const remaining: number = this.deadline - now();
    if (remaining <= 0) {
      throw new ByteReadError(ByteReadFailure.TIMEOUT);
    }
    return remaining;
  }

  async fetch(target: string, kind: HlsHttpObject, epoch: number, current: () => boolean): Promise<ArrayBuffer> {
    try {
      const remaining: number = this.remainingTime(current);
      const response: http.HttpResponse = await requestWithConsent(target, {
        method: http.RequestMethod.GET,
        header: { 'Accept-Encoding': 'identity' },
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        remoteValidation: 'system',
        maxRedirects: 0,
        usingProxy: false,
        usingCache: false,
        maxLimit: byteLimit(kind),
        connectTimeout: Math.min(CONNECT_MS, remaining),
        readTimeout: Math.min(READ_MS, remaining)
      }, epoch, (stop: () => void): (() => void) => this.onCancel(stop));
      this.remainingTime(current);
      const body: ArrayBuffer = requireFullBody(response, kind);
      this.remainingTime(current);
      return body;
    } catch (err) {
      this.remainingTime(current);
      if (err instanceof ByteReadError) {
        throw err;
      }
      const code: number = (err as BusinessError).code;
      if (code === 2300028) {
        throw new ByteReadError(ByteReadFailure.TIMEOUT);
      }
      if (code === 2300060) {
        throw new ByteReadError(ByteReadFailure.CERTIFICATE);
      }
      if (code === 2300047) {
        throw new ByteReadError(ByteReadFailure.ACCESS_DENIED);
      }
      throw new ByteReadError(ByteReadFailure.IO);
    }
  }
}

function byteLimit(kind: HlsHttpObject): number {
  if (kind === 'playlist') {
    return PLAYLIST_LIMIT;
  }
  return kind === 'aes128-key' ? KEY_BYTES : SEGMENT_LIMIT;
}

function acceptsMime(mime: string, kind: HlsHttpObject): boolean {
  if (kind === 'playlist') {
    return /^(?:application\/(?:vnd\.apple\.mpegurl|x-mpegurl)|audio\/(?:mpegurl|x-mpegurl))(?:[ \t]*;[ \t]*charset[ \t]*=[ \t]*(?:utf-8|"utf-8"))?$/i.test(mime);
  }
  return mime === (kind === 'aes128-key' ? 'application/octet-stream' : 'video/mp2t');
}

function requireFullBody(response: http.HttpResponse, kind: HlsHttpObject): ArrayBuffer {
  const status: number = response.responseCode;
  if (status === 401) {
    throw new ByteReadError(ByteReadFailure.AUTHENTICATION);
  }
  if (status === 403 || (status >= 300 && status < 400)) {
    throw new ByteReadError(ByteReadFailure.ACCESS_DENIED);
  }
  if (status === 404 || status === 410) {
    throw new ByteReadError(ByteReadFailure.NOT_FOUND);
  }
  if (status === 408 || status === 504) {
    throw new ByteReadError(ByteReadFailure.TIMEOUT);
  }
  if (status !== 200 || !(response.result instanceof ArrayBuffer)) {
    throw new ByteReadError(ByteReadFailure.IO);
  }
  const encoding: string = httpHeader(response.header, 'content-encoding').toLowerCase();
  const mime: string = httpHeader(response.header, 'content-type').toLowerCase();
  const length: number = parseHttpLength(httpHeader(response.header, 'content-length'));
  if ((encoding.length > 0 && encoding !== 'identity') ||
    httpHeader(response.header, 'transfer-encoding').length > 0 ||
    httpHeader(response.header, 'content-range').length > 0 ||
    !acceptsMime(mime, kind) || length <= 0 || length > byteLimit(kind) ||
    (kind === 'aes128-key' && length !== KEY_BYTES) ||
    response.result.byteLength !== length) {
    throw new ByteReadError(ByteReadFailure.IO);
  }
  const redirectCount: number | undefined = response.connectionExtraInfo?.redirectCount;
  if (redirectCount !== undefined && redirectCount !== 0) {
    throw new ByteReadError(ByteReadFailure.ACCESS_DENIED);
  }
  return response.result;
}

/** Bounded whole-object reads for the already admitted key and MPEG-TS IDs. */
export class CheckedHlsTransport {
  private readonly plan: HlsVodResourcePlan;
  private readonly epoch: number;
  private pending: CheckedHlsRead | undefined = undefined;
  private closed: boolean = false;

  constructor(plan: HlsVodResourcePlan, epoch: number) {
    this.plan = plan;
    this.epoch = epoch;
  }

  read(id: string): ByteRead {
    if (!this.isCurrent() || this.pending !== undefined || !supportsCheckedHlsTransport()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    const resource: HlsResource | undefined = this.plan.lookup(id);
    if (resource === undefined || (resource.kind !== 'aes128-key' && resource.kind !== 'mpegts')) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    const pending: CheckedHlsRead = new CheckedHlsRead();
    this.pending = pending;
    return new ByteRead(this.fetch(resource, pending), (): void => pending.cancel(ByteReadFailure.UNAVAILABLE));
  }

  close(): void {
    this.closed = true;
    this.pending?.cancel(ByteReadFailure.UNAVAILABLE);
  }

  private isCurrent(): boolean {
    return !this.closed && this.plan.isCurrent() && PrivacyConsentService.instance().isCurrent(this.epoch);
  }

  private async fetch(resource: HlsResource, pending: CheckedHlsRead): Promise<ArrayBuffer> {
    const current = (): boolean => this.isCurrent() && this.pending === pending;
    const unsubscribe: () => void = this.plan.onCancel((): void => pending.cancel(ByteReadFailure.UNAVAILABLE));
    let timer: number = -1;
    try {
      timer = pending.startTimer(current);
      const kind: HlsHttpObject = resource.kind === 'aes128-key' ? 'aes128-key' : 'mpegts';
      const body: ArrayBuffer = await pending.fetch(resource.target, kind, this.epoch, current);
      pending.remainingTime(current);
      return body;
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
      unsubscribe();
      if (this.pending === pending) {
        this.pending = undefined;
      }
    }
  }
}
