/**
 * Text-subtitle model shared by the parsers, index and PlayerPage overlay.
 *
 * Everything here is plain data so the parsers remain usable outside ArkUI
 * (unit tests / future taskpool work). Bitmap subtitles (PGS/VobSub) and full
 * libass effects are intentionally out of scope for M1.
 */

export enum SubtitleFormat {
  SRT = 'srt',
  VTT = 'vtt',
  ASS = 'ass',
  SSA = 'ssa',
  SMI = 'smi',
  MICRODVD = 'microdvd',
  SUBVIEWER = 'subviewer',
  TTML = 'ttml',
  UNKNOWN = 'unknown'
}

export enum SubtitleSourceKind {
  NONE = 'none',
  EXTERNAL = 'external',
  DEMO = 'demo',
  EMBEDDED = 'embedded'
}

export enum SubtitleAlign {
  START = 'start',
  CENTER = 'center',
  END = 'end'
}

export enum SubtitlePosition {
  BOTTOM = 'bottom',
  MIDDLE = 'middle',
  TOP = 'top'
}

export class SubtitleLimits {
  static readonly MAX_FILE_BYTES: number = 10 * 1024 * 1024;
  static readonly MAX_CUES: number = 20000;
  static readonly MAX_CUE_CHARS: number = 2000;
  static readonly MAX_LINE_CHARS: number = 400;
  static readonly MAX_MODEL_LINES: number = 4;
  static readonly MAX_RENDER_LINES: number = 2;
  static readonly OFFSET_MIN_MS: number = -60000;
  static readonly OFFSET_MAX_MS: number = 60000;
  static readonly OFFSET_STEPS: number[] = [10, 50, 100];
}

/** One styled fragment inside a subtitle line. */
export class SubtitleRun {
  text: string = '';
  /** #RRGGBB or #AARRGGBB; empty means inherit the cue/user color. */
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  /** Relative to the base cue font size; ASS \\fs / \\fscx / \\fscy. */
  fontScale: number = 1;

  constructor(text: string = '') {
    this.text = text;
  }
}

export class SubtitleLine {
  runs: SubtitleRun[] = [];

  plainText(): string {
    let text: string = '';
    for (let i = 0; i < this.runs.length; i++) {
      text += this.runs[i].text;
    }
    return text;
  }
}

/** Unified cue for SRT/VTT/ASS/SSA/SMI/MicroDVD/SubViewer. */
export class SubtitleCue {
  startMs: number = 0;
  endMs: number = 0;
  lines: SubtitleLine[] = [];
  layer: number = 0;
  styleName: string = '';
  /** ASS \\an value 1..9; 0 means no explicit anchor. */
  anchor: number = 0;
  /** ASS \\pos, percent of the script/viewport; -1 means unset. */
  posXPct: number = -1;
  posYPct: number = -1;
  align: SubtitleAlign = SubtitleAlign.CENTER;
  /** Relative font scale from the ASS style / inline tags. */
  fontSizeScale: number = 1;
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  /** Outline/shadow thickness relative to the viewport height; -1 = inherit. */
  outlineRatio: number = -1;
  shadowRatio: number = -1;
  /** True when complex ASS tags were stripped but the text was kept. */
  simplified: boolean = false;
  rawIndex: number = 0;

  plainText(): string {
    let text: string = '';
    for (let i = 0; i < this.lines.length; i++) {
      if (i > 0) {
        text += ' / ';
      }
      text += this.lines[i].plainText();
    }
    return text;
  }
}

export class SubtitleTrack {
  source: SubtitleSourceKind = SubtitleSourceKind.NONE;
  label: string = '';
  fileName: string = '';
  format: SubtitleFormat = SubtitleFormat.UNKNOWN;
  encoding: string = '';
  encodingConfidence: number = 0;
  cues: SubtitleCue[] = [];
  offsetMs: number = 0;
  maxDurationMs: number = 0;
  simplifiedCount: number = 0;
  warning: string = '';
  sizeBytes: number = 0;
  embeddedIndex: number = -1;

  ready(): boolean {
    return this.cues.length > 0;
  }

  meta(): string {
    if (!this.ready()) {
      return '';
    }
    const parts: string[] = [];
    parts.push(this.format.toUpperCase());
    parts.push(this.cues.length + ' 条');
    if (this.encoding.length > 0) {
      parts.push(this.encoding.toUpperCase());
    }
    if (this.simplifiedCount > 0) {
      parts.push('已简化 ' + this.simplifiedCount + ' 处特效');
    }
    return parts.join(' · ');
  }
}

export class SubtitleStyleConfig {
  /** Font size as a percentage of the viewport height. */
  fontScalePct: number = 3.2;
  color: string = '#FFFFFF';
  outline: boolean = true;
  shadow: boolean = true;
  background: boolean = false;
  backgroundOpacity: number = 0.62;
  position: SubtitlePosition = SubtitlePosition.BOTTOM;
  secondaryScale: number = 0.78;
  maxLines: number = SubtitleLimits.MAX_RENDER_LINES;

