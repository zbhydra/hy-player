import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, statfs } from '@kit.CoreFileKit';
import { connection, socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { encodeUtf8, exactBuffer } from '../../data/AtomicFile';
import { LibraryRepository } from '../../data/LibraryRepository';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';

const DOMAIN: number = 0x0000;
const TAG: string = 'WifiTransfer';
const TOKEN_TTL_MS: number = 30 * 60 * 1000;
const MAX_HEADER_BYTES: number = 16 * 1024;
const MAX_UPLOAD_BYTES: number = 4 * 1024 * 1024 * 1024;
const FREE_SPACE_RESERVE: number = 64 * 1024 * 1024;
const MAX_REQUESTS_PER_MINUTE: number = 10;
const MAX_CONNECTIONS: number = 8;
const HEADER_TIMEOUT_MS: number = 15 * 1000;
const BODY_IDLE_TIMEOUT_MS: number = 60 * 1000;
const MAX_NAME_LENGTH: number = 128;
const MAX_NAME_BYTES: number = 180;
const PORT_MIN: number = 49152;
const PORT_MAX: number = 65535;
const INBOX_DIR: string = 'inbox';
const ALLOWED_SUFFIXES: Set<string> = new Set<string>([
  '.mp4', '.mkv', '.mov', '.ts', '.m4v', '.webm', '.avi', '.mp3', '.flac', '.m4a', '.aac',
  '.wav', '.ogg', '.opus', '.srt', '.ass', '.ssa', '.vtt', '.smi', '.sub'
]);
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

export class WifiFailure extends Error {
  readonly key: string;
  constructor(key: string) { super(key); this.key = key; }
}
export class WifiTransferFile { name: string = ''; path: string = ''; size: number = 0; modified: number = 0; }
export class WifiTransferInfo {
  running: boolean = false; url: string = ''; address: string = ''; port: number = 0;
  code: string = ''; expiresAt: number = 0; files: WifiTransferFile[] = [];
}
export type WifiTransferListener = () => void;

class UploadTarget {
  partPath: string = ''; finalPath: string = ''; displayName: string = '';
  expected: number = 0; received: number = 0; file: fs.File | undefined = undefined;
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  if (a.length === 0) { return b; }
  const out: Uint8Array = new Uint8Array(a.length + b.length);
  out.set(a, 0); out.set(b, a.length);
  return out;
}

function indexOfHeaderEnd(b: Uint8Array): number {
  for (let i = 3; i < b.length; i++) {
    if (b[i] === 10 && b[i - 1] === 13 && b[i - 2] === 10 && b[i - 3] === 13) { return i - 3; }
  }
  return -1;
}

export function isPrivateIpv4(address: string): boolean {
  const parts: string[] = address.split('.');
  if (parts.length !== 4) { return false; }
  const o: number[] = [0, 0, 0, 0];
  for (let i = 0; i < 4; i++) {
    if (!/^(?:0|[1-9][0-9]{0,2})$/.test(parts[i])) { return false; }
    const n: number = Number(parts[i]);
    if (n < 0 || n > 255) { return false; }
    o[i] = n;
  }
  return o[0] === 10 || (o[0] === 172 && o[1] >= 16 && o[1] <= 31) || (o[0] === 192 && o[1] === 168);
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length === 0 || a.length !== b.length) { return false; }
  let diff: number = 0;
  for (let i = 0; i < a.length; i++) { diff |= a.charCodeAt(i) ^ b.charCodeAt(i); }
  return diff === 0;
}

function sanitizeFileName(raw: string): string {
  if (raw.indexOf('/') >= 0 || raw.indexOf('\\') >= 0 || raw.indexOf('..') >= 0) { return ''; }
  let out: string = '';
  for (let i = 0; i < raw.length && out.length < MAX_NAME_LENGTH; i++) {
    const ch: string = raw.charAt(i);
    const code: number = raw.charCodeAt(i);
    if (code >= 32 && code !== 127 && '/\\:*?"<>|'.indexOf(ch) < 0) { out += ch; }
  }
  out = out.trim();
  if (out === '' || out === '.' || out === '..') { return ''; }
  while (out.length > 1 && encodeUtf8(out).byteLength > MAX_NAME_BYTES) { out = out.substring(0, out.length - 1); }
  return out;
}

