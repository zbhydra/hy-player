import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { PIN_SALT_BYTES, PIN_VERIFIER_BYTES, PIN_VERIFIER_ITERATIONS, PrivacyLockService } from './PrivacyLockService';

const LABEL: string = 'hyplayer-playlist-lock-v1';
const PIN_FORMAT_VERSION: number = 1;
const PIN_SALT_OFFSET: number = 5;

export enum PlaylistVerifierResult {
  PRESENT = 'present',
  ABSENT = 'absent',
  CONFLICT = 'conflict',
  DENIED = 'denied',
  PIN_MISMATCH = 'pin_mismatch',
  REJECTED = 'rejected',
  UNKNOWN = 'unknown'
}

export class PlaylistVerifierKey {
  readonly playlistId: string;
  readonly alias: string;
  readonly enableOperation: string;

  constructor(playlistId: string, alias: string, enableOperation: string) {
    this.playlistId = playlistId;
    this.alias = alias;
    this.enableOperation = enableOperation;
  }
}

function bytes(value: string): Uint8Array {
  return new util.TextEncoder().encodeInto(value);
}

function equals(value: asset.Value | undefined, expected: Uint8Array): boolean {
  if (!(value instanceof Uint8Array) || value.length !== expected.length) {
    return false;
  }
  let difference: number = 0;
  for (let i: number = 0; i < value.length; i++) {
    difference |= value[i] ^ expected[i];
  }
  return difference === 0;
}

function selector(key: PlaylistVerifierKey, exact: boolean): asset.AssetMap {
  const fields: asset.AssetMap = new Map<asset.Tag, asset.Value>();
  fields.set(asset.Tag.ALIAS, bytes(key.alias));
  if (exact) {
    fields.set(asset.Tag.DATA_LABEL_CRITICAL_1, bytes(LABEL));
    fields.set(asset.Tag.DATA_LABEL_CRITICAL_2, bytes(key.playlistId));
    fields.set(asset.Tag.DATA_LABEL_CRITICAL_3, bytes(key.enableOperation));
  }
  return fields;
}

function owns(record: asset.AssetMap, key: PlaylistVerifierKey): boolean {
  return equals(record.get(asset.Tag.ALIAS), bytes(key.alias)) &&
    equals(record.get(asset.Tag.DATA_LABEL_CRITICAL_1), bytes(LABEL)) &&
    equals(record.get(asset.Tag.DATA_LABEL_CRITICAL_2), bytes(key.playlistId)) &&
    equals(record.get(asset.Tag.DATA_LABEL_CRITICAL_3), bytes(key.enableOperation));
}

function failure(code: number): PlaylistVerifierResult {
  return code === asset.ErrorCode.PERMISSION_DENIED || code === asset.ErrorCode.INVALID_ARGUMENT ||
    code === asset.ErrorCode.UNSUPPORTED ? PlaylistVerifierResult.REJECTED : PlaylistVerifierResult.UNKNOWN;
}

export class PlaylistVerifierStore {
  async createPinMaterial(pin: string): Promise<Uint8Array | undefined> {
    const verifierOffset: number = PIN_SALT_OFFSET + PIN_SALT_BYTES;
    const material: Uint8Array = new Uint8Array(verifierOffset + PIN_VERIFIER_BYTES);
    material[0] = PIN_FORMAT_VERSION;
    const header: DataView = new DataView(material.buffer, material.byteOffset, PIN_SALT_OFFSET);
    header.setUint32(1, PIN_VERIFIER_ITERATIONS, false);
    try {
      await PrivacyLockService.fillPinVerifier(pin, material.subarray(PIN_SALT_OFFSET, verifierOffset),
        material.subarray(verifierOffset));
      return material;
    } catch (_err) {
      material.fill(0);
      return undefined;
    }
  }

  async inspect(key: PlaylistVerifierKey): Promise<PlaylistVerifierResult> {
    const query: asset.AssetMap = selector(key, false);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
    try {
      const records: asset.AssetMap[] = await asset.query(query);
      if (records.length === 0) {
        return PlaylistVerifierResult.ABSENT;
      }
      return records.length === 1 && owns(records[0], key) ?
        PlaylistVerifierResult.PRESENT : PlaylistVerifierResult.CONFLICT;
    } catch (err) {
      const code: number = (err as BusinessError).code;
      return code === asset.ErrorCode.NOT_FOUND ? PlaylistVerifierResult.ABSENT : failure(code);
    }
  }

