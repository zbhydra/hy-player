import { common } from '@kit.AbilityKit';
import { BusinessError, systemDateTime } from '@kit.BasicServicesKit';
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

function monotonicNowMs(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false); } catch (_err) { return Date.now(); }
}

export function pinRetryDelayMs(failures: number): number {
  if (!Number.isFinite(failures) || failures < MAX_FAILURES_BEFORE_DELAY) { return 0; }
  const exp: number = Math.min(30, Math.floor(failures - MAX_FAILURES_BEFORE_DELAY));
  return Math.min(MAX_DELAY_MS, BASE_DELAY_MS * Math.pow(2, exp));
}

export enum PinVerifyState { OK = 'ok', WRONG = 'wrong', LOCKED = 'locked', NOT_ENABLED = 'notEnabled', ERROR = 'error' }

export class PinVerifyResult { state: string = PinVerifyState.ERROR; remainingAttempts: number = 0; retryAfterMs: number = 0; }

export class PinSetupResult {
  ok: boolean; error: string;
  constructor(error: string = '') { this.error = error; this.ok = error.length === 0; }
}

class PinCredential {
  version: number = CREDENTIAL_VERSION; enabled: boolean = false; salt: string = ''; verifier: string = '';
  iterations: number = PIN_VERIFIER_ITERATIONS; failCount: number = 0; lockedUntil: number = 0;
}

export class PrivacyLockService {
  private static instanceValue: PrivacyLockService | undefined = undefined;
  static instance(): PrivacyLockService {
    if (PrivacyLockService.instanceValue === undefined) { PrivacyLockService.instanceValue = new PrivacyLockService(); }
    return PrivacyLockService.instanceValue;
  }

  private prefs: preferences.Preferences | undefined = undefined;
  private credential: PinCredential = new PinCredential();
  private savedCredential: string | undefined = undefined;
  private pinTail: Promise<void> = Promise.resolve();
  private foreground: boolean = false;
  private sessionUnlocked: boolean = false;
  private unlockedBeforeBackground: boolean = false;
  private lastBackgroundUptime: number = -1;
  private lockoutUntilUptime: number = 0;
  private lockGeneration: number = 0;

