/**
 * Pure math for the player gesture layer. Keeping it out of the page makes
 * axis locking, seek and brightness/volume mapping inspectable and testable.
 *
 * Every entry point is total: NaN / Infinity / negative sizes never escape,
 * outputs are always finite and clamped to their documented range.
 */

export enum GestureAxis {
  NONE = 'none',
  HORIZONTAL = 'horizontal',
  VERTICAL = 'vertical'
}

/** Coarse speed band of a horizontal swipe-seek, used for the HUD cue. */
export enum SeekSpeedTier {
  FINE = 'fine',
  NORMAL = 'normal',
  FAST = 'fast'
}

/**
 * Velocity-adaptive swipe-seek curve (vp/s -> sensitivity multiplier).
 *
 *   speed <= 80            : 0.35x  fine scrubbing (second-level positioning)
 *   80  .. 220             : smoothstep 0.35x -> 1.0x
 *   220 .. 350             : 1.0x   normal drag plateau
 *   350 .. 1600            : smoothstep 1.0x -> 4.0x (super-linear start, saturating end)
 *   speed >= 1600          : 4.0x   hard cap, a fling never becomes uncontrollable
 */
export const VSEEK_SPEED_FINE: number = 80;
export const VSEEK_SPEED_NORMAL_LO: number = 220;
export const VSEEK_SPEED_NORMAL_HI: number = 350;
export const VSEEK_SPEED_FAST: number = 1600;
export const VSEEK_GAIN_FINE: number = 0.35;
export const VSEEK_GAIN_NORMAL: number = 1;
export const VSEEK_GAIN_MAX: number = 4;
/** EMA time constant for the horizontal speed estimate. */
export const VSEEK_EMA_TAU_MS: number = 60;
/** Sampling interval clamp so a stalled or bursty frame cannot spike the speed. */
export const VSEEK_DT_MIN_MS: number = 4;
export const VSEEK_DT_MAX_MS: number = 120;
/** Upper bound for a raw speed sample (vp/s); anything faster is a sampling glitch. */
export const VSEEK_SPEED_SAMPLE_MAX: number = 6000;
/** Duration-adaptive base span: full view width at 1.0x covers this much media time. */
const VSEEK_SPAN_MIN_MS: number = 20000;
const VSEEK_SPAN_RANGE_MS: number = 160000;
const VSEEK_SPAN_TAU_MS: number = 2400000;
const VSEEK_SPAN_MAX_FRACTION: number = 0.75;
/** HUD tier thresholds on the applied gain. */
const VSEEK_TIER_FINE_BELOW: number = 0.7;
const VSEEK_TIER_FAST_ABOVE: number = 1.6;

function finiteOr(value: number, fallback: number): number {
  return Number.isFinite(value) ? value : fallback;
}

function clampFinite(value: number, lo: number, hi: number): number {
  if (!Number.isFinite(value)) {
    return lo;
  }
  return Math.max(lo, Math.min(hi, value));
}

function smoothstep(t: number): number {
  const x: number = clampFinite(t, 0, 1);
  return x * x * (3 - 2 * x);
}

/**
 * Immutable state of one horizontal swipe-seek. Each touch frame produces a
 * new state through {@link PlayerGestureMath.stepVelocitySeek}.
 */
export class VelocitySeekState {
  /** Media position the gesture started from (ms). */
  readonly startMs: number;
  /** Current preview target (ms), always within [0, durationMs]. */
  readonly positionMs: number;
  /** EMA-smoothed horizontal finger speed (vp/s, >= 0). */
  readonly smoothedSpeed: number;
  /** Cumulative pan offsetX seen on the previous frame (vp). */
  readonly lastOffsetX: number;
  /** Timestamp of the previous frame (ms, any monotonic clock). */
  readonly lastTimeMs: number;
  /** Sign of the last non-zero movement: -1, 0 or 1. */
  readonly direction: number;
  /** Sensitivity multiplier applied on the last frame. */
  readonly gain: number;

