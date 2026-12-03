/**
 * DLNA/UPnP control point: SSDP M-SEARCH discovery, device description and
 * ContentDirectory Browse (SOAP + DIDL-Lite).
 *
 * Security (docs/ARCHITECTURE.md §9.9, research 08 N-10):
 * - SSDP is rate limited (3 searches, ~1.2s apart, bounded collection window).
 * - Only unicast responses are consumed; no M-SEARCH responder is implemented.
 * - LOCATION/controlURL/res must be http(s), private/link-local, no userinfo
 *   or fragment, same host; loopback is only accepted for manual test URLs.
 * - Every XML document is pre-scanned for DTD/ENTITY/XInclude and parsed with
 *   supportDoctype=false, ignoreNameSpace=true, size/depth/count limits.
 */

import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { http, socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { url, util, xml } from '@kit.ArkTS';
import {
  assertNoDtdOrEntities,
  BrowsePage,
  decodeXmlEntities,
  DlnaDevice,
  isPlayableMedia,
  isPrivateHost,
  NetworkFailure,
  NetworkFailureKind,
  parseIsoDurationMs,
  RemoteEntry,
  safeDecode,
  unsupportedReason,
  xmlEscape,
  xmlLocalName
} from './NetworkTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'DlnaClient';
const SSDP_GROUP: string = '239.255.255.250';
const SSDP_PORT: number = 1900;
const MAX_DESCRIPTION_BYTES: number = 1024 * 1024;
const MAX_SOAP_BYTES: number = 5 * 1024 * 1024;
const MAX_DEVICES: number = 32;
const MAX_DIDL_ENTRIES: number = 500;
const SEARCH_TARGET: string = 'urn:schemas-upnp-org:device:MediaServer:1';

function delay(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout(resolve, ms);
  });
}

function decodeBuffer(buffer: ArrayBuffer): string {
  const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
  return decoder.decodeToString(new Uint8Array(buffer));
}

function encodeText(value: string): Uint8Array {
  const encoder: util.TextEncoder = new util.TextEncoder();
  return encoder.encodeInto(value);
}

function headerValue(response: http.HttpResponse, name: string): string {
  const raw: Object = response.header;
  if (raw === undefined || raw === null) {
    return '';
  }
  const map: Record<string, string> = raw as Record<string, string>;
  const keys: string[] = Object.keys(map);
  const lower: string = name.toLowerCase();
  for (let i = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === lower) {
      return map[keys[i]];
    }
  }
  return '';
}

function responseText(response: http.HttpResponse): string {
  const result: string | Object | ArrayBuffer = response.result;
  if (typeof result === 'string') {
    return result;
  }
  if (result instanceof ArrayBuffer) {
    return decodeBuffer(result);
  }
  if (result === undefined || result === null) {
    return '';
  }
  return JSON.stringify(result);
}

function validateDlnaUrl(value: string, manual: boolean, what: string): url.URL {
  let parsed: url.URL;
  try {
    parsed = new url.URL(value.trim());
  } catch (err) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, what + '地址格式无效');
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new NetworkFailure(NetworkFailureKind.UNSUPPORTED, what + '仅允许 http/https');
  }
  if (parsed.username.length > 0 || parsed.password.length > 0 || parsed.hash.length > 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, what + '不能包含凭据或 fragment');
  }
  if (!isPrivateHost(parsed.hostname, manual)) {
    throw new NetworkFailure(NetworkFailureKind.FORBIDDEN,
      what + '不是局域网/链路本地地址，已拒绝（SSRF 防护）');
  }
  return parsed;
}

class SsdpRawDevice {
  location: string = '';
  usn: string = '';
  server: string = '';
  manual: boolean = false;
}

class ServiceNode {
  serviceType: string = '';
  controlUrl: string = '';
}

class DidlEntry {
  objectId: string = '';
  parentId: string = '';
  title: string = '';
  upnpClass: string = '';
  isDir: boolean = false;
  resUrl: string = '';
  protocolInfo: string = '';
  size: string = '';
  duration: string = '';
}

