import { util } from '@kit.ArkTS';

export class SubtitleDecodeResult {
  text: string = '';
  encoding: string = 'utf-8';
  confidence: number = 0;
  hadBom: boolean = false;
  warning: string = '';
}

const LABELS: Map<string, string> = new Map<string, string>([
  ['auto', '自动'], ['utf-8', 'UTF-8'], ['utf-16le', 'UTF-16LE'], ['utf-16be', 'UTF-16BE'],
  ['gbk', 'GBK'], ['gb2312', 'GBK'], ['gb18030', 'GB18030'], ['big5', 'Big5']
]);

const COMMON_CJK_STR: string =
  '的一是不了在人有我他这为之大来以个中上们到说国和地也子时道出而要于就下得可你年生' +
  '看听好没去家多天过能对开让给同现做些里您请谢字幕视频播放' +
  '這為來個們說國時裡謝視頻';

const COMMON_CJK_CODES: Set<number> = ((): Set<number> => {
  const set: Set<number> = new Set<number>();
  for (let i = 0; i < COMMON_CJK_STR.length; i++) {
    set.add(COMMON_CJK_STR.charCodeAt(i));
  }
  return set;
})();

export class SubtitleEncodings {
  static readonly AUTO: string = 'auto';
  static readonly UTF8: string = 'utf-8';
  static readonly UTF16LE: string = 'utf-16le';
  static readonly UTF16BE: string = 'utf-16be';
  static readonly GBK: string = 'gbk';
  static readonly GB18030: string = 'gb18030';
  static readonly BIG5: string = 'big5';

  static readonly MANUAL_CHOICES: string[] = [
    'auto', 'utf-8', 'utf-16le', 'utf-16be', 'gbk', 'big5'
  ];

  static label(encoding: string): string {
    return LABELS.get(encoding.toLowerCase()) ?? encoding.toUpperCase();
  }
}

export class SubtitleEncodingDetector {
  private static readonly SCAN_LIMIT: number = 64 * 1024;
  private static readonly SCORE_CHAR_LIMIT: number = 8192;

  static decodeWith(bytes: Uint8Array, encoding: string): string | undefined {
    try {
      return util.TextDecoder.create(encoding, { fatal: false, ignoreBOM: true }).decodeToString(bytes);
    } catch (_err) {
      return undefined;
    }
  }

  static decodeStrict(bytes: Uint8Array, encoding: string): string | undefined {
    try {
      return util.TextDecoder.create(encoding, { fatal: true, ignoreBOM: true }).decodeToString(bytes);
    } catch (_err) {
      return undefined;
    }
  }

