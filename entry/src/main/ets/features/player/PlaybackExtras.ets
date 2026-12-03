/**
 * P0 playback extras for W2-F10a (research 06 §P-07/P-08/P-09/P-16/P-17/G-14).
 *
 * Pure state/formatting helpers so the page stays testable and the UI never
 * invents data the platform does not expose:
 * - A-B loop validation and loop trigger decisions.
 * - Frame-step estimate from the AVPlayer track table (frame_rate) with an
 *   explicit 30fps fallback and "approximate" labelling; SEEK_CLOSEST is not
 *   frame-exact.
 * - Sleep-timer deadline on the monotonic STARTUP clock (wall-clock changes
 *   must not move the deadline).
 * - Media-info rows with "unknown/unavailable" fallbacks and URL credential
 *   stripping (query/fragment/userinfo never reach the panel).
 * - Chapter support probe. AVPlayer/AVMetadataExtractor expose no chapter API
 *   on SDK 26, so the honest answer is "current source does not support
 *   chapters"; the page never fabricates a chapter list.
 */

import { fileIo as fs } from '@kit.CoreFileKit';
import {
  MediaKind,
  MediaSpec,
  PlaybackSnapshot,
  TrackInfo,
  TrackKind
} from '../../core/player/PlayerTypes';
import { formatTime } from './PlayerFormat';

const MIN_AB_GAP_MS: number = 500;
const UNKNOWN: string = '未知';
const UNAVAILABLE: string = '不可用';

// ---------------------------------------------------------------------------
// A-B loop
// ---------------------------------------------------------------------------

export class AbLoopState {
  static readonly MIN_GAP_MS: number = MIN_AB_GAP_MS;
  aMs: number = -1;
  bMs: number = -1;

  hasA(): boolean {
    return this.aMs >= 0;
  }

  hasB(): boolean {
    return this.aMs >= 0 && this.bMs > this.aMs;
  }

  isActive(): boolean {
    return this.hasB();
  }

  clear(): void {
    this.aMs = -1;
    this.bMs = -1;
  }

  /** Returns a user-facing error, or '' when the A point was accepted. */
  setA(positionMs: number, durationMs: number): string {
    if (!(durationMs > 0)) {
      return '当前源没有可定位时长，无法使用 A-B';
    }
    const next: number = clampMs(positionMs, 0, durationMs);
    this.aMs = next;
    if (this.bMs >= 0 && this.bMs <= next + MIN_AB_GAP_MS) {
      this.bMs = -1;
    }
    return '';
  }

  /** Returns a user-facing error, or '' when the B point was accepted. */
  setB(positionMs: number, durationMs: number): string {
    if (!(durationMs > 0)) {
      return '当前源没有可定位时长，无法使用 A-B';
    }
    if (this.aMs < 0) {
      return '请先设置 A 点';
    }
    const next: number = clampMs(positionMs, 0, durationMs);
    if (next <= this.aMs + MIN_AB_GAP_MS) {
      return 'B 点需在 A 点之后至少 0.5 秒';
    }
    this.bMs = next;
    return '';
  }

  /** True when playback has crossed B and should seek back to A. */
  shouldLoop(positionMs: number): boolean {
    return this.isActive() && positionMs >= this.bMs;
  }
}

// ---------------------------------------------------------------------------
// Frame stepping
// ---------------------------------------------------------------------------

export class FrameStepInfo {
  fps: number = 30;
  stepMs: number = 1000 / 30;
  fromTrack: boolean = false;
  approximate: boolean = true;
  label: string = '';
}

/** Reads the nominal video frame rate from the track table; 30fps fallback. */
export function frameStepInfo(tracks: TrackInfo[]): FrameStepInfo {
  const info: FrameStepInfo = new FrameStepInfo();
  let trackFps: number = -1;
  for (let i = 0; i < tracks.length; i++) {
    const track: TrackInfo = tracks[i];
    if (track.kind === TrackKind.VIDEO && track.frameRate > 0) {
      trackFps = track.frameRate;
      break;
    }
  }
  if (trackFps > 0) {
    info.fps = trackFps;
    info.fromTrack = true;
  } else {
    info.fps = 30;
    info.fromTrack = false;
  }
  info.stepMs = 1000 / info.fps;
  const stepText: string = '≈' + Math.round(info.stepMs) + 'ms';
  if (info.fromTrack) {
    info.label = '轨道帧率 ' + formatFps(info.fps) + ' · 每帧 ' + stepText;
  } else {
    info.label = '帧率未知，按 30fps 估算 · 每帧 ' + stepText;
  }
  return info;
}

export function formatFps(fps: number, unknown: string = UNKNOWN): string {
  if (!(fps > 0) || !Number.isFinite(fps)) {
    return unknown;
  }
  const rounded: number = Math.round(fps * 100) / 100;
  if (Math.abs(rounded - Math.round(rounded)) < 0.01) {
    return Math.round(rounded) + ' fps';
  }
  return rounded.toFixed(2) + ' fps';
}

export function frameNumberAt(positionMs: number, stepMs: number): number {
  if (!(stepMs > 0) || !Number.isFinite(positionMs)) {
    return 0;
  }
  return Math.max(0, Math.round(positionMs / stepMs));
}

// ---------------------------------------------------------------------------
// Sleep timer
// ---------------------------------------------------------------------------

export class SleepTimerState {
  deadlineUptimeMs: number = -1;
  durationMs: number = 0;

  isActive(): boolean {
    return this.deadlineUptimeMs >= 0;
  }

  start(minutes: number, nowUptimeMs: number): boolean {
    if (!(minutes > 0) || !Number.isFinite(minutes)) {
      return false;
    }
    this.durationMs = Math.round(minutes * 60 * 1000);
    this.deadlineUptimeMs = nowUptimeMs + this.durationMs;
    return true;
  }

  remainingMs(nowUptimeMs: number): number {
    if (!this.isActive()) {
      return -1;
    }
    return Math.max(0, this.deadlineUptimeMs - nowUptimeMs);
  }

  cancel(): void {
    this.deadlineUptimeMs = -1;
    this.durationMs = 0;
  }
}

