import { util } from '@kit.ArkTS';
import { systemDateTime } from '@kit.BasicServicesKit';
import { media } from '@kit.MediaKit';
import { ByteRead, ByteReadError, ByteReadFailure, SeekableByteReader, SeekableByteSource }
  from '../core/player/SeekableByteSource';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { CheckedHlsTransport } from './CheckedHlsTransport';
import { HlsResource, HlsResourceKind, HlsVodResourcePlan } from './HlsVodResourcePlan';
import { SeekableMediaLoader } from './SeekableMediaLoader';

const MAX_PENDING_TRANSFERS: number = 2;
const MAX_RESIDENT_LEAVES: number = 4;
const MAX_NATIVE_HANDLES: number = 16;
const MAX_HANDLES_PER_RESOURCE: number = 4;
const MAX_QUEUE_MS: number = 30000;

class HlsBuffer implements SeekableByteSource {
  readonly size: number;
  readonly contentType: string;
  private readonly current: () => boolean;
  private body: ArrayBuffer | undefined;

  constructor(body: ArrayBuffer, contentType: string, current: () => boolean) {
    this.body = body;
    this.size = body.byteLength;
    this.contentType = contentType;
    this.current = current;
  }

  isCurrent(): boolean {
    return this.body !== undefined && this.current();
  }

  dispose(): void {
    this.body = undefined;
  }

