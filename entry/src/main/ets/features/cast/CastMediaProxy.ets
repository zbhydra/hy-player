import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { connection, socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { encodeUtf8, exactBuffer } from '../../data/AtomicFile';
import { isPrivateIpv4 } from '../wifi/WifiTransferService';

const DOMAIN: number = 0x0000;
const TAG: string = 'CastMediaProxy';
const PORT_MIN: number = 49152;
const PORT_MAX: number = 65535;
const MAX_SOCKETS: number = 16;
const MAX_ACTIVE_STREAMS: number = 4;
const MAX_HEADER_BYTES: number = 8192;
const CHUNK_BYTES: number = 256 * 1024;
const HARD_TTL_MS: number = 2 * 60 * 60 * 1000;
const IDLE_TIMEOUT_MS: number = 90 * 1000;
const HEADER_TIMEOUT_MS: number = 10 * 1000;
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

export class CastProxySource {
  assetId: string = '';
  fileName: string = 'video.mp4';
  mime: string = 'video/mp4';
  path: string = '';
  fd: number = -1;
  offset: number = 0;
  size: number = 0;
}

class ParsedRange {
  valid: boolean = false;
  unsatisfiable: boolean = false;
  start: number = 0;
  end: number = 0;
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length === 0 || a.length !== b.length) { return false; }
  let diff: number = 0;
  for (let i = 0; i < a.length; i++) { diff |= a.charCodeAt(i) ^ b.charCodeAt(i); }
  return diff === 0;
}

export function mimeForFileName(name: string): string {
  const lower: string = name.toLowerCase();
  const dot: number = lower.lastIndexOf('.');
  const ext: string = dot >= 0 ? lower.substring(dot) : '';
  if (ext === '.mp4' || ext === '.m4v') { return 'video/mp4'; }
  if (ext === '.mkv') { return 'video/x-matroska'; }
  if (ext === '.mov') { return 'video/quicktime'; }
  if (ext === '.ts' || ext === '.m2ts') { return 'video/mp2t'; }
  if (ext === '.webm') { return 'video/webm'; }
  if (ext === '.avi') { return 'video/x-msvideo'; }
  if (ext === '.flv') { return 'video/x-flv'; }
  if (ext === '.m3u8') { return 'application/vnd.apple.mpegurl'; }
  if (ext === '.mp3') { return 'audio/mpeg'; }
  if (ext === '.flac') { return 'audio/flac'; }
  if (ext === '.m4a' || ext === '.aac') { return 'audio/mp4'; }
  if (ext === '.wav') { return 'audio/wav'; }
  if (ext === '.ogg' || ext === '.opus') { return 'audio/ogg'; }
  return 'video/mp4';
}

function sanitizeSegment(raw: string, fallback: string): string {
  let out: string = '';
  for (let i = 0; i < raw.length && out.length < 64; i++) {
    const ch: string = raw.charAt(i);
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') ||
      ch === '.' || ch === '_' || ch === '-') {
      out += ch;
    }
  }
  while (out.startsWith('.')) { out = out.substring(1); }
  return out.length > 0 ? out : fallback;
}

function parseByteRange(header: string, totalSize: number): ParsedRange {
  const out: ParsedRange = new ParsedRange();
  if (totalSize <= 0) { out.unsatisfiable = true; return out; }
  const h: string = header.trim();
  if (!h.toLowerCase().startsWith('bytes=')) { out.unsatisfiable = true; return out; }
  const spec: string = h.substring(6).split(',')[0].trim();
  const dash: number = spec.indexOf('-');
  if (dash < 0) { out.unsatisfiable = true; return out; }
  const left: string = spec.substring(0, dash).trim();
  const right: string = spec.substring(dash + 1).trim();
  let start: number = 0;
  let end: number = totalSize - 1;
  if (left.length === 0) {
    if (!/^\d+$/.test(right)) { out.unsatisfiable = true; return out; }
    const suffix: number = Number(right);
    if (suffix <= 0) { out.unsatisfiable = true; return out; }
    start = Math.max(0, totalSize - suffix);
  } else {
    if (!/^\d+$/.test(left)) { out.unsatisfiable = true; return out; }
    start = Number(left);
    if (right.length > 0) {
      if (!/^\d+$/.test(right)) { out.unsatisfiable = true; return out; }
      end = Math.min(totalSize - 1, Number(right));
    }
  }
  if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || start >= totalSize || end < start) {
    out.unsatisfiable = true; return out;
  }
  out.valid = true; out.start = start; out.end = end;
  return out;
}

