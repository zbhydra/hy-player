import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';

const DOMAIN: number = 0x0000;
const TAG: string = 'MediaFingerprint';

function fnvFingerprint(input: string): string {
  let hashA: number = 0x811c9dc5;
  let hashB: number = 0x01000193;
  for (let i = 0; i < input.length; i++) {
    const code: number = input.charCodeAt(i);
    hashA = Math.imul(hashA ^ code, 0x01000193);
    hashB = Math.imul(hashB ^ code, 0x85ebca6b);
  }
  const left: string = (hashA >>> 0).toString(16);
  const right: string = (hashB >>> 0).toString(16);
  return 'fnv-' + left + right;
}

/**
 * SHA-256 over provenance fields. This is a stable library fingerprint, not a
 * full-content checksum; duplicate detection still uses name+size+source URI
 * so importing a 4K file does not require reading it twice.
 */
export async function fingerprintFor(fileName: string, size: number, mtime: number,
  sourceUri: string): Promise<string> {
  const input: string = fileName + '|' + size + '|' + mtime + '|' + sourceUri;
  try {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const encoder: util.TextEncoder = new util.TextEncoder();
    await md.update({ data: encoder.encodeInto(input) });
    const digest: cryptoFramework.DataBlob = await md.digest();
    let hex: string = '';
    for (let i = 0; i < digest.data.length; i++) {
      const part: string = digest.data[i].toString(16);
      hex += part.length < 2 ? '0' + part : part;
    }
    return hex;
  } catch (err) {
    const e: BusinessError = err as BusinessError;
    hilog.warn(DOMAIN, TAG, 'fingerprint hash failed code=%{public}d, fallback used', e.code);
    return fnvFingerprint(input);
  }
}
