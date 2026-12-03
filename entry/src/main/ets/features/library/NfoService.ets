import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util, xml } from '@kit.ArkTS';
import { LibraryRepository, MovieMetadata } from '../../data/LibraryRepository';
import { extensionOf } from './Formatters';

const DOMAIN: number = 0x0000;
const TAG: string = 'NfoService';
/** Research 07 L-17: reject NFO above 2 MB before parsing. */
const MAX_NFO_BYTES: number = 2 * 1024 * 1024;
/** A cover is a still image, not media; 20 MB leaves room for phone shots. */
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
  static readonly NONE: string = '';
  static readonly PICKER: string = 'picker';
  static readonly PERMISSION: string = 'permission';
  static readonly READ: string = 'read';
  static readonly SIZE: string = 'size';
  static readonly DIMENSIONS: string = 'dimensions';
  static readonly UNSAFE: string = 'unsafe';
  static readonly ENCODING: string = 'encoding';
  static readonly PARSE: string = 'parse';
  static readonly EMPTY: string = 'empty';
  static readonly MISSING: string = 'missing';
  static readonly SAVE: string = 'save';
}

/** Parsed local NFO fields. Only recognized tags are kept; everything else is ignored. */
export class NfoMetadata extends MovieMetadata {
  fieldCount(): number {
    let count: number = 0;
    if (this.title.length > 0) {
      count++;
    }
    if (this.year > 0) {
      count++;
    }
    if (this.plot.length > 0) {
      count++;
    }
    if (this.genre.length > 0) {
      count++;
    }
    if (this.rating > 0) {
      count++;
    }
    return count;
  }

  isEmpty(): boolean {
    return this.fieldCount() === 0;
  }
}

class NfoParseError extends Error {
  readonly key: string;

  constructor(key: string, message: string) {
    super(message);
    this.name = 'NfoParseError';
    this.key = key;
  }
}

export class NfoApplyResult {
  ok: boolean = false;
  cancelled: boolean = false;
  errorKey: string = NfoError.NONE;
  fields: number = 0;
  elapsedMs: number = 0;
}

export class CoverApplyResult {
  ok: boolean = false;
  cancelled: boolean = false;
  errorKey: string = NfoError.NONE;
  elapsedMs: number = 0;
}

function toUpperAscii(value: number): number {
  return value >= 0x61 && value <= 0x7A ? value - 0x20 : value;
}

/**
 * Byte-level pre-scan (research 07 L-17): reject DTD/ENTITY/XInclude before
 * the parser sees the document. UTF-16 input is scanned again after decoding
 * because its ASCII bytes are separated by NULs.
 */
function containsAsciiMarkup(bytes: Uint8Array, token: string): boolean {
  const first: number = token.charCodeAt(0);
  const limit: number = bytes.length - token.length;
  for (let i = 0; i <= limit; i++) {
    if (toUpperAscii(bytes[i]) !== first) {
      continue;
    }
    let matched: boolean = true;
    for (let j = 1; j < token.length; j++) {
      if (toUpperAscii(bytes[i + j]) !== token.charCodeAt(j)) {
        matched = false;
        break;
      }
    }
    if (matched) {
      return true;
    }
  }
  return false;
}

function scanMarkupBytes(bytes: Uint8Array): void {
  // 'XI:INCLUDE' catches prefixed elements even when the namespace URL is
  // absent; 'XINCLUDE' catches the namespace declaration itself.
  if (containsAsciiMarkup(bytes, '<!DOCTYPE') || containsAsciiMarkup(bytes, '<!ENTITY') ||
    containsAsciiMarkup(bytes, 'XINCLUDE') || containsAsciiMarkup(bytes, 'XI:INCLUDE')) {
    throw new NfoParseError(NfoError.UNSAFE, 'NFO contains DTD/ENTITY/XInclude');
  }
}

function scanMarkupText(text: string): void {
  const upper: string = text.toUpperCase();
  if (upper.indexOf('<!DOCTYPE') >= 0 || upper.indexOf('<!ENTITY') >= 0 ||
    upper.indexOf('XINCLUDE') >= 0 || upper.indexOf('XI:INCLUDE') >= 0) {
    throw new NfoParseError(NfoError.UNSAFE, 'NFO contains DTD/ENTITY/XInclude');
  }
}

