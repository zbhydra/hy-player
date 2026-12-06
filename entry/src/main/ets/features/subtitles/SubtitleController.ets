import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EmbeddedSubtitleCue, EmbeddedSubtitleSnapshot } from '../../core/player/EmbeddedSubtitleState';
import {
  SubtitleCue, SubtitleLine, SubtitleRun, SubtitleFormat, SubtitleFrame, SubtitleLimits,
  SubtitleSourceKind, SubtitleStyleConfig, SubtitleTrack, SubtitleTrackStatus
} from './SubtitleTypes';
import { SubtitleIndex } from './SubtitleIndex';
import { SubtitleParseResult, SubtitleParser } from './SubtitleParser';
import { SubtitleEncodings } from './SubtitleEncoding';
import { SubtitlePickedFile, SubtitleFileLoader } from './SubtitleFileLoader';
import { SubtitlePreferences, SubtitlePrefsState } from './SubtitlePreferences';

const DOMAIN: number = 0x0000;
const TAG: string = 'Subtitles';
export const SUBTITLE_TARGET_PRIMARY: number = 0;
export const SUBTITLE_TARGET_SECONDARY: number = 1;

export class SubtitleLoadResult {
  status: SubtitleTrackStatus = new SubtitleTrackStatus(); warning: string = ''; parseMs: number = 0;
  format: SubtitleFormat = SubtitleFormat.UNKNOWN; encoding: string = ''; cueCount: number = 0;
}

class SubtitleSlot {
  track: SubtitleTrack = new SubtitleTrack();
  bytes: Uint8Array | undefined = undefined;
  ref: string = '';
  encodingChoice: string = SubtitleEncodings.AUTO;
  offsetMs: number = 0;
  reset(): void {
    this.track = new SubtitleTrack(); this.bytes = undefined; this.ref = ''; this.encodingChoice = SubtitleEncodings.AUTO;
  }
}

export class SubtitleController {
  private context: common.UIAbilityContext;
  private prefs: SubtitlePreferences;
  private fileKey: string = '';
  private slots: SubtitleSlot[] = [new SubtitleSlot(), new SubtitleSlot()];
  private styleValue: SubtitleStyleConfig = new SubtitleStyleConfig();
  private dualValue: boolean = false;
  private embeddedSource: EmbeddedSubtitleCue | undefined = undefined;
  private embeddedTrack: SubtitleTrack = new SubtitleTrack();

  constructor(context: common.UIAbilityContext) {
    this.context = context; this.prefs = new SubtitlePreferences(context);
  }

  private slot(target: number): SubtitleSlot { return this.slots[target === SUBTITLE_TARGET_PRIMARY ? 0 : 1]; }

  setFileKey(fileKey: string): void {
    const nextKey: string = fileKey.length > 0 ? fileKey : 'default';
    const switched: boolean = this.fileKey !== nextKey;
    if (this.fileKey.length > 0 && switched) { this.savePrefs(); }
    this.fileKey = nextKey;
    if (switched) { this.slots[0].reset(); this.slots[1].reset(); }
    this.applyPrefs(this.prefs.load(this.fileKey));
  }

  async restoreSavedTracks(): Promise<void> {
    const key: string = this.fileKey;
    await Promise.all([this.restoreSavedTrack(SUBTITLE_TARGET_PRIMARY, key), this.restoreSavedTrack(SUBTITLE_TARGET_SECONDARY, key)]);
  }

  private async restoreSavedTrack(target: number, key: string): Promise<void> {
    const s: SubtitleSlot = this.slot(target);
    const ref: string = s.ref;
    if (ref.length === 0) { return; }
    try {
      const picked: SubtitlePickedFile = ref.startsWith('raw:') ? await SubtitleFileLoader.readRawfile(this.context, ref.substring(4)) :
        (ref.startsWith('uri:') ? await SubtitleFileLoader.readUri(ref.substring(4)) : (() => { throw new Error('unrestorable'); })());
      if (this.fileKey !== key || s.ref !== ref) { return; }
      await this.applyBytes(target, picked.bytes, picked.name, s.encodingChoice,
        ref.startsWith('uri:') ? SubtitleSourceKind.EXTERNAL : SubtitleSourceKind.DEMO, ref, false);
    } catch (_err) { hilog.info(DOMAIN, TAG, 'restore subtitle skipped target=%{public}d', target); }
  }

