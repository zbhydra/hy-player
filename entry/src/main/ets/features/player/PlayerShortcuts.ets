import { KeyCode } from '@kit.InputKit';

const SEEK_MS: number = 5000;
const LONG_SEEK_MS: number = 30000;
const REPEAT_INTERVAL_MS: number = 100;

export enum PlayerShortcutKind {
  PLAY_PAUSE,
  SEEK,
  VOLUME,
  MUTE,
  FULLSCREEN,
  BACK,
  FRAME,
  LOCK,
  SPEED
}

export interface PlayerShortcut {
  kind: PlayerShortcutKind;
  value: number;
}

export function playerShortcutForKey(key: number, shift: boolean, videoFocused: boolean,
  joystick: boolean): PlayerShortcut | undefined {
  if (videoFocused && (key === KeyCode.KEYCODE_DPAD_LEFT || key === KeyCode.KEYCODE_DPAD_RIGHT)) {
    const stepMs: number = shift ? LONG_SEEK_MS : SEEK_MS;
    return { kind: PlayerShortcutKind.SEEK, value: key === KeyCode.KEYCODE_DPAD_LEFT ? -stepMs : stepMs };
  }
  if (shift) {
    return undefined;
  }
  if (videoFocused) {
    if (key === KeyCode.KEYCODE_SPACE || key === KeyCode.KEYCODE_BUTTON_A) {
      return { kind: PlayerShortcutKind.PLAY_PAUSE, value: 0 };
    }
    if (!joystick && (key === KeyCode.KEYCODE_DPAD_UP || key === KeyCode.KEYCODE_DPAD_DOWN)) {
      return { kind: PlayerShortcutKind.VOLUME, value: key === KeyCode.KEYCODE_DPAD_UP ? 0.05 : -0.05 };
    }
  }
  switch (key) {
    case KeyCode.KEYCODE_M:
      return { kind: PlayerShortcutKind.MUTE, value: 0 };
    case KeyCode.KEYCODE_F:
      return { kind: PlayerShortcutKind.FULLSCREEN, value: 0 };
    case KeyCode.KEYCODE_ESCAPE:
      return { kind: PlayerShortcutKind.BACK, value: 0 };
    case KeyCode.KEYCODE_COMMA:
      return { kind: PlayerShortcutKind.FRAME, value: -1 };
    case KeyCode.KEYCODE_PERIOD:
      return { kind: PlayerShortcutKind.FRAME, value: 1 };
    case KeyCode.KEYCODE_L:
      return { kind: PlayerShortcutKind.LOCK, value: 0 };
    case KeyCode.KEYCODE_LEFT_BRACKET:
    case KeyCode.KEYCODE_BUTTON_L1:
      return { kind: PlayerShortcutKind.SPEED, value: -1 };
    case KeyCode.KEYCODE_RIGHT_BRACKET:
    case KeyCode.KEYCODE_BUTTON_R1:
      return { kind: PlayerShortcutKind.SPEED, value: 1 };
    default:
      return undefined;
  }
}

export class PlayerShortcutKeys {
  private held: Set<string> = new Set<string>();
  private lastSeekAt: number = Number.NEGATIVE_INFINITY;
  private lastVolumeAt: number = Number.NEGATIVE_INFINITY;

  press(deviceId: number, key: number, kind: PlayerShortcutKind, now: number): boolean {
    const id: string = this.keyId(deviceId, key);
    const first: boolean = !this.held.has(id);
    this.held.add(id);
    if (kind === PlayerShortcutKind.SEEK) {
      if (now - this.lastSeekAt < REPEAT_INTERVAL_MS) {
        return false;
      }
      this.lastSeekAt = now;
      return true;
    }
    if (kind === PlayerShortcutKind.VOLUME) {
      if (now - this.lastVolumeAt < REPEAT_INTERVAL_MS) {
        return false;
      }
      this.lastVolumeAt = now;
      return true;
    }
    return first;
  }

  release(deviceId: number, key: number): boolean {
    return this.held.delete(this.keyId(deviceId, key));
  }

  reset(): void {
    this.held.clear();
    this.lastSeekAt = Number.NEGATIVE_INFINITY;
    this.lastVolumeAt = Number.NEGATIVE_INFINITY;
  }

  private keyId(deviceId: number, key: number): string {
    return `${deviceId}:${key}`;
  }
}
