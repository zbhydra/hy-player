import { rcp } from '@kit.RemoteCommunicationKit';
import { NetworkFailure, NetworkFailureKind } from './NetworkTypes';

export function openWebDavSession(timeout: rcp.Timeout, events?: rcp.HttpEventsHandler): rcp.Session {
  if (!canIUse('SystemCapability.Collaboration.RemoteCommunication')) {
    throw new NetworkFailure(NetworkFailureKind.API_UNSUPPORTED, '当前设备不支持安全的 WebDAV 播放连接');
  }
  return rcp.createSession({ requestConfiguration: webDavRequestConfiguration(timeout, events) });
}

export function webDavRequestConfiguration(timeout: rcp.Timeout, events?: rcp.HttpEventsHandler): rcp.Configuration {
  return {
    proxy: 'no-proxy',
    transfer: {
      autoRedirect: false,
      timeout: timeout
    },
    tracing: {
      httpEventsHandler: events
    }
  };
}

export function httpHeader(headers: Object | undefined, name: string): string {
  if (headers === undefined || headers === null) {
    return '';
  }
  const values: Record<string, string | string[] | undefined> =
    headers as Record<string, string | string[] | undefined>;
  const matches: string[] = [];
  const keys: string[] = Object.keys(values);
  for (let i = 0; i < keys.length; i++) {
    const key: string = keys[i];
    if (key.toLowerCase() === name) {
      const value: string | string[] | undefined = values[key];
      if (typeof value === 'string') {
        matches.push(value);
      } else if (Array.isArray(value)) {
        matches.push(value.join(','));
      }
    }
  }
  return matches.join(',').trim();
}

export function parseHttpLength(value: string): number {
  if (!/^[0-9]+$/.test(value)) {
    return -1;
  }
  const length: number = Number(value);
  return Number.isSafeInteger(length) ? length : -1;
}

export class HttpContentRange {
  start: number;
  end: number;
  total: number;

  constructor(start: number, end: number, total: number) {
    this.start = start;
    this.end = end;
    this.total = total;
  }
}

export function parseHttpContentRange(value: string): HttpContentRange | undefined {
  const match: RegExpMatchArray | null = value.match(/^bytes ([0-9]+)-([0-9]+)\/([0-9]+)$/i);
  if (match === null) {
    return undefined;
  }
  const start: number = parseHttpLength(match[1]);
  const end: number = parseHttpLength(match[2]);
  const total: number = parseHttpLength(match[3]);
  if (start < 0 || end < start || total <= end) {
    return undefined;
  }
  return new HttpContentRange(start, end, total);
}
