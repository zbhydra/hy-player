import {
  SubtitleAlign,
  SubtitleCue,
  SubtitleFormat,
  SubtitleLine,
  SubtitleRun
} from './SubtitleTypes';
import {
  SubtitleColor,
  SubtitleHtmlParser,
  SubtitleHtmlResult,
  SubtitleTime
} from './SubtitleTextUtil';
import {
  SubtitleParserCommon,
  SubtitleParseOutcome
} from './SubtitleParserCommon';
import { SubtitleEncodingDetector } from './SubtitleEncoding';

class SmiClassStyle {
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  fontScale: number = 1;
}

class MicroDvdStyle {
  italic: boolean = false;
  bold: boolean = false;
  underline: boolean = false;
  color: string = '';
}

/** SMI (SAMI), MicroDVD and SubViewer best-effort parsers. */
export class SubtitleParserSmiSub {
  /**
   * UTF-16 text has NUL bytes in one byte lane (39-44% of the stream for
   * mostly-ASCII subtitles), so it must be recognized before NUL bytes are
   * counted as binary control characters. UTF-32 BOMs share the UTF-16
   * prefixes and are deliberately not treated as UTF-16 here.
   */
  static isUtf16Text(bytes: Uint8Array): boolean {
    if (bytes.length >= 4 && bytes[0] === 0xFF && bytes[1] === 0xFE &&
      bytes[2] === 0x00 && bytes[3] === 0x00) {
      return false;
    }
    if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 &&
      bytes[2] === 0xFE && bytes[3] === 0xFF) {
      return false;
    }
    if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
      return true;
    }
    if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) {
      return true;
    }
    return SubtitleEncodingDetector.guessUtf16WithoutBom(bytes).length > 0;
  }

  static isProbablyBinary(bytes: Uint8Array): boolean {
    // MPEG-PS / VobSub start code: an unambiguous bitmap-subtitle signature.
    if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 &&
      bytes[2] === 0x01 && bytes[3] === 0xBA) {
      return true;
    }
    if (SubtitleParserSmiSub.isUtf16Text(bytes)) {
      return false;
    }
    const limit: number = Math.min(bytes.length, 2048);
    let control: number = 0;
    for (let i = 0; i < limit; i++) {
      if (bytes[i] === 0 || (bytes[i] < 0x09 && bytes[i] !== 0x00)) {
        control++;
      }
    }
    return limit > 0 && control > limit * 0.2;
  }

  static parse(format: SubtitleFormat, text: string): SubtitleParseOutcome {
    if (format === SubtitleFormat.SMI) {
      return SubtitleParserSmiSub.parseSmi(text);
    }
    if (format === SubtitleFormat.MICRODVD) {
      return SubtitleParserSmiSub.parseMicroDvd(text);
    }
    if (format === SubtitleFormat.SUBVIEWER) {
      return SubtitleParserSmiSub.parseSubViewer(text);
    }
    return SubtitleParserCommon.finalizeCues([], '不支持的字幕格式', 0);
  }

  static sniffSubFormat(text: string): SubtitleFormat {
    const sample: string = text.substring(0, 4096);
    if (/\{\d+\}\{\d+\}/.test(sample)) {
      return SubtitleFormat.MICRODVD;
    }
    if (/\[\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?\]/.test(sample)) {
      return SubtitleFormat.SUBVIEWER;
    }
    return SubtitleFormat.UNKNOWN;
  }

  private static parseSmi(text: string): SubtitleParseOutcome {
    const classes: Map<string, SmiClassStyle> = SubtitleParserSmiSub.parseSmiClasses(text);
    const syncPattern: RegExp = /<sync[^>]*start\s*=\s*["']?\s*(\d+)[^>]*>/gi;
    const matches: RegExpExecArray[] = [];
    let match: RegExpExecArray | null = syncPattern.exec(text);
    while (match !== null) {
      matches.push(match);
      match = syncPattern.exec(text);
    }
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;
    for (let i = 0; i < matches.length; i++) {
      const startMs: number = parseInt(matches[i][1], 10);
      const contentStart: number = matches[i].index + matches[i][0].length;
      const contentEnd: number = i + 1 < matches.length ? matches[i + 1].index : text.length;
      const content: string = text.substring(contentStart, contentEnd);
      const nextStart: number = i + 1 < matches.length ?
        parseInt(matches[i + 1][1], 10) : startMs + 4000;
      const endMs: number = i + 1 < matches.length ? Math.max(startMs + 40, nextStart - 1) :
        startMs + 4000;
      const pPattern: RegExp = /<p([^>]*)>([\s\S]*?)<\/p>/gi;
      let pMatch: RegExpExecArray | null = pPattern.exec(content);
      const textParts: string[] = [];
      let classText: string = '';
      while (pMatch !== null) {
        const body: string = pMatch[2];
        if (body.trim().length > 0) {
          textParts.push(body);
          if (classText.length === 0) {
            const classMatch: RegExpMatchArray | null = pMatch[1].match(
              /class\s*=\s*["']?([^"'\s>]+)/i);
            if (classMatch !== null) {
              classText = classMatch[1];
            }
          }
        }
        pMatch = pPattern.exec(content);
      }
      let bodyText: string = textParts.length > 0 ? textParts.join('\n') :
        content.replace(/<[^>]*>/g, '');
      bodyText = bodyText.replace(/<br\s*\/?>/gi, '\n');
      const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(
        bodyText, false, SubtitleParserSmiSub.classColor(classText, classes));
      if (html.lines.length === 0 || !Number.isFinite(startMs)) {
        continue;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(
        startMs, endMs, html.lines, rawIndex, 0);
      SubtitleParserSmiSub.applySmiClass(cue, classText, classes);
      if (html.simplified) {
        cue.simplified = true;
        simplified++;
      }
      cues.push(cue);
      rawIndex++;
    }
    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 SMI 同步条目';
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static parseSmiClasses(text: string): Map<string, SmiClassStyle> {
    const styles: Map<string, SmiClassStyle> = new Map<string, SmiClassStyle>();
    const styleBlock: RegExpMatchArray | null = text.match(/<style[^>]*>([\s\S]*?)<\/style>/i);
    if (styleBlock === null) {
      return styles;
    }
    const rulePattern: RegExp = /\.([A-Za-z0-9_-]+)\s*\{([^}]*)\}/g;
    let rule: RegExpExecArray | null = rulePattern.exec(styleBlock[1]);
    while (rule !== null) {
      const style: SmiClassStyle = new SmiClassStyle();
      const body: string = rule[2];
      const colorMatch: RegExpMatchArray | null = body.match(/color\s*:\s*([^;]+)/i);
      if (colorMatch !== null) {
        style.color = SubtitleColor.normalize(colorMatch[1].trim());
      }
      const weightMatch: RegExpMatchArray | null = body.match(/font-weight\s*:\s*([^;]+)/i);
      if (weightMatch !== null && weightMatch[1].toLowerCase().indexOf('bold') >= 0) {
        style.bold = true;
      }
      const styleMatch: RegExpMatchArray | null = body.match(/font-style\s*:\s*([^;]+)/i);
      if (styleMatch !== null && styleMatch[1].toLowerCase().indexOf('italic') >= 0) {
        style.italic = true;
      }
      const sizeMatch: RegExpMatchArray | null = body.match(/font-size\s*:\s*([0-9.]+)\s*(pt|px)?/i);
      if (sizeMatch !== null) {
        const number: number = parseFloat(sizeMatch[1]);
        if (Number.isFinite(number) && number > 0) {
          style.fontScale = Math.max(0.6, Math.min(2.0, number / 18));
        }
      }
      styles.set(rule[1].toLowerCase(), style);
      rule = rulePattern.exec(styleBlock[1]);
    }
    return styles;
  }

  private static classColor(name: string, classes: Map<string, SmiClassStyle>): string {
    if (name.length === 0) {
      return '';
    }
    const style: SmiClassStyle | undefined = classes.get(name.toLowerCase());
    return style !== undefined ? style.color : '';
  }

  private static applySmiClass(cue: SubtitleCue, name: string,
    classes: Map<string, SmiClassStyle>): void {
    if (name.length === 0) {
      return;
    }
    const style: SmiClassStyle | undefined = classes.get(name.toLowerCase());
    if (style === undefined) {
      return;
    }
    cue.color = style.color;
    cue.bold = style.bold;
    cue.italic = style.italic;
    cue.fontSizeScale = style.fontScale;
  }

  private static parseMicroDvd(text: string): SubtitleParseOutcome {
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: string[] = normalized.split('\n');
    let fps: number = 23.976;
    let startLine: number = 0;
    while (startLine < lines.length && lines[startLine].trim().length === 0) {
      startLine++;
    }
    if (startLine < lines.length) {
      const meta: RegExpMatchArray | null = lines[startLine].trim().match(
        /^\{(\d+)\}\{(\d+)\}([0-9]+(?:\.[0-9]+)?)$/);
      if (meta !== null) {
        const parsed: number = parseFloat(meta[3]);
        if (Number.isFinite(parsed) && parsed >= 1 && parsed <= 120) {
          fps = parsed;
        }
        startLine++;
      }
    }
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;
    for (let i = startLine; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      const match: RegExpMatchArray | null = line.match(/^\{(\d+)\}\{(\d+)\}([\s\S]*)$/);
      if (match === null) {
        continue;
      }
      const startFrame: number = parseInt(match[1], 10);
      const endFrame: number = parseInt(match[2], 10);
      if (!Number.isFinite(startFrame) || !Number.isFinite(endFrame) || endFrame <= startFrame) {
        continue;
      }
      const startMs: number = Math.round(startFrame * 1000 / fps);
      const endMs: number = Math.round(endFrame * 1000 / fps);
      const parsedText: SubtitleLine[] = SubtitleParserSmiSub.parseMicroDvdText(match[3]);
      if (parsedText.length === 0) {
        continue;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(
        startMs, endMs, parsedText, rawIndex, 0);
      cues.push(cue);
      rawIndex++;
    }
    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 MicroDVD 字幕条目';
    } else if (fps !== 23.976 && fps !== 25) {
      warning = '已按 ' + fps + 'fps 解析';
    } else {
      simplified = 0;
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static parseMicroDvdText(raw: string): SubtitleLine[] {
    const lines: SubtitleLine[] = [];
    let current: SubtitleLine = new SubtitleLine();
    let style: MicroDvdStyle = new MicroDvdStyle();
    let buffer: string = '';
    const flush = (): void => {
      if (buffer.length === 0) {
        return;
      }
      const run: SubtitleRun = new SubtitleRun(buffer);
      run.color = style.color;
      run.bold = style.bold;
      run.italic = style.italic;
      run.underline = style.underline;
      current.runs.push(run);
      buffer = '';
    };
    let i: number = 0;
    while (i < raw.length) {
      const ch: string = raw.charAt(i);
      if (ch === '{') {
        const close: number = raw.indexOf('}', i + 1);
        if (close > i) {
          flush();
          const token: string = raw.substring(i + 1, close).trim();
          const lower: string = token.toLowerCase();
          if (lower === 'y:i' || lower === 'y:b' || lower === 'y:u' ||
            lower === 'y:s') {
            const on: boolean = token.charAt(0) === 'Y';
            if (lower.endsWith(':i')) {
              style.italic = on;
            } else if (lower.endsWith(':b')) {
              style.bold = on;
            } else {
              style.underline = on;
            }
          } else if (lower.startsWith('c:$')) {
            const color: string = SubtitleParserSmiSub.bgrColor(token.substring(3));
            if (color.length > 0) {
              style.color = color;
            }
          }
          i = close + 1;
          continue;
        }
      }
      if (ch === '|') {
        flush();
        lines.push(current);
        current = new SubtitleLine();
        i++;
        continue;
      }
      buffer += ch;
      i++;
    }
    flush();
    if (current.runs.length > 0) {
      lines.push(current);
    }
    return SubtitleHtmlParser.limitLines(lines);
  }

  private static bgrColor(value: string): string {
    let text: string = value.trim();
    if (text.startsWith('#')) {
      text = text.substring(1);
    }
    if (!/^[0-9a-fA-F]{6}$/.test(text)) {
      return '';
    }
    const number: number = parseInt(text, 16);
    const red: number = number & 0xFF;
    const green: number = (number >> 8) & 0xFF;
    const blue: number = (number >> 16) & 0xFF;
    const hex = (v: number): string => {
      const out: string = v.toString(16).toUpperCase();
      return out.length === 1 ? '0' + out : out;
    };
    return '#' + hex(red) + hex(green) + hex(blue);
  }

  private static parseSubViewer(text: string): SubtitleParseOutcome {
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: string[] = normalized.split('\n');
    const cues: SubtitleCue[] = [];
    let rawIndex: number = 0;
    let i: number = 0;
    while (i < lines.length) {
      const match: RegExpMatchArray | null = lines[i].trim().match(
        /^\[(\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?)\]\[(\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?)\]([\s\S]*)$/);
      if (match === null) {
        i++;
        continue;
      }
      const startMs: number = SubtitleTime.parse(match[1]);
      const endMs: number = SubtitleTime.parse(match[2]);
      const parts: string[] = [match[3]];
      i++;
      while (i < lines.length && !/^\[\d{1,2}:\d{2}:\d{2}/.test(lines[i].trim())) {
        if (lines[i].trim().length === 0) {
          break;
        }
        parts.push(lines[i]);
        i++;
      }
      const body: string = parts.join('\n').replace(/\[br\]/gi, '\n');
      const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(body, false);
      if (startMs >= 0 && endMs > startMs && html.lines.length > 0) {
        cues.push(SubtitleParserCommon.makeCue(startMs, endMs, html.lines, rawIndex, 0));
        rawIndex++;
      }
    }
    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 SubViewer 字幕条目';
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, 0);
  }
}
