import { EmbeddedSubtitleSnapshot } from './EmbeddedSubtitleState';

export enum PlayerState {
  IDLE = 'idle', PREPARING = 'preparing', READY = 'ready', PLAYING = 'playing', PAUSED = 'paused',
  BUFFERING = 'buffering', SEEKING = 'seeking', ENDED = 'ended', ERROR = 'error',
  RELEASING = 'releasing', RELEASED = 'released'
}

export enum MediaKind { RAWFILE = 'rawfile', URL = 'url', FD = 'fd' }
export enum StreamHint { AUTO = 'auto', PROGRESSIVE = 'progressive', HLS = 'hls', HTTP_FLV_LIVE = 'http-flv-live' }
export enum TrackKind { AUDIO = 'audio', VIDEO = 'video', SUBTITLE = 'subtitle', UNKNOWN = 'unknown' }
export enum ErrorCategory { RETRY = 'RETRY', FALLBACK = 'FALLBACK', USER_ACTION = 'USER_ACTION', FATAL = 'FATAL' }
export enum SubtitleKind { FD = 'fd', URL = 'url' }

export enum PlayerErrorStage {
  OPEN = 'open', PREPARE = 'prepare', PLAY = 'play', PAUSE = 'pause', SEEK = 'seek',
  TRACK = 'track', SUBTITLE = 'subtitle', SURFACE = 'surface', RELEASE = 'release', UNKNOWN = 'unknown'
}

export enum PlayerCommandKind {
  OPEN = 'open', PLAY = 'play', PAUSE = 'pause', SEEK = 'seek', SET_SPEED = 'setSpeed',
  SELECT_TRACK = 'selectTrack', ADD_SUBTITLE = 'addSubtitle', STOP = 'stop',
  RESET = 'reset', RELEASE = 'release', RECOVER_SURFACE = 'recoverSurface'
}

export enum PlayerEventKind {
  STATE = 'state', TIME = 'time', ERROR = 'error', FIRST_FRAME = 'firstFrame', TRACKS = 'tracks',
  SUBTITLE = 'subtitle', SURFACE = 'surface', BUFFERING = 'buffering', AUDIO_INTERRUPT = 'audioInterrupt',
  SPEED = 'speed', VIDEO_SIZE = 'videoSize', ENDED = 'ended'
}

export function sanitizeUrlForLog(url: string): string {
  let clean: string = url;
  const q: number = clean.indexOf('?');
  if (q >= 0) { clean = clean.substring(0, q); }
  const h: number = clean.indexOf('#');
  return h >= 0 ? clean.substring(0, h) : clean;
}

export class MediaSpec {
  kind: MediaKind;
  rawfileName: string = '';
  url: string = '';
  headers: Record<string, string> | undefined = undefined;
  fd: number = -1;
  offset: number = 0;
  length: number = 0;
  title: string = '';
  fileName: string = '';
  stableKey: string = '';
  streamHint: StreamHint = StreamHint.AUTO;

  constructor(kind: MediaKind) { this.kind = kind; }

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

  static fd(fd: number, offset: number, length: number, title: string = ''): MediaSpec {
    const spec: MediaSpec = new MediaSpec(MediaKind.FD);
    spec.fd = fd; spec.offset = offset; spec.length = length; spec.title = title;
    return spec;
  }

  hasHeaders(): boolean { return this.headers !== undefined && Object.keys(this.headers).length > 0; }

  isHls(): boolean {
    if (this.streamHint === StreamHint.HLS) { return true; }
    return this.streamHint === StreamHint.AUTO && this.url.toLowerCase().indexOf('.m3u8') >= 0;
  }

  isLive(): boolean { return this.kind === MediaKind.URL && this.streamHint === StreamHint.HTTP_FLV_LIVE; }

