import { SubtitleCue, SubtitleLimits, SubtitleLine, SubtitleRun } from './SubtitleTypes';
import { SubtitleHtmlParser } from './SubtitleTextUtil';
import { SubtitleParseOutcome, SubtitleParserCommon } from './SubtitleParserCommon';

class TtmlCueSource {
  startMs: number = 0;
  endMs: number = 0;
  content: string = '';
  rawIndex: number = 0;
}

/** Linear-scan TTML subset parser: rejects DTD/ENTITY/XInclude, handles case-insensitive <p> and sorted open-ended cues. */
export class SubtitleParserTtml {
  static parse(text: string): SubtitleParseOutcome {
    const lowerAll: string = text.toLowerCase();
    if (lowerAll.indexOf('<!doctype') >= 0 || lowerAll.indexOf('<!entity') >= 0 ||
      lowerAll.indexOf('xinclude') >= 0 || lowerAll.indexOf('xi:include') >= 0) {
      throw new Error('TTML 包含不支持的 DTD/实体引用');
    }
    const body: string = SubtitleParserTtml.stripComments(text);
    const bodyLower: string = body.toLowerCase();
    const sources: TtmlCueSource[] = [];
    let pos: number = 0;
    let rawIdx: number = 0;
    while (sources.length < SubtitleLimits.MAX_CUES) {
      const open: number = bodyLower.indexOf('<p', pos);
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
      let close: number = -1;
      let closeEnd: number = openEnd;
      if (!selfClosing) {
        close = SubtitleParserTtml.findClosingP(bodyLower, openEnd + 1);
        if (close < 0) {
          break;
        }
        closeEnd = SubtitleParserTtml.findTagEnd(body, close + 3);
        if (closeEnd < 0) {
          break;
        }
      }
      const attrs: string = body.substring(open + 2, openEnd);
      const content: string = selfClosing ? '' : body.substring(openEnd + 1, close);
      const begin: string = SubtitleParserTtml.attribute(attrs, 'begin');
      const beginMs: number = SubtitleParserTtml.parseTime(begin);
      if (begin.length > 0 && beginMs >= 0) {
        const endText: string = SubtitleParserTtml.attribute(attrs, 'end');
        const durText: string = SubtitleParserTtml.attribute(attrs, 'dur');
        const endMs: number = SubtitleParserTtml.parseTime(endText);
        const durMs: number = SubtitleParserTtml.parseTime(durText);
        if (!((endText.length > 0 && endMs < 0) || (durText.length > 0 && durMs < 0))) {
          let resolvedEnd: number = endMs;
          if (durMs >= 0) {
            const durEnd: number = beginMs + durMs;
            resolvedEnd = endMs >= 0 ? Math.min(endMs, durEnd) : durEnd;
          }
          if (!(resolvedEnd > 86400000 || (resolvedEnd >= 0 && resolvedEnd <= beginMs))) {
            const src: TtmlCueSource = new TtmlCueSource();
            src.startMs = beginMs;
            src.endMs = resolvedEnd;
            src.content = content;
            src.rawIndex = rawIdx++;
            sources.push(src);
          }
        }
      }
      pos = closeEnd + 1;
    }

    // Sort by startMs BEFORE resolving open-ended cue durations so out-of-order <p> cues work accurately.
    sources.sort((a: TtmlCueSource, b: TtmlCueSource): number =>
      a.startMs !== b.startMs ? a.startMs - b.startMs : a.rawIndex - b.rawIndex);

    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    const styledDoc: boolean = lowerAll.indexOf('<style') >= 0 ||
      lowerAll.indexOf('<region') >= 0 || lowerAll.indexOf('<head') >= 0 || lowerAll.indexOf('tts:') >= 0;
    for (let i = 0; i < sources.length; i++) {
      const src: TtmlCueSource = sources[i];
      let endMs: number = src.endMs;
      if (endMs < 0) {
        const nextStart: number = i + 1 < sources.length ? sources[i + 1].startMs : 0;
        endMs = nextStart > src.startMs ? nextStart : src.startMs + 3000;
      }
      if (endMs > 86400000) {
        continue;
      }
      const lines: SubtitleLine[] = SubtitleParserTtml.linesFromHtml(src.content);
      if (lines.length === 0) {
        continue;
      }
      if (src.content.indexOf('<span') >= 0 || src.content.indexOf('style=') >= 0) {
        simplified++;
      }
      const cue: SubtitleCue = SubtitleParserCommon.makeCue(src.startMs, endMs, lines, src.rawIndex);
      if (src.endMs >= 0) {
        cue.endMs = endMs;
      }
      cues.push(cue);
    }
    if (styledDoc) {
      simplified++;
    }
    return SubtitleParserCommon.finalizeCues(cues, simplified > 0 ? 'TTML 样式/区域已简化' : '', simplified);
  }

