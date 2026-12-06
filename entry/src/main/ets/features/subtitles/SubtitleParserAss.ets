import { SubtitleAlign, SubtitleCue, SubtitleLimits, SubtitleLine, SubtitleRun } from './SubtitleTypes';
import { SubtitleColor, SubtitleHtmlParser, SubtitleTime } from './SubtitleTextUtil';
import { SubtitleParserCommon, SubtitleParseOutcome } from './SubtitleParserCommon';

class AssStyle {
  name: string = 'Default';
  fontSize: number = 48;
  primaryColor: string = '#FFFFFFFF';
  outlineColor: string = '#FF000000';
  backColor: string = '#FF000000';
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  scaleX: number = 100;
  scaleY: number = 100;
  outline: number = 2;
  shadow: number = 1;
  alignment: number = 2;
}

class AssScript {
  playResX: number = 384;
  playResY: number = 288;
  styles: Map<string, AssStyle> = new Map<string, AssStyle>();
  defaultStyle: AssStyle = new AssStyle();
  scaledBorderAndShadow: boolean = true;
  legacyStyles: boolean = false;
}

class AssFieldMap {
  count: number = 0;
  index: Map<string, number> = new Map<string, number>();
  col(name: string): number { return this.index.get(name) ?? -1; }
}

class AssEventCols {
  count: number = 10; layer: number = 0; start: number = 1; end: number = 2; style: number = 3; text: number = 9;
}

class AssTextState {
  color: string = '#FFFFFFFF';
  alpha: number = 255;
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  fontSize: number = 48;
  scaleX: number = 100;
  scaleY: number = 100;
  baseScale: number = 1;
  fontScale: number = 1;
  outlineRatio: number = 0;
  shadowRatio: number = 0;
  anchor: number = 2;
  posXPct: number = -1;
  posYPct: number = -1;
  drawing: boolean = false;
  simplified: boolean = false;
  align: SubtitleAlign = SubtitleAlign.CENTER;
}

const SIMPLIFIED_TAGS: Set<string> = new Set<string>([
  'k', 'kf', 'ko', 't', 'clip', 'iclip', 'org', 'blur', 'be', 'fr', 'frz', 'fax', 'fay', 'fad'
]);
const LEGACY_ALIGN: number[] = [2, 1, 2, 3, 5, 7, 8, 9, 5, 4, 5, 6];