  open(): SeekableByteReader {
    if (!this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    return new HlsBufferReader(this);
  }

  readAt(offset: number, length: number): ByteRead {
    const body: ArrayBuffer | undefined = this.body;
    if (body === undefined || !this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    if (!Number.isSafeInteger(offset) || !Number.isSafeInteger(length) ||
      offset < 0 || offset >= this.size || length <= 0) {
      throw new ByteReadError(ByteReadFailure.IO);
    }
    let canceled: boolean = false;
    const result: Promise<ArrayBuffer> = Promise.resolve().then((): ArrayBuffer => {
      if (canceled || !this.isCurrent()) {
        throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
      }
      return body.slice(offset, offset + Math.min(length, this.size - offset));
    });
    return new ByteRead(result, (): void => { canceled = true; });
  }
}

class HlsBufferReader implements SeekableByteReader {
  private readonly source: HlsBuffer;
  private closed: boolean = false;

  constructor(source: HlsBuffer) {
    this.source = source;
  }

  readAt(offset: number, length: number): ByteRead {
    if (this.closed) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    return this.source.readAt(offset, length);
  }

  close(): void {
    this.closed = true;
  }
}

class ReadRange {
  readonly offset: number;
  readonly length: number;

  constructor(offset: number, length: number) {
    this.offset = offset;
    this.length = length;
  }
}

class HlsLoadedResource {
  readonly id: string;
  readonly kind: HlsResourceKind;
  readonly handles: Set<HlsRequest> = new Set<HlsRequest>();
  transport: CheckedHlsTransport | undefined = undefined;
  source: HlsBuffer | undefined = undefined;
  loader: SeekableMediaLoader | undefined = undefined;
  reserved: boolean = false;
  queueTimer: number = -1;
  queueDeadline: number = 0;

  constructor(id: string, kind: HlsResourceKind) {
    this.id = id;
    this.kind = kind;
  }
}

class HlsRequest implements media.MediaSourceLoadingRequest {
  readonly id: number;
  readonly url: string;
  readonly resource: HlsLoadedResource;
  localId: number = 0;
  waitingRead: ReadRange | undefined = undefined;
  finishing: boolean = false;
  private readonly native: media.MediaSourceLoadingRequest;
  private readonly current: () => boolean;
  private readonly closeHandle: () => void;

  constructor(id: number, resource: HlsLoadedResource, native: media.MediaSourceLoadingRequest,
    current: () => boolean, closeHandle: () => void) {
    this.id = id;
    this.url = resource.id;
    this.resource = resource;
    this.native = native;
    this.current = current;
    this.closeHandle = closeHandle;
  }

  respondHeader(_localId: number, header?: Record<string, string>): void {
    if (this.current()) {
      this.native.respondHeader(this.id, header);
    }
  }

  respondData(_localId: number, offset: number, buffer: ArrayBuffer): number {
    return this.current() ? this.native.respondData(this.id, offset, buffer) : -2;
  }

  finishLoading(_localId: number, status: media.LoadingRequestError): void {
    const failed: boolean = status !== media.LoadingRequestError.LOADING_ERROR_SUCCESS;
    if (failed) {
      this.finishing = true;
    }
    try {
      if (this.current()) {
        this.native.finishLoading(this.id, status);
      }
    } finally {
      if (failed) {
        this.closeHandle();
      }
    }
  }
}

function failedStatus(failure: ByteReadFailure): media.LoadingRequestError {
  switch (failure) {
    case ByteReadFailure.NOT_FOUND:
      return media.LoadingRequestError.LOADING_ERROR_NO_RESOURCE;
    case ByteReadFailure.ACCESS_DENIED:
      return media.LoadingRequestError.LOADING_ERROR_ACCESS_DENIED;
    case ByteReadFailure.AUTHENTICATION:
      return media.LoadingRequestError.LOADING_ERROR_AUTHORIZE_FAILED;
    case ByteReadFailure.TIMEOUT:
      return media.LoadingRequestError.LOADING_ERROR_ACCESS_TIMEOUT;
    default:
      return media.LoadingRequestError.LOADING_ERROR_NOT_READY;
  }
}

/** Supplies only the rewritten resources admitted by this source's HLS plan. */
export class LazyHlsMediaLoader implements media.MediaSourceLoader {
  private readonly plan: HlsVodResourcePlan;
  private readonly epoch: number;
  private readonly handles: Map<number, HlsRequest> = new Map<number, HlsRequest>();
  private readonly resources: Map<string, HlsLoadedResource> = new Map<string, HlsLoadedResource>();
  private readonly queue: HlsLoadedResource[] = [];
  private readonly onFailure: (failure: ByteReadFailure) => void;
  private offPlan: () => void = (): void => {};
  private offConsent: () => void = (): void => {};
  private closed: boolean = false;
  private nextId: number = 0;
  private reservedLeaves: number = 0;
  private pendingTransfers: number = 0;
  private pumpQueued: boolean = false;

  constructor(plan: HlsVodResourcePlan, epoch: number, onFailure: (failure: ByteReadFailure) => void) {
    this.plan = plan;
    this.epoch = epoch;
    this.onFailure = onFailure;
    if (!this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    this.offPlan = plan.onCancel((): void => this.dispose());
    this.offConsent = PrivacyConsentService.instance().onRevoked((): void => this.dispose());
  }

  readonly open: (request: media.MediaSourceLoadingRequest) => number =
    (request: media.MediaSourceLoadingRequest): number => {
      if (!this.isCurrent()) {
        return 0;
      }
      if (this.handles.size >= MAX_NATIVE_HANDLES) {
        this.onFailure(ByteReadFailure.UNAVAILABLE);
        return 0;
      }
      const entry: HlsResource | undefined = this.plan.lookup(request.url);
      if (entry === undefined) {
        this.onFailure(ByteReadFailure.LOADER_REJECTED);
        return 0;
      }
      const playlist: boolean = entry.kind === 'master' || entry.kind === 'media-playlist';
      let resource: HlsLoadedResource | undefined = this.resources.get(request.url);
      if (resource === undefined) {
        resource = new HlsLoadedResource(request.url, entry.kind);
        this.resources.set(resource.id, resource);
        if (playlist) {
          const bytes: Uint8Array = new util.TextEncoder().encodeInto(entry.playlist);
          this.install(resource, new HlsBuffer(bytes.buffer as ArrayBuffer, 'application/vnd.apple.mpegurl',
            (): boolean => this.isCurrent()));
        }
      }
      if (resource.handles.size >= MAX_HANDLES_PER_RESOURCE) {
        this.onFailure(ByteReadFailure.UNAVAILABLE);
        return 0;
      }
      const id: number = ++this.nextId;
      const handle: HlsRequest = new HlsRequest(id, resource, request,
        (): boolean => this.isCurrent() && this.handles.has(id), (): void => this.close(id));
      this.handles.set(id, handle);
      resource.handles.add(handle);
      return id;
    };

  readonly read: (id: number, offset: number, length: number) => void =
    (id: number, offset: number, length: number): void => {
      const handle: HlsRequest | undefined = this.handles.get(id);
      if (handle === undefined || handle.finishing || !this.isCurrent()) {
        return;
      }
      const range: ReadRange = new ReadRange(offset, length);
      if (handle.resource.loader !== undefined) {
        this.forward(handle, range);
        return;
      }
      if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(length) || length < -1) {
        this.finishFailed(handle, ByteReadFailure.IO);
        return;
      }
      handle.waitingRead = range;
      this.enqueue(handle.resource);
    };

  readonly close: (id: number) => void = (id: number): void => {
    const handle: HlsRequest | undefined = this.handles.get(id);
    if (handle === undefined) {
      return;
    }
    this.handles.delete(id);
    handle.waitingRead = undefined;
    const resource: HlsLoadedResource = handle.resource;
    resource.handles.delete(handle);
    resource.loader?.close(handle.localId);
    if (resource.handles.size === 0) {
      this.releaseResource(resource);
    }
  };

  dispose(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.offPlan();
    this.offConsent();
    this.handles.forEach((handle: HlsRequest): void => this.close(handle.id));
    this.queue.length = 0;
  }

  private isCurrent(): boolean {
    return !this.closed && PrivacyConsentService.instance().isCurrent(this.epoch) && this.plan.isCurrent();
  }

  private install(resource: HlsLoadedResource, source: HlsBuffer): void {
    resource.source = source;
    resource.loader = new SeekableMediaLoader(resource.id, source, this.onFailure);
  }

  private forward(handle: HlsRequest, range: ReadRange): void {
    const loader: SeekableMediaLoader | undefined = handle.resource.loader;
    if (loader === undefined || !this.isCurrent() || this.handles.get(handle.id) !== handle) {
      return;
    }
    if (handle.localId === 0) {
      handle.localId = loader.open(handle);
    }
    if (handle.localId > 0) {
      loader.read(handle.localId, range.offset, range.length);
    } else {
      this.finishFailed(handle, ByteReadFailure.UNAVAILABLE);
    }
  }

  private enqueue(resource: HlsLoadedResource): void {
    if (resource.loader === undefined && resource.transport === undefined && !this.queue.includes(resource)) {
      this.queue.push(resource);
      resource.queueDeadline = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) + MAX_QUEUE_MS;
      resource.queueTimer = setTimeout((): void => this.timeoutQueued(resource), MAX_QUEUE_MS);
      this.schedulePump();
    }
  }

  private schedulePump(): void {
    if (!this.pumpQueued && !this.closed) {
      this.pumpQueued = true;
      Promise.resolve().then((): void => {
        this.pumpQueued = false;
        this.pump();
      });
    }
  }

  private pump(): void {
    while (this.isCurrent() && this.pendingTransfers < MAX_PENDING_TRANSFERS &&
      this.reservedLeaves < MAX_RESIDENT_LEAVES && this.queue.length > 0) {
      const resource: HlsLoadedResource | undefined = this.queue.shift();
      if (resource === undefined) {
        continue;
      }
      this.clearQueueTimer(resource);
      if (systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) >= resource.queueDeadline) {
        this.failWaiting(resource, ByteReadFailure.TIMEOUT);
        continue;
      }
      if (!Array.from(resource.handles).some((handle: HlsRequest): boolean => handle.waitingRead !== undefined)) {
        continue;
      }
      const transport: CheckedHlsTransport = new CheckedHlsTransport(this.plan, this.epoch);
      resource.transport = transport;
      resource.reserved = true;
      this.reservedLeaves++;
      this.pendingTransfers++;
      this.fetch(resource, transport);
    }
  }

