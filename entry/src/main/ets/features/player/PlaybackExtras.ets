import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { MediaKind, MediaSpec, PlaybackSnapshot, TrackInfo, TrackKind } from '../../core/player/PlayerTypes';
import { formatTime } from './PlayerFormat';

const MIN_AB_GAP_MS: number = 500;
const UNKNOWN: string = '未知';
const UNAVAILABLE: string = '不可用';
const UNKNOWN_NO_EXTENSION: string = '未知（文件名无扩展名）';
const CHAPTER_MAX_PAYLOAD_BYTES: number = 16 * 1024 * 1024;
const CHAPTER_MAX_COUNT: number = 1000;
const CHAPTER_PARSE_TIMEOUT_MS: number = 2500;
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

const CONTAINER_MAP: Map<string, string> = new Map<string, string>([
  ['mp4', 'MP4'], ['m4v', 'MP4'], ['mkv', 'MKV'], ['ts', 'MPEG-TS'], ['m2ts', 'MPEG-TS'],
  ['mts', 'MPEG-TS'], ['webm', 'WebM'], ['mov', 'MOV'], ['m3u8', 'HLS'], ['m4a', 'M4A/AAC'],
  ['aac', 'M4A/AAC'], ['mp3', 'MP3'], ['flac', 'FLAC'], ['wav', 'WAV'], ['ogg', 'OGG'], ['opus', 'OGG']
]);

const CODEC_PATTERNS: Array<[string, string]> = [
  ['avc', 'H.264 / AVC'], ['h264', 'H.264 / AVC'], ['hevc', 'H.265 / HEVC'], ['h265', 'H.265 / HEVC'],
  ['av01', 'AV1'], ['av1', 'AV1'], ['vp9', 'VP9'], ['vp8', 'VP8'], ['mp4v', 'MPEG-4'],
  ['mpeg2', 'MPEG-2'], ['mp4a-latm', 'AAC'], ['aac', 'AAC'], ['mpeg', 'MP3'], ['flac', 'FLAC'],
  ['opus', 'Opus'], ['vorbis', 'Vorbis'], ['eac3', 'EAC3'], ['ac3', 'AC3'], ['alac', 'ALAC'],
  ['raw', 'PCM'], ['amr', 'AMR']
];

const MP4_CONTAINERS: Set<string> = new Set<string>([
  'moov', 'udta', 'trak', 'mdia', 'minf', 'stbl', 'edts', 'dinf', 'meta', 'ilst', 'moof', 'traf'
]);

function clampMs(value: number, min: number, max: number): number {
  return Number.isFinite(value) ? Math.max(min, Math.min(max, Math.round(value))) : min;
}

export class AbLoopState {
  static readonly MIN_GAP_MS: number = MIN_AB_GAP_MS;
  aMs: number = -1;
  bMs: number = -1;
  hasA(): boolean { return this.aMs >= 0; }
  hasB(): boolean { return this.aMs >= 0 && this.bMs > this.aMs; }
  isActive(): boolean { return this.hasB(); }
  clear(): void { this.aMs = -1; this.bMs = -1; }

  setA(positionMs: number, durationMs: number): string {
    if (!(durationMs > 0) || !Number.isFinite(durationMs)) { return '当前源没有可定位时长，无法使用 A-B'; }
    const next: number = clampMs(positionMs, 0, durationMs);
    this.aMs = next;
    if (this.bMs >= 0 && this.bMs <= next + MIN_AB_GAP_MS) { this.bMs = -1; }
    return '';
  }

  setB(positionMs: number, durationMs: number): string {
    if (!(durationMs > 0) || !Number.isFinite(durationMs)) { return '当前源没有可定位时长，无法使用 A-B'; }
    if (this.aMs < 0) { return '请先设置 A 点'; }
    const next: number = clampMs(positionMs, 0, durationMs);
    if (next <= this.aMs + MIN_AB_GAP_MS) { return 'B 点需在 A 点之后至少 0.5 秒'; }
    this.bMs = next;
    return '';
  }

  shouldLoop(positionMs: number): boolean {
    return this.isActive() && Number.isFinite(positionMs) && positionMs >= this.bMs;
  }
}

export class FrameStepInfo {
  fps: number = 30;
  stepMs: number = 1000 / 30;
  fromTrack: boolean = false;
  approximate: boolean = true;
  label: string = '';
}

export function frameStepInfo(tracks: TrackInfo[]): FrameStepInfo {
  const info: FrameStepInfo = new FrameStepInfo();
  const vt: TrackInfo | undefined = tracks.find((t: TrackInfo): boolean => t.kind === TrackKind.VIDEO && t.frameRate > 0);
  if (vt !== undefined) { info.fps = vt.frameRate; info.fromTrack = true; }
  info.stepMs = 1000 / info.fps;
  const stepText: string = '≈' + Math.round(info.stepMs) + 'ms';
  info.label = info.fromTrack ? '轨道帧率 ' + formatFps(info.fps) + ' · 每帧 ' + stepText :
    '帧率未知，按 30fps 估算 · 每帧 ' + stepText;
  return info;
}

