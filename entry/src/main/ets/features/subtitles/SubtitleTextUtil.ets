import {
  SubtitleAlign,
  SubtitleLimits,
  SubtitleLine,
  SubtitleRun
} from './SubtitleTypes';

export class SubtitleTime {
  /**
   * Parses SRT/VTT/ASS-style timestamps. Two-digit fractions are treated as
   * centiseconds (50 -> 500ms); three-digit fractions are milliseconds.
   */
  static parse(value: string): number {
    let text: string = value.trim().replace(',', '.');
    const parts: string[] = text.split(':');
    if (parts.length < 2) {
      return -1;
    }
    let hours: number = 0;
    let minutes: number = 0;
    let secondsPart: string = '';
    if (parts.length === 3) {
      hours = parseInt(parts[0], 10);
      minutes = parseInt(parts[1], 10);
      secondsPart = parts[2];
    } else {
      minutes = parseInt(parts[0], 10);
      secondsPart = parts[1];
    }
    if (!Number.isFinite(hours) || !Number.isFinite(minutes)) {
      hours = 0;
      minutes = 0;
    }
    const dot: number = secondsPart.indexOf('.');
    let seconds: number = 0;
    let fraction: number = 0;
    if (dot >= 0) {
      seconds = parseInt(secondsPart.substring(0, dot), 10);
      const fracText: string = secondsPart.substring(dot + 1).replace(/[^0-9]/g, '');
      if (fracText.length === 1) {
        fraction = parseInt(fracText, 10) * 100;
      } else if (fracText.length === 2) {
        fraction = parseInt(fracText, 10) * 10;
      } else if (fracText.length >= 3) {
        fraction = parseInt(fracText.substring(0, 3), 10);
      }
    } else {
      seconds = parseInt(secondsPart, 10);
    }
    if (!Number.isFinite(seconds)) {
      return -1;
    }
    return hours * 3600000 + minutes * 60000 + seconds * 1000 + fraction;
  }

  static formatOffset(ms: number): string {
    if (ms === 0) {
      return '0ms';
    }
    return (ms > 0 ? '+' : '') + ms + 'ms';
  }
}

export class SubtitleColor {
  static normalize(value: string): string {
    let text: string = value.trim();
    if (text.length === 0) {
      return '';
    }
    const named: string = SubtitleColor.named(text);
    if (named.length > 0) {
      return named;
    }
    if (text.startsWith('#')) {
      text = text.substring(1);
    }
    if (!/^[0-9a-fA-F]+$/.test(text)) {
      return '';
    }
    if (text.length === 3) {
      return '#' + text.charAt(0) + text.charAt(0) + text.charAt(1) + text.charAt(1) +
        text.charAt(2) + text.charAt(2);
    }
    if (text.length === 6) {
      return '#' + text.toUpperCase();
    }
    if (text.length === 8) {
      return '#' + text.toUpperCase();
    }
    return '';
  }

  static withAlpha(color: string, alpha: number): string {
    if (color.length !== 7) {
      return color;
    }
    const a: number = Math.max(0, Math.min(255, Math.round(alpha)));
    const hex: string = a.toString(16).toUpperCase();
    return '#' + (hex.length === 1 ? '0' + hex : hex) + color.substring(1);
  }

  private static named(value: string): string {
    const lower: string = value.toLowerCase();
    if (lower === 'white') {
      return '#FFFFFF';
    }
    if (lower === 'black') {
      return '#000000';
    }
    if (lower === 'red') {
      return '#FF0000';
    }
    if (lower === 'green') {
      return '#00FF00';
    }
    if (lower === 'blue') {
      return '#0000FF';
    }
    if (lower === 'yellow') {
      return '#FFFF00';
    }
    if (lower === 'cyan' || lower === 'aqua') {
      return '#00FFFF';
    }
    if (lower === 'magenta' || lower === 'fuchsia') {
      return '#FF00FF';
    }
    if (lower === 'gray' || lower === 'grey') {
      return '#808080';
    }
    return '';
  }
}

class HtmlStyleState {
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  skipRuby: boolean = false;
}

export class SubtitleHtmlResult {
  lines: SubtitleLine[] = [];
  anchor: number = 0;
  simplified: boolean = false;
}

