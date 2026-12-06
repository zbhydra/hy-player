/**
 * Shared player contracts for Engine A (W2-F1).
 *
 * Scope: source specs (rawfile / URL + headers / fd), in-memory media items,
 * application player state, track/error/snapshot models and the command/event
 * vocabulary used by F2-F5. No UI, no persistence, no network protocol
 * adapters (WebDAV/SMB are out of scope for F1).
 */

import { EmbeddedSubtitleSnapshot } from './EmbeddedSubtitleState';

export enum PlayerState {
  IDLE = 'idle',
  PREPARING = 'preparing',
  READY = 'ready',
  PLAYING = 'playing',
  PAUSED = 'paused',
  BUFFERING = 'buffering',
  SEEKING = 'seeking',
  ENDED = 'ended',
  ERROR = 'error',
  RELEASING = 'releasing',
  RELEASED = 'released'
}

export enum MediaKind {
  RAWFILE = 'rawfile',
  URL = 'url',
  FD = 'fd'
}

export enum StreamHint {
  AUTO = 'auto',
  PROGRESSIVE = 'progressive',
  HLS = 'hls',
  HTTP_FLV_LIVE = 'http-flv-live'
}

/** The source selector retains this grant for the explicitly approved HTTPS root. */
export interface CheckedHlsAuthorization {
  readonly rootUrl: string;
  readonly networkEpoch: number;
  isCurrent(): boolean;
  onRetired(listener: () => void): () => void;
  retire?(): void;
}

/** Removes query/fragment so tokens and signed parameters never reach logs/resume keys. */
export function sanitizeUrlForLog(url: string): string {
  let clean: string = url;
  const query: number = clean.indexOf('?');
  if (query >= 0) {
    clean = clean.substring(0, query);
  }
  const fragment: number = clean.indexOf('#');
  if (fragment >= 0) {
    clean = clean.substring(0, fragment);
  }
  return clean;
}

/**
 * Immutable-by-convention source description. M1 only supports:
 * - rawfile: packaged asset resolved through resourceManager.getRawFd
 * - url: http/https progressive or HLS, optional headers
 * - fd: caller-owned file descriptor (probe / future picker)
 */
export class MediaSpec {
  kind: MediaKind;
  rawfileName: string = '';
  url: string = '';
  headers: Record<string, string> | undefined = undefined;
  fd: number = -1;
  offset: number = 0;
  length: number = 0;
  title: string = '';
  /** Original file name (with extension) for container inference; optional. */
  fileName: string = '';
  stableKey: string = '';
  streamHint: StreamHint = StreamHint.AUTO;
  readonly checkedHls: CheckedHlsAuthorization | undefined;

  constructor(kind: MediaKind, checkedHls?: CheckedHlsAuthorization) {
    this.kind = kind;
    this.checkedHls = checkedHls;
  }

  static rawfile(rawfileName: string, title: string = '', streamHint: StreamHint = StreamHint.AUTO): MediaSpec {
    const spec: MediaSpec = new MediaSpec(MediaKind.RAWFILE);
    spec.rawfileName = rawfileName;
    spec.title = title.length > 0 ? title : rawfileName;
    spec.streamHint = streamHint;
    return spec;
  }

  static url(url: string, title: string = '', headers: Record<string, string> | undefined = undefined,
    streamHint: StreamHint = StreamHint.AUTO): MediaSpec {
    const spec: MediaSpec = new MediaSpec(MediaKind.URL);
    spec.url = url;
    spec.headers = headers;
    spec.title = title.length > 0 ? title : sanitizeUrlForLog(url);
    spec.streamHint = streamHint;
    return spec;
  }

  static checkedHlsVod(authorization: CheckedHlsAuthorization, title: string = ''): MediaSpec {
    const spec: MediaSpec = new MediaSpec(MediaKind.URL, authorization);
    spec.url = authorization.rootUrl;
    spec.streamHint = StreamHint.HLS;
    spec.title = title;
    return spec;
  }

  static fd(fd: number, offset: number, length: number, title: string = ''): MediaSpec {
    const spec: MediaSpec = new MediaSpec(MediaKind.FD);
    spec.fd = fd;
    spec.offset = offset;
    spec.length = length;
    spec.title = title;
    return spec;
  }

  hasHeaders(): boolean {
    const headers: Record<string, string> | undefined = this.headers;
    if (headers === undefined) {
      return false;
    }
    return Object.keys(headers).length > 0;
  }

  isHls(): boolean {
    if (this.streamHint === StreamHint.HLS) {
      return true;
    }
    if (this.streamHint !== StreamHint.AUTO) {
      return false;
    }
    const lower: string = this.url.toLowerCase();
    return lower.indexOf('.m3u8') >= 0;
  }

