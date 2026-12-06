import { intl } from '@kit.LocalizationKit';
import { MediaEntry, MediaType } from '../../data/LibraryRepository';
import { SortMode } from '../../data/SettingsRepository';

const EXT_MEDIA_TYPE: Map<string, string> = new Map<string, string>([
  ['mp4', MediaType.VIDEO], ['mkv', MediaType.VIDEO], ['mov', MediaType.VIDEO], ['ts', MediaType.VIDEO],
  ['m4v', MediaType.VIDEO], ['webm', MediaType.VIDEO], ['avi', MediaType.VIDEO], ['flv', MediaType.VIDEO],
  ['wmv', MediaType.VIDEO], ['mpg', MediaType.VIDEO], ['mpeg', MediaType.VIDEO],
  ['mp3', MediaType.AUDIO], ['flac', MediaType.AUDIO], ['m4a', MediaType.AUDIO], ['aac', MediaType.AUDIO],
  ['wav', MediaType.AUDIO], ['ogg', MediaType.AUDIO], ['opus', MediaType.AUDIO], ['ape', MediaType.AUDIO],
  ['wma', MediaType.AUDIO],
  ['srt', MediaType.SUBTITLE], ['ass', MediaType.SUBTITLE], ['ssa', MediaType.SUBTITLE],
  ['vtt', MediaType.SUBTITLE], ['smi', MediaType.SUBTITLE], ['sub', MediaType.SUBTITLE],
  ['ttml', MediaType.SUBTITLE]
]);

let cachedNameCollator: intl.Collator | undefined = undefined;
let collatorInitTried: boolean = false;

function nameCollator(): intl.Collator | undefined {
  if (!collatorInitTried) {
    collatorInitTried = true;
    try {
      cachedNameCollator = new intl.Collator('en-US', { sensitivity: 'base' });
    } catch (_err) {
      cachedNameCollator = undefined;
    }
  }
  return cachedNameCollator;
}

const FORBIDDEN_RE: RegExp = /[\\/:*?"<>|\x00-\x1f\x7f]/g;

export function extensionOf(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return '';
  }
  return fileName.substring(dot + 1).toLowerCase();
}

export function stripExtension(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  return dot <= 0 ? fileName : fileName.substring(0, dot);
}

export function mediaTypeFromName(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return MediaType.OTHER;
  }
  const raw: string = fileName.substring(dot + 1);
  const direct: string | undefined = EXT_MEDIA_TYPE.get(raw);
  if (direct !== undefined) {
    return direct;
  }
  return EXT_MEDIA_TYPE.get(raw.toLowerCase()) ?? MediaType.OTHER;
}

export function isSupportedMediaFile(fileName: string): boolean {
  const type: string = mediaTypeFromName(fileName);
  return type === MediaType.VIDEO || type === MediaType.AUDIO || type === MediaType.SUBTITLE;
}

export function isPlayable(entry: MediaEntry): boolean {
  return entry.mediaType === MediaType.VIDEO || entry.mediaType === MediaType.AUDIO;
}

export function formatDuration(durationMs: number): string {
  if (!Number.isFinite(durationMs) || durationMs <= 0) {
    return '--:--';
  }
  const totalSeconds: number = Math.floor(durationMs / 1000);
  const seconds: number = totalSeconds % 60;
  const minutes: number = Math.floor(totalSeconds / 60) % 60;
  const hours: number = Math.floor(totalSeconds / 3600);
  const secondText: string = seconds < 10 ? '0' + seconds : '' + seconds;
  if (hours > 0) {
    return hours + ':' + (minutes < 10 ? '0' + minutes : '' + minutes) + ':' + secondText;
  }
  return minutes + ':' + secondText;
}

export function formatSize(size: number): string {
  if (!Number.isFinite(size) || size <= 0) {
    return '-';
  }
  if (size < 1024) {
    return Math.round(size) + ' B';
  }
  const kb: number = size / 1024;
  if (kb < 1024) {
    return kb.toFixed(kb >= 100 ? 0 : 1) + ' KB';
  }
  const mb: number = kb / 1024;
  if (mb < 1024) {
    return mb.toFixed(mb >= 100 ? 0 : 1) + ' MB';
  }
  return (mb / 1024).toFixed(2) + ' GB';
}