  private async fetch(resource: HlsLoadedResource, transport: CheckedHlsTransport): Promise<void> {
    try {
      const read = transport.read(resource.id);
      const body: ArrayBuffer = await read.result;
      if (!this.isCurrent() || this.resources.get(resource.id) !== resource) {
        return;
      }
      const mime: string = resource.kind === 'aes128-key' ? 'application/octet-stream' : 'video/mp2t';
      this.install(resource, new HlsBuffer(body, mime, (): boolean => this.isCurrent()));
      for (const handle of Array.from(resource.handles)) {
        const range: ReadRange | undefined = handle.waitingRead;
        handle.waitingRead = undefined;
        if (range !== undefined) {
          this.forward(handle, range);
        }
      }
    } catch (err) {
      if (this.isCurrent() && this.resources.get(resource.id) === resource) {
        this.failWaiting(resource, err instanceof ByteReadError ? err.failure : ByteReadFailure.IO);
      }
    } finally {
      transport.close();
      resource.transport = undefined;
      this.pendingTransfers--;
      if (resource.source === undefined) {
        this.releaseReservation(resource);
      }
      if (this.resources.get(resource.id) === resource &&
        Array.from(resource.handles).some((handle: HlsRequest): boolean => handle.waitingRead !== undefined)) {
        this.enqueue(resource);
      }
      this.schedulePump();
    }
  }

