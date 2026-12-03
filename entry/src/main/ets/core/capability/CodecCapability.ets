import capabilityNative from 'libcapability.so';
import { CapabilityReport, CodecCapability, VideoCapabilitySlot } from 'libcapability.so';

const TRI_YES: string = 'yes';
const TRI_NO: string = 'no';
const TRI_UNKNOWN: string = 'unknown';

/**
 * F12 capability service. The native module reports only what the system
 * AVCodec capability API returns; missing fields stay "unknown". It never
 * changes the playback engine choice (AVPlayer exposes no hardware/software
 * switch) and never claims that a probed codec actually plays a given file.
 */
export class CodecCapabilityService {
  private static cached: CapabilityReport | undefined = undefined;

  static cachedReport(): CapabilityReport | undefined {
    return CodecCapabilityService.cached;
  }

  static query(force: boolean = false): CapabilityReport {
    if (!force) {
      const cached: CapabilityReport | undefined = CodecCapabilityService.cached;
      if (cached !== undefined) {
        return cached;
      }
    }
    const report: CapabilityReport = capabilityNative.getVideoDecoderCapabilities();
    CodecCapabilityService.cached = report;
    return report;
  }

  static isYes(value: string): boolean {
    return value === TRI_YES;
  }

  static isNo(value: string): boolean {
    return value === TRI_NO;
  }

  static isUnknown(value: string): boolean {
    return value !== TRI_YES && value !== TRI_NO;
  }

  static findCodec(report: CapabilityReport, mime: string): CodecCapability | undefined {
    for (let i = 0; i < report.codecs.length; i++) {
      const codec: CodecCapability = report.codecs[i];
      if (codec.mime === mime) {
        return codec;
      }
    }
    return undefined;
  }

  static best4K(report: CapabilityReport): string {
    return CodecCapabilityService.bestTri(report, (codec: CodecCapability): string => codec.supports4K);
  }

  static best4K60(report: CapabilityReport): string {
    return CodecCapabilityService.bestTri(report, (codec: CodecCapability): string => codec.supports4K60);
  }

  static best4KHardware(report: CapabilityReport): boolean {
    return CodecCapabilityService.bestHardware(report, (slot: VideoCapabilitySlot): string => slot.supports4K);
  }

  static best4K60Hardware(report: CapabilityReport): boolean {
    return CodecCapabilityService.bestHardware(report, (slot: VideoCapabilitySlot): string => slot.supports4K60);
  }

  static av1(report: CapabilityReport): string {
    if (CodecCapabilityService.hasProbeGap(report)) {
      return TRI_UNKNOWN;
    }
    const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, 'video/av1');
    if (codec === undefined) {
      return TRI_UNKNOWN;
    }
    return codec.available ? TRI_YES : TRI_NO;
  }

  static av1FourK(report: CapabilityReport): string {
    const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, 'video/av1');
    if (codec === undefined || !codec.available) {
      return TRI_UNKNOWN;
    }
    return codec.supports4K;
  }

  static av1Available(report: CapabilityReport): boolean {
    const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, 'video/av1');
    return codec !== undefined && codec.available;
  }

  static av1Hardware(report: CapabilityReport): boolean {
    if (CodecCapabilityService.hasProbeGap(report)) {
      return false;
    }
    const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, 'video/av1');
    return codec !== undefined && codec.available && codec.hardware !== null;
  }

  static hevcTenBit(report: CapabilityReport): string {
    if (CodecCapabilityService.hasProbeGap(report)) {
      return TRI_UNKNOWN;
    }
    const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, 'video/hevc');
    if (codec === undefined || !codec.available) {
      return TRI_UNKNOWN;
    }
    return codec.tenBit;
  }

  static hdr(): string {
    // OH_AVCapability does not expose HDR output, transfer characteristics or
    // display tone mapping. This stays unknown until a real-device/content
    // check; the page must not turn a 10-bit profile into an HDR claim.
    return TRI_UNKNOWN;
  }

  static slotFor(codec: CodecCapability, hardware: boolean): VideoCapabilitySlot | null {
    return hardware ? codec.hardware : codec.software;
  }

  private static hasProbeGap(report: CapabilityReport): boolean {
    return report.error.length > 0 || report.codecs.length === 0;
  }

  private static bestTri(report: CapabilityReport, pick: (codec: CodecCapability) => string): string {
    if (CodecCapabilityService.hasProbeGap(report)) {
      return TRI_UNKNOWN;
    }
    let sawNo: boolean = false;
    let sawUnknown: boolean = false;
    for (let i = 0; i < report.codecs.length; i++) {
      const codec: CodecCapability = report.codecs[i];
      if (!codec.available) {
        continue;
      }
      const value: string = pick(codec);
      if (value === TRI_YES) {
        return TRI_YES;
      }
      sawNo = sawNo || CodecCapabilityService.isNo(value);
      sawUnknown = sawUnknown || CodecCapabilityService.isUnknown(value);
    }
    return sawNo && !sawUnknown ? TRI_NO : TRI_UNKNOWN;
  }

  private static bestHardware(report: CapabilityReport, pick: (slot: VideoCapabilitySlot) => string): boolean {
    if (CodecCapabilityService.hasProbeGap(report)) {
      return false;
    }
    for (let i = 0; i < report.codecs.length; i++) {
      const codec: CodecCapability = report.codecs[i];
      if (!codec.available) {
        continue;
      }
      for (let j = 0; j < codec.decoders.length; j++) {
        const decoder: VideoCapabilitySlot = codec.decoders[j];
        if (decoder.hardware && decoder.secure !== TRI_YES && pick(decoder) === TRI_YES) {
          return true;
        }
      }
    }
    return false;
  }
}
