import { SubtitleAlign, SubtitleLimits, SubtitleLine, SubtitleRun } from './SubtitleTypes';

const NAMED_COLORS: Map<string, string> = new Map<string, string>([
  ['white', '#FFFFFF'], ['black', '#000000'], ['red', '#FF0000'], ['green', '#00FF00'],
  ['blue', '#0000FF'], ['yellow', '#FFFF00'], ['cyan', '#00FFFF'], ['aqua', '#00FFFF'],
  ['magenta', '#FF00FF'], ['fuchsia', '#FF00FF'], ['gray', '#808080'], ['grey', '#808080']
]);

const NAMED_ENTITIES: Map<string, string> = new Map<string, string>([
  ['&amp;', '&'], ['&lt;', '<'], ['&gt;', '>'], ['&quot;', '"'], ['&apos;', '\''], ['&#39;', '\''], ['&nbsp;', ' ']
]);

function parseDigits(text: string, start: number, end: number): number {
  if (end <= start) { return -1; }
  let acc: number = 0;
  for (let i = start; i < end; i++) {
    const d: number = text.charCodeAt(i) - 48;
    if (d < 0 || d > 9) { return -1; }
    acc = acc * 10 + d;
  }
  return acc;
}

export class SubtitleTime {
  static parse(value: string): number {
    let start: number = 0;
    let end: number = value.length;
    while (start < end && value.charCodeAt(start) <= 32) { start++; }
    while (end > start && value.charCodeAt(end - 1) <= 32) { end--; }
    const c1: number = value.indexOf(':', start);
    if (c1 < 0 || c1 >= end) { return -1; }
    const c2: number = value.indexOf(':', c1 + 1);
    let hours: number = 0;
    let minutes: number = 0;
    let secStart: number = c1 + 1;
    if (c2 >= 0 && c2 < end) {
      const c3: number = value.indexOf(':', c2 + 1);
      if (c3 >= 0 && c3 < end) { return -1; }
      hours = parseDigits(value, start, c1);
      minutes = parseDigits(value, c1 + 1, c2);
      secStart = c2 + 1;
    } else {
      minutes = parseDigits(value, start, c1);
    }
    if (hours < 0 || minutes < 0) { return -1; }
    let sep: number = -1;
    for (let i = secStart; i < end; i++) {
      const code: number = value.charCodeAt(i);
      if (code === 46 || code === 44) { sep = i; break; }
    }
    const seconds: number = parseDigits(value, secStart, sep >= 0 ? sep : end);
    if (seconds < 0) { return -1; }
    let fraction: number = 0;
    if (sep >= 0) {
      let digits: number = 0;
      let val: number = 0;
      for (let i = sep + 1; i < end; i++) {
        const d: number = value.charCodeAt(i) - 48;
        if (d >= 0 && d <= 9) { if (digits < 3) { val = val * 10 + d; } digits++; }
      }
      fraction = digits === 1 ? val * 100 : (digits === 2 ? val * 10 : (digits >= 3 ? val : 0));
    }
    return hours * 3600000 + minutes * 60000 + seconds * 1000 + fraction;
  }

  static formatOffset(ms: number): string { return ms === 0 ? '0ms' : (ms > 0 ? '+' : '') + ms + 'ms'; }
}

export class SubtitleColor {
  static normalize(value: string): string {
    let text: string = value.trim();
    if (text.length === 0) { return ''; }
    const named: string | undefined = NAMED_COLORS.get(text.toLowerCase());
    if (named !== undefined) { return named; }
    if (text.startsWith('#')) { text = text.substring(1); }
    if (!/^[0-9a-fA-F]+$/.test(text)) { return ''; }
    if (text.length === 3) {
      return '#' + text.charAt(0) + text.charAt(0) + text.charAt(1) + text.charAt(1) + text.charAt(2) + text.charAt(2);
    }
    return text.length === 6 || text.length === 8 ? '#' + text.toUpperCase() : '';
  }

  static withAlpha(color: string, alpha: number): string {
    if (color.length !== 7) { return color; }
    const hex: string = Math.max(0, Math.min(255, Math.round(alpha))).toString(16).toUpperCase().padStart(2, '0');
    return '#' + hex + color.substring(1);
  }
}

