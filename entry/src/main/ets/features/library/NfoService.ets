import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util, xml } from '@kit.ArkTS';
import { encodeUtf8, exactBuffer } from '../../data/AtomicFile';
import { LibraryRepository, MovieMetadata } from '../../data/LibraryRepository';
import { extensionOf } from './Formatters';

const DOMAIN: number = 0x0000;
const TAG: string = 'NfoService';
const MAX_NFO_BYTES: number = 2 * 1024 * 1024;
const MAX_COVER_BYTES: number = 20 * 1024 * 1024;
const MAX_COVER_SIDE: number = 8192;
const MAX_COVER_PIXELS: number = 16 * 1024 * 1024;
const COVER_CHECK_SIDE: number = 512;
const MAX_XML_DEPTH: number = 64;
const MAX_XML_NODES: number = 100000;
const READ_CHUNK: number = 64 * 1024;
const MAX_TITLE_CHARS: number = 256;
const MAX_PLOT_CHARS: number = 2000;
const MAX_GENRE_CHARS: number = 128;
const MAX_UNIQUE_ID_CHARS: number = 128;
const MAX_GENRES: number = 8;

export class NfoError {
  static readonly NONE: string = ''; static readonly PICKER: string = 'picker'; static readonly PERMISSION: string = 'permission';
  static readonly READ: string = 'read'; static readonly SIZE: string = 'size'; static readonly DIMENSIONS: string = 'dimensions';
  static readonly UNSAFE: string = 'unsafe'; static readonly ENCODING: string = 'encoding'; static readonly PARSE: string = 'parse';
  static readonly EMPTY: string = 'empty'; static readonly MISSING: string = 'missing'; static readonly SAVE: string = 'save';
}

export class NfoMetadata extends MovieMetadata {
  fieldCount(): number {
    return (this.title.length > 0 ? 1 : 0) + (this.year > 0 ? 1 : 0) + (this.plot.length > 0 ? 1 : 0) +
      (this.genre.length > 0 ? 1 : 0) + (this.rating > 0 ? 1 : 0);
  }
  isEmpty(): boolean { return this.fieldCount() === 0; }
}

class NfoParseError extends Error {
  readonly key: string;
  constructor(key: string, message: string) { super(message); this.name = 'NfoParseError'; this.key = key; }
}

export class NfoApplyResult { ok: boolean = false; cancelled: boolean = false; errorKey: string = NfoError.NONE; fields: number = 0; elapsedMs: number = 0; }
export class CoverApplyResult { ok: boolean = false; cancelled: boolean = false; errorKey: string = NfoError.NONE; elapsedMs: number = 0; }

const UNSAFE_MARKUP: string[] = ['<!DOCTYPE', '<!ENTITY', '<XI:INCLUDE', 'WWW.W3.ORG/2001/XINCLUDE'];
const DIRECT_FIELDS: Set<string> = new Set<string>([
  'title', 'originaltitle', 'year', 'premiered', 'plot', 'outline', 'genre', 'rating', 'uniqueid', 'id'
]);
const COVER_EXTS: Set<string> = new Set<string>(['jpg', 'jpeg', 'png', 'webp', 'bmp', 'heic', 'heif']);

function containsAsciiMarkup(bytes: Uint8Array, token: string): boolean {
  const first: number = token.charCodeAt(0);
  const up = (v: number): number => (v >= 0x61 && v <= 0x7A) ? v - 0x20 : v;
  for (let i = 0; i <= bytes.length - token.length; i++) {
    if (up(bytes[i]) !== first) { continue; }
    let ok: boolean = true;
    for (let j = 1; j < token.length; j++) { if (up(bytes[i + j]) !== token.charCodeAt(j)) { ok = false; break; } }
    if (ok) { return true; }
  }
  return false;
}