  initSync(context: common.UIAbilityContext): void {
    if (this.prefs !== undefined) { return; }
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      if (prefs.hasSync(CREDENTIAL_KEY)) {
        const raw: string = prefs.getSync(CREDENTIAL_KEY, '') as string;
        const record: PinCredential = JSON.parse(raw) as PinCredential;
        PrivacyLockService.validateCredential(record);
        this.credential = record; this.savedCredential = raw;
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
      const wallRem: number = Math.max(0, Math.min(MAX_DELAY_MS, this.credential.lockedUntil - Date.now()));
      if (wallRem > 0) { this.lockoutUntilUptime = monotonicNowMs() + wallRem; }
      this.prefs = prefs;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'privacy preferences load failed code=%{public}d', (err as BusinessError).code ?? 0);
      this.credential = new PinCredential(); this.credential.enabled = true;
      this.sessionUnlocked = false; this.lockGeneration++;
    }
    this.publishState();
  }

  isEnabled(): boolean { return this.credential.enabled; }
  needsLock(): boolean { return this.credential.enabled && !this.sessionUnlocked; }
  isForeground(): boolean { return this.foreground; }
  foregroundSession(): number { return this.foreground && !this.needsLock() ? this.lockGeneration : -1; }

  lockoutRemainingMs(): number {
    return Math.max(Math.max(0, this.lockoutUntilUptime - monotonicNowMs()),
      Math.max(0, Math.min(MAX_DELAY_MS, this.credential.lockedUntil - Date.now())));
  }

  static isValidPin(pin: string): boolean {
    if (pin.length < PIN_MIN || pin.length > PIN_MAX) { return false; }
    for (let i = 0; i < pin.length; i++) {
      const c: number = pin.charCodeAt(i);
      if (c < 0x30 || c > 0x39) { return false; }
    }
    return true;
  }

  static async fillPinVerifier(pin: string, salt: Uint8Array, verifier: Uint8Array): Promise<void> {
    const randomSalt: Uint8Array = PrivacyLockService.randomBytes(PIN_SALT_BYTES);
    try {
      if (randomSalt.length !== PIN_SALT_BYTES) { throw new Error('Invalid PIN salt size'); }
      salt.set(randomSalt);
    } finally { randomSalt.fill(0); }
    const derived: Uint8Array = await PrivacyLockService.derive(pin, salt, PIN_VERIFIER_ITERATIONS);
    try {
      if (derived.length !== PIN_VERIFIER_BYTES) { throw new Error('Invalid PIN verifier size'); }
      verifier.set(derived);
    } finally { derived.fill(0); }
  }

  setPin(pin: string): Promise<PinSetupResult> { return this.configurePin('', pin, false); }
  changePin(oldPin: string, newPin: string): Promise<PinSetupResult> { return this.configurePin(oldPin, newPin, false); }
  disable(pin: string): Promise<PinSetupResult> { return this.configurePin(pin, '', true); }

  private configurePin(oldPin: string, newPin: string, disable: boolean): Promise<PinSetupResult> {
    const gen: number = this.lockGeneration;
    return this.serialize<PinSetupResult>(async (): Promise<PinSetupResult> => {
      if (!this.isCurrent(gen) || this.needsLock()) { return new PinSetupResult('pin_interrupted'); }
      if (!disable && !PrivacyLockService.isValidPin(newPin)) { return new PinSetupResult('pin_invalid'); }
      try {
        if (this.credential.enabled || oldPin.length > 0 || disable) {
          const checked: PinVerifyResult = await this.checkPin(oldPin, gen);
          if (checked.state !== PinVerifyState.OK) {
            return new PinSetupResult(!this.isCurrent(gen) ? 'pin_interrupted' :
              ((checked.state === PinVerifyState.LOCKED || checked.retryAfterMs > 0) ? 'pin_locked' :
                (checked.state === PinVerifyState.WRONG ? 'pin_wrong' : 'pin_crypto')));
          }
        }
        const next: PinCredential = new PinCredential();
        if (!disable) {
          const salt: Uint8Array = PrivacyLockService.randomBytes(PIN_SALT_BYTES);
          let verifier: Uint8Array | undefined = undefined;
          try {
            verifier = await PrivacyLockService.derive(newPin, salt, next.iterations);
            const b64: util.Base64Helper = new util.Base64Helper();
            next.enabled = true; next.salt = b64.encodeToStringSync(salt); next.verifier = b64.encodeToStringSync(verifier);
          } finally { salt.fill(0); verifier?.fill(0); }
        }
        if (!this.isCurrent(gen)) { return new PinSetupResult('pin_interrupted'); }
        if (!(await this.persist(next))) { return new PinSetupResult('pin_save'); }
        this.credential = next; this.lockoutUntilUptime = 0;
        this.sessionUnlocked = next.enabled && this.isCurrent(gen);
        this.unlockedBeforeBackground = false;
        this.publishState();
        return new PinSetupResult();
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'pin setup failed code=%{public}d', (err as BusinessError).code ?? 0);
        return new PinSetupResult('pin_crypto');
      }
    });
  }

  verifyPin(pin: string): Promise<PinVerifyResult> {
    const gen: number = this.lockGeneration;
    return this.serialize<PinVerifyResult>(async (): Promise<PinVerifyResult> => {
      try {
        const result: PinVerifyResult = await this.checkPin(pin, gen);
        if (result.state !== PinVerifyState.OK) { return result; }
        const next: PinCredential = this.copyCredential();
        next.failCount = 0; next.lockedUntil = 0;
        if (this.savedCredential === undefined || this.credential.failCount !== 0 || this.credential.lockedUntil !== 0) {
          if (!(await this.persist(next))) { return new PinVerifyResult(); }
          this.credential = next;
        }
        this.lockoutUntilUptime = 0;
        if (!this.isCurrent(gen)) { return new PinVerifyResult(); }
        this.sessionUnlocked = true; this.publishState();
        result.remainingAttempts = MAX_FAILURES_BEFORE_DELAY;
        return result;
      } catch (err) {
        hilog.error(DOMAIN, TAG, 'pin verify failed code=%{public}d', (err as BusinessError).code ?? 0);
        return new PinVerifyResult();
      }
    });
  }

  private async checkPin(pin: string, gen: number): Promise<PinVerifyResult> {
    const result: PinVerifyResult = new PinVerifyResult();
    if (!this.isCurrent(gen)) { return result; }
    const cur: PinCredential = this.credential;
    if (!cur.enabled) { result.state = PinVerifyState.NOT_ENABLED; return result; }
    const remaining: number = this.lockoutRemainingMs();
    if (remaining > 0) { result.state = PinVerifyState.LOCKED; result.retryAfterMs = remaining; return result; }
    if (cur.salt.length === 0 || cur.verifier.length === 0) { return result; }
    if (PrivacyLockService.isValidPin(pin)) {
      const b64: util.Base64Helper = new util.Base64Helper();
      const salt: Uint8Array = b64.decodeSync(cur.salt);
      const expected: Uint8Array = b64.decodeSync(cur.verifier);
      let matches: boolean | undefined = undefined;
      try {
        if (salt.length !== PIN_SALT_BYTES || expected.length !== PIN_VERIFIER_BYTES) { return result; }
        matches = await PrivacyLockService.matchesPinVerifier(pin, salt, expected, cur.iterations);
      } finally { salt.fill(0); expected.fill(0); }
      if (!this.isCurrent(gen) || matches === undefined) { return result; }
      if (matches) { result.state = PinVerifyState.OK; return result; }
    }
    const next: PinCredential = this.copyCredential();
    next.failCount++;
    const delay: number = pinRetryDelayMs(next.failCount);
    if (delay > 0) { next.lockedUntil = Date.now() + delay; this.lockoutUntilUptime = monotonicNowMs() + delay; }
    this.credential = next;
    await this.persist(next);
    if (!this.isCurrent(gen)) { return result; }
    result.state = PinVerifyState.WRONG;
    result.remainingAttempts = Math.max(0, MAX_FAILURES_BEFORE_DELAY - this.credential.failCount);
    result.retryAfterMs = this.lockoutRemainingMs();
    return result;
  }

  onBackground(): void {
    if (!this.foreground) { return; }
    this.foreground = false; this.lockGeneration++;
    this.lastBackgroundUptime = monotonicNowMs();
    this.unlockedBeforeBackground = this.sessionUnlocked;
    this.sessionUnlocked = false;
    this.publishState();
  }

  onForeground(): void {
    if (this.foreground) { return; }
    this.foreground = true;
    const elapsed: number = this.lastBackgroundUptime >= 0 ? (monotonicNowMs() - this.lastBackgroundUptime) : -1;
    if (this.credential.enabled && this.unlockedBeforeBackground && elapsed >= 0 && elapsed < BACKGROUND_GRACE_MS) {
      this.sessionUnlocked = true;
    }
    this.unlockedBeforeBackground = false;
    this.publishState();
  }

  lockNow(): void {
    if (!this.credential.enabled) { return; }
    this.lockGeneration++; this.unlockedBeforeBackground = false; this.sessionUnlocked = false; this.publishState();
  }

  private isCurrent(gen: number): boolean { return this.foreground && this.lockGeneration === gen; }

  private copyCredential(): PinCredential {
    const n: PinCredential = new PinCredential();
    n.enabled = this.credential.enabled; n.salt = this.credential.salt; n.verifier = this.credential.verifier;
    n.iterations = this.credential.iterations; n.failCount = this.credential.failCount; n.lockedUntil = this.credential.lockedUntil;
    return n;
  }

  private publishState(): void {
    const locked: boolean = this.needsLock();
    PrivacyWindow.setLockState(this.credential.enabled, locked);
    try { AppStorage.setOrCreate(LOCKED_KEY, locked); AppStorage.setOrCreate(ENABLED_KEY, this.credential.enabled); } catch (_err) {}
  }

  private serialize<T>(op: () => Promise<T>): Promise<T> {
    const res: Promise<T> = this.pinTail.then(op);
    this.pinTail = res.then((): void => {}, (): void => {});
    return res;
  }

  private async persist(record: PinCredential): Promise<boolean> {
    const prefs: preferences.Preferences | undefined = this.prefs;
    if (prefs === undefined) { return false; }
    const raw: string = JSON.stringify(record);
    try {
      prefs.putSync(CREDENTIAL_KEY, raw); await prefs.flush();
      this.savedCredential = raw; return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'privacy credential save failed code=%{public}d', (err as BusinessError).code ?? 0);
      try {
        if (this.savedCredential === undefined) { prefs.deleteSync(CREDENTIAL_KEY); }
        else { prefs.putSync(CREDENTIAL_KEY, this.savedCredential); }
        await prefs.flush();
      } catch (_rb) {}
      return false;
    }
  }

  private static validateCredential(r: PinCredential): void {
    if (r === null || r.version !== CREDENTIAL_VERSION || typeof r.enabled !== 'boolean' ||
      typeof r.salt !== 'string' || typeof r.verifier !== 'string' ||
      !Number.isInteger(r.iterations) || r.iterations < PIN_VERIFIER_ITERATIONS || r.iterations > 1000000 ||
      !Number.isSafeInteger(r.failCount) || r.failCount < 0 ||
      !Number.isSafeInteger(r.lockedUntil) || r.lockedUntil < 0) {
      throw new Error('Invalid PIN credential');
    }
  }

  private static randomBytes(length: number): Uint8Array {
    return cryptoFramework.createRandom().generateRandomSync(length).data;
  }

  static async matchesPinVerifier(pin: string, salt: Uint8Array, expected: Uint8Array, iterations: number): Promise<boolean | undefined> {
    if (!Number.isInteger(iterations) || iterations < PIN_VERIFIER_ITERATIONS) { return undefined; }
    const actual: Uint8Array = await PrivacyLockService.derive(pin, salt, iterations);
    if (!(actual instanceof Uint8Array)) { return undefined; }
    try {
      return actual.length === PIN_VERIFIER_BYTES ? PrivacyLockService.constantTimeEqual(actual, expected) : undefined;
    } finally { actual.fill(0); }
  }

  private static async derive(pin: string, salt: Uint8Array, iterations: number): Promise<Uint8Array> {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2', password: pin, salt: salt, iterations: iterations, keySize: PIN_VERIFIER_BYTES
    };
    return (await kdf.generateSecret(spec)).data;
  }

  private static constantTimeEqual(left: Uint8Array, right: Uint8Array): boolean {
    if (left.length !== right.length) { return false; }
    let diff: number = 0;
    for (let i = 0; i < left.length; i++) { diff |= left[i] ^ right[i]; }
    return diff === 0;
  }
}