function decodeWith(bytes: Uint8Array, encoding: string, fatal: boolean): string {
  const decoder: util.TextDecoder = util.TextDecoder.create(encoding, {
    fatal: fatal,
    ignoreBOM: true
  });
  return decoder.decodeToString(bytes);
}

/**
 * UTF-8 (optional BOM) and UTF-16LE/BE with BOM are accepted. Legacy GBK Big5
 * NFOs are rejected with an explicit message instead of silent mojibake; the
 * document can be converted to UTF-8 and retried.
 */
function decodeNfoText(bytes: Uint8Array): string {
  if (bytes.length >= 4 && bytes[0] === 0xFF && bytes[1] === 0xFE &&
    bytes[2] === 0x00 && bytes[3] === 0x00) {
    throw new NfoParseError(NfoError.ENCODING, 'UTF-32LE NFO is not supported');
  }
  if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 &&
    bytes[2] === 0xFE && bytes[3] === 0xFF) {
    throw new NfoParseError(NfoError.ENCODING, 'UTF-32BE NFO is not supported');
  }
  let text: string = '';
  try {
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      text = decodeWith(bytes.subarray(3), 'utf-8', true);
    } else if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
      text = decodeWith(bytes.subarray(2), 'utf-16le', true);
    } else if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) {
      text = decodeWith(bytes.subarray(2), 'utf-16be', true);
    } else {
      text = decodeWith(bytes, 'utf-8', true);
    }
  } catch (err) {
    throw new NfoParseError(NfoError.ENCODING, 'NFO is not valid UTF-8/UTF-16');
  }
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) {
    text = text.substring(1);
  }
  return text;
}

function encodeText(value: string): Uint8Array {
  const encoder: util.TextEncoder = new util.TextEncoder();
  return encoder.encodeInto(value);
}

function xmlLocalName(name: string): string {
  const colon: number = name.lastIndexOf(':');
  return (colon >= 0 ? name.substring(colon + 1) : name).trim().toLowerCase();
}

function isFieldName(name: string): boolean {
  return name === 'title' || name === 'originaltitle' || name === 'year' ||
    name === 'premiered' || name === 'plot' || name === 'outline' ||
    name === 'genre' || name === 'rating' || name === 'value' ||
    name === 'uniqueid' || name === 'id';
}

function clampText(value: string, maxChars: number, flatten: boolean): string {
  let text: string = value.trim();
  if (flatten) {
    text = text.replace(/[\r\n\t]+/g, ' ');
    text = text.replace(/ {2,}/g, ' ');
  } else {
    text = text.replace(/\r\n/g, '\n');
  }
  if (text.length > maxChars) {
    text = text.substring(0, maxChars);
  }
  return text;
}

function parseYear(value: string): number {
  const text: string = value.trim();
  if (text.length < 4) {
    return 0;
  }
  const year: number = Number.parseInt(text.substring(0, 4), 10);
  if (Number.isNaN(year) || year < 1800 || year > 2100) {
    return 0;
  }
  return year;
}

function parseRating(value: string): number {
  const text: string = value.trim().replace(',', '.');
  if (text.length === 0) {
    return 0;
  }
  const rating: number = Number.parseFloat(text);
  if (Number.isNaN(rating) || rating <= 0) {
    return 0;
  }
  const clamped: number = Math.max(0, Math.min(10, rating));
  return Math.round(clamped * 10) / 10;
}

/**
 * Hardened Kodi-style NFO parser. Parsing is intentionally field-only:
 * unknown tags/markup are ignored, DTD/ENTITY/XInclude are rejected by both
 * the byte scan and supportDoctype=false, and depth/node counts are bounded
 * so a crafted 2 MB document cannot exhaust the UI thread.
 */
export class NfoParser {
  static parse(bytes: Uint8Array): NfoMetadata {
    if (bytes.length === 0) {
      throw new NfoParseError(NfoError.EMPTY, 'NFO is empty');
    }
    if (bytes.length > MAX_NFO_BYTES) {
      throw new NfoParseError(NfoError.SIZE, 'NFO exceeds 2 MB');
    }
    scanMarkupBytes(bytes);
    const text: string = decodeNfoText(bytes);
    scanMarkupText(text);
    return NfoParser.parseText(text);
  }

