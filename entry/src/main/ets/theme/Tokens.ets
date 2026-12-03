/** Layout and motion tokens shared by the shell, library and settings. */
export class LayoutTokens {
  static readonly BREAKPOINT_MEDIUM: number = 600;
  static readonly BREAKPOINT_EXPANDED: number = 840;
  static readonly TAB_BAR_HEIGHT: number = 64;
  static readonly RAIL_WIDTH: number = 96;
  static readonly MIN_TOUCH: number = 48;
  static readonly CONTENT_MAX_WIDTH: number = 1200;
  static readonly MEDIUM_CONTENT_MAX_WIDTH: number = 720;
  static readonly SETTINGS_MAX_WIDTH: number = 840;
  static readonly EMPTY_CARD_MAX_WIDTH: number = 640;
}

/** Window-width classes. Foldables intentionally stay in the phone class. */
export enum ShellClass {
  COMPACT = 'compact',
  MEDIUM = 'medium',
  EXPANDED = 'expanded'
}

export function shellClassFor(widthVp: number, foldable: boolean): ShellClass {
  if (foldable || widthVp < LayoutTokens.BREAKPOINT_MEDIUM) {
    return ShellClass.COMPACT;
  }
  if (widthVp < LayoutTokens.BREAKPOINT_EXPANDED) {
    return ShellClass.MEDIUM;
  }
  return ShellClass.EXPANDED;
}

/** Bottom tabs for compact/medium/foldable; side rail for expanded phones/tablets/2in1. */
export function useSideRail(widthVp: number, foldable: boolean): boolean {
  return shellClassFor(widthVp, foldable) === ShellClass.EXPANDED;
}

export class SpacingTokens {
  static readonly XS: number = 4;
  static readonly S: number = 8;
  static readonly M: number = 12;
  static readonly L: number = 16;
  static readonly XL: number = 24;
  static readonly XXL: number = 32;
}

export class RadiusTokens {
  static readonly S: number = 8;
  static readonly M: number = 12;
  static readonly L: number = 16;
  static readonly PILL: number = 999;
}

export class MotionTokens {
  static readonly FAST: number = 120;
  static readonly NORMAL: number = 180;
  static readonly ENTER: number = 220;
  /** V-08 poster wall: first-screen card enter, press scale and cover fade. */
  static readonly CARD_ENTER: number = 150;
  static readonly CARD_STAGGER: number = 20;
  static readonly PRESS: number = 120;
}

export function isExpandedWidth(widthVp: number): boolean {
  return widthVp >= LayoutTokens.BREAKPOINT_EXPANDED;
}

export function isMediumWidth(widthVp: number): boolean {
  return widthVp >= LayoutTokens.BREAKPOINT_MEDIUM;
}

export function libraryGridColumns(widthVp: number): number {
  if (widthVp < 600) {
    return 2;
  }
  if (widthVp < 840) {
    return 3;
  }
  if (widthVp < 1200) {
    return 4;
  }
  if (widthVp < 1440) {
    return 5;
  }
  return 6;
}

/** Minimum readable poster width (2:3 card) for the library poster wall. */
export const POSTER_MIN_CARD_WIDTH: number = 120;

/**
 * Poster-wall column cap per device class. Window width alone cannot tell a
 * phone in landscape (wide but short) from a tablet, so the width breakpoints
 * below are clamped by the declared device type.
 */
export function posterColumnCap(deviceType: string): number {
  if (deviceType === 'phone') {
    return 3;
  }
  if (deviceType === 'tablet') {
    return 6;
  }
  return 8;
}

/**
 * Poster-wall columns from the content width (window width minus the shell
 * rail). Breakpoints grow roughly every 120vp of card width; the device cap
 * keeps phone 2-3, tablet 4-6 and 2in1 6-8 even when a phone is rotated.
 */
export function libraryPosterColumns(widthVp: number, deviceType: string = ''): number {
  let columns: number = 2;
  if (widthVp >= 1200) {
    columns = 8;
  } else if (widthVp >= 1024) {
    columns = 7;
  } else if (widthVp >= 840) {
    columns = 6;
  } else if (widthVp >= 720) {
    columns = 5;
  } else if (widthVp >= 600) {
    columns = 4;
  } else if (widthVp >= 480) {
    columns = 3;
  }
  const cap: number = posterColumnCap(deviceType);
  return Math.max(2, Math.min(columns, cap));
}