function queryParam(target: string, key: string): string {
  const q: number = target.indexOf('?');
  if (q < 0) { return ''; }
  for (const part of target.substring(q + 1).split('&')) {
    const eq: number = part.indexOf('=');
    if (eq > 0 && part.substring(0, eq) === key) {
      try { return decodeURIComponent(part.substring(eq + 1)); } catch (_err) { return ''; }
    }
  }
  return '';
}

class WifiHttpConnection {
  private service: WifiTransferService;
  private conn: socket.TCPSocketConnection;
  private closed: boolean = false;
  private headerBytes: Uint8Array = new Uint8Array(0);
  private headParsed: boolean = false;
  private method: string = '';
  private target: string = '';
  private headers: Map<string, string> = new Map<string, string>();
  private upload: UploadTarget | undefined = undefined;
  private uploadId: number = 0;
  private remoteAddress: string = '';
  private chain: Promise<void> = Promise.resolve();
  private headerTimer: number = -1;
  private bodyTimer: number = -1;

  constructor(service: WifiTransferService, conn: socket.TCPSocketConnection) {
    this.service = service; this.conn = conn;
    this.service.registerConnection(this);
    conn.on('message', (info: socket.SocketMessageInfo): void => {
      const bytes: Uint8Array = new Uint8Array(info.message);
      this.chain = this.chain.then((): Promise<void> => this.process(bytes)).catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'request failed code=%{public}d', err.code); this.close();
      });
    });
    conn.on('close', (): void => this.close());
    conn.on('error', (): void => this.close());
    this.headerTimer = setTimeout((): void => { this.close(); }, HEADER_TIMEOUT_MS);
  }

  private armBodyTimer(): void {
    if (this.bodyTimer >= 0) { clearTimeout(this.bodyTimer); }
    this.bodyTimer = setTimeout((): void => { this.close(); }, BODY_IDLE_TIMEOUT_MS);
  }

  private async process(bytes: Uint8Array): Promise<void> {
    if (this.closed || !this.service.isRunning()) { this.close(); return; }
    if (this.remoteAddress === '') {
      try { this.remoteAddress = (await this.conn.getRemoteAddress()).address; } catch (_err) { this.remoteAddress = ''; }
    }
    if (this.closed || !this.service.isRunning()) { this.close(); return; }
    if (!this.headParsed) {
      this.headerBytes = concatBytes(this.headerBytes, bytes);
      const end: number = indexOfHeaderEnd(this.headerBytes);
      if (end < 0) {
        if (this.headerBytes.length > MAX_HEADER_BYTES) { await this.respond(431, 'Request Header Fields Too Large', '请求头过大'); }
        return;
      }
      if (end > MAX_HEADER_BYTES) { await this.respond(431, 'Request Header Fields Too Large', '请求头过大'); return; }
      const head: string = UTF8_DECODER.decodeToString(this.headerBytes.subarray(0, end));
      const body: Uint8Array = this.headerBytes.subarray(end + 4);
      this.headerBytes = new Uint8Array(0); this.headParsed = true;
      if (this.headerTimer >= 0) { clearTimeout(this.headerTimer); this.headerTimer = -1; }
      await this.handleHead(head);
      if (!this.closed && this.upload !== undefined && body.length > 0) { await this.handleBody(body); }
      return;
    }
    if (this.upload !== undefined) { await this.handleBody(bytes); }
  }

  private async handleHead(head: string): Promise<void> {
    const lines: string[] = head.split('\r\n');
    const req: string[] = lines.length > 0 ? lines[0].split(' ') : [];
    if (req.length < 2) { await this.respond(400, 'Bad Request', '请求格式错误'); return; }
    this.method = req[0].toUpperCase(); this.target = req[1];
    let dup: boolean = false;
    for (let i = 1; i < lines.length; i++) {
      const c: number = lines[i].indexOf(':');
      if (c <= 0) { continue; }
      const k: string = lines[i].substring(0, c).trim().toLowerCase();
      if (this.headers.has(k)) { dup = true; continue; }
      this.headers.set(k, lines[i].substring(c + 1).trim());
    }
    if (dup) { await this.respond(400, 'Bad Request', '重复请求头'); return; }
    if (this.headers.has('expect') || this.headers.has('transfer-encoding') || this.headers.has('range')) {
      await this.respond(400, 'Bad Request', '不支持的请求'); return;
    }
    if (!this.service.fromPrivateAddress(this.remoteAddress)) { await this.respond(404, 'Not Found', 'Not Found'); return; }
    if (!this.service.allowRequest(this.remoteAddress)) { await this.respond(429, 'Too Many Requests', '请求过于频繁'); return; }
    const path: string = this.target.split('?')[0];
    if (this.method === 'GET') {
      if (path !== '/' || !this.service.tokenMatches(queryParam(this.target, 't'))) { await this.respond(404, 'Not Found', 'Not Found'); return; }
      await this.respondHtml(200, this.service.pageHtml()); return;
    }
    if (this.method !== 'POST') { await this.respond(405, 'Method Not Allowed', 'Method Not Allowed'); return; }
    if (path !== '/upload') { await this.respond(404, 'Not Found', 'Not Found'); return; }
    await this.beginUpload();
  }

  private async beginUpload(): Promise<void> {
    if (!this.service.tokenMatches(queryParam(this.target, 't')) || !this.service.codeMatches(queryParam(this.target, 'code'))) {
      await this.respond(404, 'Not Found', 'Not Found'); return;
    }
    const rawLen: string = this.headers.get('content-length') ?? '';
    const expected: number = /^[0-9]{1,12}$/.test(rawLen) ? Number(rawLen) : -1;
    if (!Number.isFinite(expected) || expected <= 0) { await this.respond(411, 'Length Required', '缺少 Content-Length'); return; }
    if (expected > MAX_UPLOAD_BYTES) { await this.respond(413, 'Payload Too Large', '文件超过 4GB'); return; }
    const name: string = sanitizeFileName(queryParam(this.target, 'name'));
    if (name === '') { await this.respond(400, 'Bad Request', '文件名无效'); return; }
    const dot: number = name.lastIndexOf('.');
    if (dot < 0 || !ALLOWED_SUFFIXES.has(name.substring(dot).toLowerCase())) {
      await this.respond(415, 'Unsupported Media Type', '不支持的文件类型'); return;
    }
    const uploadId: number = this.service.beginUpload();
    if (uploadId === 0) { await this.respond(409, 'Conflict', '已有上传进行中'); return; }
    this.uploadId = uploadId;
    const stamp: string = Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    const t: UploadTarget = new UploadTarget();
    t.partPath = this.service.inboxDir() + '/' + stamp + '.part';
    t.finalPath = this.service.inboxDir() + '/' + stamp + '_' + name;
    t.displayName = name; t.expected = expected;
    this.upload = t; this.armBodyTimer();
    let free: number = -1;
    try { free = await statfs.getFreeSize(this.service.inboxDir()); } catch (_err) { free = -1; }
    if (this.closed || this.upload !== t) { this.cleanupUpload(t); this.service.endUpload(this.uploadId); return; }
    if (free < expected + FREE_SPACE_RESERVE) { await this.failUpload(507, 'Insufficient Storage', '存储空间不足'); return; }
    try { t.file = fs.openSync(t.partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC); }
    catch (_err) { await this.failUpload(507, 'Insufficient Storage', '存储空间不足'); return; }
    if (this.closed || this.upload !== t) { this.upload = undefined; this.cleanupUpload(t); this.service.endUpload(this.uploadId); }
  }

  private async handleBody(bytes: Uint8Array): Promise<void> {
    const t: UploadTarget | undefined = this.upload;
    if (t === undefined || t.file === undefined) { return; }
    if (t.received + bytes.length > t.expected) { await this.failUpload(400, 'Bad Request', '上传长度不匹配'); return; }
    try {
      let off: number = 0;
      while (off < bytes.length) {
        const w: number = fs.writeSync(t.file.fd, exactBuffer(bytes.subarray(off)));
        if (w <= 0) { throw new Error('short write'); }
        off += w;
      }
    } catch (_err) { await this.failUpload(507, 'Insufficient Storage', '存储空间不足'); return; }
    t.received += bytes.length; this.armBodyTimer();
    if (t.received === t.expected) { await this.finishUpload(); }
  }

  private async finishUpload(): Promise<void> {
    const t: UploadTarget | undefined = this.upload;
    this.upload = undefined;
    if (t === undefined) { return; }
    try {
      if (t.file !== undefined) { fs.fsyncSync(t.file.fd); fs.closeSync(t.file); t.file = undefined; }
      fs.renameSync(t.partPath, t.finalPath);
      this.service.endUpload(this.uploadId); this.service.notifyInbox();
      await this.respondHtml(200, this.service.doneHtml(t.displayName));
    } catch (_err) {
      this.cleanupUpload(t); this.service.endUpload(this.uploadId);
      await this.respond(507, 'Insufficient Storage', '存储空间不足');
    }
  }

  private async failUpload(status: number, reason: string, msg: string): Promise<void> {
    const t: UploadTarget | undefined = this.upload;
    this.upload = undefined;
    if (t !== undefined) { this.cleanupUpload(t); }
    this.service.endUpload(this.uploadId);
    await this.respond(status, reason, msg);
  }

  private cleanupUpload(t: UploadTarget): void {
    if (t.file !== undefined) { try { fs.closeSync(t.file); } catch (_err) {} t.file = undefined; }
    try { fs.unlinkSync(t.partPath); } catch (_err) {}
  }

  private async respond(status: number, reason: string, msg: string): Promise<void> {
    await this.sendThenClose('HTTP/1.1 ' + status + ' ' + reason + '\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: ' +
      encodeUtf8(msg).byteLength + '\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n' + msg);
  }

  private async respondHtml(status: number, html: string): Promise<void> {
    await this.sendThenClose('HTTP/1.1 ' + status + ' OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ' +
      encodeUtf8(html).byteLength +
      '\r\nContent-Security-Policy: default-src \'none\'; style-src \'unsafe-inline\'; script-src \'unsafe-inline\'; connect-src \'self\'\r\n' +
      'X-Content-Type-Options: nosniff\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n' + html);
  }

  private async sendThenClose(data: string): Promise<void> {
    if (!this.closed && this.service.isRunning()) { try { await this.conn.send({ data: data }); } catch (_err) {} }
    this.close();
  }

  close(): void {
    if (this.closed) { return; }
    this.closed = true;
    if (this.headerTimer >= 0) { clearTimeout(this.headerTimer); this.headerTimer = -1; }
    if (this.bodyTimer >= 0) { clearTimeout(this.bodyTimer); this.bodyTimer = -1; }
    if (this.upload !== undefined) { this.cleanupUpload(this.upload); this.upload = undefined; this.service.endUpload(this.uploadId); }
    this.service.unregisterConnection(this);
    this.conn.close().catch((): void => {});
  }
}

