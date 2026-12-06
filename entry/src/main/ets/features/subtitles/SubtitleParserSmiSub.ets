import {
  SubtitleCue,
  SubtitleFormat,
  SubtitleLimits,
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

/** SMI (SAMI), MicroDVD and SubViewer parsers with strict cue caps and correct <br> preservation. */
export class SubtitleParserSmiSub {
  static isUtf16Text(bytes: Uint8Array): boolean {
    if (bytes.length >= 4 && ((bytes[0] === 0xFF && bytes[1] === 0xFE && bytes[2] === 0x00 && bytes[3] === 0x00) ||
      (bytes[0] === 0x00 && bytes[1] === 0x00 && bytes[2] === 0xFE && bytes[3] === 0xFF))) {
      return false;
    }
    if (bytes.length >= 2 && ((bytes[0] === 0xFF && bytes[1] === 0xFE) || (bytes[0] === 0xFE && bytes[1] === 0xFF))) {
      return true;
    }
    return SubtitleEncodingDetector.guessUtf16WithoutBom(bytes).length > 0;
  }

  static isProbablyBinary(bytes: Uint8Array): boolean {
    if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 && bytes[2] === 0x01 && bytes[3] === 0xBA) {
      return true;
    }
    if (SubtitleParserSmiSub.isUtf16Text(bytes)) {
      return false;
    }
    const limit: number = Math.min(bytes.length, 2048);
    let control: number = 0;
    for (let i = 0; i < limit; i++) {
      if (bytes[i] < 0x09) {
        control++;
      }
    }
    return limit > 0 && control > limit * 0.2;
  }

  static parse(format: SubtitleFormat, text: string): SubtitleParseOutcome {
    if (format === SubtitleFormat.SMI) { return SubtitleParserSmiSub.parseSmi(text); }
    if (format === SubtitleFormat.MICRODVD) { return SubtitleParserSmiSub.parseMicroDvd(text); }
    if (format === SubtitleFormat.SUBVIEWER) { return SubtitleParserSmiSub.parseSubViewer(text); }
    return SubtitleParserCommon.finalizeCues([], '不支持的字幕格式', 0);
  }

  static sniffSubFormat(text: string): SubtitleFormat {
    const sample: string = text.substring(0, 4096);
    if (/\{\d+\}\{\d+\}/.test(sample)) { return SubtitleFormat.MICRODVD; }
    if (/\[\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?\]/.test(sample)) { return SubtitleFormat.SUBVIEWER; }
    return SubtitleFormat.UNKNOWN;
  }

  private static parseSmi(text: string): SubtitleParseOutcome {
    const classes: Map<string, SmiClassStyle> = SubtitleParserSmiSub.parseSmiClasses(text);
    const syncPattern: RegExp = /<sync[^>]*start\s*=\s*["']?\s*(\d+)[^>]*>/gi;
    const matches: RegExpExecArray[] = [];
    let match: RegExpExecArray | null = syncPattern.exec(text);
    while (match !== null && matches.length < SubtitleLimits.MAX_CUES + 1) {
      matches.push(match);
      match = syncPattern.exec(text);
    }
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;
    for (let i = 0; i < matches.length && cues.length < SubtitleLimits.MAX_CUES; i++) {
      const startMs: number = parseInt(matches[i][1], 10);
      if (!Number.isFinite(startMs)) {
        continue;
      }
      const contentStart: number = matches[i].index + matches[i][0].length;
      const contentEnd: number = i + 1 < matches.length ? matches[i + 1].index : text.length;
      const content: string = text.substring(contentStart, contentEnd);
      const nextStart: number = i + 1 < matches.length ? parseInt(matches[i + 1][1], 10) : startMs + 4000;
      const endMs: number = i + 1 < matches.length ? Math.max(startMs + 40, nextStart - 1) : startMs + 4000;
      const pPattern: RegExp = /<p([^>]*)>([\s\S]*?)<\/p>/gi;
      let pMatch: RegExpExecArray | null = pPattern.exec(content);
      const textParts: string[] = [];
      let classText: string = '';
      while (pMatch !== null) {
        const body: string = pMatch[2];
        if (body.trim().length > 0) {
          textParts.push(body);
          if (classText.length === 0) {
            const cm: RegExpMatchArray | null = pMatch[1].match(/class\s*=\s*["']?([^"'\s>]+)/i);
            if (cm !== null) { classText = cm[1]; }
          }
        }
        pMatch = pPattern.exec(content);
      }
      // Convert <br> to newline BEFORE stripping unknown tags so line breaks are never lost.
      const rawBody: string = (textParts.length > 0 ? textParts.join('\n') : content).replace(/<br\s*\/?>/gi, '\n');
      const bodyText: string = textParts.length > 0 ? rawBody : rawBody.replace(/<[^>]*>/g, '');
      const style: SmiClassStyle | undefined = classText.length > 0 ? classes.get(classText.toLowerCase()) : undefined;
      const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(bodyText, false, style?.color ?? '');
      if (html.lines.length === 0) {
        continue;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(startMs, endMs, html.lines, rawIndex, 0);
      if (style !== undefined) {
        cue.color = style.color;
        cue.bold = style.bold;
        cue.italic = style.italic;
        cue.fontSizeScale = style.fontScale;
      }
      if (html.simplified) {
        cue.simplified = true;
        simplified++;
      }
      cues.push(cue);
      rawIndex++;
    }
    return SubtitleParserCommon.finalizeCues(cues, cues.length === 0 ? '未找到有效的 SMI 同步条目' : '', simplified);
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
      const colorM: RegExpMatchArray | null = body.match(/color\s*:\s*([^;]+)/i);
      if (colorM !== null) { style.color = SubtitleColor.normalize(colorM[1].trim()); }
      const weightM: RegExpMatchArray | null = body.match(/font-weight\s*:\s*([^;]+)/i);
      if (weightM !== null && weightM[1].toLowerCase().indexOf('bold') >= 0) { style.bold = true; }
      const styleM: RegExpMatchArray | null = body.match(/font-style\s*:\s*([^;]+)/i);
      if (styleM !== null && styleM[1].toLowerCase().indexOf('italic') >= 0) { style.italic = true; }
      const sizeM: RegExpMatchArray | null = body.match(/font-size\s*:\s*([0-9.]+)\s*(pt|px)?/i);
      if (sizeM !== null) {
        const n: number = parseFloat(sizeM[1]);
        if (Number.isFinite(n) && n > 0) { style.fontScale = Math.max(0.6, Math.min(2.0, n / 18)); }
      }
      styles.set(rule[1].toLowerCase(), style);
      rule = rulePattern.exec(styleBlock[1]);
    }
    return styles;
  }

  private static parseMicroDvd(text: string): SubtitleParseOutcome {
    const lines: string[] = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    let fps: number = 23.976;
    let startLine: number = 0;
    while (startLine < lines.length && lines[startLine].trim().length === 0) { startLine++; }
    if (startLine < lines.length) {
      const meta: RegExpMatchArray | null = lines[startLine].trim().match(/^\{(\d+)\}\{(\d+)\}([0-9]+(?:\.[0-9]+)?)$/);
      if (meta !== null) {
        const parsed: number = parseFloat(meta[3]);
        if (Number.isFinite(parsed) && parsed >= 1 && parsed <= 120) { fps = parsed; }
        startLine++;
      }
    }
    const cues: SubtitleCue[] = [];
    let rawIndex: number = 0;
    for (let i = startLine; i < lines.length && cues.length < SubtitleLimits.MAX_CUES; i++) {
      const line: string = lines[i].trim();
      const match: RegExpMatchArray | null = line.match(/^\{(\d+)\}\{(\d+)\}([\s\S]*)$/);
      if (match === null) { continue; }
      const startFrame: number = parseInt(match[1], 10);
      const endFrame: number = parseInt(match[2], 10);
      if (!Number.isFinite(startFrame) || !Number.isFinite(endFrame) || endFrame <= startFrame) { continue; }
      const parsedText: SubtitleLine[] = SubtitleParserSmiSub.parseMicroDvdText(match[3]);
      if (parsedText.length === 0) { continue; }
      cues.push(SubtitleParserCommon.makeCue(Math.round(startFrame * 1000 / fps),
        Math.round(endFrame * 1000 / fps), parsedText, rawIndex++, 0));
    }
    const warning: string = cues.length === 0 ? '未找到有效的 MicroDVD 字幕条目' :
      (fps !== 23.976 && fps !== 25 ? '已按 ' + fps + 'fps 解析' : '');
    return SubtitleParserCommon.finalizeCues(cues, warning, 0);
  }

  private static parseMicroDvdText(raw: string): SubtitleLine[] {
    const lines: SubtitleLine[] = [];
    let current: SubtitleLine = new SubtitleLine();
    const style: MicroDvdStyle = new MicroDvdStyle();
    let buffer: string = '';
    const flush = (): void => {
      if (buffer.length === 0) { return; }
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
          if (lower === 'y:i' || lower === 'y:b' || lower === 'y:u' || lower === 'y:s') {
            const on: boolean = token.charAt(0) === 'Y';
            if (lower.endsWith(':i')) { style.italic = on; }
            else if (lower.endsWith(':b')) { style.bold = on; }
            else { style.underline = on; }
          } else if (lower.startsWith('c:$')) {
            const color: string = SubtitleParserSmiSub.bgrColor(token.substring(3));
            if (color.length > 0) { style.color = color; }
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
    if (current.runs.length > 0) { lines.push(current); }
    return SubtitleHtmlParser.limitLines(lines);
  }

  private static bgrColor(value: string): string {
    let text: string = value.trim();
    if (text.startsWith('#')) { text = text.substring(1); }
    if (!/^[0-9a-fA-F]{6}$/.test(text)) { return ''; }
    const num: number = parseInt(text, 16);
    const hex = (v: number): string => (v < 16 ? '0' : '') + v.toString(16).toUpperCase();
    return '#' + hex(num & 0xFF) + hex((num >> 8) & 0xFF) + hex((num >> 16) & 0xFF);
  }

  private static parseSubViewer(text: string): SubtitleParseOutcome {
    const lines: string[] = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    const cues: SubtitleCue[] = [];
    let rawIndex: number = 0;
    let i: number = 0;
    while (i < lines.length && cues.length < SubtitleLimits.MAX_CUES) {
      const match: RegExpMatchArray | null = lines[i].trim().match(
        /^\[(\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?)\]\[(\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?)\]([\s\S]*)$/);
      if (match === null) { i++; continue; }
      const startMs: number = SubtitleTime.parse(match[1]);
      const endMs: number = SubtitleTime.parse(match[2]);
      const parts: string[] = [match[3]];
      i++;
      while (i < lines.length && !/^\[\d{1,2}:\d{2}:\d{2}/.test(lines[i].trim())) {
        if (lines[i].trim().length === 0) { break; }
        parts.push(lines[i]);
        i++;
      }
      const html: SubtitleHtmlResult = SubtitleHtmlParser.parse(parts.join('\n').replace(/\[br\]/gi, '\n'), false);
      if (startMs >= 0 && endMs > startMs && html.lines.length > 0) {
        cues.push(SubtitleParserCommon.makeCue(startMs, endMs, html.lines, rawIndex++, 0));
      }
    }
    return SubtitleParserCommon.finalizeCues(cues, cues.length === 0 ? '未找到有效的 SubViewer 字幕条目' : '', 0);
  }
}
