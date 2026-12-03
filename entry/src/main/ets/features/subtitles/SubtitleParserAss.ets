import {
  SubtitleAlign,
  SubtitleCue,
  SubtitleLine,
  SubtitleRun
} from './SubtitleTypes';
import {
  SubtitleColor,
  SubtitleHtmlParser,
  SubtitleTime
} from './SubtitleTextUtil';
import {
  SubtitleParserCommon,
  SubtitleParseOutcome
} from './SubtitleParserCommon';

class AssStyle {
  name: string = 'Default';
  fontName: string = '';
  fontSize: number = 48;
  primaryColor: string = '#FFFFFF';
  outlineColor: string = '#000000';
  backColor: string = '#000000';
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  strikeOut: boolean = false;
  scaleX: number = 100;
  scaleY: number = 100;
  outline: number = 2;
  shadow: number = 1;
  alignment: number = 2;
  marginV: number = 0;
  encoding: number = 1;
}

class AssScript {
  playResX: number = 384;
  playResY: number = 288;
  styles: Map<string, AssStyle> = new Map<string, AssStyle>();
  defaultStyle: AssStyle = new AssStyle();
  scaledBorderAndShadow: boolean = true;
  /** [V4 Styles] uses the legacy 1..11 alignment numbering. */
  legacyStyles: boolean = false;
}

class AssFieldNames {
  names: string[] = [];

  indexOf(name: string): number {
    const lower: string = name.toLowerCase();
    for (let i = 0; i < this.names.length; i++) {
      if (this.names[i].toLowerCase() === lower) {
        return i;
      }
    }
    return -1;
  }
}

class AssTextState {
  color: string = '#FFFFFF';
  alpha: number = 255;
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  /** Absolute scale from the style font size (cue-level). */
  baseScale: number = 1;
  /** Absolute scale including inline \\fs / \\fscx / \\fscy. */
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

class AssTextOutcome {
  lines: SubtitleLine[] = [];
  state: AssTextState = new AssTextState();
}

/** ASS/SSA basic parser: Dialogue, style table, colors, \\an/\\pos, cleanup. */
export class SubtitleParserAss {
  static parse(text: string): SubtitleParseOutcome {
    const script: AssScript = new AssScript();
    const normalized: string = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const lines: string[] = normalized.split('\n');
    let section: string = '';
    let styleFormat: AssFieldNames = new AssFieldNames();
    let eventFormat: AssFieldNames = new AssFieldNames();
    const cues: SubtitleCue[] = [];
    let simplified: number = 0;
    let rawIndex: number = 0;

    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.toLowerCase();
        if (section.indexOf('styles') >= 0) {
          script.legacyStyles = section.indexOf('v4+') < 0;
        }
        continue;
      }
      const colon: number = line.indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key: string = line.substring(0, colon).trim();
      const value: string = line.substring(colon + 1).trim();
      const lowerKey: string = key.toLowerCase();
      if (section.indexOf('script info') >= 0) {
        SubtitleParserAss.applyScriptInfo(script, lowerKey, value);
        continue;
      }
      if (section.indexOf('styles') >= 0) {
        if (lowerKey === 'format') {
          styleFormat = SubtitleParserAss.parseFormat(value);
        } else if (lowerKey === 'style') {
          const style: AssStyle | undefined = SubtitleParserAss.parseStyle(
            value, styleFormat, script);
          if (style !== undefined) {
            script.styles.set(style.name.toLowerCase(), style);
            if (style.name.toLowerCase() === 'default') {
              script.defaultStyle = style;
            }
          }
        }
        continue;
      }
      if (section.indexOf('events') >= 0) {
        if (lowerKey === 'format') {
          eventFormat = SubtitleParserAss.parseFormat(value);
        } else if (lowerKey === 'dialogue') {
          const cue: SubtitleCue | undefined = SubtitleParserAss.parseDialogue(
            value, eventFormat, script, rawIndex);
          if (cue !== undefined) {
            if (cue.simplified) {
              simplified++;
            }
            cues.push(cue);
            rawIndex++;
          }
        }
        continue;
      }
      // [Fonts]/[Graphics]/[Aegisub ...] are intentionally ignored.
    }