  async loadPicked(target: number, picked: SubtitlePickedFile): Promise<SubtitleLoadResult> {
    return this.applyBytes(target, picked.bytes, picked.name, SubtitleEncodings.AUTO, SubtitleSourceKind.EXTERNAL, picked.ref, true);
  }

  async setEncoding(target: number, choice: string): Promise<SubtitleLoadResult> {
    const s: SubtitleSlot = this.slot(target);
    if (s.bytes === undefined || !s.track.ready()) { throw new Error('请先加载字幕文件'); }
    return this.applyBytes(target, s.bytes, s.track.fileName, choice, s.track.source, s.ref, true, s.track.label);
  }

  clear(target: number): void { this.slot(target).reset(); this.savePrefs(); }
  clearAll(): void { this.slots[0].reset(); this.slots[1].reset(); this.dualValue = false; this.savePrefs(); }
  setDual(enabled: boolean): void { this.dualValue = enabled; this.savePrefs(); }

  setOffset(target: number, offsetMs: number): void {
    if (!Number.isFinite(offsetMs)) { return; }
    const s: SubtitleSlot = this.slot(target);
    s.offsetMs = Math.max(SubtitleLimits.OFFSET_MIN_MS, Math.min(SubtitleLimits.OFFSET_MAX_MS, Math.round(offsetMs)));
    s.track.offsetMs = s.offsetMs; s.track.invalidateCache();
    this.savePrefs();
  }

  adjustOffset(target: number, deltaMs: number): number {
    const s: SubtitleSlot = this.slot(target);
    if (Number.isFinite(deltaMs)) { this.setOffset(target, s.offsetMs + deltaMs); }
    return s.offsetMs;
  }

  resetOffset(target: number): void { this.setOffset(target, 0); }

  setStyle(style: SubtitleStyleConfig): void {
    this.styleValue = style.copy();
    this.slots[0].track.invalidateCache(); this.slots[1].track.invalidateCache(); this.embeddedTrack.invalidateCache();
    this.savePrefs();
  }

  getStyle(): SubtitleStyleConfig { return this.styleValue.copy(); }
  isDual(): boolean { return this.dualValue; }
  offsetOf(target: number): number { return this.slot(target).offsetMs; }
  encodingChoiceOf(target: number): string { return this.slot(target).encodingChoice; }
  refOf(target: number): string { return this.slot(target).ref; }
  ready(target: number): boolean { return this.slot(target).track.ready(); }
  hasAny(): boolean { return this.slots[0].track.ready() || this.slots[1].track.ready(); }

  status(target: number): SubtitleTrackStatus {
    const t: SubtitleTrack = this.slot(target).track;
    const st: SubtitleTrackStatus = new SubtitleTrackStatus();
    st.label = t.label; st.meta = t.meta(); st.ready = t.ready(); st.source = t.source;
    st.fileName = t.fileName; st.format = t.format; st.encoding = t.encoding;
    st.cueCount = t.cues.length; st.embeddedIndex = t.embeddedIndex;
    return st;
  }

  refresh(timeMs: number, embedded: EmbeddedSubtitleSnapshot = new EmbeddedSubtitleSnapshot(), preferFile: boolean = false): SubtitleFrame {
    const startedAt: number = Date.now();
    const frame: SubtitleFrame = new SubtitleFrame();
    const displayEmbedded: boolean = embedded.hasTimedText && !preferFile;
    if (displayEmbedded) {
      this.applyEmbeddedCue(embedded);
      frame.primary = SubtitleIndex.buildDisplay(this.embeddedTrack, timeMs, this.styleValue);
    } else {
      if (this.embeddedSource !== undefined || this.embeddedTrack.embeddedIndex >= 0) {
        this.embeddedSource = undefined; this.embeddedTrack = new SubtitleTrack();
      }
      frame.primary = SubtitleIndex.buildDisplay(this.slots[0].track, timeMs, this.styleValue);
    }
    if ((!displayEmbedded || !embedded.blocksExternal) && this.dualValue && this.slots[1].track.ready()) {
      frame.secondary = SubtitleIndex.buildDisplay(this.slots[1].track, timeMs, this.styleValue);
    }
    frame.signature = frame.primary.signature() + '||' + frame.secondary.signature();
    frame.lookupMs = Math.max(0, Date.now() - startedAt);
    return frame;
  }