  isLive(): boolean {
    return this.kind === MediaKind.URL && this.streamHint === StreamHint.HTTP_FLV_LIVE;
  }

  isDash(): boolean {
    return this.kind === MediaKind.URL && !this.isLive() && this.streamHint !== StreamHint.HLS &&
      this.url.split(/[?#]/)[0].toLowerCase().endsWith('.mpd');
  }

  /** Stable, non-secret identity used for in-memory resume positions. */
  key(): string {
    if (this.stableKey.length > 0) {
      return this.stableKey;
    }
    if (this.kind === MediaKind.RAWFILE) {
      return 'rawfile:' + this.rawfileName;
    }
    if (this.kind === MediaKind.FD) {
      return 'fd:' + this.fd + ':' + this.offset + ':' + this.length;
    }
    return 'url:' + sanitizeUrlForLog(this.url);
  }

  logLabel(): string {
    if (this.isLive()) {
      return StreamHint.HTTP_FLV_LIVE;
    }
    return this.kind === MediaKind.URL && this.isHls() ? 'hls' : this.kind;
  }
}

/** In-memory queue item. Persistence (history/favorites) belongs to F4. */
export class MediaItem {
  id: string;
  title: string;
  spec: MediaSpec;
  startPositionMs: number = 0;

  constructor(id: string, title: string, spec: MediaSpec, startPositionMs: number = 0) {
    this.id = id.length > 0 ? id : spec.key();
    this.title = title.length > 0 ? title : spec.title;
    this.spec = spec;
    this.startPositionMs = startPositionMs;
  }
}

export enum TrackKind {
  AUDIO = 'audio',
  VIDEO = 'video',
  SUBTITLE = 'subtitle',
  UNKNOWN = 'unknown'
}

export class TrackInfo {
  index: number = -1;
  kind: TrackKind = TrackKind.UNKNOWN;
  kindCode: number = -1;
  mime: string = '';
  language: string = '';
  name: string = '';
  width: number = -1;
  height: number = -1;
  selected: boolean = false;
  /** F10a media-info/frame-step fields; -1 means the source did not expose it. */
  bitrate: number = -1;
  frameRate: number = -1;
  sampleRate: number = -1;
  channelCount: number = -1;
  sampleDepth: number = -1;
  hdrType: number = -1;
  originalWidth: number = -1;
  originalHeight: number = -1;

  summary(): string {
    let text: string = '#' + this.index + ' ' + this.kind;
    if (this.mime.length > 0) {
      text += ' ' + this.mime;
    }
    if (this.kind === TrackKind.VIDEO && this.width > 0 && this.height > 0) {
      text += ' ' + this.width + 'x' + this.height;
    }
    if (this.language.length > 0 && this.language !== '-') {
      text += ' lang=' + this.language;
    }
    if (this.selected) {
      text += ' *';
    }
    return text;
  }
}

export enum ErrorCategory {
  RETRY = 'RETRY',
  FALLBACK = 'FALLBACK',
  USER_ACTION = 'USER_ACTION',
  FATAL = 'FATAL'
}

export enum PlayerErrorStage {
  OPEN = 'open',
  PREPARE = 'prepare',
  PLAY = 'play',
  PAUSE = 'pause',
  SEEK = 'seek',
  TRACK = 'track',
  SUBTITLE = 'subtitle',
  SURFACE = 'surface',
  RELEASE = 'release',
  UNKNOWN = 'unknown'
}

export class PlaybackError {
  code: number = 0;
  category: ErrorCategory = ErrorCategory.FATAL;
  retryable: boolean = false;
  engine: string = 'A';
  stage: PlayerErrorStage = PlayerErrorStage.UNKNOWN;
  userMessageKey: string = 'player.error.unknown';
  friendlyText: string = '播放失败';
  message: string = '';
  causeChain: string[] = [];

  constructor(code: number, stage: PlayerErrorStage, message: string) {
    this.code = code;
    this.stage = stage;
    this.message = message;
    if (message.length > 0) {
      this.causeChain.push(message);
    }
  }
}

/**
 * Error classification follows ARCHITECTURE §7.9 / research 01 §4.5.
 * A trusted surface stage can recover a lease or binding failure reported as 401.
 * Shared diagnostics carry the stage and code because SDK text can contain a URL or path.
 */
export function classifyPlaybackError(code: number, stage: PlayerErrorStage, _message: string): PlaybackError {
  const error: PlaybackError = new PlaybackError(code, stage, 'stage=' + stage + ' code=' + code);
  if (code === 201) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.permission';
    error.friendlyText = '没有访问权限';
  } else if (code === 401 && stage !== PlayerErrorStage.SURFACE) {
    error.category = ErrorCategory.FATAL;
    error.userMessageKey = 'player.error.badParameter';
    error.friendlyText = '播放器内部参数错误';
  } else if (code === 801 || code === 5410003 || code === 5410004) {
    error.category = ErrorCategory.FALLBACK;
    error.userMessageKey = 'player.error.unsupported';
    error.friendlyText = '设备不支持该播放能力';
  } else if (code === 5400101) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.memory';
    error.friendlyText = '内存不足，请重试';
  } else if (code === 5400102) {
    error.category = ErrorCategory.FATAL;
    error.userMessageKey = 'player.error.state';
    error.friendlyText = '播放器状态不允许该操作';
  } else if (code === 5400103) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.io';
    error.friendlyText = '读取媒体失败（文件或网络）';
  } else if (code === 5400104) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.timeout';
    error.friendlyText = '连接超时';
  } else if (code === 5400105) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.service';
    error.friendlyText = '播放服务异常';
  } else if (code === 5400106) {
    error.category = ErrorCategory.FALLBACK;
    error.userMessageKey = 'player.error.format';
    error.friendlyText = '不支持该媒体格式';
  } else if (code === 5400107) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.audioInterrupt';
    error.friendlyText = '音频被其他应用占用';
  } else if (code === 5400108) {
    error.category = ErrorCategory.FATAL;
    error.userMessageKey = 'player.error.badParameter';
    error.friendlyText = '播放参数非法';
  } else if (code === 5410002) {
    error.category = ErrorCategory.FALLBACK;
    error.userMessageKey = 'player.error.seekMode';
    error.friendlyText = '当前片源不支持连续拖动定位';
  } else if (code === 5410005 || code === 5410006) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.retryLater';
    error.friendlyText = '流已变化，请稍后重试';
  } else if (code === 5411001) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.dns';
    error.friendlyText = '找不到服务器';
  } else if (code === 5411002 || code === 5411003 || code === 5411004) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.network';
    error.friendlyText = '网络异常';
  } else if (code === 5411005) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.networkPermission';
    error.friendlyText = '没有网络权限';
  } else if (code === 5411006) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.serverRejected';
    error.friendlyText = '服务器拒绝了请求';
  } else if (code === 404 || code === 5411007) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.notFound';
    error.friendlyText = '媒体资源不存在（404）';
  } else if (code === 5411008 || code === 5411009 || code === 5411010) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.certificate';
    error.friendlyText = '安全连接失败';
  } else if (code === 5411011) {
    error.category = ErrorCategory.FALLBACK;
    error.userMessageKey = 'player.error.requestUnsupported';
    error.friendlyText = '服务器不支持该请求';
  } else if (code === 5411012) {
    error.category = ErrorCategory.USER_ACTION;
    error.userMessageKey = 'player.error.cleartext';
    error.friendlyText = '需要 HTTPS 连接';
  } else if (stage === PlayerErrorStage.SURFACE) {
    error.category = ErrorCategory.RETRY;
    error.retryable = true;
    error.userMessageKey = 'player.error.surface';
    error.friendlyText = '画面表面已失效，正在恢复';
  } else {
    error.category = ErrorCategory.FATAL;
    error.userMessageKey = 'player.error.unknown';
    error.friendlyText = '播放失败（' + code + '）';
  }
  return error;
}

