import {
  SubtitleCue,
  SubtitleLimits,
  SubtitleLine,
  SubtitleRun,
  SubtitleSpanItem,
  SubtitleStyleConfig,
  SubtitleTrack,
  SubtitleTrackDisplay
} from './SubtitleTypes';

class CueLineRef {
  cue: SubtitleCue;
  line: SubtitleLine;

  constructor(cue: SubtitleCue, line: SubtitleLine) {
    this.cue = cue;
    this.line = line;
  }
}

/**
 * Immutable cue index: binary search for active cues, then a bounded backward
 * scan for long/overlapping cues. Rendering always reuses the same model; only
 * the derived display object changes when a cue boundary is crossed.
 */
export class SubtitleIndex {
  static activeCues(track: SubtitleTrack, timeMs: number): SubtitleCue[] {
    if (track.cues.length === 0) {
      return [];
    }
    const effectiveMs: number = timeMs - track.offsetMs;
    let low: number = 0;
    let high: number = track.cues.length - 1;
    let found: number = -1;
    while (low <= high) {
      const mid: number = (low + high) >> 1;
      if (track.cues[mid].startMs <= effectiveMs) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (found < 0) {
      return [];
    }
    const oldestStart: number = effectiveMs - Math.max(0, track.maxDurationMs);
    const active: SubtitleCue[] = [];
    for (let i = found; i >= 0; i--) {
      const cue: SubtitleCue = track.cues[i];
      if (cue.startMs < oldestStart) {
        break;
      }
      if (cue.endMs > effectiveMs) {
        active.push(cue);
      }
    }
    active.reverse();
    return active;
  }

  static buildDisplay(track: SubtitleTrack, timeMs: number,
    style: SubtitleStyleConfig): SubtitleTrackDisplay {
    const display: SubtitleTrackDisplay = new SubtitleTrackDisplay();
    if (!track.ready()) {
      return display;
    }
    const active: SubtitleCue[] = SubtitleIndex.activeCues(track, timeMs);
    if (active.length === 0) {
      return display;
    }
    const maxLines: number = Math.max(1, Math.min(SubtitleLimits.MAX_RENDER_LINES,
      style.maxLines));
    const candidates: CueLineRef[] = [];
    for (let i = 0; i < active.length; i++) {
      const cue: SubtitleCue = active[i];
      for (let l = 0; l < cue.lines.length; l++) {
        candidates.push(new CueLineRef(cue, cue.lines[l]));
      }
    }
    if (candidates.length === 0) {
      return display;
    }
    const startIndex: number = Math.max(0, candidates.length - maxLines);
    let controlling: SubtitleCue = candidates[startIndex].cue;
    for (let i = startIndex; i < candidates.length; i++) {
      const cue: SubtitleCue = candidates[i].cue;
      if (cue.startMs >= controlling.startMs) {
        controlling = cue;
      }
    }
    let first: boolean = true;
    for (let i = startIndex; i < candidates.length; i++) {
      const ref: CueLineRef = candidates[i];
      if (!first) {
        const newline: SubtitleSpanItem = new SubtitleSpanItem('\n');
        display.spans.push(newline);
      }
      first = false;
      for (let r = 0; r < ref.line.runs.length; r++) {
        const run: SubtitleRun = ref.line.runs[r];
        if (run.text.length === 0) {
          continue;
        }
        const span: SubtitleSpanItem = new SubtitleSpanItem(run.text);
        span.color = run.color.length > 0 ? run.color :
          (ref.cue.color.length > 0 ? ref.cue.color : style.color);
        span.bold = run.bold || ref.cue.bold;
        span.italic = run.italic || ref.cue.italic;
        span.underline = run.underline;
        span.fontScale = run.fontScale * ref.cue.fontSizeScale;
        display.spans.push(span);
      }
      display.lineCount++;
    }
    display.align = controlling.align;
    display.color = controlling.color.length > 0 ? controlling.color : style.color;
    display.bold = controlling.bold;
    display.italic = controlling.italic;
    display.fontScale = controlling.fontSizeScale;
    display.anchor = controlling.anchor;
    display.posXPct = controlling.posXPct;
    display.posYPct = controlling.posYPct;
    display.outlineRatio = controlling.outlineRatio;
    display.shadowRatio = controlling.shadowRatio;
    display.cueStartMs = controlling.startMs;
    display.cueEndMs = controlling.endMs;
    return display;
  }
}
