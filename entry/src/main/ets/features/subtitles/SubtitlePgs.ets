import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { closePgs, frameAt, openPgs, openVobSub, PgsFrame, PgsHandle } from 'libsubtitlepgs.so';

const RETIRE_MS: number = 1000;
const MAX_PIXEL_BYTES: number = 24 * 1024 * 1024;

export class SubtitlePgsFile {
  readonly label: string;
  readonly format: string;
  private handle: PgsHandle | undefined;

  private constructor(label: string, format: string, handle: PgsHandle) {
    this.label = label;
    this.format = format;
    this.handle = handle;
  }

  static open(uri: string, label: string): SubtitlePgsFile {
    const file: fs.File = SubtitlePgsFile.openLocal(uri);
    try {
      return new SubtitlePgsFile(label, 'PGS', openPgs(file.fd));
    } finally {
      SubtitlePgsFile.closeLocal(file);
    }
  }

  static openPair(index: fs.File, data: fs.File, cacheDir: string, label: string): SubtitlePgsFile {
    return new SubtitlePgsFile(label, 'VobSub', openVobSub(index.fd, data.fd, cacheDir));
  }

  static openLocal(uri: string): fs.File {
    if (!uri.startsWith('file://')) {
      throw new Error('Local bitmap subtitle file required');
    }
    return fs.openSync(uri, fs.OpenMode.READ_ONLY);
  }

  static closeLocal(file: fs.File): void {
    try {
      fs.closeSync(file);
    } catch (error) {
    }
  }

  async frame(timeMs: number): Promise<PgsFrame> {
    const handle: PgsHandle | undefined = this.handle;
    if (handle === undefined) {
      throw new Error('PGS file closed');
    }
    return frameAt(handle, timeMs);
  }

  close(): void {
    const handle: PgsHandle | undefined = this.handle;
    this.handle = undefined;
    if (handle !== undefined) {
      closePgs(handle);
    }
  }
}

export class SubtitlePgsLayer {
  readonly map: image.PixelMap;
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
  readonly bytes: number;

  constructor(map: image.PixelMap, x: number, y: number, width: number, height: number, bytes: number) {
    this.map = map;
    this.x = x;
    this.y = y;
    this.width = width;
    this.height = height;
    this.bytes = bytes;
  }
}

export class SubtitlePgsPlacement {
  x: number = 0;
  y: number = 0;
  width: number = 0;
  height: number = 0;
}

export function placePgsLayer(layer: SubtitlePgsLayer, frameWidth: number, frameHeight: number,
  videoWidth: number, videoHeight: number, cover: boolean): SubtitlePgsPlacement {
  const placement: SubtitlePgsPlacement = new SubtitlePgsPlacement();
  if (frameWidth <= 0 || frameHeight <= 0 || videoWidth <= 0 || videoHeight <= 0) {
    return placement;
  }
  const scale: number = cover ? Math.max(frameWidth / videoWidth, frameHeight / videoHeight) :
    Math.min(frameWidth / videoWidth, frameHeight / videoHeight);
  const width: number = videoWidth * scale;
  const height: number = videoHeight * scale;
  placement.x = (frameWidth - width) / 2 + layer.x * width;
  placement.y = (frameHeight - height) / 2 + layer.y * height;
  placement.width = layer.width * width;
  placement.height = layer.height * height;
  return placement;
}

type PgsLayerSink = (layers: SubtitlePgsLayer[]) => void;
type PgsFailureSink = (file: SubtitlePgsFile) => void;

export class SubtitlePgsPresenter {
  private file: SubtitlePgsFile | undefined;
  private initial: PgsFrame | undefined;
  private timeMs: number = -1;
  private startMs: number = -1;
  private endMs: number = -1;
  private generation: number = 0;
  private busy: boolean = false;
  private retiredBytes: number = 0;
  private layers: SubtitlePgsLayer[] = [];
  private readonly sink: PgsLayerSink;
  private readonly onFailure: PgsFailureSink;

  constructor(sink: PgsLayerSink, onFailure: PgsFailureSink) {
    this.sink = sink;
    this.onFailure = onFailure;
  }