export function formatCountdown(ms: number): string {
  if (!(ms >= 0) || !Number.isFinite(ms)) {
    return '--:--';
  }
  const totalSeconds: number = Math.ceil(ms / 1000);
  const hours: number = Math.floor(totalSeconds / 3600);
  const minutes: number = Math.floor((totalSeconds % 3600) / 60);
  const seconds: number = totalSeconds % 60;
  const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
  if (hours > 0) {
    return hours + ':' + pad(minutes) + ':' + pad(seconds);
  }
  return minutes + ':' + pad(seconds);
}

// ---------------------------------------------------------------------------
// Chapters
// ---------------------------------------------------------------------------

export class ChapterSupport {
  supported: boolean = false;
  reason: string = '当前源不支持章节（系统播放器未提供章节信息）';
}

/**
 * SDK 26 AVPlayer/AVMetadataExtractor have no public chapter API. This probe
 * only distinguishes live/unknown-duration and HLS sources for a clearer
 * message; it never returns a synthetic chapter list.
 */
export function chapterSupport(spec: MediaSpec | undefined, durationMs: number): ChapterSupport {
  const support: ChapterSupport = new ChapterSupport();
  support.supported = false;
  if (!(durationMs > 0)) {
    support.reason = '当前源不支持章节（直播或时长未知）';
    return support;
  }
  if (spec !== undefined && spec.isHls()) {
    support.reason = '当前源不支持章节（HLS 流未提供章节信息）';
    return support;
  }
  support.reason = '当前源不支持章节（系统播放器未提供章节信息）';
  return support;
}

// ---------------------------------------------------------------------------
// Media info panel
// ---------------------------------------------------------------------------

export type MediaInfoTranslator = (name: string, fallback: string, ...args: Array<string | number>) => string;

function defaultMediaInfoText(_name: string, fallback: string, ..._args: Array<string | number>): string {
  return fallback;
}

export class MediaInfoRow {
  label: string;
  value: string;

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
  }
}

export class MediaInfoInput {
  snapshot: PlaybackSnapshot;
  spec: MediaSpec | undefined;
  title: string;
  externalSubtitle: string;

  constructor(snapshot: PlaybackSnapshot, spec: MediaSpec | undefined, title: string,
    externalSubtitle: string) {
    this.snapshot = snapshot;
    this.spec = spec;
    this.title = title;
    this.externalSubtitle = externalSubtitle;
  }
}

/** Masks private/LAN IPv4 hosts; public hosts are left intact. */
function maskLanHost(hostPort: string): string {
  let host: string = hostPort;
  let port: string = '';
  if (hostPort.startsWith('[')) {
    const close: number = hostPort.indexOf(']');
    if (close >= 0) {
      host = hostPort.substring(0, close + 1);
      port = hostPort.substring(close + 1);
      if (host.toLowerCase().indexOf('fe80') >= 0 || host.indexOf('::1') >= 0) {
        return '[fe80::***]' + port;
      }
      return host + port;
    }
  }
  const colon: number = hostPort.lastIndexOf(':');
  if (colon >= 0) {
    host = hostPort.substring(0, colon);
    port = hostPort.substring(colon);
  }
  const parts: string[] = host.split('.');
  if (parts.length === 4) {
    const a: number = Number(parts[0]);
    const b: number = Number(parts[1]);
    let privateHost: boolean = false;
    if (Number.isFinite(a) && Number.isFinite(b)) {
      privateHost = a === 10 || (a === 192 && b === 168) ||
        (a === 172 && b >= 16 && b <= 31) || a === 127 || (a === 169 && b === 254);
    }
    if (privateHost) {
      host = parts[0] + '.' + parts[1] + '.***.***';
    }
  }
  return host + port;
}

/** Removes query/fragment/userinfo and masks LAN IPs for the panel. */
export function sanitizeUrlForDisplay(url: string): string {
  let clean: string = url;
  // Query and fragment values can contain authority separators.
  const query: number = clean.indexOf('?');
  if (query >= 0) {
    clean = clean.substring(0, query);
  }
  const fragment: number = clean.indexOf('#');
  if (fragment >= 0) {
    clean = clean.substring(0, fragment);
  }
  const schemeIndex: number = clean.indexOf('://');
  if (schemeIndex >= 0) {
    const authorityStart: number = schemeIndex + 3;
    let authorityEnd: number = clean.length;
    const slash: number = clean.indexOf('/', authorityStart);
    if (slash >= 0) {
      authorityEnd = slash;
    }
    let authority: string = clean.substring(authorityStart, authorityEnd);
    const at: number = authority.lastIndexOf('@');
    if (at >= 0) {
      authority = authority.substring(at + 1);
    }
    clean = clean.substring(0, authorityStart) + maskLanHost(authority) +
      clean.substring(authorityEnd);
  }
  if (clean.length > 96) {
    clean = clean.substring(0, 93) + '…';
  }
  return clean;
}

/** Titles that are URLs must never expose query/fragment/credentials. */
export function sanitizeTitleForDisplay(title: string): string {
  if (title.indexOf('://') >= 0) {
    return sanitizeUrlForDisplay(title);
  }
  return title;
}

export function sourceTypeLabel(spec: MediaSpec | undefined, text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) {
    return text('capability_unknown', UNKNOWN);
  }
  if (spec.kind === MediaKind.RAWFILE) {
    return text('player_media_info_source_sample', '内置示例（rawfile）');
  }
  if (spec.kind === MediaKind.FD) {
    return text('player_media_info_source_file', '本地文件');
  }
  if (spec.isHls()) {
    return text('player_media_info_source_hls', '网络流（HLS）');
  }
  return text('player_media_info_source_url', '网络地址');
}

export function sanitizedSourcePath(spec: MediaSpec | undefined, title: string,
  text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) {
    return text('capability_unknown', UNKNOWN);
  }
  if (spec.kind === MediaKind.RAWFILE) {
    return 'rawfile/' + spec.rawfileName;
  }
  if (spec.kind === MediaKind.FD) {
    const name: string = title.length > 0 ? title : spec.title;
    const label: string = name.length > 0 ? name : text('player_media_info_source_file', '本地文件');
    return text('player_media_info_path_hidden', label + '（本地文件，路径已隐藏）', label);
  }
  return sanitizeUrlForDisplay(spec.url);
}

const UNKNOWN_NO_EXTENSION: string = '未知（文件名无扩展名）';