  static detect(bytes: Uint8Array): SubtitleDecodeResult {
    const result: SubtitleDecodeResult = new SubtitleDecodeResult();
    if (bytes.length === 0) {
      result.warning = '字幕文件为空';
      return result;
    }
    if (bytes.length >= 4 && bytes[0] === 0xFF && bytes[1] === 0xFE && bytes[2] === 0x00 && bytes[3] === 0x00) {
      result.encoding = 'utf-32le';
      result.warning = '不支持 UTF-32 字幕，请转换为 UTF-8 后重试';
      return result;
    }
    if (bytes.length >= 4 && bytes[0] === 0x00 && bytes[1] === 0x00 && bytes[2] === 0xFE && bytes[3] === 0xFF) {
      result.encoding = 'utf-32be';
      result.warning = '不支持 UTF-32 字幕，请转换为 UTF-8 后重试';
      return result;
    }
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      const payload: Uint8Array = bytes.subarray(3);
      const strict: string | undefined = SubtitleEncodingDetector.decodeStrict(payload, SubtitleEncodings.UTF8);
      result.text = strict ?? (SubtitleEncodingDetector.decodeWith(payload, SubtitleEncodings.UTF8) ?? '');
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = strict !== undefined ? 0.99 : 0.6;
      result.hadBom = true;
      result.warning = strict !== undefined ? '' : 'UTF-8 BOM 存在，但部分字节无法解码';
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }
    if (bytes.length >= 2 && ((bytes[0] === 0xFF && bytes[1] === 0xFE) || (bytes[0] === 0xFE && bytes[1] === 0xFF))) {
      const enc: string = bytes[0] === 0xFF ? SubtitleEncodings.UTF16LE : SubtitleEncodings.UTF16BE;
      const text: string | undefined = SubtitleEncodingDetector.decodeWith(bytes.subarray(2), enc);
      result.text = text ?? '';
      result.encoding = enc;
      result.confidence = text !== undefined ? 0.99 : 0.2;
      result.hadBom = true;
      result.warning = text !== undefined ? '' : (enc.toUpperCase() + ' 字幕解码失败');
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

    const utf8Strict: string | undefined = SubtitleEncodingDetector.decodeStrict(bytes, SubtitleEncodings.UTF8);
    if (utf8Strict !== undefined) {
      result.text = utf8Strict;
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = SubtitleEncodingDetector.hasCjk(utf8Strict) ? 0.98 : 0.9;
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }

    // GB18030 is a strict superset of GBK; do not pit GB18030 against GBK or valid GBK files always tie (margin=0).
    const candidates: string[] = [SubtitleEncodings.GB18030, SubtitleEncodings.BIG5];
    const sampleBytes: Uint8Array = bytes.length > SubtitleEncodingDetector.SCAN_LIMIT ?
      bytes.subarray(0, SubtitleEncodingDetector.SCAN_LIMIT) : bytes;
    let bestEncoding: string = '';
    let bestScore: number = -1e9;
    let secondScore: number = -1e9;
    for (let i = 0; i < candidates.length; i++) {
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
      result.text = SubtitleEncodingDetector.decodeWith(bytes, bestEncoding) ?? '';
      result.encoding = bestEncoding;
      const margin: number = secondScore <= -1e8 ? bestScore : bestScore - secondScore;
      result.confidence = bestScore <= 0 ? 0.25 : Math.min(0.95, 0.45 + margin / 420);
      if (bestScore <= 0 || margin < 2) {
        result.warning = '编码识别可信度较低，如有乱码可切换编码';
      }
      return SubtitleEncodingDetector.stripLeadingBom(result);
    }

    result.text = SubtitleEncodingDetector.decodeWith(bytes, SubtitleEncodings.UTF8) ?? '';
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
      result.text = SubtitleEncodingDetector.decodeWith(bytes, SubtitleEncodings.UTF8) ?? '';
      result.encoding = SubtitleEncodings.UTF8;
      result.confidence = 0.2;
      result.warning = '所选编码不可用，已按 UTF-8 读取';
      return result;
    }
    result.text = text;
    result.encoding = target;
    result.confidence = 0.99;
    result.warning = encoding === SubtitleEncodings.AUTO ? '已按检测到的编码读取' : '';
    return SubtitleEncodingDetector.stripLeadingBom(result);
  }

  private static stripLeadingBom(result: SubtitleDecodeResult): SubtitleDecodeResult {
    if (result.text.length > 0 && result.text.charCodeAt(0) === 0xFEFF) {
      result.text = result.text.substring(1);
    }
    return result;
  }

  static guessUtf16WithoutBom(bytes: Uint8Array): string {
    const limit: number = Math.min(bytes.length, 4096);
    if (limit < 8) {
      return '';
    }
    let evenZero: number = 0;
    let oddZero: number = 0;
    for (let i = 0; i < limit; i++) {
      if (bytes[i] === 0) {
        if ((i & 1) === 0) {
          evenZero++;
        } else {
          oddZero++;
        }
      }
    }
    const pairs: number = limit >> 1;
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
    let replacement: number = 0;
    let cjk: number = 0;
    let common: number = 0;
    let kana: number = 0;
    let hangul: number = 0;
    let latin: number = 0;
    let control: number = 0;
    for (let i = 0; i < limit; i++) {
      const code: number = text.charCodeAt(i);
      if (code === 0xFFFD) {
        replacement++;
      } else if (code < 0x20 && code !== 0x09 && code !== 0x0A && code !== 0x0D) {
        control++;
      } else if ((code >= 0x4E00 && code <= 0x9FFF) || (code >= 0x3400 && code <= 0x4DBF)) {
        cjk++;
        if (COMMON_CJK_CODES.has(code)) {
          common++;
        }
      } else if (code >= 0x3040 && code <= 0x30FF) {
        kana++;
      } else if (code >= 0xAC00 && code <= 0xD7AF) {
        hangul++;
      } else if (code >= 0x20 && code <= 0x7E) {
        latin++;
      }
    }
    return cjk * 1.4 + common * 2.8 + kana * 2.2 + hangul * 2.2 + latin * 0.05 -
      replacement * 45 - control * 12;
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
}