export class WifiTransferService {
  private static instanceValue: WifiTransferService | undefined = undefined;
  static instance(): WifiTransferService {
    if (WifiTransferService.instanceValue === undefined) { WifiTransferService.instanceValue = new WifiTransferService(); }
    return WifiTransferService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private server: socket.TCPSocketServer | undefined = undefined;
  private address: string = ''; private port: number = 0; private token: string = ''; private code: string = '';
  private expiresAt: number = 0; private runningValue: boolean = false;
  private uploadActive: boolean = false; private uploadOwnerId: number = 0; private uploadSeq: number = 0;
  private filesValue: WifiTransferFile[] = []; private listeners: WifiTransferListener[] = [];
  private requestTimes: Map<string, number[]> = new Map<string, number[]>();
  private connections: Set<WifiHttpConnection> = new Set<WifiHttpConnection>();
  private expiryTimer: number = -1; private stopRequested: boolean = false;
  private lifecycle: Promise<void> = Promise.resolve(); private sessionId: number = 0;
  private netConnection: connection.NetConnection | undefined = undefined;
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private networkEpoch: number = -1;

  constructor() { this.consent.onRevoked((): void => { this.stop().catch((): void => {}); }); }

  addListener(l: WifiTransferListener): void { if (this.listeners.indexOf(l) < 0) { this.listeners.push(l); } }
  removeListener(l: WifiTransferListener): void { const i: number = this.listeners.indexOf(l); if (i >= 0) { this.listeners.splice(i, 1); } }
  private notify(): void { for (const l of this.listeners.slice()) { try { l(); } catch (_err) {} } }
  isRunning(): boolean { return this.runningValue && !this.stopRequested && this.consent.isCurrent(this.networkEpoch); }
  canAcceptConnection(): boolean { return this.connections.size < MAX_CONNECTIONS; }
  registerConnection(c: WifiHttpConnection): void { this.connections.add(c); }
  unregisterConnection(c: WifiHttpConnection): void { this.connections.delete(c); }
  inboxDir(): string { return this.repo.filesDirPath() + '/' + INBOX_DIR; }
  notifyInbox(): void { this.refreshFiles(); this.notify(); }
  async loadInbox(context: common.UIAbilityContext): Promise<void> { await this.repo.init(context); this.notifyInbox(); }

  info(): WifiTransferInfo {
    const info: WifiTransferInfo = new WifiTransferInfo();
    info.running = this.isRunning(); info.address = this.address; info.port = this.port;
    info.code = info.running ? this.code : ''; info.expiresAt = this.expiresAt;
    info.url = info.running && this.token !== '' ? 'http://' + this.address + ':' + this.port.toString() + '/?t=' + this.token : '';
    info.files = this.files();
    return info;
  }

  files(): WifiTransferFile[] {
    return this.filesValue.map((f: WifiTransferFile): WifiTransferFile => {
      const c: WifiTransferFile = new WifiTransferFile();
      c.name = f.name; c.path = f.path; c.size = f.size; c.modified = f.modified;
      return c;
    });
  }

  refreshFiles(): void {
    if (this.repo.filesDirPath().length === 0) { return; }
    const list: WifiTransferFile[] = [];
    try {
      for (const name of fs.listFileSync(this.inboxDir())) {
        if (name.endsWith('.part')) { continue; }
        const path: string = this.inboxDir() + '/' + name;
        try {
          const st: fs.Stat = fs.statSync(path);
          if (st.isDirectory()) { continue; }
          const f: WifiTransferFile = new WifiTransferFile();
          const u: number = name.indexOf('_');
          f.name = u >= 0 ? name.substring(u + 1) : name; f.path = path; f.size = st.size; f.modified = st.mtime * 1000;
          list.push(f);
        } catch (_err) {}
      }
    } catch (_err) {}
    list.sort((a: WifiTransferFile, b: WifiTransferFile): number => b.modified - a.modified);
    this.filesValue = list;
  }

  async removeFile(path: string): Promise<void> {
    if (!this.filesValue.some((f: WifiTransferFile): boolean => f.path === path)) { return; }
    try { fs.unlinkSync(path); } catch (_err) {}
    this.notifyInbox();
  }

  async start(): Promise<void> {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) { throw new WifiFailure('networkDisabled'); }
    this.stopRequested = false;
    await this.enqueue(async (): Promise<void> => this.doStart(epoch));
  }

