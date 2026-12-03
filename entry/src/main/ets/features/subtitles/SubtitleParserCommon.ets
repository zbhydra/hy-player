import {
  SubtitleCue,
  SubtitleLimits,
  SubtitleLine,
  SubtitleRun
} from './SubtitleTypes';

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
    const output: SubtitleLine[] = [];
    for (let i = 0; i < lines.length; i++) {
      const line: SubtitleLine = lines[i];
      let used: number = 0;
      const runs = line.runs;
      const clean: SubtitleLine = new SubtitleLine();
      for (let r = 0; r < runs.length; r++) {
        const source = runs[r];
        if (used >= SubtitleLimits.MAX_LINE_CHARS) {
          break;
        }
        let text: string = source.text.replace(/\r/g, '');
        if (text.length === 0) {
          continue;
        }
        const remaining: number = SubtitleLimits.MAX_LINE_CHARS - used;
        if (text.length > remaining) {
          text = text.substring(0, Math.max(0, remaining - 1)) + '…';
        }
        const run = clean.runs.length > 0 ? clean.runs[clean.runs.length - 1] : undefined;
        if (run !== undefined && run.color === source.color && run.bold === source.bold &&
          run.italic === source.italic && run.underline === source.underline &&
          Math.abs(run.fontScale - source.fontScale) < 0.001) {
          run.text += text;
        } else {
          const runCopy: SubtitleRun = new SubtitleRun(text);
          runCopy.color = source.color;
          runCopy.bold = source.bold;
          runCopy.italic = source.italic;
          runCopy.underline = source.underline;
          runCopy.fontScale = source.fontScale;
          clean.runs.push(runCopy);
        }
        used += text.length;
      }
      // A line that becomes empty after stripping tags is still meaningful as a
      // spacing line between two text lines; keep it only between text lines.
      if (clean.runs.length > 0) {
        output.push(clean);
      }
    }
    if (output.length === 0) {
      return output;
    }
    return output;
  }

  /**
   * Sorts by start time, removes exact duplicates and caps cue count. The
   * stable comparison keeps file order for equal starts, matching common
   * player behavior.
   */
  static finalizeCues(cues: SubtitleCue[], warningIn: string,
    simplifiedCount: number): SubtitleParseOutcome {
    const outcome: SubtitleParseOutcome = new SubtitleParseOutcome();
    let warning: string = warningIn;
    cues.sort((a: SubtitleCue, b: SubtitleCue): number => {
      if (a.startMs !== b.startMs) {
        return a.startMs - b.startMs;
      }
      if (a.layer !== b.layer) {
        return a.layer - b.layer;
      }
      return a.rawIndex - b.rawIndex;
    });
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
        warning = warning.length > 0 ? warning + '；字幕条目过多，已截断' :
          '字幕条目过多，已截断';
        break;
      }
    }
    outcome.cues = deduped;
    outcome.simplifiedCount = simplifiedCount;
    outcome.warning = warning;
    return outcome;
  }

  static cueText(cue: SubtitleCue): string {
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
