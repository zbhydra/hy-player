/**
 * Visual/motion tokens for the full-screen player (W2-F2).
 *
 * Playback-state design rules from docs/research/90-motion-design-system.md
 * and 91-visual-effects.md: OSD 200ms in / 150ms out, compact sheets 250ms,
 * panels 300ms, spring(0.35, 0.86, 0) for zoom rebound only, scrim instead of
 * blur, and no heavy effects while a video Surface is visible.
 */

export class PlayerColors {
  static readonly PAGE_BG: string = '#000000';
  /**
   * Edge-docked top/bottom scrims: strongest at the screen edge, fading toward
   * the video so labels stay readable without boxing out the picture.
   */
  static readonly SCRIM_TOP: string = '#73000000';
  static readonly SCRIM_BOTTOM: string = '#80000000';
  static readonly SCRIM_MID: string = '#2E000000';
  static readonly SCRIM_CLEAR: string = '#00000000';
  static readonly SURFACE_PANEL: string = '#F21C1C1C';
  static readonly SURFACE_CHIP: string = '#33FFFFFF';
  static readonly SURFACE_CHIP_ACTIVE: string = '#4D5AA7FF';
  /** Unselected option chip inside modal sheets only; OSD controls over video stay bare. */
  static readonly CONTROL_CHIP: string = '#4D000000';
  static readonly BORDER: string = '#33FFFFFF';
  static readonly BORDER_STRONG: string = '#66FFFFFF';
  static readonly TEXT_PRIMARY: string = '#FFFFFF';
  static readonly TEXT_SECONDARY: string = '#CCFFFFFF';
  static readonly TEXT_TERTIARY: string = '#99FFFFFF';
  static readonly TEXT_DISABLED: string = '#66FFFFFF';
  static readonly ACCENT: string = '#5AA7FF';
  static readonly ACCENT_ON: string = '#0A1A2E';
  static readonly DANGER: string = '#FF6B6B';
  static readonly TRACK: string = '#4DFFFFFF';
  static readonly SCRIM_ERROR: string = '#000000';
}

/**
 * OSD glyphs and labels render bare over the picture (no chips or cards); this soft drop shadow
 * keeps them legible on bright frames without boxing out the video.
 */
export class PlayerShadows {
  static readonly GLYPH: ShadowOptions = { radius: 6, color: '#99000000', offsetX: 0, offsetY: 1 };
  static readonly TEXT: ShadowOptions = { radius: 4, color: '#CC000000', offsetX: 0, offsetY: 1 };
}

export class PlayerMotion {
  /** OSD fade-in: motion.normal. */
  static readonly OSD_SHOW_MS: number = 200;
  /** OSD fade-out: motion.exit. */
  static readonly OSD_HIDE_MS: number = 150;
  static readonly OSD_TRANSLATE_VP: number = 8;
  /** HUD in/out: motion.fast + exit. */
  static readonly HUD_IN_MS: number = 120;
  static readonly HUD_OUT_MS: number = 80;
  /** Compact bottom sheets (speed/audio/subtitle): motion.sheet. */
  static readonly SHEET_MS: number = 250;
  /** More/diagnostics sheet: motion.panel. */
  static readonly SHEET_LARGE_MS: number = 300;
  /** Error card: motion.error.card. */
  static readonly ERROR_CARD_MS: number = 200;
}

export class PlayerSizes {
  /** Minimum touch target for every player control. */
  static readonly TOUCH_TARGET: number = 44;
  static readonly CENTER_BUTTON: number = 64;
  static readonly TOP_BAR_HEIGHT: number = 56;
  static readonly BOTTOM_BAR_MIN_HEIGHT: number = 96;
  static readonly ICON_BUTTON: number = 44;
  static readonly SLIDER_HEIGHT: number = 44;
  static readonly SHEET_MAX_WIDTH: number = 640;
  static readonly CONTROLS_MAX_WIDTH: number = 1200;
  static readonly SAFE_TOP_FALLBACK: number = 24;
  static readonly SAFE_BOTTOM_FALLBACK: number = 16;
  static readonly SAFE_SIDE_FALLBACK: number = 12;
}

export class PlayerTiming {
  /** OSD auto-hide while playing (G-01 / task card). */
  static readonly OSD_HIDE_WHILE_PLAYING_MS: number = 3000;
  /** OSD auto-hide while paused (G-01: pause 5s). */
  static readonly OSD_HIDE_WHILE_PAUSED_MS: number = 5000;
  static readonly HUD_LINGER_MS: number = 600;
  static readonly TOAST_MS: number = 1800;
  static readonly BUFFERING_SPINNER_DELAY_MS: number = 300;
  static readonly LONG_PRESS_SPEED: number = 2.0;
  static readonly LONG_PRESS_SAFETY_MS: number = 15000;
  static readonly DOUBLE_TAP_ZOOM_RESET_MS: number = 250;
}

export class PlayerSpeedPresets {
  static readonly VALUES: number[] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0];
}