class ParsedDidl {
  entries: RemoteEntry[] = [];
  rawCount: number = 0;
}

export class DlnaDiscovery {
  /**
   * Sends M-SEARCH (multicast, or unicast when manualHost is provided),
   * collects unicast responses, then resolves device descriptions.
   */
  static async scan(manualHost: string, timeoutMs: number, isCurrent: () => boolean): Promise<DlnaDevice[]> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    if (epoch < 0) {
      throw new NetworkConsentError();
    }
    const active = (): boolean => consent.isCurrent(epoch) && isCurrent();
    const manual: boolean = manualHost.trim().length > 0;
    const rawDevices: Map<string, SsdpRawDevice> = new Map<string, SsdpRawDevice>();
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    let closing: Promise<void> | undefined = undefined;
    const close = (): Promise<void> => {
      const inProgress: Promise<void> | undefined = closing;
      if (inProgress !== undefined) {
        return inProgress;
      }
      const closingSocket: Promise<void> = sock.close().catch((): void => {});
      closing = closingSocket;
      return closingSocket;
    };
    const unsubscribe: () => void = consent.onRevoked((): void => { close(); });
    const listener = (info: socket.SocketMessageInfo): void => {
      if (!active()) {
        return;
      }
      try {
        const text: string = decodeBuffer(info.message);
        const raw: SsdpRawDevice | undefined = DlnaDiscovery.parseResponse(text, info, manual);
        if (raw !== undefined && rawDevices.size < MAX_DEVICES) {
          if (rawDevices.get(raw.location) === undefined) {
            rawDevices.set(raw.location, raw);
          }
        }
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'SSDP message parse failed');
      }
    };
    try {
      await sock.bind({ address: '0.0.0.0', port: 0 });
      if (!active()) {
        return [];
      }
      try {
        await sock.setMulticastTTL(2);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'multicast TTL set failed');
      }
      try {
        await sock.setLoopbackMode(false);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'multicast loopback set failed');
      }
      if (!manual && active()) {
        try {
          await sock.addMembership({ address: SSDP_GROUP, port: SSDP_PORT });
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'SSDP membership failed code=%{public}d', e.code);
        }
      }
      if (!active()) {
        return [];
      }
      sock.on('message', listener);
      const target: string = manual ? manualHost.trim() : SSDP_GROUP;
      const search: string = DlnaDiscovery.mSearch();
      const sendOnce = async (): Promise<void> => {
        try {
          await sock.send({ data: search, address: { address: target, port: SSDP_PORT } });
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'M-SEARCH send failed code=%{public}d', e.code);
        }
      };
      for (let attempt = 0; attempt < 3 && active(); attempt++) {
        await sendOnce();
        if (active()) {
          await delay(attempt < 2 ? 1200 : Math.max(500, timeoutMs - 2400));
        }
      }
    } catch (err) {
      if (!active()) {
        return [];
      }
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'SSDP socket failed code=%{public}d', e.code);
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        '无法发起 SSDP 发现（模拟器/路由器可能隔离组播），可改用手动 IP');
    } finally {
      unsubscribe();
      try {
        sock.off('message', listener);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'SSDP listener off failed');
      }
      await close();
    }

    const devices: DlnaDevice[] = [];
    const locations: string[] = [];
    rawDevices.forEach((value: SsdpRawDevice): void => {
      locations.push(value.location);
    });
    for (let i = 0; i < locations.length && devices.length < MAX_DEVICES && active(); i++) {
      const raw: SsdpRawDevice | undefined = rawDevices.get(locations[i]);
      if (raw === undefined) {
        continue;
      }
      try {
        const described: DlnaDevice = await DlnaClient.describeLocation(raw.location, raw.manual, epoch);
        if (!active()) {
          return [];
        }
        described.usn = raw.usn;
        described.server = raw.server;
        devices.push(described);
      } catch (err) {
        const failure: NetworkFailure = err as NetworkFailure;
        hilog.warn(DOMAIN, TAG, 'device description rejected kind=%{public}s', failure.kind);
      }
    }
    return devices;
  }

  private static mSearch(): string {
    return 'M-SEARCH * HTTP/1.1\r\n' +
      'HOST: ' + SSDP_GROUP + ':' + SSDP_PORT + '\r\n' +
      'MAN: "ssdp:discover"\r\n' +
      'MX: 2\r\n' +
      'ST: ' + SEARCH_TARGET + '\r\n' +
      'USER-AGENT: HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50\r\n' +
      '\r\n';
  }

  private static parseResponse(text: string, info: socket.SocketMessageInfo,
    manual: boolean): SsdpRawDevice | undefined {
    const normalized: string = text.replace(/\r\n/g, '\n');
    const lines: string[] = normalized.split('\n');
    if (lines.length < 2) {
      return undefined;
    }
    const first: string = lines[0].toUpperCase();
    if (first.indexOf('HTTP/1.1 200') < 0 && first.indexOf('HTTP/1.0 200') < 0) {
      return undefined;
    }
    const headers: Map<string, string> = new Map<string, string>();
    for (let i = 1; i < lines.length; i++) {
      const colon: number = lines[i].indexOf(':');
      if (colon <= 0) {
        continue;
      }
      const key: string = lines[i].substring(0, colon).trim().toLowerCase();
      const value: string = lines[i].substring(colon + 1).trim();
      headers.set(key, value);
    }
    const location: string = headers.get('location') !== undefined ? headers.get('location') as string : '';
    if (location.length === 0) {
      return undefined;
    }
    const st: string = headers.get('st') !== undefined ? headers.get('st') as string : '';
    const usn: string = headers.get('usn') !== undefined ? headers.get('usn') as string : '';
    if (st.indexOf('MediaServer') < 0 && usn.indexOf('MediaServer') < 0) {
      return undefined;
    }
    if (!isPrivateHost(info.remoteInfo.address, manual)) {
      hilog.warn(DOMAIN, TAG, 'SSDP response from non-private address, dropped');
      return undefined;
    }
    let locationUrl: url.URL;
    try {
      locationUrl = validateDlnaUrl(location, manual, 'LOCATION ');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'SSDP LOCATION rejected');
      return undefined;
    }
    const raw: SsdpRawDevice = new SsdpRawDevice();
    raw.location = locationUrl.href;
    raw.usn = usn;
    raw.server = headers.get('server') !== undefined ? headers.get('server') as string : '';
    raw.manual = manual;
    return raw;
  }
}

