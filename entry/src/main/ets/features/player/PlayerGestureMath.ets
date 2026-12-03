/**
 * Pure math for the player gesture layer. Keeping it out of the page makes
 * axis locking, seek and brightness/volume mapping inspectable and testable.
 */

export enum GestureAxis {
  NONE = 'none',
  HORIZONTAL = 'horizontal',
  VERTICAL = 'vertical'
}

export class PlayerGestureMath {
  /** Locks an axis once the pointer has moved enough; horizontal needs 1.2x. */
  static axisFor(dx: number, dy: number): GestureAxis {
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
    if (durationMs <= 0) {
      return 0;
    }
    const span: number = Math.max(30000, Math.min(180000, durationMs * 0.1));
    return Math.min(span, durationMs);
  }

  static seekTarget(baseMs: number, dx: number, viewWidth: number, durationMs: number): number {
    if (durationMs <= 0 || viewWidth <= 0) {
      return Math.max(0, baseMs);
    }
    const span: number = PlayerGestureMath.seekSpan(durationMs);
    const target: number = baseMs + (dx / viewWidth) * span;
    return Math.max(0, Math.min(durationMs, target));
  }

  /** Left/right vertical drags: a full-height drag changes 60% of the range. */
  static brightnessFor(startBrightness: number, dy: number, viewHeight: number): number {
    if (viewHeight <= 0) {
      return Math.max(0, Math.min(1, startBrightness));
    }
    const next: number = startBrightness - dy / (viewHeight * 0.6);
    return Math.max(0, Math.min(1, next));
  }

  static volumeLevelFor(startLevel: number, dy: number, viewHeight: number, maxLevel: number): number {
    if (viewHeight <= 0 || maxLevel <= 0) {
      return Math.max(0, startLevel);
    }
    const next: number = startLevel - dy / (viewHeight * 0.6) * maxLevel;
    return Math.max(0, Math.min(maxLevel, Math.round(next)));
  }

  /** Right-half vertical drag: application gain (AVPlayer.setVolume) 0..1. */
  static volumeGainFor(startVolume: number, dy: number, viewHeight: number): number {
    if (viewHeight <= 0) {
      return Math.max(0, Math.min(1, startVolume));
    }
    const next: number = startVolume - dy / (viewHeight * 0.6);
    return Math.max(0, Math.min(1, next));
  }

  static zoomScale(startScale: number, pinchScale: number): number {
    return Math.max(1, Math.min(3, startScale * pinchScale));
  }

  static maxTranslate(scale: number, viewSize: number): number {
    if (scale <= 1 || viewSize <= 0) {
      return 0;
    }
    return (scale - 1) * viewSize / 2;
  }
}