  private enqueue(op: () => Promise<void>): Promise<void> {
    const run: Promise<void> = this.lifecycle.then(op, op);
    this.lifecycle = run.catch((): void => {});
    return run;
  }

  private async doStart(epoch: number): Promise<void> {
    const active = (): boolean => !this.stopRequested && this.consent.isCurrent(epoch);
    await this.doStop();
    if (!active()) { throw new WifiFailure('cancelled'); }
    const address: string = await this.resolveLanAddress();
    if (!active()) { throw new WifiFailure('cancelled'); }
    try { if (!(await fs.access(this.inboxDir()))) { await fs.mkdir(this.inboxDir()); } } catch (_err) { throw new WifiFailure('storage'); }
    if (!active()) { throw new WifiFailure('cancelled'); }
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      if (!this.isRunning() || !this.canAcceptConnection()) { conn.close().catch((): void => {}); return; }
      try { new WifiHttpConnection(this, conn); } catch (_err) { conn.close().catch((): void => {}); }
    });
    server.on('error', (err: BusinessError): void => { hilog.warn(DOMAIN, TAG, 'server error code=%{public}d', err.code); });
    let bound: boolean = false; let boundPort: number = 0;
    for (let attempt = 0; attempt < 3 && !bound && active(); attempt++) {
      const port: number = PORT_MIN + Math.floor(Math.random() * (PORT_MAX - PORT_MIN + 1));
      try { await server.listen({ address: address, port: port, family: 1 }); boundPort = port; bound = true; } catch (_err) {}
    }
    if (!bound) { await server.close().catch((): void => {}); throw new WifiFailure('bind'); }
    if (!active()) { await server.close().catch((): void => {}); throw new WifiFailure('cancelled'); }
    this.server = server; this.address = address; this.port = boundPort;
    this.token = util.generateRandomUUID(true).split('-').join('');
    this.code = this.newPairingCode();
    this.expiresAt = Date.now() + TOKEN_TTL_MS;
    this.networkEpoch = epoch; this.runningValue = true; this.requestTimes.clear();
    const session: number = ++this.sessionId;
    try {
      const nc: connection.NetConnection = connection.createNetConnection();
      const onChange = (): void => { this.verifyNetwork(session).catch((): void => {}); };
      nc.on('netLost', onChange);
      nc.on('netCapabilitiesChange', (_i: connection.NetCapabilityInfo): void => { onChange(); });
      nc.register((err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code !== 0 && this.runningValue && this.sessionId === session) { this.stop().catch((): void => {}); }
      });
      this.netConnection = nc;
    } catch (_err) { this.netConnection = undefined; await this.doStop(); throw new WifiFailure('wifi'); }
    this.expiryTimer = setTimeout((): void => {
      this.stop().catch((): void => {});
    }, TOKEN_TTL_MS);
    this.refreshFiles(); this.notify();
  }

  async stop(): Promise<void> { this.stopRequested = true; await this.enqueue(async (): Promise<void> => this.doStop()); }

  private async doStop(): Promise<void> {
    this.sessionId++;
    const nc: connection.NetConnection | undefined = this.netConnection;
    this.netConnection = undefined;
    if (nc !== undefined) { try { nc.unregister((): void => {}); } catch (_err) {} }
    const srv: socket.TCPSocketServer | undefined = this.server;
    this.server = undefined; this.runningValue = false; this.networkEpoch = -1;
    this.token = ''; this.code = ''; this.expiresAt = 0; this.uploadActive = false; this.uploadOwnerId = 0;
    if (this.expiryTimer >= 0) { clearTimeout(this.expiryTimer); this.expiryTimer = -1; }
    for (const c of Array.from(this.connections)) { c.close(); }
    if (srv !== undefined) { await srv.close().catch((): void => {}); }
    this.notify();
  }

  tokenMatches(t: string): boolean { return this.isRunning() && timingSafeEqual(t, this.token); }
  codeMatches(c: string): boolean { return this.isRunning() && timingSafeEqual(c, this.code); }
  fromPrivateAddress(a: string): boolean { return isPrivateIpv4(a); }

  allowRequest(address: string): boolean {
    const now: number = Date.now();
    const kept: number[] = (this.requestTimes.get(address) ?? []).filter((t: number): boolean => now - t < 60000);
    if (kept.length >= MAX_REQUESTS_PER_MINUTE) { this.requestTimes.set(address, kept); return false; }
    kept.push(now); this.requestTimes.set(address, kept);
    return true;
  }

  beginUpload(): number {
    if (this.uploadActive || !this.isRunning()) { return 0; }
    this.uploadOwnerId = ++this.uploadSeq; this.uploadActive = true; return this.uploadOwnerId;
  }
  endUpload(owner: number): void { if (owner !== 0 && this.uploadOwnerId === owner) { this.uploadActive = false; this.uploadOwnerId = 0; } }

  private newPairingCode(): string {
    const uuid: string = util.generateRandomUUID(true).split('-').join('');
    let v: number = 0;
    for (let i = 0; i < 6; i++) { v = v * 16 + parseInt(uuid.charAt(i), 16); }
    return (v % 1000000).toString().padStart(6, '0');
  }

  private async verifyNetwork(session: number): Promise<void> {
    if (!this.isRunning() || this.sessionId !== session) { return; }
    let cur: string = '';
    try { cur = await this.resolveLanAddress(); } catch (_err) { cur = ''; }
    if (this.runningValue && this.sessionId === session && (cur === '' || cur !== this.address)) { this.stop().catch((): void => {}); }
  }

  private async resolveLanAddress(): Promise<string> {
    let h: connection.NetHandle;
    try { h = await connection.getDefaultNet(); } catch (_err) { throw new WifiFailure('wifi'); }
    if (h === undefined || h.netId === 0) { throw new WifiFailure('wifi'); }
    let props: connection.ConnectionProperties; let caps: connection.NetCapabilities;
    try { props = await connection.getConnectionProperties(h); caps = await connection.getNetCapabilities(h); }
    catch (_err) { throw new WifiFailure('wifi'); }
    const b: connection.NetBearType[] = caps.bearerTypes;
    if ((!b.includes(connection.NetBearType.BEARER_WIFI) && !b.includes(connection.NetBearType.BEARER_ETHERNET)) ||
      b.includes(connection.NetBearType.BEARER_CELLULAR) || b.includes(connection.NetBearType.BEARER_VPN)) {
      throw new WifiFailure('wifi');
    }
    for (const link of props.linkAddresses) {
      if ((link.address.family === undefined || link.address.family === 1) && isPrivateIpv4(link.address.address)) { return link.address.address; }
    }
    throw new WifiFailure('wifi');
  }

  pageHtml(): string {
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
      '<title>HyPlayer Wi-Fi 传输</title><style>body{font-family:system-ui,-apple-system,sans-serif;margin:0;padding:24px;background:#f6f7fb;color:#1b1d22}' +
      'main{max-width:560px;margin:0 auto;background:#fff;border-radius:16px;padding:24px;box-shadow:0 6px 24px rgba(0,0,0,.08)}' +
      'h1{font-size:20px;margin:0 0 8px}p{color:#5a5f6a;line-height:1.6}input{width:100%;box-sizing:border-box;padding:12px;border:1px solid #ccd1da;border-radius:10px;margin:8px 0;font-size:16px}' +
      'button{width:100%;padding:12px;border:0;border-radius:10px;background:#2f6bff;color:#fff;font-size:16px;font-weight:600}' +
      '#msg{min-height:24px;color:#1b1d22}</style></head><body><main><h1>HyPlayer 收件箱</h1>' +
      '<p>输入手机页面上显示的 6 位配对码，选择视频、音频或字幕后上传。仅在同一可信局域网内使用。</p>' +
      '<input id="code" inputmode="numeric" maxlength="6" placeholder="6 位配对码"><input id="file" type="file" multiple>' +
      '<button id="send" type="button">上传</button><p id="msg"></p></main><script>' +
      'const b=document.getElementById("send");b.addEventListener("click",async()=>{const c=document.getElementById("code").value.trim();' +
      'const fs=document.getElementById("file").files;const m=document.getElementById("msg");' +
      'if(!/^\\d{6}$/.test(c)){m.textContent="请输入 6 位配对码";return;}const t=new URLSearchParams(location.search).get("t")||"";' +
      'for(const f of fs){m.textContent="上传 "+f.name+" …";try{const r=await fetch("/upload?t="+encodeURIComponent(t)+"&code="+c+"&name="+encodeURIComponent(f.name),{method:"POST",body:f});' +
      'm.textContent=f.name+"："+(r.ok?"完成":("失败 "+r.status));}catch(e){m.textContent=f.name+"：网络错误";}}});</script></body></html>';
  }

  doneHtml(name: string): string {
    const safe: string = name.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
      '<title>上传完成</title></head><body style="font-family:system-ui,sans-serif;padding:24px"><h1>上传完成</h1><p>' +
      safe + '</p><p>可继续上传，或回到手机导入。</p></body></html>';
  }
}
