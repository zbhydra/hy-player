import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyWindow } from './PrivacyWindow';

const DOMAIN: number = 0x0000;
const TAG: string = 'PrivacyLock';
const PREFS_NAME: string = 'hyplayer_privacy';
const CREDENTIAL_KEY: string = 'lock.credential';
const CREDENTIAL_VERSION: number = 1;
const PIN_MIN: number = 4;
const PIN_MAX: number = 6;
export const PIN_SALT_BYTES: number = 16;
export const PIN_VERIFIER_BYTES: number = 32;
export const PIN_VERIFIER_ITERATIONS: number = 210000;
const MAX_FAILURES_BEFORE_DELAY: number = 5;
const BASE_DELAY_MS: number = 30000;
const MAX_DELAY_MS: number = 15 * 60 * 1000;
const BACKGROUND_GRACE_MS: number = 30000;
const LOCKED_KEY: string = 'privacy.locked';
const ENABLED_KEY: string = 'privacy.enabled';

export function pinRetryDelayMs(failures: number): number {
  if (failures < MAX_FAILURES_BEFORE_DELAY) {
    return 0;
  }
  return Math.min(MAX_DELAY_MS, BASE_DELAY_MS * Math.pow(2, failures - MAX_FAILURES_BEFORE_DELAY));
}

export enum PinVerifyState {
  OK = 'ok',
  WRONG = 'wrong',
  LOCKED = 'locked',
  NOT_ENABLED = 'notEnabled',
  ERROR = 'error'
}

export class PinVerifyResult {
  state: string = PinVerifyState.ERROR;
  remainingAttempts: number = 0;
  retryAfterMs: number = 0;
}

export class PinSetupResult {
  ok: boolean = false;
  error: string = '';

  constructor(error: string = '') {
    this.error = error;
    this.ok = error.length === 0;
  }
}

class PinCredential {
  version: number = CREDENTIAL_VERSION;
  enabled: boolean = false;
  salt: string = '';
  verifier: string = '';
  iterations: number = PIN_VERIFIER_ITERATIONS;
  failCount: number = 0;
  lockedUntil: number = 0;
}

/** Persists the PIN verifier and lockout state together in app-private preferences. */
export class PrivacyLockService {
  private static instanceValue: PrivacyLockService | undefined = undefined;

  static instance(): PrivacyLockService {
    if (PrivacyLockService.instanceValue === undefined) {
      PrivacyLockService.instanceValue = new PrivacyLockService();
    }
    return PrivacyLockService.instanceValue;
  }

  private prefs: preferences.Preferences | undefined = undefined;
  private credential: PinCredential = new PinCredential();
  private savedCredential: string | undefined = undefined;
  private pinTail: Promise<void> = Promise.resolve();
  private foreground: boolean = false;
  private sessionUnlocked: boolean = false;
  private unlockedBeforeBackground: boolean = false;
  private lastBackgroundAt: number = 0;
  private lockGeneration: number = 0;