  private static findClosingP(bodyLower: string, from: number): number {
    let pos: number = from;
    while (pos < bodyLower.length) {
      const idx: number = bodyLower.indexOf('</p', pos);
      if (idx < 0) {
        return -1;
      }
      const next: string = idx + 3 < bodyLower.length ? bodyLower.charAt(idx + 3) : '';
      if (next === '>' || /\s/.test(next)) {
        return idx;
      }
      pos = idx + 3;
    }
    return -1;
  }

  private static findTagEnd(text: string, from: number): number {
    let quote: string = '';
    for (let i = from; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (quote.length > 0) {
        if (ch === quote) { quote = ''; }
      } else if (ch === '"' || ch === "'") {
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
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) { i++; }
      const start: number = i;
      while (i < attrs.length && !/[\s=>]/.test(attrs.charAt(i))) { i++; }
      const attrName: string = attrs.substring(start, i);
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) { i++; }
      if (i >= attrs.length) { return ''; }
      if (attrs.charAt(i) !== '=') { i++; continue; }
      i++;
      while (i < attrs.length && /\s/.test(attrs.charAt(i))) { i++; }
      const quote: string = i < attrs.length ? attrs.charAt(i) : '';
      if (quote !== '"' && quote !== "'") { i++; continue; }
      const end: number = attrs.indexOf(quote, i + 1);
      if (end < 0) { return ''; }
      if (attrName.toLowerCase() === name) {
        return attrs.substring(i + 1, end).trim();
      }
      i = end + 1;
    }
    return '';
  }

  static parseTime(value: string): number {
    const text: string = value.trim().toLowerCase();
    if (text.length === 0) {
      return -1;
    }
    const offsetMatch: RegExpExecArray | null = /^([0-9]+(?:\.[0-9]+)?)(ms|s)$/.exec(text);
    if (offsetMatch !== null) {
      const amount: number = parseFloat(offsetMatch[1]);
      if (!Number.isFinite(amount) || amount < 0) { return -1; }
      const ms: number = Math.round(offsetMatch[2] === 'ms' ? amount : amount * 1000);
      return ms <= 86400000 ? ms : -1;
    }
    const match: RegExpExecArray | null =
      /^(?:([0-9]{1,3}):)?([0-9]{1,2}):([0-9]{1,2})(?:\.([0-9]{1,3}))?(?::([0-9]{1,3}))?$/.exec(text);
    if (match === null || (match[4] !== undefined && match[5] !== undefined)) {
      return -1;
    }
    const hours: number = match[1] !== undefined ? parseInt(match[1], 10) : 0;
    const minutes: number = parseInt(match[2], 10);
    const seconds: number = parseInt(match[3], 10);
    if (!Number.isFinite(hours) || !Number.isFinite(minutes) || !Number.isFinite(seconds) ||
      minutes > 59 || seconds > 59) {
      return -1;
    }
    let fractionMs: number = 0;
    if (match[4] !== undefined) {
      fractionMs = parseInt((match[4] + '000').substring(0, 3), 10);
    } else if (match[5] !== undefined) {
      fractionMs = Math.round(parseInt(match[5], 10) * 1000 / 30);
    }
    const total: number = hours * 3600000 + minutes * 60000 + seconds * 1000 + fractionMs;
    return total >= 0 && total <= 86400000 ? total : -1;
  }

  private static stripComments(text: string): string {
    if (text.indexOf('<!--') < 0) {
      return text;
    }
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
      if (end < 0) { break; }
      pos = end + 3;
    }
    return out;
  }

  private static stripTags(text: string): string {
    let out: string = '';
    let i: number = 0;
    while (i < text.length) {
      const open: number = text.indexOf('<', i);
      if (open < 0) {
        out += text.substring(i);
        break;
      }
      out += text.substring(i, open);
      const end: number = SubtitleParserTtml.findTagEnd(text, open + 1);
      if (end < 0) { break; }
      i = end + 1;
    }
    return out;
  }

  private static linesFromHtml(content: string): SubtitleLine[] {
    let text: string = SubtitleParserTtml.stripTags(content.replace(/<br\s*\/?>/gi, '\n'));
    if (text.indexOf('&') >= 0) {
      text = text.replace(/&[#a-zA-Z0-9]+;/g, (entity: string): string => SubtitleHtmlParser.decodeEntity(entity));
    }
    const lines: SubtitleLine[] = [];
    const parts: string[] = text.substring(0, SubtitleLimits.MAX_CUE_CHARS * 2).split('\n');
    for (let i = 0; i < parts.length && lines.length < SubtitleLimits.MAX_MODEL_LINES; i++) {
      const clean: string = parts[i].replace(/\s+/g, ' ').trim();
      if (clean.length > 0) {
        const line: SubtitleLine = new SubtitleLine();
        line.runs.push(new SubtitleRun(clean.substring(0, SubtitleLimits.MAX_LINE_CHARS)));
        lines.push(line);
      }
    }
    return lines;
  }
}
