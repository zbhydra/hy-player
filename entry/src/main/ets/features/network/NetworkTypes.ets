/**
 * W2-F8 network-source contracts (WebDAV + DLNA/UPnP browse/play).
 *
 * Scope: data models, validation helpers and user-facing failure categories.
 * No UI, no persistence and no credentials live in this file.
 *
 * Security notes (docs/ARCHITECTURE.md §9.7/§9.9, research 08 N-08/N-10):
 * - XML is pre-scanned for DTD/ENTITY/XInclude and parsed with
 *   supportDoctype=false; callers must not skip that check.
 * - URLs returned by a server (WebDAV href, DLNA LOCATION/res) are resolved
 *   and validated before use; loopback is only accepted for manually entered
 *   test servers, never for SSDP-discovered devices.
 * - Passwords/tokens never enter logs, JSON or route params.
 */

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

/** Persisted WebDAV server metadata. The password is stored via CredentialStore. */
export class WebDavServerRecord {
  id: string = '';
  name: string = '';
  url: string = '';
  username: string = '';
  createdAt: number = 0;
  assetCredentialMayExist: boolean = true;

  static copy(source: WebDavServerRecord): WebDavServerRecord {
    const record: WebDavServerRecord = new WebDavServerRecord();
    record.id = source.id;
    record.name = source.name;
    record.url = source.url;
    record.username = source.username;
    record.createdAt = source.createdAt;
    record.assetCredentialMayExist = source.assetCredentialMayExist;
    return record;
  }
}

/** One browsable WebDAV/DLNA entry. */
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
    if (this.id.length > 0) {
      return this.id;
    }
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

  key(): string {
    if (this.usn.length > 0) {
      return this.usn;
    }
    return this.location;
  }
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

/** Local names are compared without XML prefixes (D:, d:, lp1: are all valid). */
export function xmlLocalName(name: string): string {
  const colon: number = name.lastIndexOf(':');
  return (colon >= 0 ? name.substring(colon + 1) : name).trim();
}

/** Pre-scan every server-provided XML document before handing it to the parser. */
export function assertNoDtdOrEntities(text: string): void {
  const upper: string = text.toUpperCase();
  if (upper.indexOf('<!DOCTYPE') >= 0 || upper.indexOf('<!ENTITY') >= 0 ||
    upper.indexOf('XINCLUDE') >= 0) {
    throw new NetworkFailure(NetworkFailureKind.XML, '响应包含不允许的 DTD/实体，已拒绝解析');
  }
}

export function xmlEscape(value: string): string {
  let out: string = '';
  for (let i = 0; i < value.length; i++) {
    const ch: string = value.charAt(i);
    if (ch === '&') {
      out += '&amp;';
    } else if (ch === '<') {
      out += '&lt;';
    } else if (ch === '>') {
      out += '&gt;';
    } else if (ch === '"') {
      out += '&quot;';
    } else if (ch === '\'') {
      out += '&apos;';
    } else {
      out += ch;
    }
  }
  return out;
}

/** SOAP Result may arrive as escaped markup; decode the five predefined entities. */
export function decodeXmlEntities(value: string): string {
  let out: string = value;
  out = out.split('&lt;').join('<');
  out = out.split('&gt;').join('>');
  out = out.split('&quot;').join('"');
  out = out.split('&apos;').join('\'');
  out = out.split('&amp;').join('&');
  return out;
}

export function isHttpUrl(value: string): boolean {
  const lower: string = value.toLowerCase();
  return lower.indexOf('http://') === 0 || lower.indexOf('https://') === 0;
}

function ipv4Parts(host: string): number[] {
  const parts: string[] = host.split('.');
  if (parts.length !== 4) {
    return [];
  }
  const out: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].length === 0 || parts[i].length > 3) {
      return [];
    }
    const value: number = Number(parts[i]);
    if (!Number.isFinite(value) || value < 0 || value > 255 || Math.floor(value) !== value) {
      return [];
    }
    out.push(value);
  }
  return out;
}

function isPrivateIpv4(host: string, allowLoopback: boolean): boolean {
  const parts: number[] = ipv4Parts(host);
  if (parts.length !== 4) {
    return false;
  }
  if (parts[0] === 10) {
    return true;
  }
  if (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31) {
    return true;
  }
  if (parts[0] === 192 && parts[1] === 168) {
    return true;
  }
  // 169.254.0.0/16 (including 169.254.169.254 metadata) is rejected.
  if (allowLoopback && parts[0] === 127) {
    return true;
  }
  return false;
}