function decodeNfoText(bytes: Uint8Array): string {
  if (bytes.length >= 4 && ((bytes[0] === 0xFF && bytes[1] === 0xFE && bytes[2] === 0 && bytes[3] === 0) ||
    (bytes[0] === 0 && bytes[1] === 0 && bytes[2] === 0xFE && bytes[3] === 0xFF))) {
    throw new NfoParseError(NfoError.ENCODING, 'UTF-32 NFO is not supported');
  }
  try {
    let enc: string = 'utf-8';
    let off: number = 0;
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) { off = 3; }
    else if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) { enc = 'utf-16le'; off = 2; }
    else if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) { enc = 'utf-16be'; off = 2; }
    const text: string = util.TextDecoder.create(enc, { fatal: true, ignoreBOM: true })
      .decodeToString(off > 0 ? bytes.subarray(off) : bytes);
    return text.length > 0 && text.charCodeAt(0) === 0xFEFF ? text.substring(1) : text;
  } catch (_err) { throw new NfoParseError(NfoError.ENCODING, 'NFO is not valid UTF-8/UTF-16'); }
}

function xmlLocalName(name: string): string {
  const c: number = name.lastIndexOf(':');
  return (c >= 0 ? name.substring(c + 1) : name).trim().toLowerCase();
}

function clampText(value: string, maxChars: number, flatten: boolean): string {
  const text: string = flatten ? value.trim().replace(/[\r\n\t]+/g, ' ').replace(/ {2,}/g, ' ') : value.trim().replace(/\r\n/g, '\n');
  return text.length > maxChars ? text.substring(0, maxChars) : text;
}

function parseYear(value: string): number {
  const t: string = value.trim();
  if (!/^[0-9]{4}/.test(t)) { return 0; }
  const y: number = Number.parseInt(t.substring(0, 4), 10);
  return y >= 1800 && y <= 2100 ? y : 0;
}

function parseRating(value: string): number {
  const r: number = Number.parseFloat(value.trim().replace(',', '.'));
  return Number.isFinite(r) && r > 0 ? Math.round(Math.max(0, Math.min(10, r)) * 10) / 10 : 0;
}

function pathInside(root: string, target: string): boolean {
  if (root.length === 0 || target.indexOf('\\') >= 0 || target.indexOf('\u0000') >= 0) { return false; }
  const prefix: string = root.endsWith('/') ? root : root + '/';
  if (!target.startsWith(prefix)) { return false; }
  const segs: string[] = target.substring(prefix.length).split('/');
  return segs.length > 0 && segs.every((s: string): boolean => s !== '' && s !== '.' && s !== '..');
}

export class NfoParser {
  static parse(bytes: Uint8Array): NfoMetadata {
    if (bytes.length === 0) { throw new NfoParseError(NfoError.EMPTY, 'NFO is empty'); }
    if (bytes.length > MAX_NFO_BYTES) { throw new NfoParseError(NfoError.SIZE, 'NFO exceeds 2 MB'); }
    if (UNSAFE_MARKUP.some((t: string): boolean => containsAsciiMarkup(bytes, t))) {
      throw new NfoParseError(NfoError.UNSAFE, 'NFO contains DTD/ENTITY/XInclude');
    }
    const text: string = decodeNfoText(bytes);
    const upper: string = text.toUpperCase();
    if (UNSAFE_MARKUP.some((t: string): boolean => upper.indexOf(t) >= 0)) {
      throw new NfoParseError(NfoError.UNSAFE, 'NFO contains DTD/ENTITY/XInclude');
    }
    return NfoParser.parseText(text);
  }

