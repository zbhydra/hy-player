import { media } from '@kit.MediaKit';
import { ByteRead, ByteReadError, ByteReadFailure, SeekableByteReader, SeekableByteSource } from
  '../core/player/SeekableByteSource';

const READ_BYTES: number = 512 * 1024;
const MAX_OPEN_HANDLES: number = 4;
const CACHE_MAX_BLOCKS: number = 16; // 8 MB LRU block cache across handles

class PendingRead {
  readonly offset: number;
  readonly end: number;
  transfer: ByteRead | undefined = undefined;
  revision: number = 0;
  private wake: (() => void) | undefined = undefined;

  constructor(offset: number, end: number) {
    this.offset = offset;
    this.end = end;
  }

  cancel(): void {
    const transfer: ByteRead | undefined = this.transfer;
    if (transfer !== undefined) {
      Promise.resolve().then((): void => transfer.cancel());
    }
    this.notifyRead();
  }

  notifyRead(): void {
    this.revision++;
    this.wake?.();
  }

  async waitForRead(revision: number): Promise<void> {
    if (this.revision === revision) {
      await new Promise<void>((resolve: () => void): void => { this.wake = resolve; });
    }
    this.wake = undefined;
  }
}

class ReadBlock {
  readonly start: number;
  readonly end: number;
  readonly data: ArrayBuffer;

  constructor(start: number, data: ArrayBuffer) {
    this.start = start;
    this.end = start + data.byteLength;
    this.data = data;
  }
}

class MediaHandle {
  readonly id: number;
  readonly request: media.MediaSourceLoadingRequest;
  reader: SeekableByteReader | undefined = undefined;
  read: PendingRead | undefined = undefined;
  running: boolean = false;
  headerSent: boolean = false;
  eof: boolean = false;

  constructor(id: number, request: media.MediaSourceLoadingRequest) {
    this.id = id;
    this.request = request;
  }
}

export class SeekableMediaLoader implements media.MediaSourceLoader {
  readonly stopped: Promise<void>;
  private readonly url: string;
  private readonly source: SeekableByteSource;
  private readonly onFailure: (failure: ByteReadFailure) => void;
  private readonly handles: Map<number, MediaHandle> = new Map<number, MediaHandle>();
  private readonly blockCache: Map<number, ReadBlock> = new Map<number, ReadBlock>();
  private stop: () => void = (): void => {};
  private nextId: number = 0;
  private closed: boolean = false;
  private failed: ByteReadFailure | undefined = undefined;

  constructor(url: string, source: SeekableByteSource, onFailure: (failure: ByteReadFailure) => void) {
    this.url = url;
    this.source = source;
    this.onFailure = onFailure;
    this.stopped = new Promise<void>((resolve: () => void): void => { this.stop = resolve; });
  }

  open = (request: media.MediaSourceLoadingRequest): number => {
    if (this.closed || !this.source.isCurrent() || request.url !== this.url ||
      this.handles.size >= MAX_OPEN_HANDLES) {
      return 0;
    }
    const id: number = ++this.nextId;
    this.handles.set(id, new MediaHandle(id, request));
    return id;
  };

  read = (id: number, offset: number, length: number): void => {
    const handle: MediaHandle | undefined = this.handles.get(id);
    if (handle === undefined || this.closed) { return; }
    const valid: boolean = Number.isSafeInteger(offset) && offset >= 0 &&
      Number.isSafeInteger(length) && length >= -1;
    const start: number = valid ? Math.min(offset, this.source.size) : -1;
    const end: number = length === -1 ? this.source.size : start + Math.min(length, this.source.size - start);
    const pending: PendingRead | undefined = handle.read;
    if (valid && pending !== undefined && pending.offset === start && pending.end === end) {
      pending.notifyRead();
      return;
    }
    handle.read = new PendingRead(start, end);
    pending?.cancel();
    if (!handle.running) {
      handle.running = true;
      Promise.resolve().then((): Promise<void> => this.run(handle));
    }
  };

