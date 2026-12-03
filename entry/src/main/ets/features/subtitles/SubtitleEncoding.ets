import { util } from '@kit.ArkTS';

/**
 * Subtitle byte decoding / charset detection.
 *
 * The detector follows the research order: BOM -> UTF-16 NUL pattern ->
 * strict UTF-8 -> legacy score (GBK/GB18030/Big5). TextDecoder is the only
 * decoder used; files larger than 10MB are rejected before this point.
 */

export class SubtitleDecodeResult {
  text: string = '';
  encoding: string = 'utf-8';
  confidence: number = 0;
  hadBom: boolean = false;
  warning: string = '';
}

export class SubtitleEncodings {
  static readonly AUTO: string = 'auto';
  static readonly UTF8: string = 'utf-8';
  static readonly UTF16LE: string = 'utf-16le';
  static readonly UTF16BE: string = 'utf-16be';
  static readonly GBK: string = 'gbk';
  static readonly GB18030: string = 'gb18030';
  static readonly BIG5: string = 'big5';

  static readonly MANUAL_CHOICES: string[] = [
    'auto',
    'utf-8',
    'utf-16le',
    'utf-16be',
    'gbk',
    'big5'
  ];

  static label(encoding: string): string {
    const lower: string = encoding.toLowerCase();
    if (lower === 'auto') {
      return '自动';
    }
    if (lower === 'utf-8') {
      return 'UTF-8';
    }
    if (lower === 'utf-16le') {
      return 'UTF-16LE';
    }
    if (lower === 'utf-16be') {
      return 'UTF-16BE';
    }
    if (lower === 'gbk' || lower === 'gb2312') {
      return 'GBK';
    }
    if (lower === 'gb18030') {
      return 'GB18030';
    }
    if (lower === 'big5') {
      return 'Big5';
    }
    return encoding.toUpperCase();
  }
}

export class SubtitleEncodingDetector {
  private static readonly SCAN_LIMIT: number = 64 * 1024;
  private static readonly SCORE_CHAR_LIMIT: number = 8192;

  static decodeWith(bytes: Uint8Array, encoding: string): string | undefined {
    try {
      const decoder: util.TextDecoder = util.TextDecoder.create(encoding, {
        fatal: false,
        ignoreBOM: true
      });
      return decoder.decodeToString(bytes);
    } catch (err) {
      return undefined;
    }
  }

  static decodeStrict(bytes: Uint8Array, encoding: string): string | undefined {
    try {
      const decoder: util.TextDecoder = util.TextDecoder.create(encoding, {
        fatal: true,
        ignoreBOM: true
      });
      return decoder.decodeToString(bytes);
    } catch (err) {
      return undefined;
    }
  }

