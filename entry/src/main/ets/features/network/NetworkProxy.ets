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
const MAX_UPSTREAM_BYTES: number = 16 * 1024 * 1024 * 1024;
const IDLE_TIMEOUT_MS: number = 30 * 60 * 1000;
const MAX_LIFETIME_MS: number = 8 * 60 * 60 * 1000;
const IDLE_CHECK_MS: number = 60 * 1000;
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

class RangeRequest { start: number = 0; end: number = -1; }

class ProxySession {
  networkEpoch: number = -1; token: string = ''; url: string = ''; targetUrl: string = '';
  headers: Record<string, string> = {}; metadata: HttpRangeInfo = new HttpRangeInfo();
  rangeSource: WebDavRangeSource | undefined = undefined; server: socket.TCPSocketServer | undefined = undefined;
  connections: Set<ProxyConnection> = new Set<ProxyConnection>();
  startedAt: number = Date.now(); lastActivity: number = Date.now();
  idleTimer: number = -1; maxTimer: number = -1; stopped: boolean = false;
  touch(): void { this.lastActivity = Date.now(); }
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
  } catch (_err) { return false; }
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
  private expectedBytes: number = MAX_UPSTREAM_BYTES;
  private messageListener: (info: socket.SocketMessageInfo) => void;
  private closeListener: () => void;
  private errorListener: (err: BusinessError) => void;

  constructor(session: ProxySession, conn: socket.TCPSocketConnection) {
    this.session = session; this.conn = conn;
    this.messageListener = (info: socket.SocketMessageInfo): void => { this.onMessage(info); };
    this.closeListener = (): void => { this.close(); };
    this.errorListener = (_err: BusinessError): void => { this.close(); };
    conn.on('message', this.messageListener); conn.on('close', this.closeListener); conn.on('error', this.errorListener);
  }

  private onMessage(info: socket.SocketMessageInfo): void {
    if (this.closed || this.requestHandled) { return; }
    this.session.touch();
    try { this.buffer += UTF8_DECODER.decodeToString(new Uint8Array(info.message)); } catch (_err) { this.close(); return; }
    if (this.buffer.length > MAX_HEADER_BYTES) { this.close(); return; }
    const headEnd: number = this.buffer.indexOf('\r\n\r\n');
    if (headEnd < 0) { return; }
    const head: string = this.buffer.substring(0, headEnd);
    this.buffer = ''; this.requestHandled = true;
    this.handleHead(head).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'proxy request failed code=%{public}d', err.code); this.close();
    });
  }

  private async handleHead(head: string): Promise<void> {
    this.session.touch();
    const lines: string[] = head.split('\r\n');
    const req: string[] = lines.length > 0 ? lines[0].split(' ') : [];
    if (req.length < 2) { this.close(); return; }
    const method: string = req[0].toUpperCase();
    const target: string = req[1];
    if (method !== 'GET' && method !== 'HEAD') { await this.sendError(405, 'Method Not Allowed'); return; }
    const q: number = target.indexOf('?');
    const pathPart: string = q >= 0 ? target.substring(0, q) : target;
    if (!pathPart.startsWith('/m/') ||
      !NetworkProxy.timingSafeEqual(NetworkProxy.tokenFromQuery(q >= 0 ? target.substring(q + 1) : ''), this.session.token)) {
      await this.sendError(403, 'Forbidden'); return;
    }
    const headers: Map<string, string> = new Map<string, string>();
    for (let i = 1; i < lines.length; i++) {
      const c: number = lines[i].indexOf(':');
      if (c > 0) { headers.set(lines[i].substring(0, c).trim().toLowerCase(), lines[i].substring(c + 1).trim()); }
    }
    const meta: HttpRangeInfo = this.session.metadata;
    if (meta.contentLength <= 0) { await this.sendError(500, 'Unknown Length'); return; }
    if (method === 'HEAD') { this.sendHead(200, meta.contentType, meta.contentLength, meta.acceptRanges); await this.finish(); return; }
    let range: RangeRequest | undefined = undefined;
    const rangeHeader: string | undefined = headers.get('range');
    if (rangeHeader !== undefined && meta.acceptRanges) {
      range = this.parseRange(rangeHeader, meta.contentLength);
      if (range === undefined) { await this.sendError(416, 'Range Not Satisfiable', meta.contentLength); return; }
    }
    await this.startUpstream(range);
  }

  private sendHead(status: number, contentType: string, length: number, acceptRanges: boolean, range?: HttpContentRange): void {
    let text: string = 'HTTP/1.1 ' + status + (status === 206 ? ' Partial Content' : ' OK') + '\r\nContent-Type: ' +
      contentType + '\r\nAccept-Ranges: ' + (acceptRanges ? 'bytes' : 'none') + '\r\nCache-Control: no-store\r\nConnection: close\r\n';
    if (length >= 0) { text += 'Content-Length: ' + length + '\r\n'; }
    if (range !== undefined) { text += 'Content-Range: bytes ' + range.start + '-' + range.end + '/' + range.total + '\r\n'; }
    this.queue(text + '\r\n', text.length + 2);
  }

  private parseRange(value: string, total: number): RangeRequest | undefined {
    const m: RegExpMatchArray | null = value.match(/^bytes=([0-9]*)-([0-9]*)$/i);
    if (m === null) { return undefined; }
    const range: RangeRequest = new RangeRequest();
    if (m[1].length === 0) {
      const suffix: number = parseHttpLength(m[2]);
      if (suffix <= 0) { return undefined; }
      range.start = Math.max(total - suffix, 0); range.end = total - 1;
      return range;
    }
    const start: number = parseHttpLength(m[1]);
    const end: number = m[2].length > 0 ? parseHttpLength(m[2]) : total - 1;
    if (start < 0 || start >= total || end < start) { return undefined; }
    range.start = start; range.end = Math.min(end, total - 1);
    return range;
  }

  private acceptUpstream(status: number, headers: rcp.ResponseHeaders, requested?: RangeRequest): boolean {
    const lengthHeader: string = httpHeader(headers, 'content-length');
    const length: number = parseHttpLength(lengthHeader);
    const enc: string = httpHeader(headers, 'content-encoding').toLowerCase();
    const mediaType: string = httpHeader(headers, 'content-type');
    if ((enc.length > 0 && enc !== 'identity') || (lengthHeader.length > 0 && length < 0) ||
      mediaType.toLowerCase().startsWith('multipart/byteranges')) { return false; }
    const meta: HttpRangeInfo = this.session.metadata;
    const contentType: string = safeContentType(mediaType, meta.contentType);
    if (status === 200 && httpHeader(headers, 'content-range').length === 0) {
      const limit: number = length >= 0 ? length : (meta.contentLength > 0 ? meta.contentLength : MAX_UPSTREAM_BYTES);
      this.expectedBytes = Math.min(limit, MAX_UPSTREAM_BYTES);
      this.sendHead(200, contentType, length, requested === undefined && meta.acceptRanges);
      return true;
    }
    if (status !== 206 || requested === undefined) { return false; }
    const range: HttpContentRange | undefined = parseHttpContentRange(httpHeader(headers, 'content-range'));
    if (range === undefined || range.start !== requested.start || range.end > requested.end || range.total !== meta.contentLength) { return false; }
    const rangeLen: number = range.end - range.start + 1;
    if (length >= 0 && length !== rangeLen) { return false; }
    this.expectedBytes = Math.min(rangeLen, MAX_UPSTREAM_BYTES);
    this.sendHead(206, contentType, rangeLen, true, range);
    return true;
  }

  private forward(data: ArrayBuffer): void {
    if (data.byteLength > this.expectedBytes - this.receivedBytes) { this.close(); return; }
    this.receivedBytes += data.byteLength;
    this.queue(data, data.byteLength);
  }

  private async startUpstream(range?: RangeRequest): Promise<void> {
    if (this.session.stopped || !PrivacyConsentService.instance().isCurrent(this.session.networkEpoch)) { this.close(); return; }
    const headers: rcp.RequestHeaders = {};
    for (const k of Object.keys(this.session.headers)) { headers[k] = this.session.headers[k]; }
    headers['Accept-Encoding'] = 'identity';
    if (range !== undefined) { headers['Range'] = 'bytes=' + range.start + '-' + range.end; }
    let status: number = 0; let resHeaders: rcp.ResponseHeaders | undefined = undefined;
    let accepted: boolean = false; let rejected: boolean = false;
    let staged: ArrayBuffer[] = []; let stagedBytes: number = 0;
    const check = (): void => {
      if (this.closed || accepted || rejected || status < 200 || resHeaders === undefined) { return; }
      accepted = this.acceptUpstream(status, resHeaders, range);
      if (accepted) { for (let i = 0; i < staged.length && !this.closed; i++) { this.forward(staged[i]); } }
      staged = []; stagedBytes = 0;
      if (!accepted) { rejected = true; this.sendError(502, 'Bad Gateway').catch((): void => this.close()); }
    };
    try {
      const upstream: rcp.Session = openWebDavSession({ connectMs: 8000, inactivityMs: 30000, transferMs: MAX_LIFETIME_MS }, {
        onStatusCodeReceive: (c: number): void => { status = c; if (c < 200) { resHeaders = undefined; } check(); },
        onHeaderReceive: (h: rcp.ResponseHeaders): void => { if (status === 0 || status >= 200) { resHeaders = h; check(); } },
        onDataReceive: (d: ArrayBuffer): number | Promise<void> => {
          if (this.closed || rejected) { return 0; }
          this.session.touch();
          if (accepted) { this.forward(d); return this.sendChain; }
          stagedBytes += d.byteLength;
          if (stagedBytes > MAX_PENDING_BYTES - MAX_HEADER_BYTES) {
            rejected = true; this.sendError(502, 'Bad Gateway').catch((): void => this.close()); return 0;
          }
          staged.push(d); return d.byteLength;
        }
      });
      this.upstream = upstream;
      const res: rcp.Response = await upstream.fetch(new rcp.Request(this.session.targetUrl, 'GET', headers));
      status = res.statusCode; resHeaders = res.headers; check();
    } catch (err) {
      if (!this.closed && !rejected) { hilog.warn(DOMAIN, TAG, 'upstream stream failed code=%{public}d', (err as BusinessError).code); }
    }
    if (!this.closed && !accepted && !rejected) { await this.sendError(502, 'Bad Gateway'); } else { await this.finish(); }
  }

  private queue(data: string | ArrayBuffer, bytes: number): void {
    if (this.closed) { return; }
    this.pendingBytes += bytes;
    if (this.pendingBytes > MAX_PENDING_BYTES) { this.close(); return; }
    this.sendChain = this.sendChain.then(async (): Promise<void> => {
      if (this.closed) { return; }
      await this.conn.send({ data: data });
      this.pendingBytes -= bytes;
    }).catch((): void => { this.close(); });
  }

  private async finish(): Promise<void> { await this.sendChain; this.close(); }

  private async sendError(status: number, reason: string, total: number = -1): Promise<void> {
    const body: string = 'HyPlayer proxy error: ' + reason;
    let head: string = 'HTTP/1.1 ' + status + ' ' + reason + '\r\nContent-Type: text/plain; charset=utf-8\r\n' +
      'Content-Length: ' + body.length + '\r\nConnection: close\r\n';
    if (status === 416 && total > 0) { head += 'Content-Range: bytes */' + total + '\r\n'; }
    this.queue(head + '\r\n' + body, head.length + 2 + body.length);
    await this.finish();
  }

  close(): void {
    if (this.closed) { return; }
    this.closed = true; this.session.connections.delete(this);
    try {
      this.conn.off('message', this.messageListener); this.conn.off('close', this.closeListener); this.conn.off('error', this.errorListener);
    } catch (_err) {}
    const up: rcp.Session | undefined = this.upstream;
    this.upstream = undefined;
    if (up !== undefined) { try { up.close(); } catch (_err) {} }
    this.conn.close().catch((): void => {});
  }
}

