import { PlayerColors, PlayerShadows, PlayerSizes } from './PlayerUiTokens';

/**
 * Bare OSD icon: no chip behind the glyph (a soft shadow keeps it legible over bright frames); the
 * 44vp transparent Button keeps the touch target, focus box and system press highlight.
 * A component, not a builder: builder arguments passed by value would not follow state changes.
 */
@Component
export struct OsdIconButton {
  @Prop icon: Resource;
  @Prop label: string = '';
  @Prop active: boolean = false;
  @Prop usable: boolean = true;
  action: () => void = (): void => {};

  build() {
    Button() {
      SymbolGlyph(this.icon)
        .fontSize(22)
        .fontColor([this.active ? PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY])
        .symbolShadow(PlayerShadows.GLYPH)
    }
    .type(ButtonType.Circle)
    .width(PlayerSizes.TOUCH_TARGET)
    .height(PlayerSizes.TOUCH_TARGET)
    .backgroundColor(Color.Transparent)
    .enabled(this.usable)
    .opacity(this.usable ? 1 : 0.35)
    .onClick((): void => {
      this.action();
    })
    .accessibilityText(this.label)
  }
}
