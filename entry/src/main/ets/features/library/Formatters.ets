import { MediaEntry, MediaType } from '../../data/LibraryRepository';
import { SortMode } from '../../data/SettingsRepository';

const VIDEO_EXTENSIONS: string[] = ['mp4', 'mkv', 'mov', 'ts', 'm4v', 'webm', 'avi', 'flv', 'wmv', 'mpg', 'mpeg'];
const AUDIO_EXTENSIONS: string[] = ['mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'ape', 'wma'];
const SUBTITLE_EXTENSIONS: string[] = ['srt', 'ass', 'ssa', 'vtt', 'smi', 'sub', 'ttml'];

export function extensionOf(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return '';
  }
  return fileName.substring(dot + 1).toLowerCase();
}

export function stripExtension(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot <= 0) {
    return fileName;
  }
  return fileName.substring(0, dot);
}

export function mediaTypeFromName(fileName: string): string {
  const ext: string = extensionOf(fileName);
  if (VIDEO_EXTENSIONS.indexOf(ext) >= 0) {
    return MediaType.VIDEO;
  }
  if (AUDIO_EXTENSIONS.indexOf(ext) >= 0) {
    return MediaType.AUDIO;
  }
  if (SUBTITLE_EXTENSIONS.indexOf(ext) >= 0) {
    return MediaType.SUBTITLE;
  }
  return MediaType.OTHER;
}

export function isSupportedMediaFile(fileName: string): boolean {
  const type: string = mediaTypeFromName(fileName);
  return type === MediaType.VIDEO || type === MediaType.AUDIO || type === MediaType.SUBTITLE;
}

export function isPlayable(entry: MediaEntry): boolean {
  return entry.mediaType === MediaType.VIDEO || entry.mediaType === MediaType.AUDIO;
}

export function formatDuration(durationMs: number): string {
  if (durationMs <= 0) {
    return '--:--';
  }
  const totalSeconds: number = Math.floor(durationMs / 1000);
  const seconds: number = totalSeconds % 60;
  const minutes: number = Math.floor(totalSeconds / 60) % 60;
  const hours: number = Math.floor(totalSeconds / 3600);
  const secondText: string = seconds < 10 ? '0' + seconds : '' + seconds;
  if (hours > 0) {
    const minuteText: string = minutes < 10 ? '0' + minutes : '' + minutes;
    return hours + ':' + minuteText + ':' + secondText;
  }
  return minutes + ':' + secondText;
}

export function formatSize(size: number): string {
  if (size <= 0) {
    return '-';
  }
  if (size < 1024) {
    return size + ' B';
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
  if (timestamp <= 0) {
    return '-';
  }
  const date: Date = new Date(timestamp);
  const year: number = date.getFullYear();
  const month: number = date.getMonth() + 1;
  const day: number = date.getDate();
  const monthText: string = month < 10 ? '0' + month : '' + month;
  const dayText: string = day < 10 ? '0' + day : '' + day;
  return year + '-' + monthText + '-' + dayText;
}

export function progressRatio(entry: MediaEntry): number {
  if (entry.durationMs <= 0) {
    return 0;
  }
  return Math.max(0, Math.min(1, entry.positionMs / entry.durationMs));
}

export function matchesQuery(entry: MediaEntry, query: string): boolean {
  const clean: string = query.trim().toLowerCase();
  if (clean.length === 0) {
    return true;
  }
  return entry.title.toLowerCase().indexOf(clean) >= 0 ||
    entry.fileName.toLowerCase().indexOf(clean) >= 0;
}

export function isContinueWatching(entry: MediaEntry): boolean {
  return isPlayable(entry) && !entry.missing && !entry.completed &&
    entry.positionMs >= 30000 && entry.durationMs > 0 &&
    entry.positionMs < entry.durationMs * 0.95;
}

export function sortEntries(entries: MediaEntry[], mode: string): MediaEntry[] {
  const result: MediaEntry[] = entries.slice();
  if (mode === SortMode.NAME) {
    result.sort((a: MediaEntry, b: MediaEntry): number => {
      return a.title.toLowerCase().localeCompare(b.title.toLowerCase());
    });
  } else if (mode === SortMode.DURATION) {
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
  const result: MediaEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    const entry: MediaEntry = entries[i];
    if (mode === 1) {
      if (entry.lastPlayed > 0) {
        result.push(entry);
      }
    } else if (mode === 2) {
      if (isContinueWatching(entry)) {
        result.push(entry);
      }
    } else if (mode === 3) {
      if (entry.favorite) {
        result.push(entry);
      }
    } else {
      result.push(entry);
    }
  }
  return result;
}

export function sanitizeBaseName(name: string): string {
  let clean: string = name;
  const forbidden: string[] = ['\\', '/', ':', '*', '?', '"', '<', '>', '|'];
  for (let i = 0; i < forbidden.length; i++) {
    clean = clean.split(forbidden[i]).join('_');
  }
  clean = clean.trim();
  if (clean.length === 0) {
    clean = 'media';
  }
  if (clean.length > 96) {
    const ext: string = extensionOf(clean);
    const base: string = stripExtension(clean).substring(0, 80);
    clean = ext.length > 0 ? base + '.' + ext : base;
  }
  return clean;
}

export function nowMonthFolder(): string {
  const date: Date = new Date();
  const month: number = date.getMonth() + 1;
  const monthText: string = month < 10 ? '0' + month : '' + month;
  return date.getFullYear() + '-' + monthText;
}
