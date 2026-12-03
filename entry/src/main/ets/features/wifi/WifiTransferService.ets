/**
 * L-18 Wi-Fi transfer: LAN-only HTTP upload inbox.
 *
 * Security invariants:
 * - binds one concrete private IPv4 address (never 0.0.0.0/::);
 * - refuses cellular-only / VPN-only networks and non-private addresses;
 * - 128-bit random token in the URL; token dies with stop()/TTL;
 * - every request re-checks the private source address;
 * - 6-digit pairing code, 10 requests/minute per IP, one upload at a time;
 * - only GET / and POST /upload; no listing, no download;
 * - uploads stream to inbox/<uuid>.part and rename only after full size;
 * - name is basename-only with a media suffix allowlist;
 * - logs never contain token, code, file name or URL.
 */

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, statfs } from '@kit.CoreFileKit';
import { connection, socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { util } from '@kit.ArkTS';
import { LibraryRepository } from '../../data/LibraryRepository';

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
const ALLOWED_SUFFIXES: string[] = [
  '.mp4', '.mkv', '.mov', '.ts', '.m4v', '.webm', '.avi',
  '.mp3', '.flac', '.m4a', '.aac', '.wav', '.ogg', '.opus',
  '.srt', '.ass', '.ssa', '.vtt', '.smi', '.sub'
];

export class WifiFailure extends Error {
  readonly key: string;

  constructor(key: string) {
    super(key);
    this.key = key;
  }
}

export class WifiTransferFile {
  name: string = '';
  path: string = '';
  size: number = 0;
  modified: number = 0;
}

export class WifiTransferInfo {
  running: boolean = false;
  url: string = '';
  address: string = '';
  port: number = 0;
  code: string = '';
  expiresAt: number = 0;
  files: WifiTransferFile[] = [];
}

export type WifiTransferListener = () => void;

class UploadTarget {
  partPath: string = '';
  finalPath: string = '';
  displayName: string = '';
  expected: number = 0;
  received: number = 0;
  file: fs.File | undefined = undefined;
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  if (a.length === 0) {
    return b;
  }
  const out: Uint8Array = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

function indexOfHeaderEnd(bytes: Uint8Array): number {
  for (let i = 3; i < bytes.length; i++) {
    if (bytes[i] === 10 && bytes[i - 1] === 13 && bytes[i - 2] === 10 && bytes[i - 3] === 13) {
      return i - 3;
    }
  }
  return -1;
}

function isPrivateIpv4(address: string): boolean {
  const parts: string[] = address.split('.');
  if (parts.length !== 4) {
    return false;
  }
  const a: number = parseInt(parts[0], 10);
  const b: number = parseInt(parts[1], 10);
  if (!Number.isFinite(a) || !Number.isFinite(b)) {
    return false;
  }
  if (a === 10) {
    return true;
  }
  if (a === 172 && b >= 16 && b <= 31) {
    return true;
  }
  return a === 192 && b === 168;
}

function sanitizeFileName(raw: string): string {
  if (raw.indexOf('/') >= 0 || raw.indexOf('\\') >= 0 || raw.indexOf('..') >= 0) {
    return '';
  }
  let out: string = '';
  for (let i = 0; i < raw.length && out.length < MAX_NAME_LENGTH; i++) {
    const ch: string = raw.charAt(i);
    const code: number = raw.charCodeAt(i);
    if (code < 32 || code === 127) {
      continue;
    }
    if ('/\\:*?"<>|'.indexOf(ch) >= 0) {
      continue;
    }
    out += ch;
  }
  out = out.trim();
  if (out === '' || out === '.' || out === '..') {
    return '';
  }
  const encoder: util.TextEncoder = new util.TextEncoder();
  while (out.length > 1 && encoder.encodeInto(out).byteLength > MAX_NAME_BYTES) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

function hasAllowedSuffix(name: string): boolean {
  const lower: string = name.toLowerCase();
  for (let i = 0; i < ALLOWED_SUFFIXES.length; i++) {
    if (lower.endsWith(ALLOWED_SUFFIXES[i])) {
      return true;
    }
  }
  return false;
}

function headerValue(headers: Map<string, string>, name: string): string {
  const value: string | undefined = headers.get(name);
  return value === undefined ? '' : value;
}

function queryParam(target: string, key: string): string {
  const q: number = target.indexOf('?');
  if (q < 0) {
    return '';
  }
  const parts: string[] = target.substring(q + 1).split('&');
  for (let i = 0; i < parts.length; i++) {
    const eq: number = parts[i].indexOf('=');
    if (eq <= 0 || parts[i].substring(0, eq) !== key) {
      continue;
    }
    try {
      return decodeURIComponent(parts[i].substring(eq + 1));
    } catch (err) {
      return '';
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
    this.service = service;
    this.conn = conn;
    this.service.registerConnection(this);
    this.remoteAddress = '';
    conn.on('message', (info: socket.SocketMessageInfo): void => {
      const bytes: Uint8Array = new Uint8Array(info.message);
      this.chain = this.chain.then((): Promise<void> => this.process(bytes))
        .catch((err: BusinessError): void => {
          hilog.warn(DOMAIN, TAG, 'request processing failed code=%{public}d', err.code);
          this.close();
        });
    });
    conn.on('close', (): void => this.close());
    conn.on('error', (): void => this.close());
    this.headerTimer = setTimeout((): void => {
      hilog.warn(DOMAIN, TAG, 'request header timeout');
      this.close();
    }, HEADER_TIMEOUT_MS);
  }

  private clearHeaderTimer(): void {
    if (this.headerTimer >= 0) {
      clearTimeout(this.headerTimer);
      this.headerTimer = -1;
    }
  }

  private armBodyTimer(): void {
    if (this.bodyTimer >= 0) {
      clearTimeout(this.bodyTimer);
    }
    this.bodyTimer = setTimeout((): void => {
      hilog.warn(DOMAIN, TAG, 'upload idle timeout');
      this.close();
    }, BODY_IDLE_TIMEOUT_MS);
  }

  private async ensureRemote(): Promise<void> {
    if (this.remoteAddress !== '') {
      return;
    }
    try {
      const remote: socket.NetAddress = await this.conn.getRemoteAddress();
      this.remoteAddress = remote.address;
    } catch (err) {
      this.remoteAddress = '';
    }
  }

  private async process(bytes: Uint8Array): Promise<void> {
    if (this.closed || !this.service.isRunning()) {
      this.close();
      return;
    }
    await this.ensureRemote();
    if (this.closed || !this.service.isRunning()) {
      this.close();
      return;
    }
    if (this.remoteAddress === '') {
      hilog.warn(DOMAIN, TAG, 'remote address unavailable');
    }
    if (!this.headParsed) {
      this.headerBytes = concatBytes(this.headerBytes, bytes);
      const end: number = indexOfHeaderEnd(this.headerBytes);
      if (end < 0) {
        if (this.headerBytes.length > MAX_HEADER_BYTES) {
          await this.respond(431, 'Request Header Fields Too Large', '请求头过大');
        }
        return;
      }
      if (end > MAX_HEADER_BYTES) {
        await this.respond(431, 'Request Header Fields Too Large', '请求头过大');
        return;
      }
      const head: string = this.decode(this.headerBytes.subarray(0, end));
      const body: Uint8Array = this.headerBytes.subarray(end + 4);
      this.headerBytes = new Uint8Array(0);
      this.headParsed = true;
      this.clearHeaderTimer();
      await this.handleHead(head);
      if (this.closed) {
        return;
      }
      if (this.upload !== undefined && body.length > 0) {
        await this.handleBody(body);
      }
      return;
    }
    if (this.upload !== undefined) {
      await this.handleBody(bytes);
    }
  }

  private decode(bytes: Uint8Array): string {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8',
      { fatal: false, ignoreBOM: true });
    return decoder.decodeToString(bytes);
  }

  private async handleHead(head: string): Promise<void> {
    const lines: string[] = head.split('\r\n');
    if (lines.length === 0) {
      await this.respond(400, 'Bad Request', '请求格式错误');
      return;
    }
    const requestLine: string[] = lines[0].split(' ');
    if (requestLine.length < 2) {
      await this.respond(400, 'Bad Request', '请求格式错误');
      return;
    }
    this.method = requestLine[0].toUpperCase();
    this.target = requestLine[1];
    hilog.info(DOMAIN, TAG, 'request private=%{public}d',
      this.service.fromPrivateAddress(this.remoteAddress) ? 1 : 0);
    let duplicateHeader: boolean = false;
    for (let i = 1; i < lines.length; i++) {
      const colon: number = lines[i].indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key: string = lines[i].substring(0, colon).trim().toLowerCase();
      const value: string = lines[i].substring(colon + 1).trim();
      if (this.headers.has(key)) {
        duplicateHeader = true;
        continue;
      }
      this.headers.set(key, value);
    }
    if (duplicateHeader) {
      await this.respond(400, 'Bad Request', '重复请求头');
      return;
    }
    if (this.headers.has('expect') ||
      this.headers.has('transfer-encoding') ||
      this.headers.has('range')) {
      await this.respond(400, 'Bad Request', '不支持的请求');
      return;
    }
    if (!this.service.fromPrivateAddress(this.remoteAddress)) {
      await this.respond(404, 'Not Found', 'Not Found');
      return;
    }
    if (!this.service.allowRequest(this.remoteAddress)) {
      await this.respond(429, 'Too Many Requests', '请求过于频繁');
      return;
    }
    const path: string = this.target.split('?')[0];
    if (this.method === 'GET') {
      if (path !== '/' || !this.service.tokenMatches(queryParam(this.target, 't'))) {
        await this.respond(404, 'Not Found', 'Not Found');
        return;
      }
      await this.respondHtml(200, this.service.pageHtml());
      return;
    }
    if (this.method !== 'POST') {
      await this.respond(405, 'Method Not Allowed', 'Method Not Allowed');
      return;
    }
    if (path !== '/upload') {
      await this.respond(404, 'Not Found', 'Not Found');
      return;
    }
    await this.beginUpload();
  }

  private async beginUpload(): Promise<void> {
    if (!this.service.tokenMatches(queryParam(this.target, 't')) ||
      !this.service.codeMatches(queryParam(this.target, 'code'))) {
      await this.respond(404, 'Not Found', 'Not Found');
      return;
    }
    const rawLength: string = headerValue(this.headers, 'content-length');
    if (!/^[0-9]{1,12}$/.test(rawLength)) {
      await this.respond(411, 'Length Required', '缺少 Content-Length');
      return;
    }
    const expected: number = Number(rawLength);
    if (!Number.isFinite(expected) || expected <= 0) {
      await this.respond(411, 'Length Required', '缺少 Content-Length');
      return;
    }
    if (expected > MAX_UPLOAD_BYTES) {
      await this.respond(413, 'Payload Too Large', '文件超过 4GB');
      return;
    }
    const name: string = sanitizeFileName(queryParam(this.target, 'name'));
    if (name === '') {
      await this.respond(400, 'Bad Request', '文件名无效');
      return;
    }
    if (!hasAllowedSuffix(name)) {
      await this.respond(415, 'Unsupported Media Type', '不支持的文件类型');
      return;
    }
    const uploadId: number = this.service.beginUpload();
    if (uploadId === 0) {
      await this.respond(409, 'Conflict', '已有上传进行中');
      return;
    }
    this.uploadId = uploadId;
    const stamp: string = Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
    const target: UploadTarget = new UploadTarget();
    target.partPath = this.service.inboxDir() + '/' + stamp + '.part';
    target.finalPath = this.service.inboxDir() + '/' + stamp + '_' + name;
    target.displayName = name;
    target.expected = expected;
    // Publish the target before any await so close()/stop() can clean it up.
    this.upload = target;
    this.armBodyTimer();
    let free: number = -1;
    try {
      free = await statfs.getFreeSize(this.service.inboxDir());
    } catch (err) {
      free = -1;
    }
    if (this.closed || this.upload !== target) {
      this.cleanupUpload(target);
      this.service.endUpload(this.uploadId);
      return;
    }
    if (free > 0 && free < expected + FREE_SPACE_RESERVE) {
      this.upload = undefined;
      this.cleanupUpload(target);
      this.service.endUpload(this.uploadId);
      await this.respond(507, 'Insufficient Storage', '存储空间不足');
      return;
    }
    try {
      target.file = fs.openSync(target.partPath,
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    } catch (err) {
      this.upload = undefined;
      this.cleanupUpload(target);
      this.service.endUpload(this.uploadId);
      await this.respond(507, 'Insufficient Storage', '存储空间不足');
      return;
    }
    if (this.closed || this.upload !== target) {
      this.upload = undefined;
      this.cleanupUpload(target);
      this.service.endUpload(this.uploadId);
      return;
    }
  }

  private async handleBody(bytes: Uint8Array): Promise<void> {
    const target: UploadTarget | undefined = this.upload;
    if (target === undefined || target.file === undefined) {
      return;
    }
    if (target.received + bytes.length > target.expected) {
      await this.failUpload(400, 'Bad Request', '上传长度不匹配');
      return;
    }
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const chunk: Uint8Array = bytes.subarray(offset);
        const exact: ArrayBuffer = chunk.buffer.slice(chunk.byteOffset,
          chunk.byteOffset + chunk.byteLength);
        const written: number = fs.writeSync(target.file.fd, exact);
        if (written <= 0) {
          throw new Error('short write');
        }
        offset += written;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'inbox write failed');
      await this.failUpload(507, 'Insufficient Storage', '存储空间不足');
      return;
    }
    target.received += bytes.length;
    this.armBodyTimer();
    if (target.received === target.expected) {
      await this.finishUpload();
    }
  }

  private async finishUpload(): Promise<void> {
    const target: UploadTarget | undefined = this.upload;
    this.upload = undefined;
    if (target === undefined) {
      return;
    }
    try {
      if (target.file !== undefined) {
        fs.fsyncSync(target.file.fd);
        fs.closeSync(target.file);
        target.file = undefined;
      }
      fs.renameSync(target.partPath, target.finalPath);
      this.service.endUpload(this.uploadId);
      this.service.notifyInbox();
      hilog.info(DOMAIN, TAG, 'inbox upload complete bytes=%{public}d', target.expected);
      await this.respondHtml(200, this.service.doneHtml(target.displayName));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'inbox finalize failed');
      this.cleanupUpload(target);
      this.service.endUpload(this.uploadId);
      await this.respond(507, 'Insufficient Storage', '存储空间不足');
    }
  }

  private async failUpload(status: number, reason: string, message: string): Promise<void> {
    const target: UploadTarget | undefined = this.upload;
    this.upload = undefined;
    if (target !== undefined) {
      this.cleanupUpload(target);
    }
    this.service.endUpload(this.uploadId);
    await this.respond(status, reason, message);
  }

  private cleanupUpload(target: UploadTarget): void {
    if (target.file !== undefined) {
      try {
        fs.closeSync(target.file);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'inbox close failed');
      }
      target.file = undefined;
    }
    try {
      fs.unlinkSync(target.partPath);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'inbox cleanup failed');
    }
  }

  private async respond(status: number, reason: string, message: string): Promise<void> {
    hilog.info(DOMAIN, TAG, 'response status=%{public}d', status);
    const body: string = message;
    const head: string = 'HTTP/1.1 ' + status + ' ' + reason + '\r\n' +
      'Content-Type: text/plain; charset=utf-8\r\n' +
      'Content-Length: ' + new util.TextEncoder().encodeInto(body).byteLength + '\r\n' +
      'X-Content-Type-Options: nosniff\r\n' +
      'Connection: close\r\n\r\n';
    await this.sendThenClose(head + body);
  }

  private async respondHtml(status: number, html: string): Promise<void> {
    const head: string = 'HTTP/1.1 ' + status + ' OK\r\n' +
      'Content-Type: text/html; charset=utf-8\r\n' +
      'Content-Length: ' + new util.TextEncoder().encodeInto(html).byteLength + '\r\n' +
      'Content-Security-Policy: default-src \'none\'; style-src \'unsafe-inline\'; ' +
      'script-src \'unsafe-inline\'; connect-src \'self\'\r\n' +
      'X-Content-Type-Options: nosniff\r\n' +
      'Cache-Control: no-store\r\n' +
      'Connection: close\r\n\r\n';
    await this.sendThenClose(head + html);
  }

  private async sendThenClose(data: string): Promise<void> {
    if (this.closed || !this.service.isRunning()) {
      this.close();
      return;
    }
    try {
      await this.conn.send({ data: data });
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'response send failed code=%{public}d', e.code);
    }
    this.close();
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.clearHeaderTimer();
    if (this.bodyTimer >= 0) {
      clearTimeout(this.bodyTimer);
      this.bodyTimer = -1;
    }
    if (this.upload !== undefined) {
      this.cleanupUpload(this.upload);
      this.upload = undefined;
      this.service.endUpload(this.uploadId);
    }
    this.service.unregisterConnection(this);
    this.conn.close().catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'connection close failed code=%{public}d', err.code);
    });
  }
}

