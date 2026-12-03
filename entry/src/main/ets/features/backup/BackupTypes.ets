/**
 * L-20 backup document. Only portable, user-visible state is written here:
 * settings, per-file progress/favorite flags and playlists. Sandbox paths,
 * source URIs, credentials, network tokens, private items, thumbnails and
 * posters are deliberately excluded.
 */

export const BACKUP_SCHEMA_VERSION: number = 1;
export const BACKUP_MAX_BYTES: number = 50 * 1024 * 1024;
export const BACKUP_MAX_ITEMS: number = 10000;
export const BACKUP_MAX_PLAYLISTS: number = 2000;
export const BACKUP_MAX_PLAYLIST_IDS: number = 100000;

export class BackupSettings {
  themeMode: string | undefined = undefined;
  language: string | undefined = undefined;
  defaultSpeed: number | undefined = undefined;
  autoResume: boolean | undefined = undefined;
  continueWatching: boolean | undefined = undefined;
  listView: string | undefined = undefined;
  sortMode: string | undefined = undefined;
  reduceMotion: boolean | undefined = undefined;
}

export class BackupItem {
  /** Stable local id used only to map playlist entries inside this document. */
  id: string = '';
  fingerprint: string = '';
  fileName: string = '';
  title: string = '';
  mediaType: string = '';
  size: number = 0;
  durationMs: number = 0;
  positionMs: number = 0;
  completed: boolean = false;
  favorite: boolean = false;
  lastPlayed: number = 0;
  dateAdded: number = 0;
}

export class BackupPlaylist {
  name: string = '';
  itemIds: string[] = [];
}

export class BackupDocument {
  schemaVersion: number = BACKUP_SCHEMA_VERSION;
  appVersion: string = '';
  exportedAt: number = 0;
  settings: BackupSettings = new BackupSettings();
  items: BackupItem[] = [];
  playlists: BackupPlaylist[] = [];
  /** Reserved for L-14 privacy rules; private entries themselves are never exported. */
  exclusionRules: string[] = [];
}

export class BackupPreview {
  itemCount: number = 0;
  playlistCount: number = 0;
  favoriteCount: number = 0;
}

export class BackupExportResult {
  itemCount: number = 0;
  playlistCount: number = 0;
  bytes: number = 0;
  fileName: string = '';
}

export class BackupApplyResult {
  matched: number = 0;
  skipped: number = 0;
  playlists: number = 0;
  favorites: number = 0;
}

export class BackupFailure extends Error {
  readonly key: string;

  constructor(key: string) {
    super(key);
    this.key = key;
  }
}
