import { url } from '@kit.ArkTS';

export enum NetworkFailureKind {
  API_UNSUPPORTED = 'apiUnsupported',
  AUTH = 'auth',
  AUTH_UNSUPPORTED = 'authUnsupported',
  FORBIDDEN = 'forbidden',
  NOT_FOUND = 'notFound',
  NOT_WEBDAV = 'notWebdav',
  NETWORK = 'network',
  TIMEOUT = 'timeout',
  XML = 'xml',
  PATH_ESCAPE = 'pathEscape',
  PARSE = 'parse',
  SOAP = 'soap',
  UNSUPPORTED = 'unsupported',
  PROXY = 'proxy',
  CREDENTIAL = 'credential',
  EMPTY = 'empty',
  CANCELLED = 'cancelled'
}

export class NetworkFailure extends Error {
  kind: NetworkFailureKind;
  detail: string;
  statusCode: number;

  constructor(kind: NetworkFailureKind, message: string, statusCode: number = 0, detail: string = '') {
    super(message);
    this.name = 'NetworkFailure';
    this.kind = kind;
    this.statusCode = statusCode;
    this.detail = detail;
  }
}

export class WebDavServerRecord {
  id: string = '';
  name: string = '';
  url: string = '';
  username: string = '';
  createdAt: number = 0;
  assetCredentialMayExist: boolean = true;

  static copy(source: WebDavServerRecord): WebDavServerRecord {
    const r: WebDavServerRecord = new WebDavServerRecord();
    r.id = source.id; r.name = source.name; r.url = source.url;
    r.username = source.username; r.createdAt = source.createdAt;
    r.assetCredentialMayExist = source.assetCredentialMayExist;
    return r;
  }
}

export class RemoteEntry {
  id: string = '';
  parentId: string = '';
  name: string = '';
  url: string = '';
  path: string = '';
  isDir: boolean = false;
  size: number = -1;
  mtimeMs: number = -1;
  mime: string = '';
  upnpClass: string = '';
  durationMs: number = -1;
  protocolInfo: string = '';
  playable: boolean = false;
  unsupportedReason: string = '';

  key(): string {
    if (this.id.length > 0) { return this.id; }
    return this.url.length > 0 ? this.url : this.name;
  }
}

export class BrowsePage {
  entries: RemoteEntry[] = [];
  nextIndex: number = 0;
  totalMatches: number = 0;
  hasMore: boolean = false;
}

export class DlnaDevice {
  id: string = '';
  name: string = '';
  model: string = '';
  location: string = '';
  controlUrl: string = '';
  serviceType: string = '';
  usn: string = '';
  server: string = '';
  manual: boolean = false;

  key(): string { return this.usn.length > 0 ? this.usn : this.location; }
}

export class HttpRangeInfo {
  statusCode: number = 0;
  contentLength: number = -1;
  acceptRanges: boolean = false;
  contentType: string = '';

  constructor(statusCode: number = 0, contentLength: number = -1,
    acceptRanges: boolean = false, contentType: string = '') {
    this.statusCode = statusCode;
    this.contentLength = contentLength;
    this.acceptRanges = acceptRanges;
    this.contentType = contentType;
  }
}

export function xmlLocalName(name: string): string {
  const colon: number = name.lastIndexOf(':');
  return (colon >= 0 ? name.substring(colon + 1) : name).trim();
}

export function assertNoDtdOrEntities(text: string): void {
  const upper: string = text.toUpperCase();
  if (upper.indexOf('<!DOCTYPE') >= 0 || upper.indexOf('<!ENTITY') >= 0 ||
    upper.indexOf('<XI:INCLUDE') >= 0 || upper.indexOf('WWW.W3.ORG/2001/XINCLUDE') >= 0) {
    throw new NetworkFailure(NetworkFailureKind.XML, '响应包含不允许的 DTD/实体，已拒绝解析');
  }
}

export function xmlEscape(value: string): string {
  return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&apos;');
}