/**
 * Parses the small HTML/override subset shared by SRT and WebVTT. Unknown tags
 * are stripped, never executed. Ruby annotations are skipped so the base text
 * stays readable.
 */
export class SubtitleHtmlParser {
  static parse(text: string, allowSrtOverrides: boolean, baseColor: string = ''): SubtitleHtmlResult {
    const result: SubtitleHtmlResult = new SubtitleHtmlResult();
    let cleaned: string = text;
    if (allowSrtOverrides) {
      const anchorMatch: RegExpMatchArray | null = cleaned.match(/\{\\an([1-9])\}/);
      if (anchorMatch !== null) {
        result.anchor = parseInt(anchorMatch[1], 10);
      }
      cleaned = cleaned.replace(/\{\\an([1-9])\}/g, '');
      cleaned = cleaned.replace(/\{\\[^}]*\}/g, '');
    }

    const state: HtmlStyleState = new HtmlStyleState();
    const lines: SubtitleLine[] = [];
    let currentLine: SubtitleLine = new SubtitleLine();
    let buffer: string = '';

    const flushRun = (): void => {
      if (buffer.length === 0) {
        return;
      }
      const run: SubtitleRun = new SubtitleRun(buffer);
      run.color = state.color;
      run.bold = state.bold;
      run.italic = state.italic;
      run.underline = state.underline;
      SubtitleHtmlParser.appendRun(currentLine, run);
      buffer = '';
    };
    const newLine = (): void => {
      flushRun();
      if (currentLine.runs.length > 0 || lines.length === 0) {
        lines.push(currentLine);
      }
      currentLine = new SubtitleLine();
    };