class HtmlStyleState {
  color: string = ''; bold: boolean = false; italic: boolean = false; underline: boolean = false; skipRuby: boolean = false;
}

export class SubtitleHtmlResult {
  lines: SubtitleLine[] = []; anchor: number = 0; simplified: boolean = false;
}

export class SubtitleHtmlParser {
  static parse(text: string, allowSrtOverrides: boolean, _baseColor: string = ''): SubtitleHtmlResult {
    const result: SubtitleHtmlResult = new SubtitleHtmlResult();
    if (text.indexOf('<') < 0 && text.indexOf('&') < 0 && (!allowSrtOverrides || text.indexOf('{') < 0)) {
      const parts: string[] = text.split('\n');
      const limit: number = Math.min(parts.length, SubtitleLimits.MAX_MODEL_LINES);
      for (let i = 0; i < limit; i++) {
        let seg: string = parts[i].indexOf('\r') >= 0 ? parts[i].replace(/\r/g, '') : parts[i];
        if (seg.length > SubtitleLimits.MAX_LINE_CHARS) { seg = seg.substring(0, SubtitleLimits.MAX_LINE_CHARS - 1) + '…'; }
        if (seg.length > 0 || (i === 0 && limit === 1)) {
          const line: SubtitleLine = new SubtitleLine();
          if (seg.length > 0) { line.runs.push(new SubtitleRun(seg)); }
          result.lines.push(line);
        }
      }
      return result;
    }

    let cleaned: string = text;
    if (allowSrtOverrides && cleaned.indexOf('{') >= 0) {
      const anchorMatch: RegExpMatchArray | null = cleaned.match(/\{\\an([1-9])\}/);
      if (anchorMatch !== null) { result.anchor = parseInt(anchorMatch[1], 10); }
      cleaned = cleaned.replace(/\{\\an([1-9])\}/g, '').replace(/\{\\[^}]*\}/g, '');
    }

    const state: HtmlStyleState = new HtmlStyleState();
    const lines: SubtitleLine[] = [];
    let currentLine: SubtitleLine = new SubtitleLine();
    let buffer: string = '';
    const flushRun = (): void => {
      if (buffer.length === 0) { return; }
      const run: SubtitleRun = new SubtitleRun(buffer);
      run.color = state.color; run.bold = state.bold; run.italic = state.italic; run.underline = state.underline;
      SubtitleHtmlParser.appendRun(currentLine, run);
      buffer = '';
    };
    const newLine = (): void => {
      flushRun();
      if (currentLine.runs.length > 0 || lines.length === 0) { lines.push(currentLine); }
      currentLine = new SubtitleLine();
    };

