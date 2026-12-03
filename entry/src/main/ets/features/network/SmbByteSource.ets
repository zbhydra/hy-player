import { ByteRead, ByteReadError, ByteReadFailure, SeekableByteReader, SeekableByteSource } from
  '../../core/player/SeekableByteSource';

export interface SmbRequest<T> {
  readonly result: Promise<T>;
  cancel(): void;
}

export interface SmbConnection {
  readonly host: string;
  readonly share: string;
  readonly requireEncryption: boolean;
  readonly user: string;
  readonly domain: string;
  readonly password: string;
}

export interface SmbEntry {
  readonly name: string;
  readonly directory: boolean;
  readonly size: number;
}

export interface SmbListing {
  readonly entries: SmbEntry[];
  readonly truncated: boolean;
}

export interface SmbNativeFile {
  readonly size: number;
  readAt(offset: number, length: number): SmbRequest<ArrayBuffer>;
  close(): void;
}

export interface SmbTransport {
  listShares(connection: SmbConnection): SmbRequest<SmbListing>;
  listDirectory(connection: SmbConnection, path: string): SmbRequest<SmbListing>;
  stat(connection: SmbConnection, path: string): SmbRequest<SmbEntry>;
  openFile(connection: SmbConnection, path: string): SmbRequest<SmbNativeFile>;
}

export enum SmbErrorCode {
  OK = 0,
  INVALID_ARGUMENT = 1,
  UNAVAILABLE = 2,
  AUTHENTICATION = 3,
  ACCESS_DENIED = 4,
  NOT_FOUND = 5,
  TIMEOUT = 6,
  IO = 7,
  CANCELED = 8,
  SECURITY_POLICY = 9,
  BUSY = 10
}

interface SmbError extends Error {
  readonly code: number;
}

const MAX_READ_LENGTH = 1024 * 1024;
const MAX_PENDING_READS = 4;

function asReadError(error: Error): ByteReadError {
  if (error instanceof ByteReadError) {
    return error;
  }
  switch ((error as SmbError).code) {
    case SmbErrorCode.UNAVAILABLE:
    case SmbErrorCode.CANCELED:
    case SmbErrorCode.BUSY: return new ByteReadError(ByteReadFailure.UNAVAILABLE);
    case SmbErrorCode.AUTHENTICATION: return new ByteReadError(ByteReadFailure.AUTHENTICATION);
    case SmbErrorCode.ACCESS_DENIED:
    case SmbErrorCode.SECURITY_POLICY: return new ByteReadError(ByteReadFailure.ACCESS_DENIED);
    case SmbErrorCode.NOT_FOUND: return new ByteReadError(ByteReadFailure.NOT_FOUND);
    case SmbErrorCode.TIMEOUT: return new ByteReadError(ByteReadFailure.TIMEOUT);
    default: return new ByteReadError(ByteReadFailure.IO);
  }
}

class SmbReader implements SeekableByteReader {
  private readonly source: SmbByteSource;
  private readonly pending: Set<ByteRead> = new Set<ByteRead>();
  private closed: boolean = false;

  constructor(source: SmbByteSource) {
    this.source = source;
  }

  readAt(offset: number, length: number): ByteRead {
    if (this.closed) {
      return new ByteRead(Promise.reject(new ByteReadError(ByteReadFailure.UNAVAILABLE)), (): void => {});
    }
    const read = this.source.enqueueRead(offset, length);
    this.pending.add(read);
    const remove = (): void => {
      this.pending.delete(read);
    };
    read.result.then(remove, remove);
    return read;
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.pending.forEach((read: ByteRead): void => read.cancel());
    this.pending.clear();
    this.source.releaseReader(this);
  }
}

export class SmbByteSource implements SeekableByteSource {
  readonly size: number;
  readonly contentType: string;
  private readonly file: SmbNativeFile;
  private readonly current: () => boolean;
  private readonly readers: Set<SmbReader> = new Set<SmbReader>();
  private tail: Promise<void> = Promise.resolve();
  private queued: number = 0;
  private closed: boolean = false;

  private constructor(file: SmbNativeFile, contentType: string, current: () => boolean) {
    this.file = file;
    this.size = file.size;
    this.contentType = contentType;
    this.current = current;
  }

  static prepare(transport: SmbTransport, connection: SmbConnection, path: string,
    contentType: string, current: () => boolean): SmbRequest<SmbByteSource> {
    if (!current()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    const request = transport.openFile(connection, path);
    let cancelled = false;
    let source: SmbByteSource | undefined;
    const result: Promise<SmbByteSource> = request.result.then((file: SmbNativeFile): SmbByteSource => {
      if (cancelled || !current()) {
        file.close();
        throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
      }
      if (!Number.isSafeInteger(file.size) || file.size < 0) {
        file.close();
        throw new ByteReadError(ByteReadFailure.RANGE_UNSUPPORTED);
      }
      const opened = new SmbByteSource(file, contentType, current);
      source = opened;
      return opened;
    }).catch((error: Error): SmbByteSource => {
      throw asReadError(error);
    });
    return {
      result,
      cancel: (): void => {
        if (!cancelled && source === undefined) {
          cancelled = true;
          request.cancel();
        }
      }
    };
  }

  isCurrent(): boolean {
    return !this.closed && this.current();
  }

  open(): SeekableByteReader {
    if (!this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    const reader = new SmbReader(this);
    this.readers.add(reader);
    return reader;
  }

  releaseReader(reader: SmbReader): void {
    this.readers.delete(reader);
  }

  enqueueRead(offset: number, length: number): ByteRead {
    if (!this.isCurrent() || this.queued >= MAX_PENDING_READS) {
      return new ByteRead(Promise.reject(new ByteReadError(ByteReadFailure.UNAVAILABLE)), (): void => {});
    }
    if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(length) || offset < 0 || length <= 0) {
      return new ByteRead(Promise.reject(new ByteReadError(ByteReadFailure.RANGE_UNSUPPORTED)), (): void => {});
    }
    if (offset >= this.size) {
      return new ByteRead(Promise.resolve(new ArrayBuffer(0)), (): void => {});
    }

    const limit = Math.min(length, this.size - offset, MAX_READ_LENGTH);
    const start = this.tail;
    let cancelled = false;
    let request: SmbRequest<ArrayBuffer> | undefined;
    let rejectRead: ((error: Error) => void) | undefined;
    this.queued += 1;
    let work: Promise<void> = start;
    const result = new Promise<ArrayBuffer>((resolve: (data: ArrayBuffer) => void, reject: (error: Error) => void) => {
      rejectRead = reject;
      work = start.then(async (): Promise<void> => {
        if (cancelled || !this.isCurrent()) {
          throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
        }
        const read = this.file.readAt(offset, limit);
        request = read;
        const bytes = await read.result;
        if (cancelled || !this.isCurrent()) {
          throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
        }
        if (bytes.byteLength > limit) {
          throw new ByteReadError(ByteReadFailure.RANGE_UNSUPPORTED);
        }
        resolve(bytes);
      }).catch((error: Error): void => {
        reject(asReadError(error));
      });
    });
    this.tail = work.then((): void => {
      this.queued -= 1;
    });
    return new ByteRead(result, (): void => {
      if (cancelled) {
        return;
      }
      cancelled = true;
      rejectRead?.(new ByteReadError(ByteReadFailure.UNAVAILABLE));
      request?.cancel();
    });
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.readers.forEach((reader: SmbReader): void => reader.close());
    this.readers.clear();
    this.file.close();
  }
}
