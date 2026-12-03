import { BusinessError, systemDateTime } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { playerFeedbackAllowed } from './PlayerFeedbackPolicy';

const MIN_INTERVAL_MS: number = 50;
const WINDOW_MS: number = 60000;
const MAX_PULSES: number = 10;

export enum PlayerHapticCue {
  CONFIRM,
  LOCK,
  BOOKMARK,
  SEEK,
  BOUNDARY
}

export class PlayerHaptics {
  private static shared: PlayerHaptics = new PlayerHaptics();
  private pending: boolean = false;
  private lastAttemptAt: number = Number.NEGATIVE_INFINITY;
  private playedAt: number[] = [];
  private supported: Map<string, boolean> = new Map<string, boolean>();

  static instance(): PlayerHaptics {
    return PlayerHaptics.shared;
  }

  play(cue: PlayerHapticCue, isEligible: () => boolean, onPermissionDenied: () => void): void {
    if (this.pending || !canIUse('SystemCapability.Sensors.MiscDevice')) {
      return;
    }
    this.pending = true;
    setTimeout((): void => {
      this.tryPlay(cue, isEligible, onPermissionDenied);
    }, 0);
  }

  private async tryPlay(cue: PlayerHapticCue, isEligible: () => boolean,
    onPermissionDenied: () => void): Promise<void> {
    let requesting: boolean = false;
    try {
      if (!isEligible()) {
        return;
      }
      const now: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
      if (now - this.lastAttemptAt < MIN_INTERVAL_MS) {
        return;
      }
      while (this.playedAt.length > 0 && now - this.playedAt[0] >= WINDOW_MS) {
        this.playedAt.shift();
      }
      if (this.playedAt.length >= MAX_PULSES) {
        return;
      }
      this.lastAttemptAt = now;
      const effect: string = this.effectForCue(cue);
      if (!this.supports(effect) || !playerFeedbackAllowed(false)) {
        return;
      }
      requesting = true;
      await vibrator.startVibration({ type: 'preset', effectId: effect, count: 1 }, { id: 0, usage: 'touch' });
      this.playedAt.push(now);
    } catch (err) {
      if (requesting && (err as BusinessError)?.code === 201) {
        onPermissionDenied();
      }
    } finally {
      this.pending = false;
    }
  }

  private effectForCue(cue: PlayerHapticCue): string {
    switch (cue) {
      case PlayerHapticCue.SEEK:
        return vibrator.EffectId.EFFECT_CLOCK_TIMER;
      case PlayerHapticCue.LOCK:
      case PlayerHapticCue.BOUNDARY:
        return vibrator.HapticFeedback.EFFECT_HARD;
      case PlayerHapticCue.BOOKMARK:
        return vibrator.HapticFeedback.EFFECT_NOTICE_SUCCESS;
      default:
        return vibrator.HapticFeedback.EFFECT_SOFT;
    }
  }

  private supports(effect: string): boolean {
    const cached: boolean | undefined = this.supported.get(effect);
    if (cached !== undefined) {
      return cached;
    }
    try {
      const supported: boolean = vibrator.isSupportEffectSync(effect);
      this.supported.set(effect, supported);
      return supported;
    } catch (err) {
      return false;
    }
  }
}
