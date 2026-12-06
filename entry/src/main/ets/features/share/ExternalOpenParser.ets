import { Want } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { fileUri } from '@kit.CoreFileKit';
import {
  ExternalOpenError, ExternalOpenKind, ExternalOpenParseResult, ExternalOpenRequest
} from './ExternalOpenTypes';

const MAX_URI_LENGTH: number = 8192;
const MAX_TITLE_LENGTH: number = 256;
const MAX_START_MS: number = 7 * 24 * 60 * 60 * 1000;
const LOCAL_FILE_AUTHORITIES: string[] = ['', 'localhost', 'docs', 'media', 'com.hy.player'];

export class ExternalOpenParser {
  static parseWant(want: Want): ExternalOpenParseResult {
    const parameters: Record<string, Object> | undefined = want.parameters;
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
    if (ExternalOpenParser.hasEncodedTraversal(raw) || ExternalOpenParser.hasDoubleEncoding(raw) ||
      ExternalOpenParser.hasRawDotSegment(raw)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }

    let parsed: url.URL;
    try {
      parsed = new url.URL(raw);
    } catch (_err) {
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
      if (ExternalOpenParser.hasEncodedPathSeparator(raw)) {
        return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
      }
      return ExternalOpenParser.parseLocal(parsed, scheme, titleOverride, startOverride);
    }
    return ExternalOpenParser.failure(ExternalOpenError.SCHEME);
  }

  private static parseDeepLink(parsed: url.URL, titleOverride: string,
    startOverride: number): ExternalOpenParseResult {
    if (parsed.host.toLowerCase() !== 'open') {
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
    } catch (_err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (targetRaw.length === 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (targetRaw.length > MAX_URI_LENGTH) {
      return ExternalOpenParser.failure(ExternalOpenError.TOO_LARGE);
    }
    if (ExternalOpenParser.hasRawControl(targetRaw) || targetRaw.indexOf('\\') >= 0 ||
      ExternalOpenParser.hasEncodedTraversal(targetRaw) || ExternalOpenParser.hasDoubleEncoding(targetRaw) ||
      ExternalOpenParser.hasRawDotSegment(targetRaw)) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }

    let target: url.URL;
    try {
      target = new url.URL(targetRaw);
    } catch (_err) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    const targetScheme: string = target.protocol.toLowerCase();
    if (targetScheme !== 'http:' && targetScheme !== 'https:') {
      return ExternalOpenParser.failure(ExternalOpenError.SCHEME);
    }
    if (target.username.length > 0 || target.password.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.CREDENTIALS);
    }
    if (target.host.length === 0 || target.hash.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    let decodedTargetPath: string = '';
    try {
      decodedTargetPath = decodeURIComponent(target.pathname);
    } catch (_err) {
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
      } catch (_err) {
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
    if (parsed.search.length > 0 || parsed.hash.length > 0) {
      return ExternalOpenParser.failure(ExternalOpenError.INVALID);
    }
    if (ExternalOpenParser.hasEncodedPathSeparator(parsed.toString())) {
      return ExternalOpenParser.failure(ExternalOpenError.TRAVERSAL);
    }
    if (scheme === 'file:') {
      if (LOCAL_FILE_AUTHORITIES.indexOf(parsed.host.toLowerCase()) < 0 || parsed.pathname.startsWith('//')) {
        return ExternalOpenParser.failure(ExternalOpenError.FILE_NETWORK);
      }
    }
    let decodedPath: string = '';
    try {
      decodedPath = decodeURIComponent(parsed.pathname);
    } catch (_err) {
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
    } catch (_err) {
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
      try { clean = decodeURIComponent(clean); } catch (_err) {}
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
      lower.indexOf('.%2e') >= 0 ||
      lower.indexOf('%2e.') >= 0 ||
      lower.indexOf('%00') >= 0 ||
      lower.indexOf('%0d') >= 0 ||
      lower.indexOf('%0a') >= 0;
  }

  private static hasRawDotSegment(raw: string): boolean {
    const schemeEnd: number = raw.indexOf('://');
    const afterScheme: number = schemeEnd >= 0 ? schemeEnd + 3 : 0;
    const pathStart: number = raw.indexOf('/', afterScheme);
    if (pathStart < 0) {
      return false;
    }
    let pathEnd: number = raw.length;
    const q: number = raw.indexOf('?', pathStart);
    const h: number = raw.indexOf('#', pathStart);
    if (q >= 0 && q < pathEnd) { pathEnd = q; }
    if (h >= 0 && h < pathEnd) { pathEnd = h; }
    const segments: string[] = raw.substring(pathStart, pathEnd).split('/');
    for (let i = 0; i < segments.length; i++) {
      const seg: string = segments[i].toLowerCase();
      if (seg === '..' || seg === '.' || seg === '%2e') {
        return true;
      }
    }
    return false;
  }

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
      if (segments[i] === '..' || segments[i] === '.') {
        return true;
      }
    }
    return false;
  }

  private static parameterString(parameters: Record<string, Object> | undefined, key: string): string {
    if (parameters === undefined) { return ''; }
    const value: Object | undefined = parameters[key];
    return typeof value === 'string' ? (value as string).trim() : '';
  }

  private static parameterStartMs(parameters: Record<string, Object> | undefined): number {
    if (parameters === undefined) { return 0; }
    const value: Object | undefined = parameters['startMs'];
    let parsed: number = 0;
    if (typeof value === 'number') {
      parsed = value as number;
    } else if (typeof value === 'string') {
      parsed = Number.parseInt(value as string, 10);
    }
    return Number.isFinite(parsed) && parsed >= 0 && parsed <= MAX_START_MS ? Math.round(parsed) : 0;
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