  private static parseText(text: string): NfoMetadata {
    const meta: NfoMetadata = new NfoMetadata();
    const genres: string[] = [];
    let ratingValue: number = 0;
    let depth: number = 0;
    let nodes: number = 0;
    let aborted: boolean = false;
    let sawRoot: boolean = false;
    let rootName: string = '';
    let rootClosed: boolean = false;
    let currentField: string = '';
    let buffer: string = '';
    // Kodi does not guarantee element order: keep primary/fallback fields
    // apart and resolve title > originaltitle, plot > outline, year > premiered
    // after parsing instead of letting the first tag win.
    let titleValue: string = '';
    let originalTitleValue: string = '';
    let yearValue: number = 0;
    let premieredValue: number = 0;
    let plotValue: string = '';
    let outlineValue: string = '';
    const stack: string[] = [];

    const commit = (field: string, value: string): void => {
      if (field === 'title') {
        if (titleValue.length === 0) {
          titleValue = clampText(value, MAX_TITLE_CHARS, true);
        }
      } else if (field === 'originaltitle') {
        if (originalTitleValue.length === 0) {
          originalTitleValue = clampText(value, MAX_TITLE_CHARS, true);
        }
      } else if (field === 'year') {
        if (yearValue === 0) {
          yearValue = parseYear(value);
        }
      } else if (field === 'premiered') {
        if (premieredValue === 0) {
          premieredValue = parseYear(value);
        }
      } else if (field === 'plot') {
        if (plotValue.length === 0) {
          plotValue = clampText(value, MAX_PLOT_CHARS, false);
        }
      } else if (field === 'outline') {
        if (outlineValue.length === 0) {
          outlineValue = clampText(value, MAX_PLOT_CHARS, false);
        }
      } else if (field === 'genre') {
        const clean: string = clampText(value, MAX_GENRE_CHARS, true);
        if (clean.length > 0 && genres.indexOf(clean) < 0 && genres.length < MAX_GENRES) {
          genres.push(clean);
        }
      } else if (field === 'rating' || field === 'value') {
        if (ratingValue === 0) {
          ratingValue = parseRating(value);
        }
      } else if (field === 'uniqueid' || field === 'id') {
        if (meta.uniqueId.length === 0) {
          meta.uniqueId = clampText(value, MAX_UNIQUE_ID_CHARS, true);
        }
      }
    };

    const parser: xml.XmlPullParser = new xml.XmlPullParser(encodeText(text).buffer as ArrayBuffer, 'utf-8');
    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        if (eventType === xml.EventType.START_TAG) {
          nodes++;
          depth++;
          if (nodes > MAX_XML_NODES || depth > MAX_XML_DEPTH) {
            aborted = true;
            return false;
          }
          if (sawRoot && stack.length === 0) {
            // A second root element makes the document malformed.
            aborted = true;
            return false;
          }
          if (!sawRoot) {
            sawRoot = true;
            rootName = xmlLocalName(value.getName());
          }
          const name: string = xmlLocalName(value.getName());
          const insideRating: boolean = stack.indexOf('rating') >= 0;
          stack.push(name);
          // A stray <value> outside <rating> must not become the rating.
          if (isFieldName(name) && !(name === 'value' && !insideRating)) {
            currentField = name;
            buffer = '';
          }
        } else if (eventType === xml.EventType.TEXT) {
          nodes++;
          if (nodes > MAX_XML_NODES) {
            aborted = true;
            return false;
          }
          if (currentField.length > 0) {
            buffer += value.getText();
          }
        } else if (eventType === xml.EventType.END_TAG) {
          const name: string = xmlLocalName(value.getName());
          if (depth > 0) {
            depth--;
          }
          if (currentField === name) {
            commit(name, buffer);
            currentField = '';
            buffer = '';
          }
          if (stack.length > 0 && stack[stack.length - 1] === name) {
            stack.pop();
          }
          if (name === rootName && stack.length === 0) {
            rootClosed = true;
          }
        }
        return true;
      }
    };
    try {
      parser.parseXml(options);
    } catch (err) {
      throw new NfoParseError(NfoError.PARSE, 'NFO XML is malformed');
    }
    if (aborted) {
      throw new NfoParseError(NfoError.PARSE, 'NFO XML exceeds depth/node limits');
    }
    if (!sawRoot || !rootClosed) {
      throw new NfoParseError(NfoError.PARSE, 'NFO XML is incomplete');
    }
    meta.title = titleValue.length > 0 ? titleValue : originalTitleValue;
    meta.year = yearValue > 0 ? yearValue : premieredValue;
    meta.plot = plotValue.length > 0 ? plotValue : outlineValue;
    meta.rating = ratingValue;
    meta.genre = genres.join(' / ');
    if (meta.isEmpty()) {
      throw new NfoParseError(NfoError.EMPTY, 'NFO has no usable fields');
    }
    return meta;
  }
}

