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
  let freeBytes = options.freeBytes ?? (4 * 1024 * 1024 * 1024);
  let failFreeSize = false;
  let httpHandler = null;
  let rcpHandler = null;
  let pickerSaveHandler = null;
  let avPlayerFactory = null;
  let avImageGenFactory = null;
  let surfacePixelMapHandler = null;
  let capabilityReport = { error: '', codecs: [] };
  let powerMode = 600;
  let ringerMode = 2;
  let streamMuted = false;
  let streamVolume = 8;
  let netCapabilities = { bearerTypes: [1] }; // WIFI=1
  let netAddresses = [{ address: '192.168.1.50' }];
  const sharedRecords = [];
  const avSessionLog = { metadata: [], states: [], commands: {} };
  const bgTaskLog = { starts: 0, stops: 0, running: false };
  const assetLog = [];
  const avPlayers = [];
  let fsCallCounts = { stat: 0, lstat: 0, listFile: 0, read: 0, write: 0, open: 0, access: 0, unlink: 0 };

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
    APPEND: 0o2000,
    NOFOLLOW: 0o400000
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
    readTextSync(p, opts) {
      fsCallCounts.read++;
      try {
        const text = fs.readFileSync(p, 'utf8');
        if (opts && typeof opts.length === 'number') return text.slice(0, opts.length);
        return text;
      } catch (e) { throw wrapFsError(e); }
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
      fsCallCounts.unlink++;
      try { fs.unlinkSync(p); } catch (e) { throw wrapFsError(e); }
    },
    async unlink(p) {
      await delay();
      fileIo.unlinkSync(p);
    },
    copyFileSync(src, dst) {
      try {
        if (typeof dst === 'number') {
          const buf = fs.readFileSync(src);
          fs.writeSync(dst, buf, 0, buf.length);
        } else {
          fs.copyFileSync(src, dst);
        }
      } catch (e) { throw wrapFsError(e); }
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
          const attrWithTagCb = opts.attributeWithTagCallbackFunction;
          if ((attrCb || attrWithTagCb) && attrStr.length > 0) {
            const re = /([A-Za-z0-9_.:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
            let m;
            while ((m = re.exec(attrStr)) !== null) {
              const val = decodeEnt(m[2] ?? m[3] ?? '');
              if (attrCb && !attrCb(m[1], val)) return;
              if (attrWithTagCb && !attrWithTagCb(name, m[1], val)) return;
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

  const makeFakeAVPlayer = () => {
    const listeners = new Map();
    const calls = { setMimeType: [], seek: [], play: 0, pause: 0, prepare: 0, reset: 0, stop: 0, release: 0, setVolume: [], setSurfaceId: [], selectTrack: [], deselectTrack: [], addSubtitle: [] };
    let _surfaceId = '';
    let _url = '';
    let _fdSrc = null;
    let _dataSrc = null;
    let _mediaSource = null;
    const p = {
      id: avPlayers.length + 1,
      state: 'idle',
      currentTime: 0,
      duration: 60000,
      width: 1920,
      height: 1080,
      released: false,
      calls,
      tracks: [
        { track_index: 0, track_type: 1, codec_mime: 'video/avc', width: 1920, height: 1080, frame_rate: 2997 },
        { track_index: 1, track_type: 0, codec_mime: 'audio/mp4a-latm', language: 'en', sample_rate: 48000, channel_count: 2 }
      ],
      on(ev, cb) {
        if (!listeners.has(ev)) listeners.set(ev, []);
        listeners.get(ev).push(cb);
      },
      off(ev, cb) {
        if (!listeners.has(ev)) return;
        if (!cb) listeners.delete(ev);
        else listeners.set(ev, listeners.get(ev).filter((x) => x !== cb));
      },
      emit(ev, ...args) {
        const list = (listeners.get(ev) || []).slice();
        for (const cb of list) cb(...args);
      },
      get surfaceId() { return _surfaceId; },
      set surfaceId(v) { _surfaceId = v; calls.setSurfaceId.push(v); },
      get url() { return _url; },
      set url(v) {
        _url = v;
        if (v) { p.state = 'initialized'; queueMicrotask(() => p.emit('stateChange', 'initialized', 0)); }
      },
      get fdSrc() { return _fdSrc; },
      set fdSrc(v) {
        _fdSrc = v;
        if (v) { p.state = 'initialized'; queueMicrotask(() => p.emit('stateChange', 'initialized', 0)); }
      },
      get dataSrc() { return _dataSrc; },
      set dataSrc(v) {
        _dataSrc = v;
        if (v) { p.state = 'initialized'; queueMicrotask(() => p.emit('stateChange', 'initialized', 0)); }
      },
      async setMediaSource(ms) {
        _mediaSource = ms;
        p.state = 'initialized';
        queueMicrotask(() => p.emit('stateChange', 'initialized', 0));
      },
      async prepare() {
        calls.prepare++;
        p.state = 'prepared';
        p.emit('stateChange', 'prepared', 0);
      },
      async play() {
        calls.play++;
        p.state = 'playing';
        p.emit('stateChange', 'playing', 0);
      },
      async pause() {
        calls.pause++;
        p.state = 'paused';
        p.emit('stateChange', 'paused', 0);
      },
      async stop() {
        calls.stop++;
        p.state = 'stopped';
        p.emit('stateChange', 'stopped', 0);
      },
      async reset() {
        calls.reset++;
        p.state = 'idle';
        p.emit('stateChange', 'idle', 0);
      },
      async release() {
        calls.release++;
        p.released = true;
        p.state = 'released';
        p.emit('stateChange', 'released', 0);
      },
      seek(ms, mode) {
        calls.seek.push({ ms, mode });
        p.currentTime = ms;
        queueMicrotask(() => p.emit('seekDone', ms));
      },
      setSpeed() {},
      setVolume(v) { calls.setVolume.push(v); },
      async getTrackDescription() { return p.tracks; },
      async getSelectedTracks() { return [0, 1]; },
      async selectTrack(idx) { calls.selectTrack.push(idx); },
      async deselectTrack(idx) { calls.deselectTrack.push(idx); },
      async addSubtitleFromFd(fd, off, len) { calls.addSubtitle.push({ fd, off, len }); },
      async addSubtitleFromUrl(u) { calls.addSubtitle.push({ url: u }); }
    };
    avPlayers.push(p);
    return p;
  };

  const kits = {
    '@kit.CoreFileKit': {
      fileIo,
      fileUri,
      fileShare,
      hash: {
        async hash(filePath, alg) {
          const data = fs.readFileSync(filePath);
          return crypto.createHash(alg.toLowerCase()).update(data).digest('hex');
        }
      },
      statfs: {
        async getFreeSize(_p) {
          if (failFreeSize) throw makeErr(13900001, 'statfs failed');
          return freeBytes;
        },
        getFreeSizeSync(_p) {
          if (failFreeSize) throw makeErr(13900001, 'statfs failed');
          return freeBytes;
        }
      },
      picker: {
        DocumentSelectMode: { FOLDER: 1, FILE: 0 },
        DocumentSelectOptions: class {},
        DocumentSaveOptions: class {},
        DocumentViewPicker: class {
          async save(opts) {
            if (pickerSaveHandler) return pickerSaveHandler(opts);
            return [];
          }
        }
      }
    },
    '@kit.PerformanceAnalysisKit': {
      hilog,
      hidebug: { getPss: () => 102400n, getAppVss: () => 204800n }
    },
    '@kit.BasicServicesKit': {
      BusinessError: Error,
      deviceInfo: { deviceType: 'phone', sdkApiVersion: 26, marketName: 'Test', osFullName: 'HarmonyOS' },
      systemDateTime: {
        TimeType: { STARTUP: 0, ACTIVE: 1 },
        getUptime: () => Date.now() + fakeNowOffset
      },
      batteryInfo: { batterySOC: 80, chargingStatus: 1 },
      thermal: { getLevel: () => 0 },
      power: {
        DevicePowerMode: { MODE_NORMAL: 600, MODE_POWER_SAVE: 601, MODE_PERFORMANCE: 602, MODE_EXTREME_POWER_SAVE: 603 },
        getPowerMode: () => powerMode
      },
      pasteboard: { createData: () => ({}), getSystemPasteboard: () => ({ setData: async () => {} }) },
      zlib: {
        CompressLevel: { COMPRESS_LEVEL_DEFAULT_COMPRESSION: 0 },
        MemLevel: { MEM_LEVEL_DEFAULT: 0 },
        CompressStrategy: { COMPRESS_STRATEGY_DEFAULT_STRATEGY: 0 },
        async compressFile(src, dst) { fs.copyFileSync(src, dst); }
      }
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
      uniformTypeDescriptor: {
        UniformDataType: { VIDEO: 'general.video', AUDIO: 'general.audio' }
      },
      relationalStore: {
        SecurityLevel: { S1: 1, S2: 2, S3: 3 },
        TransactionType: { DEFERRED: 0, IMMEDIATE: 1, EXCLUSIVE: 2 },
        getRdbStore: async () => { throw makeErr(14800000, 'RdbStore mocked'); }
      }
    },
    '@kit.AbilityKit': {
      common: {},
      bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 }, getBundleInfoForSelfSync: () => ({ versionName: '1.0.0', versionCode: 1 }) },
      wantAgent: {
        OperationType: { START_ABILITY: 2 },
        WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 },
        async getWantAgent(info) { return { info }; }
      },
      wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } },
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
        StateChangeReason: { USER: 1, BACKGROUND: 2 },
        VideoScaleType: { VIDEO_SCALE_TYPE_FIT: 0, VIDEO_SCALE_TYPE_FIT_CROP: 1, VIDEO_SCALE_TYPE_SCALED_ASPECT: 2 },
        BufferingInfoType: { BUFFERING_START: 1, BUFFERING_END: 2, BUFFERING_PERCENT: 3, CACHED_DURATION: 4 },
        MediaType: { MEDIA_TYPE_AUD: 0, MEDIA_TYPE_VID: 1, MEDIA_TYPE_SUBTITLE: 2 },
        AVMimeTypes: { APPLICATION_M3U8: 'application/m3u8' },
        AVImageQueryOptions: { AV_IMAGE_QUERY_CLOSEST_SYNC: 3 },
        MediaDescriptionKey: {
          MD_KEY_TRACK_INDEX: 'track_index', MD_KEY_TRACK_TYPE: 'track_type',
          MD_KEY_CODEC_MIME: 'codec_mime', MD_KEY_LANGUAGE: 'language',
          MD_KEY_TITLE: 'title', MD_KEY_WIDTH: 'width', MD_KEY_HEIGHT: 'height',
          MD_KEY_BITRATE: 'bitrate', MD_KEY_SAMPLE_RATE: 'sample_rate',
          MD_KEY_CHANNEL_COUNT: 'channel_count', MD_KEY_FRAME_RATE: 'frame_rate',
          MD_KEY_SAMPLE_DEPTH: 'sample_depth', MD_KEY_HDR_TYPE: 'hdr_type',
          MD_KEY_ORIGINAL_WIDTH: 'original_width', MD_KEY_ORIGINAL_HEIGHT: 'original_height'
        },
        LoadingRequestError: {
          LOADING_ERROR_SUCCESS: 0, LOADING_ERROR_NOT_READY: 1, LOADING_ERROR_NO_RESOURCE: 2,
          LOADING_ERROR_INVAILD_HANDLE: 3, LOADING_ERROR_ACCESS_DENIED: 4,
          LOADING_ERROR_ACCESS_TIMEOUT: 5, LOADING_ERROR_AUTHORIZE_FAILED: 6
        },
        createMediaSourceWithUrl(u, hdrs) {
          const mimeCalls = [];
          return {
            url: u,
            headers: hdrs,
            mimeCalls,
            setMimeType(m) { mimeCalls.push(m); },
            setMediaResourceLoaderDelegate(d) { this.delegate = d; }
          };
        },
        async createAVPlayer() {
          if (avPlayerFactory) return avPlayerFactory(makeFakeAVPlayer);
          return makeFakeAVPlayer();
        },
        async createAVImageGenerator() {
          if (avImageGenFactory) return avImageGenFactory();
          return {
            fdSrc: null,
            released: false,
            async fetchFrameByTime(tUs) {
              return { tUs, released: false, release() { this.released = true; } };
            },
            async release() { this.released = true; }
          };
        }
      }
    },
    '@kit.AudioKit': {
      audio: {
        DEFAULT_VOLUME_GROUP_ID: 0,
        AudioRingMode: { RINGER_MODE_SILENT: 0, RINGER_MODE_VIBRATE: 1, RINGER_MODE_NORMAL: 2 },
        StreamUsage: { STREAM_USAGE_MUSIC: 1 },
        InterruptForceType: { INTERRUPT_FORCE: 0, INTERRUPT_SHARE: 1 },
        InterruptHint: { INTERRUPT_HINT_PAUSE: 2, INTERRUPT_HINT_STOP: 3, INTERRUPT_HINT_RESUME: 1, INTERRUPT_HINT_DUCK: 4, INTERRUPT_HINT_UNDUCK: 5 },
        getAudioManager: () => ({
          getVolumeManager: () => ({
            getVolumeGroupManagerSync: () => ({ getRingerModeSync: () => ringerMode }),
            isSystemMutedForStream: () => streamMuted,
            getVolumeByStream: () => streamVolume
          })
        })
      }
    },
    '@kit.NetworkKit': {
      http: {
        RequestMethod: { GET: 'GET', POST: 'POST', HEAD: 'HEAD', OPTIONS: 'OPTIONS', PUT: 'PUT', DELETE: 'DELETE' },
        HttpDataType: { STRING: 0, ARRAY_BUFFER: 2 },
        createHttp: () => ({
          _listeners: new Map(),
          on(ev, cb) { this._listeners.set(ev, cb); },
          off(ev) { this._listeners.delete(ev); },
          async request(u, opts) {
            if (httpHandler) return httpHandler(u, opts, this);
            throw makeErr(2300000, 'HTTP disabled in unit harness');
          },
          async requestInStream(u, opts) {
            if (httpHandler) return httpHandler(u, opts, this, true);
            throw makeErr(2300000, 'HTTP stream disabled in unit harness');
          },
          destroy() {}
        })
      },
      socket: {
        constructTCPSocketServerInstance: () => ({ on() {}, off() {}, async listen() {}, async close() {} }),
        constructUDPSocketInstance: () => ({ on() {}, off() {}, async bind() {}, async send() {}, async close() {} })
      },
      connection: {
        NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_ETHERNET: 3 },
        NetCap: { NET_CAPABILITY_NOT_METERED: 11, NET_CAPABILITY_INTERNET: 12 },
        getDefaultNetSync: () => ({ netId: 100 }),
        getNetCapabilitiesSync: () => netCapabilities,
        getConnectionPropertiesSync: () => ({ linkAddresses: netAddresses.map((a) => ({ address: a })) }),
        createNetConnection: () => ({ on() {}, off() {}, register(cb) { if (cb) cb(undefined); }, unregister(cb) { if (cb) cb(undefined); } })
      }
    },
    '@kit.AssetStoreKit': {
      asset: {
        Tag: { ALIAS: 1, SECRET: 2, ACCESSIBILITY: 3, RETURN_TYPE: 4, REQUIRE_PASSWORD_SET: 5, SYNC_TYPE: 6, CONFLICT_RESOLUTION: 7, DATA_LABEL_CRITICAL_1: 8 },
        Accessibility: { DEVICE_FIRST_UNLOCKED: 1, DEVICE_UNLOCKED: 2 },
        SyncType: { NEVER: 0 },
        ConflictResolution: { OVERWRITE: 0 },
        ReturnType: { ALL: 0, ATTRIBUTES: 1 },
        ErrorCode: { NOT_FOUND: 24000002 },
        async add(q) {
          const alias = Buffer.from(q.get(1)).toString('utf8');
          assetLog.push({ op: 'add', alias, syncType: q.get(6), attrs: new Map(q) });
          assetStore.set(alias, q.get(2));
        },
        async query(q) {
          const k = Buffer.from(q.get(1)).toString('utf8');
          assetLog.push({ op: 'query', alias: k });
          if (!assetStore.has(k)) throw makeErr(24000002, 'Not found');
          const m = new Map();
          m.set(2, assetStore.get(k));
          return [m];
        },
        async remove(q) {
          const k = Buffer.from(q.get(1)).toString('utf8');
          assetLog.push({ op: 'remove', alias: k, keyCount: q.size });
          assetStore.delete(k);
        }
      }
    },
    '@kit.LocalizationKit': {
      i18n: { System: { setAppPreferredLanguage: () => {}, getAppPreferredLanguage: () => 'zh-Hans' } },
      intl: { Collator: Intl.Collator },
      resourceManager: {}
    },
    '@kit.ImageKit': {
      image: {
        PixelMapFormat: { RGBA_8888: 3 },
        AlphaType: { UNKNOWN: 0, OPAQUE: 1, PREMUL: 2, UNPREMUL: 3 },
        async createPixelMap(buf, opts) {
          return {
            buf: buf ? new Uint8Array(buf.slice ? buf.slice(0) : buf) : new Uint8Array(0),
            opts,
            released: false,
            async writeBufferToPixels(src) { this.buf = new Uint8Array(src.slice(0)); },
            async release() { this.released = true; }
          };
        },
        async createPixelMapFromSurface(sid) {
          if (surfacePixelMapHandler) return surfacePixelMapHandler(sid);
          return { sid, released: false, async release() { this.released = true; } };
        },
        createImagePacker() {
          return {
            released: false,
            async packToFile(_pm, fd) { fs.writeSync(fd, Buffer.from([0x89, 0x50, 0x4e, 0x47])); },
            async release() { this.released = true; }
          };
        }
      }
    },
    '@kit.ArkUI': {
      window: { WindowEventType: { WINDOW_ACTIVE: 2, WINDOW_INACTIVE: 3, WINDOW_HIDDEN: 4, WINDOW_DESTROYED: 5 } },
      curves: { springMotion: () => ({}) },
      promptAction: { showToast: () => {} },
      router: { back() {}, replaceUrl: async () => {}, pushUrl: async () => {}, clear() {}, getLength: () => '1', getState: () => ({ name: 'Index' }) },
      display: { isFoldable: () => false, getDefaultDisplaySync: () => ({ width: 1080, height: 2340 }) }
    },
    '@kit.AVSessionKit': {
      avSession: {
        PlaybackState: {
          PLAYBACK_STATE_INITIAL: 0, PLAYBACK_STATE_PREPARE: 1, PLAYBACK_STATE_PLAY: 2,
          PLAYBACK_STATE_PAUSE: 3, PLAYBACK_STATE_FAST_FORWARD: 4, PLAYBACK_STATE_REWIND: 5,
          PLAYBACK_STATE_STOP: 6, PLAYBACK_STATE_COMPLETED: 7, PLAYBACK_STATE_RELEASED: 8,
          PLAYBACK_STATE_ERROR: 9, PLAYBACK_STATE_IDLE: 10, PLAYBACK_STATE_BUFFERING: 11
        },
        BackgroundPlayMode: { ENABLE_BACKGROUND_PLAY: 1 },
        async getAVSession() { throw makeErr(6600101, 'none'); },
        async createAVSession() {
          return {
            on(ev, cb) { avSessionLog.commands[ev] = cb; },
            off(ev) { delete avSessionLog.commands[ev]; },
            async setLaunchAbility() {},
            async setBackgroundPlayMode() {},
            async setAVMetadata(m) { avSessionLog.metadata.push(m); },
            async setAVPlaybackState(s) { avSessionLog.states.push(s); },
            async activate() {},
            async deactivate() {},
            async destroy() {}
          };
        }
      }
    },
    '@kit.BackgroundTasksKit': {
      backgroundTaskManager: {
        BackgroundMode: { AUDIO_PLAYBACK: 2 },
        on() {},
        off() {},
        async startBackgroundRunning() { bgTaskLog.starts++; bgTaskLog.running = true; },
        async stopBackgroundRunning() { bgTaskLog.stops++; bgTaskLog.running = false; }
      }
    },
    '@kit.AccessibilityKit': { accessibility: {} },
    '@kit.InputKit': {
      KeyCode: {
        KEYCODE_DPAD_UP: 2012, KEYCODE_DPAD_DOWN: 2013, KEYCODE_DPAD_LEFT: 2014, KEYCODE_DPAD_RIGHT: 2015,
        KEYCODE_SPACE: 2050, KEYCODE_ESCAPE: 2070, KEYCODE_COMMA: 2064, KEYCODE_PERIOD: 2065,
        KEYCODE_LEFT_BRACKET: 2072, KEYCODE_RIGHT_BRACKET: 2073,
        KEYCODE_F: 2022, KEYCODE_L: 2028, KEYCODE_M: 2029,
        KEYCODE_BUTTON_A: 2301, KEYCODE_BUTTON_L1: 2307, KEYCODE_BUTTON_R1: 2308
      }
    },
    '@kit.MediaLibraryKit': {},
    '@kit.RemoteCommunicationKit': {
      rcp: {
        createSession(cfg) {
          return {
            cfg,
            async head(u) { if (rcpHandler) return rcpHandler('HEAD', u, cfg); throw makeErr(1007900001, 'mock'); },
            async get(u) { if (rcpHandler) return rcpHandler('GET', u, cfg); throw makeErr(1007900001, 'mock'); },
            async fetch(req) { if (rcpHandler) return rcpHandler(req.method || 'GET', req.url, cfg, req); throw makeErr(1007900001, 'mock'); },
            cancel() {},
            close() {}
          };
        }
      }
    },
    '@kit.SensorServiceKit': { vibrator: { startVibration: async () => {} } },
    '@kit.ShareKit': {
      systemShare: {
        SelectionMode: { SINGLE: 0, BATCH: 1 },
        SharedData: class {
          constructor(first) { this.records = [first]; }
          addRecord(r) { this.records.push(r); }
        },
        ShareController: class {
          constructor(data) { this.data = data; }
          async show() { sharedRecords.push(...this.data.records); }
        }
      }
    },
    'entry/BuildProfile': { default: { BUILD_MODE_NAME: 'debug' } },
    'libcapability.so': { default: { getVideoDecoderCapabilities: () => capabilityReport } },
    'libsubtitlepgs.so': { default: { openPgs: () => ({}), openVobSub: () => ({}), frameAt: async () => ({}), closePgs: () => {} } }
  };

  const context = {
    filesDir,
    cacheDir,
    abilityInfo: { bundleName: 'com.hyplayer', name: 'EntryAbility' },
    config: { colorMode: 1 },
    getApplicationContext() { return { setColorMode: () => {} }; },
    resourceManager: {
      getColorByNameSync: () => 0xff000000,
      getStringByNameSync: (k) => k
    },
    async startAbility() {}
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
    avPlayers,
    sharedRecords,
    avSessionLog,
    bgTaskLog,
    assetStore,
    assetLog,
    prefsStores,
    resetFsCounts() { for (const k of Object.keys(fsCallCounts)) fsCallCounts[k] = 0; },
    setIoDelayMs(ms) { ioDelayMs = ms; },
    setFailNextWrite(v) { failNextWrite = v; },
    setFreeBytes(n, fail = false) { freeBytes = n; failFreeSize = fail; },
    setHttpHandler(fn) { httpHandler = fn; },
    setRcpHandler(fn) { rcpHandler = fn; },
    setPickerSaveHandler(fn) { pickerSaveHandler = fn; },
    setAvPlayerFactory(fn) { avPlayerFactory = fn; },
    setAvImageGenFactory(fn) { avImageGenFactory = fn; },
    setSurfacePixelMapHandler(fn) { surfacePixelMapHandler = fn; },
    setCapabilityReport(r) { capabilityReport = r; },
    setPowerState({ power: pm, ringer: rm, muted: mu, volume: vol } = {}) {
      if (pm !== undefined) powerMode = pm;
      if (rm !== undefined) ringerMode = rm;
      if (mu !== undefined) streamMuted = mu;
      if (vol !== undefined) streamVolume = vol;
    },
    setNetState({ caps, addresses } = {}) {
      if (caps !== undefined) netCapabilities = caps;
      if (addresses !== undefined) netAddresses = addresses;
    },
    advanceTimeMs(ms) { fakeNowOffset += ms; },
    cleanup() { fs.rmSync(baseDir, { recursive: true, force: true }); }
  };
}