  private applyEmbeddedCue(embedded: EmbeddedSubtitleSnapshot): void {
    const source: EmbeddedSubtitleCue | undefined = embedded.cue;
    if (source === this.embeddedSource && this.embeddedTrack.embeddedIndex === embedded.trackIndex) { return; }
    this.embeddedSource = source;
    const track: SubtitleTrack = new SubtitleTrack();
    track.source = SubtitleSourceKind.EMBEDDED; track.embeddedIndex = embedded.trackIndex;
    if (source !== undefined) {
      const cue: SubtitleCue = new SubtitleCue();
      cue.startMs = Number.isFinite(source.startMs) ? Math.max(0, source.startMs) : 0;
      cue.endMs = Number.isFinite(source.endMs) ? Math.max(cue.startMs, source.endMs) : cue.startMs;
      for (const textLine of source.text.split('\n')) {
        const line: SubtitleLine = new SubtitleLine();
        line.runs.push(new SubtitleRun(textLine));
        cue.lines.push(line);
      }
      if (cue.plainText().trim().length > 0) { track.cues.push(cue); track.maxDurationMs = Math.max(0, cue.endMs - cue.startMs); }
    }
    this.embeddedTrack = track;
  }

  private async applyBytes(target: number, bytes: Uint8Array, fileName: string, encoding: string,
    source: SubtitleSourceKind, ref: string, persist: boolean, labelOverride: string = ''): Promise<SubtitleLoadResult> {
    const startedAt: number = Date.now();
    const res: SubtitleParseResult = SubtitleParser.parse(fileName, bytes, encoding);
    res.track.source = source; res.track.label = labelOverride.length > 0 ? labelOverride : fileName; res.track.embeddedIndex = -1;
    const s: SubtitleSlot = this.slot(target);
    s.track = res.track; s.bytes = bytes; s.ref = ref; s.encodingChoice = encoding; s.track.offsetMs = s.offsetMs;
    if (persist) { this.savePrefs(); }
    const load: SubtitleLoadResult = new SubtitleLoadResult();
    load.status = this.status(target); load.warning = res.track.warning;
    load.parseMs = Math.max(res.parseMs, Date.now() - startedAt);
    load.format = res.format; load.encoding = res.decode.encoding; load.cueCount = res.track.cues.length;
    return load;
  }

  private applyPrefs(st: SubtitlePrefsState): void {
    this.dualValue = st.dual; this.styleValue = st.style.copy();
    this.slots[0].offsetMs = Number.isFinite(st.primaryOffsetMs) ? st.primaryOffsetMs : 0;
    this.slots[1].offsetMs = Number.isFinite(st.secondaryOffsetMs) ? st.secondaryOffsetMs : 0;
    this.slots[0].encodingChoice = st.primaryEncoding; this.slots[1].encodingChoice = st.secondaryEncoding;
    this.slots[0].ref = st.primaryRef; this.slots[1].ref = st.secondaryRef;
    for (const s of this.slots) { s.track.offsetMs = s.offsetMs; s.track.invalidateCache(); }
  }

  private savePrefs(): void {
    if (this.fileKey.length === 0) { return; }
    const st: SubtitlePrefsState = new SubtitlePrefsState();
    st.dual = this.dualValue; st.style = this.styleValue.copy();
    st.primaryOffsetMs = this.slots[0].offsetMs; st.secondaryOffsetMs = this.slots[1].offsetMs;
    st.primaryRef = this.slots[0].ref; st.secondaryRef = this.slots[1].ref;
    st.primaryEncoding = this.slots[0].encodingChoice; st.secondaryEncoding = this.slots[1].encodingChoice;
    this.prefs.save(this.fileKey, st);
  }
}