  private static parseText(text: string): NfoMetadata {
    const meta: NfoMetadata = new NfoMetadata();
    const genres: string[] = [];
    let ratingValue: number = 0; let nodes: number = 0; let aborted: boolean = false;
    let sawRoot: boolean = false; let rootName: string = ''; let rootClosed: boolean = false;
    let currentField: string = ''; let fieldDepth: number = -1; let buffer: string = '';
    let titleValue: string = ''; let originalTitleValue: string = '';
    let yearValue: number = 0; let premieredValue: number = 0;
    let plotValue: string = ''; let outlineValue: string = '';
    const stack: string[] = [];

    const commit = (field: string, value: string): void => {
      if (field === 'title' && titleValue.length === 0) { titleValue = clampText(value, MAX_TITLE_CHARS, true); }
      else if (field === 'originaltitle' && originalTitleValue.length === 0) { originalTitleValue = clampText(value, MAX_TITLE_CHARS, true); }
      else if (field === 'year' && yearValue === 0) { yearValue = parseYear(value); }
      else if (field === 'premiered' && premieredValue === 0) { premieredValue = parseYear(value); }
      else if (field === 'plot' && plotValue.length === 0) { plotValue = clampText(value, MAX_PLOT_CHARS, false); }
      else if (field === 'outline' && outlineValue.length === 0) { outlineValue = clampText(value, MAX_PLOT_CHARS, false); }
      else if (field === 'genre') {
        const clean: string = clampText(value, MAX_GENRE_CHARS, true);
        if (clean.length > 0 && genres.indexOf(clean) < 0 && genres.length < MAX_GENRES) { genres.push(clean); }
      } else if ((field === 'rating' || field === 'value') && ratingValue === 0) { ratingValue = parseRating(value); }
      else if ((field === 'uniqueid' || field === 'id') && meta.uniqueId.length === 0) {
        meta.uniqueId = clampText(value, MAX_UNIQUE_ID_CHARS, true);
      }
    };

    try {
      new xml.XmlPullParser(exactBuffer(encodeUtf8(text)), 'utf-8').parseXml({
        supportDoctype: false, ignoreNameSpace: true,
        tokenValueCallbackFunction: (ev: xml.EventType, val: xml.ParseInfo): boolean => {
          if (ev === xml.EventType.START_TAG) {
            if (++nodes > MAX_XML_NODES || stack.length >= MAX_XML_DEPTH || (sawRoot && stack.length === 0)) { aborted = true; return false; }
            const name: string = xmlLocalName(val.getName());
            if (!sawRoot) { sawRoot = true; rootName = name; }
            const pd: number = stack.length;
            const inRatingValue: boolean = name === 'value' && pd >= 2 && stack[pd - 1] === 'rating' &&
              (pd === 2 || (pd === 3 && stack[1] === 'ratings'));
            stack.push(name);
            if ((pd === 1 && DIRECT_FIELDS.has(name)) || inRatingValue) { currentField = name; fieldDepth = stack.length; buffer = ''; }
          } else if (ev === xml.EventType.TEXT) {
            if (++nodes > MAX_XML_NODES) { aborted = true; return false; }
            if (currentField.length > 0 && stack.length === fieldDepth) { buffer += val.getText(); }
          } else if (ev === xml.EventType.END_TAG) {
            const name: string = xmlLocalName(val.getName());
            if (currentField === name && stack.length === fieldDepth) { commit(name, buffer); currentField = ''; fieldDepth = -1; buffer = ''; }
            if (stack.length > 0 && stack[stack.length - 1] === name) { stack.pop(); }
            if (name === rootName && stack.length === 0) { rootClosed = true; }
          }
          return true;
        }
      });
    } catch (_err) { throw new NfoParseError(NfoError.PARSE, 'NFO XML is malformed'); }
    if (aborted || !sawRoot || !rootClosed) { throw new NfoParseError(NfoError.PARSE, 'NFO XML is malformed or exceeds limits'); }
    meta.title = titleValue || originalTitleValue; meta.year = yearValue > 0 ? yearValue : premieredValue;
    meta.plot = plotValue || outlineValue; meta.rating = ratingValue; meta.genre = genres.join(' / ');
    if (meta.isEmpty()) { throw new NfoParseError(NfoError.EMPTY, 'NFO has no usable fields'); }
    return meta;
  }
}

async function readAllBytes(uri: string, maxBytes: number): Promise<Uint8Array> {
  let file: fs.File | undefined = undefined;
  try {
    file = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const chunks: ArrayBuffer[] = [];
    let total: number = 0;
    const buf: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
    while (true) {
      const read: number = await fs.read(file.fd, buf);
      if (read <= 0) { break; }
      total += read;
      if (total > maxBytes) { throw new NfoParseError(NfoError.SIZE, 'file exceeds size limit'); }
      chunks.push(buf.slice(0, read));
    }
    const bytes: Uint8Array = new Uint8Array(total);
    let offset: number = 0;
    for (const c of chunks) { bytes.set(new Uint8Array(c), offset); offset += c.byteLength; }
    return bytes;
  } finally { if (file !== undefined) { await fs.close(file).catch((): void => {}); } }
}