export class DlnaClient {
  /** Only the standard UPnP ContentDirectory service type may drive SOAPACTION. */
  private static isContentDirectoryServiceType(value: string): boolean {
    const pattern: RegExp = /^urn:schemas-upnp-org:service:ContentDirectory:[0-9]+$/;
    return pattern.test(value.trim());
  }

  /** Fetches and parses a device description, locating ContentDirectory. */
  static async describeLocation(location: string, manual: boolean,
    epoch: number = PrivacyConsentService.instance().networkEpoch()): Promise<DlnaDevice> {
    const base: url.URL = validateDlnaUrl(location, manual, 'LOCATION ');
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: {
          'Accept': 'application/xml, text/xml, */*',
          'User-Agent': 'HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50'
        },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 3000,
        readTimeout: 5000,
        usingProxy: false,
        maxLimit: MAX_DESCRIPTION_BYTES
      };
      if (deviceInfo.sdkApiVersion >= 23) {
        options.maxRedirects = 0;
      }
      const response: http.HttpResponse = await requestWithConsent(base.href, options, epoch);
      const status: number = response.responseCode as number;
      if (status >= 300 && status < 400) {
        throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '设备描述发生重定向，已拒绝', status);
      }
      if (status !== 200) {
        throw new NetworkFailure(NetworkFailureKind.NETWORK, '设备描述请求失败（HTTP ' + status + '）', status);
      }
      const text: string = responseText(response);
      if (text.length === 0 || text.length > MAX_DESCRIPTION_BYTES) {
        throw new NetworkFailure(NetworkFailureKind.XML, '设备描述为空或超过 1 MB');
      }
      return DlnaClient.parseDescription(text, base, manual);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) {
        throw err as Error;
      }
      const e: BusinessError = err as BusinessError;
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        e.code === 2300028 ? '设备描述连接超时' : '无法读取 DLNA 设备描述', e.code);
    }
  }

  private static parseDescription(text: string, base: url.URL, manual: boolean): DlnaDevice {
    assertNoDtdOrEntities(text);
    let friendlyName: string = '';
    let modelName: string = '';
    let udn: string = '';
    let controlUrl: string = '';
    let serviceType: string = '';
    const stack: string[] = [];
    let currentService: ServiceNode | undefined = undefined;
    const parser: xml.XmlPullParser = new xml.XmlPullParser(encodeText(text).buffer as ArrayBuffer, 'utf-8');
    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        const name: string = xmlLocalName(value.getName()).toLowerCase();
        if (eventType === xml.EventType.START_TAG) {
          stack.push(name);
          if (name === 'service') {
            currentService = new ServiceNode();
          }
        } else if (eventType === xml.EventType.TEXT) {
          if (stack.length > 0) {
            const parent: string = stack[stack.length - 1];
            const chunk: string = value.getText();
            if (parent === 'friendlyname' && friendlyName.length === 0) {
              friendlyName += chunk;
            } else if (parent === 'modelname' && modelName.length === 0) {
              modelName += chunk;
            } else if (parent === 'udn' && udn.length === 0) {
              udn += chunk;
            } else if (currentService !== undefined && parent === 'servicetype') {
              currentService.serviceType += chunk;
            } else if (currentService !== undefined && parent === 'controlurl') {
              currentService.controlUrl += chunk;
            }
          }
        } else if (eventType === xml.EventType.END_TAG) {
          if (name === 'service' && currentService !== undefined) {
            if (controlUrl.length === 0 &&
              DlnaClient.isContentDirectoryServiceType(currentService.serviceType) &&
              currentService.controlUrl.trim().length > 0) {
              serviceType = currentService.serviceType.trim();
              controlUrl = currentService.controlUrl.trim();
            }
            currentService = undefined;
          }
          if (stack.length > 0 && stack[stack.length - 1] === name) {
            stack.pop();
          }
        }
        return true;
      }
    };
    try {
      parser.parseXml(options);
    } catch (err) {
      throw new NetworkFailure(NetworkFailureKind.XML, 'DLNA 设备描述 XML 解析失败');
    }
    if (controlUrl.length === 0) {
      throw new NetworkFailure(NetworkFailureKind.SOAP, '设备未提供标准 ContentDirectory 服务');
    }
    let resolved: url.URL;
    try {
      resolved = new url.URL(controlUrl, base.href);
    } catch (err) {
      throw new NetworkFailure(NetworkFailureKind.PARSE, 'ContentDirectory 控制地址无效');
    }
    if (resolved.protocol !== base.protocol || resolved.host !== base.host) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, 'ContentDirectory 控制地址与设备不同源，已拒绝');
    }
    if (resolved.username.length > 0 || resolved.password.length > 0 || resolved.hash.length > 0) {
      throw new NetworkFailure(NetworkFailureKind.PARSE, 'ContentDirectory 控制地址包含凭据/fragment');
    }
    if (!isPrivateHost(resolved.hostname, manual)) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, 'ContentDirectory 控制地址不是私网地址');
    }
    const device: DlnaDevice = new DlnaDevice();
    device.id = udn.length > 0 ? udn.trim() : base.href;
    device.name = friendlyName.trim().length > 0 ? friendlyName.trim() : 'DLNA 设备';
    device.model = modelName.trim();
    device.location = base.href;
    device.controlUrl = resolved.href;
    device.serviceType = serviceType.length > 0 ? serviceType : 'urn:schemas-upnp-org:service:ContentDirectory:1';
    device.manual = manual;
    return device;
  }

  /** SOAP Browse with BrowseDirectChildren and DIDL-Lite parsing. */
  static async browse(device: DlnaDevice, objectId: string, startIndex: number,
    requestedCount: number): Promise<BrowsePage> {
    if (device.controlUrl.length === 0) {
      throw new NetworkFailure(NetworkFailureKind.SOAP, '设备未连接 ContentDirectory，请重新连接');
    }
    if (!DlnaClient.isContentDirectoryServiceType(device.serviceType)) {
      throw new NetworkFailure(NetworkFailureKind.SOAP, '设备返回了非标准 ContentDirectory 服务类型，已拒绝');
    }
    const body: string = DlnaClient.browseBody(device.serviceType, objectId, startIndex, requestedCount);
    const epoch: number = PrivacyConsentService.instance().networkEpoch();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'text/xml; charset="utf-8"',
          'SOAPACTION': '"' + device.serviceType + '#Browse"',
          'Accept': 'text/xml, application/xml',
          'User-Agent': 'HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50'
        },
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000,
        readTimeout: 12000,
        usingProxy: false,
        maxLimit: MAX_SOAP_BYTES
      };
      if (deviceInfo.sdkApiVersion >= 23) {
        options.maxRedirects = 0;
      }
      const response: http.HttpResponse = await requestWithConsent(device.controlUrl, options, epoch);
      const status: number = response.responseCode as number;
      if (status >= 300 && status < 400) {
        throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, 'SOAP 控制地址发生重定向，已拒绝', status);
      }
      if (status !== 200 && status !== 500) {
        throw new NetworkFailure(NetworkFailureKind.NETWORK, 'SOAP Browse 失败（HTTP ' + status + '）', status);
      }
      const text: string = responseText(response);
      if (text.length === 0 || text.length > MAX_SOAP_BYTES) {
        throw new NetworkFailure(NetworkFailureKind.SOAP, 'SOAP 响应为空或超过 5 MB');
      }
      return DlnaClient.parseBrowseResponse(text, device, startIndex);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) {
        throw err as Error;
      }
      const e: BusinessError = err as BusinessError;
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        e.code === 2300028 ? 'DLNA 服务器响应超时' : '无法连接 DLNA 服务器', e.code);
    }
  }

  private static browseBody(serviceType: string, objectId: string, startIndex: number,
    requestedCount: number): string {
    return '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" ' +
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body><u:Browse xmlns:u="' + xmlEscape(serviceType) + '">' +
      '<ObjectID>' + xmlEscape(objectId) + '</ObjectID>' +
      '<BrowseFlag>BrowseDirectChildren</BrowseFlag>' +
      '<Filter>*</Filter>' +
      '<StartingIndex>' + startIndex + '</StartingIndex>' +
      '<RequestedCount>' + requestedCount + '</RequestedCount>' +
      '<SortCriteria></SortCriteria>' +
      '</u:Browse></s:Body></s:Envelope>';
  }

  private static parseBrowseResponse(text: string, device: DlnaDevice, startIndex: number): BrowsePage {
    assertNoDtdOrEntities(text);
    let resultXml: string = '';
    let totalMatches: string = '';
    let numberReturned: string = '';
    const stack: string[] = [];
    const parser: xml.XmlPullParser = new xml.XmlPullParser(encodeText(text).buffer as ArrayBuffer, 'utf-8');
    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        const name: string = xmlLocalName(value.getName()).toLowerCase();
        if (eventType === xml.EventType.START_TAG) {
          stack.push(name);
        } else if (eventType === xml.EventType.TEXT) {
          if (stack.length > 0) {
            const parent: string = stack[stack.length - 1];
            const chunk: string = value.getText();
            if (parent === 'result') {
              resultXml += chunk;
            } else if (parent === 'totalmatches') {
              totalMatches += chunk;
            } else if (parent === 'numberreturned') {
              numberReturned += chunk;
            } else if (parent === 'errorcode') {
              throw new NetworkFailure(NetworkFailureKind.SOAP,
                'DLNA 服务器拒绝浏览请求（UPnP 错误 ' + chunk.trim() + '）');
            }
          }
        } else if (eventType === xml.EventType.END_TAG) {
          if (stack.length > 0 && stack[stack.length - 1] === name) {
            stack.pop();
          }
        }
        return true;
      }
    };
    try {
      parser.parseXml(options);
    } catch (err) {
      if (err instanceof NetworkFailure) {
        throw err;
      }
      const parseError: Error = err as Error;
      hilog.warn(DOMAIN, TAG, 'SOAP parse failed message=%{public}s', parseError.message);
      throw new NetworkFailure(NetworkFailureKind.SOAP, 'SOAP Browse 响应解析失败');
    }
    const page: BrowsePage = new BrowsePage();
    page.nextIndex = startIndex;
    page.totalMatches = Math.max(0, DlnaClient.parseBrowseCount(totalMatches));
    if (resultXml.trim().length === 0) {
      return page;
    }
    let didl: string = resultXml.trim();
    if (didl.indexOf('&lt;') >= 0) {
      didl = decodeXmlEntities(didl);
    }
    if (didl.length > 0 && didl.charAt(0) !== '<') {
      // XmlPullParser may return the first escaped markup token without its
      // leading '<'; restore it so DIDL-Lite is a well-formed document.
      didl = '<' + didl;
    }
    const parsed: ParsedDidl = DlnaClient.parseDidl(didl, device, startIndex);
    const count: number = DlnaClient.parseBrowseCount(numberReturned);
    page.entries = parsed.entries;
    page.nextIndex = startIndex + (count >= 0 ? count : parsed.rawCount);
    page.hasMore = page.nextIndex > startIndex && page.nextIndex < page.totalMatches;
    return page;
  }

  private static parseBrowseCount(value: string): number {
    const clean: string = value.trim();
    const count: number = Number(clean);
    return /^[0-9]+$/.test(clean) && Number.isSafeInteger(count) && count <= 0xffffffff ? count : -1;
  }

  private static parseDidl(text: string, device: DlnaDevice, startIndex: number): ParsedDidl {
    assertNoDtdOrEntities(text);
    const page: ParsedDidl = new ParsedDidl();
    const seen: Map<string, boolean> = new Map<string, boolean>();
    const stack: string[] = [];
    let current: DidlEntry | undefined = undefined;
    const parser: xml.XmlPullParser = new xml.XmlPullParser(encodeText(text).buffer as ArrayBuffer, 'utf-8');
    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        const name: string = xmlLocalName(value.getName()).toLowerCase();
        if (eventType === xml.EventType.START_TAG) {
          stack.push(name);
          if (name === 'container' || name === 'item') {
            current = new DidlEntry();
            current.isDir = name === 'container';
          }
        } else if (eventType === xml.EventType.TEXT) {
          if (current !== undefined && stack.length > 0) {
            const parent: string = stack[stack.length - 1];
            const chunk: string = value.getText();
            if (parent === 'id') {
              current.objectId += chunk;
            } else if (parent === 'parentid') {
              current.parentId += chunk;
            } else if (parent === 'title') {
              current.title += chunk;
            } else if (parent === 'class') {
              current.upnpClass += chunk;
            } else if (parent === 'res' && current.resUrl.length === 0) {
              current.resUrl += chunk;
            } else if (parent === 'duration' && current.duration.length === 0) {
              current.duration += chunk;
            }
          }
        } else if (eventType === xml.EventType.END_TAG) {
          if ((name === 'container' || name === 'item') && current !== undefined) {
            const index: number = startIndex + page.rawCount;
            page.rawCount++;
            if (page.entries.length < MAX_DIDL_ENTRIES) {
              const entry: RemoteEntry | undefined = DlnaClient.finalizeDidlEntry(current, device, index);
              if (entry !== undefined && seen.get(entry.key()) !== true) {
                seen.set(entry.key(), true);
                page.entries.push(entry);
              }
            }
            current = undefined;
          }
          if (stack.length > 0 && stack[stack.length - 1] === name) {
            stack.pop();
          }
        }
        return true;
      },
      attributeWithTagCallbackFunction: (tagName: string, key: string, value: string): boolean => {
        if (current === undefined) {
          return true;
        }
        const tag: string = xmlLocalName(tagName).toLowerCase();
        const attr: string = xmlLocalName(key).toLowerCase();
        if (tag === 'res') {
          if (attr === 'protocolinfo' && current.protocolInfo.length === 0) {
            current.protocolInfo = value;
          } else if (attr === 'size' && current.size.length === 0) {
            current.size = value;
          } else if (attr === 'duration' && current.duration.length === 0) {
            current.duration = value;
          }
        }
        return true;
      }
    };
    try {
      parser.parseXml(options);
    } catch (err) {
      if (err instanceof NetworkFailure) {
        throw err;
      }
      const parseError: Error = err as Error;
      hilog.warn(DOMAIN, TAG, 'DIDL parse failed message=%{public}s', parseError.message);
      throw new NetworkFailure(NetworkFailureKind.SOAP, 'DIDL-Lite 解析失败');
    }
    return page;
  }

  private static finalizeDidlEntry(raw: DidlEntry, device: DlnaDevice, index: number): RemoteEntry | undefined {
    const name: string = raw.title.trim();
    if (name.length === 0 && raw.resUrl.length === 0) {
      return undefined;
    }
    const entry: RemoteEntry = new RemoteEntry();
    entry.name = name.length > 0 ? name : '未命名条目';
    entry.parentId = raw.parentId.trim();
    entry.upnpClass = raw.upnpClass.trim();
    entry.isDir = raw.isDir;
    entry.protocolInfo = raw.protocolInfo.trim();
    entry.durationMs = raw.duration.length > 0 ? parseIsoDurationMs(raw.duration) : -1;
    if (!raw.isDir && raw.resUrl.trim().length > 0) {
      let resolved: url.URL;
      try {
        resolved = new url.URL(raw.resUrl.trim(), device.location);
      } catch (err) {
        return undefined;
      }
      if (resolved.protocol !== 'http:' && resolved.protocol !== 'https:') {
        return undefined;
      }
      let base: url.URL;
      try {
        base = new url.URL(device.location);
      } catch (err) {
        return undefined;
      }
      if (resolved.host !== base.host || resolved.username.length > 0 ||
        resolved.password.length > 0 || resolved.hash.length > 0) {
        hilog.warn(DOMAIN, TAG, 'DIDL res rejected (origin/userinfo/fragment)');
        return undefined;
      }
      if (!isPrivateHost(resolved.hostname, device.manual)) {
        hilog.warn(DOMAIN, TAG, 'DIDL res rejected (non-private)');
        return undefined;
      }
      entry.url = resolved.href;
      entry.path = safeDecode(resolved.pathname);
      const sizeValue: number = raw.size.length > 0 ? Number(raw.size) : -1;
      entry.size = Number.isFinite(sizeValue) ? Math.floor(sizeValue) : -1;
      entry.playable = isPlayableMedia(entry.name, '', entry.protocolInfo, entry.upnpClass);
      if (!entry.playable) {
        entry.unsupportedReason = unsupportedReason(entry.name, '', entry.protocolInfo);
      }
    }
    entry.id = raw.objectId.trim().length > 0 ? raw.objectId.trim() : 'didl-' + index;
    return entry;
  }
}
