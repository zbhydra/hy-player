import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { DownloadErrorKey, DownloadFailure } from './DownloadTypes';

export const RANGE_CHUNK_BYTES: number = 4 * 1024 * 1024;
const READ_IDLE_MS: number = 30000;
const READ_LIMIT_MS: number = 30 * 60 * 1000;
const FINISH_WAIT_MS: number = 3000;

export class DownloadResponse {
  status: number = 0;
  headers: Record<string, string> = {};
  bytes: number = 0;
}

export class DownloadRange {
  total: number = 0;
  etag: string = '';
}

export function strongEtag(value: string): boolean {
  return value.length <= 256 && /^"[\x21\x23-\x7e]*"$/.test(value);
}

function byteCount(value: string): number {
  if (!/^\d+$/.test(value)) {
    return -1;
  }
  const count: number = Number(value);
  return Number.isSafeInteger(count) ? count : -1;
}

export function responseLength(headers: Record<string, string>): number {
  return headers['content-length'] === undefined ? 0 : byteCount(headers['content-length']);
}

function rangeBounds(headers: Record<string, string>): RegExpExecArray | null {
  return /^bytes (\d+)-(\d+)\/(\d+)$/.exec(headers['content-range'] ?? '');
}

export function isIdentityResponse(headers: Record<string, string>): boolean {
  const encoding: string = headers['content-encoding'] ?? '';
  return encoding.length === 0 || encoding.toLowerCase() === 'identity';
}

export function responseRange(response: DownloadResponse, base: number, endRequested: number,
  etag: string, previousTotal: number): DownloadRange | undefined {
  const headers: Record<string, string> = response.headers;
  const type: string = (headers['content-type'] ?? '').toLowerCase();
  const match: RegExpExecArray | null = rangeBounds(headers);
  if (response.status !== 206 || endRequested < base || match === null ||
    !isIdentityResponse(headers) || type.startsWith('multipart/byteranges')) {
    return undefined;
  }
  const start: number = byteCount(match[1]);
  const end: number = byteCount(match[2]);
  const total: number = byteCount(match[3]);
  const length: number = responseLength(headers);
  const expected: number = end - start + 1;
  const validator: string = headers['etag'] ?? '';
  if (start !== base || total <= start || end !== Math.min(endRequested, total - 1) ||
    (previousTotal > 0 && previousTotal !== total) || response.bytes !== expected ||
    (headers['content-length'] !== undefined && length !== expected) || !strongEtag(validator) ||
    (etag.length > 0 && etag !== validator)) {
    return undefined;
  }
  const range: DownloadRange = new DownloadRange();
  range.total = total;
  range.etag = validator;
  return range;
}

/** NetworkKit can deliver the status after dataEnd. Write to a separate file until the response is verified. */
export class DownloadStream {
  private request: http.HttpRequest | undefined = undefined;
  private file: fs.File | undefined = undefined;
  private stopped: boolean = false;
  private stopKey: string = '';
  private abort: (status: number) => void = (): void => {};
  private timer: number = -1;
  private lastDataAt: number = 0;
  private received: number = 0;
  private reportedTotal: number = 0;
  private headers: Record<string, string> = {};

  async receive(url: string, path: string, header: Record<string, string>,
    onProgress: (bytes: number, total: number, ranged: boolean) => void): Promise<DownloadResponse> {
    try {
      this.file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    } catch (err) {
      throw new DownloadFailure(DownloadErrorKey.FILE);
    }
    try {
      const request: http.HttpRequest = http.createHttp();
      this.request = request;
      request.on('headersReceive', (raw: Object): void => {
        const values: Record<string, Object> = raw as Record<string, Object>;
        const keys: string[] = Object.keys(values);
        for (let i = 0; i < keys.length; i++) {
          const value: Object = values[keys[i]];
          if (typeof value === 'string') {
            this.headers[keys[i].toLowerCase()] = (value as string).trim();
          }
        }
      });
      request.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo): void => {
        if (info.totalSize > 0) {
          this.reportedTotal = info.totalSize;
        }
      });
      request.on('dataReceive', (data: ArrayBuffer): void => {
        const file: fs.File | undefined = this.file;
        if (this.stopped || file === undefined) {
          return;
        }
        try {
          const written: number = fs.writeSync(file.fd, data);
          if (written !== data.byteLength) {
            this.stop(DownloadErrorKey.FILE);
            return;
          }
          this.received += written;
          this.lastDataAt = Date.now();
          this.resetIdleTimer();
          const bounds: RegExpExecArray | null = rangeBounds(this.headers);
          const total: number = bounds === null ? Math.max(responseLength(this.headers), this.reportedTotal) :
            byteCount(bounds[3]);
          onProgress(this.received, total, bounds !== null);
        } catch (err) {
          this.stop(DownloadErrorKey.FILE);
        }
      });
      const aborted: Promise<number> = new Promise<number>((resolve: (status: number) => void): void => {
        this.abort = resolve;
      });
      const ended: Promise<number> = new Promise<number>((resolve: (status: number) => void): void => {
        request.on('dataEnd', (): void => resolve(0));
      });
      this.resetIdleTimer();
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: header,
        connectTimeout: 15000,
        readTimeout: READ_LIMIT_MS,
        usingProxy: false,
        usingCache: false,
        maxRedirects: 0
      };
      const status: number = await Promise.race([request.requestInStream(url, options), aborted]);
      this.checkStopped();
      if (status === 200 || status === 206) {
        await Promise.race([ended, aborted]);
        await this.drainBody();
        this.checkStopped();
        const file: fs.File | undefined = this.file;
        if (file === undefined) {
          throw new DownloadFailure(DownloadErrorKey.FILE);
        }
        try {
          fs.fsyncSync(file.fd);
          fs.closeSync(file);
          this.file = undefined;
        } catch (err) {
          throw new DownloadFailure(DownloadErrorKey.FILE);
        }
      }
      const result: DownloadResponse = new DownloadResponse();
      result.status = status;
      result.headers = this.headers;
      result.bytes = this.received;
      return result;
    } finally {
      this.stop();
    }
  }

  stop(key: string = DownloadErrorKey.INTERRUPTED): void {
    if (this.stopped) {
      return;
    }
    this.stopped = true;
    this.stopKey = key;
    clearTimeout(this.timer);
    try {
      this.request?.destroy();
    } catch (err) {
      // Late native events are ignored once stopped is set.
    }
    const file: fs.File | undefined = this.file;
    this.file = undefined;
    try {
      if (file !== undefined) {
        fs.closeSync(file);
      }
    } catch (err) {
      this.stopKey = DownloadErrorKey.FILE;
    }
    this.abort(0);
  }

  private checkStopped(): void {
    if (this.stopped) {
      throw new DownloadFailure(this.stopKey);
    }
  }

  private resetIdleTimer(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout((): void => this.stop(DownloadErrorKey.NETWORK), READ_IDLE_MS);
  }

  private async drainBody(): Promise<void> {
    const started: number = Date.now();
    // Final dataReceive callbacks can reach ArkTS after the native completion callback.
    while (!this.stopped && Date.now() - started < FINISH_WAIT_MS) {
      const expected: number = Math.max(responseLength(this.headers), this.reportedTotal);
      if ((expected > 0 && this.received >= expected) ||
        (expected === 0 && Date.now() - Math.max(started, this.lastDataAt) >= 250)) {
        return;
      }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 50);
      });
    }
  }
}