export class PlaybackSnapshot {
  state: PlayerState = PlayerState.IDLE;
  avState: string = 'none';
  itemId: string = '';
  title: string = '';
  sourceLabel: string = 'none';
  live: boolean = false;
  positionMs: number = 0;
  /** The target while a seek or a resume start is pending, otherwise positionMs. For display only. */
  displayPositionMs: number = 0;
  durationMs: number = -1;
  bufferedPercent: number = -1;
  speed: number = 1;
  videoWidth: number = 0;
  videoHeight: number = 0;
  firstFrameRendered: boolean = false;
  surfaceBound: boolean = false;
  surfaceLost: boolean = false;
  surfaceEpoch: number = 0;
  surfaceLeaseId: string = '';
  tracks: TrackInfo[] = [];
  embeddedSubtitle: EmbeddedSubtitleSnapshot = new EmbeddedSubtitleSnapshot();
  error: PlaybackError | undefined = undefined;
  audioInterrupt: string = 'none';
  buffering: boolean = false;
  seekInFlight: boolean = false;
  userPaused: boolean = false;
  queueIndex: number = -1;
  queueLength: number = 0;

  trackSummary(): string {
    if (this.tracks.length === 0) {
      return '-';
    }
    const parts: string[] = [];
    for (let i = 0; i < this.tracks.length; i++) {
      parts.push(this.tracks[i].summary());
    }
    return parts.join(' | ');
  }
}