  selected(): SubtitlePgsFile | undefined {
    return this.file;
  }

  setFile(file?: SubtitlePgsFile, initial?: PgsFrame): void {
    this.file?.close();
    this.suspend();
    this.file = file;
    this.initial = initial;
  }

  suspend(): void {
    this.generation++;
    this.timeMs = -1;
    this.startMs = -1;
    this.endMs = -1;
    this.initial = undefined;
    this.clearLayers();
  }

  refresh(timeMs: number): void {
    if (this.file === undefined || !Number.isFinite(timeMs) || timeMs < 0) {
      return;
    }
    this.timeMs = Math.floor(timeMs);
    if (this.timeMs < this.startMs || this.timeMs >= this.endMs) {
      this.clearLayers();
      this.read();
    }
  }

  private clearLayers(): void {
    const previous: SubtitlePgsLayer[] = this.layers;
    if (previous.length === 0) {
      return;
    }
    this.layers = [];
    this.sink(this.layers);
    let bytes: number = 0;
    for (const layer of previous) {
      bytes += layer.bytes;
    }
    this.retiredBytes += bytes;
    setTimeout((): void => {
      for (const layer of previous) {
        this.release(layer);
      }
      this.retiredBytes -= bytes;
      if (this.timeMs >= 0 && (this.timeMs < this.startMs || this.timeMs >= this.endMs)) {
        this.read();
      }
    }, RETIRE_MS);
  }

  private release(layer: SubtitlePgsLayer): void {
    layer.map.release().catch((): void => {});
  }

  private async read(): Promise<void> {
    const file: SubtitlePgsFile | undefined = this.file;
    if (this.busy || file === undefined || this.timeMs < 0) {
      return;
    }
    const generation: number = this.generation;
    const target: number = this.timeMs;
    const layers: SubtitlePgsLayer[] = [];
    const initial: PgsFrame | undefined = this.initial;
    this.initial = undefined;
    this.busy = true;
    let frame: PgsFrame | undefined;
    const usable = (): boolean => this.file === file && this.generation === generation && frame !== undefined &&
      this.timeMs >= frame.startMs && this.timeMs < frame.endMs;
    try {
      frame = initial !== undefined && target >= initial.startMs && target < initial.endMs ?
        initial : await file.frame(target);
      if (!usable()) {
        return;
      }
      let bytes: number = this.retiredBytes;
      for (const bitmap of frame.bitmaps) {
        bytes += bitmap.rgba.byteLength;
      }
      if (bytes > MAX_PIXEL_BYTES) {
        return;
      }
      for (const bitmap of frame.bitmaps) {
        const map: image.PixelMap | undefined = image.createPixelMapSync({
          size: { width: bitmap.width, height: bitmap.height },
          pixelFormat: image.PixelMapFormat.RGBA_8888,
          alphaType: image.AlphaType.PREMUL,
          editable: true
        });
        if (map === undefined) {
          throw new Error('Bitmap subtitle allocation failed');
        }
        layers.push(new SubtitlePgsLayer(map, bitmap.x / frame.canvasWidth, bitmap.y / frame.canvasHeight,
          bitmap.width / frame.canvasWidth, bitmap.height / frame.canvasHeight, bitmap.rgba.byteLength));
        await map.writeBufferToPixels(bitmap.rgba);
        if (!usable()) {
          return;
        }
      }
      this.startMs = frame.startMs;
      this.endMs = frame.endMs;
      this.layers = layers;
      this.sink(this.layers);
    } catch (error) {
      if (this.file === file && this.generation === generation && (frame === undefined || usable())) {
        this.onFailure(file);
      }
    } finally {
      if (this.layers !== layers) {
        for (const layer of layers) {
          this.release(layer);
        }
      }
      this.busy = false;
      if (this.file !== undefined && this.timeMs >= 0 && (this.timeMs < this.startMs || this.timeMs >= this.endMs) &&
        (generation !== this.generation || (frame !== undefined && !usable()))) {
        this.read();
      }
    }
  }
}