  initSync(context: common.UIAbilityContext): void {
    if (this.prefs !== undefined) {
      return;
    }
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, options);
      if (prefs.hasSync(CREDENTIAL_KEY)) {
        const raw: string = prefs.getSync(CREDENTIAL_KEY, '') as string;
        const record: PinCredential = JSON.parse(raw) as PinCredential;
        PrivacyLockService.validateCredential(record);
        this.credential = record;
        this.savedCredential = raw;
      } else {
        const legacy: PinCredential = new PinCredential();
        legacy.enabled = prefs.getSync('lock.enabled', false) as boolean;
        legacy.salt = prefs.getSync('lock.salt', '') as string;
        legacy.verifier = prefs.getSync('lock.verifier', '') as string;
        legacy.iterations = prefs.getSync('lock.iterations', PIN_VERIFIER_ITERATIONS) as number;
        legacy.failCount = prefs.getSync('lock.failCount', 0) as number;
        legacy.lockedUntil = prefs.getSync('lock.lockedUntil', 0) as number;
        PrivacyLockService.validateCredential(legacy);
        this.credential = legacy;
      }
      this.prefs = prefs;
      hilog.info(DOMAIN, TAG, 'lock loaded enabled=%{public}s failCount=%{public}d',
        this.credential.enabled ? 'true' : 'false', this.credential.failCount);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'privacy preferences load failed code=%{public}d', e.code ?? 0);
      this.credential = new PinCredential();
      this.credential.enabled = true;
      this.sessionUnlocked = false;
      this.lockGeneration++;
    }
    this.publishState();
  }

  isEnabled(): boolean {
    return this.credential.enabled;
  }

  needsLock(): boolean {
    return this.credential.enabled && !this.sessionUnlocked;
  }

  isForeground(): boolean {
    return this.foreground;
  }

  foregroundSession(): number {
    return this.foreground && !this.needsLock() ? this.lockGeneration : -1;
  }

  lockoutRemainingMs(): number {
    return Math.max(0, this.credential.lockedUntil - Date.now());
  }

  static isValidPin(pin: string): boolean {
    if (pin.length < PIN_MIN || pin.length > PIN_MAX) {
      return false;
    }
    for (let i = 0; i < pin.length; i++) {
      const code: number = pin.charCodeAt(i);
      if (code < 0x30 || code > 0x39) {
        return false;
      }
    }
    return true;
  }

  /** Fills the caller's buffers using the shared PIN algorithm. */
  static async fillPinVerifier(pin: string, salt: Uint8Array, verifier: Uint8Array): Promise<void> {
    const randomSalt: Uint8Array = PrivacyLockService.randomBytes(PIN_SALT_BYTES);
    try {
      if (randomSalt.length !== PIN_SALT_BYTES) {
        throw new Error('Invalid PIN salt size');
      }
      salt.set(randomSalt);
    } finally {
      randomSalt.fill(0);
    }
    const derived: Uint8Array = await PrivacyLockService.derive(pin, salt, PIN_VERIFIER_ITERATIONS);
    try {
      if (derived.length !== PIN_VERIFIER_BYTES) {
        throw new Error('Invalid PIN verifier size');
      }
      verifier.set(derived);
    } finally {
      derived.fill(0);
    }
  }

  setPin(pin: string): Promise<PinSetupResult> {
    return this.configurePin('', pin, false);
  }

  changePin(oldPin: string, newPin: string): Promise<PinSetupResult> {
    return this.configurePin(oldPin, newPin, false);
  }

  disable(pin: string): Promise<PinSetupResult> {
    return this.configurePin(pin, '', true);
  }

  private configurePin(oldPin: string, newPin: string, disable: boolean): Promise<PinSetupResult> {
    const generation: number = this.lockGeneration;
    return this.serialize<PinSetupResult>(async (): Promise<PinSetupResult> => {
      if (!this.isCurrent(generation) || this.needsLock()) {
        return new PinSetupResult('pin_interrupted');
      }
      if (!disable && !PrivacyLockService.isValidPin(newPin)) {
        return new PinSetupResult('pin_invalid');
      }
      try {
        if (this.credential.enabled || oldPin.length > 0 || disable) {
          const checked: PinVerifyResult = await this.checkPin(oldPin, generation);
          if (checked.state !== PinVerifyState.OK) {
            return new PinSetupResult(this.setupError(checked, generation));
          }
        }
        const next: PinCredential = new PinCredential();
        if (!disable) {
          const salt: Uint8Array = PrivacyLockService.randomBytes(PIN_SALT_BYTES);
          const verifier: Uint8Array = await PrivacyLockService.derive(newPin, salt, next.iterations);
          const base64: util.Base64Helper = new util.Base64Helper();
          next.enabled = true;
          next.salt = base64.encodeToStringSync(salt);
          next.verifier = base64.encodeToStringSync(verifier);
        }
        if (!this.isCurrent(generation)) {
          return new PinSetupResult('pin_interrupted');
        }
        if (!(await this.persist(next))) {
          return new PinSetupResult('pin_save');
        }

        this.credential = next;
        this.sessionUnlocked = next.enabled && this.isCurrent(generation);
        this.unlockedBeforeBackground = false;
        this.publishState();
        hilog.info(DOMAIN, TAG, 'pin configuration saved enabled=%{public}s', next.enabled ? 'true' : 'false');
        return new PinSetupResult();
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.error(DOMAIN, TAG, 'pin setup failed code=%{public}d', e.code ?? 0);
        return new PinSetupResult('pin_crypto');
      }
    });
  }

  verifyPin(pin: string): Promise<PinVerifyResult> {
    const generation: number = this.lockGeneration;
    return this.serialize<PinVerifyResult>(async (): Promise<PinVerifyResult> => {
      try {
        const result: PinVerifyResult = await this.checkPin(pin, generation);
        if (result.state !== PinVerifyState.OK) {
          return result;
        }
        const next: PinCredential = this.copyCredential();
        next.failCount = 0;
        next.lockedUntil = 0;
        if (this.savedCredential === undefined || this.credential.failCount !== 0 ||
          this.credential.lockedUntil !== 0) {
          if (!(await this.persist(next))) {
            return new PinVerifyResult();
          }
          this.credential = next;
        }
        if (!this.isCurrent(generation)) {
          return new PinVerifyResult();
        }
        this.sessionUnlocked = true;
        this.publishState();
        result.remainingAttempts = MAX_FAILURES_BEFORE_DELAY;
        hilog.info(DOMAIN, TAG, 'pin verified');
        return result;
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.error(DOMAIN, TAG, 'pin verify failed code=%{public}d', e.code ?? 0);
        return new PinVerifyResult();
      }
    });
  }

  /** Checks the credential without opening or changing the foreground session. */
  private async checkPin(pin: string, generation: number): Promise<PinVerifyResult> {
    const result: PinVerifyResult = new PinVerifyResult();
    if (!this.isCurrent(generation)) {
      return result;
    }
    const current: PinCredential = this.credential;
    if (!current.enabled) {
      result.state = PinVerifyState.NOT_ENABLED;
      return result;
    }
    const remaining: number = this.lockoutRemainingMs();
    if (remaining > 0) {
      result.state = PinVerifyState.LOCKED;
      result.retryAfterMs = remaining;
      return result;
    }
    if (current.salt.length === 0 || current.verifier.length === 0) {
      hilog.error(DOMAIN, TAG, 'pin verify unavailable: verifier missing');
      return result;
    }
    if (PrivacyLockService.isValidPin(pin)) {
      const base64: util.Base64Helper = new util.Base64Helper();
      const salt: Uint8Array = base64.decodeSync(current.salt);
      const expected: Uint8Array = base64.decodeSync(current.verifier);
      if (salt.length !== PIN_SALT_BYTES || expected.length !== PIN_VERIFIER_BYTES) {
        return result;
      }
      const matches: boolean | undefined = await PrivacyLockService.matchesPinVerifier(pin, salt, expected, current.iterations);
      if (!this.isCurrent(generation)) {
        return result;
      }
      if (matches === true) {
        result.state = PinVerifyState.OK;
        return result;
      }
    }
    await this.recordFailure();
    if (!this.isCurrent(generation)) {
      return result;
    }
    result.state = PinVerifyState.WRONG;
    result.remainingAttempts = Math.max(0, MAX_FAILURES_BEFORE_DELAY - this.credential.failCount);
    result.retryAfterMs = this.lockoutRemainingMs();
    return result;
  }

  private setupError(result: PinVerifyResult, generation: number): string {
    if (!this.isCurrent(generation)) {
      return 'pin_interrupted';
    }
    if (result.state === PinVerifyState.LOCKED || result.retryAfterMs > 0) {
      return 'pin_locked';
    }
    return result.state === PinVerifyState.WRONG ? 'pin_wrong' : 'pin_crypto';
  }

  onBackground(): void {
    if (!this.foreground) {
      return;
    }
    this.foreground = false;
    this.lockGeneration++;
    this.lastBackgroundAt = Date.now();
    this.unlockedBeforeBackground = this.sessionUnlocked;
    this.sessionUnlocked = false;
    this.publishState();
  }

  onForeground(): void {
    if (this.foreground) {
      return;
    }
    this.foreground = true;
    const elapsed: number = Date.now() - this.lastBackgroundAt;
    if (this.credential.enabled && this.unlockedBeforeBackground &&
      this.lastBackgroundAt > 0 && elapsed >= 0 && elapsed < BACKGROUND_GRACE_MS) {
      this.sessionUnlocked = true;
      hilog.info(DOMAIN, TAG, 'foreground within grace, session kept');
    }
    this.unlockedBeforeBackground = false;
    this.publishState();
  }

  lockNow(): void {
    if (!this.credential.enabled) {
      return;
    }
    this.lockGeneration++;
    this.unlockedBeforeBackground = false;
    this.sessionUnlocked = false;
    this.publishState();
  }

  private isCurrent(generation: number): boolean {
    return this.foreground && this.lockGeneration === generation;
  }

  private async recordFailure(): Promise<void> {
    const next: PinCredential = this.copyCredential();
    next.failCount++;
    const delay: number = pinRetryDelayMs(next.failCount);
    if (delay > 0) {
      next.lockedUntil = Date.now() + delay;
      hilog.info(DOMAIN, TAG, 'pin delay armed failCount=%{public}d delayMs=%{public}d', next.failCount, delay);
    }
    this.credential = next;
    await this.persist(next);
  }

  private copyCredential(): PinCredential {
    const next: PinCredential = new PinCredential();
    next.enabled = this.credential.enabled;
    next.salt = this.credential.salt;
    next.verifier = this.credential.verifier;
    next.iterations = this.credential.iterations;
    next.failCount = this.credential.failCount;
    next.lockedUntil = this.credential.lockedUntil;
    return next;
  }

  private publishState(): void {
    const locked: boolean = this.needsLock();
    PrivacyWindow.setLockState(this.credential.enabled, locked);
    try {
      AppStorage.setOrCreate(LOCKED_KEY, locked);
      AppStorage.setOrCreate(ENABLED_KEY, this.credential.enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'privacy AppStorage publish failed');
    }
  }

  private serialize<T>(operation: () => Promise<T>): Promise<T> {
    const result: Promise<T> = this.pinTail.then(operation);
    this.pinTail = result.then((): void => {}, (): void => {});
    return result;
  }

  private async persist(record: PinCredential): Promise<boolean> {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (prefs === undefined) {
      return false;
    }
    const raw: string = JSON.stringify(record);
    try {
      prefs.putSync(CREDENTIAL_KEY, raw);
      await prefs.flush();
      this.savedCredential = raw;
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'privacy credential save failed code=%{public}d', e.code ?? 0);
      try {
        if (this.savedCredential === undefined) {
          prefs.deleteSync(CREDENTIAL_KEY);
        } else {
          prefs.putSync(CREDENTIAL_KEY, this.savedCredential);
        }
        await prefs.flush();
      } catch (rollbackErr) {
        const rollback: BusinessError = rollbackErr as BusinessError;
        hilog.error(DOMAIN, TAG, 'privacy credential rollback failed code=%{public}d', rollback.code ?? 0);
      }
      return false;
    }
  }

  private static validateCredential(record: PinCredential): void {
    if (record === null || record.version !== CREDENTIAL_VERSION || typeof record.enabled !== 'boolean' ||
      typeof record.salt !== 'string' || typeof record.verifier !== 'string' ||
      !Number.isInteger(record.iterations) || record.iterations < 1 || record.iterations > 1000000 ||
      !Number.isSafeInteger(record.failCount) || record.failCount < 0 ||
      !Number.isSafeInteger(record.lockedUntil) || record.lockedUntil < 0) {
      throw new Error('Invalid PIN credential');
    }
  }

  private static randomBytes(length: number): Uint8Array {
    const blob: cryptoFramework.DataBlob = cryptoFramework.createRandom().generateRandomSync(length);
    return blob.data;
  }

  /** Compares PIN material without reading or changing either lock scope. */
  static async matchesPinVerifier(pin: string, salt: Uint8Array, expected: Uint8Array, iterations: number):
    Promise<boolean | undefined> {
    const actual: Uint8Array = await PrivacyLockService.derive(pin, salt, iterations);
    if (!(actual instanceof Uint8Array)) {
      return undefined;
    }
    try {
      return actual.length === PIN_VERIFIER_BYTES ? PrivacyLockService.constantTimeEqual(actual, expected) : undefined;
    } finally {
      actual.fill(0);
    }
  }

  private static async derive(pin: string, salt: Uint8Array, iterations: number): Promise<Uint8Array> {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: pin,
      salt: salt,
      iterations: iterations,
      keySize: PIN_VERIFIER_BYTES
    };
    const derived: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
    return derived.data;
  }

  private static constantTimeEqual(left: Uint8Array, right: Uint8Array): boolean {
    if (left.length !== right.length) {
      return false;
    }
    let diff: number = 0;
    for (let i = 0; i < left.length; i++) {
      diff |= left[i] ^ right[i];
    }
    return diff === 0;
  }
}