export function formatFps(fps: number, unknown: string = UNKNOWN): string {
  if (!(fps > 0) || !Number.isFinite(fps)) { return unknown; }
  const r: number = Math.round(fps * 100) / 100;
  return (Math.abs(r - Math.round(r)) < 0.01 ? Math.round(r).toString() : r.toFixed(2)) + ' fps';
}

export function frameNumberAt(positionMs: number, stepMs: number): number {
  return stepMs > 0 && Number.isFinite(stepMs) && Number.isFinite(positionMs) ?
    Math.max(0, Math.round(positionMs / stepMs)) : 0;
}

export class SleepTimerState {
  deadlineUptimeMs: number = -1;
  durationMs: number = 0;
  isActive(): boolean { return this.deadlineUptimeMs >= 0; }
  cancel(): void { this.deadlineUptimeMs = -1; this.durationMs = 0; }

  start(minutes: number, nowUptimeMs: number): boolean {
    if (!(minutes > 0) || !Number.isFinite(minutes) || !Number.isFinite(nowUptimeMs)) { return false; }
    this.durationMs = Math.round(minutes * 60 * 1000);
    this.deadlineUptimeMs = nowUptimeMs + this.durationMs;
    return true;
  }

  remainingMs(nowUptimeMs: number): number {
    return this.isActive() && Number.isFinite(nowUptimeMs) ? Math.max(0, this.deadlineUptimeMs - nowUptimeMs) : -1;
  }
}

export function formatCountdown(ms: number): string {
  if (!(ms >= 0) || !Number.isFinite(ms)) { return '--:--'; }
  const s: number = Math.ceil(ms / 1000);
  const h: number = Math.floor(s / 3600);
  const m: number = Math.floor((s % 3600) / 60);
  const sec: number = s % 60;
  const p = (v: number): string => v < 10 ? '0' + v : '' + v;
  return h > 0 ? h + ':' + p(m) + ':' + p(sec) : m + ':' + p(sec);
}

export class ChapterSupport {
  supported: boolean = false;
  reason: string = '当前源不支持章节（系统播放器未提供章节信息）';
}

export function chapterSupport(spec: MediaSpec | undefined, durationMs: number): ChapterSupport {
  const s: ChapterSupport = new ChapterSupport();
  if (!(durationMs > 0)) { s.reason = '当前源不支持章节（直播或时长未知）'; }
  else if (spec !== undefined && spec.isHls()) { s.reason = '当前源不支持章节（HLS 流未提供章节信息）'; }
  return s;
}

export type MediaInfoTranslator = (name: string, fallback: string, ...args: Array<string | number>) => string;
function defaultMediaInfoText(_name: string, fallback: string, ..._args: Array<string | number>): string { return fallback; }

export class MediaInfoRow {
  label: string;
  value: string;
  constructor(label: string, value: string) { this.label = label; this.value = value; }
}

export class MediaInfoInput {
  snapshot: PlaybackSnapshot;
  spec: MediaSpec | undefined;
  title: string;
  externalSubtitle: string;
  constructor(snapshot: PlaybackSnapshot, spec: MediaSpec | undefined, title: string, externalSubtitle: string) {
    this.snapshot = snapshot; this.spec = spec; this.title = title; this.externalSubtitle = externalSubtitle;
  }
}

function maskLanHost(hostPort: string): string {
  let host: string = hostPort;
  let port: string = '';
  if (hostPort.startsWith('[')) {
    const close: number = hostPort.indexOf(']');
    if (close >= 0) {
      host = hostPort.substring(0, close + 1);
      port = hostPort.substring(close + 1);
      const low: string = host.toLowerCase();
      return (low.indexOf('fe80') >= 0 || low.indexOf('::1') >= 0 || low.startsWith('[fc') || low.startsWith('[fd')) ?
        '[fe80::***]' + port : host + port;
    }
  }
  const colon: number = hostPort.lastIndexOf(':');
  if (colon >= 0) { host = hostPort.substring(0, colon); port = hostPort.substring(colon); }
  const parts: string[] = host.split('.');
  if (parts.length === 4) {
    const a: number = Number(parts[0]);
    const b: number = Number(parts[1]);
    if (Number.isFinite(a) && Number.isFinite(b) &&
      (a === 10 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31) || a === 127 || (a === 169 && b === 254))) {
      host = parts[0] + '.' + parts[1] + '.***.***';
    }
  }
  return host + port;
}

