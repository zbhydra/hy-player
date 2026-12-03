export interface PgsHandle { }

export interface PgsBitmap {
  x: number;
  y: number;
  width: number;
  height: number;
  rgba: ArrayBuffer;
}

export interface PgsFrame {
  startMs: number;
  endMs: number;
  canvasWidth: number;
  canvasHeight: number;
  bitmaps: PgsBitmap[];
}

export function openPgs(fd: number): PgsHandle;
export function openVobSub(indexFd: number, subFd: number, cacheDir: string): PgsHandle;
export function frameAt(handle: PgsHandle, timeMs: number): Promise<PgsFrame>;
export function closePgs(handle: PgsHandle): void;
