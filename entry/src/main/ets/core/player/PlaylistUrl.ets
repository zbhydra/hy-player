import { url, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const MAX_URL_LENGTH: number = 8192;
export const PLAYLIST_URL_MAX_BYTES: number = 1024;
const PLAYLIST_ALIAS_PREFIX: string = 'cred.playlist.';

export function isPlaylistUrlAlias(value: string): boolean {
  return /^cred\.playlist\.[a-f0-9]{64}$/.test(value);
}

export class PlaylistUrl {
  readonly alias: string;
  readonly title: string;
  readonly extension: string;
  readonly secure: boolean;

  constructor(alias: string, title: string, extension: string, secure: boolean) {
    this.alias = alias;
    this.title = title;
    this.extension = extension;
    this.secure = secure;
  }
}

export class PlaylistLinkDraft {
  readonly id: string;
  readonly target: string;
  readonly audio: boolean;

  constructor(id: string, target: string, audio: boolean) {
    this.id = id;
    this.target = target;
    this.audio = audio;
  }
}

export function playlistUrlFitsStorage(value: string): boolean {
  return new util.TextEncoder().encodeInto(value).byteLength <= PLAYLIST_URL_MAX_BYTES;
}

function aliasFor(normalized: string): string {
  const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  digest.updateSync({ data: new util.TextEncoder().encodeInto(normalized) });
  const bytes: Uint8Array = digest.digestSync().data;
  let alias: string = PLAYLIST_ALIAS_PREFIX;
  for (const byte of bytes) {
    alias += byte.toString(16).padStart(2, '0');
  }
  return alias;
}

/** Parses the URL for validation and display. Callers retain the original request target. */
export function parsePlaylistUrl(input: string): PlaylistUrl | undefined {
  if (input.length > MAX_URL_LENGTH || /[\x00-\x20\x7f\\]/.test(input) ||
    /%(?![0-9a-f]{2})|%(?:00|0a|0d)/i.test(input)) {
    return undefined;
  }
  const parts: RegExpMatchArray | null = input.match(/^(https?):\/\/([^/?#]+)([^#]*)$/i);
  if (parts === null || parts[2].includes('@')) {
    return undefined;
  }
  try {
    const parsed: url.URL = new url.URL(input);
    const secure: boolean = parsed.protocol === 'https:';
    if ((!secure && parsed.protocol !== 'http:') || parsed.hostname.length === 0 ||
      parsed.username.length > 0 || parsed.password.length > 0 || parsed.hash.length > 0) {
      return undefined;
    }
    const port: string = secure ? '443' : '80';
    const authority: string = parsed.port === port ? parsed.hostname : parsed.host;
    const suffix: string = parts[3].startsWith('/') ? parts[3] : '/' + parts[3];
    const alias: string = secure ? aliasFor(parsed.protocol + '//' + authority.toLowerCase() + suffix) : '';
    const rawName: string = parsed.pathname.substring(parsed.pathname.lastIndexOf('/') + 1);
    let name: string = rawName;
    try {
      name = decodeURIComponent(rawName);
    } catch (err) {
      // Some servers use opaque byte sequences in their path.
    }
    const suffixMatch: RegExpMatchArray | null = name.match(/\.([a-z0-9]{1,8})$/i);
    const extension: string = suffixMatch === null ? '' : suffixMatch[1].toLowerCase();
    return new PlaylistUrl(alias, parsed.hostname, extension, secure);
  } catch (err) {
    return undefined;
  }
}
