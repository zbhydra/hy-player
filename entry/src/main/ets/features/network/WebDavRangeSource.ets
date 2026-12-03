import { BusinessError } from '@kit.BasicServicesKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { ByteRead, ByteReadError, ByteReadFailure, SeekableByteReader, SeekableByteSource } from
  '../../core/player/SeekableByteSource';
import { httpHeader, HttpContentRange, openWebDavSession, parseHttpContentRange, parseHttpLength,
  webDavRequestConfiguration } from './WebDavHttp';
import { HttpRangeInfo } from './NetworkTypes';

const RANGE_TIMEOUT: rcp.Timeout = { connectMs: 8000, inactivityMs: 15000, transferMs: 30000 };
const MAX_RANGE_BYTES: number = 512 * 1024;

function rangeFailure(status: number): ByteReadFailure {
  if (status === 200 || status === 416) {
    return ByteReadFailure.RANGE_UNSUPPORTED;
  }
  if (status === 401) {
    return ByteReadFailure.AUTHENTICATION;
  }
  if (status === 403 || (status >= 300 && status < 400)) {
    return ByteReadFailure.ACCESS_DENIED;
  }
  if (status === 404 || status === 410) {
    return ByteReadFailure.NOT_FOUND;
  }
  if (status === 408 || status === 504) {
    return ByteReadFailure.TIMEOUT;
  }
  return ByteReadFailure.IO;
}

function rangeLength(headers: rcp.ResponseHeaders, start: number, length: number, size: number): number {
  const contentRange: HttpContentRange | undefined = parseHttpContentRange(httpHeader(headers, 'content-range'));
  const contentLength: string = httpHeader(headers, 'content-length');
  const encoding: string = httpHeader(headers, 'content-encoding').toLowerCase();
  const contentType: string = httpHeader(headers, 'content-type').toLowerCase();
  if (contentRange === undefined || contentRange.start !== start || contentRange.end >= start + length ||
    contentRange.total !== size || (encoding.length > 0 && encoding !== 'identity') ||
    contentType.startsWith('multipart/byteranges')) {
    return -1;
  }
  const count: number = contentRange.end - contentRange.start + 1;
  return contentLength.length === 0 || parseHttpLength(contentLength) === count ? count : -1;
}

class WebDavRangeReader implements SeekableByteReader {
  private readonly source: WebDavRangeSource;
  private readonly releaseReader: () => void;
  private transport: rcp.Session | undefined = undefined;
  private closed: boolean = false;

  constructor(source: WebDavRangeSource, releaseReader: () => void) {
    this.source = source;
    this.releaseReader = releaseReader;
  }

