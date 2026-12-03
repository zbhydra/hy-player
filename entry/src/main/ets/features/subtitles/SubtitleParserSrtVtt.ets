import {
  SubtitleAlign,
  SubtitleCue,
  SubtitleFormat,
  SubtitleLine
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
  sizePct: number = -1;
  simplified: boolean = false;
}

/** SRT and WebVTT parser (P0 text formats). */
export class SubtitleSrtVttParser {
  static parse(format: SubtitleFormat, text: string): SubtitleParseOutcome {
    if (format === SubtitleFormat.VTT) {
      return SubtitleSrtVttParser.parseVtt(text);
    }
    return SubtitleSrtVttParser.parseSrt(text);
  }

  private static parseSrt(text: string): SubtitleParseOutcome {
    const lines: string[] = SubtitleSrtVttParser.normalizeLines(text);
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let i: number = 0;
    let rawIndex: number = 0;
    while (i < lines.length) {
      while (i < lines.length && lines[i].trim().length === 0) {
        i++;
      }
      if (i >= lines.length) {
        break;
      }
      let timingIndex: number = i;
      if (TIMING_PATTERN.test(lines[i]) === false) {
        if (i + 1 < lines.length && TIMING_PATTERN.test(lines[i + 1])) {
          timingIndex = i + 1;
        } else {
          i++;
          continue;
        }
      }
      const match: RegExpMatchArray | null = lines[timingIndex].match(TIMING_PATTERN);
      if (match === null) {
        i++;
        continue;
      }
      const startMs: number = SubtitleTime.parse(match[1]);
      const endMs: number = SubtitleTime.parse(match[2]);
      i = timingIndex + 1;
      const textLines: string[] = [];
      while (i < lines.length) {
        if (lines[i].trim().length === 0) {
          break;
        }
        if (TIMING_PATTERN.test(lines[i])) {
          break;
        }
        textLines.push(lines[i]);
        i++;
      }
      if (startMs >= 0 && endMs > startMs && textLines.length > 0) {
        const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(
          textLines.join('\n'), true);
        if (html.lines.length > 0) {
          const cue: SubtitleCue = SubtitleParserCommon.makeCue(
            startMs, endMs, html.lines, rawIndex, 0);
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
    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 SRT 字幕条目';
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static parseVtt(text: string): SubtitleParseOutcome {
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const blocks: string[] = normalized.split(/\n{2,}/);
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;
    for (let b = 0; b < blocks.length; b++) {
      let block: string = blocks[b].trim();
      if (block.length === 0) {
        continue;
      }
      const upper: string = block.toUpperCase();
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
      const settings: VttSettings = SubtitleSrtVttParser.parseVttSettings(match[3]);
      const textLines: string[] = [];
      for (let i = timingIndex + 1; i < blockLines.length; i++) {
        textLines.push(blockLines[i]);
      }
      if (startMs >= 0 && endMs > startMs && textLines.length > 0) {
        const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(
          textLines.join('\n'), false);
        if (html.lines.length > 0) {
          const cue: SubtitleCue = SubtitleParserCommon.makeCue(
            startMs, endMs, html.lines, rawIndex, 0);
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
      }
    }
    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 WebVTT 字幕条目';
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static parseVttSettings(raw: string): VttSettings {
    const settings: VttSettings = new VttSettings();
    const parts: string[] = raw.trim().split(/\s+/);
    for (let i = 0; i < parts.length; i++) {
      const part: string = parts[i];
      const colon: number = part.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key: string = part.substring(0, colon).toLowerCase();
      const value: string = part.substring(colon + 1);
      if (key === 'align') {
        settings.align = SubtitleHtmlParser.alignFromCueSetting(value);
      } else if (key === 'position' || key === 'line') {
        const percent: number = SubtitleSrtVttParser.percentOf(value);
        if (percent >= 0) {
          if (key === 'position') {
            settings.posXPct = percent;
          } else {
            settings.posYPct = percent;
          }
        }
      } else if (key === 'size') {
        settings.sizePct = SubtitleSrtVttParser.percentOf(value);
      } else if (key === 'vertical') {
        settings.simplified = true;
      }
    }
    return settings;
  }

  private static percentOf(value: string): number {
    if (value.length === 0 || value.indexOf('%') < 0) {
      return -1;
    }
    const numberText: string = value.replace('%', '').trim();
    const number: number = parseFloat(numberText);
    if (!Number.isFinite(number)) {
      return -1;
    }
    return Math.max(0, Math.min(100, number));
  }

  private static applyAnchor(cue: SubtitleCue, anchor: number): void {
    if (anchor >= 1 && anchor <= 9) {
      cue.anchor = anchor;
      if (anchor === 1 || anchor === 4 || anchor === 7) {
        cue.align = SubtitleAlign.START;
      } else if (anchor === 3 || anchor === 6 || anchor === 9) {
        cue.align = SubtitleAlign.END;
      } else {
        cue.align = SubtitleAlign.CENTER;
      }
    }
  }

  private static normalizeLines(text: string): string[] {
    let normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    if (normalized.length > 0 && normalized.charCodeAt(0) === 0xFEFF) {
      normalized = normalized.substring(1);
    }
    return normalized.split('\n');
  }
}