export class WifiTransferService {
  private static instanceValue: WifiTransferService | undefined = undefined;

  static instance(): WifiTransferService {
    if (WifiTransferService.instanceValue === undefined) {
      WifiTransferService.instanceValue = new WifiTransferService();
    }
    return WifiTransferService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();
  private server: socket.TCPSocketServer | undefined = undefined;
  private address: string = '';
  private port: number = 0;
  private token: string = '';
  private code: string = '';
  private expiresAt: number = 0;
  private runningValue: boolean = false;
  private uploadActive: boolean = false;
  private uploadOwnerId: number = 0;
  private uploadSeq: number = 0;
  private filesValue: WifiTransferFile[] = [];
  private listeners: WifiTransferListener[] = [];
  private requestTimes: Map<string, number[]> = new Map<string, number[]>();
  private connections: Set<WifiHttpConnection> = new Set<WifiHttpConnection>();
  private expiryTimer: number = -1;
  private stopRequested: boolean = false;
  private lifecycle: Promise<void> = Promise.resolve();
  private sessionId: number = 0;
  private netConnection: connection.NetConnection | undefined = undefined;
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private networkEpoch: number = -1;

  constructor() {
    this.consent.onRevoked((): void => {
      this.stop().catch((): void => {});
    });
  }

  addListener(listener: WifiTransferListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  removeListener(listener: WifiTransferListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  private notify(): void {
    const listeners: WifiTransferListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      try {
        listeners[i]();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'listener failed');
      }
    }
  }

  isRunning(): boolean {
    return this.runningValue && !this.stopRequested && this.consent.isCurrent(this.networkEpoch);
  }

  canAcceptConnection(): boolean {
    return this.connections.size < MAX_CONNECTIONS;
  }

  registerConnection(connectionValue: WifiHttpConnection): void {
    this.connections.add(connectionValue);
  }

  unregisterConnection(connectionValue: WifiHttpConnection): void {
    this.connections.delete(connectionValue);
  }

  info(): WifiTransferInfo {
    const info: WifiTransferInfo = new WifiTransferInfo();
    info.running = this.isRunning();
    info.address = this.address;
    info.port = this.port;
    info.code = info.running ? this.code : '';
    info.expiresAt = this.expiresAt;
    info.url = info.running && this.token !== '' ?
      'http://' + this.address + ':' + this.port.toString() + '/?t=' + this.token : '';
    info.files = this.files();
    return info;
  }

  files(): WifiTransferFile[] {
    const result: WifiTransferFile[] = [];
    for (let i = 0; i < this.filesValue.length; i++) {
      const copy: WifiTransferFile = new WifiTransferFile();
      copy.name = this.filesValue[i].name;
      copy.path = this.filesValue[i].path;
      copy.size = this.filesValue[i].size;
      copy.modified = this.filesValue[i].modified;
      result.push(copy);
    }
    return result;
  }

  inboxDir(): string {
    return this.repo.filesDirPath() + '/' + INBOX_DIR;
  }

  private async ensureInbox(): Promise<void> {
    const dir: string = this.inboxDir();
    try {
      const exists: boolean = await fs.access(dir);
      if (!exists) {
        await fs.mkdir(dir);
      }
    } catch (err) {
      throw new WifiFailure('storage');
    }
  }

  notifyInbox(): void {
    this.refreshFiles();
    this.notify();
  }

  async loadInbox(context: common.UIAbilityContext): Promise<void> {
    await this.repo.init(context);
    this.notifyInbox();
  }

  refreshFiles(): void {
    if (this.repo.filesDirPath().length === 0) {
      return;
    }
    const list: WifiTransferFile[] = [];
    try {
      const names: string[] = fs.listFileSync(this.inboxDir());
      for (let i = 0; i < names.length; i++) {
        if (names[i].endsWith('.part')) {
          continue;
        }
        const path: string = this.inboxDir() + '/' + names[i];
        try {
          const stat: fs.Stat = fs.statSync(path);
          if (stat.isDirectory()) {
            continue;
          }
          const file: WifiTransferFile = new WifiTransferFile();
          const underscore: number = names[i].indexOf('_');
          file.name = underscore >= 0 ? names[i].substring(underscore + 1) : names[i];
          file.path = path;
          file.size = stat.size;
          file.modified = stat.mtime * 1000;
          list.push(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'inbox stat failed');
        }
      }
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'inbox not readable yet');
    }
    list.sort((a: WifiTransferFile, b: WifiTransferFile): number => b.modified - a.modified);
    this.filesValue = list;
  }