function isPrivateIpv6(host: string, allowLoopback: boolean): boolean {
  const lower: string = host.toLowerCase();
  if (allowLoopback && (lower === '::1' || lower === '0:0:0:0:0:0:0:1')) {
    return true;
  }
  if (lower.indexOf('fe80:') === 0 || lower.indexOf('fc') === 0 || lower.indexOf('fd') === 0) {
    return true;
  }
  if (lower.indexOf('::ffff:') === 0) {
    return isPrivateIpv4(lower.substring(7), allowLoopback);
  }
  return false;
}

/**
 * DLNA LOCATION/res validation: only private/link-local addresses. Loopback is
 * allowed only for a manually entered mock/test server, never for SSDP.
 */
export function isPrivateHost(host: string, allowLoopback: boolean): boolean {
  if (host.length === 0) {
    return false;
  }
  if (host.indexOf(':') >= 0) {
    return isPrivateIpv6(host, allowLoopback);
  }
  if (ipv4Parts(host).length === 4) {
    return isPrivateIpv4(host, allowLoopback);
  }
  if (allowLoopback && host.toLowerCase() === 'localhost') {
    return true;
  }
  return false;
}

/** WebDAV server URL: http/https, no userinfo, no fragment, absolute host. */
export function validateWebDavUrl(value: string): string {
  const text: string = value.trim();
  if (text.length === 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '请输入 WebDAV 地址');
  }
  if (text.length > 2048) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '地址过长');
  }
  if (!isHttpUrl(text)) {
    throw new NetworkFailure(NetworkFailureKind.UNSUPPORTED, '仅支持 http:// 或 https:// 地址');
  }
  let parsed: url.URL;
  try {
    parsed = new url.URL(text);
  } catch (err) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '地址格式无效');
  }
  if (parsed.username.length > 0 || parsed.password.length > 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '请勿把用户名/密码写进地址，使用独立输入框');
  }
  if (parsed.hash.length > 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '地址不能包含 #fragment');
  }
  if (parsed.hostname.length === 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, '地址缺少主机名');
  }
  let normalized: string = parsed.href;
  if (parsed.pathname.length === 0) {
    normalized += '/';
  } else if (!parsed.pathname.endsWith('/') && parsed.search.length === 0) {
    normalized += '/';
  }
  return normalized;
}

/** Normalize a browsable root (always a trailing slash so href prefixes work). */
export function normalizeDirectoryUrl(value: string): string {
  let out: string = value.trim();
  if (out.length === 0) {
    return out;
  }
  const query: number = out.indexOf('?');
  if (query >= 0) {
    out = out.substring(0, query);
  }
  if (!out.endsWith('/')) {
    out += '/';
  }
  return out;
}

/** Decode a path segment; malformed percent escapes are kept as-is. */
export function safeDecode(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (err) {
    return value;
  }
}

export function pathTraversalSafe(path: string): boolean {
  const segments: string[] = path.split('/');
  for (let i = 0; i < segments.length; i++) {
    if (segments[i] === '..' || segments[i].indexOf('\u0000') >= 0) {
      return false;
    }
  }
  return true;
}

const VIDEO_EXTENSIONS: string[] = [
  '.mp4', '.mkv', '.ts', '.m2ts', '.mts', '.mov', '.avi', '.wmv', '.flv', '.webm',
  '.m4v', '.3gp', '.mpg', '.mpeg', '.vob', '.rmvb', '.rm', '.asf'
];
const AUDIO_EXTENSIONS: string[] = [
  '.mp3', '.flac', '.aac', '.m4a', '.wav', '.ogg', '.opus', '.wma', '.ape', '.alac'
];

export function fileExtension(name: string): string {
  const dot: number = name.lastIndexOf('.');
  if (dot < 0) {
    return '';
  }
  return name.substring(dot).toLowerCase();
}

export function isPlayableMedia(name: string, mime: string, protocolInfo: string,
  upnpClass: string): boolean {
  const ext: string = fileExtension(name);
  if (VIDEO_EXTENSIONS.indexOf(ext) >= 0 || AUDIO_EXTENSIONS.indexOf(ext) >= 0) {
    return true;
  }
  const lowerMime: string = mime.toLowerCase();
  if (lowerMime.indexOf('video/') === 0 || lowerMime.indexOf('audio/') === 0) {
    return true;
  }
  const lowerProtocol: string = protocolInfo.toLowerCase();
  if (lowerProtocol.indexOf(':video/') >= 0 || lowerProtocol.indexOf(':audio/') >= 0) {
    return true;
  }
  const lowerClass: string = upnpClass.toLowerCase();
  return lowerClass.indexOf('videoitem') >= 0 || lowerClass.indexOf('audioitem') >= 0;
}