export function sanitizeUrlForDisplay(url: string): string {
  let clean: string = url.split(/[?#]/)[0];
  const schemeIndex: number = clean.indexOf('://');
  if (schemeIndex >= 0) {
    const start: number = schemeIndex + 3;
    const slash: number = clean.indexOf('/', start);
    const end: number = slash >= 0 ? slash : clean.length;
    let authority: string = clean.substring(start, end);
    const at: number = authority.lastIndexOf('@');
    if (at >= 0) { authority = authority.substring(at + 1); }
    clean = clean.substring(0, start) + maskLanHost(authority) + clean.substring(end);
  }
  return clean.length > 96 ? clean.substring(0, 93) + '…' : clean;
}

export function sanitizeTitleForDisplay(title: string): string {
  return title.indexOf('://') >= 0 ? sanitizeUrlForDisplay(title) : title;
}

export function sourceTypeLabel(spec: MediaSpec | undefined, text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) { return text('capability_unknown', UNKNOWN); }
  if (spec.kind === MediaKind.RAWFILE) { return text('player_media_info_source_sample', '内置示例（rawfile）'); }
  if (spec.kind === MediaKind.FD) { return text('player_media_info_source_file', '本地文件'); }
  return spec.isHls() ? text('player_media_info_source_hls', '网络流（HLS）') : text('player_media_info_source_url', '网络地址');
}

export function sanitizedSourcePath(spec: MediaSpec | undefined, title: string,
  text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) { return text('capability_unknown', UNKNOWN); }
  if (spec.kind === MediaKind.RAWFILE) { return 'rawfile/' + spec.rawfileName; }
  if (spec.kind === MediaKind.FD) {
    const label: string = title.length > 0 ? title : (spec.title.length > 0 ? spec.title : text('player_media_info_source_file', '本地文件'));
    return text('player_media_info_path_hidden', label + '（本地文件，路径已隐藏）', label);
  }
  return sanitizeUrlForDisplay(spec.url);
}

function urlPathFileName(url: string): string {
  const clean: string = sanitizeUrlForDisplay(url);
  const scheme: number = clean.indexOf('://');
  const slash: number = clean.indexOf('/', scheme >= 0 ? scheme + 3 : 0);
  if (slash < 0 || slash >= clean.length - 1) { return ''; }
  const path: string = clean.substring(slash + 1);
  return path.substring(path.lastIndexOf('/') + 1);
}

export function containerLabel(spec: MediaSpec | undefined, title: string,
  text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) { return text('capability_unknown', UNKNOWN); }
  if (spec.kind === MediaKind.URL && spec.isHls()) { return text('player_media_info_container_hls', 'HLS（m3u8）'); }
  const candidates: string[] = [
    spec.kind === MediaKind.RAWFILE ? spec.rawfileName : '', spec.fileName, spec.title,
    spec.kind === MediaKind.URL ? urlPathFileName(spec.url) : '', title
  ];
  let sawExtension: boolean = false;
  for (let i = 0; i < candidates.length; i++) {
    const lower: string = candidates[i].toLowerCase();
    const dot: number = lower.lastIndexOf('.');
    if (dot < 0 || dot >= lower.length - 1) { continue; }
    sawExtension = true;
    const label: string | undefined = CONTAINER_MAP.get(lower.substring(dot + 1));
    if (label !== undefined) {
      return label === 'HLS' ? text('player_media_info_container_hls', 'HLS（m3u8）') :
        text('player_media_info_container_inferred', label + '（按文件名推断）', label);
    }
  }
  return sawExtension ? text('capability_unknown', UNKNOWN) : text('player_media_info_no_extension', UNKNOWN_NO_EXTENSION);
}

export function codecLabel(mime: string, unknown: string = UNKNOWN): string {
  if (mime.length === 0 || mime === '-') { return unknown; }
  const lower: string = mime.toLowerCase();
  for (let i = 0; i < CODEC_PATTERNS.length; i++) {
    if (lower.indexOf(CODEC_PATTERNS[i][0]) >= 0) { return CODEC_PATTERNS[i][1]; }
  }
  return mime;
}

export function formatBitrate(bps: number, unknown: string = UNKNOWN): string {
  if (!(bps > 0) || !Number.isFinite(bps)) { return unknown; }
  if (bps >= 1000000) {
    const mbps: number = bps / 1000000;
    return (mbps >= 10 ? mbps.toFixed(1) : mbps.toFixed(2)) + ' Mbps';
  }
  return Math.round(bps / 1000) + ' kbps';
}

export function formatSampleRate(hz: number): string {
  if (!(hz > 0) || !Number.isFinite(hz)) { return UNKNOWN; }
  const r: number = Math.round((hz / 1000) * 10) / 10;
  return (Math.abs(r - Math.round(r)) < 0.01 ? Math.round(r).toString() : r.toFixed(1)) + ' kHz';
}

function codecSummary(tracks: TrackInfo[], unknown: string, text: MediaInfoTranslator): string {
  const parts: string[] = [];
  for (let i = 0; i < tracks.length && i < 3; i++) {
    const label: string = codecLabel(tracks[i].mime, unknown);
    if (parts.indexOf(label) < 0) { parts.push(label); }
  }
  const codecs: string = parts.join(' / ');
  return tracks.length > 3 ? text('player_media_info_track_total', codecs + ' 等 ' + tracks.length + ' 轨', codecs, tracks.length) : codecs;
}