  constructor(startMs: number, positionMs: number, smoothedSpeed: number, lastOffsetX: number,
    lastTimeMs: number, direction: number, gain: number) {
    this.startMs = startMs;
    this.positionMs = positionMs;
    this.smoothedSpeed = smoothedSpeed;
    this.lastOffsetX = lastOffsetX;
    this.lastTimeMs = lastTimeMs;
    this.direction = direction;
    this.gain = gain;
  }

  /** Signed media-time distance from the gesture origin (ms). */
  deltaMs(): number {
    return this.positionMs - this.startMs;
  }
}

export class PlayerGestureMath {
  /** Locks an axis once the pointer has moved enough; horizontal needs 1.2x. */
  static axisFor(dx: number, dy: number): GestureAxis {
    if (!Number.isFinite(dx) || !Number.isFinite(dy)) {
      return GestureAxis.NONE;
    }
    const ax: number = Math.abs(dx);
    const ay: number = Math.abs(dy);
    if (ax < 2 && ay < 2) {
      return GestureAxis.NONE;
    }
    if (ax > ay * 1.2) {
      return GestureAxis.HORIZONTAL;
    }
    return GestureAxis.VERTICAL;
  }

  /** Horizontal drag span: 10% of duration, clamped to [30s, 180s]. */
  static seekSpan(durationMs: number): number {
    if (!Number.isFinite(durationMs) || durationMs <= 0) {
      return 0;
    }
    const span: number = Math.max(30000, Math.min(180000, durationMs * 0.1));
    return Math.min(span, durationMs);
  }

  static seekTarget(baseMs: number, dx: number, viewWidth: number, durationMs: number): number {
    const base: number = Math.max(0, finiteOr(baseMs, 0));
    if (!Number.isFinite(durationMs) || durationMs <= 0) {
      return base;
    }
    if (!Number.isFinite(viewWidth) || viewWidth <= 0) {
      return Math.min(base, durationMs);
    }
    const span: number = PlayerGestureMath.seekSpan(durationMs);
    const target: number = base + (finiteOr(dx, 0) / viewWidth) * span;
    return clampFinite(target, 0, durationMs);
  }

  /** Left/right vertical drags: a full-height drag changes 60% of the range. */
  static brightnessFor(startBrightness: number, dy: number, viewHeight: number): number {
    const start: number = clampFinite(startBrightness, 0, 1);
    if (!Number.isFinite(viewHeight) || viewHeight <= 0) {
      return start;
    }
    const next: number = start - finiteOr(dy, 0) / (viewHeight * 0.6);
    return clampFinite(next, 0, 1);
  }

  static volumeLevelFor(startLevel: number, dy: number, viewHeight: number, maxLevel: number): number {
    if (!Number.isFinite(maxLevel) || maxLevel <= 0) {
      return 0;
    }
    const start: number = clampFinite(startLevel, 0, maxLevel);
    if (!Number.isFinite(viewHeight) || viewHeight <= 0) {
      return clampFinite(Math.round(start), 0, maxLevel);
    }
    const next: number = start - finiteOr(dy, 0) / (viewHeight * 0.6) * maxLevel;
    return clampFinite(Math.round(next), 0, maxLevel);
  }

  /** Right-half vertical drag: application gain (AVPlayer.setVolume) 0..1. */
  static volumeGainFor(startVolume: number, dy: number, viewHeight: number): number {
    const start: number = clampFinite(startVolume, 0, 1);
    if (!Number.isFinite(viewHeight) || viewHeight <= 0) {
      return start;
    }
    const next: number = start - finiteOr(dy, 0) / (viewHeight * 0.6);
    return clampFinite(next, 0, 1);
  }

  static zoomScale(startScale: number, pinchScale: number): number {
    const start: number = clampFinite(startScale, 1, 3);
    const pinch: number = finiteOr(pinchScale, 1);
    return clampFinite(start * pinch, 1, 3);
  }