  async write(key: PlaylistVerifierKey, verifier: Uint8Array, confirmed: () => boolean):
    Promise<PlaylistVerifierResult> {
    const fields: asset.AssetMap = selector(key, true);
    fields.set(asset.Tag.SECRET, verifier);
    fields.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    fields.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    fields.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.THROW_ERROR);
    try {
      await asset.add(fields);
      return PlaylistVerifierResult.PRESENT;
    } catch (err) {
      const code: number = (err as BusinessError).code;
      if (code !== asset.ErrorCode.DUPLICATED) {
        return failure(code);
      }
      return this.confirmExisting(key, verifier, confirmed);
    }
  }

  async confirmExisting(key: PlaylistVerifierKey, verifier: Uint8Array, confirmed: () => boolean):
    Promise<PlaylistVerifierResult> {
    return this.withOwnedVerifier(key, confirmed, (secret: Uint8Array): Promise<PlaylistVerifierResult> =>
      Promise.resolve(equals(secret, verifier) ? PlaylistVerifierResult.PRESENT : PlaylistVerifierResult.CONFLICT));
  }

  verifyPin(key: PlaylistVerifierKey, pin: string, confirmed: () => boolean): Promise<PlaylistVerifierResult> {
    return this.withOwnedVerifier(key, confirmed, async (secret: Uint8Array): Promise<PlaylistVerifierResult> => {
      const verifierOffset: number = PIN_SALT_OFFSET + PIN_SALT_BYTES;
      if (secret.length !== verifierOffset + PIN_VERIFIER_BYTES || secret[0] !== PIN_FORMAT_VERSION) {
        return PlaylistVerifierResult.REJECTED;
      }
      const header: DataView = new DataView(secret.buffer, secret.byteOffset, PIN_SALT_OFFSET);
      const iterations: number = header.getUint32(1, false);
      if (iterations !== PIN_VERIFIER_ITERATIONS) {
        return PlaylistVerifierResult.REJECTED;
      }
      const matches: boolean | undefined = await PrivacyLockService.matchesPinVerifier(pin,
        secret.subarray(PIN_SALT_OFFSET, verifierOffset), secret.subarray(verifierOffset), iterations);
      if (matches === undefined) {
        return PlaylistVerifierResult.REJECTED;
      }
      return matches ? PlaylistVerifierResult.PRESENT : PlaylistVerifierResult.PIN_MISMATCH;
    });
  }

  private async withOwnedVerifier(key: PlaylistVerifierKey, confirmed: () => boolean,
    check: (secret: Uint8Array) => Promise<PlaylistVerifierResult>): Promise<PlaylistVerifierResult> {
    const attributes: PlaylistVerifierResult = await this.inspect(key);
    if (attributes !== PlaylistVerifierResult.PRESENT) {
      return attributes;
    }
    const query: asset.AssetMap = selector(key, true);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      if (!confirmed()) {
        return PlaylistVerifierResult.DENIED;
      }
      const records: asset.AssetMap[] = await asset.query(query);
      if (!confirmed()) {
        return PlaylistVerifierResult.DENIED;
      }
      if (records.length !== 1 || !owns(records[0], key)) {
        return PlaylistVerifierResult.CONFLICT;
      }
      const secret: asset.Value | undefined = records[0].get(asset.Tag.SECRET);
      if (!(secret instanceof Uint8Array)) {
        return PlaylistVerifierResult.CONFLICT;
      }
      const checked: PlaylistVerifierResult = await check(secret);
      return confirmed() ? checked : PlaylistVerifierResult.DENIED;
    } catch (err) {
      const code: number = (err as BusinessError).code;
      return code === asset.ErrorCode.NOT_FOUND ? PlaylistVerifierResult.UNKNOWN : failure(code);
    }
  }

  async remove(key: PlaylistVerifierKey): Promise<PlaylistVerifierResult> {
    const attributes: PlaylistVerifierResult = await this.inspect(key);
    if (attributes !== PlaylistVerifierResult.PRESENT) {
      return attributes;
    }
    try {
      await asset.remove(selector(key, false));
      return PlaylistVerifierResult.ABSENT;
    } catch (err) {
      const code: number = (err as BusinessError).code;
      if (code !== asset.ErrorCode.NOT_FOUND) {
        return failure(code);
      }
      const checked: PlaylistVerifierResult = await this.inspect(key);
      return checked === PlaylistVerifierResult.PRESENT ? PlaylistVerifierResult.UNKNOWN : checked;
    }
  }
}
