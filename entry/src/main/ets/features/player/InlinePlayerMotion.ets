const MINI_MAX_WIDTH: number = 320;
const MINI_HEIGHT: number = 88;
const MINI_VIDEO_SHARE: number = 0.36;
const INITIAL_VIEWPORT_WIDTH: number = 360;
const MIN_RECT: number = 1;
const GEOMETRY_EPSILON: number = 0.5;

export const INLINE_MOTION_SETTLE_LIMIT_MS: number = 350;
export const INLINE_COLLAPSE_SPRING_RESPONSE: number = 0.18;
export const INLINE_EXPAND_SPRING_RESPONSE: number = 0.20;
export const INLINE_CHROME_FADE_MS: number = 150;
export const INLINE_RECT_INTERVAL_NS: number = 30000000;

// Rectangles use vp in the same bottom-end anchored viewport as the static player.
export class InlinePlayerBounds implements AnimatableArithmetic<InlinePlayerBounds> {
  readonly width: number;
  readonly height: number;
  readonly right: number;
  readonly bottom: number;
  // A zero-duration update can replace a running animation with the same target.
  readonly revision: number;

  constructor(width: number, height: number, right: number = 0, bottom: number = 0, revision: number = 0) {
    this.width = width;
    this.height = height;
    this.right = right;
    this.bottom = bottom;
    this.revision = revision;
  }

  plus(value: AnimatableArithmetic<InlinePlayerBounds>): InlinePlayerBounds {
    const other: InlinePlayerBounds = value as InlinePlayerBounds;
    return new InlinePlayerBounds(this.width + other.width, this.height + other.height,
      this.right + other.right, this.bottom + other.bottom, this.revision + other.revision);
  }

  subtract(value: AnimatableArithmetic<InlinePlayerBounds>): InlinePlayerBounds {
    const other: InlinePlayerBounds = value as InlinePlayerBounds;
    return new InlinePlayerBounds(this.width - other.width, this.height - other.height,
      this.right - other.right, this.bottom - other.bottom, this.revision - other.revision);
  }

  multiply(scale: number): InlinePlayerBounds {
    return new InlinePlayerBounds(this.width * scale, this.height * scale, this.right * scale, this.bottom * scale,
      this.revision * scale);
  }

  equals(value: AnimatableArithmetic<InlinePlayerBounds>): boolean {
    const other: InlinePlayerBounds = value as InlinePlayerBounds;
    return this.width === other.width && this.height === other.height && this.right === other.right &&
      this.bottom === other.bottom && this.revision === other.revision;
  }
}

export function inlinePlayerBounds(mini: boolean, width: number, height: number, right: number, bottom: number,
  sidePadding: number): InlinePlayerBounds {
  if (!mini) {
    return new InlinePlayerBounds(width, height);
  }
  const availableWidth: number = width > 0 ? width : INITIAL_VIEWPORT_WIDTH;
  const safeRight: number = Math.min(right, Math.max(0, availableWidth - MIN_RECT));
  const safeBottom: number = height > 0 ? Math.min(bottom, Math.max(0, height - MIN_RECT)) : bottom;
  return new InlinePlayerBounds(Math.max(MIN_RECT, Math.min(MINI_MAX_WIDTH, availableWidth - safeRight - sidePadding)),
    height > 0 ? Math.max(MIN_RECT, Math.min(MINI_HEIGHT, height - safeBottom)) : MINI_HEIGHT, safeRight, safeBottom);
}

function interpolate(from: number, to: number, progress: number): number {
  return from + (to - from) * progress;
}

export class InlinePlayerFrame {
  readonly width: number;
  readonly height: number;
  readonly miniProgress: number;
  private readonly mini: InlinePlayerBounds;

  constructor(width: number, height: number, miniProgress: number, mini: InlinePlayerBounds) {
    this.width = width;
    this.height = height;
    this.miniProgress = miniProgress;
    this.mini = mini;
  }

  videoSlotPercent(): string {
    return (interpolate(1, MINI_VIDEO_SHARE, this.miniProgress) * 100).toString() + '%';
  }

  videoWidth(fullWidth: number): number {
    const slot: number = interpolate(1, MINI_VIDEO_SHARE, this.miniProgress) * this.width;
    return Math.max(MIN_RECT,
      Math.min(slot, interpolate(fullWidth, this.mini.width * MINI_VIDEO_SHARE, this.miniProgress)));
  }

  videoHeight(fullHeight: number): number {
    return Math.max(MIN_RECT, Math.min(this.height, interpolate(fullHeight, this.mini.height, this.miniProgress)));
  }

  fullEffect(full: number, mini: number): number {
    return interpolate(full, mini, this.miniProgress);
  }
}

export class InlinePlayerMotion {
  readonly current: () => boolean;
  readonly full: InlinePlayerBounds;
  readonly mini: InlinePlayerBounds;
  readonly target: InlinePlayerBounds;
  readonly reduced: boolean;
  readonly startedAt: number;
  latestFrame: InlinePlayerFrame | undefined = undefined;
  framePosted: boolean = false;
  lastFrameNs: number = -INLINE_RECT_INTERVAL_NS;
  fallbackTimer: number = -1;
  intermediateFrames: number = 0;
  springFinished: boolean = false;
  private lastIntermediateProgress: number = -1;

  constructor(current: () => boolean, full: InlinePlayerBounds, mini: InlinePlayerBounds, targetMini: boolean,
    reduced: boolean, startedAt: number) {
    this.current = current;
    this.full = full;
    this.mini = mini;
    this.target = targetMini ? mini : full;
    this.reduced = reduced;
    this.startedAt = startedAt;
  }

  static canAnimate(full: InlinePlayerBounds, mini: InlinePlayerBounds): boolean {
    return full.width > 0 && full.height > 0 && full.height - mini.height > GEOMETRY_EPSILON;
  }

  observe(width: number, height: number): boolean {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
      return false;
    }
    const progress: number = (this.full.height - height) / (this.full.height - this.mini.height);
    const fraction: number = Math.min(1, Math.max(0, progress));
    this.latestFrame = new InlinePlayerFrame(Math.min(width, this.full.width), Math.min(height, this.full.height),
      fraction, this.mini);
    if (fraction > 0.01 && fraction < 0.99 && Math.abs(fraction - this.lastIntermediateProgress) > 0.01) {
      this.lastIntermediateProgress = fraction;
      this.intermediateFrames++;
    }
    return true;
  }

  takeFrame(timeNs: number): InlinePlayerFrame | undefined {
    if (timeNs - this.lastFrameNs < INLINE_RECT_INTERVAL_NS || this.latestFrame === undefined) {
      return undefined;
    }
    this.lastFrameNs = timeNs;
    return this.latestFrame;
  }

  hasTargetFrame(): boolean {
    const observed: InlinePlayerFrame | undefined = this.latestFrame;
    return observed !== undefined && Math.abs(observed.width - this.target.width) <= GEOMETRY_EPSILON &&
      Math.abs(observed.height - this.target.height) <= GEOMETRY_EPSILON;
  }
}
