import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EmbeddedSubtitleCue, EmbeddedSubtitleSnapshot } from '../../core/player/EmbeddedSubtitleState';
import {
  SubtitleDemo,
  SubtitleDemoFiles,
  SubtitleCue,
  SubtitleLine,
  SubtitleRun,
  SubtitleFormat,
  SubtitleFrame,
  SubtitleLimits,
  SubtitleSourceKind,
  SubtitleStyleConfig,
  SubtitleTrack,
  SubtitleTrackDisplay,
  SubtitleTrackStatus
} from './SubtitleTypes';
import { SubtitleIndex } from './SubtitleIndex';
import {
  SubtitleParseResult,
  SubtitleParser
} from './SubtitleParser';
import { SubtitleEncodings } from './SubtitleEncoding';
import { SubtitlePickedFile, SubtitleFileLoader } from './SubtitleFileLoader';
import {
  SubtitlePreferences,
  SubtitlePrefsState
} from './SubtitlePreferences';

const DOMAIN: number = 0x0000;
const TAG: string = 'Subtitles';
export const SUBTITLE_TARGET_PRIMARY: number = 0;
export const SUBTITLE_TARGET_SECONDARY: number = 1;

export class SubtitleLoadResult {
  status: SubtitleTrackStatus = new SubtitleTrackStatus();
  warning: string = '';
  parseMs: number = 0;
  format: SubtitleFormat = SubtitleFormat.UNKNOWN;
  encoding: string = '';
  cueCount: number = 0;
}

/**
 * Runtime owner for the two subtitle tracks. The parser is pure; this class
 * handles file IO, per-media preferences, offsets, dual mode and the derived
 * display used by PlayerPage.
 */