/** Last path segment of a sanitized URL, or '' when the URL has no path. */
function urlPathFileName(url: string): string {
  const clean: string = sanitizeUrlForDisplay(url);
  const scheme: number = clean.indexOf('://');
  const authorityStart: number = scheme >= 0 ? scheme + 3 : 0;
  const slash: number = clean.indexOf('/', authorityStart);
  if (slash < 0 || slash >= clean.length - 1) {
    return '';
  }
  const path: string = clean.substring(slash + 1);
  const lastSlash: number = path.lastIndexOf('/');
  return lastSlash >= 0 ? path.substring(lastSlash + 1) : path;
}

function containerFromExtension(ext: string): string {
  if (ext === 'mp4' || ext === 'm4v') {
    return 'MP4';
  }
  if (ext === 'mkv') {
    return 'MKV';
  }
  if (ext === 'ts' || ext === 'm2ts' || ext === 'mts') {
    return 'MPEG-TS';
  }
  if (ext === 'webm') {
    return 'WebM';
  }
  if (ext === 'mov') {
    return 'MOV';
  }
  if (ext === 'm3u8') {
    return 'HLS';
  }
  if (ext === 'm4a' || ext === 'aac') {
    return 'M4A/AAC';
  }
  if (ext === 'mp3') {
    return 'MP3';
  }
  if (ext === 'flac') {
    return 'FLAC';
  }
  if (ext === 'wav') {
    return 'WAV';
  }
  if (ext === 'ogg' || ext === 'opus') {
    return 'OGG';
  }
  return '';
}

/**
 * Container is inferred from the file/URL extension; AVPlayer exposes none.
 * Candidate order: rawfile name, original fileName, spec title, URL path,
 * display title. Without any extension the value says so explicitly.
 */
export function containerLabel(spec: MediaSpec | undefined, title: string,
  text: MediaInfoTranslator = defaultMediaInfoText): string {
  if (spec === undefined) {
    return text('capability_unknown', UNKNOWN);
  }
  if (spec.kind === MediaKind.URL && spec.isHls()) {
    return text('player_media_info_container_hls', 'HLS（m3u8）');
  }
  const candidates: string[] = [];
  if (spec.kind === MediaKind.RAWFILE && spec.rawfileName.length > 0) {
    candidates.push(spec.rawfileName);
  }
  if (spec.fileName.length > 0) {
    candidates.push(spec.fileName);
  }
  if (spec.title.length > 0) {
    candidates.push(spec.title);
  }
  if (spec.kind === MediaKind.URL && spec.url.length > 0) {
    candidates.push(urlPathFileName(spec.url));
  }
  if (title.length > 0) {
    candidates.push(title);
  }
  let sawExtension: boolean = false;
  for (let i: number = 0; i < candidates.length; i++) {
    const lower: string = candidates[i].toLowerCase();
    const dot: number = lower.lastIndexOf('.');
    if (dot < 0 || dot >= lower.length - 1) {
      continue;
    }
    sawExtension = true;
    const label: string = containerFromExtension(lower.substring(dot + 1));
    if (label.length > 0) {
      return label === 'HLS' ? text('player_media_info_container_hls', 'HLS（m3u8）') :
        text('player_media_info_container_inferred', label + '（按文件名推断）', label);
    }
  }
  return sawExtension ? text('capability_unknown', UNKNOWN) :
    text('player_media_info_no_extension', UNKNOWN_NO_EXTENSION);
}

export function codecLabel(mime: string, unknown: string = UNKNOWN): string {
  if (mime.length === 0 || mime === '-') {
    return unknown;
  }
  const lower: string = mime.toLowerCase();
  if (lower.indexOf('avc') >= 0 || lower.indexOf('h264') >= 0) {
    return 'H.264 / AVC';
  }
  if (lower.indexOf('hevc') >= 0 || lower.indexOf('h265') >= 0) {
    return 'H.265 / HEVC';
  }
  if (lower.indexOf('av01') >= 0 || lower.indexOf('av1') >= 0) {
    return 'AV1';
  }
  if (lower.indexOf('vp9') >= 0) {
    return 'VP9';
  }
  if (lower.indexOf('vp8') >= 0) {
    return 'VP8';
  }
  if (lower.indexOf('mp4v') >= 0) {
    return 'MPEG-4';
  }
  if (lower.indexOf('mpeg2') >= 0) {
    return 'MPEG-2';
  }
  if (lower.indexOf('mp4a-latm') >= 0 || lower.indexOf('aac') >= 0) {
    return 'AAC';
  }
  if (lower.indexOf('mpeg') >= 0) {
    return 'MP3';
  }
  if (lower.indexOf('flac') >= 0) {
    return 'FLAC';
  }
  if (lower.indexOf('opus') >= 0) {
    return 'Opus';
  }
  if (lower.indexOf('vorbis') >= 0) {
    return 'Vorbis';
  }
  if (lower.indexOf('eac3') >= 0) {
    return 'EAC3';
  }
  if (lower.indexOf('ac3') >= 0) {
    return 'AC3';
  }
  if (lower.indexOf('alac') >= 0) {
    return 'ALAC';
  }
  if (lower.indexOf('raw') >= 0) {
    return 'PCM';
  }
  if (lower.indexOf('amr') >= 0) {
    return 'AMR';
  }
  return mime;
}

export function formatBitrate(bps: number, unknown: string = UNKNOWN): string {
  if (!(bps > 0) || !Number.isFinite(bps)) {
    return unknown;
  }
  if (bps >= 1000000) {
    const mbps: number = bps / 1000000;
    return (mbps >= 10 ? mbps.toFixed(1) : mbps.toFixed(2)) + ' Mbps';
  }
  return Math.round(bps / 1000) + ' kbps';
}

export function formatSampleRate(hz: number): string {
  if (!(hz > 0)) {
    return UNKNOWN;
  }
  const khz: number = hz / 1000;
  const rounded: number = Math.round(khz * 10) / 10;
  return (Math.abs(rounded - Math.round(rounded)) < 0.01 ? Math.round(rounded).toString() :
    rounded.toFixed(1)) + ' kHz';
}

function tracksOfKind(tracks: TrackInfo[], kind: TrackKind): TrackInfo[] {
  const result: TrackInfo[] = [];
  for (let i = 0; i < tracks.length; i++) {
    if (tracks[i].kind === kind) {
      result.push(tracks[i]);
    }
  }
  return result;
}