export class SubtitleParserAss {
  static parse(text: string): SubtitleParseOutcome {
    const script: AssScript = new AssScript();
    const lines: string[] = (text.indexOf('\r') >= 0 ? text.replace(/\r\n?/g, '\n') : text).split('\n');
    let section: number = 0;
    let styleFormat: AssFieldMap = new AssFieldMap();
    let eventCols: AssEventCols = new AssEventCols();
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;

    for (let i = 0; i < lines.length && cues.length < SubtitleLimits.MAX_CUES; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) { continue; }
      if (line.charCodeAt(0) === 91 && line.charCodeAt(line.length - 1) === 93) {
        const lower: string = line.toLowerCase();
        section = lower.indexOf('script info') >= 0 ? 1 :
          (lower.indexOf('styles') >= 0 ? 2 : (lower.indexOf('events') >= 0 ? 3 : 0));
        if (section === 2) { script.legacyStyles = lower.indexOf('v4+') < 0; }
        continue;
      }
      if (section === 0) { continue; }
      const colon: number = line.indexOf(':');
      if (colon <= 0) { continue; }
      const key: string = line.substring(0, colon).trim().toLowerCase();
      const value: string = line.substring(colon + 1).trim();
      if (section === 3) {
        if (key === 'dialogue') {
          const cue: SubtitleCue | undefined = SubtitleParserAss.parseDialogue(value, eventCols, script, rawIndex);
          if (cue !== undefined) {
            if (cue.simplified) { simplified++; }
            cues.push(cue); rawIndex++;
          }
        } else if (key === 'format') {
          eventCols = SubtitleParserAss.buildEventCols(SubtitleParserAss.parseFormat(value));
        }
      } else if (section === 1) {
        if (key === 'playresx' || key === 'playresy') {
          const n: number = parseFloat(value);
          if (Number.isFinite(n) && n > 0) { if (key === 'playresx') { script.playResX = n; } else { script.playResY = n; } }
        } else if (key === 'scaledborderandshadow') {
          script.scaledBorderAndShadow = value.toLowerCase() !== 'no';
        }
      } else if (section === 2) {
        if (key === 'format') { styleFormat = SubtitleParserAss.parseFormat(value); }
        else if (key === 'style') {
          const style: AssStyle | undefined = SubtitleParserAss.parseStyle(value, styleFormat);
          if (style !== undefined) {
            const k: string = style.name.toLowerCase();
            script.styles.set(k, style);
            if (k === 'default') { script.defaultStyle = style; }
          }
        }
      }
    }
    return SubtitleParserCommon.finalizeCues(cues, cues.length === 0 ? '未找到有效的 ASS/SSA 对话条目' : '', simplified);
  }

  private static parseFormat(value: string): AssFieldMap {
    const map: AssFieldMap = new AssFieldMap();
    const parts: string[] = value.split(',');
    map.count = parts.length;
    for (let i = 0; i < parts.length; i++) { map.index.set(parts[i].trim().toLowerCase(), i); }
    return map;
  }

  private static buildEventCols(fmt: AssFieldMap): AssEventCols {
    const c: AssEventCols = new AssEventCols();
    c.count = fmt.count > 0 ? fmt.count : 10;
    c.layer = fmt.col('layer'); c.start = fmt.col('start'); c.end = fmt.col('end');
    c.style = fmt.col('style'); c.text = fmt.col('text');
    return c;
  }

  private static parseStyle(value: string, fmt: AssFieldMap): AssStyle | undefined {
    const fields: string[] = SubtitleParserAss.splitFields(value, fmt.count > 0 ? fmt.count : 23);
    if (fields.length === 0) { return undefined; }
    const get = (name: string, fb: string): string => {
      const idx: number = fmt.col(name);
      return idx >= 0 && idx < fields.length && fields[idx].length > 0 ? fields[idx] : fb;
    };
    const num = (name: string, fb: number): number => {
      const idx: number = fmt.col(name);
      if (idx < 0 || idx >= fields.length) { return fb; }
      const v: number = parseFloat(fields[idx].replace('+', ''));
      return Number.isFinite(v) ? v : fb;
    };
    const bool = (name: string): boolean => { const s: string = get(name, ''); return s === '1' || s === '-1' || s.toLowerCase() === 'true'; };
    const s: AssStyle = new AssStyle();
    s.name = get('name', 'Default'); s.fontSize = num('fontsize', 48);
    s.primaryColor = SubtitleParserAss.assColor(get('primarycolour', '&H00FFFFFF'), 255) || '#FFFFFFFF';
    s.outlineColor = SubtitleParserAss.assColor(get('outlinecolour', get('tertiarycolour', '#000000')), 255);
    s.backColor = SubtitleParserAss.assColor(get('backcolour', '#000000'), 255);
    s.bold = bool('bold'); s.italic = bool('italic'); s.underline = bool('underline');
    s.scaleX = num('scalex', 100); s.scaleY = num('scaley', 100);
    s.outline = Math.max(0, num('outline', 2)); s.shadow = Math.max(0, num('shadow', 1));
    s.alignment = Math.round(num('alignment', 2));
    return s;
  }

  private static parseDialogue(value: string, cols: AssEventCols, script: AssScript, rawIndex: number): SubtitleCue | undefined {
    const fields: string[] = SubtitleParserAss.splitFields(value, cols.count);
    if (fields.length < 3 || cols.start < 0 || cols.end < 0 || cols.text < 0 ||
      cols.start >= fields.length || cols.end >= fields.length || cols.text >= fields.length) { return undefined; }
    const startMs: number = SubtitleTime.parse(fields[cols.start]);
    const endMs: number = SubtitleTime.parse(fields[cols.end]);
    if (startMs < 0 || endMs <= startMs) { return undefined; }
    const styleName: string = cols.style >= 0 && cols.style < fields.length ? fields[cols.style] : 'Default';
    const style: AssStyle = script.styles.get(styleName.toLowerCase()) ?? script.defaultStyle;
    const textValue: string = fields[cols.text];
    const layerRaw: number = cols.layer >= 0 && cols.layer < fields.length ? parseInt(fields[cols.layer], 10) : 0;
    const state: AssTextState = new AssTextState();
    SubtitleParserAss.resetState(state, style, script);
    let parsedLines: SubtitleLine[];
    if (textValue.indexOf('{') < 0 && textValue.indexOf('\\') < 0 && textValue.indexOf('\n') < 0) {
      const cleanText: string = textValue.indexOf('\r') >= 0 ? textValue.replace(/\r/g, '') : textValue;
      if (cleanText.length === 0) { return undefined; }
      const run: SubtitleRun = new SubtitleRun(cleanText.length > SubtitleLimits.MAX_LINE_CHARS ?
        cleanText.substring(0, SubtitleLimits.MAX_LINE_CHARS - 1) + '…' : cleanText);
      run.color = SubtitleColor.withAlpha(state.color, state.alpha);
      run.bold = state.bold; run.italic = state.italic; run.underline = state.underline;
      const line: SubtitleLine = new SubtitleLine();
      line.runs.push(run);
      parsedLines = [line];
    } else {
      parsedLines = SubtitleParserAss.parseDialogueText(textValue, style, script, state);
    }
    if (parsedLines.length === 0) { return undefined; }
    const cue: SubtitleCue = SubtitleParserCommon.makeCue(startMs, endMs, parsedLines, rawIndex, Number.isFinite(layerRaw) ? layerRaw : 0);
    cue.styleName = style.name; cue.anchor = state.anchor; cue.posXPct = state.posXPct; cue.posYPct = state.posYPct;
    cue.align = state.align; cue.fontSizeScale = SubtitleParserAss.clampScale(state.baseScale);
    cue.color = SubtitleColor.withAlpha(state.color, state.alpha);
    cue.bold = false; cue.italic = false;
    cue.outlineRatio = state.outlineRatio; cue.shadowRatio = state.shadowRatio; cue.simplified = state.simplified;
    return cue;
  }

  private static parseDialogueText(text: string, style: AssStyle, script: AssScript, state: AssTextState): SubtitleLine[] {
    const lines: SubtitleLine[] = [];
    let current: SubtitleLine = new SubtitleLine();
    let buffer: string = '';
    const flush = (): void => {
      if (buffer.length === 0) { return; }
      const run: SubtitleRun = new SubtitleRun(buffer);
      run.color = SubtitleColor.withAlpha(state.color, state.alpha);
      run.bold = state.bold; run.italic = state.italic; run.underline = state.underline;
      run.fontScale = SubtitleParserAss.clampScale(state.fontScale / Math.max(0.1, state.baseScale));
      SubtitleHtmlParser.appendRun(current, run);
      buffer = '';
    };
    const newLine = (): void => {
      flush();
      if (lines.length < 6) { lines.push(current); }
      current = new SubtitleLine();
    };
    for (let i = 0; i < text.length; ) {
      const ch: string = text.charAt(i);
      if (ch === '{') {
        flush();
        const close: number = text.indexOf('}', i + 1);
        if (close < 0) { i++; continue; }
        SubtitleParserAss.applyTagBlock(text.substring(i + 1, close), state, style, script);
        i = close + 1;
      } else if (ch === '\\' && i + 1 < text.length && (text.charAt(i + 1) === 'N' || text.charAt(i + 1) === 'n' || text.charAt(i + 1) === 'h')) {
        if (text.charAt(i + 1) === 'h') { buffer += ' '; } else { newLine(); }
        i += 2;
      } else if (ch === '\r') { i++; }
      else if (ch === '\n') { newLine(); i++; }
      else { if (!state.drawing) { buffer += ch; } i++; }
    }
    flush();
    if (current.runs.length > 0 && lines.length < 6) { lines.push(current); }
    return SubtitleHtmlParser.limitLines(lines);
  }

  private static recomputeScale(state: AssTextState, script: AssScript): void {
    const base: number = (!Number.isFinite(state.fontSize) || state.fontSize <= 0) ? 1 :
      Math.max(0.35, Math.min(2.8, (state.fontSize / Math.max(1, script.playResY)) / 0.08));
    state.fontScale = base * Math.sqrt(Math.max(0.1, state.scaleX / 100) * Math.max(0.1, state.scaleY / 100));
  }

  private static resetState(state: AssTextState, style: AssStyle, script: AssScript): void {
    state.color = style.primaryColor; state.alpha = 255;
    state.bold = style.bold; state.italic = style.italic; state.underline = style.underline;
    state.fontSize = style.fontSize; state.scaleX = style.scaleX; state.scaleY = style.scaleY;
    SubtitleParserAss.recomputeScale(state, script);
    state.baseScale = state.fontScale;
    state.outlineRatio = style.outline / Math.max(1, script.playResY);
    state.shadowRatio = style.shadow / Math.max(1, script.playResY);
    const mapped: number = script.legacyStyles ?
      (style.alignment >= 1 && style.alignment <= 11 ? LEGACY_ALIGN[style.alignment] : 2) : Math.round(style.alignment);
    state.anchor = mapped >= 1 && mapped <= 9 ? mapped : 2;
    state.posXPct = -1; state.posYPct = -1; state.drawing = false; state.simplified = false;
    state.align = SubtitleParserAss.alignForAnchor(state.anchor);
  }

  private static applyTagBlock(block: string, state: AssTextState, style: AssStyle, script: AssScript): void {
    let start: number = 0;
    let depth: number = 0;
    for (let i = 0; i <= block.length; i++) {
      const ch: string = i < block.length ? block.charAt(i) : '\\';
      if (ch === '(') { depth++; }
      else if (ch === ')' && depth > 0) { depth--; }
      else if (ch === '\\' && depth === 0) {
        if (i > start) { SubtitleParserAss.applyTag(block.substring(start, i), state, style, script); }
        start = i;
      }
    }
  }

  private static applyTag(tag: string, state: AssTextState, style: AssStyle, script: AssScript): void {
    let text: string = tag.trim();
    if (text.length === 0) { return; }
    if (text.charCodeAt(0) === 92) { text = text.substring(1); }
    const paren: number = text.indexOf('(');
    const command: string = paren >= 0 ? text.substring(0, paren) : text;
    let rest: string = paren >= 0 ? text.substring(paren + 1) : '';
    if (rest.endsWith(')')) { rest = rest.substring(0, rest.length - 1); }
    const match: RegExpMatchArray | null = command.match(/^([0-9]?[a-z]+)(.*)$/i);
    if (match === null) { return; }
    const name: string = match[1].toLowerCase();
    const arg: string = (rest.length > 0 ? rest : match[2]).trim();
    if (name === 'n') { return; }
    if (name === 'an') {
      const v: number = parseInt(arg, 10);
      if (v >= 1 && v <= 9) { state.anchor = v; state.align = SubtitleParserAss.alignForAnchor(v); }
    } else if (name === 'pos' || name === 'move') {
      const nums: number[] = arg.split(',').map((s: string): number => parseFloat(s.trim())).filter((n: number): boolean => Number.isFinite(n));
      if (nums.length >= 2) {
        state.posXPct = Math.max(0, Math.min(100, nums[0] * 100 / script.playResX));
        state.posYPct = Math.max(0, Math.min(100, nums[1] * 100 / script.playResY));
      }
      if (name === 'move') { state.simplified = true; }
    } else if (name === 'b') { state.bold = arg.length === 0 || arg !== '0'; }
    else if (name === 'i') { state.italic = arg.length === 0 || arg !== '0'; }
    else if (name === 'u' || name === 's') { state.underline = arg.length === 0 || arg !== '0'; }
    else if (name === 'fs' || name === 'fscx' || name === 'fscy') {
      const v: number = parseFloat(arg);
      if (Number.isFinite(v) && v > 0) {
        if (name === 'fs') { state.fontSize = v; } else if (name === 'fscx') { state.scaleX = v; } else { state.scaleY = v; }
        SubtitleParserAss.recomputeScale(state, script);
      }
      if (name !== 'fs') { state.simplified = true; }
    } else if (name === 'c' || name === '1c' || name === '2c') {
      const color: string = SubtitleParserAss.assColor(arg, state.alpha);
      if (color.length > 0) { state.color = color; }
    } else if (name === 'alpha' || name === '1a' || name === '2a') {
      const clean: string = arg.replace(/^&?[hH]/, '').replace(/&$/, '');
      const a: number = parseInt(clean, 16);
      if (Number.isFinite(a)) { state.alpha = 255 - Math.max(0, Math.min(255, a)); }
    } else if (name === 'bord' || name === 'shad') {
      const v: number = parseFloat(arg);
      if (Number.isFinite(v)) {
        const ratio: number = Math.max(0, v) / Math.max(1, script.playResY);
        if (name === 'bord') { state.outlineRatio = ratio; } else { state.shadowRatio = ratio; }
      }
    } else if (name === 'r') {
      SubtitleParserAss.resetState(state, (arg.length > 0 ? script.styles.get(arg.toLowerCase()) : undefined) ?? style, script);
    } else if (name === 'p') { state.drawing = arg !== '0'; }
    else if (SIMPLIFIED_TAGS.has(name)) { state.simplified = true; }
  }

  private static splitFields(value: string, expected: number): string[] {
    const fields: string[] = [];
    let start: number = 0;
    for (let i = 0; i < value.length && fields.length < expected - 1; i++) {
      if (value.charCodeAt(i) === 44) { fields.push(value.substring(start, i).trim()); start = i + 1; }
    }
    fields.push(value.substring(start));
    return fields;
  }

  static assColor(value: string, defaultAlpha: number): string {
    let text: string = value.trim();
    let explicitHex: boolean = false;
    if (text.startsWith('&H') || text.startsWith('&h')) { text = text.substring(2); explicitHex = true; }
    else if (text.startsWith('H') || text.startsWith('h')) { text = text.substring(1); explicitHex = true; }
    if (text.endsWith('&')) { text = text.substring(0, text.length - 1); explicitHex = true; }
    if (text.length === 0) { return ''; }
    let num: number = -1;
    let hasAlpha: boolean = false;
    if (explicitHex || /[a-fA-F]/.test(text)) {
      if (!/^[0-9a-fA-F]+$/.test(text)) { return ''; }
      num = parseInt(text, 16); hasAlpha = text.length > 6;
    } else if (/^-?[0-9]+$/.test(text)) {
      num = parseInt(text, 10) >>> 0; hasAlpha = num > 0xFFFFFF;
    }
    if (!Number.isFinite(num) || num < 0) { return ''; }
    const hex = (v: number): string => Math.max(0, Math.min(255, Math.round(v))).toString(16).toUpperCase().padStart(2, '0');
    const alpha: number = hasAlpha ? 255 - ((num >>> 24) & 0xFF) : defaultAlpha;
    return '#' + hex(alpha) + hex(num & 0xFF) + hex((num >>> 8) & 0xFF) + hex((num >>> 16) & 0xFF);
  }

  private static alignForAnchor(anchor: number): SubtitleAlign {
    if (anchor === 1 || anchor === 4 || anchor === 7) { return SubtitleAlign.START; }
    return (anchor === 3 || anchor === 6 || anchor === 9) ? SubtitleAlign.END : SubtitleAlign.CENTER;
  }

  private static clampScale(value: number): number {
    return !Number.isFinite(value) || value <= 0 ? 1 : Math.max(0.55, Math.min(2.4, value));
  }
}
