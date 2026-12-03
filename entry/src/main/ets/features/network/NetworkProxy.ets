/**
 * Loopback-only HTTP media proxy for WebDAV Basic-auth playback.
 *
 * Why this exists: PlayerPage is frozen for W2-F8 and only accepts a plain URL
 * route param (no headers). AVPlayer can play a URL but cannot attach the
 * Authorization header through that path. This proxy binds 127.0.0.1 only,
 * adds the upstream Authorization header, forwards HEAD/GET/Range and
 * streams bytes. It never downloads the whole file and never exposes the
 * upstream URL or credentials to the player page.
 *
 * Security invariants:
 * - bind address is 127.0.0.1 (never 0.0.0.0/LAN);
 * - 122-bit random token in the query; unknown paths get 403;
 * - only HEAD/GET, single Range, clamped to the known file size;
 * - at most 6 concurrent connections; pending send buffer capped at 16 MB;
 * - TTL 30 minutes; stop() closes the listener and all connections.
 */

import { BusinessError } from '@kit.BasicServicesKit';
import { socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SeekableByteSource } from '../../core/player/SeekableByteSource';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { rcp } from '@kit.RemoteCommunicationKit';
import { url, util } from '@kit.ArkTS';
import { contentTypeForName, HttpRangeInfo, NetworkFailure, NetworkFailureKind, safeDecode } from './NetworkTypes';
import { HttpContentRange, httpHeader, openWebDavSession, parseHttpContentRange, parseHttpLength } from './WebDavHttp';
import { WebDavRangeSource } from './WebDavRangeSource';

const DOMAIN: number = 0x0000;
const TAG: string = 'NetworkProxy';
const MAX_CONNECTIONS: number = 6;
const MAX_PENDING_BYTES: number = 16 * 1024 * 1024;
const MAX_HEADER_BYTES: number = 64 * 1024;
const IDLE_TIMEOUT_MS: number = 30 * 60 * 1000;
const MAX_LIFETIME_MS: number = 8 * 60 * 60 * 1000;
const IDLE_CHECK_MS: number = 60 * 1000;

class RangeRequest {
  start: number = 0;
  end: number = -1;
}

class ProxySession {
  networkEpoch: number = -1;
  token: string = '';
  url: string = '';
  targetUrl: string = '';
  headers: Record<string, string> = {};
  metadata: HttpRangeInfo = new HttpRangeInfo();
  rangeSource: WebDavRangeSource | undefined = undefined;
  server: socket.TCPSocketServer | undefined = undefined;
  connections: Set<ProxyConnection> = new Set<ProxyConnection>();
  startedAt: number = Date.now();
  lastActivity: number = Date.now();
  idleTimer: number = -1;
  maxTimer: number = -1;
  stopped: boolean = false;

  touch(): void {
    this.lastActivity = Date.now();
  }
}

function safeContentType(value: string, fallback: string): string {
  return value.length > 0 && value.length <= 512 && /^[\x20-\x7e]+$/.test(value) ? value : fallback;
}

function canLoadMediaBytes(target: string, name: string, contentType: string): boolean {
  const playlist: RegExp = /\.(m3u8?|mpd)$/i;
  const mime: string = contentType.toLowerCase();
  try {
    const path: string = safeDecode(new url.URL(target).pathname);
    return !playlist.test(name) && !playlist.test(path) && !mime.includes('mpegurl') && !mime.includes('dash+xml');
  } catch (err) {
    return false;
  }
}

class ProxyConnection {
  private session: ProxySession;
  private conn: socket.TCPSocketConnection;
  private buffer: string = '';
  private closed: boolean = false;
  private requestHandled: boolean = false;
  private sendChain: Promise<void> = Promise.resolve();
  private pendingBytes: number = 0;
  private upstream: rcp.Session | undefined = undefined;
  private receivedBytes: number = 0;
  private expectedBytes: number = -1;
  private messageListener: (info: socket.SocketMessageInfo) => void;
  private closeListener: () => void;
  private errorListener: (err: BusinessError) => void;

