import { http, socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { isPrivateIpv4 } from '../wifi/WifiTransferService';
import { resolveLocalLanIpv4 } from './CastMediaProxy';

const DOMAIN: number = 0x0000;
const TAG: string = 'DlnaCast';
const SSDP_HOST: string = '239.255.255.250';
const SSDP_PORT: number = 1900;
const AV_TRANSPORT_TYPE: string = 'urn:schemas-upnp-org:service:AVTransport:1';
const MEDIA_RENDERER_TYPE: string = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const MAX_DEVICES: number = 24;
const MAX_XML_CHARS: number = 131072;
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

export class DlnaDevice {
  id: string = '';
  name: string = '';
  model: string = '';
  location: string = '';
  controlUrl: string = '';
  host: string = '';
}

export class DlnaPositionInfo {
  positionMs: number = -1;
  durationMs: number = -1;
}

function xmlEscape(raw: string): string {
  return raw.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&apos;');
}

function xmlUnescape(raw: string): string {
  return raw.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&apos;/g, '\'').replace(/&amp;/g, '&');
}

function extractTag(xml: string, tagName: string): string {
  const re: RegExp = new RegExp('<(?:[\\w-]+:)?' + tagName + '(?:\\s[^>]*)?>([\\s\\S]*?)<\\/(?:[\\w-]+:)?' + tagName + '>', 'i');
  const m: RegExpExecArray | null = re.exec(xml);
  return m !== null && m[1] !== undefined ? xmlUnescape(m[1].trim()) : '';
}