function hdrLabel(track: TrackInfo | undefined, unavailable: string, text: MediaInfoTranslator): string {
  if (track === undefined) { return unavailable; }
  if (track.hdrType === 0) { return text('player_media_info_hdr_reported', 'SDR（系统报告）', 'SDR'); }
  if (track.hdrType === 1) { return text('player_media_info_hdr_reported', 'HDR Vivid（系统报告）', 'HDR Vivid'); }
  if (track.hdrType > 1) { return text('player_media_info_hdr_type', '类型 ' + track.hdrType + '（系统报告）', String(track.hdrType)); }
  return text('player_media_info_hdr_unknown', UNKNOWN + '（系统未暴露）');
}

export function buildMediaInfoRows(input: MediaInfoInput, text: MediaInfoTranslator = defaultMediaInfoText): MediaInfoRow[] {
  const snap: PlaybackSnapshot = input.snapshot;
  const vTracks: TrackInfo[] = snap.tracks.filter((t: TrackInfo): boolean => t.kind === TrackKind.VIDEO);
  const aTracks: TrackInfo[] = snap.tracks.filter((t: TrackInfo): boolean => t.kind === TrackKind.AUDIO);
  const sTracks: TrackInfo[] = snap.tracks.filter((t: TrackInfo): boolean => t.kind === TrackKind.SUBTITLE);
  const vt: TrackInfo | undefined = vTracks[0];
  const at: TrackInfo | undefined = aTracks[0];
  const unknown: string = text('capability_unknown', UNKNOWN);
  const unavailable: string = text('player_media_info_unavailable', UNAVAILABLE);

  let resolution: string = snap.videoWidth > 0 && snap.videoHeight > 0 ? (snap.videoWidth + ' × ' + snap.videoHeight) :
    (vt !== undefined && vt.width > 0 && vt.height > 0 ? (vt.width + ' × ' + vt.height) : unknown);
  const origW: number = vt?.originalWidth ?? -1;
  const origH: number = vt?.originalHeight ?? -1;
  const origSize: string = origW > 0 && origH > 0 ? (origW + ' × ' + origH) : unknown;
  if (origW > 0 && origH > 0 && (origW !== snap.videoWidth || origH !== snap.videoHeight)) {
    resolution = text('player_media_info_resolution_with_original', resolution + '（原始 ' + origSize + '）', resolution, origSize);
  }
  const frameRate: string = vt !== undefined && vt.frameRate > 0 ?
    text('player_media_info_nominal_frame_rate', formatFps(vt.frameRate, unknown) + '（轨道标称）', formatFps(vt.frameRate, unknown)) : unknown;
  const bitrateBps: number = (vt !== undefined && vt.bitrate > 0) ? vt.bitrate : (at !== undefined && at.bitrate > 0 ? at.bitrate : 0);
  let audioText: string = text('player_media_info_no_audio', '无音频轨');
  if (at !== undefined) {
    audioText = codecSummary(aTracks, unknown, text) + (at.sampleRate > 0 ? ' · ' + formatSampleRate(at.sampleRate) : '');
    if (at.channelCount > 0) {
      audioText = text('player_media_info_audio_channels', audioText + ' · ' + at.channelCount + ' 声道', audioText, at.channelCount);
    }
  }
  const sampleDepth: number = at !== undefined && at.sampleDepth > 0 ? at.sampleDepth : (vt?.sampleDepth ?? -1);
  let subtitleText: string = sTracks.length > 0 ?
    text('player_media_info_subtitle_count', '内嵌 ' + sTracks.length + ' 条', sTracks.length) :
    text('player_media_info_no_subtitles', '无内嵌字幕');
  if (input.externalSubtitle.length > 0) {
    subtitleText = text('player_media_info_external_subtitle', subtitleText + ' · 外部：' + input.externalSubtitle, subtitleText, input.externalSubtitle);
  }
  let buffer: string = unknown;
  if (snap.bufferedPercent >= 0) {
    buffer = Math.round(snap.bufferedPercent) + '%';
    if (snap.buffering) { buffer = text('player_media_info_buffering', buffer + '（缓冲中）', buffer); }
  }
  return [
    new MediaInfoRow(text('player_media_info_title', '标题'), input.title.length > 0 ? sanitizeTitleForDisplay(input.title) : unknown),
    new MediaInfoRow(text('player_media_info_source', '源类型'), sourceTypeLabel(input.spec, text)),
    new MediaInfoRow(text('player_media_info_container', '容器'), containerLabel(input.spec, input.title, text)),
    new MediaInfoRow(text('player_media_info_resolution', '分辨率'), resolution),
    new MediaInfoRow(text('player_media_info_original_size', '原始分辨率'), origSize),
    new MediaInfoRow(text('player_media_info_duration', '时长'), snap.durationMs > 0 ?
      formatTime(snap.durationMs) : text('player_media_info_duration_unavailable', UNKNOWN + '（直播或未就绪）')),
    new MediaInfoRow(text('player_media_info_track_count', '轨道数'),
      text('player_media_info_track_counts', '视频 ' + vTracks.length + ' · 音频 ' + aTracks.length + ' · 字幕 ' + sTracks.length,
        vTracks.length, aTracks.length, sTracks.length)),
    new MediaInfoRow(text('player_media_info_video_codec', '视频编码'), vTracks.length > 0 ?
      codecSummary(vTracks, unknown, text) : text('player_media_info_no_video', '无视频轨')),
    new MediaInfoRow(text('player_media_info_frame_rate', '帧率'), frameRate),
    new MediaInfoRow(text('player_media_info_bitrate', '码率'), bitrateBps > 0 ? formatBitrate(bitrateBps, unknown) : unknown),
    new MediaInfoRow(text('player_media_info_audio_codec', '音频编码'), audioText),
    new MediaInfoRow(text('player_media_info_bit_depth', '位深'), sampleDepth > 0 ? sampleDepth + ' bit' : unknown),
    new MediaInfoRow(text('subtitle_settings', '字幕'), subtitleText),
    new MediaInfoRow('HDR', vTracks.length > 0 ? hdrLabel(vt, unavailable, text) : unavailable),
    new MediaInfoRow(text('player_media_info_seekable', '可定位'), snap.durationMs > 0 ? text('player_media_info_yes', '是') : unavailable),
    new MediaInfoRow(text('player_media_info_buffer', '缓冲'), buffer),
    new MediaInfoRow(text('player_media_info_position', '播放位置'), formatTime(snap.positionMs)),
    new MediaInfoRow(text('player_media_info_engine', '引擎'), text('player_media_info_engine_value', 'Engine A（AVPlayer）')),
    new MediaInfoRow(text('player_media_info_decoding', '解码'), text('player_media_info_decoding_value', '由系统自动选择（硬/软由系统决定）')),
    new MediaInfoRow(text('player_media_info_path', '路径'), sanitizedSourcePath(input.spec, input.title, text))
  ];
}

