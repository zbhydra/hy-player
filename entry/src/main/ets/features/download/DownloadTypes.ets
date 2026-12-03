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

  constructor(key: string) {
    super(key);
    this.name = 'DownloadFailure';
    this.key = key;
  }
}

/** Persisted queue record. Header credentials are deliberately absent. */
export class DownloadRecord {
  id: string = '';
  title: string = '';
  /** Display/original name; the on-disk name is id + extension. */
  fileName: string = '';
  url: string = '';
  filePath: string = '';
  state: string = DownloadState.QUEUED;
  bytes: number = 0;
  total: number = 0;
  errorKey: string = '';
  errorCode: number = 0;
  createdAt: number = 0;
  updatedAt: number = 0;
  completedAt: number = 0;
  mediaId: string = '';
  sha256: string = '';
  expectedSha256: string = '';
  mime: string = '';
  mediaType: string = '';
  extension: string = '';
  source: string = '';
  /** 'system' for request.downloadFile, 'stream' for the foreground fallback. */
  transport: string = '';
  resumeEtag: string = '';
  finalizePending: boolean = false;
  removePending: boolean = false;
  interrupted: boolean = false;
  retryCount: number = 0;
}

export class DownloadRequest {
  url: string = '';
  title: string = '';
  fileName: string = '';
  mime: string = '';
  size: number = 0;
  /**
   * Optional auth headers (for example WebDAV Basic). Kept in memory for the
   * transport; never written to downloads.json.
   */
  header: Record<string, string> | undefined = undefined;
  expectedSha256: string = '';
  source: string = '';
}

export class ValidatedDownload {
  url: string = '';
  title: string = '';
  fileName: string = '';
  extension: string = '';
  mime: string = '';
  mediaType: string = MediaType.OTHER;
}

function queryLooksSensitive(search: string): boolean {
  if (search.length < 2) {
    return false;
  }
  const keys: string[] = ['token', 'access_token', 'accesstoken', 'auth', 'authorization',
    'signature', 'sig', 'key', 'apikey', 'api_key', 'password', 'passwd', 'pwd', 'secret',
    'credential', 'credentials', 'x-amz-credential', 'x-amz-signature', 'x-amz-security-token',
    'x-goog-credential', 'x-goog-signature', 'x-goog-security-token'];
  // Semicolon-separated query parameters are parsed as auth by some servers;
  // reject them rather than trying to mirror every backend's parser.
  if (search.indexOf(';') >= 0) {
    return true;
  }
  const parts: string[] = search.substring(1).split('&');
  for (let i = 0; i < parts.length; i++) {
    const eq: number = parts[i].indexOf('=');
    if (eq <= 0) {
      continue;
    }
    let name: string = parts[i].substring(0, eq).toLowerCase();
    // Decode repeatedly: a backend may decode again after us, so %252574oken
    // must not become token only on the server side.
    for (let d = 0; d < 3; d++) {
      let next: string = name;
      try {
        next = decodeURIComponent(name).toLowerCase();
      } catch (err) {
        return true;
      }
      if (next === name) {
        break;
      }
      name = next;
    }
    if (keys.indexOf(name) >= 0) {
      return true;
    }
    if (name.indexOf('%') >= 0) {
      return true;
    }
    if (name.indexOf('token') >= 0 || name.indexOf('secret') >= 0 ||
      name.indexOf('credential') >= 0 || name.indexOf('signature') >= 0 ||
      name.indexOf('password') >= 0 || name.indexOf('passwd') >= 0 ||
      name.indexOf('apikey') >= 0 || name.indexOf('api_key') >= 0 ||
      name.indexOf('auth') >= 0) {
      return true;
    }
    if (name.endsWith('_token') || name.endsWith('-token') ||
      name.endsWith('_secret') || name.endsWith('-secret') ||
      name.endsWith('_signature') || name.endsWith('-signature')) {
      return true;
    }
  }
  return false;
}

function mimeExtension(mime: string): string {
  const lower: string = mime.toLowerCase();
  if (lower.indexOf('video/mp4') >= 0) {
    return 'mp4';
  }
  if (lower.indexOf('video/x-matroska') >= 0) {
    return 'mkv';
  }
  if (lower.indexOf('video/webm') >= 0) {
    return 'webm';
  }
  if (lower.indexOf('video/mp2t') >= 0) {
    return 'ts';
  }
  if (lower.indexOf('audio/mpeg') >= 0) {
    return 'mp3';
  }
  if (lower.indexOf('audio/mp4') >= 0 || lower.indexOf('audio/x-m4a') >= 0) {
    return 'm4a';
  }
  if (lower.indexOf('audio/flac') >= 0) {
    return 'flac';
  }
  if (lower.indexOf('audio/wav') >= 0) {
    return 'wav';
  }
  if (lower.indexOf('audio/ogg') >= 0) {
    return 'ogg';
  }
  return '';
}

function mimeMediaType(mime: string): string {
  const lower: string = mime.toLowerCase();
  if (lower.indexOf('video/') === 0) {
    return MediaType.VIDEO;
  }
  if (lower.indexOf('audio/') === 0) {
    return MediaType.AUDIO;
  }
  return MediaType.OTHER;
}

function displayNameFromUrl(parsed: url.URL): string {
  const path: string = parsed.pathname;
  const slash: number = path.lastIndexOf('/');
  let name: string = slash >= 0 ? path.substring(slash + 1) : path;
  try {
    name = decodeURIComponent(name);
  } catch (err) {
    // Keep the raw segment when the escape sequence is malformed.
  }
  name = sanitizeBaseName(name);
  if (name === 'media' || name.length === 0) {
    return 'download';
  }
  return name;
}

