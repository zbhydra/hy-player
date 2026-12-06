import { PlayerColors, PlayerSizes } from './PlayerUiTokens';

/** A component, not a builder: builder arguments passed by value would not follow state changes. */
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
    }
    .type(ButtonType.Circle)
    .width(PlayerSizes.TOUCH_TARGET)
    .height(PlayerSizes.TOUCH_TARGET)
    .backgroundColor(this.active ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.CONTROL_CHIP)
    .enabled(this.usable)
    .opacity(this.usable ? 1 : 0.35)
    .onClick((): void => {
      this.action();
    })
    .accessibilityText(this.label)
  }
}