export class NetworkProxy {
  private static instanceValue: NetworkProxy | undefined = undefined;
  static instance(): NetworkProxy {
    if (NetworkProxy.instanceValue === undefined) { NetworkProxy.instanceValue = new NetworkProxy(); }
    return NetworkProxy.instanceValue;
  }

  private session: ProxySession | undefined = undefined;
  private generation: number = 0;

  constructor() { PrivacyConsentService.instance().onRevoked((): void => { this.stop().catch((): void => {}); }); }
  isActive(): boolean { return this.session !== undefined; }
  rangeSourceFor(playbackUrl: string): SeekableByteSource | undefined {
    const s: ProxySession | undefined = this.session;
    return s?.url === playbackUrl && s.rangeSource?.isCurrent() ? s.rangeSource : undefined;
  }

  async start(targetUrl: string, headers: Record<string, string>, displayName: string,
    probe: HttpRangeInfo, isCurrent: () => boolean): Promise<string> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const stopping: Promise<void> = this.stop();
    const generation: number = this.generation;
    await stopping;
    const active = (): boolean => generation === this.generation && isCurrent() && consent.isCurrent(epoch);
    if (!active()) { throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消'); }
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
      try {
        await server.listen({ address: '127.0.0.1', port: attempt === 0 ? 0 : 42000 + Math.floor(Math.random() * 16000) });
        listening = true;
      } catch (err) { lastError = err as BusinessError; }
    }
    if (!active()) { await server.close().catch((): void => {}); throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消'); }
    if (!listening) {
      await server.close().catch((): void => {});
      throw new NetworkFailure(NetworkFailureKind.PROXY, '无法启动本地播放代理（端口不可用）', lastError?.code ?? 0);
    }
    let port: number = 0;
    try {
      const localPort: number | undefined = (await server.getLocalAddress()).port;
      if (localPort === undefined || localPort <= 0) { throw new NetworkFailure(NetworkFailureKind.PROXY, '无法读取本地代理端口'); }
      port = localPort;
    } catch (err) {
      await server.close().catch((): void => {});
      throw new NetworkFailure(NetworkFailureKind.PROXY, '无法读取本地代理端口', (err as BusinessError).code);
    }
    if (!active()) { await server.close().catch((): void => {}); throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消'); }
    const s: ProxySession = new ProxySession();
    s.networkEpoch = epoch; s.token = token;
    s.url = 'http://127.0.0.1:' + port + '/m/' + NetworkProxy.safeName(displayName) + '?t=' + s.token;
    s.targetUrl = targetUrl; s.headers = headers; s.metadata = metadata; s.server = server;
    const auth: string | undefined = headers['Authorization'];
    if (auth !== undefined && metadata.acceptRanges && Number.isSafeInteger(metadata.contentLength) &&
      metadata.contentLength > 0 && canLoadMediaBytes(targetUrl, displayName, metadata.contentType)) {
      s.rangeSource = new WebDavRangeSource(targetUrl, auth, metadata,
        (): boolean => !s.stopped && consent.isCurrent(epoch), (): void => s.touch());
    }
    s.idleTimer = setInterval((): void => {
      if (!s.stopped && s === this.session && s.connections.size === 0 && Date.now() - s.lastActivity >= IDLE_TIMEOUT_MS) {
        this.stop(s.url).catch((): void => {});
      }
    }, IDLE_CHECK_MS);
    s.maxTimer = setTimeout((): void => { this.stop(s.url).catch((): void => {}); }, MAX_LIFETIME_MS);
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      if (s.stopped || !consent.isCurrent(s.networkEpoch) || s.connections.size >= MAX_CONNECTIONS) {
        conn.close().catch((): void => {}); return;
      }
      s.connections.add(new ProxyConnection(s, conn));
    });
    this.session = s;
    return s.url;
  }

  async stop(url: string = ''): Promise<void> {
    const s: ProxySession | undefined = this.session;
    if (url.length > 0 && s?.url !== url) { return; }
    this.generation++; this.session = undefined;
    if (s === undefined) { return; }
    s.stopped = true; s.rangeSource?.close(); s.rangeSource = undefined;
    if (s.idleTimer >= 0) { clearInterval(s.idleTimer); s.idleTimer = -1; }
    if (s.maxTimer >= 0) { clearTimeout(s.maxTimer); s.maxTimer = -1; }
    for (const c of Array.from(s.connections)) { c.close(); }
    if (s.server !== undefined) { await s.server.close().catch((): void => {}); }
  }

  static tokenFromQuery(query: string): string {
    for (const part of query.split('&')) {
      const eq: number = part.indexOf('=');
      if (eq > 0 && part.substring(0, eq) === 't') {
        try { return decodeURIComponent(part.substring(eq + 1)); } catch (_err) { return ''; }
      }
    }
    return '';
  }

  static timingSafeEqual(left: string, right: string): boolean {
    if (left.length !== right.length || left.length === 0) { return false; }
    let diff: number = 0;
    for (let i = 0; i < left.length; i++) { diff |= left.charCodeAt(i) ^ right.charCodeAt(i); }
    return diff === 0;
  }

  private static safeName(name: string): string {
    let out: string = '';
    for (let i = 0; i < name.length && out.length < 80; i++) {
      const ch: string = name.charAt(i);
      const c: number = ch.charCodeAt(0);
      if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || ch === '.' || ch === '-' || ch === '_') { out += ch; }
      else if (ch === ' ') { out += '_'; }
    }
    return out.length === 0 ? 'media.bin' : (out.lastIndexOf('.') <= 0 ? out + '.mp4' : out);
  }
}