    for (let i = 0; i < cleaned.length; ) {
      const ch: string = cleaned.charAt(i);
      if (state.skipRuby) {
        if (ch === '<') {
          const close: number = cleaned.indexOf('>', i + 1);
          if (close >= 0) {
            const tag: string = cleaned.substring(i + 1, close).trim().toLowerCase();
            if (tag === '/rt' || tag === 'rt' || tag === 'ruby' || tag === '/ruby') { state.skipRuby = false; }
            i = close + 1; continue;
          }
        }
        i++; continue;
      }
      if (ch === '<') {
        const close: number = cleaned.indexOf('>', i + 1);
        if (close < 0) { buffer += ch; i++; continue; }
        flushRun();
        const rawTag: string = cleaned.substring(i + 1, close).trim();
        SubtitleHtmlParser.applyTag(rawTag, state, result);
        const low: string = rawTag.toLowerCase();
        if (low === 'br' || low === 'br/') { newLine(); }
        i = close + 1; continue;
      }
      if (ch === '&') {
        const semi: number = cleaned.indexOf(';', i + 1);
        if (semi > i && semi - i <= 12) {
          const decoded: string = SubtitleHtmlParser.decodeEntity(cleaned.substring(i, semi + 1));
          if (decoded.length > 0) { buffer += decoded; i = semi + 1; continue; }
        }
      }
      if (ch === '\r') { i++; continue; }
      if (ch === '\n') { newLine(); i++; continue; }
      buffer += ch; i++;
    }
    flushRun();
    if (currentLine.runs.length > 0 || lines.length === 0) { lines.push(currentLine); }
    result.lines = SubtitleHtmlParser.limitLines(lines);
    return result;
  }

  private static applyTag(rawTag: string, state: HtmlStyleState, result: SubtitleHtmlResult): void {
    const low: string = rawTag.toLowerCase().trim();
    if (low === 'i' || low === '/i') { state.italic = low === 'i'; }
    else if (low === 'b' || low === 'strong' || low === '/b' || low === '/strong') { state.bold = !low.startsWith('/'); }
    else if (low === 'u' || low === 's' || low === 'strike' || low === '/u' || low === '/s' || low === '/strike') { state.underline = !low.startsWith('/'); }
    else if (low.startsWith('font') || low.startsWith('span')) {
      const m: RegExpMatchArray | null = rawTag.match(low.startsWith('font') ? /color\s*=\s*["']?([^"'\s>]+)/i : /color\s*:\s*([^;"'\s]+)/i);
      if (m !== null) { state.color = SubtitleColor.normalize(m[1]); }
    } else if (low === '/font' || low === '/c') { state.color = ''; }
    else if (low.startsWith('c.') || low.startsWith('c ')) {
      const dot: number = low.indexOf('.');
      if (dot > 0) { state.color = SubtitleColor.normalize(low.substring(dot + 1).replace(/[^a-z0-9#]/g, '')); }
    } else if (low === 'rt') { state.skipRuby = true; }
    else if (low !== 'ruby' && low !== '/ruby' && !low.startsWith('v ') && low !== '/v' && !low.startsWith('lang') && !low.startsWith('/') && low.length > 0) {
      result.simplified = true;
    }
  }

  static appendRun(line: SubtitleLine, run: SubtitleRun): void {
    if (run.text.length === 0) { return; }
    if (line.runs.length > 0) {
      const last: SubtitleRun = line.runs[line.runs.length - 1];
      if (last.color === run.color && last.bold === run.bold && last.italic === run.italic &&
        last.underline === run.underline && Math.abs(last.fontScale - run.fontScale) < 0.001) {
        last.text += run.text;
        return;
      }
    }
    line.runs.push(run);
  }

  static limitLines(lines: SubtitleLine[]): SubtitleLine[] {
    const output: SubtitleLine[] = [];
    const maxLines: number = Math.min(lines.length, SubtitleLimits.MAX_MODEL_LINES);
    for (let i = 0; i < maxLines; i++) {
      const out: SubtitleLine = new SubtitleLine();
      let used: number = 0;
      for (let r = 0; r < lines[i].runs.length && used < SubtitleLimits.MAX_LINE_CHARS; r++) {
        const src: SubtitleRun = lines[i].runs[r];
        const rem: number = SubtitleLimits.MAX_LINE_CHARS - used;
        const text: string = src.text.length > rem ? src.text.substring(0, Math.max(0, rem - 1)) + '…' : src.text;
        if (text.length === 0) { continue; }
        const run: SubtitleRun = new SubtitleRun(text);
        run.color = src.color; run.bold = src.bold; run.italic = src.italic;
        run.underline = src.underline; run.fontScale = src.fontScale;
        out.runs.push(run);
        used += text.length;
      }
      output.push(out);
    }
    return output;
  }

  static decodeEntity(entity: string): string {
    const named: string | undefined = NAMED_ENTITIES.get(entity.toLowerCase());
    if (named !== undefined) { return named; }
    const num: RegExpMatchArray | null = entity.match(/^&#(?:([0-9]{1,7})|[xX]([0-9a-fA-F]{1,6}));$/);
    if (num !== null) {
      const code: number = num[1] !== undefined ? parseInt(num[1], 10) : parseInt(num[2], 16);
      return code > 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF) ? String.fromCodePoint(code) : '';
    }
    return entity;
  }

  static alignFromCueSetting(value: string): SubtitleAlign {
    const low: string = value.toLowerCase();
    return (low === 'start' || low === 'left') ? SubtitleAlign.START :
      ((low === 'end' || low === 'right') ? SubtitleAlign.END : SubtitleAlign.CENTER);
  }
}
