/**
 * S-13 TTML (subset): timed <p> cues, <br/> line breaks, entity decoding.
 * Styling/regions/animations are ignored (simplifiedCount).
 *
 * Parsing is a linear tag scan (no unclosed-tag regex backtracking), rejects
 * DTD/ENTITY/XInclude, caps model lines/chars per cue and validates timing
 * strictly. Input is already size-limited by the caller.
 */

import { SubtitleCue, SubtitleLimits, SubtitleLine, SubtitleRun } from './SubtitleTypes';
import { SubtitleParseOutcome, SubtitleParserCommon } from './SubtitleParserCommon';

class TtmlCueSource {
  startMs: number = 0;
  endMs: number = 0;
  content: string = '';
}

export class SubtitleParserTtml {
  static parse(text: string): SubtitleParseOutcome {
    const lower: string = text.toLowerCase();
    if (lower.indexOf('<!doctype') >= 0 || lower.indexOf('<!entity') >= 0 ||
      lower.indexOf('xinclude') >= 0) {
      throw new Error('TTML 包含不支持的 DTD/实体引用');
    }
    const body: string = SubtitleParserTtml.stripComments(text);
    const sources: TtmlCueSource[] = [];
    let pos: number = 0;
    while (sources.length < SubtitleLimits.MAX_CUES) {
      const open: number = body.indexOf('<p', pos);
      if (open < 0) {
        break;
      }
      const boundary: string = open + 2 < body.length ? body.charAt(open + 2) : '';
      if (!(boundary === '>' || boundary === '/' || /\s/.test(boundary))) {
        pos = open + 2;
        continue;
      }
      const openEnd: number = SubtitleParserTtml.findTagEnd(body, open + 2);
      if (openEnd < 0) {
        break;
      }
      const selfClosing: boolean = body.charAt(openEnd - 1) === '/';
      const close: number = selfClosing ? -1 : body.indexOf('</p', openEnd);
      if (!selfClosing && close < 0) {
        break;
      }
      const closeEnd: number = selfClosing ? openEnd : SubtitleParserTtml.findTagEnd(body, close + 3);
      if (!selfClosing && closeEnd < 0) {
        break;
      }
      const attrs: string = body.substring(open + 2, openEnd);
      const content: string = selfClosing ? '' : body.substring(openEnd + 1, close);
      const begin: string = SubtitleParserTtml.attribute(attrs, 'begin');
      const beginMs: number = SubtitleParserTtml.parseTime(begin);
      if (begin.length > 0 && beginMs >= 0) {
        const source: TtmlCueSource = new TtmlCueSource();
        source.startMs = beginMs;
        source.content = content;
        const endText: string = SubtitleParserTtml.attribute(attrs, 'end');
        const durText: string = SubtitleParserTtml.attribute(attrs, 'dur');
        const endMs: number = SubtitleParserTtml.parseTime(endText);
        const durMs: number = SubtitleParserTtml.parseTime(durText);
        if ((endText.length > 0 && endMs < 0) ||
          (durText.length > 0 && durMs < 0)) {
          pos = closeEnd + 1;
          continue;
        }
        source.endMs = endMs;
        if (durMs >= 0) {
          const durationEndMs: number = beginMs + durMs;
          source.endMs = endMs >= 0 ? Math.min(endMs, durationEndMs) : durationEndMs;
        }
        if (source.endMs > 86400000 || (source.endMs >= 0 && source.endMs <= beginMs)) {
          pos = closeEnd + 1;
          continue;
        }
        sources.push(source);
      }
      pos = closeEnd + 1;
    }
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    const styledDocument: boolean = lower.indexOf('<style') >= 0 ||
      lower.indexOf('<region') >= 0 || lower.indexOf('<head') >= 0 ||
      lower.indexOf('tts:') >= 0;
    for (let i = 0; i < sources.length; i++) {
      const source: TtmlCueSource = sources[i];
      let endMs: number = source.endMs;
      if (endMs < 0) {
        const nextStart: number = i + 1 < sources.length ? sources[i + 1].startMs : 0;
        endMs = nextStart > source.startMs ? nextStart : source.startMs + 3000;
      }
      if (endMs > 86400000) {
        continue;
      }
      const lines: SubtitleLine[] = SubtitleParserTtml.linesFromHtml(source.content);
      if (lines.length === 0) {
        continue;
      }
      if (source.content.indexOf('<span') >= 0 || source.content.indexOf('style=') >= 0) {
        simplified++;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(source.startMs, endMs, lines, i);
      if (source.endMs >= 0) {
        cue.endMs = endMs;
      }
      cues.push(cue);
    }
    if (styledDocument) {
      simplified++;
    }
    const warning: string = simplified > 0 ? 'TTML 样式/区域已简化' : '';
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static findTagEnd(text: string, from: number): number {
    let quote: string = '';
    for (let i = from; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (quote.length > 0) {
        if (ch === quote) {
          quote = '';
        }
        continue;
      }
      if (ch === '"' || ch === "'") {
        quote = ch;
      } else if (ch === '>') {
        return i;
      }
    }
    return -1;
  }

  private static attribute(attrs: string, name: string): string {
    let i: number = 0;
    while (i < attrs.length) {
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) {
        i++;
      }
      const nameStart: number = i;
      while (i < attrs.length && !/[\s=>]/.test(attrs.charAt(i))) {
        i++;
      }
      const attrName: string = attrs.substring(nameStart, i);
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) {
        i++;
      }
      if (i >= attrs.length) {
        return '';
      }
      if (attrs.charAt(i) !== '=') {
        i++;
        continue;
      }
      i++;
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) {
        i++;
      }
      const quote: string = i < attrs.length ? attrs.charAt(i) : '';
      if (quote !== '"' && quote !== "'") {
        i++;
        continue;
      }
      const valueStart: number = i + 1;
      const end: number = attrs.indexOf(quote, valueStart);
      if (end < 0) {
        return '';
      }
      if (attrName === name) {
        return attrs.substring(valueStart, end).trim();
      }
      i = end + 1;
    }
    return '';
  }

  /** Returns -1 for malformed values; callers skip those cues. */
  static parseTime(value: string): number {
    const text: string = value.trim().toLowerCase();
    if (text.length === 0) {
      return -1;
    }
    const offset: RegExp = /^([0-9]+(?:\.[0-9]+)?)(ms|s)$/;
    const offsetMatch: RegExpExecArray | null = offset.exec(text);
    if (offsetMatch !== null) {
      const amount: number = parseFloat(offsetMatch[1]);
      if (!Number.isFinite(amount) || amount < 0) {
        return -1;
      }
      const ms: number = Math.round(offsetMatch[2] === 'ms' ? amount : amount * 1000);
      return ms <= 86400000 ? ms : -1;
    }
    const clock: RegExp = /^(?:([0-9]{1,3}):)?([0-9]{1,2}):([0-9]{1,2})(?:\.([0-9]{1,3}))?(?::([0-9]{1,3}))?$/;
    const match: RegExpExecArray | null = clock.exec(text);
    if (match === null) {
      return -1;
    }
    const hours: number = match[1] !== undefined ? parseInt(match[1], 10) : 0;
    const minutes: number = parseInt(match[2], 10);
    const seconds: number = parseInt(match[3], 10);
    if (!Number.isFinite(hours) || !Number.isFinite(minutes) || !Number.isFinite(seconds) ||
      minutes > 59 || seconds > 59) {
      return -1;
    }
    if (match[4] !== undefined && match[5] !== undefined) {
      return -1;
    }
    let fractionMs: number = 0;
    if (match[4] !== undefined) {
      fractionMs = Math.round(parseInt((match[4] + '000').substring(0, 3), 10));
    } else if (match[5] !== undefined) {
      const frames: number = parseInt(match[5], 10);
      fractionMs = Math.round(frames * 1000 / 30);
    }
    const total: number = hours * 3600000 + minutes * 60000 + seconds * 1000 + fractionMs;
    return total >= 0 && total <= 86400000 ? total : -1;
  }

  private static stripComments(text: string): string {
    let out: string = '';
    let pos: number = 0;
    while (pos < text.length) {
      const start: number = text.indexOf('<!--', pos);
      if (start < 0) {
        out += text.substring(pos);
        break;
      }
      out += text.substring(pos, start);
      const end: number = text.indexOf('-->', start + 4);
      if (end < 0) {
        break;
      }
      pos = end + 3;
    }
    return out;
  }

  private static stripTags(text: string): string {
    let out: string = '';
    let i: number = 0;
    while (i < text.length) {
      const ch: string = text.charAt(i);
      if (ch !== '<') {
        out += ch;
        i++;
        continue;
      }
      const end: number = SubtitleParserTtml.findTagEnd(text, i + 1);
      if (end < 0) {
        break;
      }
      i = end + 1;
    }
    return out;
  }

  private static linesFromHtml(content: string): SubtitleLine[] {
    let text: string = content.replace(/<br\s*\/?>/gi, '\n');
    text = SubtitleParserTtml.stripTags(text);
    text = SubtitleParserTtml.decodeEntities(text);
    const lines: SubtitleLine[] = [];
    let lineText: string = '';
    const scanLimit: number = Math.min(text.length, SubtitleLimits.MAX_CUE_CHARS * 2);
    for (let i = 0; i <= scanLimit; i++) {
      const ch: string = i < scanLimit ? text.charAt(i) : '\n';
      if (ch === '\n') {
        const clean: string = lineText.replace(/\s+/g, ' ').trim();
        if (clean.length > 0) {
          const line: SubtitleLine = new SubtitleLine();
          line.runs.push(new SubtitleRun(clean.substring(0, SubtitleLimits.MAX_LINE_CHARS)));
          lines.push(line);
        }
        lineText = '';
        if (lines.length >= SubtitleLimits.MAX_MODEL_LINES) {
          break;
        }
        continue;
      }
      if (lineText.length < SubtitleLimits.MAX_LINE_CHARS) {
        lineText += ch;
      }
    }
    return lines;
  }

  private static decodeEntities(text: string): string {
    let out: string = '';
    let i: number = 0;
    while (i < text.length) {
      const ch: string = text.charAt(i);
      if (ch !== '&') {
        out += ch;
        i++;
        continue;
      }
      let end: number = -1;
      const limit: number = Math.min(text.length, i + 12);
      for (let j = i + 1; j < limit; j++) {
        if (text.charAt(j) === ';') {
          end = j;
          break;
        }
      }
      if (end < 0) {
        out += '&';
        i++;
        continue;
      }
      const token: string = text.substring(i + 1, end);
      let decoded: string = '';
      if (token.length > 2 && token.charAt(0) === '#' &&
        (token.charAt(1) === 'x' || token.charAt(1) === 'X')) {
        const digits: string = token.substring(2);
        if (/^[0-9a-fA-F]+$/.test(digits)) {
          const code: number = parseInt(digits, 16);
          decoded = SubtitleParserTtml.validCodePoint(code) ? String.fromCodePoint(code) : '';
        }
      } else if (token.length > 1 && token.charAt(0) === '#') {
        const digits: string = token.substring(1);
        if (/^[0-9]+$/.test(digits)) {
          const code: number = parseInt(digits, 10);
          decoded = SubtitleParserTtml.validCodePoint(code) ? String.fromCodePoint(code) : '';
        }
      } else {
        const lower: string = token.toLowerCase();
        if (lower === 'lt') {
          decoded = '<';
        } else if (lower === 'gt') {
          decoded = '>';
        } else if (lower === 'quot') {
          decoded = '"';
        } else if (lower === 'apos') {
          decoded = "'";
        } else if (lower === 'nbsp') {
          decoded = ' ';
        } else if (lower === 'amp') {
          decoded = '&';
        }
      }
      if (decoded.length === 0) {
        out += '&';
        i++;
        continue;
      }
      out += decoded;
      i = end + 1;
    }
    return out;
  }

  private static validCodePoint(code: number): boolean {
    if (!Number.isFinite(code) || code <= 0 || code > 0x10FFFF) {
      return false;
    }
    return !(code >= 0xD800 && code <= 0xDFFF);
  }
}
