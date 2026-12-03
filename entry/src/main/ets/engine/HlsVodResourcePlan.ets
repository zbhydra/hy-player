const SYNTHETIC_BASE: string = 'https://127.0.0.1:1/gt1-hls-vod/';
const MAX_PLAYLIST_CHARACTERS: number = 64 * 1024;
const MAX_SEGMENTS: number = 256;

export type HlsResourceKind = 'master' | 'media-playlist' | 'aes128-key' | 'mpegts';

export interface HlsSessionGrant {
  readonly sessionId: string;
  readonly rootUrl: string;
  isCurrent(): boolean;
}

export interface HlsTarget {
  readonly url: string;
  readonly origin: string;
  readonly extension: string;
}

export type HlsTargetResolver = (reference: string, parent?: string) => HlsTarget | undefined;

export interface HlsPlaylistInput {
  readonly url: string;
  readonly text: string;
}

export class HlsResource {
  readonly kind: HlsResourceKind;
  readonly playlist: string;
  readonly target: string;

  constructor(kind: HlsResourceKind, playlist: string, target: string) {
    this.kind = kind;
    this.playlist = playlist;
    this.target = target;
  }
}

export class HlsPlanError extends Error {
  readonly reason: 'unsupported' | 'inactive';

  constructor(reason: 'unsupported' | 'inactive') {
    super(reason === 'inactive' ? 'HLS session expired' : 'Unsupported HLS VOD playlist');
    this.reason = reason;
  }
}

function unsupported(): never {
  throw new HlsPlanError('unsupported');
}

function active(grant: HlsSessionGrant): void {
  if (!grant.isCurrent()) {
    throw new HlsPlanError('inactive');
  }
}

function playlistLines(text: string): string[] {
  if (text.length > MAX_PLAYLIST_CHARACTERS) {
    unsupported();
  }
  const lines: string[] = text.split(/\r?\n/).filter((line: string): boolean =>
    line.length > 0 && (!line.startsWith('#') || line.startsWith('#EXT')));
  if (lines.shift() !== '#EXTM3U') {
    unsupported();
  }
  return lines;
}

function attributes(text: string): Map<string, string> {
  if (text.length === 0 || text.endsWith(',')) {
    unsupported();
  }
  const field: RegExp = /([A-Z0-9-]+)=("[^"\r\n]*"|[^",\r\n]+)(?:,|$)/y;
  const result: Map<string, string> = new Map<string, string>();
  while (field.lastIndex < text.length) {
    const match: RegExpExecArray | null = field.exec(text);
    if (match === null || result.size === 3 || result.has(match[1])) {
      unsupported();
    }
    result.set(match[1], match[2]);
  }
  return result;
}

function streamTag(line: string): string {
  const fields: Map<string, string> = attributes(line.slice('#EXT-X-STREAM-INF:'.length));
  const bandwidth: string | undefined = fields.get('BANDWIDTH');
  const resolution: string | undefined = fields.get('RESOLUTION');
  const codecs: string | undefined = fields.get('CODECS');
  if (fields.size !== 3 || bandwidth === undefined || !/^[1-9][0-9]{0,9}$/.test(bandwidth) ||
    resolution === undefined || !/^[1-9][0-9]{0,4}x[1-9][0-9]{0,4}$/.test(resolution) ||
    codecs === undefined || !/^"[A-Za-z0-9.]+(?:,[A-Za-z0-9.]+)*"$/.test(codecs)) {
    unsupported();
  }
  return '#EXT-X-STREAM-INF:BANDWIDTH=' + bandwidth + ',RESOLUTION=' + resolution + ',CODECS=' + codecs;
}

function keyTag(line: string, addKey: (reference: string) => string): string {
  const fields: Map<string, string> = attributes(line.slice('#EXT-X-KEY:'.length));
  const method: string | undefined = fields.get('METHOD');
  const uri: string | undefined = fields.get('URI');
  const iv: string | undefined = fields.get('IV');
  if (method !== 'AES-128' || uri === undefined || !/^"[^"]+"$/.test(uri) ||
    fields.size !== (iv === undefined ? 2 : 3) ||
    (iv !== undefined && !/^0x[0-9a-f]{32}$/i.test(iv))) {
    unsupported();
  }
  const keyId: string = addKey(uri.slice(1, -1));
  return '#EXT-X-KEY:METHOD=AES-128,URI="' + keyId + '"' + (iv === undefined ? '' : ',IV=' + iv);
}

