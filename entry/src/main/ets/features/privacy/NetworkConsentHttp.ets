import { http } from '@kit.NetworkKit';
import { PrivacyConsentService } from './PrivacyConsentService';

export class NetworkConsentError extends Error {
  constructor() {
    super('Network access is disabled');
  }
}

export async function requestWithConsent(target: string, options: http.HttpRequestOptions,
  epoch: number, onCancel?: (listener: () => void) => () => void): Promise<http.HttpResponse> {
  const consent: PrivacyConsentService = PrivacyConsentService.instance();
  if (!consent.isCurrent(epoch)) {
    throw new NetworkConsentError();
  }
  const request: http.HttpRequest = http.createHttp();
  let closed: boolean = false;
  const close = (): void => {
    if (!closed) {
      closed = true;
      request.destroy();
    }
  };
  let interrupt: (revoked: boolean) => void = (_revoked: boolean): void => {};
  const interrupted: Promise<http.HttpResponse> = new Promise<http.HttpResponse>((resolve, reject): void => {
    interrupt = (revoked: boolean): void => {
      if (revoked) {
        reject(new NetworkConsentError());
      } else {
        reject(new Error('Request canceled'));
      }
    };
  });
  const unsubscribe: () => void = consent.onRevoked((): void => {
    interrupt(true);
    close();
  });
  const unsubscribeCancel: () => void = onCancel === undefined ? (): void => {} : onCancel((): void => {
    interrupt(false);
    close();
  });
  try {
    interrupted.catch((): void => {});
    let response: http.HttpResponse;
    if (closed) {
      response = await interrupted;
    } else {
      const reqPromise: Promise<http.HttpResponse> = request.request(target, options);
      reqPromise.catch((): void => {});
      response = await Promise.race([reqPromise, interrupted]);
    }
    if (!consent.isCurrent(epoch)) {
      throw new NetworkConsentError();
    }
    return response;
  } finally {
    unsubscribeCancel();
    unsubscribe();
    close();
  }
}