export class ChapterInfo {
  startMs: number;
  endMs: number;
  title: string;
  constructor(startMs: number, endMs: number, title: string) { this.startMs = startMs; this.endMs = endMs; this.title = title; }
}

export class ChapterParseResult {
  chapters: ChapterInfo[] = [];
  supported: boolean = false;
  reason: string = '当前源没有章节信息';
  container: string = 'unknown';
  debug: string = '';
}

export interface ChapterSource {
  size(): number;
  read(offset: number, length: number): Promise<Uint8Array>;
}

export class MemoryChapterSource implements ChapterSource {
  private bytes: Uint8Array;
  constructor(bytes: Uint8Array) { this.bytes = bytes; }
  size(): number { return this.bytes.length; }
  async read(offset: number, length: number): Promise<Uint8Array> {
    const start: number = Math.max(0, Math.min(this.bytes.length, Math.round(offset)));
    return this.bytes.subarray(start, Math.max(start, Math.min(this.bytes.length, start + length)));
  }
}

export class FdChapterSource implements ChapterSource {
  fd: number;
  baseOffset: number;
  length: number;
  private lastStart: number = -1;
  private lastBytes: Uint8Array = new Uint8Array(0);

  constructor(fd: number, baseOffset: number, length: number) {
    this.fd = fd; this.baseOffset = Math.max(0, baseOffset); this.length = Math.max(0, length);
  }
  size(): number { return this.length; }

  async read(offset: number, length: number): Promise<Uint8Array> {
    const start: number = Math.max(0, Math.min(this.length, Math.round(offset)));
    const want: number = Math.max(0, Math.min(length, this.length - start));
    if (want === 0) { return new Uint8Array(0); }
    if (this.lastStart >= 0 && start >= this.lastStart && start + want <= this.lastStart + this.lastBytes.length) {
      return this.lastBytes.subarray(start - this.lastStart, start - this.lastStart + want);
    }
    const fetchLen: number = Math.min(this.length - start, Math.max(want, 4096));
    const buffer: ArrayBuffer = new ArrayBuffer(fetchLen);
    const read: number = await fs.read(this.fd, buffer, { offset: this.baseOffset + start, length: fetchLen });
    const result: Uint8Array = new Uint8Array(buffer, 0, Math.max(0, Math.min(read, fetchLen)));
    this.lastStart = start; this.lastBytes = result;
    return result.subarray(0, Math.min(want, result.length));
  }
}

export async function parseChaptersFromSource(source: ChapterSource, durationMs: number): Promise<ChapterParseResult> {
  const result: ChapterParseResult = new ChapterParseResult();
  const startedAt: number = Date.now();
  try {
    const head: Uint8Array = await source.read(0, 16);
    if (head.length >= 8 && head[4] === 0x66 && head[5] === 0x74 && head[6] === 0x79 && head[7] === 0x70) {
      result.container = 'mp4'; await parseMp4Chapters(source, result, startedAt);
    } else if (head.length >= 4 && head[0] === 0x1A && head[1] === 0x45 && head[2] === 0xDF && head[3] === 0xA3) {
      result.container = 'mkv'; await parseMkvChapters(source, result, startedAt);
    } else {
      result.reason = '当前源不支持章节（未识别容器）';
    }
  } catch (_err) {
    result.chapters = []; result.supported = false; result.reason = '章节解析失败，已降级';
  }
  if (result.chapters.length > 0) {
    result.supported = true;
    result.reason = '已解析 ' + result.chapters.length + ' 个章节';
    for (let i = 0; i < result.chapters.length; i++) {
      const ch: ChapterInfo = result.chapters[i];
      if (ch.title.length === 0) { ch.title = '章节 ' + (i + 1); }
      if (ch.endMs <= ch.startMs) {
        if (i + 1 < result.chapters.length) { ch.endMs = result.chapters[i + 1].startMs; }
        else if (durationMs > ch.startMs) { ch.endMs = durationMs; }
      }
    }
  } else if (result.reason.length === 0) {
    result.reason = '当前源没有章节信息';
  }
  return result;
}