export function unsupportedReason(name: string, mime: string, protocolInfo: string): string {
  const lowerProtocol: string = protocolInfo.toLowerCase();
  if (lowerProtocol.length > 0 && lowerProtocol.indexOf('http-get') < 0 &&
    lowerProtocol.indexOf('https-get') < 0) {
    return '该条目不是 HTTP 可拉流资源';
  }
  const ext: string = fileExtension(name);
  if (ext.length > 0) {
    return '暂不支持 ' + ext + ' 格式的在线播放';
  }
  if (mime.length > 0) {
    return '暂不支持 ' + mime + ' 类型的在线播放';
  }
  return '暂不支持该条目的格式';
}

export function contentTypeForName(name: string): string {
  const ext: string = fileExtension(name);
  if (ext === '.mp4' || ext === '.m4v' || ext === '.mov') {
    return 'video/mp4';
  }
  if (ext === '.mkv') {
    return 'video/x-matroska';
  }
  if (ext === '.ts' || ext === '.m2ts' || ext === '.mts') {
    return 'video/mp2t';
  }
  if (ext === '.webm') {
    return 'video/webm';
  }
  if (ext === '.mp3') {
    return 'audio/mpeg';
  }
  if (ext === '.flac') {
    return 'audio/flac';
  }
  if (ext === '.m4a' || ext === '.aac') {
    return 'audio/mp4';
  }
  if (ext === '.wav') {
    return 'audio/wav';
  }
  if (ext === '.ogg' || ext === '.opus') {
    return 'audio/ogg';
  }
  return 'application/octet-stream';
}

export function parseIsoDurationMs(value: string): number {
  const text: string = value.trim().toUpperCase();
  if (text.length === 0 || text.indexOf('P') !== 0) {
    return -1;
  }
  const body: string = text.substring(1);
  const tIndex: number = body.indexOf('T');
  const datePart: string = tIndex >= 0 ? body.substring(0, tIndex) : body;
  const timePart: string = tIndex >= 0 ? body.substring(tIndex + 1) : '';
  let ms: number = 0;
  const dayMatch: RegExpMatchArray | null = datePart.match(/(\d+)D/);
  if (dayMatch !== null) {
    ms += Number(dayMatch[1]) * 86400000;
  }
  const hourMatch: RegExpMatchArray | null = timePart.match(/(\d+)H/);
  if (hourMatch !== null) {
    ms += Number(hourMatch[1]) * 3600000;
  }
  const minMatch: RegExpMatchArray | null = timePart.match(/(\d+)M/);
  if (minMatch !== null) {
    ms += Number(minMatch[1]) * 60000;
  }
  const secMatch: RegExpMatchArray | null = timePart.match(/(\d+(?:\.\d+)?)S/);
  if (secMatch !== null) {
    ms += Math.round(Number(secMatch[1]) * 1000);
  }
  return ms > 0 ? ms : -1;
}

export function formatSize(size: number): string {
  if (size < 0) {
    return '';
  }
  if (size < 1024) {
    return size + ' B';
  }
  if (size < 1024 * 1024) {
    return (size / 1024).toFixed(1) + ' KB';
  }
  if (size < 1024 * 1024 * 1024) {
    return (size / (1024 * 1024)).toFixed(1) + ' MB';
  }
  return (size / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
}

export function formatMtime(mtimeMs: number): string {
  if (mtimeMs <= 0) {
    return '';
  }
  const date: Date = new Date(mtimeMs);
  const year: number = date.getFullYear();
  const month: string = (date.getMonth() + 1 < 10 ? '0' : '') + (date.getMonth() + 1);
  const day: string = (date.getDate() < 10 ? '0' : '') + date.getDate();
  return year + '-' + month + '-' + day;
}

export function formatDurationShort(durationMs: number): string {
  if (durationMs <= 0) {
    return '';
  }
  const totalSeconds: number = Math.floor(durationMs / 1000);
  const hours: number = Math.floor(totalSeconds / 3600);
  const minutes: number = Math.floor((totalSeconds % 3600) / 60);
  const seconds: number = totalSeconds % 60;
  const mm: string = (minutes < 10 ? '0' : '') + minutes;
  const ss: string = (seconds < 10 ? '0' : '') + seconds;
  if (hours > 0) {
    return hours + ':' + mm + ':' + ss;
  }
  return mm + ':' + ss;
}

export function hostLabel(value: string): string {
  try {
    const parsed: url.URL = new url.URL(value);
    return parsed.host;
  } catch (err) {
    return value;
  }
}