function codecSummary(tracks: TrackInfo[], unknown: string, text: MediaInfoTranslator): string {
  if (tracks.length === 0) {
    return '';
  }
  const parts: string[] = [];
  for (let i = 0; i < tracks.length && i < 3; i++) {
    const label: string = codecLabel(tracks[i].mime, unknown);
    if (parts.indexOf(label) < 0) {
      parts.push(label);
    }
  }
  const codecs: string = parts.join(' / ');
  if (tracks.length > 3) {
    return text('player_media_info_track_total', codecs + ' 等 ' + tracks.length + ' 轨', codecs, tracks.length);
  }
  return codecs;
}

function hdrLabel(track: TrackInfo | undefined, unavailable: string, text: MediaInfoTranslator): string {
  if (track === undefined) {
    return unavailable;
  }
  if (track.hdrType === 0) {
    return text('player_media_info_hdr_reported', 'SDR（系统报告）', 'SDR');
  }
  if (track.hdrType === 1) {
    return text('player_media_info_hdr_reported', 'HDR Vivid（系统报告）', 'HDR Vivid');
  }
  if (track.hdrType > 1) {
    return text('player_media_info_hdr_type', '类型 ' + track.hdrType + '（系统报告）', String(track.hdrType));
  }
  return text('player_media_info_hdr_unknown', UNKNOWN + '（系统未暴露）');
}

/** Builds display and clipboard rows from the same masked source data. */
export function buildMediaInfoRows(input: MediaInfoInput,
  text: MediaInfoTranslator = defaultMediaInfoText): MediaInfoRow[] {
  const rows: MediaInfoRow[] = [];
  const snap: PlaybackSnapshot = input.snapshot;
  const tracks: TrackInfo[] = snap.tracks;
  const videoTracks: TrackInfo[] = tracksOfKind(tracks, TrackKind.VIDEO);
  const audioTracks: TrackInfo[] = tracksOfKind(tracks, TrackKind.AUDIO);
  const subtitleTracks: TrackInfo[] = tracksOfKind(tracks, TrackKind.SUBTITLE);
  const videoTrack: TrackInfo | undefined = videoTracks.length > 0 ? videoTracks[0] : undefined;
  const audioTrack: TrackInfo | undefined = audioTracks.length > 0 ? audioTracks[0] : undefined;
  const unknown: string = text('capability_unknown', UNKNOWN);
  const unavailable: string = text('player_media_info_unavailable', UNAVAILABLE);

  rows.push(new MediaInfoRow(text('player_media_info_title', '标题'), input.title.length > 0 ?
    sanitizeTitleForDisplay(input.title) : unknown));
  rows.push(new MediaInfoRow(text('player_media_info_source', '源类型'), sourceTypeLabel(input.spec, text)));
  rows.push(new MediaInfoRow(text('player_media_info_container', '容器'), containerLabel(input.spec, input.title, text)));
  let resolution: string = unknown;
  if (snap.videoWidth > 0 && snap.videoHeight > 0) {
    resolution = snap.videoWidth + ' × ' + snap.videoHeight;
  } else if (videoTrack !== undefined && videoTrack.width > 0 && videoTrack.height > 0) {
    resolution = videoTrack.width + ' × ' + videoTrack.height;
  }
  const originalWidth: number = videoTrack !== undefined ? videoTrack.originalWidth : -1;
  const originalHeight: number = videoTrack !== undefined ? videoTrack.originalHeight : -1;
  const hasOriginalSize: boolean = originalWidth > 0 && originalHeight > 0;
  const originalSize: string = hasOriginalSize ? originalWidth + ' × ' + originalHeight : unknown;
  if (hasOriginalSize &&
    (originalWidth !== snap.videoWidth || originalHeight !== snap.videoHeight)) {
    resolution = text('player_media_info_resolution_with_original',
      resolution + '（原始 ' + originalSize + '）', resolution, originalSize);
  }
  rows.push(new MediaInfoRow(text('player_media_info_resolution', '分辨率'), resolution));
  rows.push(new MediaInfoRow(text('player_media_info_original_size', '原始分辨率'), originalSize));
  rows.push(new MediaInfoRow(text('player_media_info_duration', '时长'), snap.durationMs > 0 ?
    formatTime(snap.durationMs) : text('player_media_info_duration_unavailable', UNKNOWN + '（直播或未就绪）')));
  rows.push(new MediaInfoRow(text('player_media_info_track_count', '轨道数'),
    text('player_media_info_track_counts', '视频 ' + videoTracks.length + ' · 音频 ' +
      audioTracks.length + ' · 字幕 ' + subtitleTracks.length, videoTracks.length, audioTracks.length,
      subtitleTracks.length)));
  const videoCodec: string = videoTracks.length > 0 ? codecSummary(videoTracks, unknown, text) :
    text('player_media_info_no_video', '无视频轨');
  rows.push(new MediaInfoRow(text('player_media_info_video_codec', '视频编码'), videoCodec));
  let frameRate: string = unknown;
  if (videoTrack !== undefined && videoTrack.frameRate > 0) {
    const rate: string = formatFps(videoTrack.frameRate, unknown);
    frameRate = text('player_media_info_nominal_frame_rate', rate + '（轨道标称）', rate);
  }
  rows.push(new MediaInfoRow(text('player_media_info_frame_rate', '帧率'), frameRate));
  let bitrate: string = unknown;
  if (videoTrack !== undefined && videoTrack.bitrate > 0) {
    bitrate = formatBitrate(videoTrack.bitrate, unknown);
  } else if (audioTrack !== undefined && audioTrack.bitrate > 0) {
    bitrate = formatBitrate(audioTrack.bitrate, unknown);
  }
  rows.push(new MediaInfoRow(text('player_media_info_bitrate', '码率'), bitrate));
  let audioText: string = text('player_media_info_no_audio', '无音频轨');
  if (audioTracks.length > 0 && audioTrack !== undefined) {
    audioText = codecSummary(audioTracks, unknown, text);
    if (audioTrack.sampleRate > 0) {
      audioText += ' · ' + formatSampleRate(audioTrack.sampleRate);
    }
    if (audioTrack.channelCount > 0) {
      audioText = text('player_media_info_audio_channels', audioText + ' · ' + audioTrack.channelCount + ' 声道',
        audioText, audioTrack.channelCount);
    }
  }
  rows.push(new MediaInfoRow(text('player_media_info_audio_codec', '音频编码'), audioText));
  const sampleDepth: number = audioTrack !== undefined && audioTrack.sampleDepth > 0 ?
    audioTrack.sampleDepth : (videoTrack !== undefined ? videoTrack.sampleDepth : -1);
  rows.push(new MediaInfoRow(text('player_media_info_bit_depth', '位深'), sampleDepth > 0 ? sampleDepth + ' bit' : unknown));
  let subtitleText: string = subtitleTracks.length > 0 ?
    text('player_media_info_subtitle_count', '内嵌 ' + subtitleTracks.length + ' 条', subtitleTracks.length) :
    text('player_media_info_no_subtitles', '无内嵌字幕');
  if (input.externalSubtitle.length > 0) {
    subtitleText = text('player_media_info_external_subtitle', subtitleText + ' · 外部：' + input.externalSubtitle,
      subtitleText, input.externalSubtitle);
  }
  rows.push(new MediaInfoRow(text('subtitle_settings', '字幕'), subtitleText));
  rows.push(new MediaInfoRow('HDR', videoTracks.length > 0 ? hdrLabel(videoTrack, unavailable, text) : unavailable));
  rows.push(new MediaInfoRow(text('player_media_info_seekable', '可定位'),
    snap.durationMs > 0 ? text('player_media_info_yes', '是') : unavailable));
  let buffer: string = unknown;
  if (snap.bufferedPercent >= 0) {
    buffer = Math.round(snap.bufferedPercent) + '%';
    if (snap.buffering) {
      buffer = text('player_media_info_buffering', buffer + '（缓冲中）', buffer);
    }
  }
  rows.push(new MediaInfoRow(text('player_media_info_buffer', '缓冲'), buffer));
  rows.push(new MediaInfoRow(text('player_media_info_position', '播放位置'), formatTime(snap.positionMs)));
  rows.push(new MediaInfoRow(text('player_media_info_engine', '引擎'),
    text('player_media_info_engine_value', 'Engine A（AVPlayer）')));
  rows.push(new MediaInfoRow(text('player_media_info_decoding', '解码'),
    text('player_media_info_decoding_value', '由系统自动选择（硬/软由系统决定）')));
  rows.push(new MediaInfoRow(text('player_media_info_path', '路径'), sanitizedSourcePath(input.spec, input.title, text)));
  return rows;
}

