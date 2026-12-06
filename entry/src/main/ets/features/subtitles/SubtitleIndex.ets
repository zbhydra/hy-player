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
 * Segment-tree max-end index + exact validity-window display memoizer.
 * Guarantees true O(k log N) active-cue queries even with multi-hour banner cues,
 * zero reliance on maxDurationMs, and O(1) zero-allocation cache hits across playback ticks.
 */
export class SubtitleIndex {
  private static ensureIndex(track: SubtitleTrack): Float64Array {
    const n: number = track.cues.length;
    if (track.segTree !== undefined && track.segCueCount === n) {
      return track.segTree;
    }
    let base: number = 1;
    while (base < n) {
      base <<= 1;
    }
    const tree: Float64Array = new Float64Array(base << 1);
    tree.fill(-1);
    for (let i = 0; i < n; i++) {
      tree[base + i] = track.cues[i].endMs;
    }
    for (let i = base - 1; i >= 1; i--) {
      const left: number = tree[i << 1];
      const right: number = tree[(i << 1) | 1];
      tree[i] = left >= right ? left : right;
    }
    track.segTree = tree;
    track.segBase = base;
    track.segCueCount = n;
    track.cachedDisplay = undefined;
    track.cachedUntilMs = -1;
    return tree;
  }

  private static collectActive(tree: Float64Array, cues: SubtitleCue[], node: number,
    lo: number, hi: number, limit: number, effectiveMs: number, out: SubtitleCue[]): void {
    if (lo > limit || tree[node] <= effectiveMs) {
      return;
    }
    if (lo === hi) {
      if (lo < cues.length && cues[lo].endMs > effectiveMs) {
        out.push(cues[lo]);
      }
      return;
    }
    const mid: number = (lo + hi) >> 1;
    SubtitleIndex.collectActive(tree, cues, node << 1, lo, mid, limit, effectiveMs, out);
    if (limit > mid) {
      SubtitleIndex.collectActive(tree, cues, (node << 1) | 1, mid + 1, hi, limit, effectiveMs, out);
    }
  }

  private static upperBoundStart(cues: SubtitleCue[], effectiveMs: number): number {
    let low: number = 0;
    let high: number = cues.length - 1;
    let found: number = -1;
    while (low <= high) {
      const mid: number = (low + high) >> 1;
      if (cues[mid].startMs <= effectiveMs) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return found;
  }

  static activeCues(track: SubtitleTrack, timeMs: number): SubtitleCue[] {
    if (track.cues.length === 0 || !Number.isFinite(timeMs)) {
      return [];
    }
    const effectiveMs: number = timeMs - track.offsetMs;
    const found: number = SubtitleIndex.upperBoundStart(track.cues, effectiveMs);
    if (found < 0) {
      return [];
    }
    const tree: Float64Array = SubtitleIndex.ensureIndex(track);
    const active: SubtitleCue[] = [];
    SubtitleIndex.collectActive(tree, track.cues, 1, 0, track.segBase - 1, found, effectiveMs, active);
    return active;
  }

  static buildDisplay(track: SubtitleTrack, timeMs: number,
    style: SubtitleStyleConfig): SubtitleTrackDisplay {
    if (!track.ready() || !Number.isFinite(timeMs)) {
      return new SubtitleTrackDisplay();
    }
    const maxLines: number = Math.max(1, Math.min(SubtitleLimits.MAX_RENDER_LINES, style.maxLines));
    const offset: number = track.offsetMs;
    // O(1) provably exact validity-window hit: no cue starts or ends in [cachedFromMs, cachedUntilMs).
    if (track.cachedDisplay !== undefined && timeMs >= track.cachedFromMs && timeMs < track.cachedUntilMs &&
      track.cachedOffsetMs === offset && track.cachedColor === style.color && track.cachedMaxLines === maxLines) {
      return track.cachedDisplay;
    }

    const effectiveMs: number = timeMs - offset;
    const found: number = SubtitleIndex.upperBoundStart(track.cues, effectiveMs);
    const nextStart: number = found + 1 < track.cues.length ? track.cues[found + 1].startMs : Number.MAX_SAFE_INTEGER;
    const active: SubtitleCue[] = [];
    if (found >= 0) {
      const tree: Float64Array = SubtitleIndex.ensureIndex(track);
      SubtitleIndex.collectActive(tree, track.cues, 1, 0, track.segBase - 1, found, effectiveMs, active);
    }

    let minEnd: number = nextStart;
    for (let i = 0; i < active.length; i++) {
      if (active[i].endMs < minEnd) {
        minEnd = active[i].endMs;
      }
    }

    const display: SubtitleTrackDisplay = new SubtitleTrackDisplay();
    if (active.length > 0) {
      const candidates: CueLineRef[] = [];
      for (let i = 0; i < active.length; i++) {
        const cue: SubtitleCue = active[i];
        for (let l = 0; l < cue.lines.length; l++) {
          candidates.push(new CueLineRef(cue, cue.lines[l]));
        }
      }
      if (candidates.length > 0) {
        const startIndex: number = Math.max(0, candidates.length - maxLines);
        let controlling: SubtitleCue = candidates[startIndex].cue;
        for (let i = startIndex + 1; i < candidates.length; i++) {
          if (candidates[i].cue.startMs >= controlling.startMs) {
            controlling = candidates[i].cue;
          }
        }
        let first: boolean = true;
        for (let i = startIndex; i < candidates.length; i++) {
          const ref: CueLineRef = candidates[i];
          if (!first) {
            display.spans.push(new SubtitleSpanItem('\n'));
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
      }
    }

    track.cachedDisplay = display;
    track.cachedFromMs = timeMs;
    track.cachedUntilMs = minEnd === Number.MAX_SAFE_INTEGER ? Number.MAX_SAFE_INTEGER : minEnd + offset;
    track.cachedOffsetMs = offset;
    track.cachedColor = style.color;
    track.cachedMaxLines = maxLines;
    return display;
  }
}