export function decodeXmlEntities(value: string): string {
  return value.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&apos;/g, '\'').replace(/&amp;/g, '&');
}

export function isHttpUrl(value: string): boolean {
  const lower: string = value.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

function ipv4Parts(host: string): number[] {
  const parts: string[] = host.split('.');
  if (parts.length !== 4) { return []; }
  const out: number[] = [];
  for (let i = 0; i < 4; i++) {
    if (!/^(?:0|[1-9][0-9]{0,2})$/.test(parts[i])) { return []; }
    const v: number = Number(parts[i]);
    if (v < 0 || v > 255) { return []; }
    out.push(v);
  }
  return out;
}

function isPrivateIpv4(host: string, allowLoopback: boolean): boolean {
  const p: number[] = ipv4Parts(host);
  if (p.length !== 4) { return false; }
  return p[0] === 10 || (p[0] === 172 && p[1] >= 16 && p[1] <= 31) ||
    (p[0] === 192 && p[1] === 168) || (allowLoopback && p[0] === 127);
}

function parseIpv6Groups(raw: string): number[] | undefined {
  let host: string = raw.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  const zone: number = host.indexOf('%');
  if (zone >= 0) { host = host.substring(0, zone); }
  if (host.length === 0) { return undefined; }
  const lastColon: number = host.lastIndexOf(':');
  let tail: string = lastColon >= 0 ? host.substring(lastColon + 1) : '';
  let ipv4Groups: number[] = [];
  if (tail.indexOf('.') >= 0) {
    const v4: number[] = ipv4Parts(tail);
    if (v4.length !== 4) { return undefined; }
    ipv4Groups = [(v4[0] << 8) | v4[1], (v4[2] << 8) | v4[3]];
    host = host.substring(0, lastColon);
    if (host.endsWith(':')) { host += ':'; }
  }
  const halves: string[] = host.split('::');
  if (halves.length > 2) { return undefined; }
  const parsePart = (s: string): number[] | undefined => {
    if (s.length === 0) { return []; }
    const segs: string[] = s.split(':');
    const nums: number[] = [];
    for (let i = 0; i < segs.length; i++) {
      if (!/^[0-9a-f]{1,4}$/.test(segs[i])) { return undefined; }
      nums.push(parseInt(segs[i], 16));
    }
    return nums;
  };
  const left: number[] | undefined = parsePart(halves[0]);
  const right: number[] | undefined = halves.length === 2 ? parsePart(halves[1]) : [];
  if (left === undefined || right === undefined) { return undefined; }
  const target: number = 8 - ipv4Groups.length;
  if (halves.length === 1) {
    if (left.length !== target) { return undefined; }
    return left.concat(ipv4Groups);
  }
  const missing: number = target - left.length - right.length;
  if (missing < 1) { return undefined; }
  const out: number[] = left.slice();
  for (let i = 0; i < missing; i++) { out.push(0); }
  return out.concat(right, ipv4Groups);
}

function isPrivateIpv6(host: string, allowLoopback: boolean): boolean {
  const g: number[] | undefined = parseIpv6Groups(host);
  if (g === undefined || g.length !== 8) { return false; }
  const allZeroPrefix6: boolean = g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 && g[4] === 0 && g[5] === 0;
  if (allowLoopback && allZeroPrefix6 && g[6] === 0 && g[7] === 1) { return true; }
  if ((g[0] & 0xfe00) === 0xfc00) { return true; }
  if ((g[0] & 0xffc0) === 0xfe80) { return true; }
  if (g[0] === 0 && g[1] === 0 && g[2] === 0 && g[3] === 0 && g[4] === 0 && g[5] === 0xffff) {
    const v4: string = (g[6] >> 8) + '.' + (g[6] & 0xff) + '.' + (g[7] >> 8) + '.' + (g[7] & 0xff);
    return isPrivateIpv4(v4, allowLoopback);
  }
  return false;
}

export function isPrivateHost(host: string, allowLoopback: boolean): boolean {
  if (host.length === 0) { return false; }
  if (host.indexOf(':') >= 0) { return isPrivateIpv6(host, allowLoopback); }
  if (ipv4Parts(host).length === 4) { return isPrivateIpv4(host, allowLoopback); }
  return allowLoopback && host.toLowerCase() === 'localhost';
}

export function validateWebDavUrl(value: string): string {
  const text: string = value.trim();
  if (text.length === 0) { throw new NetworkFailure(NetworkFailureKind.PARSE, '请输入 WebDAV 地址'); }
  if (text.length > 2048) { throw new NetworkFailure(NetworkFailureKind.PARSE, '地址过长'); }
  if (!isHttpUrl(text)) { throw new NetworkFailure(NetworkFailureKind.UNSUPPORTED, '仅支持 http:// 或 https:// 地址'); }
  let parsed: url.URL;
  try { parsed = new url.URL(text); } catch (_err) { throw new NetworkFailure(NetworkFailureKind.PARSE, '地址格式无效'); }
  if (parsed.username.length > 0 || parsed.password.length > 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '请勿把用户名/密码写进地址，使用独立输入框');
  }
  if (parsed.hash.length > 0) { throw new NetworkFailure(NetworkFailureKind.PARSE, '地址不能包含 #fragment'); }
  if (parsed.hostname.length === 0) { throw new NetworkFailure(NetworkFailureKind.PARSE, '地址缺少主机名'); }
  let normalized: string = parsed.href;
  if (parsed.pathname.length === 0 || (!parsed.pathname.endsWith('/') && parsed.search.length === 0)) {
    normalized += '/';
  }
  return normalized;
}

