import { SubtitleCue, SubtitleLimits, SubtitleLine, SubtitleRun } from './SubtitleTypes';

export class SubtitleParseOutcome {
  cues: SubtitleCue[] = [];
  simplifiedCount: number = 0;
  warning: string = '';
}

export class SubtitleParserCommon {
  static makeCue(startMs: number, endMs: number, lines: SubtitleLine[],
    rawIndex: number, layer: number = 0): SubtitleCue {
    const cue: SubtitleCue = new SubtitleCue();
    cue.startMs = Math.max(0, Math.round(startMs));
    cue.endMs = Math.max(cue.startMs + 40, Math.round(endMs));
    cue.lines = SubtitleParserCommon.cleanLines(lines);
    cue.rawIndex = rawIndex;
    cue.layer = layer;
    return cue;
  }

  static cleanLines(lines: SubtitleLine[]): SubtitleLine[] {
    // Fast path for already-clean single-run lines (common SRT/ASS path).
    let needsRewrite: boolean = false;
    for (let i = 0; i < lines.length; i++) {
      const runs: SubtitleRun[] = lines[i].runs;
      if (runs.length !== 1 || runs[0].text.length === 0 ||
        runs[0].text.length > SubtitleLimits.MAX_LINE_CHARS || runs[0].text.indexOf('\r') >= 0) {
        needsRewrite = true;
        break;
      }
    }
    if (!needsRewrite) {
      return lines;
    }
    const output: SubtitleLine[] = [];
    for (let i = 0; i < lines.length; i++) {
      let used: number = 0;
      const runs: SubtitleRun[] = lines[i].runs;
      const clean: SubtitleLine = new SubtitleLine();
      for (let r = 0; r < runs.length && used < SubtitleLimits.MAX_LINE_CHARS; r++) {
        const source: SubtitleRun = runs[r];
        let text: string = source.text.indexOf('\r') >= 0 ? source.text.replace(/\r/g, '') : source.text;
        if (text.length === 0) {
          continue;
        }
        const remaining: number = SubtitleLimits.MAX_LINE_CHARS - used;
        if (text.length > remaining) {
          text = text.substring(0, Math.max(0, remaining - 1)) + '…';
        }
        const prev: SubtitleRun | undefined = clean.runs.length > 0 ? clean.runs[clean.runs.length - 1] : undefined;
        if (prev !== undefined && prev.color === source.color && prev.bold === source.bold &&
          prev.italic === source.italic && prev.underline === source.underline &&
          Math.abs(prev.fontScale - source.fontScale) < 0.001) {
          prev.text += text;
        } else {
          const copy: SubtitleRun = new SubtitleRun(text);
          copy.color = source.color;
          copy.bold = source.bold;
          copy.italic = source.italic;
          copy.underline = source.underline;
          copy.fontScale = source.fontScale;
          clean.runs.push(copy);
        }
        used += text.length;
      }
      if (clean.runs.length > 0) {
        output.push(clean);
      }
    }
    return output;
  }

  static finalizeCues(cues: SubtitleCue[], warningIn: string, simplifiedCount: number): SubtitleParseOutcome {
    const outcome: SubtitleParseOutcome = new SubtitleParseOutcome();
    let warning: string = warningIn;
    // Skip O(N log N) sort if already sorted (99% of valid subtitle files).
    let sorted: boolean = true;
    for (let i = 1; i < cues.length; i++) {
      const a: SubtitleCue = cues[i - 1];
      const b: SubtitleCue = cues[i];
      if (a.startMs > b.startMs || (a.startMs === b.startMs && a.layer > b.layer)) {
        sorted = false;
        break;
      }
    }
    if (!sorted) {
      cues.sort((a: SubtitleCue, b: SubtitleCue): number =>
        a.startMs !== b.startMs ? a.startMs - b.startMs :
          (a.layer !== b.layer ? a.layer - b.layer : a.rawIndex - b.rawIndex));
    }
    const deduped: SubtitleCue[] = [];
    let previous: SubtitleCue | undefined = undefined;
    for (let i = 0; i < cues.length; i++) {
      const cue: SubtitleCue = cues[i];
      if (cue.lines.length === 0) {
        continue;
      }
      if (previous !== undefined && previous.startMs === cue.startMs &&
        previous.endMs === cue.endMs &&
        SubtitleParserCommon.cueText(previous) === SubtitleParserCommon.cueText(cue)) {
        continue;
      }
      deduped.push(cue);
      previous = cue;
      if (deduped.length >= SubtitleLimits.MAX_CUES) {
        warning = warning.length > 0 ? warning + '；字幕条目过多，已截断' : '字幕条目过多，已截断';
        break;
      }
    }
    outcome.cues = deduped;
    outcome.simplifiedCount = simplifiedCount;
    outcome.warning = warning;
    return outcome;
  }

  static cueText(cue: SubtitleCue): string {
    if (cue.lines.length === 1) {
      return cue.lines[0].plainText();
    }
    let text: string = '';
    for (let i = 0; i < cue.lines.length; i++) {
      text += cue.lines[i].plainText() + '\n';
    }
    return text;
  }

  static maxDuration(cues: SubtitleCue[]): number {
    let max: number = 0;
    for (let i = 0; i < cues.length; i++) {
      const duration: number = Math.max(0, cues[i].endMs - cues[i].startMs);
      if (duration > max) {
        max = duration;
      }
    }
    return max;
  }
}
