import { Want } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { fileUri } from '@kit.CoreFileKit';
import {
  ExternalOpenError,
  ExternalOpenKind,
  ExternalOpenParseResult,
  ExternalOpenRequest
} from './ExternalOpenTypes';

const MAX_URI_LENGTH: number = 8192;
const MAX_TITLE_LENGTH: number = 256;
const MAX_START_MS: number = 7 * 24 * 60 * 60 * 1000;
const APP_FILE_AUTHORITY: string = 'com.hy.player';
const LOCAL_FILE_AUTHORITIES: string[] = ['', 'localhost', 'docs', 'media', APP_FILE_AUTHORITY];

/**
 * Open With / deep-link parser.
 *
 * Security invariants (X-12/G-27):
 * - scheme/host/path allowlist, never a blacklist
 * - one percent-decode; reject encoded/double-encoded traversal, NUL, CRLF,
 *   backslashes and control characters
 * - no userinfo in any URI (never accept user:pass@host)
 * - file/content grants arrive through Want.uri; a deep-link target uses http/https
 * - no path is built by concatenation; the validated URI string is handed to
 *   fs.open and the platform enforces the read grant
 */
export class ExternalOpenParser {
  static parseWant(want: Want): ExternalOpenParseResult {
    let parameters: Record<string, Object> | undefined = want.parameters;
    const titleOverride: string = ExternalOpenParser.parameterString(parameters, 'title');
    const startOverride: number = ExternalOpenParser.parameterStartMs(parameters);

    const wantUri: string = typeof want.uri === 'string' ? want.uri : '';
    if (wantUri.length > 0) {
      return ExternalOpenParser.parseUri(wantUri, 'want.uri', titleOverride, startOverride);
    }
    const parameterUrl: string = ExternalOpenParser.parameterString(parameters, 'url');
    if (parameterUrl.length > 0) {
      return ExternalOpenParser.parseUri(parameterUrl, 'want.parameters.url', titleOverride, startOverride);
    }
    const parameterUri: string = ExternalOpenParser.parameterString(parameters, 'uri');
    if (parameterUri.length > 0) {
      return ExternalOpenParser.parseUri(parameterUri, 'want.parameters.uri', titleOverride, startOverride);
    }
    return ExternalOpenParser.failure(ExternalOpenError.INVALID);
  }

  private static parseUri(rawInput: string, source: string, titleOverride: string,
    startOverride: number): ExternalOpenParseResult {
    const raw: string = rawInput.trim();
    if (raw.length === 0 || raw.length > MAX_URI_LENGTH) {
      return ExternalOpenParser.failure(raw.length > MAX_URI_LENGTH ?
        ExternalOpenError.TOO_LARGE : ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasRawControl(raw) || raw.indexOf('\\') >= 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasEncodedTraversal(raw) || ExternalOpenParser.hasDoubleEncoding(raw)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }

    let parsed: url.URL;
    try {
      parsed = new url.URL(raw);
    } catch (err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }

    const scheme: string = parsed.protocol.toLowerCase();
    if (parsed.username.length > 0 || parsed.password.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.CREDENTIALS);
    }

    if (scheme === 'hyplayer:') {
      return ExternalOpenParser.parseDeepLink(parsed, titleOverride, startOverride);
    }
    if (scheme === 'file:' || scheme === 'content:') {
      if (source !== 'want.uri') {
        return ExternalOpenParser.failure(ExternalOpenError.PERMISSION);
      }
      return ExternalOpenParser.parseLocal(parsed, scheme, titleOverride, startOverride);
    }
    return ExternalOpenParser.failure(ExternalOpenError.SCHEME);
  }