  readAt(offset: number, length: number): ByteRead {
    const source: WebDavRangeSource = this.source;
    if (this.closed || !source.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(length) ||
      length <= 0 || length > MAX_RANGE_BYTES || length > source.size - offset) {
      throw new ByteReadError(ByteReadFailure.IO);
    }
    const transport: rcp.Session = this.transport ?? openWebDavSession(RANGE_TIMEOUT);
    this.transport = transport;
    const buffer: ArrayBuffer = new ArrayBuffer(length);
    const bytes: Uint8Array = new Uint8Array(buffer);
    let written: number = 0;
    let expected: number = length;
    let status: number = 0;
    let cancelled: boolean = false;
    let failure: ByteReadFailure | undefined = undefined;
    const current = (): boolean => !cancelled && !this.closed && source.isCurrent();
    const events: rcp.HttpEventsHandler = {
      onStatusCodeReceive: (code: number): void => {
        status = code;
        if (code >= 200 && code !== 206) {
          failure = rangeFailure(code);
        }
      },
      onHeaderReceive: (headers: rcp.ResponseHeaders): void => {
        if (status === 206) {
          expected = rangeLength(headers, offset, length, source.size);
          if (expected < 0) {
            failure = ByteReadFailure.RANGE_UNSUPPORTED;
          }
        }
      },
      onDataReceive: (data: ArrayBuffer): number => {
        if (!current() || failure !== undefined) {
          return 0;
        }
        if (data.byteLength > expected - written) {
          failure = ByteReadFailure.RANGE_UNSUPPORTED;
          return 0;
        }
        bytes.set(new Uint8Array(data), written);
        written += data.byteLength;
        return data.byteLength;
      }
    };
    const request: rcp.Request = source.request(offset, length, events);
    const result: Promise<ArrayBuffer> = transport.fetch(request).then((response: rcp.Response): ArrayBuffer => {
      if (!current()) {
        throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
      }
      if (failure !== undefined || response.statusCode !== 206) {
        throw new ByteReadError(failure ?? rangeFailure(response.statusCode));
      }
      const count: number = rangeLength(response.headers, offset, length, source.size);
      if (written === 0 && response.body !== undefined) {
        written = response.body.byteLength;
        if (written === count) {
          return response.body;
        }
      }
      if (count <= 0 || written !== count) {
        throw new ByteReadError(ByteReadFailure.RANGE_UNSUPPORTED);
      }
      return written === length ? buffer : buffer.slice(0, written);
    }).catch((err: Error): ArrayBuffer => {
      if (!current()) {
        throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
      }
      if (failure !== undefined) {
        throw new ByteReadError(failure);
      }
      if (err instanceof ByteReadError) {
        throw err;
      }
      const code: number = (err as BusinessError).code;
      if (code === 1007900028) {
        throw new ByteReadError(ByteReadFailure.TIMEOUT);
      }
      if (code === 1007900060) {
        throw new ByteReadError(ByteReadFailure.CERTIFICATE);
      }
      throw new ByteReadError(ByteReadFailure.IO);
    });
    return new ByteRead(result, (): void => {
      if (cancelled || this.closed) {
        return;
      }
      cancelled = true;
      try {
        transport.cancel(request);
      } catch (err) {
        // A completion can race with cancellation. The result is already invalidated.
      }
    });
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.releaseReader();
    const transport: rcp.Session | undefined = this.transport;
    this.transport = undefined;
    try {
      transport?.close();
    } catch (err) {
      // Session callbacks also check the reader's closed state.
    }
  }
}

export class WebDavRangeSource implements SeekableByteSource {
  readonly size: number;
  readonly contentType: string;
  private readonly url: string;
  private readonly authorization: string;
  private readonly active: () => boolean;
  private readonly onRead: () => void;
  private readonly readers: Set<WebDavRangeReader> = new Set<WebDavRangeReader>();
  private closed: boolean = false;

  constructor(url: string, authorization: string, metadata: HttpRangeInfo, active: () => boolean, onRead: () => void) {
    this.url = url;
    this.authorization = authorization;
    this.size = metadata.contentLength;
    this.contentType = metadata.contentType;
    this.active = active;
    this.onRead = onRead;
  }

  isCurrent(): boolean {
    return !this.closed && this.active();
  }

  open(): SeekableByteReader {
    if (!this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    const reader: WebDavRangeReader = new WebDavRangeReader(this, (): void => {
      this.readers.delete(reader);
    });
    this.readers.add(reader);
    return reader;
  }

  request(offset: number, length: number, events: rcp.HttpEventsHandler): rcp.Request {
    this.onRead();
    const headers: rcp.RequestHeaders = {
      'Authorization': this.authorization,
      'Accept-Encoding': 'identity',
      'Range': 'bytes=' + offset + '-' + (offset + length - 1)
    };
    const request: rcp.Request = new rcp.Request(this.url, 'GET', headers);
    request.configuration = webDavRequestConfiguration(RANGE_TIMEOUT, events);
    return request;
  }

  close(): void {
    this.closed = true;
    this.readers.forEach((reader: WebDavRangeReader): void => reader.close());
  }
}