  static detect(bytes: Uint8Array): SubtitleDecodeResult {
    const result: SubtitleDecodeResult = new SubtitleDecodeResult();
    if (bytes.length === 0) {
      result.text = '';
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = 0;
      result.warning = '字幕文件为空';
      return result;
    }

    // UTF-32 is outside TextDecoder's supported set; reject before the UTF-16
    // BOM check because UTF-32LE starts with the same FF FE bytes.
    if (bytes.length >= 4 && bytes[0] === 0xFF && bytes[1] === 0xFE &&
      bytes[2] === 0x00 && bytes[3] === 0x00) {
      result.text = '';
      result.encoding = 'utf-32le';
      result.warning = '不支持 UTF-32 字幕，请转换为 UTF-8 后重试';
      return result;
    }
    if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 &&
      bytes[2] === 0xFE && bytes[3] === 0xFF) {
      result.text = '';
      result.encoding = 'utf-32be';
      result.warning = '不支持 UTF-32 字幕，请转换为 UTF-8 后重试';
      return result;
    }

    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      const text: string | undefined = SubtitleEncodingDetector.decodeStrict(
        bytes.subarray(3), SubtitleEncodings.UTF8);
      result.text = text !== undefined ? text : SubtitleEncodingDetector.decodeWith(
        bytes.subarray(3), SubtitleEncodings.UTF8) as string;
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = text !== undefined ? 0.99 : 0.6;
      result.hadBom = true;
      result.warning = text !== undefined ? '' : 'UTF-8 BOM 存在，但部分字节无法解码';
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }
    if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
      const text: string | undefined = SubtitleEncodingDetector.decodeWith(
        bytes.subarray(2), SubtitleEncodings.UTF16LE);
      result.text = text !== undefined ? text : '';
      result.encoding = SubtitleEncodings.UTF16LE;
      result.confidence = text !== undefined ? 0.99 : 0.2;
      result.hadBom = true;
      result.warning = text !== undefined ? '' : 'UTF-16LE 字幕解码失败';
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }
    if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) {
      const text: string | undefined = SubtitleEncodingDetector.decodeWith(
        bytes.subarray(2), SubtitleEncodings.UTF16BE);
      result.text = text !== undefined ? text : '';
      result.encoding = SubtitleEncodings.UTF16BE;
      result.confidence = text !== undefined ? 0.99 : 0.2;
      result.hadBom = true;
      result.warning = text !== undefined ? '' : 'UTF-16BE 字幕解码失败';
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }

    const utf16Guess: string = SubtitleEncodingDetector.guessUtf16WithoutBom(bytes);
    if (utf16Guess.length > 0) {
      const text: string | undefined = SubtitleEncodingDetector.decodeWith(bytes, utf16Guess);
      if (text !== undefined && text.length > 0) {
        result.text = text;
        result.encoding = utf16Guess;
        result.confidence = 0.82;
        return SubtitleEncodingDetector.stripLeadingBom(result);
      }
    }

    const utf8Strict: string | undefined = SubtitleEncodingDetector.decodeStrict(
      bytes, SubtitleEncodings.UTF8);
    if (utf8Strict !== undefined) {
      result.text = utf8Strict;
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = SubtitleEncodingDetector.hasCjk(utf8Strict) ? 0.98 : 0.9;
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }

    const candidates: string[] = [
      SubtitleEncodings.GB18030,
      SubtitleEncodings.GBK,
      SubtitleEncodings.BIG5
    ];
    let bestEncoding: string = '';
    let bestText: string = '';
    let bestScore: number = -1;
    let secondScore: number = -1;
    for (let i = 0; i < candidates.length; i++) {
      const sampleBytes: Uint8Array = bytes.length > SubtitleEncodingDetector.SCAN_LIMIT ?
        bytes.subarray(0, SubtitleEncodingDetector.SCAN_LIMIT) : bytes;
      const sample: string | undefined = SubtitleEncodingDetector.decodeWith(sampleBytes, candidates[i]);
      if (sample === undefined) {
        continue;
      }
      const score: number = SubtitleEncodingDetector.scoreText(sample);
      if (score > bestScore) {
        secondScore = bestScore;
        bestScore = score;
        bestEncoding = candidates[i];
      } else if (score > secondScore) {
        secondScore = score;
      }
    }
    if (bestEncoding.length > 0) {
      const decoded: string | undefined = SubtitleEncodingDetector.decodeWith(bytes, bestEncoding);
      if (decoded !== undefined) {
        bestText = decoded;
      }
      result.text = bestText;
      result.encoding = bestEncoding;
      const margin: number = bestScore - secondScore;
      result.confidence = bestScore <= 0 ? 0.25 : Math.min(0.95, 0.45 + margin / 420);
      if (bestScore <= 0 || margin < 2) {
        result.warning = '编码识别可信度较低，如有乱码可切换编码';
      }
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }

    const fallback: string = SubtitleEncodingDetector.decodeWith(
      bytes, SubtitleEncodings.UTF8) as string;
    result.text = fallback;
    result.encoding = SubtitleEncodings.UTF8;
    result.confidence = 0.2;
    result.warning = '无法可靠识别编码，已按 UTF-8 读取';
    return SubtitleEncodingDetector.stripLeadingBom(result);
  }

  static decodeForced(bytes: Uint8Array, encoding: string): SubtitleDecodeResult {
    const result: SubtitleDecodeResult = new SubtitleDecodeResult();
    const target: string = encoding === SubtitleEncodings.AUTO ?
      SubtitleEncodingDetector.detect(bytes).encoding : encoding;
    const text: string | undefined = SubtitleEncodingDetector.decodeWith(bytes, target);
    if (text === undefined) {
      result.text = SubtitleEncodingDetector.decodeWith(bytes, SubtitleEncodings.UTF8) as string;
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = 0.2;
      result.warning = '所选编码不可用，已按 UTF-8 读取';
      return result;
    }
    result.text = text;
    result.encoding = target;
    result.confidence = 0.99;
    if (encoding !== SubtitleEncodings.AUTO) {
      result.warning = '';
    } else {
      result.warning = '已按检测到的编码读取';
    }
    return SubtitleEncodingDetector.stripLeadingBom(result);
  }

  private static stripLeadingBom(result: SubtitleDecodeResult): SubtitleDecodeResult {
    if (result.text.length > 0 && result.text.charCodeAt(0) === 0xFEFF) {
      result.text = result.text.substring(1);
    }
    return result;
  }

  /**
   * UTF-16 without a BOM is detected from the NUL-byte distribution of mostly
   * ASCII subtitle files. CJK UTF-16 files usually carry a BOM; without one we
   * cannot safely distinguish them from legacy byte encodings.
   *
   * Public so the binary-subtitle guard can recognize UTF-16 NUL patterns
   * before it counts NUL bytes as binary control characters.
   */
  static guessUtf16WithoutBom(bytes: Uint8Array): string {
    const limit: number = Math.min(bytes.length, 4096);
    if (limit < 8) {
      return '';
    }
    let evenZero: number = 0;
    let oddZero: number = 0;
    for (let i = 0; i < limit; i++) {
      if (bytes[i] === 0) {
        if (i % 2 === 0) {
          evenZero++;
        } else {
          oddZero++;
        }
      }
    }
    const pairs: number = Math.floor(limit / 2);
    if (oddZero > pairs * 0.35 && evenZero < pairs * 0.08) {
      return SubtitleEncodings.UTF16LE;
    }
    if (evenZero > pairs * 0.35 && oddZero < pairs * 0.08) {
      return SubtitleEncodings.UTF16BE;
    }
    return '';
  }

  private static scoreText(text: string): number {
    const limit: number = Math.min(text.length, SubtitleEncodingDetector.SCORE_CHAR_LIMIT);
    let score: number = 0;
    let replacement: number = 0;
    let cjk: number = 0;
    let common: number = 0;
    let kana: number = 0;
    let hangul: number = 0;
    let latin: number = 0;
    let control: number = 0;
    for (let i = 0; i < limit; i++) {
      const code: number = text.charCodeAt(i);
      const ch: string = text.charAt(i);
      if (code === 0xFFFD) {
        replacement++;
      } else if (code < 0x20 && code !== 0x09 && code !== 0x0A && code !== 0x0D) {
        control++;
      } else if ((code >= 0x4E00 && code <= 0x9FFF) || (code >= 0x3400 && code <= 0x4DBF)) {
        cjk++;
        if (SubtitleEncodingDetector.SIMPLIFIED_COMMON.indexOf(ch) >= 0 ||
          SubtitleEncodingDetector.TRADITIONAL_COMMON.indexOf(ch) >= 0) {
          common++;
        }
      } else if ((code >= 0x3040 && code <= 0x30FF)) {
        kana++;
      } else if (code >= 0xAC00 && code <= 0xD7AF) {
        hangul++;
      } else if (code >= 0x20 && code <= 0x7E) {
        latin++;
      }
    }
    score += cjk * 1.4;
    score += common * 2.8;
    score += kana * 2.2;
    score += hangul * 2.2;
    score += latin * 0.05;
    score -= replacement * 45;
    score -= control * 12;
    return score;
  }

  private static hasCjk(text: string): boolean {
    const limit: number = Math.min(text.length, 4096);
    for (let i = 0; i < limit; i++) {
      const code: number = text.charCodeAt(i);
      if (code >= 0x4E00 && code <= 0x9FFF) {
        return true;
      }
    }
    return false;
  }

  private static readonly SIMPLIFIED_COMMON: string =
    '的一是不了在人有我他这为之大来以个中上们到说国和地也子时道出而要于就下得可你年生' +
    '看听好没去家多天而过能对开让给同现做些里您请谢字幕视频播放';

  private static readonly TRADITIONAL_COMMON: string =
    '的一是不了在人有我他這為之大來以個中上們到說國和地也子時道出而要於就下得可你年生' +
    '看聽好沒去家多天而過能對開讓給同現做些裡您請謝字幕視頻播放';
}