  close = (id: number): void => {
    const handle: MediaHandle | undefined = this.handles.get(id);
    if (handle === undefined) { return; }
    this.handles.delete(id);
    handle.read?.cancel();
    handle.read = undefined;
    const reader: SeekableByteReader | undefined = handle.reader;
    if (reader !== undefined) {
      Promise.resolve().then((): void => reader.close());
    }
  };

  dispose(): void {
    if (this.closed) { return; }
    this.closed = true;
    this.blockCache.clear();
    this.handles.forEach((handle: MediaHandle): void => this.close(handle.id));
    this.stop();
  }

  failure(): ByteReadFailure | undefined { return this.failed; }

  canFallback(): boolean {
    return !this.closed && this.source.isCurrent() &&
      (this.failed === undefined || this.failed === ByteReadFailure.RANGE_UNSUPPORTED ||
        this.failed === ByteReadFailure.LOADER_REJECTED);
  }

  private lookupCache(offset: number): ReadBlock | undefined {
    const aligned: number = Math.floor(offset / READ_BYTES) * READ_BYTES;
    const direct: ReadBlock | undefined = this.blockCache.get(aligned);
    if (direct !== undefined && offset >= direct.start && offset < direct.end) {
      this.blockCache.delete(aligned);
      this.blockCache.set(aligned, direct);
      return direct;
    }
    let found: ReadBlock | undefined = undefined;
    let foundKey: number = -1;
    this.blockCache.forEach((b: ReadBlock, key: number): void => {
      if (found === undefined && offset >= b.start && offset < b.end) {
        found = b;
        foundKey = key;
      }
    });
    if (found !== undefined) {
      this.blockCache.delete(foundKey);
      this.blockCache.set(foundKey, found);
    }
    return found;
  }

  private storeCache(block: ReadBlock): void {
    this.blockCache.delete(block.start);
    this.blockCache.set(block.start, block);
    if (this.blockCache.size > CACHE_MAX_BLOCKS) {
      const oldest: IteratorResult<number> = this.blockCache.keys().next();
      if (!oldest.done) { this.blockCache.delete(oldest.value); }
    }
  }

  private isActive(handle: MediaHandle, read: PendingRead): boolean {
    return !this.closed && handle.read === read && this.handles.get(handle.id) === handle;
  }

  private async run(handle: MediaHandle): Promise<void> {
    try {
      let read: PendingRead | undefined = handle.read;
      while (read !== undefined && this.isActive(handle, read)) {
        try {
          await this.deliver(handle, read);
        } catch (err) {
          if (this.isActive(handle, read)) {
            this.fail(handle, err instanceof ByteReadError ? err.failure : ByteReadFailure.IO);
          }
        }
        if (handle.read === read) { handle.read = undefined; }
        read = handle.read;
      }
    } finally {
      handle.running = false;
    }
  }

  private async deliver(handle: MediaHandle, read: PendingRead): Promise<void> {
    if (read.offset < 0) { throw new ByteReadError(ByteReadFailure.IO); }
    if (!this.source.isCurrent()) { throw new ByteReadError(ByteReadFailure.UNAVAILABLE); }
    if (!handle.headerSent) {
      const header: Record<string, string> = {
        'Content-Type': this.source.contentType,
        'content-length': this.source.size.toString(),
        'Accept-Ranges': 'bytes'
      };
      if (read.offset > 0 && read.end > read.offset) {
        header['Content-Range'] = 'bytes ' + read.offset + '-' + (read.end - 1) + '/' + this.source.size;
        header['content-length'] = (read.end - read.offset).toString();
      }
      handle.headerSent = true;
      handle.request.respondHeader(handle.id, header);
    }
    let offset: number = read.offset;
    if (offset < this.source.size) { handle.eof = false; }
    while (offset < read.end && this.isActive(handle, read)) {
      if (!this.source.isCurrent()) { throw new ByteReadError(ByteReadFailure.UNAVAILABLE); }
      let block: ReadBlock | undefined = this.lookupCache(offset);
      if (block === undefined) {
        block = await this.readBlock(handle, read, offset);
        if (block === undefined || !this.isActive(handle, read)) { return; }
        this.storeCache(block);
      }
      const end: number = Math.min(block.end, read.end);
      const data: ArrayBuffer = offset === block.start && end === block.end ? block.data :
        block.data.slice(offset - block.start, end - block.start);
      if (!(await this.deliverBytes(handle, read, offset, data))) { return; }
      offset = end;
    }
    if (offset === this.source.size && !handle.eof && this.isActive(handle, read) && this.source.isCurrent()) {
      handle.eof = true;
      handle.request.finishLoading(handle.id, media.LoadingRequestError.LOADING_ERROR_SUCCESS);
    }
  }