  copy(): SubtitleStyleConfig {
    const style: SubtitleStyleConfig = new SubtitleStyleConfig();
    style.fontScalePct = this.fontScalePct;
    style.color = this.color;
    style.outline = this.outline;
    style.shadow = this.shadow;
    style.background = this.background;
    style.backgroundOpacity = this.backgroundOpacity;
    style.position = this.position;
    style.secondaryScale = this.secondaryScale;
    style.maxLines = this.maxLines;
    return style;
  }
}

/** A flat span list; line breaks are represented by "\\n" spans. */
export class SubtitleSpanItem {
  text: string = '';
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  underline: boolean = false;
  fontScale: number = 1;

  constructor(text: string = '') {
    this.text = text;
  }
}

export class SubtitleTrackDisplay {
  spans: SubtitleSpanItem[] = [];
  lineCount: number = 0;
  align: SubtitleAlign = SubtitleAlign.CENTER;
  color: string = '';
  bold: boolean = false;
  italic: boolean = false;
  fontScale: number = 1;
  anchor: number = 0;
  posXPct: number = -1;
  posYPct: number = -1;
  outlineRatio: number = -1;
  shadowRatio: number = -1;
  cueStartMs: number = -1;
  cueEndMs: number = -1;

  hasText(): boolean {
    return this.spans.length > 0;
  }

  signature(): string {
    let text: string = '';
    for (let i = 0; i < this.spans.length; i++) {
      const span: SubtitleSpanItem = this.spans[i];
      text += span.text + '|' + span.color + '|' + (span.bold ? 'b' : '') +
        (span.italic ? 'i' : '') + (span.underline ? 'u' : '') +
        span.fontScale.toFixed(2) + ';';
    }
    return text + '#' + this.lineCount + '#' + this.align + '#' + this.color + '#' +
      this.fontScale.toFixed(2) + '#' + this.anchor + '#' + this.posXPct.toFixed(1) +
      ',' + this.posYPct.toFixed(1) + '#' + this.outlineRatio.toFixed(3) + '#' +
      this.shadowRatio.toFixed(3) + '#' + this.cueStartMs;
  }
}

export class SubtitleFrame {
  primary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  secondary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  signature: string = '';
  lookupMs: number = 0;
}

export class SubtitleTrackStatus {
  label: string = '';
  meta: string = '';
  ready: boolean = false;
  source: SubtitleSourceKind = SubtitleSourceKind.NONE;
  fileName: string = '';
  format: SubtitleFormat = SubtitleFormat.UNKNOWN;
  encoding: string = '';
  cueCount: number = 0;
  embeddedIndex: number = -1;
}

export class SubtitleDemo {
  id: string = '';
  rawfile: string = '';
  label: string = '';
  detail: string = '';

  constructor(id: string, rawfile: string, label: string, detail: string) {
    this.id = id;
    this.rawfile = rawfile;
    this.label = label;
    this.detail = detail;
  }
}

export class SubtitleDemoFiles {
  static readonly ALL: SubtitleDemo[] = [
    new SubtitleDemo('srt', 'subtitle_demo.srt', '示例 SRT', 'UTF-8 · 主字幕'),
    new SubtitleDemo('vtt', 'subtitle_secondary.vtt', '示例 VTT', 'UTF-8 · 副字幕'),
    new SubtitleDemo('ass', 'subtitle_demo.ass', '示例 ASS', '颜色/位置/描边'),
    new SubtitleDemo('smi', 'subtitle_demo.smi', '示例 SMI', '同步/类样式'),
    new SubtitleDemo('sub', 'subtitle_demo.sub', '示例 SUB', 'MicroDVD 帧率'),
    new SubtitleDemo('gbk', 'subtitle_gbk.srt', 'GBK 编码', '中文编码识别'),
    new SubtitleDemo('big5', 'subtitle_big5.smi', 'Big5 编码', '繁中编码识别'),
    new SubtitleDemo('utf16le', 'subtitle_utf16le.vtt', 'UTF-16LE', 'BOM 编码识别'),
    new SubtitleDemo('utf16be', 'subtitle_utf16be.srt', 'UTF-16BE', 'BOM 编码识别'),
    new SubtitleDemo('long', 'subtitle_long.srt', '长文本/重叠', '换行与截断')
  ];
}

export class SubtitlePrefKeys {
  static readonly DUAL: string = 'dual';
  static readonly PRIMARY_OFFSET: string = 'primaryOffset';
  static readonly SECONDARY_OFFSET: string = 'secondaryOffset';
  static readonly STYLE_FONT: string = 'styleFont';
  static readonly STYLE_COLOR: string = 'styleColor';
  static readonly STYLE_OUTLINE: string = 'styleOutline';
  static readonly STYLE_SHADOW: string = 'styleShadow';
  static readonly STYLE_BACKGROUND: string = 'styleBackground';
  static readonly STYLE_POSITION: string = 'stylePosition';
  static readonly PRIMARY_REF: string = 'primaryRef';
  static readonly SECONDARY_REF: string = 'secondaryRef';
  static readonly PRIMARY_ENCODING: string = 'primaryEncoding';
  static readonly SECONDARY_ENCODING: string = 'secondaryEncoding';
}
