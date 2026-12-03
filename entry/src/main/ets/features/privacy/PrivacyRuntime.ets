/**
 * Build-time switch for window privacy mode.
 *
 * Production/acceptance value: true. A diagnostic build may set this to false
 * only to capture the lock/private-page UI for evidence; such a build is
 * labelled as diagnostic and is not the acceptance artifact.
 */
export const PRIVACY_WINDOW_ENABLED: boolean = true;
