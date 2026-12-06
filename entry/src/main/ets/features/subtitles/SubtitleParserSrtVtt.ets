import {
  SubtitleAlign,
  SubtitleCue,
  SubtitleFormat,
  SubtitleLimits
} from './SubtitleTypes';
import {
  SubtitleHtmlParser,
  SubtitleHtmlResult,
  SubtitleTime
} from './SubtitleTextUtil';
import {
  SubtitleParserCommon,
  SubtitleParseOutcome
} from './SubtitleParserCommon';

const TIMING_PATTERN: RegExp =
  /^\s*(\d{1,3}:\d{2}(?::\d{2})?[,.]\d{1,3})\s*-->\s*(\d{1,3}:\d{2}(?::\d{2})?[,.]\d{1,3})(.*)$/;

class VttSettings {
  align: SubtitleAlign = SubtitleAlign.CENTER;
  posXPct: number = -1;
  posYPct: number = -1;
  simplified: boolean = false;
}

/** Fast SRT and WebVTT parser. */
export class SubtitleSrtVttParser {
  static parse(format: SubtitleFormat, text: string): SubtitleParseOutcome {
    return format === SubtitleFormat.VTT ?
      SubtitleSrtVttParser.parseVtt(text) : SubtitleSrtVttParser.parseSrt(text);
  }

  private static parseTimingLine(line: string): [number, number, string] | undefined {
    const arrow: number = line.indexOf('-->');
    if (arrow <= 0) {
      return undefined;
    }
    const startMs: number = SubtitleTime.parse(line.substring(0, arrow));
    if (startMs < 0) {
      return undefined;
    }
    let after: number = arrow + 3;
    while (after < line.length && line.charCodeAt(after) <= 32) {
      after++;
    }
    let endTokenEnd: number = after;
    while (endTokenEnd < line.length && line.charCodeAt(endTokenEnd) > 32) {
      endTokenEnd++;
    }
    const endMs: number = SubtitleTime.parse(line.substring(after, endTokenEnd));
    if (endMs < 0) {
      return undefined;
    }
    return [startMs, endMs, line.substring(endTokenEnd)];
  }

  private static parseSrt(text: string): SubtitleParseOutcome {
    const lines: string[] = SubtitleSrtVttParser.normalizeLines(text);
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let i: number = 0;
    let rawIndex: number = 0;
    while (i < lines.length && cues.length < SubtitleLimits.MAX_CUES) {
      while (i < lines.length && lines[i].trim().length === 0) {
        i++;
      }
      if (i >= lines.length) {
        break;
      }
      let timingIndex: number = i;
      let timing: [number, number, string] | undefined = SubtitleSrtVttParser.parseTimingLine(lines[i]);
      if (timing === undefined) {
        if (i + 1 < lines.length) {
          timing = SubtitleSrtVttParser.parseTimingLine(lines[i + 1]);
          if (timing !== undefined) {
            timingIndex = i + 1;
          }
        }
        if (timing === undefined) {
          i++;
          continue;
        }
      }
      const startMs: number = timing[0];
      const endMs: number = timing[1];
      i = timingIndex + 1;
      const textLines: string[] = [];
      while (i < lines.length) {
        const cur: string = lines[i];
        if (cur.trim().length === 0 || (cur.indexOf('-->') >= 0 && SubtitleSrtVttParser.parseTimingLine(cur) !== undefined)) {
          break;
        }
        textLines.push(cur);
        i++;
      }
      if (startMs >= 0 && endMs > startMs && textLines.length > 0) {
        const joined: string = textLines.length === 1 ? textLines[0] : textLines.join('\n');
        const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(joined, true);
        if (html.lines.length > 0) {
          const cue: SubtitleCue = SubtitleParserCommon.makeCue(startMs, endMs, html.lines, rawIndex, 0);
          SubtitleSrtVttParser.applyAnchor(cue, html.anchor);
          if (html.simplified) {
            cue.simplified = true;
            simplified++;
          }
          cues.push(cue);
          rawIndex++;
        }
      }
    }
    return SubtitleParserCommon.finalizeCues(cues, cues.length === 0 ? '未找到有效的 SRT 字幕条目' : '', simplified);
  }