  isDash(): boolean {
    return this.kind === MediaKind.URL && !this.isLive() && this.streamHint !== StreamHint.HLS &&
      this.url.split(/[?#]/)[0].toLowerCase().endsWith('.mpd');
  }

  key(): string {
    if (this.stableKey.length > 0) { return this.stableKey; }
    if (this.kind === MediaKind.RAWFILE) { return 'rawfile:' + this.rawfileName; }
    if (this.kind === MediaKind.FD) { return 'fd:' + this.fd + ':' + this.offset + ':' + this.length; }
    return 'url:' + sanitizeUrlForLog(this.url);
  }

  logLabel(): string {
    if (this.isLive()) { return StreamHint.HTTP_FLV_LIVE; }
    return this.kind === MediaKind.URL && this.isHls() ? 'hls' : this.kind;
  }
}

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
    if (this.mime.length > 0) { text += ' ' + this.mime; }
    if (this.kind === TrackKind.VIDEO && this.width > 0 && this.height > 0) { text += ' ' + this.width + 'x' + this.height; }
    if (this.language.length > 0 && this.language !== '-') { text += ' lang=' + this.language; }
    return this.selected ? text + ' *' : text;
  }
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
    this.code = code; this.stage = stage; this.message = message;
    if (message.length > 0) { this.causeChain.push(message); }
  }
}

interface ErrorSpec {
  cat: ErrorCategory;
  key: string;
  text: string;
}

const ERROR_SPECS: Map<number, ErrorSpec> = new Map<number, ErrorSpec>([
  [201, { cat: ErrorCategory.USER_ACTION, key: 'player.error.permission', text: '没有访问权限' }],
  [801, { cat: ErrorCategory.FALLBACK, key: 'player.error.unsupported', text: '设备不支持该播放能力' }],
  [5410003, { cat: ErrorCategory.FALLBACK, key: 'player.error.unsupported', text: '设备不支持该播放能力' }],
  [5410004, { cat: ErrorCategory.FALLBACK, key: 'player.error.unsupported', text: '设备不支持该播放能力' }],
  [5400101, { cat: ErrorCategory.RETRY, key: 'player.error.memory', text: '内存不足，请重试' }],
  [5400102, { cat: ErrorCategory.FATAL, key: 'player.error.state', text: '播放器状态不允许该操作' }],
  [5400103, { cat: ErrorCategory.RETRY, key: 'player.error.io', text: '读取媒体失败（文件或网络）' }],
  [5400104, { cat: ErrorCategory.RETRY, key: 'player.error.timeout', text: '连接超时' }],
  [5400105, { cat: ErrorCategory.RETRY, key: 'player.error.service', text: '播放服务异常' }],
  [5400106, { cat: ErrorCategory.FALLBACK, key: 'player.error.format', text: '不支持该媒体格式' }],
  [5400107, { cat: ErrorCategory.USER_ACTION, key: 'player.error.audioInterrupt', text: '音频被其他应用占用' }],
  [5400108, { cat: ErrorCategory.FATAL, key: 'player.error.badParameter', text: '播放参数非法' }],
  [5410002, { cat: ErrorCategory.FALLBACK, key: 'player.error.seekMode', text: '当前片源不支持连续拖动定位' }],
  [5410005, { cat: ErrorCategory.RETRY, key: 'player.error.retryLater', text: '流已变化，请稍后重试' }],
  [5410006, { cat: ErrorCategory.RETRY, key: 'player.error.retryLater', text: '流已变化，请稍后重试' }],
  [5411001, { cat: ErrorCategory.RETRY, key: 'player.error.dns', text: '找不到服务器' }],
  [5411002, { cat: ErrorCategory.RETRY, key: 'player.error.network', text: '网络异常' }],
  [5411003, { cat: ErrorCategory.RETRY, key: 'player.error.network', text: '网络异常' }],
  [5411004, { cat: ErrorCategory.RETRY, key: 'player.error.network', text: '网络异常' }],
  [5411005, { cat: ErrorCategory.USER_ACTION, key: 'player.error.networkPermission', text: '没有网络权限' }],
  [5411006, { cat: ErrorCategory.USER_ACTION, key: 'player.error.serverRejected', text: '服务器拒绝了请求' }],
  [404, { cat: ErrorCategory.USER_ACTION, key: 'player.error.notFound', text: '媒体资源不存在（404）' }],
  [5411007, { cat: ErrorCategory.USER_ACTION, key: 'player.error.notFound', text: '媒体资源不存在（404）' }],
  [5411008, { cat: ErrorCategory.USER_ACTION, key: 'player.error.certificate', text: '安全连接失败' }],
  [5411009, { cat: ErrorCategory.USER_ACTION, key: 'player.error.certificate', text: '安全连接失败' }],
  [5411010, { cat: ErrorCategory.USER_ACTION, key: 'player.error.certificate', text: '安全连接失败' }],
  [5411011, { cat: ErrorCategory.FALLBACK, key: 'player.error.requestUnsupported', text: '服务器不支持该请求' }],
  [5411012, { cat: ErrorCategory.USER_ACTION, key: 'player.error.cleartext', text: '需要 HTTPS 连接' }]
]);