  private async readBlock(handle: MediaHandle, read: PendingRead, offset: number): Promise<ReadBlock | undefined> {
    const reader: SeekableByteReader = handle.reader ?? this.source.open();
    handle.reader = reader;
    const alignedStart: number = Math.floor(offset / READ_BYTES) * READ_BYTES;
    const fetchStart: number = alignedStart <= offset ? alignedStart : offset;
    const length: number = Math.min(READ_BYTES, this.source.size - fetchStart);
    const transfer: ByteRead = reader.readAt(fetchStart, length);
    read.transfer = transfer;
    const data: ArrayBuffer = await transfer.result;
    read.transfer = undefined;
    if (!this.isActive(handle, read)) { return undefined; }
    if (data.byteLength === 0 || data.byteLength > length || offset >= fetchStart + data.byteLength) {
      throw new ByteReadError(ByteReadFailure.IO);
    }
    return new ReadBlock(fetchStart, data);
  }

  private async deliverBytes(handle: MediaHandle, read: PendingRead, offset: number,
    data: ArrayBuffer): Promise<boolean> {
    let delivered: number = 0;
    while (delivered < data.byteLength && this.isActive(handle, read)) {
      if (!this.source.isCurrent()) { throw new ByteReadError(ByteReadFailure.UNAVAILABLE); }
      const bytes: ArrayBuffer = delivered === 0 ? data : data.slice(delivered);
      const revision: number = read.revision;
      const accepted: number = handle.request.respondData(handle.id, offset + delivered, bytes);
      if (accepted === -2) { return false; }
      if (accepted === -3 || accepted === 0) {
        if (this.isActive(handle, read)) { await read.waitForRead(revision); }
      } else {
        if (!Number.isSafeInteger(accepted) || accepted < 0 || accepted > bytes.byteLength) {
          throw new ByteReadError(ByteReadFailure.LOADER_REJECTED);
        }
        delivered += accepted;
        if (delivered < data.byteLength && this.isActive(handle, read)) {
          await Promise.resolve();
        }
      }
    }
    return delivered === data.byteLength;
  }

  private fail(handle: MediaHandle, failure: ByteReadFailure): void {
    this.failed = failure;
    let status: media.LoadingRequestError = media.LoadingRequestError.LOADING_ERROR_NOT_READY;
    if (failure === ByteReadFailure.NOT_FOUND) { status = media.LoadingRequestError.LOADING_ERROR_NO_RESOURCE; }
    else if (failure === ByteReadFailure.ACCESS_DENIED) { status = media.LoadingRequestError.LOADING_ERROR_ACCESS_DENIED; }
    else if (failure === ByteReadFailure.AUTHENTICATION) { status = media.LoadingRequestError.LOADING_ERROR_AUTHORIZE_FAILED; }
    else if (failure === ByteReadFailure.TIMEOUT) { status = media.LoadingRequestError.LOADING_ERROR_ACCESS_TIMEOUT; }
    this.close(handle.id);
    try { handle.request.finishLoading(handle.id, status); } catch (_err) {}
    if (!this.closed) { this.onFailure(failure); }
  }
}