    let warning: string = '';
    if (cues.length === 0) {
      warning = '未找到有效的 ASS/SSA 对话条目';
    }
    return SubtitleParserCommon.finalizeCues(cues, warning, simplified);
  }

  private static applyScriptInfo(script: AssScript, key: string, value: string): void {
    if (key === 'playresx') {
      const number: number = parseFloat(value);
      if (Number.isFinite(number) && number > 0) {
        script.playResX = number;
      }
    } else if (key === 'playresy') {
      const number: number = parseFloat(value);
      if (Number.isFinite(number) && number > 0) {
        script.playResY = number;
      }
    } else if (key === 'scaledborderandshadow') {
      script.scaledBorderAndShadow = value.toLowerCase() !== 'no';
    }
  }

  private static parseFormat(value: string): AssFieldNames {
    const fields: AssFieldNames = new AssFieldNames();
    const parts: string[] = value.split(',');
    for (let i = 0; i < parts.length; i++) {
      fields.names.push(parts[i].trim());
    }
    return fields;
  }

  private static parseStyle(value: string, format: AssFieldNames,
    script: AssScript): AssStyle | undefined {
    const count: number = format.names.length > 0 ? format.names.length : 23;
    const fields: string[] = SubtitleParserAss.splitFields(value, count);
    if (fields.length === 0) {
      return undefined;
    }
    const style: AssStyle = new AssStyle();
    style.name = SubtitleParserAss.field(fields, format, 'name', 'Default');
    style.fontName = SubtitleParserAss.field(fields, format, 'fontname', '');
    style.fontSize = SubtitleParserAss.numberField(fields, format, 'fontsize', 48);
    style.primaryColor = SubtitleParserAss.assColor(
      SubtitleParserAss.field(fields, format, 'primarycolour', '&H00FFFFFF'), 255);
    if (style.primaryColor.length === 0) {
      style.primaryColor = '#FFFFFFFF';
    }
    const outlineValue: string = SubtitleParserAss.field(fields, format, 'outlinecolour',
      SubtitleParserAss.field(fields, format, 'tertiarycolour', '#000000'));
    style.outlineColor = SubtitleParserAss.assColor(outlineValue, 255);
    style.backColor = SubtitleParserAss.assColor(
      SubtitleParserAss.field(fields, format, 'backcolour', '#000000'), 255);
    style.bold = SubtitleParserAss.boolField(fields, format, 'bold');
    style.italic = SubtitleParserAss.boolField(fields, format, 'italic');
    style.underline = SubtitleParserAss.boolField(fields, format, 'underline');
    style.strikeOut = SubtitleParserAss.boolField(fields, format, 'strikeout');
    style.scaleX = SubtitleParserAss.numberField(fields, format, 'scalex', 100);
    style.scaleY = SubtitleParserAss.numberField(fields, format, 'scaley', 100);
    style.outline = SubtitleParserAss.numberField(fields, format, 'outline', 2);
    style.shadow = SubtitleParserAss.numberField(fields, format, 'shadow', 1);
    style.alignment = Math.round(SubtitleParserAss.numberField(fields, format, 'alignment', 2));
    style.marginV = SubtitleParserAss.numberField(fields, format, 'marginv', 0);
    style.encoding = SubtitleParserAss.numberField(fields, format, 'encoding', 1);
    if (style.outline < 0) {
      style.outline = 0;
    }
    if (style.shadow < 0) {
      style.shadow = 0;
    }
    return style;
  }

  private static parseDialogue(value: string, format: AssFieldNames,
    script: AssScript, rawIndex: number): SubtitleCue | undefined {
    const count: number = format.names.length > 0 ? format.names.length : 10;
    const fields: string[] = SubtitleParserAss.splitFields(value, count);
    if (fields.length < 3) {
      return undefined;
    }
    const startText: string = SubtitleParserAss.field(fields, format, 'start', '');
    const endText: string = SubtitleParserAss.field(fields, format, 'end', '');
    const startMs: number = SubtitleTime.parse(startText);
    const endMs: number = SubtitleTime.parse(endText);
    if (startMs < 0 || endMs <= startMs) {
      return undefined;
    }
    const styleName: string = SubtitleParserAss.field(fields, format, 'style', 'Default');
    let style: AssStyle | undefined = script.styles.get(styleName.toLowerCase());
    if (style === undefined) {
      style = script.defaultStyle;
    }
    const textValue: string = SubtitleParserAss.field(fields, format, 'text', '');
    const layer: number = Math.round(SubtitleParserAss.numberField(fields, format, 'layer', 0));
    const outcome: AssTextOutcome = SubtitleParserAss.parseDialogueText(
      textValue, style, script);
    if (outcome.lines.length === 0) {
      return undefined;
    }
    const cue: SubtitleCue = SubtitleParserCommon.makeCue(
      startMs, endMs, outcome.lines, rawIndex, layer);
    cue.styleName = style.name;
    cue.anchor = outcome.state.anchor;
    cue.posXPct = outcome.state.posXPct;
    cue.posYPct = outcome.state.posYPct;
    cue.align = outcome.state.align;
    cue.fontSizeScale = SubtitleParserAss.clampScale(outcome.state.baseScale);
    cue.color = SubtitleColor.withAlpha(outcome.state.color, outcome.state.alpha);
    cue.bold = outcome.state.bold;
    cue.italic = outcome.state.italic;
    cue.outlineRatio = outcome.state.outlineRatio;
    cue.shadowRatio = outcome.state.shadowRatio;
    cue.simplified = outcome.state.simplified;
    return cue;
  }

  private static parseDialogueText(text: string, style: AssStyle,
    script: AssScript): AssTextOutcome {
    const outcome: AssTextOutcome = new AssTextOutcome();
    const state: AssTextState = new AssTextState();
    SubtitleParserAss.resetState(state, style, script);
    const lines: SubtitleLine[] = [];
    let current: SubtitleLine = new SubtitleLine();
    let buffer: string = '';

    const flush = (): void => {
      if (buffer.length === 0) {
        return;
      }
      const run: SubtitleRun = new SubtitleRun(buffer);
      run.color = SubtitleColor.withAlpha(state.color, state.alpha);
      run.bold = state.bold;
      run.italic = state.italic;
      run.underline = state.underline;
      run.fontScale = SubtitleParserAss.clampScale(
        state.fontScale / Math.max(0.1, state.baseScale));
      SubtitleParserAss.appendRun(current, run);
      buffer = '';
    };
    const newLine = (): void => {
      flush();
      lines.push(current);
      current = new SubtitleLine();
      if (lines.length >= 6) {
        // Keep a small over-budget window; the render layer caps at 2 lines.
        return;
      }
    };

    let i: number = 0;
    while (i < text.length) {
      const ch: string = text.charAt(i);
      if (ch === '{') {
        flush();
        const close: number = text.indexOf('}', i + 1);
        if (close < 0) {
          i++;
          continue;
        }
        const block: string = text.substring(i + 1, close);
        SubtitleParserAss.applyTagBlock(block, state, style, script);
        i = close + 1;
        continue;
      }
      if (ch === '\\' && i + 1 < text.length) {
        const next: string = text.charAt(i + 1);
        if (next === 'N' || next === 'n') {
          flush();
          newLine();
          i += 2;
          continue;
        }
        if (next === 'h') {
          buffer += ' ';
          i += 2;
          continue;
        }
      }
      if (ch === '\r') {
        i++;
        continue;
      }
      if (ch === '\n') {
        flush();
        newLine();
        i++;
        continue;
      }
      if (!state.drawing) {
        buffer += ch;
      }
      i++;
    }
    flush();
    if (current.runs.length > 0) {
      lines.push(current);
    }
    outcome.lines = SubtitleHtmlParser.limitLines(lines);
    outcome.state = state;
    return outcome;
  }

  private static resetState(state: AssTextState, style: AssStyle, script: AssScript): void {
    state.color = style.primaryColor;
    state.alpha = 255;
    state.bold = style.bold;
    state.italic = style.italic;
    state.underline = style.underline;
    const baseScale: number = SubtitleParserAss.fontScaleOf(style.fontSize, script) *
      Math.sqrt(Math.max(0.1, style.scaleX / 100) * Math.max(0.1, style.scaleY / 100));
    state.baseScale = baseScale;
    state.fontScale = baseScale;
    state.outlineRatio = style.outline / Math.max(1, script.playResY);
    state.shadowRatio = style.shadow / Math.max(1, script.playResY);
    state.anchor = SubtitleParserAss.styleAlignment(style.alignment, script.legacyStyles);
    state.posXPct = -1;
    state.posYPct = -1;
    state.drawing = false;
    state.simplified = false;
    state.align = SubtitleParserAss.alignForAnchor(state.anchor);
  }

  private static applyTagBlock(block: string, state: AssTextState,
    style: AssStyle, script: AssScript): void {
    const tags: string[] = SubtitleParserAss.splitTags(block);
    for (let i = 0; i < tags.length; i++) {
      SubtitleParserAss.applyTag(tags[i], state, style, script);
    }
  }

  private static applyTag(tag: string, state: AssTextState,
    style: AssStyle, script: AssScript): void {
    let text: string = tag.trim();
    if (text.length === 0) {
      return;
    }
    if (text.charAt(0) === '\\') {
      text = text.substring(1);
    }
    const paren: number = text.indexOf('(');
    let command: string = paren >= 0 ? text.substring(0, paren) : text;
    let rest: string = paren >= 0 ? text.substring(paren + 1) : '';
    if (rest.endsWith(')')) {
      rest = rest.substring(0, rest.length - 1);
    }
    const match: RegExpMatchArray | null = command.match(/^([0-9]?[a-z]+)(.*)$/i);
    if (match === null) {
      return;
    }
    const name: string = match[1].toLowerCase();
    const arg: string = (rest.length > 0 ? rest : match[2]).trim();

    if (name === 'n' || name === 'N') {
      return;
    }
    if (name === 'an') {
      const value: number = parseInt(arg, 10);
      if (value >= 1 && value <= 9) {
        state.anchor = value;
        state.align = SubtitleParserAss.alignForAnchor(value);
      }
      return;
    }
    if (name === 'pos') {
      const numbers: number[] = SubtitleParserAss.numbersFrom(arg);
      if (numbers.length >= 2) {
        state.posXPct = Math.max(0, Math.min(100, numbers[0] * 100 / script.playResX));
        state.posYPct = Math.max(0, Math.min(100, numbers[1] * 100 / script.playResY));
      }
      return;
    }
    if (name === 'move') {
      const numbers: number[] = SubtitleParserAss.numbersFrom(arg);
      if (numbers.length >= 2) {
        state.posXPct = Math.max(0, Math.min(100, numbers[0] * 100 / script.playResX));
        state.posYPct = Math.max(0, Math.min(100, numbers[1] * 100 / script.playResY));
      }
      state.simplified = true;
      return;
    }
    if (name === 'b') {
      state.bold = arg.length === 0 || arg !== '0';
      return;
    }
    if (name === 'i') {
      state.italic = arg.length === 0 || arg !== '0';
      return;
    }
    if (name === 'u') {
      state.underline = arg.length === 0 || arg !== '0';
      return;
    }
    if (name === 's') {
      state.underline = arg.length === 0 || arg !== '0';
      return;
    }
    if (name === 'fs') {
      const value: number = parseFloat(arg);
      if (Number.isFinite(value) && value > 0) {
        state.fontScale = SubtitleParserAss.fontScaleOf(value, script);
      }
      return;
    }
    if (name === 'fscx') {
      const value: number = parseFloat(arg);
      if (Number.isFinite(value) && value > 0) {
        state.fontScale *= Math.sqrt(Math.max(0.1, value / 100));
      }
      state.simplified = true;
      return;
    }
    if (name === 'fscy') {
      const value: number = parseFloat(arg);
      if (Number.isFinite(value) && value > 0) {
        state.fontScale *= Math.sqrt(Math.max(0.1, value / 100));
      }
      state.simplified = true;
      return;
    }
    if (name === 'c' || name === '1c' || name === '2c') {
      const color: string = SubtitleParserAss.assColor(arg, state.alpha);
      if (color.length > 0) {
        state.color = color;
      }
      return;
    }
    if (name === 'alpha' || name === '1a' || name === '2a') {
      const alpha: number = SubtitleParserAss.parseAlpha(arg);
      if (alpha >= 0) {
        state.alpha = 255 - alpha;
      }
      return;
    }
    if (name === 'bord') {
      const value: number = parseFloat(arg);
      if (Number.isFinite(value)) {
        state.outlineRatio = Math.max(0, value) / Math.max(1, script.playResY);
      }
      return;
    }
    if (name === 'shad') {
      const value: number = parseFloat(arg);
      if (Number.isFinite(value)) {
        state.shadowRatio = Math.max(0, value) / Math.max(1, script.playResY);
      }
      return;
    }
    if (name === 'r') {
      let target: AssStyle | undefined = style;
      if (arg.length > 0) {
        target = script.styles.get(arg.toLowerCase());
      }
      SubtitleParserAss.resetState(state, target !== undefined ? target : style, script);
      return;
    }
    if (name === 'p') {
      state.drawing = arg !== '0';
      return;
    }
    if (name === 'k' || name === 'kf' || name === 'ko' || name === 't' ||
      name === 'clip' || name === 'iclip' || name === 'org' || name === 'blur' ||
      name === 'be' || name === 'fr' || name === 'frz' || name === 'fax' ||
      name === 'fay' || name === 'fad') {
      state.simplified = true;
      return;
    }
    // q/fn/fe/2c/3c/4c and unknown tags are ignored; text is preserved.
  }

  private static splitTags(block: string): string[] {
    const tags: string[] = [];
    let start: number = 0;
    let depth: number = 0;
    for (let i = 0; i < block.length; i++) {
      const ch: string = block.charAt(i);
      if (ch === '(') {
        depth++;
      } else if (ch === ')') {
        if (depth > 0) {
          depth--;
        }
      } else if (ch === '\\' && depth === 0) {
        if (i > start) {
          tags.push(block.substring(start, i));
        }
        start = i;
      }
    }
    if (start < block.length) {
      tags.push(block.substring(start));
    }
    return tags;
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

  private static splitFields(value: string, expected: number): string[] {
    const fields: string[] = [];
    let start: number = 0;
    for (let i = 0; i < value.length && fields.length < expected - 1; i++) {
      if (value.charAt(i) === ',') {
        fields.push(value.substring(start, i).trim());
        start = i + 1;
      }
    }
    fields.push(value.substring(start));
    return fields;
  }

  private static field(fields: string[], format: AssFieldNames, name: string,
    fallback: string): string {
    const index: number = format.indexOf(name);
    if (index < 0 || index >= fields.length) {
      return fallback;
    }
    const value: string = fields[index].trim();
    return value.length > 0 ? value : fallback;
  }

  private static numberField(fields: string[], format: AssFieldNames,
    name: string, fallback: number): number {
    const index: number = format.indexOf(name);
    if (index < 0 || index >= fields.length) {
      return fallback;
    }
    const value: number = parseFloat(fields[index].replace('+', '').trim());
    return Number.isFinite(value) ? value : fallback;
  }

  private static boolField(fields: string[], format: AssFieldNames, name: string): boolean {
    const index: number = format.indexOf(name);
    if (index < 0 || index >= fields.length) {
      return false;
    }
    const value: string = fields[index].trim();
    return value === '1' || value === '-1' || value.toLowerCase() === 'true';
  }

  private static numbersFrom(value: string): number[] {
    const output: number[] = [];
    const parts: string[] = value.split(',');
    for (let i = 0; i < parts.length; i++) {
      const number: number = parseFloat(parts[i].trim());
      if (Number.isFinite(number)) {
        output.push(number);
      }
    }
    return output;
  }

  /** Converts &HAABBGGRR or &HBBGGRR to #AARRGGBB. */
  static assColor(value: string, defaultAlpha: number): string {
    let text: string = value.trim();
    if (text.startsWith('&H') || text.startsWith('&h')) {
      text = text.substring(2);
    } else if (text.startsWith('H') || text.startsWith('h')) {
      text = text.substring(1);
    }
    if (text.endsWith('&')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.length === 0) {
      return '';
    }
    let number: number = -1;
    if (/^[0-9a-fA-F]+$/.test(text)) {
      number = parseInt(text, 16);
    } else {
      const decimal: number = parseInt(text, 10);
      if (Number.isFinite(decimal)) {
        number = decimal;
      }
    }
    if (number < 0) {
      return '';
    }
    let alpha: number = defaultAlpha;
    let red: number = number & 0xFF;
    let green: number = (number >> 8) & 0xFF;
    let blue: number = (number >> 16) & 0xFF;
    if (text.length > 6) {
      const transparency: number = (number >> 24) & 0xFF;
      alpha = 255 - transparency;
    }
    return '#' + SubtitleParserAss.hex(alpha) + SubtitleParserAss.hex(red) +
      SubtitleParserAss.hex(green) + SubtitleParserAss.hex(blue);
  }

  private static parseAlpha(value: string): number {
    let text: string = value.trim();
    if (text.startsWith('&H') || text.startsWith('&h')) {
      text = text.substring(2);
    }
    if (text.endsWith('&')) {
      text = text.substring(0, text.length - 1);
    }
    const number: number = parseInt(text, 16);
    return Number.isFinite(number) ? Math.max(0, Math.min(255, number)) : -1;
  }

  private static hex(value: number): string {
    const clamped: number = Math.max(0, Math.min(255, Math.round(value)));
    const text: string = clamped.toString(16).toUpperCase();
    return text.length === 1 ? '0' + text : text;
  }

  private static styleAlignment(value: number, legacy: boolean): number {
    const mapped: number = legacy ? SubtitleParserAss.mapLegacyAlignment(value) : Math.round(value);
    if (mapped >= 1 && mapped <= 9) {
      return mapped;
    }
    return 2;
  }

  private static mapLegacyAlignment(value: number): number {
    if (value >= 1 && value <= 3) {
      return value;
    }
    if (value === 4) {
      return 5;
    }
    if (value === 5) {
      return 7;
    }
    if (value === 6) {
      return 8;
    }
    if (value === 7) {
      return 9;
    }
    if (value === 8) {
      return 5;
    }
    if (value === 9) {
      return 4;
    }
    if (value === 10) {
      return 5;
    }
    if (value === 11) {
      return 6;
    }
    return 2;
  }

  private static alignForAnchor(anchor: number): SubtitleAlign {
    if (anchor === 1 || anchor === 4 || anchor === 7) {
      return SubtitleAlign.START;
    }
    if (anchor === 3 || anchor === 6 || anchor === 9) {
      return SubtitleAlign.END;
    }
    return SubtitleAlign.CENTER;
  }

  /**
   * ASS font sizes are authored against PlayResY. Normalize by the script's
   * actual height so 24px/288p and 64px/720p land near the same visual size;
   * the 0.08 reference keeps common 24px/288p scripts readable on phones
   * without the oversized output of a raw 1:1 viewport scale.
   */
  private static fontScaleOf(fontSize: number, script: AssScript): number {
    if (!Number.isFinite(fontSize) || fontSize <= 0) {
      return 1;
    }
    const ratio: number = fontSize / Math.max(1, script.playResY);
    return Math.max(0.35, Math.min(2.8, ratio / 0.08));
  }

  private static clampScale(value: number): number {
    if (!Number.isFinite(value) || value <= 0) {
      return 1;
    }
    return Math.max(0.55, Math.min(2.4, value));
  }
}
