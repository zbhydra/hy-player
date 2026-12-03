import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import {
  SubtitlePosition,
  SubtitlePrefKeys,
  SubtitleStyleConfig
} from './SubtitleTypes';

export class SubtitlePrefsState {
  dual: boolean = false;
  primaryOffsetMs: number = 0;
  secondaryOffsetMs: number = 0;
  style: SubtitleStyleConfig = new SubtitleStyleConfig();
  primaryRef: string = '';
  secondaryRef: string = '';
  primaryEncoding: string = 'auto';
  secondaryEncoding: string = 'auto';
}

/**
 * Per-media subtitle memory. Preferences is enough for M1 (offset/style/dual
 * and the last demo/URI reference); the research RDB schema can replace this
 * without changing the parsers.
 */
export class SubtitlePreferences {
  private store: preferences.Preferences | undefined = undefined;

  constructor(context: common.UIAbilityContext) {
    try {
      this.store = preferences.getPreferencesSync(context, { name: 'hy_subtitle_prefs' });
    } catch (err) {
      this.store = undefined;
    }
  }

  load(fileKey: string): SubtitlePrefsState {
    const state: SubtitlePrefsState = new SubtitlePrefsState();
    const prefix: string = SubtitlePreferences.keyPrefix(fileKey);
    const store: preferences.Preferences | undefined = this.store;
    if (store === undefined) {
      return state;
    }
    try {
      state.dual = SubtitlePreferences.readBool(store, prefix + SubtitlePrefKeys.DUAL, false);
      state.primaryOffsetMs = SubtitlePreferences.readNumber(store,
        prefix + SubtitlePrefKeys.PRIMARY_OFFSET, 0);
      state.secondaryOffsetMs = SubtitlePreferences.readNumber(store,
        prefix + SubtitlePrefKeys.SECONDARY_OFFSET, 0);
      state.primaryRef = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.PRIMARY_REF, '');
      state.secondaryRef = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.SECONDARY_REF, '');
      state.primaryEncoding = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.PRIMARY_ENCODING, 'auto');
      state.secondaryEncoding = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.SECONDARY_ENCODING, 'auto');
      state.style.fontScalePct = SubtitlePreferences.readNumber(store,
        prefix + SubtitlePrefKeys.STYLE_FONT, state.style.fontScalePct);
      state.style.outline = SubtitlePreferences.readBool(store,
        prefix + SubtitlePrefKeys.STYLE_OUTLINE, state.style.outline);
      state.style.shadow = SubtitlePreferences.readBool(store,
        prefix + SubtitlePrefKeys.STYLE_SHADOW, state.style.shadow);
      state.style.background = SubtitlePreferences.readBool(store,
        prefix + SubtitlePrefKeys.STYLE_BACKGROUND, state.style.background);
      const color: string = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.STYLE_COLOR, state.style.color);
      if (color.length > 0) {
        state.style.color = color;
      }
      const position: string = SubtitlePreferences.readString(store,
        prefix + SubtitlePrefKeys.STYLE_POSITION, state.style.position);
      if (position === SubtitlePosition.TOP) {
        state.style.position = SubtitlePosition.TOP;
      } else if (position === SubtitlePosition.MIDDLE) {
        state.style.position = SubtitlePosition.MIDDLE;
      } else {
        state.style.position = SubtitlePosition.BOTTOM;
      }
      state.primaryOffsetMs = SubtitlePreferences.clampOffset(state.primaryOffsetMs);
      state.secondaryOffsetMs = SubtitlePreferences.clampOffset(state.secondaryOffsetMs);
    } catch (err) {
      return new SubtitlePrefsState();
    }
    return state;
  }

  save(fileKey: string, state: SubtitlePrefsState): void {
    const store: preferences.Preferences | undefined = this.store;
    if (store === undefined) {
      return;
    }
    const prefix: string = SubtitlePreferences.keyPrefix(fileKey);
    try {
      store.putSync(prefix + SubtitlePrefKeys.DUAL, state.dual);
      store.putSync(prefix + SubtitlePrefKeys.PRIMARY_OFFSET,
        SubtitlePreferences.clampOffset(state.primaryOffsetMs));
      store.putSync(prefix + SubtitlePrefKeys.SECONDARY_OFFSET,
        SubtitlePreferences.clampOffset(state.secondaryOffsetMs));
      store.putSync(prefix + SubtitlePrefKeys.PRIMARY_REF, state.primaryRef);
      store.putSync(prefix + SubtitlePrefKeys.SECONDARY_REF, state.secondaryRef);
      store.putSync(prefix + SubtitlePrefKeys.PRIMARY_ENCODING, state.primaryEncoding);
      store.putSync(prefix + SubtitlePrefKeys.SECONDARY_ENCODING, state.secondaryEncoding);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_FONT, state.style.fontScalePct);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_COLOR, state.style.color);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_OUTLINE, state.style.outline);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_SHADOW, state.style.shadow);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_BACKGROUND, state.style.background);
      store.putSync(prefix + SubtitlePrefKeys.STYLE_POSITION, state.style.position);
      store.flush().catch((): void => {
        // Persistence failure must not block playback; values stay in memory.
      });
    } catch (err) {
      // Keep the in-memory values when the store rejects a write.
    }
  }

  private static readBool(store: preferences.Preferences, key: string,
    fallback: boolean): boolean {
    const value: preferences.ValueType = store.getSync(key, fallback);
    return typeof value === 'boolean' ? value : fallback;
  }

  private static readNumber(store: preferences.Preferences, key: string,
    fallback: number): number {
    const value: preferences.ValueType = store.getSync(key, fallback);
    return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
  }

  private static readString(store: preferences.Preferences, key: string,
    fallback: string): string {
    const value: preferences.ValueType = store.getSync(key, fallback);
    return typeof value === 'string' ? value : fallback;
  }

  private static clampOffset(value: number): number {
    if (!Number.isFinite(value)) {
      return 0;
    }
    return Math.max(-60000, Math.min(60000, Math.round(value)));
  }

  private static keyPrefix(fileKey: string): string {
    let safe: string = fileKey.replace(/[^A-Za-z0-9._-]/g, '_');
    if (safe.length === 0) {
      safe = 'default';
    }
    if (safe.length > 48) {
      safe = safe.substring(0, 40) + '_' + SubtitlePreferences.hash(safe);
    }
    return 's.' + safe + '.';
  }

  private static hash(text: string): string {
    let value: number = 5381;
    for (let i = 0; i < text.length; i++) {
      value = ((value << 5) + value + text.charCodeAt(i)) & 0x7FFFFFFF;
    }
    return value.toString(16);
  }
}
