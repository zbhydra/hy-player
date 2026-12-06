import { url } from '@kit.ArkTS';
import { extensionOf, mediaTypeFromName, sanitizeBaseName, stripExtension } from '../library/Formatters';
import { MediaType } from '../../data/LibraryRepository';

const MAX_URL_LENGTH: number = 8192;
const MAX_DISPLAY_NAME: number = 160;

export class DownloadState {
  static readonly QUEUED: string = 'queued';
  static readonly RUNNING: string = 'running';
  static readonly PAUSED: string = 'paused';
  static readonly COMPLETED: string = 'completed';
  static readonly FAILED: string = 'failed';
}

export class DownloadErrorKey {
  static readonly INVALID_URL: string = 'invalid_url';
  static readonly UNSUPPORTED_SCHEME: string = 'unsupported_scheme';
  static readonly CREDENTIALS_IN_URL: string = 'credentials_in_url';
  static readonly SENSITIVE_QUERY: string = 'sensitive_query';
  static readonly UNSUPPORTED_TYPE: string = 'unsupported_type';
  static readonly HLS: string = 'hls';
  static readonly DASH: string = 'dash';
  static readonly DUPLICATE: string = 'duplicate';
  static readonly TASK_LIMIT: string = 'task_limit';
  static readonly SPACE: string = 'space';
  static readonly CHECKSUM_FORMAT: string = 'checksum_format';
  static readonly CHECKSUM: string = 'checksum';
  static readonly SIZE: string = 'size';
  static readonly FILE: string = 'file';
  static readonly PATH: string = 'path';
  static readonly SERVICE: string = 'service';
  static readonly NETWORK: string = 'network';
  static readonly NETWORK_DISABLED: string = 'networkDisabled';
  static readonly WIFI: string = 'wifi';
  static readonly SAVE: string = 'save';
  static readonly LIBRARY: string = 'library';
  static readonly HTTP_403: string = 'http_403';
  static readonly HTTP_404: string = 'http_404';
  static readonly SERVER: string = 'server';
  static readonly INTERRUPTED: string = 'interrupted';
  static readonly UNKNOWN: string = 'unknown';
}

export class DownloadFailure extends Error {
  key: string;
  constructor(key: string) { super(key); this.name = 'DownloadFailure'; this.key = key; }
}

export class DownloadRecord {
  id: string = ''; title: string = ''; fileName: string = ''; url: string = ''; filePath: string = '';
  state: string = DownloadState.QUEUED; bytes: number = 0; total: number = 0; errorKey: string = '';
  errorCode: number = 0; createdAt: number = 0; updatedAt: number = 0; completedAt: number = 0;
  mediaId: string = ''; sha256: string = ''; expectedSha256: string = ''; mime: string = '';
  mediaType: string = ''; extension: string = ''; source: string = ''; transport: string = '';
  resumeEtag: string = ''; finalizePending: boolean = false; removePending: boolean = false;
  interrupted: boolean = false; retryCount: number = 0;
}

export class DownloadRequest {
  url: string = ''; title: string = ''; fileName: string = ''; mime: string = ''; size: number = 0;
  header: Record<string, string> | undefined = undefined; expectedSha256: string = ''; source: string = '';
}

export class ValidatedDownload {
  url: string = ''; title: string = ''; fileName: string = ''; extension: string = '';
  mime: string = ''; mediaType: string = MediaType.OTHER;
}

const SENSITIVE_KEYS: Set<string> = new Set<string>([
  'token', 'access_token', 'accesstoken', 'auth', 'authorization', 'signature', 'sig', 'key',
  'apikey', 'api_key', 'password', 'passwd', 'pwd', 'secret', 'credential', 'credentials',
  'x-amz-credential', 'x-amz-signature', 'x-amz-security-token',
  'x-goog-credential', 'x-goog-signature', 'x-goog-security-token'
]);
const SENSITIVE_SUB: string[] = ['token', 'secret', 'credential', 'signature', 'password', 'passwd', 'apikey', 'api_key', 'auth'];
const MIME_EXT: Array<[string, string]> = [
  ['video/mp4', 'mp4'], ['video/x-matroska', 'mkv'], ['video/webm', 'webm'], ['video/mp2t', 'ts'],
  ['audio/mpeg', 'mp3'], ['audio/mp4', 'm4a'], ['audio/x-m4a', 'm4a'], ['audio/flac', 'flac'],
  ['audio/wav', 'wav'], ['audio/ogg', 'ogg']
];

function queryLooksSensitive(search: string): boolean {
  if (search.length < 2) { return false; }
  if (search.indexOf(';') >= 0) { return true; }
  for (const part of search.substring(1).split('&')) {
    const eq: number = part.indexOf('=');
    if (eq <= 0) { continue; }
    let name: string = part.substring(0, eq).toLowerCase();
    for (let d = 0; d < 3; d++) {
      let next: string = name;
      try { next = decodeURIComponent(name).toLowerCase(); } catch (_err) { return true; }
      if (next === name) { break; }
      name = next;
    }
    if (SENSITIVE_KEYS.has(name) || name.indexOf('%') >= 0 ||
      SENSITIVE_SUB.some((s: string): boolean => name.indexOf(s) >= 0)) { return true; }
  }
  return false;
}

