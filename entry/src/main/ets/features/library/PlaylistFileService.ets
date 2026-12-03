/**
 * L-13 M3U/M3U8/PLS import and export.
 *
 * Preview keeps ordered library matches and HTTPS links, plus relative paths
 * for folder selection. File export uses the basenames of local copies.
 */

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { parsePlaylistUrl, PlaylistLinkDraft, PlaylistUrl, playlistUrlFitsStorage } from '../../core/player/PlaylistUrl';
import { canUseInPlaylistFile, LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { mediaTypeFromName } from './Formatters';
import { playlistRelativePath } from './PlaylistMediaFolder';
import { playlistDocumentRelativePath } from './PlaylistMediaFiles';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlaylistFile';
const MAX_BYTES: number = 2 * 1024 * 1024;
const MAX_ENTRIES: number = 10000;
const EXPORT_PROBE_BATCH: number = 16;
const SUFFIXES: string[] = ['.m3u', '.m3u8', '.pls'];

export class PlaylistImportResult {
  name: string = '';
  sourceUri: string = '';
  entries: MediaEntry[] = [];
  links: PlaylistLinkDraft[] = [];
  relativePaths: string[] = [];
  libraryIdsByPath: Map<string, string> = new Map<string, string>();
  relativeDuplicates: number = 0;
  total: number = 0;
  missing: number = 0;
  network: number = 0;
  insecure: number = 0;
  oversizedLinks: number = 0;
  rejected: number = 0;
  duplicates: number = 0;
}

export class PlaylistFailure extends Error {
  readonly key: string;

  constructor(key: string) {
    super(key);
    this.key = key;
  }
}

function basename(source: string): string {
  const slash: number = Math.max(source.lastIndexOf('/'), source.lastIndexOf('\\'));
  return (slash >= 0 ? source.substring(slash + 1) : source).trim();
}

function hasNonFileScheme(source: string): boolean {
  return !source.toLowerCase().startsWith('file://') && /^[a-z][a-z0-9+.-]*:/i.test(source);
}

function isUnsafePath(source: string): boolean {
  let decoded: string = source;
  try {
    decoded = decodeURIComponent(source);
  } catch (err) {
    decoded = source;
  }
  if (decoded.startsWith('/') || decoded.startsWith('\\')) {
    return true;
  }
  if (decoded.length > 1 && decoded.charAt(1) === ':') {
    return true;
  }
  const parts: string[] = decoded.split(/[\\/]+/);
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '..') {
      return true;
    }
  }
  return false;
}

function stripFileScheme(source: string): string {
  if (source.toLowerCase().startsWith('file://')) {
    try {
      return decodeURIComponent(source.substring(7));
    } catch (err) {
      return source.substring(7);
    }
  }
  return source;
}

function hasRemoteFileAuthority(source: string): boolean {
  if (!source.toLowerCase().startsWith('file://')) {
    return false;
  }
  const rest: string = source.substring(7);
  return !rest.startsWith('/');
}

function firstLineIsPls(text: string): boolean {
  const lines: string[] = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].trim();
    if (line.length === 0) {
      continue;
    }
    return line.toLowerCase() === '[playlist]';
  }
  return false;
}

export class PlaylistFileService {
  private static instanceValue: PlaylistFileService | undefined = undefined;

  static instance(): PlaylistFileService {
    if (PlaylistFileService.instanceValue === undefined) {
      PlaylistFileService.instanceValue = new PlaylistFileService();
    }
    return PlaylistFileService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();

  async pickAndParse(context: common.UIAbilityContext): Promise<PlaylistImportResult | undefined> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.fileSuffixFilters = ['播放列表|.m3u,.m3u8,.pls'];
    let uris: string[] = [];
    try {
      uris = await documentPicker.select(options);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist picker failed code=%{public}d', e.code);
      throw new PlaylistFailure('picker');
    }
    if (uris.length === 0) {
      return undefined;
    }
    let name: string = basename(uris[0]);
    try {
      name = decodeURIComponent(name);
    } catch (err) {
      // Keep the picker name if it contains a literal percent sign.
    }
    const text: string = await this.readText(uris[0]);
    const lower: string = name.toLowerCase();
    const formatted: string[] = lower.endsWith('.pls') || firstLineIsPls(text) ?
      this.parsePls(text) : this.parseM3u(text);
    return this.match(name, formatted, uris[0]);
  }