  private static parseDeepLink(parsed: url.URL, titleOverride: string,
    startOverride: number): ExternalOpenParseResult {
    const host: string = parsed.host.toLowerCase();
    if (host !== 'open') {
      return ExternalOpenParser.failure(ExternalOpenError.HOST);
    }
    const path: string = parsed.pathname;
    if (path.length > 0 && path !== '/' && path !== '/play') {
      return ExternalOpenParser.failure(ExternalOpenError.PATH);
    }
    if (parsed.hash.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }

    let targetRaw: string = '';
    try {
      const target: string | null = parsed.searchParams.get('url');
      targetRaw = typeof target === 'string' ? target : '';
    } catch (err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (targetRaw.length === 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (targetRaw.length > MAX_URI_LENGTH) {
      return ExternalOpenParser.failure(ExternalOpenError.TOO_LARGE);
    }
    if (ExternalOpenParser.hasRawControl(targetRaw) || targetRaw.indexOf('\\') >= 0 ||
      ExternalOpenParser.hasEncodedTraversal(targetRaw) || ExternalOpenParser.hasDoubleEncoding(targetRaw)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }
    const lowerTarget: string = targetRaw.toLowerCase();
    if (lowerTarget.indexOf('/../') >= 0 || lowerTarget.endsWith('/..') ||
      lowerTarget.indexOf('/./') >= 0) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }

    let target: url.URL;
    try {
      target = new url.URL(targetRaw);
    } catch (err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    const targetScheme: string = target.protocol.toLowerCase();
    if (targetScheme !== 'http:' && targetScheme !== 'https:') {
      // Local files must arrive through a system Want/Open With grant, never
      // through a deep-link parameter.
      return ExternalOpenParser.failure(ExternalOpenError.SCHEME);
    }
    if (target.username.length > 0 || target.password.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.CREDENTIALS);
    }
    if (target.host.length === 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (target.hash.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    let decodedTargetPath: string = '';
    try {
      decodedTargetPath = decodeURIComponent(target.pathname);
    } catch (err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasDecodedUnsafe(decodedTargetPath)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }

    let title: string = titleOverride;
    if (title.length === 0) {
      try {
        const fromQuery: string | null = parsed.searchParams.get('title');
        title = typeof fromQuery === 'string' ? fromQuery : '';
      } catch (err) {
        title = '';
      }
    }
    const request: ExternalOpenRequest = new ExternalOpenRequest();
    request.kind = ExternalOpenKind.NETWORK;
    request.uri = targetRaw;
    request.target = target.host;
    request.title = ExternalOpenParser.sanitizeTitle(title, target.pathname);
    request.startMs = startOverride;
    request.source = 'deepLink';
    return ExternalOpenParser.success(request);
  }

  private static parseLocal(parsed: url.URL, scheme: string, titleOverride: string,
    startOverride: number): ExternalOpenParseResult {
    // A system file/content grant is a plain URI. Query/fragment parameters are
    // not part of the grant and are rejected rather than interpreted.
    if (parsed.search.length > 0 || parsed.hash.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasEncodedPathSeparator(parsed.toString())) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }
    if (scheme === 'file:') {
      const authority: string = parsed.host.toLowerCase();
      if (LOCAL_FILE_AUTHORITIES.indexOf(authority) < 0) {
        return ExternalOpenParser.failure(ExternalOpenError.FILE_NETWORK);
      }
      if (parsed.pathname.startsWith('//')) {
        return ExternalOpenParser.failure(ExternalOpenError.FILE_NETWORK);
      }
    }

    let decodedPath: string = '';
    try {
      decodedPath = decodeURIComponent(parsed.pathname);
    } catch (err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasDecodedUnsafe(decodedPath)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }
    if (decodedPath.length === 0 || decodedPath === '/') {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }

    let fileName: string = '';
    try {
      fileName = new fileUri.FileUri(parsed.toString()).name;
    } catch (err) {
      fileName = '';
    }
    if (fileName.length === 0) {
      const slash: number = decodedPath.lastIndexOf('/');
      fileName = slash >= 0 ? decodedPath.substring(slash + 1) : decodedPath;
    }

    const request: ExternalOpenRequest = new ExternalOpenRequest();
    request.kind = ExternalOpenKind.LOCAL;
    request.uri = parsed.toString();
    request.target = ExternalOpenParser.sanitizeTitle('', fileName);
    request.title = ExternalOpenParser.sanitizeTitle(titleOverride, fileName);
    request.startMs = startOverride;
    request.source = 'want.uri';
    return ExternalOpenParser.success(request);
  }

  private static sanitizeTitle(title: string, fallback: string): string {
    let clean: string = title.trim();
    if (clean.length === 0) {
      clean = fallback;
      const slash: number = clean.lastIndexOf('/');
      if (slash >= 0) {
        clean = clean.substring(slash + 1);
      }
      try {
        clean = decodeURIComponent(clean);
      } catch (err) {
        // Keep the raw tail; the title is display-only.
      }
    }
    let filtered: string = '';
    for (let i = 0; i < clean.length && filtered.length < MAX_TITLE_LENGTH; i++) {
      const code: number = clean.charCodeAt(i);
      if (code >= 0x20 && code !== 0x7f) {
        filtered += clean.charAt(i);
      }
    }
    return filtered.length > 0 ? filtered : 'media';
  }

  private static hasRawControl(value: string): boolean {
    for (let i = 0; i < value.length; i++) {
      const code: number = value.charCodeAt(i);
      if (code < 0x20 || code === 0x7f) {
        return true;
      }
    }
    return false;
  }

  private static hasEncodedTraversal(value: string): boolean {
    const lower: string = value.toLowerCase();
    return lower.indexOf('%2e%2e') >= 0 ||
      lower.indexOf('%00') >= 0 ||
      lower.indexOf('%0d') >= 0 ||
      lower.indexOf('%0a') >= 0;
  }

  /** Encoded path separators are only illegal in local file/content URIs. */
  private static hasEncodedPathSeparator(value: string): boolean {
    const lower: string = value.toLowerCase();
    return lower.indexOf('%2f') >= 0 || lower.indexOf('%5c') >= 0;
  }

  private static hasDoubleEncoding(value: string): boolean {
    return value.toLowerCase().indexOf('%25') >= 0;
  }

  private static hasDecodedUnsafe(value: string): boolean {
    if (value.indexOf('\\') >= 0 || value.indexOf('\u0000') >= 0) {
      return true;
    }
    for (let i = 0; i < value.length; i++) {
      const code: number = value.charCodeAt(i);
      if (code < 0x20 || code === 0x7f) {
        return true;
      }
    }
    const segments: string[] = value.split('/');
    for (let i = 0; i < segments.length; i++) {
      if (segments[i] === '..') {
        return true;
      }
    }
    return false;
  }

  private static parameterString(parameters: Record<string, Object> | undefined,
    key: string): string {
    if (parameters === undefined) {
      return '';
    }
    const value: Object | undefined = parameters[key];
    if (typeof value === 'string') {
      return (value as string).trim();
    }
    return '';
  }

  private static parameterStartMs(parameters: Record<string, Object> | undefined): number {
    if (parameters === undefined) {
      return 0;
    }
    const value: Object | undefined = parameters['startMs'];
    let parsed: number = 0;
    if (typeof value === 'number') {
      parsed = value as number;
    } else if (typeof value === 'string') {
      parsed = Number.parseInt(value as string, 10);
    }
    if (!Number.isFinite(parsed) || parsed < 0 || parsed > MAX_START_MS) {
      return 0;
    }
    return Math.round(parsed);
  }

  private static success(request: ExternalOpenRequest): ExternalOpenParseResult {
    const result: ExternalOpenParseResult = new ExternalOpenParseResult();
    result.ok = true;
    result.request = request;
    result.error = ExternalOpenError.NONE;
    return result;
  }

  private static failure(error: string): ExternalOpenParseResult {
    const result: ExternalOpenParseResult = new ExternalOpenParseResult();
    result.ok = false;
    result.request = undefined;
    result.error = error;
    return result;
  }
}
