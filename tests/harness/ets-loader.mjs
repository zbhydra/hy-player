// Direct ArkTS (.ets) loader for Node.js v24 using DevEco's bundled TypeScript compiler
// plus faithful HarmonyOS @kit.* shims for property testing and benchmarking.

import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = path.resolve(__dirname, '../..');
export const ETS_ROOT = path.join(REPO_ROOT, 'entry/src/main/ets');

const require = createRequire(import.meta.url);
const TS_PATHS = [
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript',
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor-ohos-plugin/node_modules/typescript'
];
let ts = null;
for (const p of TS_PATHS) {
  if (fs.existsSync(p)) {
    ts = require(p);
    break;
  }
}
if (!ts) {
  throw new Error('Could not locate TypeScript compiler in DevEco Studio');
}

function makeErr(code, message) {
  const e = new Error(message || `OHOS Error ${code}`);
  e.code = code;
  return e;
}

// Lightweight stateful in-memory/real-FS backed @kit.* shim environment
export function createOhosEnv(options = {}) {
  const baseDir = options.baseDir || fs.mkdtempSync('/tmp/hyplayer-test-');
  const filesDir = path.join(baseDir, 'files');
  const cacheDir = path.join(baseDir, 'cache');
  fs.mkdirSync(filesDir, { recursive: true });
  fs.mkdirSync(cacheDir, { recursive: true });

  const prefsStores = new Map();
  const assetStore = new Map();
  const persistedGrants = new Set();
  const activatedGrants = new Set();
  const appStorage = new Map();
  const logs = [];
  let fakeNowOffset = 0;
  let ioDelayMs = options.ioDelayMs || 0;
  let failNextWrite = false;
  let fsCallCounts = { stat: 0, lstat: 0, listFile: 0, read: 0, write: 0, open: 0, access: 0 };

  const delay = () => (ioDelayMs > 0 ? new Promise((r) => setTimeout(r, ioDelayMs)) : Promise.resolve());

  const wrapFsError = (err) => {
    if (err && typeof err.code === 'number') return err;
    if (err && err.code === 'ENOENT') return makeErr(13900002, err.message);
    if (err && err.code === 'EACCES') return makeErr(13900013, err.message);
    return makeErr(13900001, err?.message || String(err));
  };

  const statToOhos = (st) => ({
    size: st.size,
    mtime: Math.floor(st.mtimeMs / 1000),
    atime: Math.floor(st.atimeMs / 1000),
    ctime: Math.floor(st.ctimeMs / 1000),
    isFile: () => st.isFile(),
    isDirectory: () => st.isDirectory(),
    isSymbolicLink: () => st.isSymbolicLink()
  });

  const OpenMode = {
    READ_ONLY: 0o0,
    WRITE_ONLY: 0o1,
    READ_WRITE: 0o2,
    CREATE: 0o100,
    TRUNC: 0o1000,
    APPEND: 0o2000
  };

  const toNodeFlags = (mode = 0) => {
    let flags = 0;
    const acc = mode & 0o3;
    if (acc === OpenMode.WRITE_ONLY) flags |= fs.constants.O_WRONLY;
    else if (acc === OpenMode.READ_WRITE) flags |= fs.constants.O_RDWR;
    else flags |= fs.constants.O_RDONLY;
    if (mode & OpenMode.CREATE) flags |= fs.constants.O_CREAT;
    if (mode & OpenMode.TRUNC) flags |= fs.constants.O_TRUNC;
    if (mode & OpenMode.APPEND) flags |= fs.constants.O_APPEND;
    return flags;
  };

  const fileIo = {
    OpenMode,
    accessSync(p) {
      fsCallCounts.access++;
      try {
        fs.accessSync(p);
        return true;
      } catch {
        return false;
      }
    },
    async access(p) {
      fsCallCounts.access++;
      await delay();
      try {
        await fs.promises.access(p);
        return true;
      } catch {
        return false;
      }
    },
    mkdirSync(p, recursive = false) {
      try { fs.mkdirSync(p, { recursive }); } catch (e) { throw wrapFsError(e); }
    },
    async mkdir(p, recursive = false) {
      await delay();
      try { await fs.promises.mkdir(p, { recursive }); } catch (e) { throw wrapFsError(e); }
    },
    readTextSync(p) {
      fsCallCounts.read++;
      try { return fs.readFileSync(p, 'utf8'); } catch (e) { throw wrapFsError(e); }
    },
    async readText(p) {
      fsCallCounts.read++;
      await delay();
      try { return await fs.promises.readFile(p, 'utf8'); } catch (e) { throw wrapFsError(e); }
    },
    openSync(p, mode = 0) {
      fsCallCounts.open++;
      if (failNextWrite && (mode & (OpenMode.WRITE_ONLY | OpenMode.CREATE | OpenMode.TRUNC))) {
        failNextWrite = false;
        throw makeErr(13900005, 'Injected write failure');
      }
      try {
        const fd = fs.openSync(p, toNodeFlags(mode), 0o644);
        return { fd, path: p, name: path.basename(p) };
      } catch (e) { throw wrapFsError(e); }
    },
    async open(p, mode = 0) {
      fsCallCounts.open++;
      await delay();
      return fileIo.openSync(p, mode);
    },
    writeSync(fd, data, opts) {
      fsCallCounts.write++;
      const f = typeof fd === 'object' ? fd.fd : fd;
      const buf = typeof data === 'string'
        ? Buffer.from(data, 'utf8')
        : Buffer.from(data instanceof ArrayBuffer ? new Uint8Array(data) : data);
      const offset = opts?.offset;
      const length = opts?.length ?? buf.length;
      try {
        return offset !== undefined ? fs.writeSync(f, buf, 0, length, offset) : fs.writeSync(f, buf, 0, length);
      } catch (e) { throw wrapFsError(e); }
    },
    async write(fd, data, opts) {
      await delay();
      return fileIo.writeSync(fd, data, opts);
    },
    readSync(fd, arrayBuffer, opts) {
      fsCallCounts.read++;
      const f = typeof fd === 'object' ? fd.fd : fd;
      const buf = Buffer.from(arrayBuffer);
      const length = opts?.length ?? buf.length;
      const position = opts?.offset !== undefined ? opts.offset : null;
      try {
        return fs.readSync(f, buf, 0, length, position);
      } catch (e) { throw wrapFsError(e); }
    },
    async read(fd, arrayBuffer, opts) {
      await delay();
      return fileIo.readSync(fd, arrayBuffer, opts);
    },
    fsyncSync(fd) {
      const f = typeof fd === 'object' ? fd.fd : fd;
      try { fs.fsyncSync(f); } catch (e) { throw wrapFsError(e); }
    },
    async fsync(fd) {
      await delay();
      fileIo.fsyncSync(fd);
    },
    closeSync(fd) {
      const f = typeof fd === 'object' ? fd.fd : fd;
      try { fs.closeSync(f); } catch (e) { throw wrapFsError(e); }
    },
    async close(fd) {
      fileIo.closeSync(fd);
    },
    dup(fd) {
      // Simulate dup by reopening same path if tracked or returning same fd wrapper
      const f = typeof fd === 'object' ? fd.fd : fd;
      return { fd: f };
    },
    renameSync(oldP, newP) {
      try { fs.renameSync(oldP, newP); } catch (e) { throw wrapFsError(e); }
    },
    async rename(oldP, newP) {
      await delay();
      fileIo.renameSync(oldP, newP);
    },
    unlinkSync(p) {
      try { fs.unlinkSync(p); } catch (e) { throw wrapFsError(e); }
    },
    async unlink(p) {
      await delay();
      fileIo.unlinkSync(p);
    },
    copyFileSync(src, dst) {
      try { fs.copyFileSync(src, dst); } catch (e) { throw wrapFsError(e); }
    },
    async copyFile(src, dst) {
      await delay();
      fileIo.copyFileSync(src, dst);
    },
    statSync(p) {
      fsCallCounts.stat++;
      try {
        const st = typeof p === 'number' ? fs.fstatSync(p) : fs.statSync(p);
        return statToOhos(st);
      } catch (e) { throw wrapFsError(e); }
    },
    async stat(p) {
      fsCallCounts.stat++;
      await delay();
      try {
        const st = typeof p === 'number' ? fs.fstatSync(p) : await fs.promises.stat(p);
        return statToOhos(st);
      } catch (e) { throw wrapFsError(e); }
    },
    lstatSync(p) {
      fsCallCounts.lstat++;
      try { return statToOhos(fs.lstatSync(p)); } catch (e) { throw wrapFsError(e); }
    },
    async lstat(p) {
      fsCallCounts.lstat++;
      await delay();
      try { return statToOhos(await fs.promises.lstat(p)); } catch (e) { throw wrapFsError(e); }
    },
    listFileSync(p, opts) {
      fsCallCounts.listFile++;
      try {
        let names = fs.readdirSync(p);
        if (opts?.listNum && opts.listNum > 0) names = names.slice(0, opts.listNum);
        return names;
      } catch (e) { throw wrapFsError(e); }
    },
    async listFile(p, opts) {
      fsCallCounts.listFile++;
      await delay();
      try {
        let names = await fs.promises.readdir(p);
        if (opts?.listNum && opts.listNum > 0) names = names.slice(0, opts.listNum);
        return names;
      } catch (e) { throw wrapFsError(e); }
    },
    rmdirSync(p) {
      try { fs.rmSync(p, { recursive: true, force: true }); } catch (e) { throw wrapFsError(e); }
    },
    async rmdir(p) {
      await delay();
      fileIo.rmdirSync(p);
    }
  };

  class FileUri {
    constructor(uriOrPath) {
      if (uriOrPath.startsWith('file://')) {
        const idx = uriOrPath.indexOf('/', 7);
        const raw = idx >= 0 ? uriOrPath.slice(idx) : '/';
        this.path = decodeURIComponent(raw);
      } else {
        this.path = uriOrPath;
      }
      this.name = path.basename(this.path);
    }
    toString() {
      return 'file://docs' + this.path;
    }
  }

  const fileUri = {
    FileUri,
    getUriFromPath(p) {
      return 'file://com.hyplayer' + (p.startsWith('/') ? p : '/' + p);
    }
  };

  const fileShare = {
    OperationMode: { READ_MODE: 1, WRITE_MODE: 2 },
    async persistPermission(policies) {
      for (const pol of policies) persistedGrants.add(pol.uri);
    },
    async activatePermission(policies) {
      for (const pol of policies) {
        if (!persistedGrants.has(pol.uri) && options.strictGrants) {
          throw makeErr(13900013, 'Not persisted');
        }
        activatedGrants.add(pol.uri);
      }
    },
    async revokePermission(policies) {
      for (const pol of policies) {
        persistedGrants.delete(pol.uri);
        activatedGrants.delete(pol.uri);
      }
    }
  };

  const makePrefs = (name) => {
    if (!prefsStores.has(name)) prefsStores.set(name, new Map());
    const map = prefsStores.get(name);
    return {
      getSync(k, def) { return map.has(k) ? map.get(k) : def; },
      putSync(k, v) { map.set(k, v); },
      deleteSync(k) { map.delete(k); },
      hasSync(k) { return map.has(k); },
      flushSync() {},
      async get(k, def) { return map.has(k) ? map.get(k) : def; },
      async put(k, v) { map.set(k, v); },
      async delete(k) { map.delete(k); },
      async flush() {}
    };
  };

  const hilog = {
    debug: (_d, tag, fmt, ...a) => logs.push(['D', tag, fmt, a]),
    info: (_d, tag, fmt, ...a) => logs.push(['I', tag, fmt, a]),
    warn: (_d, tag, fmt, ...a) => logs.push(['W', tag, fmt, a]),
    error: (_d, tag, fmt, ...a) => logs.push(['E', tag, fmt, a]),
    fatal: (_d, tag, fmt, ...a) => logs.push(['F', tag, fmt, a])
  };

  const util = {
    generateRandomUUID() { return crypto.randomUUID(); },
    TextDecoder: {
      create(encoding = 'utf-8', opts = {}) {
        const dec = new TextDecoder(encoding, { ignoreBOM: opts.ignoreBOM ?? false, fatal: opts.fatal ?? false });
        return {
          decodeToString(input) { return dec.decode(input); },
          decodeWithStream(input) { return dec.decode(input); }
        };
      }
    },
    TextEncoder: class {
      encodeInto(str) { return new TextEncoder().encode(str); }
      encodeIntoUint8Array(str, dst) { return new TextEncoder().encodeInto(str, dst); }
    },
    Base64Helper: class {
      encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
      decodeSync(str) { return new Uint8Array(Buffer.from(str, 'base64')); }
    }
  };

  const cryptoFramework = {
    createMd(alg) {
      const nodeAlg = alg.toLowerCase().replace('-', '');
      const h = crypto.createHash(nodeAlg);
      return {
        updateSync(blob) { h.update(Buffer.from(blob.data)); },
        digestSync() { return { data: new Uint8Array(h.digest()) }; },
        async update(blob) { h.update(Buffer.from(blob.data)); },
        async digest() { return { data: new Uint8Array(h.digest()) }; }
      };
    },
    createRandom() {
      return {
        generateRandomSync(len) { return { data: new Uint8Array(crypto.randomBytes(len)) }; },
        async generateRandom(len) { return { data: new Uint8Array(crypto.randomBytes(len)) }; }
      };
    },
    createKdf(alg) {
      return {
        async generateSecret(params) {
          const dk = crypto.pbkdf2Sync(
            Buffer.from(params.password),
            Buffer.from(params.salt),
            params.iterations,
            params.keySize,
            alg.includes('SHA256') ? 'sha256' : 'sha512'
          );
          return { data: new Uint8Array(dk) };
        }
      };
    }
  };

  // Minimal XML PullParser compatible with @kit.ArkTS xml.XmlPullParser for NfoService/WebDav/TTML
  class XmlPullParser {
    constructor(buf, encoding = 'utf-8') {
      const u8 = buf instanceof ArrayBuffer ? new Uint8Array(buf) : new Uint8Array(buf.buffer || buf);
      this.text = new TextDecoder(encoding).decode(u8);
    }
    parseXml(opts) {
      // Simple event-based XML tokenizer for tag/attr/text callbacks
      const s = this.text;
      const tokCb = opts.tokenValueCallbackFunction;
      const attrCb = opts.attributeValueCallbackFunction;
      const EventType = {
        START_DOCUMENT: 0, END_DOCUMENT: 1, START_TAG: 2, END_TAG: 3, TEXT: 4, CDSECT: 5,
        COMMENT: 6, DOCDECL: 7, INSTRUCTION: 8, ENTITY_REFERENCE: 9, WHITESPACE: 10
      };
      const makeInfo = (depth, name = '', text = '', empty = false) => ({
        getDepth: () => depth,
        getName: () => name,
        getText: () => text,
        isEmptyElementTag: () => empty
      });
      let i = 0;
      let depth = 0;
      const decodeEnt = (t) => t
        .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
        .replace(/&apos;/g, "'").replace(/&amp;/g, '&')
        .replace(/&#x([0-9a-fA-F]+);/g, (_, h) => String.fromCodePoint(parseInt(h, 16)))
        .replace(/&#([0-9]+);/g, (_, d) => String.fromCodePoint(parseInt(d, 10)));
      while (i < s.length) {
        const lt = s.indexOf('<', i);
        if (lt < 0) {
          const txt = decodeEnt(s.slice(i));
          if (txt.length > 0 && tokCb && !tokCb(EventType.TEXT, makeInfo(depth, '', txt))) return;
          break;
        }
        if (lt > i) {
          const txt = decodeEnt(s.slice(i, lt));
          if (txt.length > 0 && tokCb && !tokCb(EventType.TEXT, makeInfo(depth, '', txt))) return;
        }
        if (s.startsWith('<!--', lt)) {
          const end = s.indexOf('-->', lt + 4);
          if (end < 0) throw new Error('Unclosed comment');
          i = end + 3;
          continue;
        }
        if (s.startsWith('<![CDATA[', lt)) {
          const end = s.indexOf(']]>', lt + 9);
          if (end < 0) throw new Error('Unclosed CDATA');
          const txt = s.slice(lt + 9, end);
          if (tokCb && !tokCb(EventType.CDSECT, makeInfo(depth, '', txt))) return;
          i = end + 3;
          continue;
        }
        if (s.startsWith('<?', lt)) {
          const end = s.indexOf('?>', lt + 2);
          if (end < 0) throw new Error('Unclosed PI');
          i = end + 2;
          continue;
        }
        if (s.startsWith('<!', lt)) {
          if (opts.supportDoctype === false) throw new Error('DOCTYPE disallowed');
          const end = s.indexOf('>', lt + 2);
          if (end < 0) throw new Error('Unclosed decl');
          i = end + 1;
          continue;
        }
        const gt = s.indexOf('>', lt + 1);
        if (gt < 0) throw new Error('Unclosed tag');
        const inner = s.slice(lt + 1, gt).trim();
        if (inner.startsWith('/')) {
          const name = inner.slice(1).trim();
          if (tokCb && !tokCb(EventType.END_TAG, makeInfo(depth, name))) return;
          depth = Math.max(0, depth - 1);
        } else {
          const selfClose = inner.endsWith('/');
          const body = selfClose ? inner.slice(0, -1).trim() : inner;
          const sp = body.search(/\s/);
          const name = sp < 0 ? body : body.slice(0, sp);
          const attrStr = sp < 0 ? '' : body.slice(sp + 1);
          depth++;
          if (tokCb && !tokCb(EventType.START_TAG, makeInfo(depth, name, '', selfClose))) return;
          if (attrCb && attrStr.length > 0) {
            const re = /([A-Za-z0-9_.:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
            let m;
            while ((m = re.exec(attrStr)) !== null) {
              if (!attrCb(m[1], decodeEnt(m[2] ?? m[3] ?? ''))) return;
            }
          }
          if (selfClose) {
            if (tokCb && !tokCb(EventType.END_TAG, makeInfo(depth, name, '', true))) return;
            depth = Math.max(0, depth - 1);
          }
        }
        i = gt + 1;
      }
      if (tokCb) tokCb(EventType.END_DOCUMENT, makeInfo(0));
    }
  }

  const xml = {
    XmlPullParser,
    EventType: {
      START_DOCUMENT: 0, END_DOCUMENT: 1, START_TAG: 2, END_TAG: 3, TEXT: 4, CDSECT: 5,
      COMMENT: 6, DOCDECL: 7, INSTRUCTION: 8, ENTITY_REFERENCE: 9, WHITESPACE: 10
    }
  };

  const kits = {
    '@kit.CoreFileKit': { fileIo, fileUri, fileShare, picker: { DocumentSelectMode: { FOLDER: 1, FILE: 0 }, DocumentSelectOptions: class {}, DocumentViewPicker: class {} } },
    '@kit.PerformanceAnalysisKit': { hilog },
    '@kit.BasicServicesKit': {
      BusinessError: Error,
      deviceInfo: { deviceType: 'phone', sdkApiVersion: 26, marketName: 'Test', osFullName: 'HarmonyOS' },
      systemDateTime: {
        TimeType: { STARTUP: 0, ACTIVE: 1 },
        getUptime: () => Date.now() + fakeNowOffset
      },
      batteryInfo: { batterySOC: 80, chargingStatus: 1 },
      thermal: { getLevel: () => 0 }
    },
    '@kit.ArkTS': {
      util,
      xml,
      url: {
        URL: class OhosURL {
          constructor(input, base) {
            const u = base !== undefined ? new URL(input, base) : new URL(input);
            this._u = u;
          }
          get protocol() { return this._u.protocol; }
          get host() { return this._u.host; }
          get hostname() { return this._u.hostname; }
          get port() { return this._u.port; }
          get pathname() { return this._u.pathname; }
          get search() { return this._u.search; }
          get hash() { return this._u.hash; }
          get username() { return this._u.username; }
          get password() { return this._u.password; }
          get origin() { return this._u.origin; }
          get href() { return this._u.href; }
          get params() { return this._u.searchParams; }
          get searchParams() { return this._u.searchParams; }
          toString() { return this._u.toString(); }
          static parseURL(input, base) { return new OhosURL(input, base); }
        },
        URLParams: URLSearchParams
      },
      buffer: { from: Buffer.from.bind(Buffer) }
    },
    '@kit.ArkData': {
      preferences: {
        getPreferencesSync: (_ctx, opts) => makePrefs(opts.name),
        getPreferences: async (_ctx, opts) => makePrefs(opts.name)
      },
      relationalStore: {
        SecurityLevel: { S1: 1, S2: 2, S3: 3 },
        TransactionType: { DEFERRED: 0, IMMEDIATE: 1, EXCLUSIVE: 2 },
        getRdbStore: async () => { throw makeErr(14800000, 'RdbStore mocked'); }
      }
    },
    '@kit.AbilityKit': {
      common: {},
      ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 } },
      AbilityConstant: { MemoryLevel: { MEMORY_LEVEL_MODERATE: 0, MEMORY_LEVEL_LOW: 1, MEMORY_LEVEL_CRITICAL: 2 } },
      UIAbility: class {}
    },
    '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.MediaKit': {
      media: {
        PlaybackSpeed: {
          SPEED_FORWARD_0_50_X: 0, SPEED_FORWARD_0_75_X: 1, SPEED_FORWARD_1_00_X: 2,
          SPEED_FORWARD_1_25_X: 3, SPEED_FORWARD_1_50_X: 4, SPEED_FORWARD_1_75_X: 5,
          SPEED_FORWARD_2_00_X: 6, SPEED_FORWARD_0_25_X: 7, SPEED_FORWARD_3_00_X: 8
        },
        SeekMode: { SEEK_NEXT_SYNC: 0, SEEK_PREV_SYNC: 1, SEEK_CLOSEST: 2 },
        BufferingInfoType: { BUFFERING_START: 1, BUFFERING_END: 2, BUFFERING_PERCENT: 3, CACHED_DURATION: 4 },
        MediaType: { MEDIA_TYPE_AUD: 0, MEDIA_TYPE_VID: 1, MEDIA_TYPE_SUBTITLE: 2 },
        MediaDescriptionKey: {
          MD_KEY_TRACK_INDEX: 'track_index', MD_KEY_TRACK_TYPE: 'track_type',
          MD_KEY_CODEC_MIME: 'codec_mime', MD_KEY_LANGUAGE: 'language',
          MD_KEY_TITLE: 'title', MD_KEY_WIDTH: 'width', MD_KEY_HEIGHT: 'height',
          MD_KEY_BITRATE: 'bitrate', MD_KEY_SAMPLE_RATE: 'sample_rate', MD_KEY_CHANNEL_COUNT: 'channel_count'
        },
        LoadingRequestError: {
          LOADING_ERROR_SUCCESS: 0, LOADING_ERROR_NOT_READY: 1, LOADING_ERROR_NO_RESOURCE: 2,
          LOADING_ERROR_INVAILD_HANDLE: 3, LOADING_ERROR_ACCESS_DENIED: 4,
          LOADING_ERROR_ACCESS_TIMEOUT: 5, LOADING_ERROR_AUTHORIZE_FAILED: 6
        }
      }
    },
    '@kit.AudioKit': { audio: { InterruptHint: { INTERRUPT_HINT_PAUSE: 2, INTERRUPT_HINT_STOP: 3, INTERRUPT_HINT_RESUME: 1, INTERRUPT_HINT_DUCK: 4, INTERRUPT_HINT_UNDUCK: 5 } } },
    '@kit.NetworkKit': {
      http: { RequestMethod: { GET: 'GET', POST: 'POST', HEAD: 'HEAD', OPTIONS: 'OPTIONS', PUT: 'PUT', DELETE: 'DELETE' }, HttpDataType: { STRING: 0, ARRAY_BUFFER: 2 }, createHttp: () => { throw makeErr(2300000, 'HTTP disabled in unit harness'); } },
      socket: {},
      connection: { getDefaultNetSync: () => ({ netId: 0 }) }
    },
    '@kit.AssetStoreKit': {
      asset: {
        Tag: { ALIAS: 1, SECRET: 2, ACCESSIBILITY: 3, RETURN_TYPE: 4, REQUIRE_PASSWORD_SET: 5 },
        Accessibility: { DEVICE_FIRST_UNLOCKED: 1 },
        ReturnType: { ALL: 0, ATTRIBUTES: 1 },
        async add(q) { assetStore.set(Buffer.from(q.get(1)).toString('utf8'), q.get(2)); },
        async query(q) {
          const k = Buffer.from(q.get(1)).toString('utf8');
          if (!assetStore.has(k)) throw makeErr(24000002, 'Not found');
          const m = new Map();
          m.set(2, assetStore.get(k));
          return [m];
        },
        async remove(q) { assetStore.delete(Buffer.from(q.get(1)).toString('utf8')); }
      }
    },
    '@kit.LocalizationKit': { i18n: { System: { setAppPreferredLanguage: () => {}, getAppPreferredLanguage: () => 'zh-Hans' } } },
    '@kit.ImageKit': { image: { PixelMapFormat: { RGBA_8888: 3 } } },
    '@kit.ArkUI': {
      window: { WindowEventType: { WINDOW_ACTIVE: 2, WINDOW_INACTIVE: 3, WINDOW_HIDDEN: 4, WINDOW_DESTROYED: 5 } },
      curves: { springMotion: () => ({}) },
      promptAction: { showToast: () => {} },
      display: { isFoldable: () => false, getDefaultDisplaySync: () => ({ width: 1080, height: 2340 }) }
    },
    '@kit.AVSessionKit': { avSession: {} },
    '@kit.BackgroundTasksKit': { backgroundTaskManager: {} },
    '@kit.AccessibilityKit': { accessibility: {} },
    '@kit.InputKit': {},
    '@kit.MediaLibraryKit': {},
    '@kit.RemoteCommunicationKit': { rcp: {} },
    '@kit.SensorServiceKit': {},
    '@kit.ShareKit': {},
    'entry/BuildProfile': { default: { BUILD_MODE_NAME: 'debug' } },
    'libcapability.so': { default: { queryCapabilities: () => '{}' } },
    'libsubtitlepgs.so': { default: {} }
  };

  const context = {
    filesDir,
    cacheDir,
    config: { colorMode: 1 },
    getApplicationContext() { return { setColorMode: () => {} }; },
    resourceManager: { getColorByNameSync: () => 0xff000000 }
  };

  const moduleCache = new Map();

  function loadEts(relPathFromEtsRoot) {
    const absPath = path.isAbsolute(relPathFromEtsRoot)
      ? relPathFromEtsRoot
      : path.join(ETS_ROOT, relPathFromEtsRoot.endsWith('.ets') ? relPathFromEtsRoot : relPathFromEtsRoot + '.ets');
    const norm = path.normalize(absPath);
    if (moduleCache.has(norm)) return moduleCache.get(norm).exports;

    const source = fs.readFileSync(norm, 'utf8');
    const transpiled = ts.transpileModule(source, {
      fileName: norm,
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2022,
        experimentalDecorators: true,
        esModuleInterop: true,
        useDefineForClassFields: false
      }
    });

    const mod = { exports: {} };
    moduleCache.set(norm, mod);

    const localRequire = (spec) => {
      if (kits[spec]) return kits[spec];
      if (spec.startsWith('.')) {
        const target = path.resolve(path.dirname(norm), spec);
        const withExt = target.endsWith('.ets') ? target : target + '.ets';
        if (fs.existsSync(withExt)) return loadEts(withExt);
        if (fs.existsSync(target + '.ts')) return loadEts(target + '.ts');
      }
      throw new Error(`Unresolved import "${spec}" from ${norm}`);
    };

    const globals = {
      require: localRequire,
      module: mod,
      exports: mod.exports,
      console,
      setTimeout,
      clearTimeout,
      setInterval,
      clearInterval,
      Date,
      Math,
      JSON,
      Map,
      Set,
      Promise,
      Error,
      Uint8Array,
      Uint16Array,
      Uint32Array,
      Int32Array,
      ArrayBuffer,
      DataView,
      TextDecoder,
      TextEncoder,
      Buffer,
      URL,
      URLSearchParams,
      RegExp,
      Number,
      String,
      Boolean,
      Object,
      Array,
      Symbol,
      parseInt,
      parseFloat,
      isNaN,
      isFinite,
      encodeURIComponent,
      decodeURIComponent,
      encodeURI,
      decodeURI,
      canIUse: () => true,
      px2vp: (x) => x / 3,
      vp2px: (x) => x * 3,
      AppStorage: {
        setOrCreate: (k, v) => appStorage.set(k, v),
        get: (k) => appStorage.get(k),
        has: (k) => appStorage.has(k),
        delete: (k) => appStorage.delete(k)
      }
    };

    const fn = vm.runInNewContext(
      `(function(exports, require, module) {\n${transpiled.outputText}\n})`,
      globals,
      { filename: norm }
    );
    fn(mod.exports, localRequire, mod);
    return mod.exports;
  }

  return {
    baseDir,
    filesDir,
    cacheDir,
    context,
    kits,
    loadEts,
    appStorage,
    logs,
    persistedGrants,
    activatedGrants,
    fsCallCounts,
    resetFsCounts() { for (const k of Object.keys(fsCallCounts)) fsCallCounts[k] = 0; },
    setIoDelayMs(ms) { ioDelayMs = ms; },
    setFailNextWrite(v) { failNextWrite = v; },
    advanceTimeMs(ms) { fakeNowOffset += ms; },
    cleanup() { fs.rmSync(baseDir, { recursive: true, force: true }); }
  };
}