  private failWaiting(resource: HlsLoadedResource, failure: ByteReadFailure): void {
    const waiting: HlsRequest[] = Array.from(resource.handles).filter((handle: HlsRequest): boolean =>
      handle.waitingRead !== undefined);
    for (const handle of waiting) {
      handle.waitingRead = undefined;
      handle.finishing = true;
    }
    for (const handle of waiting) {
      this.finishFailed(handle, failure, false);
    }
    if (waiting.length > 0 && this.isCurrent()) {
      this.onFailure(failure);
    }
  }

  private finishFailed(handle: HlsRequest, failure: ByteReadFailure, report: boolean = true): void {
    try {
      handle.finishLoading(handle.localId, failedStatus(failure));
    } catch (err) {
      // The player can close a request while receiving the terminal status.
    }
    if (report && this.isCurrent()) {
      this.onFailure(failure);
    }
  }

  private clearQueueTimer(resource: HlsLoadedResource): void {
    if (resource.queueTimer >= 0) {
      clearTimeout(resource.queueTimer);
      resource.queueTimer = -1;
    }
  }

  private timeoutQueued(resource: HlsLoadedResource): void {
    const index: number = this.queue.indexOf(resource);
    if (index >= 0) {
      this.queue.splice(index, 1);
      this.clearQueueTimer(resource);
      this.failWaiting(resource, ByteReadFailure.TIMEOUT);
    }
  }

  private releaseReservation(resource: HlsLoadedResource): void {
    if (resource.reserved) {
      resource.reserved = false;
      this.reservedLeaves--;
    }
  }

  private releaseResource(resource: HlsLoadedResource): void {
    this.resources.delete(resource.id);
    const index: number = this.queue.indexOf(resource);
    if (index >= 0) {
      this.queue.splice(index, 1);
    }
    this.clearQueueTimer(resource);
    resource.transport?.close();
    resource.loader?.dispose();
    resource.source?.dispose();
    resource.loader = undefined;
    resource.source = undefined;
    if (resource.transport === undefined) {
      this.releaseReservation(resource);
    }
    this.schedulePump();
  }
}
