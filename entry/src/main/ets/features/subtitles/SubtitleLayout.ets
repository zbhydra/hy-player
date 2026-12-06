import {
  SubtitleAlign,
  SubtitleLimits,
  SubtitlePosition,
  SubtitleStyleConfig,
  SubtitleTrackDisplay
} from './SubtitleTypes';

export class SubtitleLayoutInput {
  viewWidthVp: number = 360;
  viewHeightVp: number = 800;
  safeTop: number = 24;
  safeBottom: number = 16;
  safeLeft: number = 12;
  safeRight: number = 12;
  osdVisible: boolean = false;
  bottomInsetVp: number = 34;
  primary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  secondary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  style: SubtitleStyleConfig = new SubtitleStyleConfig();
  dual: boolean = false;
}

export class SubtitleBoxMetrics {
  visible: boolean = false;
  topVp: number = 0;
  leftVp: number = 0;
  widthVp: number = 0;
  heightVp: number = 0;
  fontSizeVp: number = 16;
  lineHeightVp: number = 20;
  align: SubtitleAlign = SubtitleAlign.CENTER;
  outlineVp: number = 1;
  shadowVp: number = 0;
  backgroundOpacity: number = 0;
  paddingVp: number = 0;
}

export class SubtitleLayoutMetrics {
  primary: SubtitleBoxMetrics = new SubtitleBoxMetrics();
  secondary: SubtitleBoxMetrics = new SubtitleBoxMetrics();
  availableTop: number = 24;
  availableBottom: number = 766;
}

export class SubtitleLayout {
  static readonly MIN_FONT_VP: number = 14;
  static readonly MAX_FONT_VP: number = 40;
  static readonly MAX_TEXT_WIDTH_VP: number = 760;
  static readonly TRACK_GAP_VP: number = 6;

  static compute(input: SubtitleLayoutInput): SubtitleLayoutMetrics {
    const metrics: SubtitleLayoutMetrics = new SubtitleLayoutMetrics();
    const safeTop: number = Number.isFinite(input.safeTop) ? Math.max(0, input.safeTop) : 0;
    const viewH: number = Number.isFinite(input.viewHeightVp) ? Math.max(0, input.viewHeightVp) : 0;
    const bottomInset: number = Number.isFinite(input.bottomInsetVp) ? Math.max(0, input.bottomInsetVp) : 0;
    const availableTop: number = Math.max(safeTop + 8, input.osdVisible ? safeTop + 64 : safeTop + 14);
    const availableBottom: number = Math.max(0, viewH - bottomInset);
    metrics.availableTop = availableTop;
    metrics.availableBottom = availableBottom;
    metrics.primary = SubtitleLayout.computeBox(input, input.primary,
      input.style.fontScalePct / 100, availableTop, availableBottom);
    if (!input.dual) {
      return metrics;
    }
    metrics.secondary = SubtitleLayout.computeBox(input, input.secondary,
      input.style.fontScalePct / 100 * input.style.secondaryScale, availableTop, availableBottom);
    if (metrics.primary.visible && metrics.secondary.visible) {
      SubtitleLayout.resolveOverlap(metrics, availableTop, availableBottom);
    }
    return metrics;
  }

  private static computeBox(input: SubtitleLayoutInput, display: SubtitleTrackDisplay,
    scaleFraction: number, availableTop: number, availableBottom: number): SubtitleBoxMetrics {
    const box: SubtitleBoxMetrics = new SubtitleBoxMetrics();
    if (!display.hasText() || display.lineCount <= 0) {
      return box;
    }
    const baseFont: number = SubtitleLayout.clamp(input.viewHeightVp * scaleFraction,
      SubtitleLayout.MIN_FONT_VP, SubtitleLayout.MAX_FONT_VP);
    const cueScale: number = SubtitleLayout.clamp(display.fontScale, 0.55, 2.4);
    const fontVp: number = SubtitleLayout.clamp(baseFont * cueScale,
      SubtitleLayout.MIN_FONT_VP, SubtitleLayout.MAX_FONT_VP);
    const lineHeight: number = fontVp * 1.24;
    const padding: number = input.style.background ? Math.max(4, fontVp * 0.18) : 0;
    const availableWidth: number = input.viewWidthVp - input.safeLeft - input.safeRight - 28;
    if (!Number.isFinite(availableWidth) || availableWidth <= 0 || availableBottom <= availableTop) {
      return box;
    }
    const width: number = Math.min(availableWidth, SubtitleLayout.MAX_TEXT_WIDTH_VP);
    const visualLines: number = SubtitleLayout.estimatedLines(display, width, fontVp);
    const height: number = visualLines * lineHeight + padding * 2;
    if (height > availableBottom - availableTop) {
      return box;
    }
    box.visible = true;
    box.fontSizeVp = fontVp;
    box.lineHeightVp = lineHeight;
    box.widthVp = width;
    box.heightVp = height;
    box.paddingVp = padding;
    box.align = display.align;
    box.backgroundOpacity = input.style.background ? input.style.backgroundOpacity : 0;
    box.leftVp = SubtitleLayout.horizontalLeft(input, display, width);
    box.topVp = SubtitleLayout.verticalTop(input, display, height, availableTop, availableBottom);
    const outline: number = input.style.outline ?
      (display.outlineRatio >= 0 ? input.viewHeightVp * display.outlineRatio : fontVp * 0.06) : 0;
    const shadow: number = input.style.shadow ?
      (display.shadowRatio >= 0 ? input.viewHeightVp * display.shadowRatio : Math.max(1, fontVp * 0.035)) : 0;
    box.outlineVp = SubtitleLayout.clamp(outline, 0, 7);
    box.shadowVp = SubtitleLayout.clamp(shadow, 0, 8);
    return box;
  }