  static maxTranslate(scale: number, viewSize: number): number {
    if (!Number.isFinite(scale) || !Number.isFinite(viewSize) || scale <= 1 || viewSize <= 0) {
      return 0;
    }
    const value: number = (scale - 1) * viewSize / 2;
    return Number.isFinite(value) ? value : 0;
  }

  // -------------------------------------------------------------------
  // Velocity-adaptive horizontal swipe-seek
  // -------------------------------------------------------------------

  /**
   * Sensitivity multiplier for a horizontal finger speed (vp/s). Continuous,
   * C1-smooth, non-decreasing in |speed| and bounded to
   * [VSEEK_GAIN_FINE, VSEEK_GAIN_MAX].
   */
  static velocityGain(speedVpPerS: number): number {
    if (!Number.isFinite(speedVpPerS)) {
      return Number.isNaN(speedVpPerS) ? VSEEK_GAIN_NORMAL : VSEEK_GAIN_MAX;
    }
    const s: number = Math.abs(speedVpPerS);
    if (s <= VSEEK_SPEED_FINE) {
      return VSEEK_GAIN_FINE;
    }
    if (s < VSEEK_SPEED_NORMAL_LO) {
      const t: number = (s - VSEEK_SPEED_FINE) / (VSEEK_SPEED_NORMAL_LO - VSEEK_SPEED_FINE);
      return VSEEK_GAIN_FINE + (VSEEK_GAIN_NORMAL - VSEEK_GAIN_FINE) * smoothstep(t);
    }
    if (s <= VSEEK_SPEED_NORMAL_HI) {
      return VSEEK_GAIN_NORMAL;
    }
    if (s < VSEEK_SPEED_FAST) {
      const t: number = (s - VSEEK_SPEED_NORMAL_HI) / (VSEEK_SPEED_FAST - VSEEK_SPEED_NORMAL_HI);
      return VSEEK_GAIN_NORMAL + (VSEEK_GAIN_MAX - VSEEK_GAIN_NORMAL) * smoothstep(t);
    }
    return VSEEK_GAIN_MAX;
  }

  /**
   * Media time covered by one full view width at 1.0x. Grows smoothly with the
   * duration (≈24s for 1min, ≈55s for 10min, ≈144s for 1h, ≈178s for 3h) and
   * never exceeds 75% of a short clip.
   */
  static adaptiveSeekSpan(durationMs: number): number {
    if (!Number.isFinite(durationMs) || durationMs <= 0) {
      return 0;
    }
    const curve: number = VSEEK_SPAN_MIN_MS +
      VSEEK_SPAN_RANGE_MS * (1 - Math.exp(-durationMs / VSEEK_SPAN_TAU_MS));
    return Math.min(curve, durationMs * VSEEK_SPAN_MAX_FRACTION);
  }

  /** HUD cue for an applied gain. */
  static speedTierFor(gain: number): SeekSpeedTier {
    if (!Number.isFinite(gain)) {
      return SeekSpeedTier.NORMAL;
    }
    if (gain < VSEEK_TIER_FINE_BELOW) {
      return SeekSpeedTier.FINE;
    }
    if (gain > VSEEK_TIER_FAST_ABOVE) {
      return SeekSpeedTier.FAST;
    }
    return SeekSpeedTier.NORMAL;
  }

  /** Starts a swipe-seek at the current media position. */
  static beginVelocitySeek(startMs: number, durationMs: number, nowMs: number,
    offsetX: number): VelocitySeekState {
    const duration: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
    const start: number = clampFinite(startMs, 0, duration);
    return new VelocitySeekState(start, start, 0, finiteOr(offsetX, 0), finiteOr(nowMs, 0), 0,
      VSEEK_GAIN_NORMAL);
  }

