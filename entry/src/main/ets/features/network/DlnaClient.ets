import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { http, socket } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { url, util, xml } from '@kit.ArkTS';
import { encodeUtf8, exactBuffer } from '../../data/AtomicFile';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import {
  assertNoDtdOrEntities, BrowsePage, decodeXmlEntities, DlnaDevice, isPlayableMedia, isPrivateHost,
  NetworkFailure, NetworkFailureKind, parseIsoDurationMs, RemoteEntry, safeDecode, unsupportedReason,
  xmlEscape, xmlLocalName
} from './NetworkTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'DlnaClient';
const SSDP_GROUP: string = '239.255.255.250';
const SSDP_PORT: number = 1900;
const MAX_DESCRIPTION_BYTES: number = 1024 * 1024;
const MAX_SOAP_BYTES: number = 5 * 1024 * 1024;
const MAX_XML_DEPTH: number = 32;
const MAX_XML_NODES: number = 100000;
const MAX_DEVICES: number = 32;
const MAX_DIDL_ENTRIES: number = 500;
const SEARCH_TARGET: string = 'urn:schemas-upnp-org:device:MediaServer:1';
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

function delay(ms: number): Promise<void> { return new Promise<void>((resolve: () => void): void => { setTimeout(resolve, ms); }); }
function decodeBuffer(buf: ArrayBuffer): string { return UTF8_DECODER.decodeToString(new Uint8Array(buf)); }
function responseText(res: http.HttpResponse): string {
  const r: string | Object | ArrayBuffer = res.result;
  return typeof r === 'string' ? r : (r instanceof ArrayBuffer ? decodeBuffer(r) : (r == null ? '' : JSON.stringify(r)));
}

function validateDlnaUrl(value: string, manual: boolean, what: string): url.URL {
  let parsed: url.URL;
  try { parsed = new url.URL(value.trim()); } catch (_err) { throw new NetworkFailure(NetworkFailureKind.PARSE, what + '地址格式无效'); }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') { throw new NetworkFailure(NetworkFailureKind.UNSUPPORTED, what + '仅允许 http/https'); }
  if (parsed.username.length > 0 || parsed.password.length > 0 || parsed.hash.length > 0) {
    throw new NetworkFailure(NetworkFailureKind.PARSE, what + '不能包含凭据或 fragment');
  }
  if (!isPrivateHost(parsed.hostname, manual)) {
    throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, what + '不是局域网/链路本地地址，已拒绝（SSRF 防护）');
  }
  return parsed;
}

function parseXmlSafe(text: string, errKind: NetworkFailureKind, limitMsg: string, failMsg: string,
  onStart: (name: string, stack: string[]) => void,
  onText: (parent: string, chunk: string) => void,
  onEnd: (name: string) => void,
  onAttr?: (tag: string, attr: string, value: string) => void): void {
  assertNoDtdOrEntities(text);
  const stack: string[] = [];
  let nodes: number = 0;
  try {
    const opts: xml.ParseOptions = {
      supportDoctype: false, ignoreNameSpace: true,
      tokenValueCallbackFunction: (ev: xml.EventType, val: xml.ParseInfo): boolean => {
        const name: string = xmlLocalName(val.getName()).toLowerCase();
        if (ev === xml.EventType.START_TAG) {
          if (++nodes > MAX_XML_NODES || stack.length >= MAX_XML_DEPTH) { throw new NetworkFailure(errKind, limitMsg); }
          stack.push(name); onStart(name, stack);
        } else if (ev === xml.EventType.TEXT && stack.length > 0) {
          onText(stack[stack.length - 1], val.getText());
        } else if (ev === xml.EventType.END_TAG) {
          onEnd(name);
          if (stack.length > 0 && stack[stack.length - 1] === name) { stack.pop(); }
        }
        return true;
      }
    };
    if (onAttr !== undefined) {
      opts.attributeWithTagCallbackFunction = (tag: string, key: string, value: string): boolean => {
        onAttr(xmlLocalName(tag).toLowerCase(), xmlLocalName(key).toLowerCase(), value);
        return true;
      };
    }
    new xml.XmlPullParser(exactBuffer(encodeUtf8(text)), 'utf-8').parseXml(opts);
  } catch (err) {
    if (err instanceof NetworkFailure) { throw err; }
    throw new NetworkFailure(errKind, failMsg);
  }
}