  constructor(session: ProxySession, conn: socket.TCPSocketConnection) {
    this.session = session;
    this.conn = conn;
    this.messageListener = (info: socket.SocketMessageInfo): void => {
      this.onMessage(info);
    };
    this.closeListener = (): void => {
      this.close();
    };
    this.errorListener = (err: BusinessError): void => {
      this.close();
    };
    conn.on('message', this.messageListener);
    conn.on('close', this.closeListener);
    conn.on('error', this.errorListener);
  }

  private decode(buffer: ArrayBuffer): string {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
    return decoder.decodeToString(new Uint8Array(buffer));
  }

  private onMessage(info: socket.SocketMessageInfo): void {
    if (this.closed || this.requestHandled) {
      return;
    }
    this.session.touch();
    try {
      this.buffer += this.decode(info.message);
    } catch (err) {
      this.close();
      return;
    }
    if (this.buffer.length > MAX_HEADER_BYTES) {
      this.close();
      return;
    }
    const headEnd: number = this.buffer.indexOf('\r\n\r\n');
    if (headEnd < 0) {
      return;
    }
    const head: string = this.buffer.substring(0, headEnd);
    this.buffer = '';
    this.requestHandled = true;
    this.handleHead(head).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'proxy request failed code=%{public}d', err.code);
      this.close();
    });
  }

  private async handleHead(head: string): Promise<void> {
    this.session.touch();
    const lines: string[] = head.split('\r\n');
    if (lines.length === 0) {
      this.close();
      return;
    }
    const requestLine: string[] = lines[0].split(' ');
    if (requestLine.length < 2) {
      this.close();
      return;
    }
    const method: string = requestLine[0].toUpperCase();
    const target: string = requestLine[1];
    if (method !== 'GET' && method !== 'HEAD') {
      await this.sendError(405, 'Method Not Allowed');
      return;
    }
    const queryIndex: number = target.indexOf('?');
    const pathPart: string = queryIndex >= 0 ? target.substring(0, queryIndex) : target;
    if (pathPart.indexOf('/m/') !== 0) {
      await this.sendError(403, 'Forbidden');
      return;
    }
    const token: string = NetworkProxy.tokenFromQuery(
      queryIndex >= 0 ? target.substring(queryIndex + 1) : '');
    if (!NetworkProxy.timingSafeEqual(token, this.session.token)) {
      await this.sendError(403, 'Forbidden');
      return;
    }
    const headers: Map<string, string> = new Map<string, string>();
    for (let i = 1; i < lines.length; i++) {
      const colon: number = lines[i].indexOf(':');
      if (colon <= 0) {
        continue;
      }
      headers.set(lines[i].substring(0, colon).trim().toLowerCase(),
        lines[i].substring(colon + 1).trim());
    }
    const metadata: HttpRangeInfo = this.session.metadata;
    if (metadata.contentLength <= 0) {
      await this.sendError(500, 'Unknown Length');
      return;
    }
    if (method === 'HEAD') {
      this.sendHead(200, metadata.contentType, metadata.contentLength, metadata.acceptRanges);
      await this.finish();
      return;
    }
    let range: RangeRequest | undefined = undefined;
    const rangeHeader: string | undefined = headers.get('range');
    if (rangeHeader !== undefined && metadata.acceptRanges) {
      range = this.parseRange(rangeHeader, metadata.contentLength);
      if (range === undefined) {
        await this.sendError(416, 'Range Not Satisfiable', metadata.contentLength);
        return;
      }
    }
    await this.startUpstream(range);
  }

  private sendHead(status: number, contentType: string, length: number, acceptRanges: boolean,
    range?: HttpContentRange): void {
    let headText: string = 'HTTP/1.1 ' + status + (status === 206 ? ' Partial Content' : ' OK') + '\r\n' +
      'Content-Type: ' + contentType + '\r\n' +
      'Accept-Ranges: ' + (acceptRanges ? 'bytes' : 'none') + '\r\n' +
      'Cache-Control: no-store\r\n' +
      'Connection: close\r\n';
    if (length >= 0) {
      headText += 'Content-Length: ' + length + '\r\n';
    }
    if (range !== undefined) {
      headText += 'Content-Range: bytes ' + range.start + '-' + range.end + '/' + range.total + '\r\n';
    }
    headText += '\r\n';
    this.queue(headText, headText.length);
  }

  private parseRange(value: string, total: number): RangeRequest | undefined {
    const match: RegExpMatchArray | null = value.match(/^bytes=([0-9]*)-([0-9]*)$/i);
    if (match === null) {
      return undefined;
    }
    const range: RangeRequest = new RangeRequest();
    if (match[1].length === 0) {
      const suffix: number = parseHttpLength(match[2]);
      if (suffix <= 0) {
        return undefined;
      }
      range.start = Math.max(total - suffix, 0);
      range.end = total - 1;
      return range;
    }
    const start: number = parseHttpLength(match[1]);
    const end: number = match[2].length > 0 ? parseHttpLength(match[2]) : total - 1;
    if (start < 0 || start >= total || end < start) {
      return undefined;
    }
    range.start = start;
    range.end = Math.min(end, total - 1);
    return range;
  }

  private acceptUpstream(status: number, headers: rcp.ResponseHeaders, requested?: RangeRequest): boolean {
    const lengthHeader: string = httpHeader(headers, 'content-length');
    const length: number = parseHttpLength(lengthHeader);
    const encoding: string = httpHeader(headers, 'content-encoding').toLowerCase();
    const mediaType: string = httpHeader(headers, 'content-type');
    if ((encoding.length > 0 && encoding !== 'identity') || (lengthHeader.length > 0 && length < 0) ||
      mediaType.toLowerCase().startsWith('multipart/byteranges')) {
      return false;
    }
    const metadata: HttpRangeInfo = this.session.metadata;
    const contentType: string = safeContentType(mediaType, metadata.contentType);
    if (status === 200 && httpHeader(headers, 'content-range').length === 0) {
      this.expectedBytes = length;
      this.sendHead(200, contentType, length, requested === undefined && metadata.acceptRanges);
      return true;
    }
    if (status !== 206 || requested === undefined) {
      return false;
    }
    const range: HttpContentRange | undefined = parseHttpContentRange(httpHeader(headers, 'content-range'));
    if (range === undefined || range.start !== requested.start || range.end > requested.end ||
      range.total !== metadata.contentLength) {
      return false;
    }
    const rangeLength: number = range.end - range.start + 1;
    if (length >= 0 && length !== rangeLength) {
      return false;
    }
    this.expectedBytes = rangeLength;
    this.sendHead(206, contentType, rangeLength, true, range);
    return true;
  }

  private forward(data: ArrayBuffer): void {
    if (this.expectedBytes >= 0 && data.byteLength > this.expectedBytes - this.receivedBytes) {
      this.close();
      return;
    }
    this.receivedBytes += data.byteLength;
    this.queue(data, data.byteLength);
  }

  private async startUpstream(range?: RangeRequest): Promise<void> {
    if (this.session.stopped || !PrivacyConsentService.instance().isCurrent(this.session.networkEpoch)) {
      this.close();
      return;
    }
    const headers: rcp.RequestHeaders = {};
    const source: Record<string, string> = this.session.headers;
    const keys: string[] = Object.keys(source);
    for (let i = 0; i < keys.length; i++) {
      headers[keys[i]] = source[keys[i]];
    }
    headers['Accept-Encoding'] = 'identity';
    if (range !== undefined) {
      headers['Range'] = 'bytes=' + range.start + '-' + range.end;
    }
    let status: number = 0;
    let responseHeaders: rcp.ResponseHeaders | undefined = undefined;
    let accepted: boolean = false;
    let rejected: boolean = false;
    let staged: ArrayBuffer[] = [];
    let stagedBytes: number = 0;
    const checkResponse: () => void = (): void => {
      if (this.closed || accepted || rejected || status < 200 || responseHeaders === undefined) {
        return;
      }
      accepted = this.acceptUpstream(status, responseHeaders, range);
      if (accepted) {
        for (let i = 0; i < staged.length && !this.closed; i++) {
          this.forward(staged[i]);
        }
      }
      staged = [];
      stagedBytes = 0;
      if (!accepted) {
        rejected = true;
        this.sendError(502, 'Bad Gateway').catch((): void => this.close());
      }
    };
    const events: rcp.HttpEventsHandler = {
      onStatusCodeReceive: (code: number): void => {
        status = code;
        if (code < 200) {
          responseHeaders = undefined;
        }
        checkResponse();
      },
      onHeaderReceive: (received: rcp.ResponseHeaders): void => {
        if (status === 0 || status >= 200) {
          responseHeaders = received;
          checkResponse();
        }
      },
      onDataReceive: (data: ArrayBuffer): number | Promise<void> => {
        if (this.closed || rejected) {
          return 0;
        }
        this.session.touch();
        if (accepted) {
          this.forward(data);
          return this.sendChain;
        }
        stagedBytes += data.byteLength;
        if (stagedBytes > MAX_PENDING_BYTES - MAX_HEADER_BYTES) {
          rejected = true;
          this.sendError(502, 'Bad Gateway').catch((): void => this.close());
          return 0;
        }
        staged.push(data);
        return data.byteLength;
      }
    };
    try {
      const upstream: rcp.Session = openWebDavSession({
        connectMs: 8000, inactivityMs: 30000, transferMs: MAX_LIFETIME_MS
      }, events);
      this.upstream = upstream;
      const response: rcp.Response = await upstream.fetch(new rcp.Request(this.session.targetUrl, 'GET', headers));
      status = response.statusCode;
      responseHeaders = response.headers;
      checkResponse();
    } catch (err) {
      if (!this.closed && !rejected) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'upstream stream failed code=%{public}d', e.code);
      }
    }
    if (!this.closed && !accepted && !rejected) {
      await this.sendError(502, 'Bad Gateway');
    } else {
      await this.finish();
    }
  }

  private queue(data: string | ArrayBuffer, bytes: number): void {
    if (this.closed) {
      return;
    }
    this.pendingBytes += bytes;
    if (this.pendingBytes > MAX_PENDING_BYTES) {
      hilog.warn(DOMAIN, TAG, 'proxy send backlog exceeded, closing');
      this.close();
      return;
    }
    const previous: Promise<void> = this.sendChain;
    this.sendChain = previous.then(async (): Promise<void> => {
      if (this.closed) {
        return;
      }
      await this.conn.send({ data: data });
      this.pendingBytes -= bytes;
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'proxy send failed code=%{public}d', err.code);
      this.close();
    });
  }

  private async finish(): Promise<void> {
    await this.sendChain;
    this.close();
  }

  private async sendError(status: number, reason: string, total: number = -1): Promise<void> {
    const body: string = 'HyPlayer proxy error: ' + reason;
    let head: string = 'HTTP/1.1 ' + status + ' ' + reason + '\r\n' +
      'Content-Type: text/plain; charset=utf-8\r\n' +
      'Content-Length: ' + body.length + '\r\n' +
      'Connection: close\r\n';
    if (status === 416 && total > 0) {
      head += 'Content-Range: bytes */' + total + '\r\n';
    }
    head += '\r\n' + body;
    this.queue(head, head.length);
    await this.finish();
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.session.connections.delete(this);
    try {
      this.conn.off('message', this.messageListener);
      this.conn.off('close', this.closeListener);
      this.conn.off('error', this.errorListener);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'proxy listener off failed');
    }
    const upstream: rcp.Session | undefined = this.upstream;
    this.upstream = undefined;
    if (upstream !== undefined) {
      try {
        upstream.close();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'proxy upstream close failed');
      }
    }
    this.conn.close().catch((err: BusinessError): void => {
      if (err.code !== 2301100) {
        hilog.warn(DOMAIN, TAG, 'proxy connection close failed code=%{public}d', err.code);
      }
    });
  }
}