function indexOfHeaderEnd(b: Uint8Array): number {
  for (let i = 3; i < b.length; i++) {
    if (b[i] === 10 && b[i - 1] === 13 && b[i - 2] === 10 && b[i - 3] === 13) { return i - 3; }
  }
  return -1;
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  if (a.length === 0) { return b; }
  const out: Uint8Array = new Uint8Array(a.length + b.length);
  out.set(a, 0); out.set(b, a.length);
  return out;
}

export async function resolveLocalLanIpv4(): Promise<string> {
  let h: connection.NetHandle;
  try { h = await connection.getDefaultNet(); } catch { return ''; }
  if (h === undefined || h.netId === 0) { return ''; }
  let props: connection.ConnectionProperties;
  let caps: connection.NetCapabilities;
  try {
    props = await connection.getConnectionProperties(h);
    caps = await connection.getNetCapabilities(h);
  } catch { return ''; }
  const b: connection.NetBearType[] = caps.bearerTypes;
  if (!b.includes(connection.NetBearType.BEARER_WIFI) && !b.includes(connection.NetBearType.BEARER_ETHERNET)) {
    return '';
  }
  for (const link of props.linkAddresses) {
    if ((link.address.family === undefined || link.address.family === 1) && isPrivateIpv4(link.address.address)) {
      return link.address.address;
    }
  }
  return '';
}

class CastProxyConnection {
  private proxy: CastMediaProxy;
  private conn: socket.TCPSocketConnection;
  private closed: boolean = false;
  private handled: boolean = false;
  private headerBytes: Uint8Array = new Uint8Array(0);
  private headerTimer: number = -1;
  private streamSlotHeld: boolean = false;

