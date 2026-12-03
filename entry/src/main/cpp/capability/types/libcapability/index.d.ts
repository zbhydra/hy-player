export interface ProfileLevels {
  profile: number;
  profileLabel: string;
  levels: number[];
  levelLabels: string[];
}

export interface VideoCapabilitySlot {
  name: string;
  hardware: boolean;
  secure: string;
  profilesKnown: boolean;
  profiles: number[];
  profileLabels: string[];
  levels: ProfileLevels[];
  maxWidth: number;
  maxHeight: number;
  maxFrameRate: number;
  maxFrameRate4K: number;
  supports4K: string;
  supports4K60: string;
  supports1080p60: string;
  pixelFormatsKnown: boolean;
  pixelFormats: number[];
  pixelFormatLabels: string[];
  lowLatency: string;
  tenBit: string;
  hdr: string;
}

export interface CodecCapability {
  label: string;
  mime: string;
  /** At least one ordinary decoder was found. */
  available: boolean;
  hardware: VideoCapabilitySlot | null;
  software: VideoCapabilitySlot | null;
  /** All probed decoders, including secure instances. */
  decoders: VideoCapabilitySlot[];
  secure: string;
  lowLatency: string;
  tenBit: string;
  hdr: string;
  supports4K: string;
  supports4K60: string;
  notes: string;
}

export interface CapabilityReport {
  apiVersion: number;
  queryMode: string;
  capabilityListAvailable: boolean;
  secureApiAvailable: boolean;
  decoderCount: number;
  decoderMimes: string[];
  codecs: CodecCapability[];
  error: string;
}

export const getVideoDecoderCapabilities: () => CapabilityReport;