function mimeExtension(mime: string): string {
  const low: string = mime.toLowerCase();
  for (let i = 0; i < MIME_EXT.length; i++) {
    if (low.indexOf(MIME_EXT[i][0]) >= 0) { return MIME_EXT[i][1]; }
  }
  return '';
}

function displayNameFromUrl(parsed: url.URL): string {
  const path: string = parsed.pathname;
  let name: string = path.substring(path.lastIndexOf('/') + 1);
  try { name = decodeURIComponent(name); } catch (_err) {}
  name = sanitizeBaseName(name);
  return name === 'media' || name.length === 0 ? 'download' : name;
}

export function validateDownload(request: DownloadRequest): ValidatedDownload {
  const text: string = request.url.trim();
  if (text.length === 0 || text.length > MAX_URL_LENGTH) { throw new DownloadFailure(DownloadErrorKey.INVALID_URL); }
  const lowerText: string = text.toLowerCase();
  if (!lowerText.startsWith('http://') && !lowerText.startsWith('https://')) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_SCHEME);
  }
  let parsed: url.URL;
  try { parsed = new url.URL(text); } catch (_err) { throw new DownloadFailure(DownloadErrorKey.INVALID_URL); }
  if (parsed.username.length > 0 || parsed.password.length > 0) {
    throw new DownloadFailure(DownloadErrorKey.CREDENTIALS_IN_URL);
  }
  if (parsed.hostname.length === 0 || parsed.hash.length > 0 || parsed.pathname.length === 0 || parsed.pathname.endsWith('/')) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (queryLooksSensitive(parsed.search)) { throw new DownloadFailure(DownloadErrorKey.SENSITIVE_QUERY); }

  let fileName: string = sanitizeBaseName(request.fileName.trim() || displayNameFromUrl(parsed));
  if (fileName.length > MAX_DISPLAY_NAME) {
    const ext0: string = extensionOf(fileName);
    const base: string = stripExtension(fileName).substring(0, MAX_DISPLAY_NAME - ext0.length - 1);
    fileName = ext0.length > 0 ? base + '.' + ext0 : base;
  }
  const mime: string = request.mime.trim().toLowerCase();
  if (mime.indexOf('mpegurl') >= 0) { throw new DownloadFailure(DownloadErrorKey.HLS); }
  if (mime.indexOf('dash+xml') >= 0) { throw new DownloadFailure(DownloadErrorKey.DASH); }
  let ext: string = extensionOf(fileName) || extensionOf(displayNameFromUrl(parsed)) || mimeExtension(mime);
  if (ext.length > 0 && extensionOf(fileName).length === 0) { fileName = fileName + '.' + ext; }
  if (ext === 'm3u8' || ext === 'm3u') { throw new DownloadFailure(DownloadErrorKey.HLS); }
  if (ext === 'mpd') { throw new DownloadFailure(DownloadErrorKey.DASH); }
  if (ext.length === 0 || ext.length > 8 || ext.indexOf('/') >= 0) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE);
  }
  let mediaType: string = mediaTypeFromName(fileName);
  if (mediaType === MediaType.OTHER) {
    mediaType = mime.startsWith('video/') ? MediaType.VIDEO : (mime.startsWith('audio/') ? MediaType.AUDIO : MediaType.OTHER);
  }
  if (mediaType !== MediaType.VIDEO && mediaType !== MediaType.AUDIO) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE);
  }
  const v: ValidatedDownload = new ValidatedDownload();
  v.url = parsed.href; v.fileName = fileName;
  v.title = (request.title.trim() || stripExtension(fileName)).substring(0, MAX_DISPLAY_NAME);
  v.extension = ext; v.mime = mime; v.mediaType = mediaType;
  return v;
}

export function normalizeChecksum(value: string): string {
  const clean: string = value.trim().toLowerCase();
  if (clean.length === 0) { return ''; }
  if (!/^[0-9a-f]{64}$/.test(clean)) { throw new DownloadFailure(DownloadErrorKey.CHECKSUM_FORMAT); }
  return clean;
}

export function formatDownloadBytes(bytes: number): string {
  if (bytes <= 0) { return '0 B'; }
  if (bytes < 1024) { return bytes + ' B'; }
  const kb: number = bytes / 1024;
  if (kb < 1024) { return kb.toFixed(kb >= 100 ? 0 : 1) + ' KB'; }
  const mb: number = kb / 1024;
  return mb < 1024 ? mb.toFixed(mb >= 100 ? 0 : 1) + ' MB' : (mb / 1024).toFixed(1) + ' GB';
}

export function downloadProgressPercent(record: DownloadRecord): number {
  if (record.state === DownloadState.COMPLETED) { return 100; }
  if (record.total <= 0 || record.bytes <= 0) { return 0; }
  return Math.max(0, Math.min(99, Math.floor(record.bytes * 100 / record.total)));
}