export function formatDate(timestamp: number): string {
  if (!Number.isFinite(timestamp) || timestamp <= 0) {
    return '-';
  }
  const date: Date = new Date(timestamp);
  const year: number = date.getFullYear();
  if (!Number.isFinite(year)) {
    return '-';
  }
  const month: number = date.getMonth() + 1;
  const day: number = date.getDate();
  return year + '-' + (month < 10 ? '0' + month : '' + month) + '-' + (day < 10 ? '0' + day : '' + day);
}

export function progressRatio(entry: MediaEntry): number {
  if (!Number.isFinite(entry.durationMs) || entry.durationMs <= 0 || !Number.isFinite(entry.positionMs)) {
    return 0;
  }
  return Math.max(0, Math.min(1, entry.positionMs / entry.durationMs));
}

export function matchesQuery(entry: MediaEntry, query: string): boolean {
  const clean: string = query.trim().toLowerCase();
  return clean.length === 0 || entry.title.toLowerCase().indexOf(clean) >= 0 ||
    entry.fileName.toLowerCase().indexOf(clean) >= 0;
}

export function isContinueWatching(entry: MediaEntry): boolean {
  return isPlayable(entry) && !entry.missing && !entry.completed &&
    Number.isFinite(entry.positionMs) && Number.isFinite(entry.durationMs) &&
    entry.positionMs >= 30000 && entry.durationMs > 0 && entry.positionMs < entry.durationMs * 0.95;
}

class SortPair {
  readonly entry: MediaEntry;
  readonly key: string;
  constructor(entry: MediaEntry, key: string) {
    this.entry = entry;
    this.key = key;
  }
}

export function sortEntries(entries: MediaEntry[], mode: string): MediaEntry[] {
  if (mode === SortMode.NAME) {
    const pairs: SortPair[] = new Array<SortPair>(entries.length);
    for (let i = 0; i < entries.length; i++) {
      pairs[i] = new SortPair(entries[i], entries[i].title.toLowerCase());
    }
    const collator: intl.Collator | undefined = nameCollator();
    if (collator !== undefined) {
      pairs.sort((a: SortPair, b: SortPair): number => collator.compare(a.key, b.key));
    } else {
      pairs.sort((a: SortPair, b: SortPair): number => (a.key < b.key ? -1 : (a.key > b.key ? 1 : 0)));
    }
    const sorted: MediaEntry[] = new Array<MediaEntry>(pairs.length);
    for (let i = 0; i < pairs.length; i++) {
      sorted[i] = pairs[i].entry;
    }
    return sorted;
  }
  const result: MediaEntry[] = entries.slice();
  if (mode === SortMode.DURATION) {
    result.sort((a: MediaEntry, b: MediaEntry): number => b.durationMs - a.durationMs);
  } else if (mode === SortMode.SIZE) {
    result.sort((a: MediaEntry, b: MediaEntry): number => b.size - a.size);
  } else if (mode === SortMode.LAST_PLAYED) {
    result.sort((a: MediaEntry, b: MediaEntry): number => b.lastPlayed - a.lastPlayed);
  } else {
    result.sort((a: MediaEntry, b: MediaEntry): number => b.dateAdded - a.dateAdded);
  }
  return result;
}

export function filterByMode(entries: MediaEntry[], mode: number): MediaEntry[] {
  if (mode !== 1 && mode !== 2 && mode !== 3) {
    return entries.slice();
  }
  const result: MediaEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    const entry: MediaEntry = entries[i];
    if ((mode === 1 && entry.lastPlayed > 0) ||
      (mode === 2 && isContinueWatching(entry)) ||
      (mode === 3 && entry.favorite)) {
      result.push(entry);
    }
  }
  return result;
}

export function sanitizeBaseName(name: string): string {
  let clean: string = name.replace(FORBIDDEN_RE, '_').trim();
  if (clean.length === 0 || clean === '.' || clean === '..') {
    return 'media';
  }
  if (clean.length > 96) {
    const ext: string = extensionOf(clean);
    if (ext.length > 0 && ext.length <= 16) {
      const base: string = stripExtension(clean).substring(0, 96 - ext.length - 1);
      clean = base.length > 0 ? base + '.' + ext : clean.substring(0, 96);
    } else {
      clean = clean.substring(0, 96);
    }
  }
  if (clean === '.' || clean === '..') {
    return 'media';
  }
  return clean;
}

export function nowMonthFolder(): string {
  const date: Date = new Date();
  const month: number = date.getMonth() + 1;
  return date.getFullYear() + '-' + (month < 10 ? '0' + month : '' + month);
}