function parseHttpOrigin(rawUrl: string): string {
  const m: RegExpExecArray | null = /^(http:\/\/([^/:?#]+)(?::(\d+))?)/i.exec(rawUrl.trim());
  return m !== null ? m[1] : '';
}

function parseHostOfHttpUrl(rawUrl: string): string {
  const m: RegExpExecArray | null = /^http:\/\/([^/:?#]+)(?::\d+)?(?:\/|$)/i.exec(rawUrl.trim());
  return m !== null ? m[1] : '';
}

function resolveControlUrl(location: string, urlBase: string, controlUrl: string): string {
  const ctrl: string = controlUrl.trim();
  if (ctrl.length === 0) { return ''; }
  if (/^http:\/\//i.test(ctrl)) {
    return isPrivateIpv4(parseHostOfHttpUrl(ctrl)) ? ctrl : '';
  }
  const base: string = urlBase.length > 0 && isPrivateIpv4(parseHostOfHttpUrl(urlBase)) ? urlBase : location;
  const origin: string = parseHttpOrigin(base);
  if (origin.length === 0) { return ''; }
  if (ctrl.startsWith('/')) { return origin + ctrl; }
  const slash: number = base.lastIndexOf('/');
  const prefix: string = slash > origin.length ? base.substring(0, slash + 1) : origin + '/';
  return prefix + ctrl;
}

function formatUpnpTime(ms: number): string {
  const totalSec: number = Math.max(0, Math.floor(ms / 1000));
  const h: number = Math.floor(totalSec / 3600);
  const m: number = Math.floor((totalSec % 3600) / 60);
  const s: number = totalSec % 60;
  return String(h).padStart(2, '0') + ':' + String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0');
}

function parseUpnpTime(raw: string): number {
  const m: RegExpExecArray | null = /^(\d+):(\d{1,2}):(\d{1,2})(?:\.(\d+))?$/.exec(raw.trim());
  if (m === null) { return -1; }
  const h: number = Number(m[1]);
  const min: number = Number(m[2]);
  const sec: number = Number(m[3]);
  if (!Number.isFinite(h) || !Number.isFinite(min) || !Number.isFinite(sec)) { return -1; }
  return (h * 3600 + min * 60 + sec) * 1000;
}

function parseAvTransportControlUrl(xml: string, location: string): string {
  const urlBase: string = extractTag(xml, 'URLBase');
  const serviceRe: RegExp = /<service\b[^>]*>([\s\S]*?)<\/service>/gi;
  let match: RegExpExecArray | null = serviceRe.exec(xml);
  while (match !== null) {
    const block: string = match[1];
    const svcType: string = extractTag(block, 'serviceType');
    if (svcType.indexOf('AVTransport') >= 0) {
      const ctrl: string = extractTag(block, 'controlURL');
      const resolved: string = resolveControlUrl(location, urlBase, ctrl);
      if (resolved.length > 0) { return resolved; }
    }
    match = serviceRe.exec(xml);
  }
  return '';
}

function buildDidlMetadata(mediaUri: string, title: string, mime: string, isAudio: boolean): string {
  const itemClass: string = isAudio ? 'object.item.audioItem.musicTrack' : 'object.item.videoItem.movie';
  const safeTitle: string = xmlEscape(title.length > 0 ? title : 'HyPlayer');
  const safeUri: string = xmlEscape(mediaUri);
  const safeMime: string = xmlEscape(mime.length > 0 ? mime : 'video/mp4');
  return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" ' +
    'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">' +
    '<item id="0" parentID="-1" restricted="1">' +
    '<dc:title>' + safeTitle + '</dc:title>' +
    '<upnp:class>' + itemClass + '</upnp:class>' +
    '<res protocolInfo="http-get:*:' + safeMime + ':DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000">' +
    safeUri + '</res></item></DIDL-Lite>';
}

export class DlnaCastClient {
  private static buildSearchPacket(st: string): string {
    return 'M-SEARCH * HTTP/1.1\r\n' +
      'HOST: 239.255.255.250:1900\r\n' +
      'MAN: "ssdp:discover"\r\n' +
      'MX: 2\r\n' +
      'ST: ' + st + '\r\n\r\n';
  }

  private static extractLocation(packet: string): string {
    const lines: string[] = packet.split(/\r?\n/);
    for (const line of lines) {
      const idx: number = line.indexOf(':');
      if (idx > 0 && line.substring(0, idx).trim().toLowerCase() === 'location') {
        return line.substring(idx + 1).trim();
      }
    }
    return '';
  }

  static async discover(timeoutMs: number = 2200): Promise<DlnaDevice[]> {
    const lanIp: string = await resolveLocalLanIpv4();
    if (lanIp.length === 0) { return []; }
    const locations: Set<string> = new Set<string>();
    const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
    let closed: boolean = false;
    const closeUdp = (): void => {
      if (!closed) { closed = true; try { udp.close().catch((): void => {}); } catch {} }
    };
    try {
      udp.on('message', (info: socket.SocketMessageInfo): void => {
        if (locations.size >= MAX_DEVICES) { return; }
        const text: string = UTF8_DECODER.decodeToString(new Uint8Array(info.message));
        const loc: string = DlnaCastClient.extractLocation(text);
        if (loc.length > 0 && isPrivateIpv4(parseHostOfHttpUrl(loc))) { locations.add(loc); }
      });
      udp.on('error', (): void => {});
      try {
        await udp.bind({ address: lanIp, port: 0, family: 1 });
      } catch {
        await udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
      }
      const sendRound = async (): Promise<void> => {
        const dest: socket.NetAddress = { address: SSDP_HOST, port: SSDP_PORT, family: 1 };
        try { await udp.send({ data: DlnaCastClient.buildSearchPacket(AV_TRANSPORT_TYPE), address: dest }); } catch {}
        try { await udp.send({ data: DlnaCastClient.buildSearchPacket(MEDIA_RENDERER_TYPE), address: dest }); } catch {}
      };
      await sendRound();
      await new Promise<void>((r: () => void): void => { setTimeout(r, 400); });
      if (!closed) { await sendRound(); }
      await new Promise<void>((r: () => void): void => { setTimeout(r, Math.max(400, timeoutMs - 400)); });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'SSDP scan error: %{public}s', String(err));
    } finally {
      closeUdp();
    }

    const urls: string[] = Array.from(locations);
    const results: DlnaDevice[] = [];
    const seenIds: Set<string> = new Set<string>();
    await Promise.all(urls.map(async (loc: string): Promise<void> => {
      const dev: DlnaDevice | undefined = await DlnaCastClient.fetchDevice(loc);
      if (dev !== undefined && !seenIds.has(dev.id)) {
        seenIds.add(dev.id);
        results.push(dev);
      }
    }));
    results.sort((a: DlnaDevice, b: DlnaDevice): number => a.name.localeCompare(b.name));
    return results;
  }

  private static async fetchDevice(location: string): Promise<DlnaDevice | undefined> {
    const host: string = parseHostOfHttpUrl(location);
    if (!isPrivateIpv4(host)) { return undefined; }
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(location, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 2200,
        readTimeout: 2500
      });
      if (resp.responseCode < 200 || resp.responseCode >= 300 || typeof resp.result !== 'string') {
        return undefined;
      }
      const xml: string = resp.result;
      if (xml.length === 0 || xml.length > MAX_XML_CHARS) { return undefined; }
      if (/<!\s*(?:DOCTYPE|ENTITY)\b/i.test(xml)) { return undefined; }
      const controlUrl: string = parseAvTransportControlUrl(xml, location);
      if (controlUrl.length === 0) { return undefined; }
      const name: string = extractTag(xml, 'friendlyName') || ('DLNA 设备 (' + host + ')');
      const model: string = extractTag(xml, 'modelName') || extractTag(xml, 'manufacturer');
      const udn: string = extractTag(xml, 'UDN') || location;
      const dev: DlnaDevice = new DlnaDevice();
      dev.id = udn; dev.name = name; dev.model = model;
      dev.location = location; dev.controlUrl = controlUrl; dev.host = host;
      return dev;
    } catch {
      return undefined;
    } finally {
      req.destroy();
    }
  }

  private static async soapCall(device: DlnaDevice, action: string, innerBody: string): Promise<string> {
    if (!isPrivateIpv4(parseHostOfHttpUrl(device.controlUrl))) { throw new Error('无效的投屏控制地址'); }
    const envelope: string = '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" ' +
      's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body><u:' + action + ' xmlns:u="' + AV_TRANSPORT_TYPE + '">' + innerBody +
      '</u:' + action + '></s:Body></s:Envelope>';
    const req: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await req.request(device.controlUrl, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'text/xml; charset="utf-8"',
          'SOAPACTION': '"' + AV_TRANSPORT_TYPE + '#' + action + '"'
        },
        extraData: envelope,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000,
        readTimeout: 5000
      });
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('DLNA ' + action + ' 失败 (' + resp.responseCode + ')');
      }
      return typeof resp.result === 'string' ? resp.result : '';
    } finally {
      req.destroy();
    }
  }

  static async playMedia(device: DlnaDevice, mediaUri: string, title: string, mime: string,
    startPositionMs: number, isAudio: boolean): Promise<void> {
    try { await DlnaCastClient.stop(device); } catch {}
    const didl: string = buildDidlMetadata(mediaUri, title, mime, isAudio);
    await DlnaCastClient.soapCall(device, 'SetAVTransportURI',
      '<InstanceID>0</InstanceID>' +
      '<CurrentURI>' + xmlEscape(mediaUri) + '</CurrentURI>' +
      '<CurrentURIMetaData>' + xmlEscape(didl) + '</CurrentURIMetaData>');
    await DlnaCastClient.play(device);
    if (startPositionMs > 3000) {
      await new Promise<void>((r: () => void): void => { setTimeout(r, 450); });
      try { await DlnaCastClient.seek(device, startPositionMs); } catch {}
    }
  }

  static async play(device: DlnaDevice): Promise<void> {
    await DlnaCastClient.soapCall(device, 'Play', '<InstanceID>0</InstanceID><Speed>1</Speed>');
  }

  static async pause(device: DlnaDevice): Promise<void> {
    await DlnaCastClient.soapCall(device, 'Pause', '<InstanceID>0</InstanceID>');
  }

  static async stop(device: DlnaDevice): Promise<void> {
    await DlnaCastClient.soapCall(device, 'Stop', '<InstanceID>0</InstanceID>');
  }

  static async seek(device: DlnaDevice, positionMs: number): Promise<void> {
    await DlnaCastClient.soapCall(device, 'Seek',
      '<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>' + formatUpnpTime(positionMs) + '</Target>');
  }

  static async getPositionInfo(device: DlnaDevice): Promise<DlnaPositionInfo> {
    const out: DlnaPositionInfo = new DlnaPositionInfo();
    try {
      const xml: string = await DlnaCastClient.soapCall(device, 'GetPositionInfo', '<InstanceID>0</InstanceID>');
      if (xml.length > 0 && xml.length <= MAX_XML_CHARS && !/<!\s*(?:DOCTYPE|ENTITY)\b/i.test(xml)) {
        out.positionMs = parseUpnpTime(extractTag(xml, 'RelTime'));
        out.durationMs = parseUpnpTime(extractTag(xml, 'TrackDuration'));
      }
    } catch {}
    return out;
  }
}