function emit(lines: string[]): string {
  return ['#EXTM3U', ...lines, ''].join('\n');
}

function rewriteMedia(lines: string[], add: (reference: string, kind: HlsResourceKind) => string): string {
  const output: string[] = [];
  const singleTags: Set<string> = new Set<string>();
  let segments: number = 0;
  let targetDuration: number = 0;
  let version: number = 1;
  let minimumVersion: number = 1;
  for (let i: number = 0; i < lines.length; i++) {
    const line: string = lines[i];
    if (line === '#EXT-X-ENDLIST' && i === lines.length - 1 && segments > 0) {
      if (version < minimumVersion) {
        unsupported();
      }
      output.push(line);
      return emit(output);
    }
    if (line.startsWith('#EXTINF:')) {
      const match: RegExpMatchArray | null = line.match(/^#EXTINF:([0-9]{1,8}(?:\.[0-9]{1,9})?),[^\r\n]*$/);
      if (match === null || targetDuration === 0 || Number(match[1]) <= 0 ||
        Math.round(Number(match[1])) > targetDuration || ++segments > MAX_SEGMENTS || i + 1 >= lines.length) {
        unsupported();
      }
      if (match[1].includes('.')) {
        minimumVersion = 3;
      }
      output.push('#EXTINF:' + match[1] + ',', add(lines[++i], 'mpegts'));
      continue;
    }
    // This subset accepts media headers and a single key before the first segment.
    const tag: string = line.split(':', 1)[0];
    if (segments > 0 || singleTags.has(tag)) {
      unsupported();
    }
    singleTags.add(tag);
    if (/^#EXT-X-TARGETDURATION:[1-9][0-9]{0,7}$/.test(line)) {
      targetDuration = Number(line.slice('#EXT-X-TARGETDURATION:'.length));
    } else if (/^#EXT-X-VERSION:[1-6]$/.test(line)) {
      version = Number(line.slice('#EXT-X-VERSION:'.length));
    } else if (line.startsWith('#EXT-X-KEY:')) {
      const key: string = keyTag(line, (reference: string): string => add(reference, 'aes128-key'));
      if (key.includes(',IV=')) {
        minimumVersion = 2;
      }
      output.push(key);
      continue;
    } else if (line !== '#EXT-X-PLAYLIST-TYPE:VOD' && line !== '#EXT-X-INDEPENDENT-SEGMENTS' &&
      !/^#EXT-X-MEDIA-SEQUENCE:[0-9]{1,15}$/.test(line)) {
      unsupported();
    }
    output.push(line);
  }
  return unsupported();
}

export function admitHlsRoot(grant: HlsSessionGrant, resolveTarget: HlsTargetResolver): HlsTarget {
  active(grant);
  const root: HlsTarget | undefined = resolveTarget(grant.rootUrl);
  if (!/^[a-f0-9]{32}$/.test(grant.sessionId) || root === undefined || root.extension !== 'm3u8') {
    return unsupported();
  }
  return root;
}

function follow(grant: HlsSessionGrant, reference: string, parent: HlsTarget,
  resolveTarget: HlsTargetResolver): HlsTarget {
  active(grant);
  if (reference.length === 0 || reference.startsWith('#')) {
    return unsupported();
  }
  const target: HlsTarget | undefined = resolveTarget(reference, parent.url);
  if (target === undefined || target.origin !== parent.origin) {
    return unsupported();
  }
  return target;
}

class HlsMaster {
  readonly headers: string[];
  readonly stream: string;
  readonly rendition: HlsTarget;

  constructor(headers: string[], stream: string, rendition: HlsTarget) {
    this.headers = headers;
    this.stream = stream;
    this.rendition = rendition;
  }
}

function readMaster(grant: HlsSessionGrant, lines: string[], root: HlsTarget,
  resolveTarget: HlsTargetResolver): HlsMaster | undefined {
  if (!lines.some((line: string): boolean => line.startsWith('#EXT-X-STREAM-INF:'))) {
    return undefined;
  }
  let first: number = 0;
  if (lines.length > first && /^#EXT-X-VERSION:[1-6]$/.test(lines[first])) {
    first++;
  }
  if (lines.length > first && lines[first] === '#EXT-X-INDEPENDENT-SEGMENTS') {
    first++;
  }
  if (lines.length !== first + 2 || !lines[first].startsWith('#EXT-X-STREAM-INF:')) {
    return unsupported();
  }
  const stream: string = streamTag(lines[first]);
  const rendition: HlsTarget = follow(grant, lines[first + 1], root, resolveTarget);
  if (rendition.extension !== 'm3u8' || rendition.url === root.url) {
    return unsupported();
  }
  return new HlsMaster(lines.slice(0, first), stream, rendition);
}

export function admitHlsRendition(grant: HlsSessionGrant, rootText: string,
  resolveTarget: HlsTargetResolver): HlsTarget | undefined {
  const root: HlsTarget = admitHlsRoot(grant, resolveTarget);
  return readMaster(grant, playlistLines(rootText), root, resolveTarget)?.rendition;
}

export class HlsVodResourcePlan {
  readonly rootId: string;
  private readonly grant: HlsSessionGrant;
  private readonly resources: Map<string, HlsResource>;
  private readonly cancelListeners: Set<() => void> = new Set<() => void>();
  private canceled: boolean = false;

  private constructor(rootId: string, grant: HlsSessionGrant, resources: Map<string, HlsResource>) {
    this.rootId = rootId;
    this.grant = grant;
    this.resources = resources;
  }

  static create(
    grant: HlsSessionGrant, rootText: string, variant: HlsPlaylistInput | undefined, resolveTarget: HlsTargetResolver
  ): HlsVodResourcePlan {
    const root: HlsTarget = admitHlsRoot(grant, resolveTarget);
    const rootLines: string[] = playlistLines(rootText);
    const master: HlsMaster | undefined = readMaster(grant, rootLines, root, resolveTarget);
    const base: string = SYNTHETIC_BASE + grant.sessionId + '/';
    const rootId: string = base + 'root.m3u8';
    const routes: Map<string, HlsResource> = new Map<string, HlsResource>();
    let ordinal: number = 0;
    const media = (lines: string[], parent: HlsTarget): string => rewriteMedia(lines,
      (reference: string, kind: HlsResourceKind): string => {
        const target: HlsTarget = follow(grant, reference, parent, resolveTarget);
        if (kind === 'mpegts' && target.extension !== 'ts') {
          unsupported();
        }
        const name: string = 'r' + (++ordinal) + (kind === 'aes128-key' ? '.key' : '.ts');
        routes.set(base + name, new HlsResource(kind, '', target.url));
        return name;
      });
    if (master === undefined && variant === undefined) {
      routes.set(rootId, new HlsResource('media-playlist', media(rootLines, root), ''));
    } else {
      if (master === undefined || variant === undefined || master.rendition.url !== variant.url) {
        return unsupported();
      }
      const name: string = 'r' + (++ordinal) + '.m3u8';
      routes.set(base + name, new HlsResource('media-playlist', media(playlistLines(variant.text), master.rendition), ''));
      routes.set(rootId, new HlsResource('master', emit([...master.headers, master.stream, name]), ''));
    }
    active(grant);
    return new HlsVodResourcePlan(rootId, grant, routes);
  }

  isCurrent(): boolean {
    if (!this.canceled && !this.grant.isCurrent()) {
      this.cancel();
    }
    return !this.canceled;
  }

  lookup(syntheticId: string): HlsResource | undefined {
    if (!this.isCurrent()) {
      return undefined;
    }
    const resource: HlsResource | undefined = this.resources.get(syntheticId);
    return resource === undefined ? undefined : new HlsResource(resource.kind, resource.playlist, resource.target);
  }

  onCancel(listener: () => void): () => void {
    if (!this.isCurrent()) {
      listener();
      return (): void => {};
    }
    this.cancelListeners.add(listener);
    return (): void => {
      this.cancelListeners.delete(listener);
    };
  }

  cancel(): void {
    if (this.canceled) {
      return;
    }
    this.canceled = true;
    this.resources.clear();
    const listeners: Array<() => void> = Array.from(this.cancelListeners);
    this.cancelListeners.clear();
    for (const listener of listeners) {
      try {
        listener();
      } catch (err) {
        // A failed cleanup must not prevent cancellation of the remaining reads.
      }
    }
  }
}
