import { deviceInfo, systemDateTime, thermal } from '@kit.BasicServicesKit';
import { display, promptAction } from '@kit.ArkUI';
import { hidebug, hilog } from '@kit.PerformanceAnalysisKit';
import { CapabilityReport, CodecCapability, VideoCapabilitySlot } from 'libcapability.so';
import { CodecCapabilityService } from '../capability/CodecCapability';
import {
  AdaptivePolicy, classifyDevice, PERFORMANCE_SAMPLE_MS, PerformanceTier, ThermalPressure
} from './AdaptivePolicy';

const FIRST_SAMPLE_DELAY_MS: number = 800;
const TAG: string = 'AdaptivePerformance';

export class AdaptivePerformanceService {
  private static readonly singleton: AdaptivePerformanceService = new AdaptivePerformanceService();

  static instance(): AdaptivePerformanceService {
    return AdaptivePerformanceService.singleton;
  }

  private readonly policy: AdaptivePolicy = new AdaptivePolicy();
  private readonly visiblePanels: Set<number> = new Set<number>();
  private panelSequence: number = 0;
  private foreground: boolean = false;
  private libraryVisible: boolean = false;
  private timer: number = -1;
  private hardwareRead: boolean = false;
  private memoryKiB: number | undefined = undefined;
  private refreshHz: number | undefined = undefined;
  private lastCodecReport: CapabilityReport | undefined = undefined;
  private notified: boolean = false;
  private publishedTier: PerformanceTier = PerformanceTier.MEDIUM;
  private publishedOverride: boolean = false;
  private publishedLimited: boolean = false;
  private publishedOverheated: boolean = false;

  setForeground(foreground: boolean): void {
    this.foreground = foreground;
    this.updateMonitoring();
  }

  setLibraryVisible(visible: boolean): void {
    this.libraryVisible = visible;
    this.updateMonitoring();
  }

  createPanelId(): number {
    return ++this.panelSequence;
  }

  setPanelVisible(id: number, visible: boolean): void {
    if (visible) {
      this.visiblePanels.add(id);
    } else {
      this.visiblePanels.delete(id);
    }
    this.updateMonitoring();
  }

  changeRestoreMode(restore: boolean): void {
    const now: number = this.now();
    this.policy.observe(now, this.readThermal());
    if (restore) {
      this.policy.restore(now);
    } else {
      this.policy.resumeAutomatic();
    }
    this.publish(now, restore ? 'restore' : 'resume_automatic', false);
  }

  onMemoryPressure(): void {
    const now: number = this.now();
    this.policy.onMemoryPressure();
    this.publish(now, 'memory_pressure', false);
  }

