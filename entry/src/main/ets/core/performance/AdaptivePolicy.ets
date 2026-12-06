export enum PerformanceTier {
  LOW = 0,
  MEDIUM = 1,
  HIGH = 2
}

export enum ThermalPressure {
  UNKNOWN,
  NORMAL,
  WARM,
  HOT,
  OVERHEATED
}

const KIB_PER_GIB: number = 1024 * 1024;
export const PERFORMANCE_SAMPLE_MS: number = 10000;
const STABLE_TIME_MS: number = 5 * 60 * 1000;
const RESTORE_TIME_MS: number = 30 * 60 * 1000;
const MAX_SAMPLE_GAP_MS: number = PERFORMANCE_SAMPLE_MS + 5000;
const MAX_CHANGES: number = 6;

export function classifyDevice(api: number, memoryKiB: number | undefined, refreshHz: number | undefined,
  hardware4K60: boolean | undefined): PerformanceTier {
  if (memoryKiB === undefined || !Number.isFinite(memoryKiB) || memoryKiB <= 0 ||
    refreshHz === undefined || !Number.isFinite(refreshHz) || refreshHz <= 0 || hardware4K60 === undefined) {
    return PerformanceTier.MEDIUM;
  }
  if (api >= 23 && memoryKiB >= 8 * KIB_PER_GIB && refreshHz >= 120 && hardware4K60) {
    return PerformanceTier.HIGH;
  }
  if (memoryKiB <= 6 * KIB_PER_GIB && refreshHz <= 60 && !hardware4K60) {
    return PerformanceTier.LOW;
  }
  return PerformanceTier.MEDIUM;
}

export function thumbnailPrefetchLimit(tier: PerformanceTier): number {
  if (tier === PerformanceTier.LOW) {
    return 0;
  }
  return tier === PerformanceTier.HIGH ? 20 : 10;
}

export class AdaptivePolicy {
  private baseline: PerformanceTier = PerformanceTier.MEDIUM;
  private automatic: PerformanceTier = PerformanceTier.MEDIUM;
  private changes: number = 0;
  private previousChange: number = -STABLE_TIME_MS;
  private lastSample: number = -1;
  private normalSince: number = -1;
  private overrideUntil: number = -1;
  private pressure: ThermalPressure = ThermalPressure.UNKNOWN;
  private promotionNeedsStableWindow: boolean = false;

  setBaseline(tier: PerformanceTier, currentPressure: ThermalPressure = this.pressure): void {
    if (tier === this.baseline) {
      return;
    }
    const canPromoteNow: boolean = this.changes === 0 && !this.promotionNeedsStableWindow &&
      currentPressure !== ThermalPressure.HOT && currentPressure !== ThermalPressure.OVERHEATED;
    if (this.automatic > tier || (!this.isLimited() && canPromoteNow)) {
      this.automatic = tier;
    }
    this.baseline = tier;
  }

  observe(now: number, pressure: ThermalPressure): void {
    if (!Number.isFinite(now)) {
      return;
    }
    if (this.lastSample < 0 || now < this.lastSample || now - this.lastSample > MAX_SAMPLE_GAP_MS) {
      this.normalSince = -1;
    }
    this.lastSample = now;
    this.pressure = pressure;
    if (pressure === ThermalPressure.HOT || pressure === ThermalPressure.OVERHEATED) {
      this.promotionNeedsStableWindow = true;
    }
    if (pressure === ThermalPressure.OVERHEATED) {
      this.overrideUntil = -1;
    }
    if (this.hasOverride(now)) {
      this.normalSince = -1;
      return;
    }
    if (pressure === ThermalPressure.NORMAL) {
      if (this.normalSince < 0) {
        this.normalSince = now;
      }
    } else {
      this.normalSince = -1;
    }
    if (this.isLimited() || now - this.previousChange < STABLE_TIME_MS) {
      return;
    }
    if (pressure === ThermalPressure.OVERHEATED && this.automatic > PerformanceTier.LOW) {
      this.change(now, PerformanceTier.LOW);
    } else if (pressure === ThermalPressure.HOT && this.automatic > PerformanceTier.LOW) {
      this.change(now, this.automatic === PerformanceTier.HIGH ? PerformanceTier.MEDIUM : PerformanceTier.LOW);
    } else if (this.normalSince >= 0 && now - this.normalSince >= STABLE_TIME_MS &&
      this.automatic < this.baseline) {
      const next: PerformanceTier = this.automatic === PerformanceTier.LOW ?
        PerformanceTier.MEDIUM : PerformanceTier.HIGH;
      this.change(now, next > this.baseline ? this.baseline : next);
    }
  }

  interruptMonitoring(): void {
    this.lastSample = -1;
    this.normalSince = -1;
  }

  private change(now: number, tier: PerformanceTier): void {
    this.automatic = tier;
    this.previousChange = now;
    this.normalSince = -1;
    this.changes++;
  }

  tier(now: number): PerformanceTier {
    return this.hasOverride(now) ? this.baseline : this.automatic;
  }

  hasOverride(now: number): boolean {
    return Number.isFinite(now) && now < this.overrideUntil;
  }

  isLimited(): boolean {
    return this.changes >= MAX_CHANGES;
  }

  isOverheated(): boolean {
    return this.pressure === ThermalPressure.OVERHEATED;
  }

  restore(now: number): void {
    if (!this.isOverheated() && Number.isFinite(now)) {
      this.overrideUntil = now + RESTORE_TIME_MS;
      this.normalSince = -1;
    }
  }

  resumeAutomatic(): void {
    this.overrideUntil = -1;
    this.normalSince = -1;
  }

  onMemoryPressure(): void {
    this.promotionNeedsStableWindow = true;
    this.resumeAutomatic();
  }
}
