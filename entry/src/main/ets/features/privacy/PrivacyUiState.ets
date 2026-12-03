/** Lets the embedded settings content dismiss sensitive dialogs on background. */
export class PrivacyUiState {
  private static backgroundSeqValue: number = 0;

  static onBackground(): void {
    PrivacyUiState.backgroundSeqValue++;
    try {
      AppStorage.setOrCreate('privacy.background.seq', PrivacyUiState.backgroundSeqValue);
    } catch (err) {
      // Best-effort.
    }
  }
}
