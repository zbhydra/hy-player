import {
  SubtitleFormat,
  SubtitleLimits,
  SubtitleSourceKind,
  SubtitleTrack
} from './SubtitleTypes';
import {
  SubtitleDecodeResult,
  SubtitleEncodingDetector,
  SubtitleEncodings
} from './SubtitleEncoding';
import {
  SubtitleParserCommon,
  SubtitleParseOutcome
} from './SubtitleParserCommon';
import { SubtitleSrtVttParser } from './SubtitleParserSrtVtt';
import { SubtitleParserAss } from './SubtitleParserAss';
import { SubtitleParserSmiSub } from './SubtitleParserSmiSub';
import { SubtitleParserTtml } from './SubtitleParserTtml';

export class SubtitleParseResult {
  track: SubtitleTrack = new SubtitleTrack();
  decode: SubtitleDecodeResult = new SubtitleDecodeResult();
  parseMs: number = 0;
  format: SubtitleFormat = SubtitleFormat.UNKNOWN;
}

/** Format sniffing, decoding and parser dispatch for text subtitles. */
export class SubtitleParser {
  static readonly SUPPORTED_EXTENSIONS: string[] = [
    'srt', 'vtt', 'ass', 'ssa', 'smi', 'sub', 'ttml'
  ];

  static extensionOf(fileName: string): string {
    const dot: number = fileName.lastIndexOf('.');
    if (dot < 0 || dot >= fileName.length - 1) {
      return '';
    }
    return fileName.substring(dot + 1).toLowerCase();
  }

  static detectFormat(fileName: string, text: string): SubtitleFormat {
    const sample: string = text.substring(0, 8192);
    const lower: string = sample.toLowerCase();
    if (lower.indexOf('<sami') >= 0 || lower.indexOf('<sync') >= 0) {
      return SubtitleFormat.SMI;
    }
    if (lower.indexOf('<tt') >= 0 &&
      (lower.indexOf('ttml') >= 0 || lower.indexOf('begin=') >= 0)) {
      return SubtitleFormat.TTML;
    }
    if (lower.indexOf('[script info]') >= 0 || lower.indexOf('[v4+ styles]') >= 0 ||
      lower.indexOf('[v4 styles]') >= 0 || lower.indexOf('\ndialogue:') >= 0 ||
      lower.startsWith('dialogue:')) {
      return SubtitleFormat.ASS;
    }
    if (lower.indexOf('webvtt') >= 0) {
      return SubtitleFormat.VTT;
    }
    const ext: string = SubtitleParser.extensionOf(fileName);
    if (ext === 'sub') {
      const subFormat: SubtitleFormat = SubtitleParserSmiSub.sniffSubFormat(sample);
      if (subFormat !== SubtitleFormat.UNKNOWN) {
        return subFormat;
      }
    }
    if (/\{\d+\}\{\d+\}/.test(sample)) {
      return SubtitleFormat.MICRODVD;
    }
    if (/\[\d{1,2}:\d{2}:\d{2}(?:[.,]\d{1,3})?\]/.test(sample)) {
      return SubtitleFormat.SUBVIEWER;
    }
    if (sample.indexOf('-->') >= 0) {
      return ext === 'vtt' ? SubtitleFormat.VTT : SubtitleFormat.SRT;
    }
    if (ext === 'vtt') {
      return SubtitleFormat.VTT;
    }
    if (ext === 'ass') {
      return SubtitleFormat.ASS;
    }
    if (ext === 'ssa') {
      return SubtitleFormat.SSA;
    }
    if (ext === 'smi') {
      return SubtitleFormat.SMI;
    }
    if (ext === 'srt') {
      return SubtitleFormat.SRT;
    }
    if (ext === 'ttml') {
      return SubtitleFormat.TTML;
    }
    return SubtitleFormat.UNKNOWN;
  }