class Mp4Box { type: string = ''; size: number = 0; payloadStart: number = 0; payloadEnd: number = 0; }
class EbmlElement { id: number = 0; headerSize: number = 0; unknownSize: boolean = false; payloadStart: number = 0; payloadEnd: number = 0; }

function readUintBe(b: Uint8Array, start: number, end: number): number {
  let v: number = 0;
  for (let i = start; i < end && i < b.length; i++) { v = v * 256 + b[i]; }
  return v;
}

function decodeUtf8(bytes: Uint8Array): string {
  try { return UTF8_DECODER.decodeToString(bytes); } catch (_err) { return ''; }
}

async function readMp4Box(source: ChapterSource, pos: number, end: number): Promise<Mp4Box | undefined> {
  if (pos + 8 > end) { return undefined; }
  const head: Uint8Array = await source.read(pos, 16);
  if (head.length < 8) { return undefined; }
  let size: number = readUintBe(head, 0, 4);
  let headerSize: number = 8;
  if (size === 1) {
    if (head.length < 16) { return undefined; }
    size = readUintBe(head, 8, 16); headerSize = 16;
  } else if (size === 0) { size = end - pos; }
  if (size < headerSize) { return undefined; }
  const box: Mp4Box = new Mp4Box();
  box.type = String.fromCharCode(head[4], head[5], head[6], head[7]);
  box.size = size; box.payloadStart = pos + headerSize; box.payloadEnd = Math.min(end, pos + size);
  return box.payloadEnd >= box.payloadStart ? box : undefined;
}

async function findMp4Box(source: ChapterSource, start: number, end: number, target: string, depth: number): Promise<Mp4Box | undefined> {
  if (depth > 6) { return undefined; }
  let pos: number = start;
  for (let guard = 0; pos + 8 <= end && guard < 512; guard++) {
    const box: Mp4Box | undefined = await readMp4Box(source, pos, end);
    if (box === undefined) { return undefined; }
    if (box.type === target) { return box; }
    if (MP4_CONTAINERS.has(box.type)) {
      const found: Mp4Box | undefined = await findMp4Box(source, box.payloadStart, box.payloadEnd, target, depth + 1);
      if (found !== undefined) { return found; }
    }
    if (box.payloadEnd <= pos) { return undefined; }
    pos = box.payloadEnd;
  }
  return undefined;
}

async function parseMp4Chapters(source: ChapterSource, result: ChapterParseResult, startedAt: number): Promise<void> {
  const fileSize: number = source.size();
  let pos: number = 0;
  let moov: Mp4Box | undefined = undefined;
  for (let guard = 0; pos + 8 <= fileSize && guard < 64; guard++) {
    const box: Mp4Box | undefined = await readMp4Box(source, pos, fileSize);
    if (box === undefined) { break; }
    result.debug += box.type + '@' + pos + '/' + box.size + ';';
    if (box.type === 'moov') { moov = box; break; }
    pos = box.payloadEnd;
  }
  if (moov === undefined) { result.reason = '当前源没有章节信息（MP4 未找到 moov）'; return; }
  if (Date.now() - startedAt > CHAPTER_PARSE_TIMEOUT_MS) { result.reason = '章节解析超时，已降级'; return; }
  const chpl: Mp4Box | undefined = await findMp4Box(source, moov.payloadStart, moov.payloadEnd, 'chpl', 0);
  if (chpl === undefined) { result.reason = '当前源没有章节信息（MP4 未发现 chpl 章节）'; return; }
  const payload: Uint8Array = await source.read(chpl.payloadStart, Math.min(CHAPTER_MAX_PAYLOAD_BYTES, chpl.payloadEnd - chpl.payloadStart));
  if (payload.length < 9 || payload[0] !== 1) { result.reason = '当前源没有章节信息（chpl 为空）'; return; }
  const chapters: ChapterInfo[] = [];
  const count: number = payload[8];
  let off: number = 9;
  for (let i = 0; i < count && i < CHAPTER_MAX_COUNT && off + 9 <= payload.length; i++) {
    const start100ns: number = readUintBe(payload, off, off + 8);
    const titleLen: number = payload[off + 8];
    off += 9;
    if (off + titleLen > payload.length) { break; }
    const title: string = decodeUtf8(payload.subarray(off, off + titleLen));
    off += titleLen;
    chapters.push(new ChapterInfo(Math.round(start100ns / 10000), -1, title.length > 0 ? title : '章节 ' + (i + 1)));
  }
  result.chapters = chapters;
  if (chapters.length === 0) { result.reason = '当前源没有章节信息（chpl 为空）'; }
}