export function normalizeDirectoryUrl(value: string): string {
  let out: string = value.trim();
  if (out.length === 0) { return out; }
  const q: number = out.indexOf('?');
  if (q >= 0) { out = out.substring(0, q); }
  return out.endsWith('/') ? out : out + '/';
}

export function strictDecode(value: string): string | undefined {
  try { return decodeURIComponent(value); } catch (_err) { return undefined; }
}

export function safeDecode(value: string): string {
  return strictDecode(value) ?? value;
}

export function pathTraversalSafe(path: string): boolean {
  const lower: string = path.toLowerCase();
  if (path.indexOf('\\') >= 0 || path.indexOf('\u0000') >= 0 ||
    lower.indexOf('%2e') >= 0 || lower.indexOf('%2f') >= 0 || lower.indexOf('%5c') >= 0 ||
    lower.indexOf('%00') >= 0 || lower.indexOf('%25') >= 0) {
    return false;
  }
  const segments: string[] = path.split('/');
  for (let i = 0; i < segments.length; i++) {
    if (segments[i] === '..' || segments[i] === '.') { return false; }
  }
  return true;
}

const PLAYABLE_EXTS: Set<string> = new Set<string>([
  '.mp4', '.mkv', '.ts', '.m2ts', '.mts', '.mov', '.avi', '.wmv', '.flv', '.webm',
  '.m4v', '.3gp', '.mpg', '.mpeg', '.vob', '.rmvb', '.rm', '.asf',
  '.mp3', '.flac', '.aac', '.m4a', '.wav', '.ogg', '.opus', '.wma', '.ape', '.alac'
]);

const CONTENT_TYPES: Map<string, string> = new Map<string, string>([
  ['.mp4', 'video/mp4'], ['.m4v', 'video/mp4'], ['.mov', 'video/mp4'],
  ['.mkv', 'video/x-matroska'], ['.ts', 'video/mp2t'], ['.m2ts', 'video/mp2t'], ['.mts', 'video/mp2t'],
  ['.webm', 'video/webm'], ['.mp3', 'audio/mpeg'], ['.flac', 'audio/flac'],
  ['.m4a', 'audio/mp4'], ['.aac', 'audio/mp4'], ['.wav', 'audio/wav'],
  ['.ogg', 'audio/ogg'], ['.opus', 'audio/ogg']
]);