  constructor(proxy: CastMediaProxy, conn: socket.TCPSocketConnection) {
    this.proxy = proxy; this.conn = conn;
    this.proxy.registerSocket(this);
    conn.on('message', (info: socket.SocketMessageInfo): void => {
      if (this.closed || this.handled) { return; }
      const chunk: Uint8Array = new Uint8Array(info.message);
      this.headerBytes = concatBytes(this.headerBytes, chunk);
      const end: number = indexOfHeaderEnd(this.headerBytes);
      if (end < 0) {
        if (this.headerBytes.length > MAX_HEADER_BYTES) {
          this.handled = true; this.sendSimple(431, 'Request Header Fields Too Large').finally((): void => this.close());
        }
        return;
      }
      this.handled = true;
      if (this.headerTimer >= 0) { clearTimeout(this.headerTimer); this.headerTimer = -1; }
      const text: string = UTF8_DECODER.decodeToString(this.headerBytes.subarray(0, end));
      this.headerBytes = new Uint8Array(0);
      this.handleRequest(text).catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'stream error code=%{public}d', err.code ?? -1);
      }).finally((): void => this.close());
    });
    conn.on('close', (): void => this.close());
    conn.on('error', (): void => this.close());
    this.headerTimer = setTimeout((): void => this.close(), HEADER_TIMEOUT_MS);
  }

  private async sendSimple(status: number, reason: string, extra: string = ''): Promise<void> {
    if (this.closed) { return; }
    const head: string = 'HTTP/1.1 ' + status + ' ' + reason + '\r\n' + extra +
      'Content-Length: 0\r\nConnection: close\r\n\r\n';
    try { await this.conn.send({ data: exactBuffer(encodeUtf8(head)) }); } catch {}
  }

  private async handleRequest(rawHead: string): Promise<void> {
    if (this.closed || !this.proxy.isRunning()) { return; }
    const lines: string[] = rawHead.split('\r\n');
    if (lines.length === 0) { await this.sendSimple(400, 'Bad Request'); return; }
    const reqParts: string[] = lines[0].split(' ');
    if (reqParts.length < 2) { await this.sendSimple(400, 'Bad Request'); return; }
    const method: string = reqParts[0].toUpperCase();
    const target: string = reqParts[1];
    if (method !== 'GET' && method !== 'HEAD') {
      await this.sendSimple(405, 'Method Not Allowed', 'Allow: GET, HEAD\r\n'); return;
    }
    const qIdx: number = target.indexOf('?');
    const pathOnly: string = qIdx >= 0 ? target.substring(0, qIdx) : target;
    if (pathOnly.indexOf('..') >= 0 || pathOnly.indexOf('%2e') >= 0 || pathOnly.indexOf('%2E') >= 0) {
      await this.sendSimple(403, 'Forbidden'); return;
    }
    const segs: string[] = pathOnly.split('/');
    // Expected: ['', 's', token, assetId, fileName]
    if (segs.length < 5 || segs[1] !== 's') { await this.sendSimple(404, 'Not Found'); return; }
    const src: CastProxySource | undefined = this.proxy.authorize(segs[2], segs[3]);
    if (src === undefined) { await this.sendSimple(403, 'Forbidden'); return; }
    this.proxy.touchActivity();

    let rangeHeader: string = '';
    for (let i = 1; i < lines.length; i++) {
      const colon: number = lines[i].indexOf(':');
      if (colon > 0 && lines[i].substring(0, colon).trim().toLowerCase() === 'range') {
        rangeHeader = lines[i].substring(colon + 1).trim();
        break;
      }
    }

    const totalSize: number = src.size;
    if (totalSize <= 0) { await this.sendSimple(404, 'Not Found'); return; }
    let start: number = 0;
    let end: number = totalSize - 1;
    let isPartial: boolean = false;
    if (rangeHeader.length > 0) {
      const parsed: ParsedRange = parseByteRange(rangeHeader, totalSize);
      if (parsed.unsatisfiable || !parsed.valid) {
        await this.sendSimple(416, 'Range Not Satisfiable', 'Content-Range: bytes */' + totalSize + '\r\n');
        return;
      }
      start = parsed.start;
      end = parsed.end;
      isPartial = true;
    }
    const contentLen: number = end - start + 1;
    const dlnaHeaders: string =
      'Content-Type: ' + src.mime + '\r\n' +
      'Accept-Ranges: bytes\r\n' +
      'Content-Length: ' + contentLen + '\r\n' +
      (isPartial ? 'Content-Range: bytes ' + start + '-' + end + '/' + totalSize + '\r\n' : '') +
      'transferMode.dlna.org: Streaming\r\n' +
      'contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n' +
      'Connection: close\r\n\r\n';
    const statusLine: string = isPartial ? 'HTTP/1.1 206 Partial Content\r\n' : 'HTTP/1.1 200 OK\r\n';
    if (method === 'HEAD') {
      await this.conn.send({ data: exactBuffer(encodeUtf8(statusLine + dlnaHeaders)) });
      return;
    }
    if (!this.proxy.tryAcquireStream()) {
      await this.sendSimple(503, 'Service Unavailable'); return;
    }
    this.streamSlotHeld = true;
    let openedFile: fs.File | undefined = undefined;
    let readFd: number = -1;
    let baseOffset: number = 0;
    try {
      if (src.path.length > 0) {
        openedFile = await fs.open(src.path, fs.OpenMode.READ_ONLY);
        readFd = openedFile.fd;
      } else if (src.fd >= 0) {
        readFd = src.fd;
        baseOffset = src.offset;
      } else {
        await this.sendSimple(404, 'Not Found'); return;
      }
      await this.conn.send({ data: exactBuffer(encodeUtf8(statusLine + dlnaHeaders)) });
      const buf: ArrayBuffer = new ArrayBuffer(CHUNK_BYTES);
      let cursor: number = start;
      while (!this.closed && this.proxy.isRunning() && cursor <= end) {
        const want: number = Math.min(CHUNK_BYTES, end - cursor + 1);
        const got: number = await fs.read(readFd, buf, { offset: baseOffset + cursor, length: want });
        if (got <= 0 || this.closed || !this.proxy.isRunning()) { break; }
        const slice: ArrayBuffer = got === CHUNK_BYTES ? buf : buf.slice(0, got);
        await this.conn.send({ data: slice });
        cursor += got;
        this.proxy.touchActivity();
      }
    } finally {
      if (openedFile !== undefined) { try { await fs.close(openedFile); } catch {} }
    }
  }

  close(): void {
    if (this.closed) { return; }
    this.closed = true;
    if (this.headerTimer >= 0) { clearTimeout(this.headerTimer); this.headerTimer = -1; }
    if (this.streamSlotHeld) { this.streamSlotHeld = false; this.proxy.releaseStream(); }
    this.proxy.unregisterSocket(this);
    try { this.conn.close().catch((): void => {}); } catch {}
  }
}

export class CastMediaProxy {
  private server: socket.TCPSocketServer | undefined = undefined;
  private runningValue: boolean = false;
  private address: string = '';
  private port: number = 0;
  private token: string = '';
  private source: CastProxySource | undefined = undefined;
  private urlValue: string = '';
  private sockets: Set<CastProxyConnection> = new Set<CastProxyConnection>();
  private activeStreams: number = 0;
  private ttlTimer: number = -1;
  private idleTimer: number = -1;
  private netConn: connection.NetConnection | undefined = undefined;
  private sessionSeq: number = 0;

  isRunning(): boolean { return this.runningValue; }
  currentUrl(): string { return this.runningValue ? this.urlValue : ''; }
  currentAddress(): string { return this.runningValue ? this.address : ''; }