class SsdpRawDevice { location: string = ''; usn: string = ''; server: string = ''; manual: boolean = false; }
class ServiceNode { serviceType: string = ''; controlUrl: string = ''; }
class DidlEntry {
  objectId: string = ''; parentId: string = ''; title: string = ''; upnpClass: string = '';
  isDir: boolean = false; resUrl: string = ''; protocolInfo: string = ''; size: string = ''; duration: string = '';
}
class ParsedDidl { entries: RemoteEntry[] = []; rawCount: number = 0; }

export class DlnaDiscovery {
  static async scan(manualHost: string, timeoutMs: number, isCurrent: () => boolean): Promise<DlnaDevice[]> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    if (epoch < 0) { throw new NetworkConsentError(); }
    const active = (): boolean => consent.isCurrent(epoch) && isCurrent();
    const manual: boolean = manualHost.trim().length > 0;
    const rawDevices: Map<string, SsdpRawDevice> = new Map<string, SsdpRawDevice>();
    const sock: socket.MulticastSocket = socket.constructMulticastSocketInstance();
    let closing: Promise<void> | undefined = undefined;
    const close = (): Promise<void> => { if (closing === undefined) { closing = sock.close().catch((): void => {}); } return closing; };
    const unsubscribe: () => void = consent.onRevoked((): void => { close(); });
    const listener = (info: socket.SocketMessageInfo): void => {
      if (!active()) { return; }
      try {
        const raw: SsdpRawDevice | undefined = DlnaDiscovery.parseResponse(decodeBuffer(info.message), info, manual);
        if (raw !== undefined && rawDevices.size < MAX_DEVICES && !rawDevices.has(raw.location)) { rawDevices.set(raw.location, raw); }
      } catch (_err) {}
    };
    try {
      await sock.bind({ address: '0.0.0.0', port: 0 });
      if (!active()) { return []; }
      try { await sock.setMulticastTTL(2); } catch (_err) {}
      try { await sock.setLoopbackMode(false); } catch (_err) {}
      if (!manual && active()) { try { await sock.addMembership({ address: SSDP_GROUP, port: SSDP_PORT }); } catch (_err) {} }
      if (!active()) { return []; }
      sock.on('message', listener);
      const target: string = manual ? manualHost.trim() : SSDP_GROUP;
      const search: string = 'M-SEARCH * HTTP/1.1\r\nHOST: ' + SSDP_GROUP + ':' + SSDP_PORT +
        '\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: ' + SEARCH_TARGET +
        '\r\nUSER-AGENT: HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50\r\n\r\n';
      for (let attempt = 0; attempt < 3 && active(); attempt++) {
        try { await sock.send({ data: search, address: { address: target, port: SSDP_PORT } }); } catch (_err) {}
        if (active()) { await delay(attempt < 2 ? 1200 : Math.max(500, timeoutMs - 2400)); }
      }
    } catch (_err) {
      if (!active()) { return []; }
      throw new NetworkFailure(NetworkFailureKind.NETWORK, '无法发起 SSDP 发现（模拟器/路由器可能隔离组播），可改用手动 IP');
    } finally {
      unsubscribe();
      try { sock.off('message', listener); } catch (_err) {}
      await close();
    }
    const devices: DlnaDevice[] = [];
    for (const raw of Array.from(rawDevices.values())) {
      if (devices.length >= MAX_DEVICES || !active()) { break; }
      try {
        const described: DlnaDevice = await DlnaClient.describeLocation(raw.location, raw.manual, epoch);
        if (!active()) { return []; }
        described.usn = raw.usn; described.server = raw.server;
        devices.push(described);
      } catch (_err) {}
    }
    return devices;
  }

  private static parseResponse(text: string, info: socket.SocketMessageInfo, manual: boolean): SsdpRawDevice | undefined {
    const lines: string[] = text.replace(/\r\n/g, '\n').split('\n');
    if (lines.length < 2) { return undefined; }
    const first: string = lines[0].toUpperCase();
    if (first.indexOf('HTTP/1.1 200') < 0 && first.indexOf('HTTP/1.0 200') < 0) { return undefined; }
    const headers: Map<string, string> = new Map<string, string>();
    for (let i = 1; i < lines.length; i++) {
      const c: number = lines[i].indexOf(':');
      if (c > 0) { headers.set(lines[i].substring(0, c).trim().toLowerCase(), lines[i].substring(c + 1).trim()); }
    }
    const location: string = headers.get('location') ?? '';
    const st: string = headers.get('st') ?? '';
    const usn: string = headers.get('usn') ?? '';
    if (location.length === 0 || (st.indexOf('MediaServer') < 0 && usn.indexOf('MediaServer') < 0) ||
      !isPrivateHost(info.remoteInfo.address, manual)) { return undefined; }
    let locUrl: url.URL;
    try { locUrl = validateDlnaUrl(location, manual, 'LOCATION '); } catch (_err) { return undefined; }
    const raw: SsdpRawDevice = new SsdpRawDevice();
    raw.location = locUrl.href; raw.usn = usn; raw.server = headers.get('server') ?? ''; raw.manual = manual;
    return raw;
  }
}