  private static estimatedLines(display: SubtitleTrackDisplay, width: number, fontVp: number): number {
    let estimated: number = 0;
    let segmentChars: number = 0;
    const charsPerLine: number = Math.max(3, width / Math.max(1, fontVp * 0.92));
    for (let i = 0; i < display.spans.length; i++) {
      const text: string = display.spans[i].text;
      for (let c = 0; c < text.length; c++) {
        if (text.charCodeAt(c) === 10) {
          estimated += Math.max(1, Math.ceil(segmentChars / charsPerLine));
          segmentChars = 0;
        } else {
          segmentChars++;
        }
      }
    }
    if (segmentChars > 0) {
      estimated += Math.max(1, Math.ceil(segmentChars / charsPerLine));
    }
    const modelLines: number = Math.max(1, display.lineCount);
    return Math.max(1, Math.min(SubtitleLimits.MAX_MODEL_LINES, Math.max(modelLines, estimated)));
  }

  private static horizontalLeft(input: SubtitleLayoutInput, display: SubtitleTrackDisplay, width: number): number {
    const safeWidth: number = input.viewWidthVp - input.safeLeft - input.safeRight;
    if (display.posXPct >= 0 && Number.isFinite(display.posXPct)) {
      const center: number = input.viewWidthVp * display.posXPct / 100;
      let left: number = center - width / 2;
      if (display.anchor === 1 || display.anchor === 4 || display.anchor === 7) {
        left = center;
      } else if (display.anchor === 3 || display.anchor === 6 || display.anchor === 9) {
        left = center - width;
      }
      return SubtitleLayout.clamp(left, input.safeLeft + 4,
        Math.max(input.safeLeft + 4, input.viewWidthVp - input.safeRight - width - 4));
    }
    return input.safeLeft + Math.max(0, (safeWidth - width) / 2);
  }

  private static verticalTop(input: SubtitleLayoutInput, display: SubtitleTrackDisplay,
    height: number, availableTop: number, availableBottom: number): number {
    let top: number = availableBottom - height;
    if (display.posYPct >= 0 && Number.isFinite(display.posYPct)) {
      const y: number = input.viewHeightVp * display.posYPct / 100;
      if (display.anchor >= 1 && display.anchor <= 3) {
        top = y - height;
      } else if (display.anchor >= 4 && display.anchor <= 6) {
        top = y - height / 2;
      } else {
        top = y;
      }
    } else {
      const band: number = SubtitleLayout.bandOf(display, input.style);
      if (band === 0) {
        top = availableTop + 8;
      } else if (band === 1) {
        top = (availableTop + availableBottom) / 2 - height / 2;
      }
    }
    return SubtitleLayout.clamp(top, availableTop, Math.max(availableTop, availableBottom - height));
  }

  private static bandOf(display: SubtitleTrackDisplay, style: SubtitleStyleConfig): number {
    if (display.anchor >= 7 && display.anchor <= 9) { return 0; }
    if (display.anchor >= 4 && display.anchor <= 6) { return 1; }
    if (display.anchor >= 1 && display.anchor <= 3) { return 2; }
    if (style.position === SubtitlePosition.TOP) { return 0; }
    if (style.position === SubtitlePosition.MIDDLE) { return 1; }
    return 2;
  }

  private static resolveOverlap(metrics: SubtitleLayoutMetrics, availableTop: number,
    availableBottom: number): void {
    const primary: SubtitleBoxMetrics = metrics.primary;
    const secondary: SubtitleBoxMetrics = metrics.secondary;
    const gap: number = SubtitleLayout.TRACK_GAP_VP;
    const overlaps = (): boolean => !(secondary.topVp + secondary.heightVp <= primary.topVp ||
      secondary.topVp >= primary.topVp + primary.heightVp);
    if (!overlaps()) {
      return;
    }
    secondary.topVp = primary.topVp <= availableTop + 9 ?
      primary.topVp + primary.heightVp + gap : primary.topVp - gap - secondary.heightVp;
    if (secondary.topVp < availableTop) {
      const below: number = primary.topVp + primary.heightVp + gap;
      if (below + secondary.heightVp <= availableBottom) {
        secondary.topVp = below;
      } else {
        secondary.visible = false;
        return;
      }
    }
    if (secondary.topVp + secondary.heightVp > availableBottom) {
      secondary.topVp = availableBottom - secondary.heightVp;
    }
    if (overlaps() || secondary.topVp < availableTop) {
      secondary.visible = false;
    }
  }

  private static clamp(value: number, min: number, max: number): number {
    if (max < min || !Number.isFinite(value)) {
      return min;
    }
    return Math.max(min, Math.min(max, value));
  }
}