export enum SubtitleKind {
  FD = 'fd',
  URL = 'url'
}

/** External subtitle descriptor; parsing/rendering belongs to F3. */
export class SubtitleSpec {
  kind: SubtitleKind;
  fd: number = -1;
  offset: number = 0;
  length: number = 0;
  url: string = '';
  label: string = '';

  constructor(kind: SubtitleKind) {
    this.kind = kind;
  }

  static fromFd(fd: number, offset: number, length: number, label: string = ''): SubtitleSpec {
    const spec: SubtitleSpec = new SubtitleSpec(SubtitleKind.FD);
    spec.fd = fd;
    spec.offset = offset;
    spec.length = length;
    spec.label = label;
    return spec;
  }

  static fromUrl(url: string, label: string = ''): SubtitleSpec {
    const spec: SubtitleSpec = new SubtitleSpec(SubtitleKind.URL);
    spec.url = url;
    spec.label = label.length > 0 ? label : sanitizeUrlForLog(url);
    return spec;
  }
}

export class OpenOptions {
  autoPlay: boolean = true;
  startPositionMs: number = 0;
  subtitle: SubtitleSpec | undefined = undefined;

  constructor(autoPlay: boolean = true, startPositionMs: number = 0, subtitle?: SubtitleSpec) {
    this.autoPlay = autoPlay;
    this.startPositionMs = startPositionMs;
    this.subtitle = subtitle;
  }
}

export enum PlayerCommandKind {
  OPEN = 'open',
  PLAY = 'play',
  PAUSE = 'pause',
  SEEK = 'seek',
  SET_SPEED = 'setSpeed',
  SELECT_TRACK = 'selectTrack',
  ADD_SUBTITLE = 'addSubtitle',
  STOP = 'stop',
  RESET = 'reset',
  RELEASE = 'release',
  RECOVER_SURFACE = 'recoverSurface'
}

/** Serialized command envelope; F2/F6 remote/AVSession paths reuse the whitelist. */
export class PlayerCommand {
  kind: PlayerCommandKind;
  seq: number = 0;
  reason: string = '';
  item: MediaItem | undefined = undefined;
  positionMs: number = 0;
  rate: number = 1;
  trackIndex: number = -1;
  subtitle: SubtitleSpec | undefined = undefined;

  constructor(kind: PlayerCommandKind, reason: string = '') {
    this.kind = kind;
    this.reason = reason;
  }

  static open(item: MediaItem, reason: string = 'open'): PlayerCommand {
    const command: PlayerCommand = new PlayerCommand(PlayerCommandKind.OPEN, reason);
    command.item = item;
    return command;
  }

  static seek(positionMs: number, reason: string = 'seek'): PlayerCommand {
    const command: PlayerCommand = new PlayerCommand(PlayerCommandKind.SEEK, reason);
    command.positionMs = positionMs;
    return command;
  }

  static setSpeed(rate: number, reason: string = 'speed'): PlayerCommand {
    const command: PlayerCommand = new PlayerCommand(PlayerCommandKind.SET_SPEED, reason);
    command.rate = rate;
    return command;
  }

  static selectTrack(trackIndex: number, reason: string = 'track'): PlayerCommand {
    const command: PlayerCommand = new PlayerCommand(PlayerCommandKind.SELECT_TRACK, reason);
    command.trackIndex = trackIndex;
    return command;
  }
}

export enum PlayerEventKind {
  STATE = 'state',
  TIME = 'time',
  ERROR = 'error',
  FIRST_FRAME = 'firstFrame',
  TRACKS = 'tracks',
  SUBTITLE = 'subtitle',
  SURFACE = 'surface',
  BUFFERING = 'buffering',
  AUDIO_INTERRUPT = 'audioInterrupt',
  SPEED = 'speed',
  VIDEO_SIZE = 'videoSize',
  ENDED = 'ended'
}

export interface PlayerEvent {
  kind: PlayerEventKind;
  snapshot: PlaybackSnapshot;
  message: string;
  error: PlaybackError | undefined;
  trackIndex: number;
}

export type PlayerEventListener = (event: PlayerEvent) => void;

/** SurfaceLease token shared with the engine (leaseId + monotonic epoch). */
export interface SurfaceBinding {
  leaseId: string;
  surfaceId: string;
  epoch: number;
}