function pickerErrorKey(code: number): string { return code === 201 || code === 13900012 ? NfoError.PERMISSION : NfoError.PICKER; }

export class NfoService {
  private static instanceValue: NfoService | undefined = undefined;
  static instance(): NfoService {
    if (NfoService.instanceValue === undefined) { NfoService.instanceValue = new NfoService(); }
    return NfoService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();

  async pickAndApply(entryId: string): Promise<NfoApplyResult> {
    const result: NfoApplyResult = new NfoApplyResult();
    const context: common.UIAbilityContext | undefined = this.repo.contextValue();
    if (context === undefined) { result.errorKey = NfoError.PICKER; return result; }
    let uri: string = '';
    try {
      const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1; opts.selectMode = picker.DocumentSelectMode.FILE; opts.fileSuffixFilters = ['NFO/XML|.nfo,.xml'];
      const uris: string[] = await new picker.DocumentViewPicker(context).select(opts);
      if (uris.length === 0) { result.cancelled = true; return result; }
      uri = uris[0];
    } catch (err) { result.errorKey = pickerErrorKey((err as BusinessError).code); return result; }
    try {
      const started: number = Date.now();
      let size: number = 0;
      try { size = (await fs.stat(uri)).size; } catch (_err) {}
      if (size > MAX_NFO_BYTES) { result.errorKey = NfoError.SIZE; return result; }
      const meta: NfoMetadata = NfoParser.parse(await readAllBytes(uri, MAX_NFO_BYTES));
      const saveError: string = await this.repo.applyNfoMetadata(entryId, meta);
      if (saveError.length > 0) { result.errorKey = saveError === NfoError.MISSING ? NfoError.MISSING : NfoError.SAVE; return result; }
      result.ok = true; result.fields = meta.fieldCount(); result.elapsedMs = Date.now() - started;
      return result;
    } catch (err) { result.errorKey = err instanceof NfoParseError ? err.key : NfoError.READ; return result; }
  }

  async pickCover(entryId: string, fromFiles: boolean): Promise<CoverApplyResult> {
    const result: CoverApplyResult = new CoverApplyResult();
    if (this.repo.findEntry(entryId) === undefined) { result.errorKey = NfoError.MISSING; return result; }
    let uri: string = '';
    try {
      if (fromFiles) {
        const context: common.UIAbilityContext | undefined = this.repo.contextValue();
        if (context === undefined) { result.errorKey = NfoError.PICKER; return result; }
        const opts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
        opts.maxSelectNumber = 1; opts.selectMode = picker.DocumentSelectMode.FILE;
        opts.fileSuffixFilters = ['图片|.jpg,.jpeg,.png,.webp,.bmp,.heic,.heif'];
        const uris: string[] = await new picker.DocumentViewPicker(context).select(opts);
        if (uris.length === 0) { result.cancelled = true; return result; }
        uri = uris[0];
      } else {
        const opts: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
        opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE; opts.maxSelectNumber = 1; opts.isOriginalSupported = true;
        const sel: photoAccessHelper.PhotoSelectResult = await new photoAccessHelper.PhotoViewPicker().select(opts);
        if (sel.photoUris.length === 0) { result.cancelled = true; return result; }
        uri = sel.photoUris[0];
      }
    } catch (err) { result.errorKey = pickerErrorKey((err as BusinessError).code); return result; }
    let destPath: string = '';
    try {
      const started: number = Date.now();
      let size: number = 0;
      try { size = (await fs.stat(uri)).size; } catch (_err) {}
      if (size > MAX_COVER_BYTES) { result.errorKey = NfoError.SIZE; return result; }
      const coverDir: string = this.repo.coverDirPath();
      let name: string = '';
      try { name = decodeURIComponent(new fileUri.FileUri(uri).name); } catch (_err) {}
      const rawExt: string = extensionOf(name);
      const ext: string = COVER_EXTS.has(rawExt) ? (rawExt === 'jpeg' ? 'jpg' : rawExt) : 'jpg';
      const target: string = coverDir + '/manual-' + util.generateRandomUUID(false) + '.' + ext;
      await this.copyFile(uri, target);
      destPath = target;
      let previous: string | undefined = undefined;
      try { previous = await this.repo.updatePosterPathAndWait(entryId, destPath); }
      catch (_e) { await this.removeIfExists(destPath); result.errorKey = NfoError.SAVE; return result; }
      if (previous === undefined) { await this.removeIfExists(destPath); result.errorKey = NfoError.MISSING; return result; }
      if (previous.length > 0 && previous !== destPath && pathInside(coverDir, previous)) { await this.removeIfExists(previous); }
      result.ok = true; result.elapsedMs = Date.now() - started;
      return result;
    } catch (err) {
      const code: number = (err as BusinessError).code;
      result.errorKey = err instanceof NfoParseError ? err.key : (code === 201 || code === 13900012 ? NfoError.PERMISSION : NfoError.READ);
      if (destPath.length > 0) { await this.removeIfExists(destPath); }
      return result;
    }
  }

  private async copyFile(sourceUri: string, destPath: string): Promise<number> {
    const partPath: string = destPath + '.part';
    let src: fs.File | undefined = undefined; let dst: fs.File | undefined = undefined;
    let copied: number = 0;
    try {
      src = await fs.open(sourceUri, fs.OpenMode.READ_ONLY);
      dst = await fs.open(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const buf: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
      while (true) {
        const read: number = await fs.read(src.fd, buf);
        if (read <= 0) { break; }
        copied += read;
        if (copied > MAX_COVER_BYTES) { throw new NfoParseError(NfoError.SIZE, 'cover exceeds size limit'); }
        let written: number = 0;
        while (written < read) {
          const c: number = await fs.write(dst.fd, written === 0 ? buf : buf.slice(written, read), { length: read - written });
          if (c <= 0) { throw new Error('cover write returned 0'); }
          written += c;
        }
      }
      await fs.fsync(dst.fd); await fs.close(dst); dst = undefined;
      await fs.close(src); src = undefined;
      if (copied === 0) { throw new NfoParseError(NfoError.READ, 'empty cover'); }
      await this.verifyCover(partPath);
      await fs.rename(partPath, destPath);
      return copied;
    } finally {
      if (src !== undefined) { await fs.close(src).catch((): void => {}); }
      if (dst !== undefined) { await fs.close(dst).catch((): void => {}); }
      await this.removeIfExists(partPath);
    }
  }

  private async verifyCover(path: string): Promise<void> {
    const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
    try {
      const source: image.ImageSource = image.createImageSource(file.fd);
      try {
        const sz: image.Size = (await source.getImageInfo()).size;
        if (sz.width <= 0 || sz.height <= 0) { throw new NfoParseError(NfoError.READ, 'invalid cover dimensions'); }
        const longest: number = Math.max(sz.width, sz.height);
        if (longest > MAX_COVER_SIDE || sz.width * sz.height > MAX_COVER_PIXELS) {
          throw new NfoParseError(NfoError.DIMENSIONS, 'cover exceeds pixel limit');
        }
        const scale: number = Math.min(1, COVER_CHECK_SIDE / longest);
        const decoded: image.PixelMap = await source.createPixelMap({
          desiredSize: { width: Math.max(1, Math.round(sz.width * scale)), height: Math.max(1, Math.round(sz.height * scale)) }
        });
        await decoded.release();
      } finally { await source.release(); }
    } finally { await fs.close(file); }
  }

  private async removeIfExists(path: string): Promise<void> {
    try { if (await fs.access(path)) { await fs.unlink(path); } } catch (_err) { hilog.warn(DOMAIN, TAG, 'cover cleanup skipped'); }
  }
}