async function readAllBytes(uri: string, maxBytes: number): Promise<Uint8Array> {
  let file: fs.File | undefined = undefined;
  try {
    file = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const chunks: ArrayBuffer[] = [];
    let total: number = 0;
    const buffer: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
    while (true) {
      const read: number = await fs.read(file.fd, buffer);
      if (read <= 0) {
        break;
      }
      total += read;
      if (total > maxBytes) {
        throw new NfoParseError(NfoError.SIZE, 'file exceeds size limit');
      }
      chunks.push(buffer.slice(0, read));
    }
    const bytes: Uint8Array = new Uint8Array(total);
    let offset: number = 0;
    for (let i = 0; i < chunks.length; i++) {
      bytes.set(new Uint8Array(chunks[i]), offset);
      offset += chunks[i].byteLength;
    }
    return bytes;
  } finally {
    if (file !== undefined) {
      try {
        await fs.close(file);
      } catch (closeErr) {
        hilog.warn(DOMAIN, TAG, 'nfo source close failed');
      }
    }
  }
}

function coverExtension(uri: string, fallback: string): string {
  let name: string = '';
  try {
    name = decodeURIComponent(new fileUri.FileUri(uri).name);
  } catch (err) {
    name = '';
  }
  const ext: string = extensionOf(name);
  if (ext === 'jpg' || ext === 'jpeg' || ext === 'png' || ext === 'webp' ||
    ext === 'bmp' || ext === 'heic' || ext === 'heif') {
    return ext === 'jpeg' ? 'jpg' : ext;
  }
  return fallback;
}

function pickerErrorKey(code: number): string {
  if (code === 201 || code === 13900012) {
    return NfoError.PERMISSION;
  }
  return NfoError.PICKER;
}

/**
 * L-17 local metadata and manual cover import.
 *
 * Scope is deliberately offline: no TMDB request, no API key and no network
 * access. Import is explicit (single selection), never automatic, and a
 * failure leaves the entry and playback untouched. Manual posterPath always
 * wins over thumbPath on the poster wall (PosterCard).
 */
export class NfoService {
  private static instanceValue: NfoService | undefined = undefined;

  static instance(): NfoService {
    if (NfoService.instanceValue === undefined) {
      NfoService.instanceValue = new NfoService();
    }
    return NfoService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();

  private constructor() {
  }

  async pickAndApply(entryId: string): Promise<NfoApplyResult> {
    const result: NfoApplyResult = new NfoApplyResult();
    const context: common.UIAbilityContext | undefined = this.repo.contextValue();
    if (context === undefined) {
      result.errorKey = NfoError.PICKER;
      return result;
    }
    let uri: string = '';
    try {
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FILE;
      options.fileSuffixFilters = ['NFO/XML|.nfo,.xml'];
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        result.cancelled = true;
        return result;
      }
      uri = uris[0];
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'nfo picker failed code=%{public}d', e.code);
      result.errorKey = pickerErrorKey(e.code);
      return result;
    }