export function fileExtension(name: string): string {
  const dot: number = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot).toLowerCase();
}

export function isPlayableMedia(name: string, mime: string, protocolInfo: string, upnpClass: string): boolean {
  if (PLAYABLE_EXTS.has(fileExtension(name))) { return true; }
  const m: string = mime.toLowerCase();
  if (m.startsWith('video/') || m.startsWith('audio/')) { return true; }
  const p: string = protocolInfo.toLowerCase();
  if (p.indexOf(':video/') >= 0 || p.indexOf(':audio/') >= 0) { return true; }
  const c: string = upnpClass.toLowerCase();
  return c.indexOf('videoitem') >= 0 || c.indexOf('audioitem') >= 0;
}

export function unsupportedReason(name: string, mime: string, protocolInfo: string): string {
  const p: string = protocolInfo.toLowerCase();
  if (p.length > 0 && p.indexOf('http-get') < 0 && p.indexOf('https-get') < 0) {
    return '该条目不是 HTTP 可拉流资源';
  }
  const ext: string = fileExtension(name);
  if (ext.length > 0) { return '暂不支持 ' + ext + ' 格式的在线播放'; }
  if (mime.length > 0) { return '暂不支持 ' + mime + ' 类型的在线播放'; }
  return '暂不支持该条目的格式';
}

export function contentTypeForName(name: string): string {
  return CONTENT_TYPES.get(fileExtension(name)) ?? 'application/octet-stream';
}

export function parseIsoDurationMs(value: string): number {
  const text: string = value.trim().toUpperCase();
  if (!text.startsWith('P')) { return -1; }
  const body: string = text.substring(1);
  const t: number = body.indexOf('T');
  const dPart: string = t >= 0 ? body.substring(0, t) : body;
  const tPart: string = t >= 0 ? body.substring(t + 1) : '';
  let ms: number = 0;
  const dm: RegExpMatchArray | null = dPart.match(/(\d+)D/);
  if (dm !== null) { ms += Number(dm[1]) * 86400000; }
  const hm: RegExpMatchArray | null = tPart.match(/(\d+)H/);
  if (hm !== null) { ms += Number(hm[1]) * 3600000; }
  const mm: RegExpMatchArray | null = tPart.match(/(\d+)M/);
  if (mm !== null) { ms += Number(mm[1]) * 60000; }
  const sm: RegExpMatchArray | null = tPart.match(/(\d+(?:\.\d+)?)S/);
  if (sm !== null) { ms += Math.round(Number(sm[1]) * 1000); }
  return ms > 0 ? ms : -1;
}

export function formatSize(size: number): string {
  if (!Number.isFinite(size) || size < 0) { return ''; }
  if (size < 1024) { return size + ' B'; }
  if (size < 1024 * 1024) { return (size / 1024).toFixed(1) + ' KB'; }
  if (size < 1024 * 1024 * 1024) { return (size / (1024 * 1024)).toFixed(1) + ' MB'; }
  return (size / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
}

export function formatMtime(mtimeMs: number): string {
  if (!Number.isFinite(mtimeMs) || mtimeMs <= 0) { return ''; }
  const d: Date = new Date(mtimeMs);
  return d.getFullYear() + '-' + (d.getMonth() + 1).toString().padStart(2, '0') + '-' +
    d.getDate().toString().padStart(2, '0');
}

export function formatDurationShort(durationMs: number): string {
  if (!Number.isFinite(durationMs) || durationMs <= 0) { return ''; }
  const s: number = Math.floor(durationMs / 1000);
  const h: number = Math.floor(s / 3600);
  const m: string = Math.floor((s % 3600) / 60).toString().padStart(2, '0');
  const sec: string = (s % 60).toString().padStart(2, '0');
  return h > 0 ? h + ':' + m + ':' + sec : m + ':' + sec;
}

export function hostLabel(value: string): string {
  try { return new url.URL(value).host; } catch (_err) { return value; }
}