export class SubtitleController {
  private context: common.UIAbilityContext;
  private prefs: SubtitlePreferences;
  private fileKey: string = '';
  private primaryValue: SubtitleTrack = new SubtitleTrack();
  private secondaryValue: SubtitleTrack = new SubtitleTrack();
  private primaryBytes: Uint8Array | undefined = undefined;
  private secondaryBytes: Uint8Array | undefined = undefined;
  private primaryRef: string = '';
  private secondaryRef: string = '';
  private primaryEncodingChoice: string = SubtitleEncodings.AUTO;
  private secondaryEncodingChoice: string = SubtitleEncodings.AUTO;
  private styleValue: SubtitleStyleConfig = new SubtitleStyleConfig();
  private dualValue: boolean = false;
  private primaryOffsetMs: number = 0;
  private secondaryOffsetMs: number = 0;
  private embeddedSource: EmbeddedSubtitleCue | undefined = undefined;
  private embeddedTrack: SubtitleTrack = new SubtitleTrack();

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.prefs = new SubtitlePreferences(context);
  }

  setFileKey(fileKey: string): void {
    const nextKey: string = fileKey.length > 0 ? fileKey : 'default';
    const switched: boolean = this.fileKey !== nextKey;
    if (this.fileKey.length > 0 && switched) {
      this.savePrefs();
    }
    this.fileKey = nextKey;
    if (switched) {
      // Do not leak the previous media's subtitles into the new source, and do
      // not let a still-ready track block restoring the new media's saved ref.
      this.primaryValue = new SubtitleTrack();
      this.secondaryValue = new SubtitleTrack();
      this.primaryBytes = undefined;
      this.secondaryBytes = undefined;
      this.primaryRef = '';
      this.secondaryRef = '';
      this.primaryEncodingChoice = SubtitleEncodings.AUTO;
      this.secondaryEncodingChoice = SubtitleEncodings.AUTO;
    }
    const state: SubtitlePrefsState = this.prefs.load(this.fileKey);
    this.applyPrefs(state);
    hilog.info(DOMAIN, TAG, 'FILE key=%{public}s switched=%{public}s dual=%{public}s offset=%{public}d/%{public}d',
      this.fileKey, switched ? 'true' : 'false', state.dual ? 'on' : 'off',
      state.primaryOffsetMs, state.secondaryOffsetMs);
  }

  async restoreSavedTracks(): Promise<void> {
    const key: string = this.fileKey;
    await this.restoreSavedTrack(SUBTITLE_TARGET_PRIMARY, key);
    await this.restoreSavedTrack(SUBTITLE_TARGET_SECONDARY, key);
  }

  /**
   * Restore one saved reference, replacing whatever is currently loaded. The
   * key/ref checks discard the result when the media or the user's selection
   * changed while the asynchronous read was in flight.
   */
  private async restoreSavedTrack(target: number, key: string): Promise<void> {
    const ref: string = target === SUBTITLE_TARGET_PRIMARY ? this.primaryRef : this.secondaryRef;
    if (ref.length === 0) {
      return;
    }
    try {
      const picked: SubtitlePickedFile = await this.readRef(ref);
      const currentRef: string = target === SUBTITLE_TARGET_PRIMARY ?
        this.primaryRef : this.secondaryRef;
      if (this.fileKey !== key || currentRef !== ref) {
        return;
      }
      const choice: string = target === SUBTITLE_TARGET_PRIMARY ?
        this.primaryEncodingChoice : this.secondaryEncodingChoice;
      const source: SubtitleSourceKind = ref.startsWith('uri:') ?
        SubtitleSourceKind.EXTERNAL : SubtitleSourceKind.DEMO;
      await this.applyBytes(target, picked.bytes, picked.name, choice, source, ref, false);
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'restore subtitle skipped target=%{public}d', target);
    }
  }

  async loadDemo(target: number, demo: SubtitleDemo): Promise<SubtitleLoadResult> {
    const picked: SubtitlePickedFile = await SubtitleFileLoader.readRawfile(
      this.context, demo.rawfile);
    return this.applyBytes(target, picked.bytes, demo.rawfile, SubtitleEncodings.AUTO,
      SubtitleSourceKind.DEMO, 'raw:' + demo.rawfile, true, demo.label);
  }

  async loadPicked(target: number, picked: SubtitlePickedFile): Promise<SubtitleLoadResult> {
    return this.applyBytes(target, picked.bytes, picked.name, SubtitleEncodings.AUTO,
      SubtitleSourceKind.EXTERNAL, picked.ref, true);
  }

  async setEncoding(target: number, choice: string): Promise<SubtitleLoadResult> {
    const bytes: Uint8Array | undefined = target === SUBTITLE_TARGET_PRIMARY ?
      this.primaryBytes : this.secondaryBytes;
    const track: SubtitleTrack = target === SUBTITLE_TARGET_PRIMARY ?
      this.primaryValue : this.secondaryValue;
    if (bytes === undefined || !track.ready()) {
      throw new Error('请先加载字幕文件');
    }
    const ref: string = target === SUBTITLE_TARGET_PRIMARY ? this.primaryRef : this.secondaryRef;
    const source: SubtitleSourceKind = track.source;
    return this.applyBytes(target, bytes, track.fileName, choice, source, ref, true,
      track.label);
  }

  clear(target: number): void {
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.primaryValue = new SubtitleTrack();
      this.primaryBytes = undefined;
      this.primaryRef = '';
      this.primaryEncodingChoice = SubtitleEncodings.AUTO;
    } else {
      this.secondaryValue = new SubtitleTrack();
      this.secondaryBytes = undefined;
      this.secondaryRef = '';
      this.secondaryEncodingChoice = SubtitleEncodings.AUTO;
    }
    this.savePrefs();
    hilog.info(DOMAIN, TAG, 'CLEAR target=%{public}d', target);
  }

  clearAll(): void {
    this.primaryValue = new SubtitleTrack();
    this.secondaryValue = new SubtitleTrack();
    this.primaryBytes = undefined;
    this.secondaryBytes = undefined;
    this.primaryRef = '';
    this.secondaryRef = '';
    this.dualValue = false;
    this.primaryEncodingChoice = SubtitleEncodings.AUTO;
    this.secondaryEncodingChoice = SubtitleEncodings.AUTO;
    this.savePrefs();
    hilog.info(DOMAIN, TAG, '%{public}s', 'CLEAR all');
  }

  setDual(enabled: boolean): void {
    this.dualValue = enabled;
    this.savePrefs();
    hilog.info(DOMAIN, TAG, 'DUAL enabled=%{public}s', enabled ? 'true' : 'false');
  }

  setOffset(target: number, offsetMs: number): void {
    const clamped: number = Math.max(SubtitleLimits.OFFSET_MIN_MS,
      Math.min(SubtitleLimits.OFFSET_MAX_MS, Math.round(offsetMs)));
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.primaryOffsetMs = clamped;
      this.primaryValue.offsetMs = clamped;
    } else {
      this.secondaryOffsetMs = clamped;
      this.secondaryValue.offsetMs = clamped;
    }
    this.savePrefs();
    hilog.info(DOMAIN, TAG, 'OFFSET target=%{public}d value=%{public}d', target, clamped);
  }

  adjustOffset(target: number, deltaMs: number): number {
    const current: number = target === SUBTITLE_TARGET_PRIMARY ?
      this.primaryOffsetMs : this.secondaryOffsetMs;
    this.setOffset(target, current + deltaMs);
    return target === SUBTITLE_TARGET_PRIMARY ? this.primaryOffsetMs : this.secondaryOffsetMs;
  }

  resetOffset(target: number): void {
    this.setOffset(target, 0);
  }

  setStyle(style: SubtitleStyleConfig): void {
    this.styleValue = style.copy();
    this.savePrefs();
    hilog.info(DOMAIN, TAG, 'STYLE font=%{public}f color=%{public}s outline=%{public}s ' +
      'shadow=%{public}s background=%{public}s position=%{public}s',
      this.styleValue.fontScalePct, this.styleValue.color,
      this.styleValue.outline ? 'on' : 'off',
      this.styleValue.shadow ? 'on' : 'off',
      this.styleValue.background ? 'on' : 'off',
      this.styleValue.position);
  }

  getStyle(): SubtitleStyleConfig {
    return this.styleValue.copy();
  }

  isDual(): boolean {
    return this.dualValue;
  }

  offsetOf(target: number): number {
    return target === SUBTITLE_TARGET_PRIMARY ? this.primaryOffsetMs : this.secondaryOffsetMs;
  }

  encodingChoiceOf(target: number): string {
    return target === SUBTITLE_TARGET_PRIMARY ?
      this.primaryEncodingChoice : this.secondaryEncodingChoice;
  }

  refOf(target: number): string {
    return target === SUBTITLE_TARGET_PRIMARY ? this.primaryRef : this.secondaryRef;
  }

  status(target: number): SubtitleTrackStatus {
    const track: SubtitleTrack = target === SUBTITLE_TARGET_PRIMARY ?
      this.primaryValue : this.secondaryValue;
    const status: SubtitleTrackStatus = new SubtitleTrackStatus();
    status.label = track.label;
    status.meta = track.meta();
    status.ready = track.ready();
    status.source = track.source;
    status.fileName = track.fileName;
    status.format = track.format;
    status.encoding = track.encoding;
    status.cueCount = track.cues.length;
    status.embeddedIndex = track.embeddedIndex;
    return status;
  }

  ready(target: number): boolean {
    return (target === SUBTITLE_TARGET_PRIMARY ? this.primaryValue : this.secondaryValue).ready();
  }

  hasAny(): boolean {
    return this.primaryValue.ready() || this.secondaryValue.ready();
  }

  refresh(timeMs: number, embedded: EmbeddedSubtitleSnapshot = new EmbeddedSubtitleSnapshot(),
    preferFile: boolean = false): SubtitleFrame {
    const startedAt: number = Date.now();
    const frame: SubtitleFrame = new SubtitleFrame();
    const displayEmbedded: boolean = embedded.hasTimedText && !preferFile;
    if (displayEmbedded) {
      this.applyEmbeddedCue(embedded);
      frame.primary = SubtitleIndex.buildDisplay(this.embeddedTrack, timeMs, this.styleValue);
    } else {
      if (this.embeddedSource !== undefined || this.embeddedTrack.embeddedIndex >= 0) {
        this.embeddedSource = undefined;
        this.embeddedTrack = new SubtitleTrack();
      }
      frame.primary = SubtitleIndex.buildDisplay(this.primaryValue, timeMs, this.styleValue);
    }
    if ((!displayEmbedded || !embedded.blocksExternal) && this.dualValue && this.secondaryValue.ready()) {
      frame.secondary = SubtitleIndex.buildDisplay(this.secondaryValue, timeMs, this.styleValue);
    }
    frame.signature = frame.primary.signature() + '||' + frame.secondary.signature();
    frame.lookupMs = Math.max(0, Date.now() - startedAt);
    return frame;
  }

  private applyEmbeddedCue(embedded: EmbeddedSubtitleSnapshot): void {
    const source: EmbeddedSubtitleCue | undefined = embedded.cue;
    if (source === this.embeddedSource && this.embeddedTrack.embeddedIndex === embedded.trackIndex) {
      return;
    }
    this.embeddedSource = source;
    const track: SubtitleTrack = new SubtitleTrack();
    track.source = SubtitleSourceKind.EMBEDDED;
    track.embeddedIndex = embedded.trackIndex;
    if (source !== undefined) {
      const cue: SubtitleCue = new SubtitleCue();
      cue.startMs = source.startMs;
      cue.endMs = source.endMs;
      const lines: string[] = source.text.split('\n');
      for (let index: number = 0; index < lines.length; index++) {
        const line: SubtitleLine = new SubtitleLine();
        line.runs.push(new SubtitleRun(lines[index]));
        cue.lines.push(line);
      }
      if (cue.plainText().trim().length > 0) {
        track.cues.push(cue);
        track.maxDurationMs = cue.endMs - cue.startMs;
      }
    }
    this.embeddedTrack = track;
  }

  private async applyBytes(target: number, bytes: Uint8Array, fileName: string,
    encoding: string, source: SubtitleSourceKind, ref: string, persist: boolean,
    labelOverride: string = ''): Promise<SubtitleLoadResult> {
    const startedAt: number = Date.now();
    const result: SubtitleParseResult = SubtitleParser.parse(fileName, bytes, encoding);
    result.track.source = source;
    result.track.label = labelOverride.length > 0 ? labelOverride : fileName;
    result.track.embeddedIndex = -1;
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.primaryValue = result.track;
      this.primaryBytes = bytes;
      this.primaryRef = ref;
      this.primaryEncodingChoice = encoding;
      this.primaryValue.offsetMs = this.primaryOffsetMs;
    } else {
      this.secondaryValue = result.track;
      this.secondaryBytes = bytes;
      this.secondaryRef = ref;
      this.secondaryEncodingChoice = encoding;
      this.secondaryValue.offsetMs = this.secondaryOffsetMs;
    }
    if (persist) {
      this.savePrefs();
    }
    const load: SubtitleLoadResult = new SubtitleLoadResult();
    load.status = this.status(target);
    load.warning = result.track.warning;
    load.parseMs = Math.max(result.parseMs, Date.now() - startedAt);
    load.format = result.format;
    load.encoding = result.decode.encoding;
    load.cueCount = result.track.cues.length;
    hilog.info(DOMAIN, TAG,
      'PARSE target=%{public}d format=%{public}s encoding=%{public}s cues=%{public}d bytes=%{public}d ms=%{public}d',
      target, result.format, result.decode.encoding, result.track.cues.length,
      bytes.length, load.parseMs);
    if (result.track.warning.length > 0) {
      hilog.info(DOMAIN, TAG, 'PARSE warning=%{public}s', result.track.warning);
    }
    return load;
  }

  private async readRef(ref: string): Promise<SubtitlePickedFile> {
    if (ref.startsWith('raw:')) {
      return SubtitleFileLoader.readRawfile(this.context, ref.substring(4));
    }
    if (ref.startsWith('uri:')) {
      return SubtitleFileLoader.readUri(ref.substring(4));
    }
    throw new Error('subtitle reference is not restorable');
  }

  private applyPrefs(state: SubtitlePrefsState): void {
    this.dualValue = state.dual;
    this.primaryOffsetMs = state.primaryOffsetMs;
    this.secondaryOffsetMs = state.secondaryOffsetMs;
    this.primaryEncodingChoice = state.primaryEncoding;
    this.secondaryEncodingChoice = state.secondaryEncoding;
    this.primaryRef = state.primaryRef;
    this.secondaryRef = state.secondaryRef;
    this.styleValue = state.style.copy();
    this.primaryValue.offsetMs = this.primaryOffsetMs;
    this.secondaryValue.offsetMs = this.secondaryOffsetMs;
  }

  private savePrefs(): void {
    if (this.fileKey.length === 0) {
      return;
    }
    const state: SubtitlePrefsState = new SubtitlePrefsState();
    state.dual = this.dualValue;
    state.primaryOffsetMs = this.primaryOffsetMs;
    state.secondaryOffsetMs = this.secondaryOffsetMs;
    state.style = this.styleValue.copy();
    state.primaryRef = this.primaryRef;
    state.secondaryRef = this.secondaryRef;
    state.primaryEncoding = this.primaryEncodingChoice;
    state.secondaryEncoding = this.secondaryEncodingChoice;
    this.prefs.save(this.fileKey, state);
  }
}