function parseEbmlHeaderBytes(bytes: Uint8Array, pos: number, end: number, maxEnd: number = end): EbmlElement | undefined {
  if (pos + 2 > end) { return undefined; }
  const first: number = bytes[pos];
  const idLen: number = (first & 0x80) !== 0 ? 1 : ((first & 0x40) !== 0 ? 2 : ((first & 0x20) !== 0 ? 3 : ((first & 0x10) !== 0 ? 4 : 0)));
  if (idLen === 0 || pos + idLen + 1 > end) { return undefined; }
  const id: number = readUintBe(bytes, pos, pos + idLen);
  const sizeFirst: number = bytes[pos + idLen];
  let sizeLen: number = 1;
  while (sizeLen <= 8 && (sizeFirst & (0x80 >> (sizeLen - 1))) === 0) { sizeLen++; }
  if (sizeLen > 8 || pos + idLen + sizeLen > end) { return undefined; }
  let size: number = sizeFirst & (0xFF >> sizeLen);
  let allOnes: boolean = size === (0xFF >> sizeLen);
  for (let i = 1; i < sizeLen; i++) {
    const b: number = bytes[pos + idLen + i];
    size = size * 256 + b;
    if (b !== 0xFF) { allOnes = false; }
  }
  const el: EbmlElement = new EbmlElement();
  el.id = id; el.headerSize = idLen + sizeLen; el.unknownSize = allOnes;
  el.payloadStart = pos + el.headerSize;
  el.payloadEnd = allOnes ? maxEnd : Math.min(maxEnd, el.payloadStart + size);
  return el.payloadEnd >= el.payloadStart ? el : undefined;
}

async function readEbmlHeader(source: ChapterSource, pos: number, end: number): Promise<EbmlElement | undefined> {
  if (pos + 2 > end) { return undefined; }
  const head: Uint8Array = await source.read(pos, 16);
  const local: EbmlElement | undefined = parseEbmlHeaderBytes(head, 0, head.length, end - pos);
  if (local === undefined) { return undefined; }
  local.payloadStart = pos + local.headerSize;
  local.payloadEnd = local.unknownSize ? end : Math.min(end, pos + local.payloadEnd);
  return local.payloadEnd >= local.payloadStart ? local : undefined;
}

function walkEbml(bytes: Uint8Array, start: number, end: number, maxIter: number, fn: (el: EbmlElement) => boolean | void): void {
  let pos: number = start;
  for (let g = 0; pos + 2 <= end && g < maxIter; g++) {
    const el: EbmlElement | undefined = parseEbmlHeaderBytes(bytes, pos, end);
    if (el === undefined || el.payloadEnd <= pos || fn(el) === false) { break; }
    pos = el.payloadEnd;
  }
}

function parseSeekHeadOffsets(payload: Uint8Array): Map<number, number> {
  const offsets: Map<number, number> = new Map<number, number>();
  walkEbml(payload, 0, payload.length, 256, (el: EbmlElement): void => {
    if (el.id !== 0x4DBB) { return; }
    let seekId: number = -1;
    let seekPos: number = -1;
    walkEbml(payload, el.payloadStart, el.payloadEnd, 16, (sub: EbmlElement): void => {
      if (sub.id === 0x53AB) { seekId = readUintBe(payload, sub.payloadStart, sub.payloadEnd); }
      else if (sub.id === 0x53AC) { seekPos = readUintBe(payload, sub.payloadStart, sub.payloadEnd); }
    });
    if (seekId > 0 && seekPos >= 0 && !offsets.has(seekId)) { offsets.set(seekId, seekPos); }
  });
  return offsets;
}

async function readChaptersAt(source: ChapterSource, pos: number, segmentEnd: number, result: ChapterParseResult): Promise<boolean> {
  const child: EbmlElement | undefined = await readEbmlHeader(source, pos, segmentEnd);
  if (child === undefined || child.id !== 0x1043A770) { return false; }
  if (child.unknownSize) { result.reason = '当前源没有章节信息（MKV Chapters 大小未知）'; return true; }
  const payload: Uint8Array = await source.read(child.payloadStart, Math.min(CHAPTER_MAX_PAYLOAD_BYTES, child.payloadEnd - child.payloadStart));
  result.chapters = parseMkvChapterPayload(payload);
  if (result.chapters.length === 0) { result.reason = '当前源没有章节信息（MKV Chapters 为空）'; }
  return true;
}