    let i: number = 0;
    while (i < cleaned.length) {
      const ch: string = cleaned.charAt(i);
      if (state.skipRuby) {
        if (ch === '<') {
          const close: number = cleaned.indexOf('>', i + 1);
          if (close >= 0) {
            const tag: string = cleaned.substring(i + 1, close).trim().toLowerCase();
            if (tag === '/rt' || tag === 'rt' || tag === 'ruby' || tag === '/ruby') {
              state.skipRuby = false;
            }
            i = close + 1;
            continue;
          }
        }
        i++;
        continue;
      }
      if (ch === '<') {
        const close: number = cleaned.indexOf('>', i + 1);
        if (close < 0) {
          buffer += ch;
          i++;
          continue;
        }
        flushRun();
        const rawTag: string = cleaned.substring(i + 1, close).trim();
        SubtitleHtmlParser.applyTag(rawTag, state, result);
        if (rawTag.toLowerCase() === 'br' || rawTag.toLowerCase() === 'br/') {
          newLine();
        }
        i = close + 1;
        continue;
      }
      if (ch === '&') {
        const semi: number = cleaned.indexOf(';', i + 1);
        if (semi > i && semi - i <= 12) {
          const entity: string = cleaned.substring(i, semi + 1);
          const decoded: string = SubtitleHtmlParser.decodeEntity(entity);
          if (decoded.length > 0) {
            buffer += decoded;
            i = semi + 1;
            continue;
          }
        }
      }
      if (ch === '\r') {
        i++;
        continue;
      }
      if (ch === '\n') {
        newLine();
        i++;
        continue;
      }
      buffer += ch;
      i++;
    }
    flushRun();
    if (currentLine.runs.length > 0 || lines.length === 0) {
      lines.push(currentLine);
    }
    result.lines = SubtitleHtmlParser.limitLines(lines);
    return result;
  }

  private static applyTag(rawTag: string, state: HtmlStyleState, result: SubtitleHtmlResult): void {
    const lower: string = rawTag.toLowerCase().trim();
    if (lower === 'i') {
      state.italic = true;
    } else if (lower === '/i') {
      state.italic = false;
    } else if (lower === 'b' || lower === 'strong') {
      state.bold = true;
    } else if (lower === '/b' || lower === '/strong') {
      state.bold = false;
    } else if (lower === 'u') {
      state.underline = true;
    } else if (lower === '/u') {
      state.underline = false;
    } else if (lower === 's' || lower === 'strike') {
      state.underline = true;
    } else if (lower === '/s' || lower === '/strike') {
      state.underline = false;
    } else if (lower.startsWith('font')) {
      const colorMatch: RegExpMatchArray | null = rawTag.match(/color\s*=\s*["']?([^"'\s>]+)/i);
      if (colorMatch !== null) {
        state.color = SubtitleColor.normalize(colorMatch[1]);
      }
    } else if (lower === '/font') {
      state.color = '';
    } else if (lower.startsWith('c.') || lower.startsWith('c ')) {
      const dot: number = lower.indexOf('.');
      if (dot > 0) {
        state.color = SubtitleColor.normalize(lower.substring(dot + 1).replace(/[^a-z0-9#]/g, ''));
      }
    } else if (lower === '/c') {
      state.color = '';
    } else if (lower === 'rt') {
      state.skipRuby = true;
    } else if (lower === 'ruby') {
      // Keep base text; annotation handling starts at <rt>.
    } else if (lower.startsWith('v ') || lower === '/v' || lower.startsWith('lang') ||
      lower === 'ruby' || lower === '/ruby') {
      // Speaker/language wrappers do not change the rendered text.
    } else if (lower.startsWith('span')) {
      const colorMatch: RegExpMatchArray | null = rawTag.match(/color\s*:\s*([^;"'\s]+)/i);
      if (colorMatch !== null) {
        state.color = SubtitleColor.normalize(colorMatch[1]);
      }
    } else if (lower.startsWith('/')) {
      // Unknown closing tags are ignored.
    } else if (lower.length > 0) {
      result.simplified = true;
    }
  }

  private static appendRun(line: SubtitleLine, run: SubtitleRun): void {
    if (run.text.length === 0) {
      return;
    }
    if (line.runs.length > 0) {
      const last: SubtitleRun = line.runs[line.runs.length - 1];
      if (last.color === run.color && last.bold === run.bold &&
        last.italic === run.italic && last.underline === run.underline &&
        Math.abs(last.fontScale - run.fontScale) < 0.001) {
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
      const runs: SubtitleRun[] = lines[i].runs;
      for (let r = 0; r < runs.length; r++) {
        if (used >= SubtitleLimits.MAX_LINE_CHARS) {
          break;
        }
        const source: SubtitleRun = runs[r];
        let text: string = source.text;
        const remaining: number = SubtitleLimits.MAX_LINE_CHARS - used;
        if (text.length > remaining) {
          text = text.substring(0, Math.max(0, remaining - 1)) + '…';
        }
        if (text.length === 0) {
          continue;
        }
        const run: SubtitleRun = new SubtitleRun(text);
        run.color = source.color;
        run.bold = source.bold;
        run.italic = source.italic;
        run.underline = source.underline;
        run.fontScale = source.fontScale;
        out.runs.push(run);
        used += text.length;
      }
      output.push(out);
    }
    return output;
  }

  static decodeEntity(entity: string): string {
    const lower: string = entity.toLowerCase();
    if (lower === '&amp;') {
      return '&';
    }
    if (lower === '&lt;') {
      return '<';
    }
    if (lower === '&gt;') {
      return '>';
    }
    if (lower === '&quot;') {
      return '"';
    }
    if (lower === '&apos;' || lower === '&#39;') {
      return '\'';
    }
    if (lower === '&nbsp;') {
      return ' ';
    }
    const dec: RegExpMatchArray | null = entity.match(/^&#([0-9]{1,7});$/);
    if (dec !== null) {
      const code: number = parseInt(dec[1], 10);
      if (code > 0 && code <= 0x10FFFF) {
        return String.fromCodePoint(code);
      }
    }
    const hex: RegExpMatchArray | null = entity.match(/^&#x([0-9a-fA-F]{1,6});$/);
    if (hex !== null) {
      const code: number = parseInt(hex[1], 16);
      if (code > 0 && code <= 0x10FFFF) {
        return String.fromCodePoint(code);
      }
    }
    return entity;
  }

  static alignFromCueSetting(value: string): SubtitleAlign {
    const lower: string = value.toLowerCase();
    if (lower === 'start' || lower === 'left') {
      return SubtitleAlign.START;
    }
    if (lower === 'end' || lower === 'right') {
      return SubtitleAlign.END;
    }
    return SubtitleAlign.CENTER;
  }
}