export class NetworkProxy {
  private static instanceValue: NetworkProxy | undefined = undefined;

  static instance(): NetworkProxy {
    if (NetworkProxy.instanceValue === undefined) {
      NetworkProxy.instanceValue = new NetworkProxy();
    }
    return NetworkProxy.instanceValue;
  }

  private session: ProxySession | undefined = undefined;
  private generation: number = 0;

  constructor() {
    PrivacyConsentService.instance().onRevoked((): void => {
      this.stop().catch((): void => {});
    });
  }

  isActive(): boolean {
    return this.session !== undefined;
  }

  rangeSourceFor(playbackUrl: string): SeekableByteSource | undefined {
    const session: ProxySession | undefined = this.session;
    if (session?.url === playbackUrl && session.rangeSource?.isCurrent()) {
      return session.rangeSource;
    }
    return undefined;
  }

  async start(targetUrl: string, headers: Record<string, string>, displayName: string,
    probe: HttpRangeInfo, isCurrent: () => boolean): Promise<string> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const stopping: Promise<void> = this.stop();
    const generation: number = this.generation;
    await stopping;
    const active: () => boolean = (): boolean => generation === this.generation && isCurrent() &&
      consent.isCurrent(epoch);
    if (!active()) {
      throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消');
    }
    if (!canIUse('SystemCapability.Collaboration.RemoteCommunication')) {
      throw new NetworkFailure(NetworkFailureKind.API_UNSUPPORTED, '当前设备不支持安全的 WebDAV 播放连接');
    }
    const metadata: HttpRangeInfo = new HttpRangeInfo(probe.statusCode, probe.contentLength, probe.acceptRanges,
      safeContentType(probe.contentType, contentTypeForName(displayName)));
    const token: string = util.generateRandomUUID(true).split('-').join('');
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    let listening: boolean = false;
    let lastError: BusinessError | undefined = undefined;
    for (let attempt = 0; attempt < 8 && !listening && active(); attempt++) {
      const port: number = 42000 + Math.floor(Math.random() * 16000);
      try {
        await server.listen({ address: '127.0.0.1', port: port });
        listening = true;
      } catch (err) {
        lastError = err as BusinessError;
      }
    }
    if (!active()) {
      await server.close().catch((): void => {});
      throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消');
    }
    if (!listening) {
      await server.close().catch((): void => {});
      const code: number = lastError !== undefined ? lastError.code : 0;
      throw new NetworkFailure(NetworkFailureKind.PROXY, '无法启动本地播放代理（端口不可用）', code);
    }
    let port: number = 0;
    try {
      const local: socket.NetAddress = await server.getLocalAddress();
      const localPort: number | undefined = local.port;
      if (localPort === undefined || localPort <= 0) {
        throw new NetworkFailure(NetworkFailureKind.PROXY, '无法读取本地代理端口');
      }
      port = localPort;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      await server.close().catch((): void => {});
      throw new NetworkFailure(NetworkFailureKind.PROXY, '无法读取本地代理端口', e.code);
    }
    if (!active()) {
      await server.close().catch((): void => {});
      throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消');
    }
    const session: ProxySession = new ProxySession();
    session.networkEpoch = epoch;
    session.token = token;
    session.url = 'http://127.0.0.1:' + port + '/m/' + NetworkProxy.safeName(displayName) + '?t=' + session.token;
    session.targetUrl = targetUrl;
    session.headers = headers;
    session.metadata = metadata;
    const authorization: string | undefined = headers['Authorization'];
    if (authorization !== undefined && metadata.acceptRanges && Number.isSafeInteger(metadata.contentLength) &&
      metadata.contentLength > 0 && canLoadMediaBytes(targetUrl, displayName, metadata.contentType)) {
      session.rangeSource = new WebDavRangeSource(targetUrl, authorization, metadata,
        (): boolean => !session.stopped && consent.isCurrent(epoch), (): void => session.touch());
    }
    session.server = server;
    session.startedAt = Date.now();
    session.lastActivity = Date.now();
    session.idleTimer = setInterval((): void => {
      NetworkProxy.checkIdle(session);
    }, IDLE_CHECK_MS);
    session.maxTimer = setTimeout((): void => {
      hilog.info(DOMAIN, TAG, 'proxy max lifetime reached, stopping');
      this.stop(session.url).catch((): void => {});
    }, MAX_LIFETIME_MS);
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      if (session.stopped || !consent.isCurrent(session.networkEpoch) || session.connections.size >= MAX_CONNECTIONS) {
        conn.close().catch((): void => {});
        return;
      }
      const proxyConnection: ProxyConnection = new ProxyConnection(session, conn);
      session.connections.add(proxyConnection);
    });
    this.session = session;
    hilog.info(DOMAIN, TAG, 'proxy started port=%{public}d ranges=%{public}s',
      port, metadata.acceptRanges ? 'true' : 'false');
    return session.url;
  }

  private static checkIdle(session: ProxySession): void {
    if (session.stopped || session !== NetworkProxy.instance().session) {
      return;
    }
    // An in-flight/kept-alive connection counts as activity: never cut a
    // request at the idle boundary. Only an idle proxy with no connections is
    // stopped. Max lifetime (8h) remains a hard cap for very long sessions.
    if (session.connections.size > 0) {
      return;
    }
    const now: number = Date.now();
    if (now - session.lastActivity >= IDLE_TIMEOUT_MS) {
      hilog.info(DOMAIN, TAG, 'proxy idle timeout reached, stopping');
      NetworkProxy.instance().stop(session.url).catch((): void => {});
    }
  }

  async stop(url: string = ''): Promise<void> {
    const session: ProxySession | undefined = this.session;
    if (url.length > 0 && session?.url !== url) {
      return;
    }
    this.generation++;
    this.session = undefined;
    if (session === undefined) {
      return;
    }
    session.stopped = true;
    session.rangeSource?.close();
    session.rangeSource = undefined;
    if (session.idleTimer >= 0) {
      clearInterval(session.idleTimer);
      session.idleTimer = -1;
    }
    if (session.maxTimer >= 0) {
      clearTimeout(session.maxTimer);
      session.maxTimer = -1;
    }
    const connections: ProxyConnection[] = [];
    session.connections.forEach((value: ProxyConnection): void => {
      connections.push(value);
    });
    for (let i = 0; i < connections.length; i++) {
      connections[i].close();
    }
    const server: socket.TCPSocketServer | undefined = session.server;
    if (server !== undefined) {
      try {
        await server.close();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'proxy server close failed');
      }
    }
    hilog.info(DOMAIN, TAG, 'proxy stopped');
  }

  static tokenFromQuery(query: string): string {
    const parts: string[] = query.split('&');
    for (let i = 0; i < parts.length; i++) {
      const eq: number = parts[i].indexOf('=');
      if (eq > 0 && parts[i].substring(0, eq) === 't') {
        try {
          return decodeURIComponent(parts[i].substring(eq + 1));
        } catch (err) {
          return '';
        }
      }
    }
    return '';
  }

  static timingSafeEqual(left: string, right: string): boolean {
    if (left.length !== right.length || left.length === 0) {
      return false;
    }
    let diff: number = 0;
    for (let i = 0; i < left.length; i++) {
      diff |= left.charCodeAt(i) ^ right.charCodeAt(i);
    }
    return diff === 0;
  }

  private static safeName(name: string): string {
    let out: string = '';
    for (let i = 0; i < name.length && out.length < 80; i++) {
      const ch: string = name.charAt(i);
      const code: number = ch.charCodeAt(0);
      const alnum: boolean = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122);
      if (alnum || ch === '.' || ch === '-' || ch === '_') {
        out += ch;
      } else if (ch === ' ') {
        out += '_';
      }
    }
    if (out.length === 0) {
      return 'media.bin';
    }
    if (out.lastIndexOf('.') <= 0) {
      out += '.mp4';
    }
    return out;
  }
}