  static parse(fileName: string, bytes: Uint8Array,
    encodingChoice: string = SubtitleEncodings.AUTO): SubtitleParseResult {
    const startedAt: number = Date.now();
    if (bytes.length > SubtitleLimits.MAX_FILE_BYTES) {
      throw new Error('字幕文件超过 10MB，无法加载');
    }
    if (bytes.length === 0) {
      throw new Error('字幕文件为空');
    }
    // A manual UTF-16 choice is an explicit override: NUL-heavy UTF-16 data
    // without a BOM can otherwise trip the binary heuristic. Real bitmap or
    // binary files still fail format detection after decoding.
    const forcedUtf16: boolean = encodingChoice === SubtitleEncodings.UTF16LE ||
      encodingChoice === SubtitleEncodings.UTF16BE;
    if (!forcedUtf16 && SubtitleParserSmiSub.isProbablyBinary(bytes)) {
      throw new Error('这是位图字幕或二进制文件，暂不支持；请选择文本字幕');
    }
    const decode: SubtitleDecodeResult = encodingChoice === SubtitleEncodings.AUTO ?
      SubtitleEncodingDetector.detect(bytes) :
      SubtitleEncodingDetector.decodeForced(bytes, encodingChoice);
    if (decode.text.length === 0) {
      throw new Error(decode.warning.length > 0 ? decode.warning : '字幕解码失败');
    }
    const format: SubtitleFormat = SubtitleParser.detectFormat(fileName, decode.text);
    if (format === SubtitleFormat.UNKNOWN) {
      throw new Error('无法识别字幕格式，请选择 SRT、VTT、ASS、SSA、SMI、SUB 或 TTML 文件');
    }
    let outcome: SubtitleParseOutcome = new SubtitleParseOutcome();
    if (format === SubtitleFormat.SRT || format === SubtitleFormat.VTT) {
      outcome = SubtitleSrtVttParser.parse(format, decode.text);
    } else if (format === SubtitleFormat.ASS || format === SubtitleFormat.SSA) {
      outcome = SubtitleParserAss.parse(decode.text);
    } else if (format === SubtitleFormat.TTML) {
      outcome = SubtitleParserTtml.parse(decode.text);
    } else if (format === SubtitleFormat.SMI || format === SubtitleFormat.MICRODVD ||
      format === SubtitleFormat.SUBVIEWER) {
      outcome = SubtitleParserSmiSub.parse(format, decode.text);
    }
    if (outcome.cues.length === 0) {
      throw new Error(outcome.warning.length > 0 ? outcome.warning : '未找到可显示的字幕条目');
    }
    const track: SubtitleTrack = new SubtitleTrack();
    track.source = SubtitleSourceKind.EXTERNAL;
    track.label = fileName;
    track.fileName = fileName;
    track.format = format === SubtitleFormat.SSA ? SubtitleFormat.SSA : format;
    track.encoding = decode.encoding;
    track.encodingConfidence = decode.confidence;
    track.cues = outcome.cues;
    track.maxDurationMs = SubtitleParserCommon.maxDuration(outcome.cues);
    track.simplifiedCount = outcome.simplifiedCount;
    track.warning = SubtitleParser.combineWarnings(decode.warning, outcome.warning);
    track.sizeBytes = bytes.length;
    const result: SubtitleParseResult = new SubtitleParseResult();
    result.track = track;
    result.decode = decode;
    result.parseMs = Math.max(0, Date.now() - startedAt);
    result.format = format;
    return result;
  }

  static formatLabel(format: SubtitleFormat): string {
    if (format === SubtitleFormat.MICRODVD) {
      return 'MicroDVD';
    }
    if (format === SubtitleFormat.SUBVIEWER) {
      return 'SubViewer';
    }
    return format.toUpperCase();
  }

  private static combineWarnings(first: string, second: string): string {
    if (first.length === 0) {
      return second;
    }
    if (second.length === 0) {
      return first;
    }
    return first + '；' + second;
  }
}