export class DlnaClient {
  private static isContentDirectoryServiceType(v: string): boolean {
    return /^urn:schemas-upnp-org:service:ContentDirectory:[0-9]+$/.test(v.trim());
  }

  static async describeLocation(location: string, manual: boolean,
    epoch: number = PrivacyConsentService.instance().networkEpoch()): Promise<DlnaDevice> {
    const base: url.URL = validateDlnaUrl(location, manual, 'LOCATION ');
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'Accept': 'application/xml, text/xml, */*', 'User-Agent': 'HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50' },
        expectDataType: http.HttpDataType.STRING, connectTimeout: 3000, readTimeout: 5000,
        usingProxy: false, maxLimit: MAX_DESCRIPTION_BYTES
      };
      if (deviceInfo.sdkApiVersion >= 23) { opts.maxRedirects = 0; }
      const res: http.HttpResponse = await requestWithConsent(base.href, opts, epoch);
      const status: number = res.responseCode as number;
      if (status >= 300 && status < 400) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '设备描述发生重定向，已拒绝', status); }
      if (status !== 200) { throw new NetworkFailure(NetworkFailureKind.NETWORK, '设备描述请求失败（HTTP ' + status + '）', status); }
      const text: string = responseText(res);
      if (text.length === 0 || text.length > MAX_DESCRIPTION_BYTES) {
        throw new NetworkFailure(NetworkFailureKind.XML, '设备描述为空或超过 1 MB');
      }
      return DlnaClient.parseDescription(text, base, manual);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) { throw err as Error; }
      const e: BusinessError = err as BusinessError;
      throw new NetworkFailure(NetworkFailureKind.NETWORK, e.code === 2300028 ? '设备描述连接超时' : '无法读取 DLNA 设备描述', e.code);
    }
  }

  private static parseDescription(text: string, base: url.URL, manual: boolean): DlnaDevice {
    let friendlyName: string = ''; let modelName: string = ''; let udn: string = '';
    let controlUrl: string = ''; let serviceType: string = '';
    let curSvc: ServiceNode | undefined = undefined;
    parseXmlSafe(text, NetworkFailureKind.XML, 'DLNA 设备描述 XML 超限', 'DLNA 设备描述 XML 解析失败',
      (name: string): void => { if (name === 'service') { curSvc = new ServiceNode(); } },
      (p: string, chunk: string): void => {
        if (p === 'friendlyname' && friendlyName.length === 0) { friendlyName += chunk; }
        else if (p === 'modelname' && modelName.length === 0) { modelName += chunk; }
        else if (p === 'udn' && udn.length === 0) { udn += chunk; }
        else if (curSvc !== undefined && p === 'servicetype') { curSvc.serviceType += chunk; }
        else if (curSvc !== undefined && p === 'controlurl') { curSvc.controlUrl += chunk; }
      },
      (name: string): void => {
        if (name === 'service' && curSvc !== undefined) {
          if (controlUrl.length === 0 && DlnaClient.isContentDirectoryServiceType(curSvc.serviceType) && curSvc.controlUrl.trim().length > 0) {
            serviceType = curSvc.serviceType.trim(); controlUrl = curSvc.controlUrl.trim();
          }
          curSvc = undefined;
        }
      });
    if (controlUrl.length === 0) { throw new NetworkFailure(NetworkFailureKind.SOAP, '设备未提供标准 ContentDirectory 服务'); }
    let resolved: url.URL;
    try { resolved = new url.URL(controlUrl, base.href); } catch (_err) {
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
    const dev: DlnaDevice = new DlnaDevice();
    dev.id = udn.trim() || base.href; dev.name = friendlyName.trim() || 'DLNA 设备'; dev.model = modelName.trim();
    dev.location = base.href; dev.controlUrl = resolved.href;
    dev.serviceType = serviceType || 'urn:schemas-upnp-org:service:ContentDirectory:1'; dev.manual = manual;
    return dev;
  }

  static async browse(device: DlnaDevice, objectId: string, startIndex: number, requestedCount: number): Promise<BrowsePage> {
    if (device.controlUrl.length === 0) { throw new NetworkFailure(NetworkFailureKind.SOAP, '设备未连接 ContentDirectory，请重新连接'); }
    if (!DlnaClient.isContentDirectoryServiceType(device.serviceType)) {
      throw new NetworkFailure(NetworkFailureKind.SOAP, '设备返回了非标准 ContentDirectory 服务类型，已拒绝');
    }
    const body: string = '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body><u:Browse xmlns:u="' + xmlEscape(device.serviceType) + '"><ObjectID>' + xmlEscape(objectId) +
      '</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag><Filter>*</Filter><StartingIndex>' + startIndex +
      '</StartingIndex><RequestedCount>' + requestedCount + '</RequestedCount><SortCriteria></SortCriteria></u:Browse></s:Body></s:Envelope>';
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'text/xml; charset="utf-8"', 'SOAPACTION': '"' + device.serviceType + '#Browse"',
          'Accept': 'text/xml, application/xml', 'User-Agent': 'HyPlayer/1.0 UPnP/1.1 DLNADOC/1.50'
        },
        extraData: body, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000, readTimeout: 12000, usingProxy: false, maxLimit: MAX_SOAP_BYTES
      };
      if (deviceInfo.sdkApiVersion >= 23) { opts.maxRedirects = 0; }
      const res: http.HttpResponse = await requestWithConsent(device.controlUrl, opts, PrivacyConsentService.instance().networkEpoch());
      const status: number = res.responseCode as number;
      if (status >= 300 && status < 400) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, 'SOAP 控制地址发生重定向，已拒绝', status); }
      if (status !== 200 && status !== 500) { throw new NetworkFailure(NetworkFailureKind.NETWORK, 'SOAP Browse 失败（HTTP ' + status + '）', status); }
      const text: string = responseText(res);
      if (text.length === 0 || text.length > MAX_SOAP_BYTES) { throw new NetworkFailure(NetworkFailureKind.SOAP, 'SOAP 响应为空或超过 5 MB'); }
      return DlnaClient.parseBrowseResponse(text, device, startIndex);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) { throw err as Error; }
      const e: BusinessError = err as BusinessError;
      throw new NetworkFailure(NetworkFailureKind.NETWORK, e.code === 2300028 ? 'DLNA 服务器响应超时' : '无法连接 DLNA 服务器', e.code);
    }
  }

  private static parseBrowseResponse(text: string, device: DlnaDevice, startIndex: number): BrowsePage {
    let resultXml: string = ''; let totalMatches: string = ''; let numberReturned: string = '';
    parseXmlSafe(text, NetworkFailureKind.SOAP, 'SOAP 响应 XML 超限', 'SOAP Browse 响应解析失败',
      (): void => {},
      (p: string, chunk: string): void => {
        if (p === 'result') { resultXml += chunk; }
        else if (p === 'totalmatches') { totalMatches += chunk; }
        else if (p === 'numberreturned') { numberReturned += chunk; }
        else if (p === 'errorcode') { throw new NetworkFailure(NetworkFailureKind.SOAP, 'DLNA 服务器拒绝浏览请求（UPnP 错误 ' + chunk.trim() + '）'); }
      },
      (): void => {});
    const page: BrowsePage = new BrowsePage();
    page.nextIndex = startIndex;
    page.totalMatches = Math.max(0, DlnaClient.parseBrowseCount(totalMatches));
    if (resultXml.trim().length === 0) { return page; }
    let didl: string = resultXml.trim();
    if (didl.indexOf('&lt;') >= 0) { didl = decodeXmlEntities(didl); }
    if (didl.length > 0 && didl.charAt(0) !== '<') { didl = '<' + didl; }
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
    const page: ParsedDidl = new ParsedDidl();
    const seen: Set<string> = new Set<string>();
    let current: DidlEntry | undefined = undefined;
    try {
      parseXmlSafe(text, NetworkFailureKind.SOAP, 'DIDL-Lite XML 超限', 'DIDL-Lite 解析失败',
        (name: string): void => {
          if (name === 'container' || name === 'item') { current = new DidlEntry(); current.isDir = name === 'container'; }
        },
        (p: string, chunk: string): void => {
          if (current === undefined) { return; }
          if (p === 'id' && current.objectId.length === 0) { current.objectId += chunk; }
          else if (p === 'parentid' && current.parentId.length === 0) { current.parentId += chunk; }
          else if (p === 'title') { current.title += chunk; }
          else if (p === 'class') { current.upnpClass += chunk; }
          else if (p === 'res' && current.resUrl.length === 0) { current.resUrl += chunk; }
          else if (p === 'duration' && current.duration.length === 0) { current.duration += chunk; }
        },
        (name: string): void => {
          if ((name === 'container' || name === 'item') && current !== undefined) {
            const idx: number = startIndex + page.rawCount++;
            if (page.entries.length < MAX_DIDL_ENTRIES) {
              const entry: RemoteEntry | undefined = DlnaClient.finalizeDidlEntry(current, device, idx);
              if (entry !== undefined && !seen.has(entry.key())) { seen.add(entry.key()); page.entries.push(entry); }
            }
            current = undefined;
          }
        },
        (tag: string, attr: string, val: string): void => {
          if (current === undefined) { return; }
          if (tag === 'container' || tag === 'item') {
            if (attr === 'id' && current.objectId.length === 0) { current.objectId = val; }
            else if (attr === 'parentid' && current.parentId.length === 0) { current.parentId = val; }
          } else if (tag === 'res') {
            if (attr === 'protocolinfo' && current.protocolInfo.length === 0) { current.protocolInfo = val; }
            else if (attr === 'size' && current.size.length === 0) { current.size = val; }
            else if (attr === 'duration' && current.duration.length === 0) { current.duration = val; }
          }
        });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'DIDL parse failed');
      throw err as Error;
    }
    return page;
  }

  private static finalizeDidlEntry(raw: DidlEntry, device: DlnaDevice, index: number): RemoteEntry | undefined {
    const name: string = raw.title.trim();
    if (name.length === 0 && raw.resUrl.length === 0) { return undefined; }
    const entry: RemoteEntry = new RemoteEntry();
    entry.name = name || '未命名条目'; entry.parentId = raw.parentId.trim(); entry.upnpClass = raw.upnpClass.trim();
    entry.isDir = raw.isDir; entry.protocolInfo = raw.protocolInfo.trim();
    entry.durationMs = raw.duration.length > 0 ? parseIsoDurationMs(raw.duration) : -1;
    if (!raw.isDir && raw.resUrl.trim().length > 0) {
      let resolved: url.URL; let base: url.URL;
      try { resolved = new url.URL(raw.resUrl.trim(), device.location); base = new url.URL(device.location); } catch (_err) { return undefined; }
      if ((resolved.protocol !== 'http:' && resolved.protocol !== 'https:') || resolved.host !== base.host ||
        resolved.username.length > 0 || resolved.password.length > 0 || resolved.hash.length > 0 ||
        !isPrivateHost(resolved.hostname, device.manual)) { return undefined; }
      entry.url = resolved.href; entry.path = safeDecode(resolved.pathname);
      const sz: number = raw.size.length > 0 ? Number(raw.size) : -1;
      entry.size = Number.isFinite(sz) ? Math.floor(sz) : -1;
      entry.playable = isPlayableMedia(entry.name, '', entry.protocolInfo, entry.upnpClass);
      if (!entry.playable) { entry.unsupportedReason = unsupportedReason(entry.name, '', entry.protocolInfo); }
    }
    entry.id = raw.objectId.trim() || 'didl-' + index;
    return entry;
  }
}
