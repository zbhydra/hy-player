import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

const MISSING_FILE: number = 13900002;
const sharedEncoder: util.TextEncoder = new util.TextEncoder();

export function encodeUtf8(text: string): Uint8Array {
  return sharedEncoder.encodeInto(text);
}

/** Always returns an exact-length ArrayBuffer view slice for OHOS fs/xml APIs. */
export function exactBuffer(bytes: Uint8Array): ArrayBuffer {
  if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
    return bytes.buffer;
  }
  return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
}

/** Crash-safe synchronous atomic text write with .tmp + fsync + .bak recovery. */
export function writeTextAtomicSync(targetPath: string, text: string, keepBackup: boolean = true): boolean {
  const tmp: string = targetPath + '.tmp';
  const bak: string = targetPath + '.bak';
  let file: fs.File | undefined = undefined;
  try {
    const encoded: Uint8Array = encodeUtf8(text);
    file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    const written: number = fs.writeSync(file.fd, exactBuffer(encoded));
    if (written !== encoded.byteLength) {
      throw new Error('short write');
    }
    fs.fsyncSync(file.fd);
    fs.closeSync(file);
    file = undefined;
    try {
      fs.renameSync(tmp, targetPath);
      return true;
    } catch (_firstErr) {
      if (!keepBackup) {
        return false;
      }
      if (fs.accessSync(bak)) {
        if (!fs.accessSync(targetPath)) {
          return false; // Never unlink sole surviving .bak
        }
        fs.unlinkSync(bak);
      }
      if (fs.accessSync(targetPath)) {
        fs.renameSync(targetPath, bak);
      }
      fs.renameSync(tmp, targetPath);
      return true;
    }
  } catch (_err) {
    return false;
  } finally {
    if (file !== undefined) {
      try { fs.closeSync(file); } catch (_ignore) {}
    }
    try {
      if (fs.accessSync(tmp)) {
        fs.unlinkSync(tmp);
      }
    } catch (_ignore) {}
  }
}

/** Crash-safe asynchronous atomic text write with .tmp + optional fsync + .bak fallback. */
export async function writeTextAtomic(targetPath: string, text: string, sync: boolean = true): Promise<void> {
  const tmp: string = targetPath + '.tmp';
  const bak: string = targetPath + '.bak';
  const encoded: Uint8Array = encodeUtf8(text);
  let file: fs.File | undefined = undefined;
  try {
    file = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    const written: number = await fs.write(file.fd, exactBuffer(encoded));
    if (written !== encoded.byteLength) {
      throw new Error('short write');
    }
    if (sync) {
      await fs.fsync(file.fd);
    }
    await fs.close(file);
    file = undefined;
    try {
      await fs.rename(tmp, targetPath);
    } catch (_firstErr) {
      if (await fs.access(bak)) {
        if (!await fs.access(targetPath)) {
          throw new Error('sole backup present');
        }
        await fs.unlink(bak);
      }
      if (await fs.access(targetPath)) {
        await fs.rename(targetPath, bak);
      }
      await fs.rename(tmp, targetPath);
    }
  } finally {
    if (file !== undefined) {
      await fs.close(file).catch((): void => {});
    }
    if (await fs.access(tmp).catch((): boolean => false)) {
      await fs.unlink(tmp).catch((): void => {});
    }
  }
}

/** Recovers primary from .bak if a crash happened between backup and final rename. */
export function recoverBackupSync(targetPath: string): void {
  const bak: string = targetPath + '.bak';
  try {
    if (!fs.accessSync(targetPath) && fs.accessSync(bak)) {
      fs.renameSync(bak, targetPath);
    }
  } catch (_err) {
    // Caller handles missing/unreadable target.
  }
}

export function isMissingFileError(err: Object): boolean {
  return (err as BusinessError).code === MISSING_FILE;
}