function clampMs(value: number, min: number, max: number): number {
  if (!Number.isFinite(value)) {
    return min;
  }
  return Math.max(min, Math.min(max, Math.round(value)));
}

// ---------------------------------------------------------------------------
// Chapters: local MP4 chpl + MKV EBML Chapters
// ---------------------------------------------------------------------------

const CHAPTER_MAX_PAYLOAD_BYTES: number = 16 * 1024 * 1024;
const CHAPTER_MAX_COUNT: number = 1000;
const CHAPTER_PARSE_TIMEOUT_MS: number = 2500;

export class ChapterInfo {
  startMs: number = 0;
  endMs: number = -1;
  title: string = '';

  constructor(startMs: number, endMs: number, title: string) {
    this.startMs = startMs;
    this.endMs = endMs;
    this.title = title;
  }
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

/** In-memory source used for packaged rawfiles (small, already in HAP). */
export class MemoryChapterSource implements ChapterSource {
  private bytes: Uint8Array;

  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  size(): number {
    return this.bytes.length;
  }

  async read(offset: number, length: number): Promise<Uint8Array> {
    const start: number = Math.max(0, Math.min(this.bytes.length, Math.round(offset)));
    const end: number = Math.max(start, Math.min(this.bytes.length, start + length));
    return this.bytes.slice(start, end);
  }
}

/**
 * Random-access byte source over an open fd. `baseOffset` is the rawfile
 * start inside the HAP; for a normal file it is 0. Reads use lseek so the
 * caller controls the shared file pointer explicitly.
 */
export class FdChapterSource implements ChapterSource {
  fd: number;
  baseOffset: number;
  length: number;
  private lastStart: number = -1;
  private lastBytes: Uint8Array = new Uint8Array(0);

  constructor(fd: number, baseOffset: number, length: number) {
    this.fd = fd;
    this.baseOffset = Math.max(0, baseOffset);
    this.length = Math.max(0, length);
  }

  size(): number {
    return this.length;
  }