/**
 * Reject values the offline path cannot safely represent or that would store a
 * bearer credential in downloads.json. The on-disk name never comes from here;
 * the caller uses the generated task id + extension.
 */
export function validateDownload(request: DownloadRequest): ValidatedDownload {
  const text: string = request.url.trim();
  if (text.length === 0) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (text.length > MAX_URL_LENGTH) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  const lowerText: string = text.toLowerCase();
  if (lowerText.indexOf('http://') !== 0 && lowerText.indexOf('https://') !== 0) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_SCHEME);
  }
  let parsed: url.URL;
  try {
    parsed = new url.URL(text);
  } catch (err) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (parsed.username.length > 0 || parsed.password.length > 0) {
    throw new DownloadFailure(DownloadErrorKey.CREDENTIALS_IN_URL);
  }
  if (parsed.hostname.length === 0) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (parsed.hash.length > 0) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (parsed.pathname.length === 0 || parsed.pathname.endsWith('/')) {
    throw new DownloadFailure(DownloadErrorKey.INVALID_URL);
  }
  if (queryLooksSensitive(parsed.search)) {
    throw new DownloadFailure(DownloadErrorKey.SENSITIVE_QUERY);
  }

  let fileName: string = request.fileName.trim();
  if (fileName.length === 0) {
    fileName = displayNameFromUrl(parsed);
  }
  fileName = sanitizeBaseName(fileName);
  if (fileName.length > MAX_DISPLAY_NAME) {
    const ext: string = extensionOf(fileName);
    const base: string = stripExtension(fileName).substring(0, MAX_DISPLAY_NAME - ext.length - 1);
    fileName = ext.length > 0 ? base + '.' + ext : base;
  }
  const mime: string = request.mime.trim().toLowerCase();
  if (mime.indexOf('mpegurl') >= 0) {
    throw new DownloadFailure(DownloadErrorKey.HLS);
  }
  if (mime.indexOf('dash+xml') >= 0) {
    throw new DownloadFailure(DownloadErrorKey.DASH);
  }
  let ext: string = extensionOf(fileName);
  if (ext.length === 0) {
    const urlName: string = displayNameFromUrl(parsed);
    ext = extensionOf(urlName);
  }
  if (ext.length === 0) {
    ext = mimeExtension(mime);
  }
  if (ext.length > 0 && extensionOf(fileName).length === 0) {
    fileName = fileName + '.' + ext;
  }
  if (ext === 'm3u8' || ext === 'm3u') {
    throw new DownloadFailure(DownloadErrorKey.HLS);
  }
  if (ext === 'mpd') {
    throw new DownloadFailure(DownloadErrorKey.DASH);
  }
  if (ext.length === 0 || ext.length > 8 || ext.indexOf('/') >= 0) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE);
  }
  let mediaType: string = mediaTypeFromName(fileName);
  if (mediaType === MediaType.OTHER) {
    mediaType = mimeMediaType(mime);
  }
  if (mediaType !== MediaType.VIDEO && mediaType !== MediaType.AUDIO) {
    throw new DownloadFailure(DownloadErrorKey.UNSUPPORTED_TYPE);
  }

  const validated: ValidatedDownload = new ValidatedDownload();
  validated.url = parsed.href;
  validated.fileName = fileName;
  validated.title = request.title.trim().length > 0 ? request.title.trim() : stripExtension(fileName);
  if (validated.title.length > MAX_DISPLAY_NAME) {
    validated.title = validated.title.substring(0, MAX_DISPLAY_NAME);
  }
  validated.extension = ext;
  validated.mime = mime;
  validated.mediaType = mediaType;
  return validated;
}

/** Optional SHA-256 input: 64 hex characters, case-insensitive. */
export function normalizeChecksum(value: string): string {
  const clean: string = value.trim().toLowerCase();
  if (clean.length === 0) {
    return '';
  }
  if (clean.length !== 64) {
    throw new DownloadFailure(DownloadErrorKey.CHECKSUM_FORMAT);
  }
  for (let i = 0; i < clean.length; i++) {
    const code: number = clean.charCodeAt(i);
    const digit: boolean = code >= 48 && code <= 57;
    const lower: boolean = code >= 97 && code <= 102;
    if (!digit && !lower) {
      throw new DownloadFailure(DownloadErrorKey.CHECKSUM_FORMAT);
    }
  }
  return clean;
}

export function formatDownloadBytes(bytes: number): string {
  if (bytes <= 0) {
    return '0 B';
  }
  if (bytes < 1024) {
    return bytes + ' B';
  }
  const kb: number = bytes / 1024;
  if (kb < 1024) {
    return kb.toFixed(kb >= 100 ? 0 : 1) + ' KB';
  }
  const mb: number = kb / 1024;
  if (mb < 1024) {
    return mb.toFixed(mb >= 100 ? 0 : 1) + ' MB';
  }
  const gb: number = mb / 1024;
  return gb.toFixed(1) + ' GB';
}

export function downloadProgressPercent(record: DownloadRecord): number {
  if (record.state === DownloadState.COMPLETED) {
    return 100;
  }
  if (record.total <= 0 || record.bytes <= 0) {
    return 0;
  }
  const percent: number = Math.floor(record.bytes * 100 / record.total);
  return percent < 0 ? 0 : (percent > 99 ? 99 : percent);
}