  /**
   * Integrates one pan frame. Only the incremental finger travel
   * (offsetX - lastOffsetX) is weighted by the current smoothed-speed gain, so
   * slowing down never pulls the target backwards and reversing direction moves
   * the target the other way on the very same frame.
   *
   * @param offsetX    cumulative pan offset since the gesture began (vp)
   * @param nowMs      frame timestamp (ms, same clock as begin)
   * @param velocityX  platform velocity (vp/s); NaN/Infinity -> estimated from travel/dt
   * @param viewWidth  width of the gesture surface (vp)
   * @param durationMs media duration (ms)
   */
  static stepVelocitySeek(state: VelocitySeekState, offsetX: number, nowMs: number, velocityX: number,
    viewWidth: number, durationMs: number): VelocitySeekState {
    const duration: number = Number.isFinite(durationMs) && durationMs > 0 ? durationMs : 0;
    const current: number = clampFinite(state.positionMs, 0, duration);
    if (!Number.isFinite(offsetX)) {
      return new VelocitySeekState(state.startMs, current, state.smoothedSpeed, state.lastOffsetX,
        state.lastTimeMs, state.direction, state.gain);
    }
    const deltaX: number = offsetX - finiteOr(state.lastOffsetX, offsetX);
    const time: number = Number.isFinite(nowMs) ? nowMs : state.lastTimeMs;
    const rawDt: number = time - state.lastTimeMs;
    const timeValid: boolean = Number.isFinite(rawDt) && rawDt > 0;
    const nextTime: number = timeValid ? time : state.lastTimeMs;
    const prevSpeed: number = clampFinite(state.smoothedSpeed, 0, VSEEK_SPEED_SAMPLE_MAX);

    if (deltaX === 0 || !Number.isFinite(deltaX)) {
      // Finger resting: position stays put, the speed estimate decays toward 0.
      let restingSpeed: number = prevSpeed;
      if (timeValid) {
        const dtRest: number = clampFinite(rawDt, VSEEK_DT_MIN_MS, VSEEK_DT_MAX_MS);
        const alphaRest: number = 1 - Math.exp(-dtRest / VSEEK_EMA_TAU_MS);
        restingSpeed = prevSpeed * (1 - alphaRest);
      }
      return new VelocitySeekState(state.startMs, current, restingSpeed, offsetX, nextTime,
        state.direction, PlayerGestureMath.velocityGain(restingSpeed));
    }

    const sign: number = deltaX > 0 ? 1 : -1;
    const reversed: boolean = state.direction !== 0 && sign !== state.direction;
    let speed: number = prevSpeed;
    if (timeValid) {
      const dt: number = clampFinite(rawDt, VSEEK_DT_MIN_MS, VSEEK_DT_MAX_MS);
      const travelSample: number = clampFinite(Math.abs(deltaX) / dt * 1000, 0, VSEEK_SPEED_SAMPLE_MAX);
      if (reversed) {
        // The platform velocity still carries the old direction for a frame or
        // two; restart from this frame's own travel, capped at normal speed.
        speed = Math.min(travelSample, VSEEK_SPEED_NORMAL_LO);
      } else {
        const sample: number = Number.isFinite(velocityX) ?
          clampFinite(Math.abs(velocityX), 0, VSEEK_SPEED_SAMPLE_MAX) : travelSample;
        const alpha: number = 1 - Math.exp(-dt / VSEEK_EMA_TAU_MS);
        speed = prevSpeed + alpha * (sample - prevSpeed);
      }
    } else if (reversed) {
      // Duplicate timestamp on a reversal: no speed sample, but never inherit
      // the old fast-forward momentum.
      speed = Math.min(prevSpeed, VSEEK_SPEED_NORMAL_LO);
    }
    speed = clampFinite(speed, 0, VSEEK_SPEED_SAMPLE_MAX);
    const gain: number = PlayerGestureMath.velocityGain(speed);

    let next: number = current;
    if (duration > 0 && Number.isFinite(viewWidth) && viewWidth > 0) {
      const span: number = PlayerGestureMath.adaptiveSeekSpan(duration);
      next = clampFinite(current + (deltaX / viewWidth) * span * gain, 0, duration);
    }
    return new VelocitySeekState(state.startMs, next, speed, offsetX, nextTime, sign, gain);
  }
}