export function classifyPlaybackError(code: number, stage: PlayerErrorStage, _message: string): PlaybackError {
  const error: PlaybackError = new PlaybackError(code, stage, 'stage=' + stage + ' code=' + code);
  if (code === 401 && stage !== PlayerErrorStage.SURFACE) {
    error.category = ErrorCategory.FATAL;
    error.userMessageKey = 'player.error.badParameter';
    error.friendlyText = '播放器内部参数错误';
    return error;
  }
  const spec: ErrorSpec | undefined = ERROR_SPECS.get(code);
  if (spec !== undefined) {
    error.category = spec.cat;
    error.retryable = spec.cat === ErrorCategory.RETRY;
    error.userMessageKey = spec.key;
    error.friendlyText = spec.text;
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
    return this.tracks.length === 0 ? '-' : this.tracks.map((t: TrackInfo): string => t.summary()).join(' | ');
  }
}

export class SubtitleSpec {
  kind: SubtitleKind;
  fd: number = -1;
  offset: number = 0;
  length: number = 0;
  url: string = '';
  label: string = '';

  constructor(kind: SubtitleKind) { this.kind = kind; }

  static fromFd(fd: number, offset: number, length: number, label: string = ''): SubtitleSpec {
    const s: SubtitleSpec = new SubtitleSpec(SubtitleKind.FD);
    s.fd = fd; s.offset = offset; s.length = length; s.label = label;
    return s;
  }

  static fromUrl(url: string, label: string = ''): SubtitleSpec {
    const s: SubtitleSpec = new SubtitleSpec(SubtitleKind.URL);
    s.url = url; s.label = label.length > 0 ? label : sanitizeUrlForLog(url);
    return s;
  }
}

export class OpenOptions {
  autoPlay: boolean;
  startPositionMs: number;
  subtitle: SubtitleSpec | undefined;

  constructor(autoPlay: boolean = true, startPositionMs: number = 0, subtitle?: SubtitleSpec) {
    this.autoPlay = autoPlay; this.startPositionMs = startPositionMs; this.subtitle = subtitle;
  }
}

export class PlayerCommand {
  kind: PlayerCommandKind;
  seq: number = 0;
  reason: string = '';
  item: MediaItem | undefined = undefined;
  positionMs: number = 0;
  rate: number = 1;
  trackIndex: number = -1;
  subtitle: SubtitleSpec | undefined = undefined;

  constructor(kind: PlayerCommandKind, reason: string = '') { this.kind = kind; this.reason = reason; }

  static open(item: MediaItem, reason: string = 'open'): PlayerCommand {
    const c: PlayerCommand = new PlayerCommand(PlayerCommandKind.OPEN, reason); c.item = item; return c;
  }
  static seek(positionMs: number, reason: string = 'seek'): PlayerCommand {
    const c: PlayerCommand = new PlayerCommand(PlayerCommandKind.SEEK, reason); c.positionMs = positionMs; return c;
  }
  static setSpeed(rate: number, reason: string = 'speed'): PlayerCommand {
    const c: PlayerCommand = new PlayerCommand(PlayerCommandKind.SET_SPEED, reason); c.rate = rate; return c;
  }
  static selectTrack(trackIndex: number, reason: string = 'track'): PlayerCommand {
    const c: PlayerCommand = new PlayerCommand(PlayerCommandKind.SELECT_TRACK, reason); c.trackIndex = trackIndex; return c;
  }
}

export interface PlayerEvent {
  kind: PlayerEventKind;
  snapshot: PlaybackSnapshot;
  message: string;
  error: PlaybackError | undefined;
  trackIndex: number;
}

export type PlayerEventListener = (event: PlayerEvent) => void;

export interface SurfaceBinding {
  leaseId: string;
  surfaceId: string;
  epoch: number;
}
