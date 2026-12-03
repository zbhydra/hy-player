export enum ByteReadFailure {
  IO,
  UNAVAILABLE,
  NOT_FOUND,
  ACCESS_DENIED,
  AUTHENTICATION,
  TIMEOUT,
  CERTIFICATE,
  RANGE_UNSUPPORTED,
  LOADER_REJECTED
}

export class ByteReadError extends Error {
  readonly failure: ByteReadFailure;

  constructor(failure: ByteReadFailure) {
    super('Media read failed (' + failure + ')');
    this.failure = failure;
  }
}

export class ByteRead {
  readonly result: Promise<ArrayBuffer>;
  readonly cancel: () => void;

  constructor(result: Promise<ArrayBuffer>, cancel: () => void) {
    this.result = result;
    this.cancel = cancel;
  }
}

export interface SeekableByteReader {
  /** Reads up to length bytes beginning at offset. A short read advances by the returned length. */
  readAt(offset: number, length: number): ByteRead;
  close(): void;
}

export interface SeekableByteSource {
  readonly size: number;
  readonly contentType: string;
  isCurrent(): boolean;
  open(): SeekableByteReader;
}
