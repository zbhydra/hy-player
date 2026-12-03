import { TrackInfo, TrackKind } from '../../core/player/PlayerTypes';

/** Formats a media time as m:ss, or h:mm:ss when the value reaches one hour. */
export function formatTime(ms: number): string {
  if (ms < 0 || !Number.isFinite(ms)) {
    return '--:--';
  }
  const totalSeconds: number = Math.floor(ms / 1000);
  const hours: number = Math.floor(totalSeconds / 3600);
  const minutes: number = Math.floor((totalSeconds % 3600) / 60);
  const seconds: number = totalSeconds % 60;
  const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
  if (hours > 0) {
    return hours + ':' + pad(minutes) + ':' + pad(seconds);
  }
  return minutes + ':' + pad(seconds);
}

/** Keeps current/total time codes aligned when the duration is one hour or more. */
export function formatTimeWithDuration(ms: number, durationMs: number): string {
  if (durationMs >= 3600000 && ms >= 0) {
    const totalSeconds: number = Math.floor(ms / 1000);
    const hours: number = Math.floor(totalSeconds / 3600);
    const minutes: number = Math.floor((totalSeconds % 3600) / 60);
    const seconds: number = totalSeconds % 60;
    const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
    return hours + ':' + pad(minutes) + ':' + pad(seconds);
  }
  return formatTime(ms);
}

export function formatSpeed(rate: number): string {
  if (!Number.isFinite(rate) || rate <= 0) {
    return '1.0x';
  }
  const rounded: number = Math.round(rate * 100) / 100;
  if (Math.abs(rounded - Math.round(rounded)) < 0.001) {
    return rounded.toFixed(1) + 'x';
  }
  return (Math.abs(rounded * 10 - Math.round(rounded * 10)) < 0.001
    ? rounded.toFixed(1)
    : rounded.toFixed(2)) + 'x';
}

export function formatPercent(value: number): string {
  const clamped: number = Math.max(0, Math.min(1, value));
  return Math.round(clamped * 100) + '%';
}

export function formatSeekDelta(deltaMs: number): string {
  const sign: string = deltaMs < 0 ? '-' : '+';
  return sign + formatTime(Math.abs(deltaMs));
}

export function clamp(value: number, min: number, max: number): number {
  if (max < min) {
    return min;
  }
  return Math.max(min, Math.min(max, value));
}

export function audioTrackLabel(track: TrackInfo, ordinal: number): string {
  const parts: string[] = [];
  if (track.language.length > 0 && track.language !== 'und' && track.language !== '-') {
    parts.push(track.language);
  }
  if (track.name.length > 0) {
    parts.push(track.name);
  }
  if (track.mime.length > 0) {
    parts.push(track.mime.replace('audio/', ''));
  }
  if (parts.length === 0) {
    parts.push('音轨 ' + ordinal);
  }
  return parts.join(' · ');
}

export function subtitleTrackLabel(track: TrackInfo, ordinal: number): string {
  const parts: string[] = [];
  if (track.language.length > 0 && track.language !== 'und' && track.language !== '-') {
    parts.push(track.language);
  }
  if (track.name.length > 0) {
    parts.push(track.name);
  }
  if (parts.length === 0) {
    parts.push('内封字幕 ' + ordinal);
  }
  return parts.join(' · ');
}

export function trackKindText(kind: TrackKind): string {
  if (kind === TrackKind.AUDIO) {
    return '音频';
  }
  if (kind === TrackKind.SUBTITLE) {
    return '字幕';
  }
  if (kind === TrackKind.VIDEO) {
    return '视频';
  }
  return '其他';
}

export function stateLabel(state: string): string {
  if (state === 'preparing' || state === 'ready' || state === 'idle') {
    return '加载中';
  }
  if (state === 'buffering') {
    return '缓冲中';
  }
  if (state === 'playing') {
    return '播放中';
  }
  if (state === 'paused') {
    return '已暂停';
  }
  if (state === 'seeking') {
    return '定位中';
  }
  if (state === 'ended') {
    return '播放结束';
  }
  if (state === 'error') {
    return '播放错误';
  }
  if (state === 'releasing' || state === 'released') {
    return '正在关闭';
  }
  return state;
}

export function oneLine(text: string): string {
  return text.replace(/\s+/g, ' ').trim();
}