  private updateMonitoring(delay: number = FIRST_SAMPLE_DELAY_MS): void {
    if (!this.foreground || (!this.libraryVisible && this.visiblePanels.size === 0)) {
      if (this.timer >= 0) {
        clearTimeout(this.timer);
        this.timer = -1;
      }
      this.policy.interruptMonitoring();
      return;
    }
    if (this.timer < 0) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.sample();
        this.updateMonitoring(PERFORMANCE_SAMPLE_MS);
      }, delay);
    }
  }

  private sample(): void {
    if (!this.hardwareRead) {
      this.hardwareRead = true;
      this.readHardware();
    }
    const now: number = this.now();
    const pressure: ThermalPressure = this.readThermal();
    // CapabilityPage owns the native query. Monitoring only uses its cached result.
    const report: CapabilityReport | undefined = CodecCapabilityService.cachedReport();
    if (report !== this.lastCodecReport) {
      this.lastCodecReport = report;
      if (report !== undefined && report.error.length === 0) {
        const hardware4K60: boolean | undefined = this.hevcOrAv1Hardware4K60(report);
        if (hardware4K60 !== undefined) {
          const tier: PerformanceTier =
            classifyDevice(deviceInfo.sdkApiVersion, this.memoryKiB, this.refreshHz, hardware4K60);
          this.policy.setBaseline(tier, pressure);
        }
      }
    }
    this.policy.observe(now, pressure);
    const reason: string = pressure === ThermalPressure.OVERHEATED ? 'overheated' :
      pressure === ThermalPressure.HOT ? 'hot' : 'baseline_or_recovery';
    this.publish(now, reason, true);
  }

  private readHardware(): void {
    try {
      const kib: number = Number(hidebug.getSystemMemInfo().totalMem);
      if (Number.isFinite(kib) && kib > 0) {
        this.memoryKiB = kib;
      }
    } catch (err) {
      this.memoryKiB = undefined;
    }
    try {
      const screen: display.Display = display.getDefaultDisplaySync();
      let highest: number = screen.refreshRate;
      for (const rate of screen.supportedRefreshRates ?? []) {
        if (Number.isFinite(rate)) {
          highest = Math.max(highest, rate);
        }
      }
      if (Number.isFinite(highest) && highest > 0) {
        this.refreshHz = highest;
      }
    } catch (err) {
      this.refreshHz = undefined;
    }
  }

  private hevcOrAv1Hardware4K60(report: CapabilityReport): boolean | undefined {
    // Per-MIME queries can prove support but cannot rule out another decoder.
    let unknown: boolean = !report.capabilityListAvailable || !report.secureApiAvailable ||
      report.decoderCount <= 0 || report.decoderMimes.length === 0;
    for (const mime of ['video/hevc', 'video/av1']) {
      const codec: CodecCapability | undefined = CodecCapabilityService.findCodec(report, mime);
      if (codec === undefined) {
        unknown = true;
        continue;
      }
      if (codec.decoders.length === 0 && (codec.available || report.decoderMimes.includes(mime))) {
        unknown = true;
      }
      for (let index: number = 0; index < codec.decoders.length; index++) {
        const decoder: VideoCapabilitySlot = codec.decoders[index];
        if (!decoder.hardware || CodecCapabilityService.isYes(decoder.secure)) {
          continue;
        }
        if (!CodecCapabilityService.isNo(decoder.secure)) {
          unknown = true;
          continue;
        }
        if (CodecCapabilityService.isYes(decoder.supports4K60)) {
          return true;
        }
        unknown = unknown || !CodecCapabilityService.isNo(decoder.supports4K60);
      }
    }
    return unknown ? undefined : false;
  }

  private readThermal(): ThermalPressure {
    try {
      const current: thermal.ThermalLevel = thermal.getLevel();
      if (!Number.isInteger(current) || current < thermal.ThermalLevel.COOL || current > thermal.ThermalLevel.ESCAPE) {
        return ThermalPressure.UNKNOWN;
      }
      if (current >= thermal.ThermalLevel.OVERHEATED) {
        return ThermalPressure.OVERHEATED;
      }
      if (current === thermal.ThermalLevel.HOT) {
        return ThermalPressure.HOT;
      }
      return current <= thermal.ThermalLevel.NORMAL ? ThermalPressure.NORMAL : ThermalPressure.WARM;
    } catch (err) {
      return ThermalPressure.UNKNOWN;
    }
  }

  private now(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
  }

  private publish(now: number, reason: string, automatic: boolean): void {
    const tier: PerformanceTier = this.policy.tier(now);
    const override: boolean = this.policy.hasOverride(now);
    const overheated: boolean = this.policy.isOverheated();
    const limited: boolean = this.policy.isLimited();
    if (tier !== this.publishedTier) {
      const from: PerformanceTier = this.publishedTier;
      this.publishedTier = tier;
      AppStorage.setOrCreate('performance.tier', tier);
      hilog.info(0, TAG, 'library performance tier %{public}d -> %{public}d, reason=%{public}s', from, tier, reason);
      if (automatic && tier < from && !this.notified) {
        this.notified = true;
        try {
          promptAction.showToast({ message: $r('app.string.performance_optimized'), duration: 2000 });
        } catch (err) {
          hilog.warn(0, TAG, 'performance toast unavailable');
        }
      }
    }
    if (override !== this.publishedOverride) {
      this.publishedOverride = override;
      AppStorage.setOrCreate('performance.restored', override);
    }
    if (limited !== this.publishedLimited) {
      this.publishedLimited = limited;
      AppStorage.setOrCreate('performance.limited', limited);
    }
    if (overheated !== this.publishedOverheated) {
      this.publishedOverheated = overheated;
      AppStorage.setOrCreate('performance.overheated', overheated);
    }
  }
}