  async removeFile(path: string): Promise<void> {
    if (!this.filesValue.some((file: WifiTransferFile) => file.path === path)) {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'inbox remove failed');
    }
    this.notifyInbox();
  }

  async start(): Promise<void> {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) {
      throw new WifiFailure('networkDisabled');
    }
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
    if (!active()) {
      throw new WifiFailure('cancelled');
    }
    const address: string = await this.resolveLanAddress();
    if (!active()) {
      throw new WifiFailure('cancelled');
    }
    await this.ensureInbox();
    if (!active()) {
      throw new WifiFailure('cancelled');
    }
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    let bound: boolean = false;
    let boundPort: number = 0;
    let lastError: BusinessError | undefined = undefined;
    for (let attempt = 0; attempt < 3 && !bound && active(); attempt++) {
      const port: number = PORT_MIN + Math.floor(Math.random() * (PORT_MAX - PORT_MIN + 1));
      try {
        await server.listen({ address: address, port: port, family: 1 });
        boundPort = port;
        bound = true;
      } catch (err) {
        lastError = err as BusinessError;
      }
    }
    if (!bound) {
      try {
        await server.close();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'bind cleanup failed');
      }
      hilog.warn(DOMAIN, TAG, 'listen failed code=%{public}d',
        lastError !== undefined ? lastError.code : 0);
      throw new WifiFailure('bind');
    }
    if (!active()) {
      try {
        await server.close();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'cancelled start cleanup failed');
      }
      throw new WifiFailure('cancelled');
    }
    this.server = server;
    this.address = address;
    this.port = boundPort;
    this.token = util.generateRandomUUID(true).split('-').join('');
    this.code = this.newPairingCode();
    this.expiresAt = Date.now() + TOKEN_TTL_MS;
    this.networkEpoch = epoch;
    this.runningValue = true;
    this.requestTimes.clear();
    // on('connect')/on('error') are only valid after listen() succeeds.
    server.on('connect', (conn: socket.TCPSocketConnection): void => {
      if (!this.isRunning()) {
        conn.close().catch((): void => {});
        return;
      }
      if (!this.canAcceptConnection()) {
        hilog.warn(DOMAIN, TAG, 'connection limit reached');
        conn.close().catch((): void => {});
        return;
      }
      try {
        new WifiHttpConnection(this, conn);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'connection setup failed code=%{public}d', e.code);
        conn.close().catch((): void => {});
      }
    });
    server.on('error', (err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'server error code=%{public}d', err.code);
    });
    this.sessionId++;
    const session: number = this.sessionId;
    try {
      const netConnection: connection.NetConnection = connection.createNetConnection();
      const onNetworkChanged = (): void => {
        this.verifyNetwork(session).catch((): void => {});
      };
      netConnection.on('netLost', onNetworkChanged);
      netConnection.on('netCapabilitiesChange', (info: connection.NetCapabilityInfo): void => {
        onNetworkChanged();
      });
      netConnection.register((err: BusinessError): void => {
        if (err !== undefined && err !== null && err.code !== 0) {
          hilog.warn(DOMAIN, TAG, 'network listener register failed code=%{public}d', err.code);
          if (this.runningValue && this.sessionId === session) {
            this.stop().catch((): void => {});
          }
        }
      });
      this.netConnection = netConnection;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'network listener setup failed');
      this.netConnection = undefined;
      await this.doStop();
      throw new WifiFailure('wifi');
    }
    this.expiryTimer = setTimeout((): void => {
      hilog.info(DOMAIN, TAG, 'wifi transfer token expired');
      this.stop().catch((): void => {});
    }, TOKEN_TTL_MS);
    this.refreshFiles();
    hilog.info(DOMAIN, TAG, 'wifi transfer started port=%{public}d', this.port);
    this.notify();
  }

  async stop(): Promise<void> {
    this.stopRequested = true;
    await this.enqueue(async (): Promise<void> => this.doStop());
  }

  private async doStop(): Promise<void> {
    this.sessionId++;
    hilog.info(DOMAIN, TAG, 'stopping running=%{public}d', this.runningValue ? 1 : 0);
    const netConnection: connection.NetConnection | undefined = this.netConnection;
    this.netConnection = undefined;
    if (netConnection !== undefined) {
      try {
        netConnection.unregister((err: BusinessError): void => {
          if (err !== undefined && err !== null && err.code !== 0) {
            hilog.warn(DOMAIN, TAG, 'netLost unregister failed code=%{public}d', err.code);
          }
        });
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'netLost unregister threw');
      }
    }
    const server: socket.TCPSocketServer | undefined = this.server;
    this.server = undefined;
    this.runningValue = false;
    this.networkEpoch = -1;
    this.token = '';
    this.code = '';
    this.expiresAt = 0;
    this.uploadActive = false;
    this.uploadOwnerId = 0;
    if (this.expiryTimer >= 0) {
      clearTimeout(this.expiryTimer);
      this.expiryTimer = -1;
    }
    const open: WifiHttpConnection[] = [];
    this.connections.forEach((value: WifiHttpConnection): void => {
      open.push(value);
    });
    for (let i = 0; i < open.length; i++) {
      open[i].close();
    }
    if (server !== undefined) {
      try {
        await server.close();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'server close failed');
      }
    }
    this.notify();
    hilog.info(DOMAIN, TAG, 'stopped');
  }

  tokenMatches(token: string): boolean {
    return this.isRunning() && this.token !== '' && token === this.token;
  }

  codeMatches(code: string): boolean {
    return this.isRunning() && this.code !== '' && code === this.code;
  }

  fromPrivateAddress(address: string): boolean {
    return isPrivateIpv4(address);
  }

  allowRequest(address: string): boolean {
    const now: number = Date.now();
    let times: number[] = [];
    const existing: number[] | undefined = this.requestTimes.get(address);
    if (existing !== undefined) {
      times = existing;
    }
    const kept: number[] = [];
    for (let i = 0; i < times.length; i++) {
      if (now - times[i] < 60000) {
        kept.push(times[i]);
      }
    }
    if (kept.length >= MAX_REQUESTS_PER_MINUTE) {
      this.requestTimes.set(address, kept);
      return false;
    }
    kept.push(now);
    this.requestTimes.set(address, kept);
    return true;
  }

  beginUpload(): number {
    if (this.uploadActive || !this.isRunning()) {
      return 0;
    }
    this.uploadSeq++;
    this.uploadOwnerId = this.uploadSeq;
    this.uploadActive = true;
    return this.uploadOwnerId;
  }

  endUpload(owner: number): void {
    if (owner !== 0 && this.uploadOwnerId === owner) {
      this.uploadActive = false;
      this.uploadOwnerId = 0;
    }
  }

  private newPairingCode(): string {
    const uuid: string = util.generateRandomUUID(true).split('-').join('');
    let value: number = 0;
    for (let i = 0; i < 6; i++) {
      value = value * 16 + parseInt(uuid.charAt(i), 16);
    }
    let code: string = (value % 1000000).toString();
    while (code.length < 6) {
      code = '0' + code;
    }
    return code;
  }

  private async verifyNetwork(session: number): Promise<void> {
    if (!this.isRunning() || this.sessionId !== session) {
      return;
    }
    let current: string = '';
    try {
      current = await this.resolveLanAddress();
    } catch (err) {
      current = '';
    }
    if (!this.runningValue || this.sessionId !== session) {
      return;
    }
    if (current === '' || current !== this.address) {
      hilog.info(DOMAIN, TAG, 'LAN address changed or unavailable, stopping transfer');
      this.stop().catch((): void => {});
    }
  }

  private async resolveLanAddress(): Promise<string> {
    let handle: connection.NetHandle;
    try {
      handle = await connection.getDefaultNet();
    } catch (err) {
      throw new WifiFailure('wifi');
    }
    if (handle === undefined || handle.netId === 0) {
      throw new WifiFailure('wifi');
    }
    let props: connection.ConnectionProperties;
    let caps: connection.NetCapabilities;
    try {
      props = await connection.getConnectionProperties(handle);
      caps = await connection.getNetCapabilities(handle);
    } catch (err) {
      throw new WifiFailure('wifi');
    }
    let wifi: boolean = false;
    let ethernet: boolean = false;
    for (let i = 0; i < caps.bearerTypes.length; i++) {
      const bearer: connection.NetBearType = caps.bearerTypes[i];
      if (bearer === connection.NetBearType.BEARER_WIFI) {
        wifi = true;
      } else if (bearer === connection.NetBearType.BEARER_ETHERNET) {
        ethernet = true;
      }
    }
    if (!wifi && !ethernet) {
      throw new WifiFailure('wifi');
    }
    for (let i = 0; i < props.linkAddresses.length; i++) {
      const address: connection.NetAddress = props.linkAddresses[i].address;
      if ((address.family === undefined || address.family === 1) &&
        isPrivateIpv4(address.address)) {
        return address.address;
      }
    }
    throw new WifiFailure('wifi');
  }

  pageHtml(): string {
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width, initial-scale=1">' +
      '<title>HyPlayer Wi-Fi 传输</title><style>' +
      'body{font-family:system-ui,-apple-system,sans-serif;margin:0;padding:24px;background:#f6f7fb;color:#1b1d22}' +
      'main{max-width:560px;margin:0 auto;background:#fff;border-radius:16px;padding:24px;box-shadow:0 6px 24px rgba(0,0,0,.08)}' +
      'h1{font-size:20px;margin:0 0 8px}p{color:#5a5f6a;line-height:1.6}input{width:100%;box-sizing:border-box;padding:12px;border:1px solid #ccd1da;border-radius:10px;margin:8px 0;font-size:16px}' +
      'button{width:100%;padding:12px;border:0;border-radius:10px;background:#2f6bff;color:#fff;font-size:16px;font-weight:600}' +
      '#msg{min-height:24px;color:#1b1d22}</style></head><body><main>' +
      '<h1>HyPlayer 收件箱</h1><p>输入手机页面上显示的 6 位配对码，选择视频、音频或字幕后上传。仅在同一可信局域网内使用。</p>' +
      '<input id="code" inputmode="numeric" maxlength="6" placeholder="6 位配对码">' +
      '<input id="file" type="file" multiple>' +
      '<button id="send" type="button">上传</button><p id="msg"></p>' +
      '</main><script>' +
      'const b=document.getElementById("send");' +
      'b.addEventListener("click",async()=>{const c=document.getElementById("code").value.trim();' +
      'const fs=document.getElementById("file").files;const m=document.getElementById("msg");' +
      'if(!/^\\d{6}$/.test(c)){m.textContent="请输入 6 位配对码";return;}' +
      'const t=new URLSearchParams(location.search).get("t")||"";' +
      'for(const f of fs){m.textContent="上传 "+f.name+" …";' +
      'try{const r=await fetch("/upload?t="+encodeURIComponent(t)+"&code="+c+"&name="+encodeURIComponent(f.name),{method:"POST",body:f});' +
      'm.textContent=f.name+"："+(r.ok?"完成":("失败 "+r.status));}catch(e){m.textContent=f.name+"：网络错误";}}});' +
      '</script></body></html>';
  }

  doneHtml(name: string): string {
    const safe: string = name.replace(/&/g, '&amp;').replace(/</g, '&lt;')
      .replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width, initial-scale=1">' +
      '<title>上传完成</title></head><body style="font-family:system-ui,sans-serif;padding:24px">' +
      '<h1>上传完成</h1><p>' + safe + '</p><p>可继续上传，或回到手机导入。</p></body></html>';
  }
}