async function parseMkvChapters(source: ChapterSource, result: ChapterParseResult, startedAt: number): Promise<void> {
  const fileSize: number = source.size();
  let header: EbmlElement | undefined = await readEbmlHeader(source, 0, fileSize);
  if (header === undefined || header.id !== 0x1A45DFA3) { result.reason = '当前源没有章节信息（MKV 头无效）'; return; }
  header = await readEbmlHeader(source, header.payloadEnd, fileSize);
  if (header === undefined || header.id !== 0x18538067) { result.reason = '当前源没有章节信息（MKV Segment 缺失）'; return; }
  const segmentStart: number = header.payloadStart;
  const segmentEnd: number = header.unknownSize ? fileSize : header.payloadEnd;
  const seekHeadQueue: number[] = [];
  const seenSeekHeads: Set<number> = new Set<number>();

  const processSeekHead = async (sh: EbmlElement): Promise<boolean> => {
    const offsets: Map<number, number> = parseSeekHeadOffsets(await source.read(sh.payloadStart, sh.payloadEnd - sh.payloadStart));
    const chaptersRel: number | undefined = offsets.get(0x1043A770);
    if (chaptersRel !== undefined && await readChaptersAt(source, segmentStart + chaptersRel, segmentEnd, result)) { return true; }
    const nextShRel: number | undefined = offsets.get(0x114D9B74);
    if (nextShRel !== undefined && !seenSeekHeads.has(segmentStart + nextShRel)) { seekHeadQueue.push(segmentStart + nextShRel); }
    return false;
  };

  let pos: number = segmentStart;
  for (let guard = 0; pos < segmentEnd && guard < 128; guard++) {
    if (Date.now() - startedAt > CHAPTER_PARSE_TIMEOUT_MS) { result.reason = '章节解析超时，已降级'; return; }
    const child: EbmlElement | undefined = await readEbmlHeader(source, pos, segmentEnd);
    if (child === undefined) { break; }
    if (child.id === 0x1043A770) { await readChaptersAt(source, pos, segmentEnd, result); return; }
    if (child.id === 0x114D9B74 && !child.unknownSize && child.payloadEnd - child.payloadStart <= 256 * 1024) {
      seenSeekHeads.add(pos);
      if (await processSeekHead(child)) { return; }
    }
    if (child.id === 0x1F43B675 || child.unknownSize || child.payloadEnd <= pos) { break; }
    pos = child.payloadEnd;
  }
  for (let hops = 0; seekHeadQueue.length > 0 && hops < 4; hops++) {
    const shPos: number = seekHeadQueue.shift() as number;
    if (seenSeekHeads.has(shPos) || shPos < segmentStart || shPos >= segmentEnd) { continue; }
    seenSeekHeads.add(shPos);
    const sh: EbmlElement | undefined = await readEbmlHeader(source, shPos, segmentEnd);
    if (sh !== undefined && sh.id === 0x114D9B74 && !sh.unknownSize && sh.payloadEnd - sh.payloadStart <= 256 * 1024 &&
      await processSeekHead(sh)) { return; }
  }
  if (seenSeekHeads.size === 0) {
    for (let guard = 0; pos < segmentEnd && guard < 2000; guard++) {
      if (Date.now() - startedAt > CHAPTER_PARSE_TIMEOUT_MS) { result.reason = '章节解析超时，已降级'; return; }
      const child: EbmlElement | undefined = await readEbmlHeader(source, pos, segmentEnd);
      if (child === undefined || child.unknownSize || child.payloadEnd <= pos) { break; }
      if (child.id === 0x1043A770) { await readChaptersAt(source, pos, segmentEnd, result); return; }
      pos = child.payloadEnd;
    }
  }
  result.reason = '当前源没有章节信息（MKV 未发现 Chapters）';
}

function parseMkvChapterPayload(payload: Uint8Array): ChapterInfo[] {
  const chapters: ChapterInfo[] = [];
  walkEbml(payload, 0, payload.length, 20000, (el: EbmlElement): void => {
    if (el.id !== 0x45B9 || chapters.length > 0) { return; }
    walkEbml(payload, el.payloadStart, el.payloadEnd, 10000, (atom: EbmlElement): boolean | void => {
      if (chapters.length >= CHAPTER_MAX_COUNT) { return false; }
      if (atom.id !== 0xB6) { return; }
      let startNs: number = -1;
      let endNs: number = -1;
      let title: string = '';
      walkEbml(payload, atom.payloadStart, atom.payloadEnd, 10000, (f: EbmlElement): void => {
        if (f.id === 0x91) { startNs = readUintBe(payload, f.payloadStart, f.payloadEnd); }
        else if (f.id === 0x92) { endNs = readUintBe(payload, f.payloadStart, f.payloadEnd); }
        else if (f.id === 0x80 && title.length === 0) {
          walkEbml(payload, f.payloadStart, f.payloadEnd, 64, (s: EbmlElement): boolean | void => {
            if (s.id === 0x85) { title = decodeUtf8(payload.subarray(s.payloadStart, s.payloadEnd)); return false; }
          });
        }
      });
      if (startNs >= 0) {
        chapters.push(new ChapterInfo(Math.round(startNs / 1000000), endNs >= 0 ? Math.round(endNs / 1000000) : -1, title));
      }
    });
  });
  for (let i = 0; i < chapters.length; i++) {
    if (chapters[i].title.length === 0) { chapters[i].title = '章节 ' + (i + 1); }
  }
  return chapters;
}