  private static parseVtt(text: string): SubtitleParseOutcome {
    const normalized: string = text.indexOf('\r') >= 0 ? text.replace(/\r\n/g, '\n').replace(/\r/g, '\n') : text;
    const blocks: string[] = normalized.split(/\n{2,}/);
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;
    for (let b = 0; b < blocks.length && cues.length < SubtitleLimits.MAX_CUES; b++) {
      const block: string = blocks[b].trim();
      if (block.length === 0) {
        continue;
      }
      const upper: string = block.substring(0, 8).toUpperCase();
      if (upper.startsWith('WEBVTT') || upper.startsWith('NOTE') ||
        upper.startsWith('STYLE') || upper.startsWith('REGION')) {
        continue;
      }
      const blockLines: string[] = block.split('\n');
      let timingIndex: number = -1;
      for (let i = 0; i < blockLines.length; i++) {
        if (blockLines[i].indexOf('-->') >= 0) {
          timingIndex = i;
          break;
        }
      }
      if (timingIndex < 0) {
        continue;
      }
      const match: RegExpMatchArray | null = blockLines[timingIndex].match(TIMING_PATTERN);
      if (match === null) {
        continue;
      }
      const startMs: number = SubtitleTime.parse(match[1]);
      const endMs: number = SubtitleTime.parse(match[2]);
      if (startMs < 0 || endMs <= startMs || timingIndex + 1 >= blockLines.length) {
        continue;
      }
      const settings: VttSettings = SubtitleSrtVttParser.parseVttSettings(match[3]);
      const joined: string = timingIndex + 2 === blockLines.length ?
        blockLines[timingIndex + 1] : blockLines.slice(timingIndex + 1).join('\n');
      const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(joined, false);
      if (html.lines.length === 0) {
        continue;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(startMs, endMs, html.lines, rawIndex, 0);
      cue.align = settings.align;
      if (settings.posXPct >= 0) {
        cue.posXPct = settings.posXPct;
      }
      if (settings.posYPct >= 0) {
        cue.posYPct = settings.posYPct;
        cue.anchor = 2;
      }
      if (settings.simplified) {
        cue.simplified = true;
        simplified++;
      }
      if (html.simplified) {
        cue.simplified = true;
        simplified++;
      }
      cues.push(cue);
      rawIndex++;
    }
    return SubtitleParserCommon.finalizeCues(cues, cues.length === 0 ? '未找到有效的 WebVTT 字幕条目' : '', simplified);
  }

  private static parseVttSettings(raw: string): VttSettings {
    const settings: VttSettings = new VttSettings();
    const trimmed: string = raw.trim();
    if (trimmed.length === 0) {
      return settings;
    }
    const parts: string[] = trimmed.split(/\s+/);
    for (let i = 0; i < parts.length; i++) {
      const colon: number = parts[i].indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key: string = parts[i].substring(0, colon).toLowerCase();
      const value: string = parts[i].substring(colon + 1);
      if (key === 'align') {
        settings.align = SubtitleHtmlParser.alignFromCueSetting(value);
      } else if (key === 'position' || key === 'line') {
        const pct: number = SubtitleSrtVttParser.percentOf(value);
        if (pct >= 0) {
          if (key === 'position') { settings.posXPct = pct; } else { settings.posYPct = pct; }
        }
      } else if (key === 'vertical') {
        settings.simplified = true;
      }
    }
    return settings;
  }

  private static percentOf(value: string): number {
    if (value.indexOf('%') < 0) {
      return -1;
    }
    const num: number = parseFloat(value.replace('%', '').trim());
    return Number.isFinite(num) ? Math.max(0, Math.min(100, num)) : -1;
  }

  private static applyAnchor(cue: SubtitleCue, anchor: number): void {
    if (anchor >= 1 && anchor <= 9) {
      cue.anchor = anchor;
      cue.align = (anchor === 1 || anchor === 4 || anchor === 7) ? SubtitleAlign.START :
        ((anchor === 3 || anchor === 6 || anchor === 9) ? SubtitleAlign.END : SubtitleAlign.CENTER);
    }
  }

  private static normalizeLines(text: string): string[] {
    let normalized: string = text.indexOf('\r') >= 0 ? text.replace(/\r\n/g, '\n').replace(/\r/g, '\n') : text;
    if (normalized.length > 0 && normalized.charCodeAt(0) === 0xFEFF) {
      normalized = normalized.substring(1);
    }
    return normalized.split('\n');
  }
}