  private async readText(uri: string): Promise<string> {
    let file: fs.File | undefined = undefined;
    let bytes: Uint8Array = new Uint8Array(0);
    try {
      file = await fs.open(uri, fs.OpenMode.READ_ONLY);
      const stat: fs.Stat = await fs.stat(file.fd);
      if (stat.size > MAX_BYTES) {
        throw new PlaylistFailure('size');
      }
      const collected: Uint8Array = new Uint8Array(stat.size);
      let total: number = 0;
      while (total < stat.size) {
        const chunk: ArrayBuffer = new ArrayBuffer(stat.size - total);
        const read: number = await fs.read(file.fd, chunk,
          { offset: total, length: stat.size - total });
        if (read <= 0) {
          break;
        }
        collected.set(new Uint8Array(chunk).subarray(0, read), total);
        total += read;
      }
      if (total !== stat.size) {
        throw new PlaylistFailure('read');
      }
      bytes = collected;
    } catch (err) {
      if (err instanceof PlaylistFailure) {
        throw err;
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist read failed code=%{public}d', e.code);
      throw new PlaylistFailure('read');
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'playlist close failed');
        }
      }
    }
    return this.decodeText(bytes);
  }

  private decodeText(bytes: Uint8Array): string {
    let offset: number = 0;
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      offset = 3;
    }
    const body: Uint8Array = bytes.subarray(offset);
    try {
      const strict: util.TextDecoder = util.TextDecoder.create('utf-8', {
        fatal: true,
        ignoreBOM: true
      });
      return strict.decodeToString(body);
    } catch (err) {
      // Legacy M3U files are frequently GBK/GB18030.
    }
    try {
      const gbk: util.TextDecoder = util.TextDecoder.create('gbk', {
        fatal: true,
        ignoreBOM: true
      });
      return gbk.decodeToString(body);
    } catch (err) {
      throw new PlaylistFailure('encoding');
    }
  }

  private parseM3u(text: string): string[] {
    const items: string[] = [];
    const lines: string[] = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      if (line.startsWith('#')) {
        continue;
      }
      if (items.length >= MAX_ENTRIES) {
        throw new PlaylistFailure('size');
      }
      items.push(line);
    }
    return items;
  }

  private parsePls(text: string): string[] {
    const files: Map<number, string> = new Map<number, string>();
    const lines: string[] = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      const eq: number = line.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      const key: string = line.substring(0, eq).trim().toLowerCase();
      const value: string = line.substring(eq + 1).trim();
      if (/^file[0-9]+$/.test(key)) {
        const index: number = Number(key.substring(4));
        if (Number.isSafeInteger(index) && index > 0) {
          files.set(index, value);
        }
      }
    }
    const indexes: number[] = Array.from(files.keys());
    indexes.sort((a: number, b: number): number => a - b);
    const items: string[] = [];
    for (let i = 0; i < indexes.length; i++) {
      if (items.length >= MAX_ENTRIES) {
        throw new PlaylistFailure('size');
      }
      const index: number = indexes[i];
      items.push(files.get(index) as string);
    }
    return items;
  }

  private match(name: string, items: string[], sourceUri: string = ''): PlaylistImportResult {
    const result: PlaylistImportResult = new PlaylistImportResult();
    result.name = this.playlistNameFromFile(name);
    result.sourceUri = sourceUri;
    result.total = items.length;
    const byName: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const duplicate: Set<string> = new Set<string>();
    const byPath: Map<string, string> = new Map<string, string>();
    const duplicatePaths: Set<string> = new Set<string>();
    const hiddenLinks: Set<string> = new Set<string>();
    const entries: MediaEntry[] = this.repo.items();
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      if (entry.privateItem && entry.playbackAlias.length > 0) {
        hiddenLinks.add(entry.playbackAlias);
      }
      if (!this.repo.canImportPlaylistEntry(entry)) {
        continue;
      }
      const key: string = entry.fileName.toLowerCase();
      if (byName.has(key)) {
        duplicate.add(key);
      } else {
        byName.set(key, entry);
      }
      const relative: string = playlistDocumentRelativePath(sourceUri, entry.sourceUri);
      if (relative.length > 0) {
        if (byPath.has(relative)) {
          duplicatePaths.add(relative);
        } else {
          byPath.set(relative, entry.id);
        }
      }
    }
    const used: Set<string> = new Set<string>();
    const usedLinks: Set<string> = new Set<string>();
    const relativePaths: Set<string> = new Set<string>();
    for (let i = 0; i < items.length; i++) {
      const source: string = items[i];
      const link: PlaylistUrl | undefined = parsePlaylistUrl(source);
      if (link !== undefined) {
        result.network++;
        if (!link.secure) {
          result.insecure++;
        } else if (!playlistUrlFitsStorage(source)) {
          result.oversizedLinks++;
        } else if (hiddenLinks.has(link.alias)) {
          result.missing++;
        } else if (usedLinks.has(link.alias)) {
          result.duplicates++;
        } else {
          usedLinks.add(link.alias);
          const entry: MediaEntry = new MediaEntry();
          entry.id = 'playlist-link:' + i;
          entry.playbackAlias = link.alias;
          entry.title = link.title;
          entry.fileName = link.title;
          entry.mediaType = mediaTypeFromName('media.' + link.extension) === MediaType.AUDIO ?
            MediaType.AUDIO : MediaType.VIDEO;
          result.entries.push(entry);
          result.links.push(new PlaylistLinkDraft(entry.id, source, entry.mediaType === MediaType.AUDIO));
        }
        continue;
      }
      let decodedSource: string = source;
      try {
        decodedSource = decodeURIComponent(source);
      } catch (err) {
        decodedSource = source;
      }
      if (hasNonFileScheme(source) || hasNonFileScheme(decodedSource) || hasRemoteFileAuthority(decodedSource)) {
        result.rejected++;
        continue;
      }
      const path: string = stripFileScheme(decodedSource);
      if (isUnsafePath(path)) {
        result.rejected++;
        continue;
      }
      const relative: string = playlistRelativePath(source);
      if (relative.length > 0) {
        if (relativePaths.has(relative)) {
          result.relativeDuplicates++;
        } else {
          relativePaths.add(relative);
          result.relativePaths.push(relative);
          const libraryId: string | undefined = byPath.get(relative);
          if (libraryId !== undefined && !duplicatePaths.has(relative)) {
            result.libraryIdsByPath.set(relative, libraryId);
          }
        }
      }
      const rawPath: string = stripFileScheme(source);
      let rawName: string = basename(rawPath);
      if (rawName.startsWith('./')) {
        rawName = rawName.substring(2);
      }
      let decodedName: string = basename(path);
      if (decodedName.startsWith('./')) {
        decodedName = decodedName.substring(2);
      }
      if (rawName.length === 0 && decodedName.length === 0) {
        result.rejected++;
        continue;
      }
      const keys: string[] = [];
      if (rawName.length > 0) {
        keys.push(rawName.toLowerCase());
      }
      if (decodedName.length > 0 && keys.indexOf(decodedName.toLowerCase()) < 0) {
        keys.push(decodedName.toLowerCase());
      }
      const matches: MediaEntry[] = [];
      let ambiguous: boolean = false;
      for (let k = 0; k < keys.length; k++) {
        if (duplicate.has(keys[k])) {
          ambiguous = true;
          continue;
        }
        const candidate: MediaEntry | undefined = byName.get(keys[k]);
        if (candidate !== undefined) {
          let already: boolean = false;
          for (let m = 0; m < matches.length; m++) {
            if (matches[m].id === candidate.id) {
              already = true;
              break;
            }
          }
          if (!already) {
            matches.push(candidate);
          }
        }
      }
      if (ambiguous || matches.length > 1) {
        result.missing++;
        continue;
      }
      const entry: MediaEntry | undefined = matches.length === 1 ? matches[0] : undefined;
      if (entry === undefined) {
        result.missing++;
        continue;
      }
      if (used.has(entry.id)) {
        result.duplicates++;
        continue;
      }
      used.add(entry.id);
      result.entries.push(entry);
    }
    return result;
  }

  private playlistNameFromFile(name: string): string {
    let base: string = name;
    const dot: number = base.lastIndexOf('.');
    if (dot > 0) {
      base = base.substring(0, dot);
    }
    base = base.trim();
    if (base.length === 0) {
      base = 'Playlist';
    }
    return base.substring(0, 64);
  }

  buildM3u(playlistName: string, entries: MediaEntry[]): string {
    let text: string = '#EXTM3U\n';
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      const seconds: number = Math.max(0, Math.round(entry.durationMs / 1000));
      text += '#EXTINF:' + seconds.toString() + ',' + this.safeTitle(entry.title) + '\n';
      text += this.safeName(entry.fileName) + '\n';
    }
    return text;
  }

  buildPls(playlistName: string, entries: MediaEntry[]): string {
    let text: string = '[playlist]\n';
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      const n: number = i + 1;
      text += 'File' + n.toString() + '=' + this.safeName(entry.fileName) + '\n';
      text += 'Title' + n.toString() + '=' + this.safeTitle(entry.title) + '\n';
      const seconds: number = Math.max(0, Math.round(entry.durationMs / 1000));
      text += 'Length' + n.toString() + '=' + seconds.toString() + '\n';
    }
    text += 'NumberOfEntries=' + entries.length.toString() + '\n';
    text += 'Version=2\n';
    return text;
  }

  private safeName(name: string): string {
    let out: string = name.replace(/[\r\n]/g, ' ').trim();
    if (out.length === 0) {
      out = 'media';
    }
    if (out.startsWith('#')) {
      out = './' + out;
    }
    return out;
  }

  private safeTitle(title: string): string {
    return title.replace(/[\r\n]/g, ' ').trim();
  }

  private currentExportEntries(expected: MediaEntry[], generation: number, getMemberIds?: () => string[]): MediaEntry[] {
    if (!this.repo.metadataWorkReady() || generation !== this.repo.metadataGeneration()) {
      return [];
    }
    const members: Set<string> | undefined = getMemberIds === undefined ? undefined : new Set<string>(getMemberIds());
    const byId: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    const ids: string[] = [];
    for (const entry of expected) {
      if (canUseInPlaylistFile(entry) && entry.playbackAlias.length === 0 &&
        (members === undefined || members.has(entry.id))) {
        byId.set(entry.id, entry);
        ids.push(entry.id);
      }
    }
    return this.repo.entriesByIds(ids).filter((entry: MediaEntry): boolean => {
      const previous: MediaEntry | undefined = byId.get(entry.id);
      return previous !== undefined && canUseInPlaylistFile(entry) && entry.playbackAlias.length === 0 &&
        entry.sandboxPath === previous.sandboxPath && entry.fingerprint === previous.fingerprint &&
        entry.mtime === previous.mtime && entry.size === previous.size;
    });
  }

  private async probeExportEntries(expected: MediaEntry[], generation: number, getMemberIds?: () => string[]):
    Promise<MediaEntry[]> {
    const candidates: MediaEntry[] = this.currentExportEntries(expected, generation, getMemberIds);
    const available: MediaEntry[] = [];
    for (let from: number = 0; from < candidates.length; from += EXPORT_PROBE_BATCH) {
      if (!this.repo.metadataWorkReady() || generation !== this.repo.metadataGeneration()) {
        return [];
      }
      const batch: MediaEntry[] = candidates.slice(from, from + EXPORT_PROBE_BATCH);
      const probed: boolean[] = await Promise.all(batch.map(async (entry: MediaEntry): Promise<boolean> => {
        try {
          return await fs.access(entry.sandboxPath);
        } catch (err) {
          return false;
        }
      }));
      for (let index: number = 0; index < batch.length; index++) {
        if (probed[index]) {
          available.push(batch[index]);
        }
      }
    }
    return available;
  }

  private encodeExport(playlistName: string, entries: MediaEntry[], format: string): Uint8Array {
    if (entries.length === 0) {
      throw new PlaylistFailure('emptyExport');
    }
    const text: string = format === 'pls' ? this.buildPls(playlistName, entries) : this.buildM3u(playlistName, entries);
    const encoded: Uint8Array = new util.TextEncoder().encodeInto(text);
    if (encoded.byteLength > MAX_BYTES) {
      throw new PlaylistFailure('size');
    }
    return encoded;
  }

  async exportPlaylist(context: common.UIAbilityContext, playlistName: string,
    entries: MediaEntry[], format: string, getMemberIds?: () => string[]): Promise<string | undefined> {
    const ext: string = format === 'pls' ? '.pls' : '.m3u8';
    if (entries.length > MAX_ENTRIES) {
      throw new PlaylistFailure('size');
    }
    const generation: number = this.repo.metadataGeneration();
    const probed: MediaEntry[] = await this.probeExportEntries(entries, generation, getMemberIds);
    const beforePicker: MediaEntry[] = this.currentExportEntries(probed, generation, getMemberIds);
    if (beforePicker.length === 0) {
      throw new PlaylistFailure('emptyExport');
    }
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    const safePlaylist: string = playlistName.replace(/[\\/:*?"<>|]/g, '_').substring(0, 48);
    const fileName: string = 'HyPlayer-' + (safePlaylist.length > 0 ? safePlaylist : 'playlist') + ext;
    options.newFileNames = [fileName];
    options.fileSuffixChoices = [format === 'pls' ? 'PLS|.pls' : 'M3U8|.m3u8'];
    let uris: string[] = [];
    try {
      uris = await documentPicker.save(options);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist save picker failed code=%{public}d', e.code);
      throw new PlaylistFailure('picker');
    }
    if (uris.length === 0) {
      return undefined;
    }
    const available: MediaEntry[] = await this.probeExportEntries(beforePicker, generation, getMemberIds);
    const beforeOpen: MediaEntry[] = this.currentExportEntries(available, generation, getMemberIds);
    // Check the output limit before opening the destination.
    this.encodeExport(playlistName, beforeOpen, format);
    let file: fs.File | undefined = undefined;
    try {
      file = await fs.open(uris[0], fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      const checked: MediaEntry[] = await this.probeExportEntries(beforeOpen, generation, getMemberIds);
      const current: MediaEntry[] = this.currentExportEntries(checked, generation, getMemberIds);
      const payload: Uint8Array = this.encodeExport(playlistName, current, format);
      const buffer: ArrayBuffer = payload.buffer.slice(payload.byteOffset, payload.byteOffset + payload.byteLength);
      fs.truncateSync(file.fd, 0);
      const written: number = await fs.write(file.fd, buffer);
      if (written !== payload.byteLength) {
        throw new PlaylistFailure('write');
      }
      await fs.fsync(file.fd);
    } catch (err) {
      if (err instanceof PlaylistFailure) {
        throw err;
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist write failed code=%{public}d', e.code);
      throw new PlaylistFailure('write');
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'playlist export close failed');
        }
      }
    }
    return fileName;
  }
}