  registerSocket(c: CastProxyConnection): void { this.sockets.add(c); }
  unregisterSocket(c: CastProxyConnection): void { this.sockets.delete(c); }

  tryAcquireStream(): boolean {
    if (!this.runningValue || this.activeStreams >= MAX_ACTIVE_STREAMS) { return false; }
    this.activeStreams++;
    return true;
  }
  releaseStream(): void { if (this.activeStreams > 0) { this.activeStreams--; } }

  authorize(token: string, assetId: string): CastProxySource | undefined {
    if (!this.runningValue || this.source === undefined) { return undefined; }
    if (!timingSafeEqual(token, this.token) || !timingSafeEqual(assetId, this.source.assetId)) {
      return undefined;
    }
    return this.source;
  }

  touchActivity(): void {
    if (!this.runningValue) { return; }
    if (this.idleTimer >= 0) { clearTimeout(this.idleTimer); }
    this.idleTimer = setTimeout((): void => { this.stop().catch((): void => {}); }, IDLE_TIMEOUT_MS);
  }

  async start(source: CastProxySource): Promise<string> {
    await this.stop();
    const lanIp: string = await resolveLocalLanIpv4();
    if (lanIp.length === 0) { throw new Error('请先连接 Wi-Fi 局域网'); }
    let fileSize: number = source.size;
    if (fileSize <= 0 && source.path.length > 0) {
      try { fileSize = (await fs.stat(source.path)).size; } catch { fileSize = 0; }
    }
    if (fileSize <= 0) { throw new Error('无法读取本地媒体文件大小'); }

    const normalized: CastProxySource = new CastProxySource();
    normalized.assetId = sanitizeSegment(source.assetId, 'media');
    normalized.fileName = sanitizeSegment(source.fileName, 'video.mp4');
    normalized.mime = source.mime.length > 0 ? source.mime : mimeForFileName(source.fileName);
    normalized.path = source.path;
    normalized.fd = source.fd;
    normalized.offset = Math.max(0, source.offset);
    normalized.size = fileSize;

    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      if (!this.runningValue || this.sockets.size >= MAX_SOCKETS) {
        conn.close().catch((): void => {}); return;
      }
      try { new CastProxyConnection(this, conn); } catch { conn.close().catch((): void => {}); }
    });
    server.on('error', (err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'proxy server error code=%{public}d', err.code ?? -1);
    });

    let boundPort: number = 0;
    for (let attempt = 0; attempt < 4 && boundPort === 0; attempt++) {
      const candidate: number = PORT_MIN + Math.floor(Math.random() * (PORT_MAX - PORT_MIN + 1));
      try { await server.listen({ address: lanIp, port: candidate, family: 1 }); boundPort = candidate; } catch {}
    }
    if (boundPort === 0) {
      await server.close().catch((): void => {});
      throw new Error('局域网投屏代理启动失败');
    }

    this.server = server;
    this.address = lanIp;
    this.port = boundPort;
    this.token = util.generateRandomUUID(true).split('-').join('');
    this.source = normalized;
    this.runningValue = true;
    this.urlValue = 'http://' + lanIp + ':' + boundPort + '/s/' + this.token + '/' +
      normalized.assetId + '/' + normalized.fileName;
    const seq: number = ++this.sessionSeq;
    this.ttlTimer = setTimeout((): void => { this.stop().catch((): void => {}); }, HARD_TTL_MS);
    this.touchActivity();
    try {
      const nc: connection.NetConnection = connection.createNetConnection();
      nc.on('netLost', (): void => { if (this.sessionSeq === seq) { this.stop().catch((): void => {}); } });
      nc.register((): void => {});
      this.netConn = nc;
    } catch {}
    return this.urlValue;
  }

  async stop(): Promise<void> {
    this.sessionSeq++;
    this.runningValue = false;
    this.urlValue = '';
    this.token = '';
    this.source = undefined;
    if (this.ttlTimer >= 0) { clearTimeout(this.ttlTimer); this.ttlTimer = -1; }
    if (this.idleTimer >= 0) { clearTimeout(this.idleTimer); this.idleTimer = -1; }
    const nc: connection.NetConnection | undefined = this.netConn;
    this.netConn = undefined;
    if (nc !== undefined) { try { nc.unregister((): void => {}); } catch {} }
    for (const c of Array.from(this.sockets)) { c.close(); }
    this.sockets.clear();
    this.activeStreams = 0;
    const srv: socket.TCPSocketServer | undefined = this.server;
    this.server = undefined;
    if (srv !== undefined) { await srv.close().catch((): void => {}); }
  }
}
