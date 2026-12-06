import { util } from '@kit.ArkTS';
import { fileUri } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const DIRECT_ID_PREFIX: string = 'direct-';
const MAX_KNOWN_IDS: number = 20000;
const knownIds: Map<string, string> = new Map<string, string>();

/** One media file read in place. The app never copies, changes or deletes it. */
export class DirectMediaFile {
  /** Absolute path or a granted URI; both are accepted by fileIo.open. Never logged. */
  location: string = '';
  name: string = '';
  mediaType: string = '';
  size: number = 0;
  mtime: number = 0;
}

export class DirectMediaFolder {
  path: string = '';
  name: string = '';
  files: DirectMediaFile[] = [];
}

/** A granted URI and its path name the same file. */
export function directMediaPath(location: string): string {
  if (!location.startsWith('file:')) {
    return location;
  }
  try {
    return new fileUri.FileUri(location).path;
  } catch (err) {
    return location;
  }
}

/** Stable per-location ID. Hashing keeps paths out of player preferences and session metadata. */
export function directMediaId(location: string): string {
  const known: string | undefined = knownIds.get(location);
  if (known !== undefined) {
    return known;
  }
  const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  digest.updateSync({ data: new util.TextEncoder().encodeInto(directMediaPath(location)) });
  const bytes: Uint8Array = digest.digestSync().data;
  let hex: string = '';
  for (let i = 0; i < 16; i++) {
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  const id: string = DIRECT_ID_PREFIX + hex;
  if (knownIds.size >= MAX_KNOWN_IDS) {
    knownIds.clear();
  }
  knownIds.set(location, id);
  return id;
}

/** The original stays outside the app, so the app must never delete or replace it. */
export function isDirectMediaId(id: string): boolean {
  return id.startsWith(DIRECT_ID_PREFIX);
}
