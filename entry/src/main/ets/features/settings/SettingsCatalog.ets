/** Static, non-persistent catalog data used by the settings page. */

import { CompletionBehavior } from '../../data/SettingsRepository';

export const COMPLETION_BEHAVIORS: CompletionBehavior[] = [
  CompletionBehavior.STOP,
  CompletionBehavior.ASK,
  CompletionBehavior.NEXT,
  CompletionBehavior.REPEAT_ITEM,
  CompletionBehavior.REPEAT_PLAYLIST,
  CompletionBehavior.EXIT
];

export function completionBehaviorLabel(behavior: CompletionBehavior): Resource {
  switch (behavior) {
    case CompletionBehavior.ASK: return $r('app.string.playback_completion_ask');
    case CompletionBehavior.NEXT: return $r('app.string.playback_completion_next');
    case CompletionBehavior.REPEAT_ITEM: return $r('app.string.playback_completion_repeat_item');
    case CompletionBehavior.REPEAT_PLAYLIST: return $r('app.string.playback_completion_repeat_playlist');
    case CompletionBehavior.EXIT: return $r('app.string.playback_completion_exit');
    default: return $r('app.string.playback_completion_stop');
  }
}

export function completionOverrideOptions(inherit: Resource): SelectOption[] {
  const options: SelectOption[] = [{ value: inherit }];
  for (const behavior of COMPLETION_BEHAVIORS) {
    options.push({ value: completionBehaviorLabel(behavior) });
  }
  return options;
}

export function completionOverrideIndex(behavior: CompletionBehavior | undefined): number {
  return behavior === undefined ? 0 : COMPLETION_BEHAVIORS.indexOf(behavior) + 1;
}

export function completionOverrideLabel(index: number, inherit: Resource): Resource {
  return index <= 0 ? inherit : completionBehaviorLabel(COMPLETION_BEHAVIORS[index - 1]);
}

export class SpeedOption {
  readonly value: number;
  readonly label: string;

  constructor(value: number, label: string) {
    this.value = value;
    this.label = label;
  }
}

export const SPEED_OPTIONS: SpeedOption[] = [
  new SpeedOption(0.5, '0.5x'),
  new SpeedOption(0.75, '0.75x'),
  new SpeedOption(1.0, '1.0x'),
  new SpeedOption(1.25, '1.25x'),
  new SpeedOption(1.5, '1.5x'),
  new SpeedOption(2.0, '2.0x')
];

export function speedIndexFor(value: number): number {
  for (let i = 0; i < SPEED_OPTIONS.length; i++) {
    if (Math.abs(SPEED_OPTIONS[i].value - value) < 0.001) {
      return i;
    }
  }
  return 2;
}

export function speedLabelFor(value: number): string {
  return SPEED_OPTIONS[speedIndexFor(value)].label;
}

export class LicenseEntry {
  readonly name: string;
  readonly version: string;
  readonly license: string;

  constructor(name: string, version: string, license: string) {
    this.name = name;
    this.version = version;
    this.license = license;
  }
}

/**
 * Summary only. The gate statement in the UI and in docs/native/SBOM-draft.md
 * remains authoritative; this list is not a compliance statement.
 */
export const LICENSE_ENTRIES: LicenseEntry[] = [
  new LicenseEntry('FFmpeg', '9.0.2', 'LGPL-2.1-or-later (dynamic linking)'),
  new LicenseEntry('libsmb2', '7.0.0', 'LGPL-2.1-or-later'),
  new LicenseEntry('libcurl', '8.23.0', 'curl license'),
  new LicenseEntry('OpenSSL', '3.5.9', 'Apache-2.0'),
  new LicenseEntry('zlib', '1.3.1', 'zlib License')
];

export function formatBytes(bytes: number): string {
  if (bytes <= 0) {
    return '0 B';
  }
  if (bytes < 1024) {
    return bytes.toString() + ' B';
  }
  if (bytes < 1024 * 1024) {
    return (bytes / 1024).toFixed(1) + ' KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
  }
  return (bytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB';
}