    try {
      // Measure read+parse+apply only; picker interaction is human time.
      const started: number = Date.now();
      let size: number = 0;
      try {
        const stat: fs.Stat = await fs.stat(uri);
        size = stat.size;
      } catch (statErr) {
        size = 0;
      }
      if (size > MAX_NFO_BYTES) {
        result.errorKey = NfoError.SIZE;
        return result;
      }
      const bytes: Uint8Array = await readAllBytes(uri, MAX_NFO_BYTES);
      const meta: NfoMetadata = NfoParser.parse(bytes);
      const saveError: string = await this.repo.applyNfoMetadata(entryId, meta);
      if (saveError.length > 0) {
        result.errorKey = saveError === NfoError.MISSING ? NfoError.MISSING : NfoError.SAVE;
        return result;
      }
      result.ok = true;
      result.fields = meta.fieldCount();
      result.elapsedMs = Date.now() - started;
      hilog.info(DOMAIN, TAG,
        'nfo applied bytes=%{public}d fields=%{public}d titleLen=%{public}d year=%{public}d ' +
        'rating=%{public}d genreCount=%{public}d hasPlot=%{public}s hasUniqueId=%{public}s elapsed=%{public}dms',
        bytes.length, result.fields, meta.title.length, meta.year, Math.round(meta.rating * 10),
        meta.genre.length > 0 ? meta.genre.split(' / ').length : 0,
        meta.plot.length > 0 ? 'true' : 'false', meta.uniqueId.length > 0 ? 'true' : 'false',
        result.elapsedMs);
      return result;
    } catch (err) {
      if (err instanceof NfoParseError) {
        result.errorKey = err.key;
        hilog.warn(DOMAIN, TAG, 'nfo rejected key=%{public}s message=%{public}s',
          err.key, err.message);
        return result;
      }
      const e: BusinessError = err as BusinessError;
      result.errorKey = NfoError.READ;
      hilog.warn(DOMAIN, TAG, 'nfo read failed code=%{public}d',
        e.code !== undefined ? e.code : 0);
      return result;
    }
  }

  /**
   * Cover sources: the PhotoViewPicker is the primary path; a file-based
   * fallback exists for emulators/galleries without indexed photos and for
   * users who keep covers next to their media. Both paths copy through the
   * same sandbox writer and write posterPath only after a successful rename.
   */
  async pickCover(entryId: string, fromFiles: boolean): Promise<CoverApplyResult> {
    const result: CoverApplyResult = new CoverApplyResult();
    if (this.repo.findEntry(entryId) === undefined) {
      result.errorKey = NfoError.MISSING;
      return result;
    }
    let uri: string = '';
    try {
      if (fromFiles) {
        const context: common.UIAbilityContext | undefined = this.repo.contextValue();
        if (context === undefined) {
          result.errorKey = NfoError.PICKER;
          return result;
        }
        const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
        const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
        options.maxSelectNumber = 1;
        options.selectMode = picker.DocumentSelectMode.FILE;
        options.fileSuffixFilters = ['图片|.jpg,.jpeg,.png,.webp,.bmp,.heic,.heif'];
        const uris: string[] = await documentPicker.select(options);
        if (uris.length === 0) {
          result.cancelled = true;
          return result;
        }
        uri = uris[0];
      } else {
        const photoPicker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
        const options: photoAccessHelper.PhotoSelectOptions = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
        options.maxSelectNumber = 1;
        options.isOriginalSupported = true;
        const selection: photoAccessHelper.PhotoSelectResult = await photoPicker.select(options);
        if (selection.photoUris.length === 0) {
          result.cancelled = true;
          return result;
        }
        uri = selection.photoUris[0];
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cover picker failed code=%{public}d fromFiles=%{public}s',
        e.code, fromFiles ? 'true' : 'false');
      result.errorKey = pickerErrorKey(e.code);
      return result;
    }

    let destPath: string = '';
    try {
      // Measure copy+commit only; picker interaction is human time.
      const started: number = Date.now();
      let size: number = 0;
      try {
        const stat: fs.Stat = await fs.stat(uri);
        size = stat.size;
      } catch (statErr) {
        size = 0;
      }
      if (size > MAX_COVER_BYTES) {
        result.errorKey = NfoError.SIZE;
        return result;
      }
      const ext: string = coverExtension(uri, 'jpg');
      const coverDir: string = this.repo.coverDirPath();
      const target: string = coverDir + '/manual-' + util.generateRandomUUID(false) + '.' + ext;
      const copied: number = await this.copyFile(uri, target);
      destPath = target;
      let previous: string | undefined = undefined;
      try {
        previous = await this.repo.updatePosterPathAndWait(entryId, destPath);
      } catch (saveErr) {
        await this.removeIfExists(destPath);
        result.errorKey = NfoError.SAVE;
        hilog.warn(DOMAIN, TAG, 'cover save failed');
        return result;
      }
      if (previous === undefined) {
        await this.removeIfExists(destPath);
        result.errorKey = NfoError.MISSING;
        return result;
      }
      if (previous.length > 0 && previous !== destPath &&
        previous.indexOf(coverDir + '/') === 0 &&
        previous.indexOf('/../') < 0 && previous.indexOf('/..') !== previous.length - 3) {
        await this.removeIfExists(previous);
      }
      result.ok = true;
      result.elapsedMs = Date.now() - started;
      hilog.info(DOMAIN, TAG,
        'cover applied bytes=%{public}d ext=%{public}s replaced=%{public}s elapsed=%{public}dms',
        copied, ext, previous.length > 0 ? 'true' : 'false', result.elapsedMs);
      return result;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      const key: string = err instanceof NfoParseError ? err.key :
        (e.code !== undefined && (e.code === 201 || e.code === 13900012) ?
          NfoError.PERMISSION : NfoError.READ);
      result.errorKey = key;
      hilog.warn(DOMAIN, TAG, 'cover copy failed code=%{public}d',
        e.code !== undefined ? e.code : 0);
      if (destPath.length > 0) {
        await this.removeIfExists(destPath);
      }
      return result;
    }
  }

  private async copyFile(sourceUri: string, destPath: string): Promise<number> {
    const partPath: string = destPath + '.part';
    let source: fs.File | undefined = undefined;
    let dest: fs.File | undefined = undefined;
    let copied: number = 0;
    try {
      source = await fs.open(sourceUri, fs.OpenMode.READ_ONLY);
      dest = await fs.open(partPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const buffer: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
      while (true) {
        const read: number = await fs.read(source.fd, buffer);
        if (read <= 0) {
          break;
        }
        copied += read;
        if (copied > MAX_COVER_BYTES) {
          throw new NfoParseError(NfoError.SIZE, 'cover exceeds size limit');
        }
        const chunk: ArrayBuffer = buffer.slice(0, read);
        let written: number = 0;
        while (written < read) {
          const count: number = await fs.write(dest.fd, chunk.slice(written));
          if (count <= 0) {
            throw new Error('cover write returned 0');
          }
          written += count;
        }
      }
      await fs.fsync(dest.fd);
      await fs.close(dest);
      dest = undefined;
      await fs.close(source);
      source = undefined;
      if (copied === 0) {
        throw new NfoParseError(NfoError.READ, 'empty cover');
      }
      await this.verifyCover(partPath);
      await fs.rename(partPath, destPath);
      return copied;
    } finally {
      if (source !== undefined) {
        try {
          await fs.close(source);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'cover source close failed');
        }
      }
      if (dest !== undefined) {
        try {
          await fs.close(dest);
        } catch (closeErr) {
          hilog.warn(DOMAIN, TAG, 'cover dest close failed');
        }
      }
      await this.removeIfExists(partPath);
    }
  }

  private async verifyCover(path: string): Promise<void> {
    const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
    try {
      const source: image.ImageSource = image.createImageSource(file.fd);
      try {
        const info: image.ImageInfo = await source.getImageInfo();
        const size: image.Size = info.size;
        if (size.width <= 0 || size.height <= 0) {
          throw new NfoParseError(NfoError.READ, 'invalid cover dimensions');
        }
        const longest: number = Math.max(size.width, size.height);
        if (longest > MAX_COVER_SIDE || size.width * size.height > MAX_COVER_PIXELS) {
          throw new NfoParseError(NfoError.DIMENSIONS, 'cover exceeds pixel limit');
        }
        const scale: number = Math.min(1, COVER_CHECK_SIDE / longest);
        const options: image.DecodingOptions = {
          desiredSize: {
            width: Math.max(1, Math.round(size.width * scale)),
            height: Math.max(1, Math.round(size.height * scale))
          }
        };
        const decoded: image.PixelMap = await source.createPixelMap(options);
        await decoded.release();
      } finally {
        await source.release();
      }
    } finally {
      await fs.close(file);
    }
  }

  private async removeIfExists(path: string): Promise<void> {
    try {
      const exists: boolean = await fs.access(path);
      if (exists) {
        await fs.unlink(path);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'cover cleanup skipped');
    }
  }
}