  async read(offset: number, length: number): Promise<Uint8Array> {
    const start: number = Math.max(0, Math.min(this.length, Math.round(offset)));
    const want: number = Math.max(0, Math.min(length, this.length - start));
    if (want === 0) {
      return new Uint8Array(0);
    }
    // Reuse the previous read for the common "header then box at the same
    // offset" pattern; the parser otherwise reads forward only.
    if (this.lastStart >= 0 && start >= this.lastStart &&
      start + want <= this.lastStart + this.lastBytes.length) {
      return this.lastBytes.slice(start - this.lastStart, start - this.lastStart + want);
    }
    // @ohos.file.fs read options.offset is an absolute file offset (pread
    // semantics). Passing a pointer-relative delta here made the MP4 top-level
    // scan read 16 bytes behind and miss moov. The caller rewinds the fd to 0
    // after parsing, so this source does not manage the shared pointer.
    const absolute: number = this.baseOffset + start;
    const buffer: ArrayBuffer = new ArrayBuffer(want);
    const read: number = await fs.read(this.fd, buffer, { offset: absolute, length: want });
    const result: Uint8Array = new Uint8Array(buffer, 0, Math.max(0, Math.min(read, want)));
    this.lastStart = start;
    this.lastBytes = result;
    return result;
  }
}

/**
 * Parses local MP4 (`moov/udta/chpl`) and MKV (`Segment/Chapters`) chapter
 * metadata. Remote sources are intentionally not parsed in this round.
 * Never fabricates chapters: no metadata -> supported=false + a reason.
 */
export async function parseChaptersFromSource(source: ChapterSource,
  durationMs: number): Promise<ChapterParseResult> {
  const result: ChapterParseResult = new ChapterParseResult();
  const startedAt: number = Date.now();
  try {
    const head: Uint8Array = await source.read(0, 16);
    if (isMp4Head(head)) {
      result.container = 'mp4';
      await parseMp4Chapters(source, result, startedAt);
    } else if (isMkvHead(head)) {
      result.container = 'mkv';
      await parseMkvChapters(source, result, startedAt);
    } else {
      result.reason = '当前源不支持章节（未识别容器）';
    }
  } catch (err) {
    result.chapters = [];
    result.supported = false;
    result.reason = '章节解析失败，已降级';
  }
  if (result.chapters.length > 0) {
    result.supported = true;
    result.reason = '已解析 ' + result.chapters.length + ' 个章节';
    fillChapterEnds(result.chapters, durationMs);
  } else if (result.reason.length === 0) {
    result.reason = '当前源没有章节信息';
  }
  return result;
}

function fillChapterEnds(chapters: ChapterInfo[], durationMs: number): void {
  for (let i = 0; i < chapters.length; i++) {
    const chapter: ChapterInfo = chapters[i];
    if (chapter.title.length === 0) {
      chapter.title = '章节 ' + (i + 1);
    }
    if (chapter.endMs <= chapter.startMs) {
      if (i + 1 < chapters.length) {
        chapter.endMs = chapters[i + 1].startMs;
      } else if (durationMs > chapter.startMs) {
        chapter.endMs = durationMs;
      }
    }
  }
}

function isMp4Head(head: Uint8Array): boolean {
  return head.length >= 8 && head[4] === 0x66 && head[5] === 0x74 &&
    head[6] === 0x79 && head[7] === 0x70;
}

function isMkvHead(head: Uint8Array): boolean {
  return head.length >= 4 && head[0] === 0x1A && head[1] === 0x45 &&
    head[2] === 0xDF && head[3] === 0xA3;
}

// ---------------------------- MP4 ----------------------------

class Mp4Box {
  type: string = '';
  headerSize: number = 8;
  size: number = 0;
  payloadStart: number = 0;
  payloadEnd: number = 0;
}

function ascii4(bytes: Uint8Array, offset: number): string {
  let text: string = '';
  for (let i = 0; i < 4; i++) {
    const code: number = bytes[offset + i];
    text += (code >= 0x20 && code <= 0x7E) ? String.fromCharCode(code) : '?';
  }
  return text;
}

function readUint64Be(bytes: Uint8Array, offset: number): number {
  let value: number = 0;
  for (let i = 0; i < 8; i++) {
    value = value * 256 + bytes[offset + i];
  }
  return value;
}

async function readMp4Box(source: ChapterSource, pos: number, end: number): Promise<Mp4Box | undefined> {
  if (pos + 8 > end) {
    return undefined;
  }
  const head: Uint8Array = await source.read(pos, 16);
  if (head.length < 8) {
    return undefined;
  }
  let size: number = readUint32Be(head, 0);
  const type: string = ascii4(head, 4);
  let headerSize: number = 8;
  if (size === 1) {
    if (head.length < 16) {
      return undefined;
    }
    size = readUint64Be(head, 8);
    headerSize = 16;
  } else if (size === 0) {
    size = end - pos;
  }
  if (size < headerSize) {
    return undefined;
  }
  const box: Mp4Box = new Mp4Box();
  box.type = type;
  box.headerSize = headerSize;
  box.size = size;
  box.payloadStart = pos + headerSize;
  box.payloadEnd = Math.min(end, pos + size);
  // Zero-payload boxes (e.g. `free` size 8) are valid and must not stop the
  // top-level scan before `moov`.
  return box.payloadEnd >= box.payloadStart ? box : undefined;
}

function readUint32Be(bytes: Uint8Array, offset: number): number {
  return ((bytes[offset] * 256 + bytes[offset + 1]) * 256 + bytes[offset + 2]) * 256 +
    bytes[offset + 3];
}

function isMp4Container(type: string): boolean {
  return type === 'moov' || type === 'udta' || type === 'trak' || type === 'mdia' ||
    type === 'minf' || type === 'stbl' || type === 'edts' || type === 'dinf' ||
    type === 'meta' || type === 'ilst' || type === 'moof' || type === 'traf';
}

async function findMp4Box(source: ChapterSource, start: number, end: number,
  target: string, depth: number): Promise<Mp4Box | undefined> {
  if (depth > 6) {
    return undefined;
  }
  let pos: number = start;
  let guard: number = 0;
  while (pos + 8 <= end && guard < 512) {
    guard++;
    const box: Mp4Box | undefined = await readMp4Box(source, pos, end);
    if (box === undefined) {
      return undefined;
    }
    if (box.type === target) {
      return box;
    }
    if (isMp4Container(box.type)) {
      const found: Mp4Box | undefined =
        await findMp4Box(source, box.payloadStart, box.payloadEnd, target, depth + 1);
      if (found !== undefined) {
        return found;
      }
    }
    if (box.payloadEnd <= pos) {
      return undefined;
    }
    pos = box.payloadEnd;
  }
  return undefined;
}

async function parseMp4Chapters(source: ChapterSource, result: ChapterParseResult,
  startedAt: number): Promise<void> {
  const fileSize: number = source.size();
  let pos: number = 0;
  let moov: Mp4Box | undefined = undefined;
  let guard: number = 0;
  while (pos + 8 <= fileSize && guard < 64) {
    guard++;
    const box: Mp4Box | undefined = await readMp4Box(source, pos, fileSize);
    if (box === undefined) {
      result.debug += 'stop@' + pos + ';';
      break;
    }
    result.debug += box.type + '@' + pos + '/' + box.size + ';';
    if (box.type === 'moov') {
      moov = box;
      break;
    }
    pos = box.payloadEnd;
  }
  if (moov === undefined) {
    result.reason = '当前源没有章节信息（MP4 未找到 moov）';
    return;
  }
  if (Date.now() - startedAt > CHAPTER_PARSE_TIMEOUT_MS) {
    result.reason = '章节解析超时，已降级';
    return;
  }
  const chpl: Mp4Box | undefined =
    await findMp4Box(source, moov.payloadStart, moov.payloadEnd, 'chpl', 0);
  if (chpl === undefined) {
    result.reason = '当前源没有章节信息（MP4 未发现 chpl 章节）';
    return;
  }
  const payloadLength: number = Math.min(CHAPTER_MAX_PAYLOAD_BYTES,
    chpl.payloadEnd - chpl.payloadStart);
  const payload: Uint8Array = await source.read(chpl.payloadStart, payloadLength);
  if (payload.length < 9) {
    result.reason = '当前源没有章节信息（chpl 为空）';
    return;
  }
  if (payload[0] !== 1) {
    result.reason = '当前源没有章节信息（chpl 版本不支持）';
    return;
  }
  const chapters: ChapterInfo[] = parseChplPayload(payload);
  if (chapters.length === 0) {
    result.reason = '当前源没有章节信息（chpl 为空）';
    return;
  }
  result.chapters = chapters;
}

function parseChplPayload(payload: Uint8Array): ChapterInfo[] {
  const chapters: ChapterInfo[] = [];
  let pos: number = 8;
  if (pos >= payload.length) {
    return chapters;
  }
  const count: number = payload[pos];
  pos++;
  for (let i = 0; i < count && i < CHAPTER_MAX_COUNT; i++) {
    if (pos + 9 > payload.length) {
      break;
    }
    const start100ns: number = readUint64Be(payload, pos);
    pos += 8;
    const titleLength: number = payload[pos];
    pos++;
    if (pos + titleLength > payload.length) {
      break;
    }
    const title: string = utf8Decode(payload.slice(pos, pos + titleLength));
    pos += titleLength;
    chapters.push(new ChapterInfo(Math.round(start100ns / 10000), -1,
      title.length > 0 ? title : '章节 ' + (i + 1)));
  }
  return chapters;
}

// ---------------------------- MKV ----------------------------

class EbmlElement {
  id: number = 0;
  headerSize: number = 0;
  unknownSize: boolean = false;
  payloadStart: number = 0;
  payloadEnd: number = 0;
}

function parseEbmlHeaderBytes(bytes: Uint8Array, pos: number, end: number): EbmlElement | undefined {
  if (pos + 2 > end) {
    return undefined;
  }
  const first: number = bytes[pos];
  let idLength: number = 1;
  if ((first & 0x80) === 0) {
    if ((first & 0x40) !== 0) {
      idLength = 2;
    } else if ((first & 0x20) !== 0) {
      idLength = 3;
    } else if ((first & 0x10) !== 0) {
      idLength = 4;
    } else {
      return undefined;
    }
  }
  if (pos + idLength + 1 > end) {
    return undefined;
  }
  let id: number = 0;
  for (let i = 0; i < idLength; i++) {
    id = id * 256 + bytes[pos + i];
  }
  const sizeFirst: number = bytes[pos + idLength];
  let sizeLength: number = 1;
  while (sizeLength <= 8 && (sizeFirst & (0x80 >> (sizeLength - 1))) === 0) {
    sizeLength++;
  }
  if (sizeLength > 8 || pos + idLength + sizeLength > end) {
    return undefined;
  }
  let size: number = sizeFirst & (0xFF >> sizeLength);
  let allOnes: boolean = size === (0xFF >> sizeLength);
  for (let i = 1; i < sizeLength; i++) {
    const b: number = bytes[pos + idLength + i];
    size = size * 256 + b;
    if (b !== 0xFF) {
      allOnes = false;
    }
  }
  const element: EbmlElement = new EbmlElement();
  element.id = id;
  element.headerSize = idLength + sizeLength;
  element.unknownSize = allOnes;
  element.payloadStart = pos + element.headerSize;
  element.payloadEnd = allOnes ? end : Math.min(end, element.payloadStart + size);
  return element.payloadEnd >= element.payloadStart ? element : undefined;
}

async function readEbmlHeader(source: ChapterSource, pos: number,
  end: number): Promise<EbmlElement | undefined> {
  if (pos + 2 > end) {
    return undefined;
  }
  const head: Uint8Array = await source.read(pos, 16);
  if (head.length < 2) {
    return undefined;
  }
  const local: EbmlElement | undefined = parseEbmlHeaderBytes(head, 0, head.length);
  if (local === undefined) {
    return undefined;
  }
  const element: EbmlElement = new EbmlElement();
  element.id = local.id;
  element.headerSize = local.headerSize;
  element.unknownSize = local.unknownSize;
  element.payloadStart = pos + local.headerSize;
  element.payloadEnd = local.unknownSize ? end :
    Math.min(end, element.payloadStart + (local.payloadEnd - local.payloadStart));
  return element.payloadEnd >= element.payloadStart ? element : undefined;
}

async function parseMkvChapters(source: ChapterSource, result: ChapterParseResult,
  startedAt: number): Promise<void> {
  const fileSize: number = source.size();
  let pos: number = 0;
  let header: EbmlElement | undefined = await readEbmlHeader(source, pos, fileSize);
  if (header === undefined || header.id !== 0x1A45DFA3) {
    result.reason = '当前源没有章节信息（MKV 头无效）';
    return;
  }
  pos = header.payloadEnd;
  header = await readEbmlHeader(source, pos, fileSize);
  if (header === undefined || header.id !== 0x18538067) {
    result.reason = '当前源没有章节信息（MKV Segment 缺失）';
    return;
  }
  const segmentStart: number = header.payloadStart;
  const segmentEnd: number = header.unknownSize ? fileSize : header.payloadEnd;
  pos = segmentStart;
  let guard: number = 0;
  while (pos < segmentEnd && guard < 20000) {
    guard++;
    if (Date.now() - startedAt > CHAPTER_PARSE_TIMEOUT_MS) {
      result.reason = '章节解析超时，已降级';
      return;
    }
    const child: EbmlElement | undefined = await readEbmlHeader(source, pos, segmentEnd);
    if (child === undefined) {
      break;
    }
    if (child.id === 0x1043A770) {
      if (child.unknownSize) {
        result.reason = '当前源没有章节信息（MKV Chapters 大小未知）';
        return;
      }
      const payloadLength: number = Math.min(CHAPTER_MAX_PAYLOAD_BYTES,
        child.payloadEnd - child.payloadStart);
      const payload: Uint8Array = await source.read(child.payloadStart, payloadLength);
      const chapters: ChapterInfo[] = parseMkvChapterPayload(payload);
      if (chapters.length === 0) {
        result.reason = '当前源没有章节信息（MKV Chapters 为空）';
      } else {
        result.chapters = chapters;
      }
      return;
    }
    if (child.unknownSize || child.payloadEnd <= pos) {
      result.reason = '当前源没有章节信息（MKV 未知大小元素）';
      return;
    }
    pos = child.payloadEnd;
  }
  result.reason = '当前源没有章节信息（MKV 未发现 Chapters）';
}

function parseMkvChapterPayload(payload: Uint8Array): ChapterInfo[] {
  const chapters: ChapterInfo[] = [];
  let pos: number = 0;
  let guard: number = 0;
  while (pos + 2 <= payload.length && guard < 20000) {
    guard++;
    const element: EbmlElement | undefined = parseEbmlHeaderBytes(payload, pos, payload.length);
    if (element === undefined) {
      break;
    }
    if (element.id === 0x45B9) {
      const edition: ChapterInfo[] =
        parseMkvEdition(payload, element.payloadStart, element.payloadEnd, 0);
      if (edition.length > 0 && chapters.length === 0) {
        for (let i = 0; i < edition.length && chapters.length < CHAPTER_MAX_COUNT; i++) {
          chapters.push(edition[i]);
        }
      }
    }
    if (element.payloadEnd <= pos) {
      break;
    }
    pos = element.payloadEnd;
  }
  for (let i = 0; i < chapters.length; i++) {
    if (chapters[i].title.length === 0) {
      chapters[i].title = '章节 ' + (i + 1);
    }
  }
  return chapters;
}

function parseMkvEdition(payload: Uint8Array, start: number, end: number,
  depth: number): ChapterInfo[] {
  const chapters: ChapterInfo[] = [];
  if (depth > 6) {
    return chapters;
  }
  let pos: number = start;
  let guard: number = 0;
  while (pos + 2 <= end && guard < 10000) {
    guard++;
    const element: EbmlElement | undefined = parseEbmlHeaderBytes(payload, pos, end);
    if (element === undefined) {
      break;
    }
    if (element.id === 0xB6) {
      const chapter: ChapterInfo | undefined =
        parseMkvChapterAtom(payload, element.payloadStart, element.payloadEnd, depth + 1);
      if (chapter !== undefined && chapters.length < CHAPTER_MAX_COUNT) {
        chapters.push(chapter);
      }
    }
    if (element.payloadEnd <= pos) {
      break;
    }
    pos = element.payloadEnd;
  }
  return chapters;
}

function parseMkvChapterAtom(payload: Uint8Array, start: number, end: number,
  depth: number): ChapterInfo | undefined {
  if (depth > 8) {
    return undefined;
  }
  let startNs: number = -1;
  let endNs: number = -1;
  let title: string = '';
  let pos: number = start;
  let guard: number = 0;
  while (pos + 2 <= end && guard < 10000) {
    guard++;
    const element: EbmlElement | undefined = parseEbmlHeaderBytes(payload, pos, end);
    if (element === undefined) {
      break;
    }
    if (element.id === 0x91) {
      startNs = readUintBytes(payload, element.payloadStart, element.payloadEnd);
    } else if (element.id === 0x92) {
      endNs = readUintBytes(payload, element.payloadStart, element.payloadEnd);
    } else if (element.id === 0x80) {
      const display: string =
        parseMkvChapterDisplay(payload, element.payloadStart, element.payloadEnd);
      if (title.length === 0 && display.length > 0) {
        title = display;
      }
    }
    if (element.payloadEnd <= pos) {
      break;
    }
    pos = element.payloadEnd;
  }
  if (startNs < 0) {
    return undefined;
  }
  return new ChapterInfo(Math.round(startNs / 1000000),
    endNs >= 0 ? Math.round(endNs / 1000000) : -1, title);
}

function parseMkvChapterDisplay(payload: Uint8Array, start: number, end: number): string {
  let title: string = '';
  let pos: number = start;
  let guard: number = 0;
  while (pos + 2 <= end && guard < 64) {
    guard++;
    const element: EbmlElement | undefined = parseEbmlHeaderBytes(payload, pos, end);
    if (element === undefined) {
      break;
    }
    if (element.id === 0x85) {
      title = utf8Decode(payload.slice(element.payloadStart, element.payloadEnd));
      break;
    }
    if (element.payloadEnd <= pos) {
      break;
    }
    pos = element.payloadEnd;
  }
  return title;
}

function readUintBytes(bytes: Uint8Array, start: number, end: number): number {
  let value: number = 0;
  for (let i = start; i < end && i < bytes.length; i++) {
    value = value * 256 + bytes[i];
  }
  return value;
}

/** Minimal UTF-8 decoder for chapter titles (Chinese/English). */
function utf8Decode(bytes: Uint8Array): string {
  let out: string = '';
  let i: number = 0;
  while (i < bytes.length) {
    const b0: number = bytes[i++];
    if (b0 < 0x80) {
      out += String.fromCharCode(b0);
    } else if ((b0 & 0xE0) === 0xC0 && i < bytes.length) {
      const b1: number = bytes[i++] & 0x3F;
      out += String.fromCharCode(((b0 & 0x1F) << 6) | b1);
    } else if ((b0 & 0xF0) === 0xE0 && i + 1 < bytes.length) {
      const b1: number = bytes[i++] & 0x3F;
      const b2: number = bytes[i++] & 0x3F;
      out += String.fromCharCode(((b0 & 0x0F) << 12) | (b1 << 6) | b2);
    } else if ((b0 & 0xF8) === 0xF0 && i + 2 < bytes.length) {
      const b1: number = bytes[i++] & 0x3F;
      const b2: number = bytes[i++] & 0x3F;
      const b3: number = bytes[i++] & 0x3F;
      let codePoint: number = ((b0 & 0x07) << 18) | (b1 << 12) | (b2 << 6) | b3;
      if (codePoint > 0x10FFFF) {
        codePoint = 0xFFFD;
      }
      if (codePoint > 0xFFFF) {
        codePoint -= 0x10000;
        out += String.fromCharCode(0xD800 + (codePoint >> 10));
        out += String.fromCharCode(0xDC00 + (codePoint & 0x3FF));
      } else {
        out += String.fromCharCode(codePoint);
      }
    } else {
      out += '�';
    }
  }
  return out;
}
