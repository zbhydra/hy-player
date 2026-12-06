import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { url, util, xml } from '@kit.ArkTS';
import { encodeUtf8, exactBuffer } from '../../data/AtomicFile';
import { CredentialStore } from './CredentialStore';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import {
  assertNoDtdOrEntities, HttpRangeInfo, isHttpUrl, isPlayableMedia, NetworkFailure, NetworkFailureKind,
  pathTraversalSafe, RemoteEntry, strictDecode, unsupportedReason, WebDavServerRecord, xmlLocalName
} from './NetworkTypes';
import { HttpContentRange, httpHeader, openWebDavSession, parseHttpContentRange, parseHttpLength } from './WebDavHttp';

const DOMAIN: number = 0x0000;
const TAG: string = 'WebDavClient';
const MAX_XML_BYTES: number = 10 * 1024 * 1024;
const MAX_XML_DEPTH: number = 32;
const MAX_XML_NODES: number = 100000;
const MAX_ENTRIES: number = 5000;
const MAX_PROBE_BYTES: number = 8192;
const PROPFIND_BODY: string = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:allprop/></d:propfind>';
const UTF8_DECODER: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });

class WebDavXmlEntry {
  href: string = ''; displayName: string = ''; contentType: string = '';
  lastModified: string = ''; contentLength: string = ''; isDir: boolean = false;
}

export class WebDavRequest {
  readonly url: string; readonly pathname: string; readonly headers: Record<string, string>; readonly networkEpoch: number;
  constructor(target: url.URL, headers: Record<string, string>, networkEpoch: number) {
    this.url = target.href; this.pathname = target.pathname; this.headers = headers; this.networkEpoch = networkEpoch;
  }
}

class WebDavProbeResponse {
  readonly status: number; readonly headers: Object | undefined;
  constructor(status: number, headers: Object | undefined) { this.status = status; this.headers = headers; }
}

export class WebDavClient {
  static supportsBrowse(): boolean { return deviceInfo.sdkApiVersion >= 23; }
  static apiGateMessage(): string { return 'WebDAV 浏览需 HarmonyOS 6.1+（API23）；当前设备为 API' + deviceInfo.sdkApiVersion; }

  static async authorize(server: WebDavServerRecord, targetUrl: string, isCurrent: () => boolean): Promise<WebDavRequest> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const requireCurrent = (): void => {
      if (!consent.isCurrent(epoch)) { throw new NetworkConsentError(); }
      if (!isCurrent()) { throw new NetworkFailure(NetworkFailureKind.CANCELLED, 'WebDAV 请求已取消'); }
    };
    requireCurrent();
    if (!isHttpUrl(server.url) || !isHttpUrl(targetUrl)) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '文件地址与当前 WebDAV 服务器不匹配');
    }
    let target: url.URL;
    try {
      target = new url.URL(targetUrl);
      const origin: url.URL = new url.URL(server.url);
      if (!WebDavClient.isSameOrigin(origin, target) || target.username.length > 0 ||
        target.password.length > 0 || targetUrl.indexOf('#') >= 0) {
        throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '文件地址与当前 WebDAV 服务器不匹配');
      }
      const rootDecoded: string | undefined = strictDecode(origin.pathname);
      const targetDecoded: string | undefined = strictDecode(target.pathname);
      if (rootDecoded === undefined || targetDecoded === undefined || !pathTraversalSafe(targetDecoded)) {
        throw new NetworkFailure(NetworkFailureKind.PATH_ESCAPE, '文件路径包含非法字符或越界');
      }
      const rootPrefix: string = rootDecoded.endsWith('/') ? rootDecoded : rootDecoded + '/';
      if (targetDecoded !== rootDecoded && !targetDecoded.startsWith(rootPrefix)) {
        throw new NetworkFailure(NetworkFailureKind.PATH_ESCAPE, '文件地址超出已配置 WebDAV 根目录');
      }
    } catch (err) {
      if (err instanceof NetworkFailure) { throw err; }
      throw new NetworkFailure(NetworkFailureKind.PARSE, 'WebDAV 地址无效');
    }
    const headers: Record<string, string> = {};
    if (server.username.length > 0) {
      let password: string | undefined;
      try { password = await CredentialStore.instance().getWebDav(server.id, isCurrent); }
      catch (_err) { requireCurrent(); throw new NetworkFailure(NetworkFailureKind.CREDENTIAL, '凭据不可用，请重新输入密码'); }
      requireCurrent();
      if (password === undefined) { throw new NetworkFailure(NetworkFailureKind.CREDENTIAL, '凭据不可用，请重新输入密码'); }
      const bytes: Uint8Array = encodeUtf8(server.username + ':' + password);
      try { headers['Authorization'] = 'Basic ' + new util.Base64Helper().encodeToStringSync(bytes); }
      finally { bytes.fill(0); }
    }
    return new WebDavRequest(target, headers, epoch);
  }

  private static isSameOrigin(a: url.URL, b: url.URL): boolean {
    const port = (u: url.URL): number => u.port.length > 0 ? Number(u.port) : (u.protocol === 'https:' ? 443 : 80);
    return a.protocol === b.protocol && a.hostname.length > 0 && a.hostname.toLowerCase() === b.hostname.toLowerCase() && port(a) === port(b);
  }

  private static baseHeaders(source: WebDavRequest): Record<string, string> {
    const h: Record<string, string> = { 'Accept': 'application/xml, text/xml, */*', 'User-Agent': 'HyPlayer/1.0 WebDAV' };
    if (source.headers['Authorization'] !== undefined) { h['Authorization'] = source.headers['Authorization']; }
    return h;
  }

  private static hasUnsupportedAuthChallenge(value: string): boolean {
    let hasChallenge: boolean = false;
    for (const part of value.replace(/"(?:[^"\\]|\\.)*"/g, '""').split(',')) {
      const m: RegExpMatchArray | null = part.trim().match(/^([\w!#$%&'*+.^\x60|~-]+)(?=[ \t]|$)(?![ \t]*=)/);
      if (m !== null) {
        if (m[1].toLowerCase() === 'basic') { return false; }
        hasChallenge = true;
      }
    }
    return hasChallenge;
  }

  private static throwForStatus(status: number, wwwAuth: string): void {
    if (status === 401) {
      throw WebDavClient.hasUnsupportedAuthChallenge(wwwAuth) ?
        new NetworkFailure(NetworkFailureKind.AUTH_UNSUPPORTED, '请使用已启用 Basic 认证的 WebDAV 配置', status) :
        new NetworkFailure(NetworkFailureKind.AUTH, '认证失败，请检查用户名与密码', status);
    }
    if (status === 403) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '没有访问权限（403）', status); }
    if (status === 404) { throw new NetworkFailure(NetworkFailureKind.NOT_FOUND, '路径不存在（404）', status); }
    if (status === 405) { throw new NetworkFailure(NetworkFailureKind.NOT_WEBDAV, '服务器不支持 PROPFIND，可能不是标准 WebDAV', status); }
    if (status === 423) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '资源被锁定（423）', status); }
    if (status === 507) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '服务器存储空间不足（507）', status); }
    if (status >= 300 && status < 400) { throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '服务器返回重定向，已拒绝（Basic 不跨源）', status); }
    throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器返回 HTTP ' + status, status);
  }

  static async list(directory: WebDavRequest, isCurrent: () => boolean): Promise<RemoteEntry[]> {
    if (!WebDavClient.supportsBrowse()) { throw new NetworkFailure(NetworkFailureKind.API_UNSUPPORTED, WebDavClient.apiGateMessage()); }
    try {
      const headers: Record<string, string> = WebDavClient.baseHeaders(directory);
      headers['Depth'] = '1'; headers['Content-Type'] = 'application/xml; charset=utf-8';
      if (!isCurrent()) { throw new NetworkFailure(NetworkFailureKind.CANCELLED, 'WebDAV 请求已取消'); }
      const response: http.HttpResponse = await requestWithConsent(directory.url, {
        method: http.RequestMethod.GET, customMethod: 'PROPFIND', header: headers, extraData: PROPFIND_BODY,
        expectDataType: http.HttpDataType.STRING, connectTimeout: 8000, readTimeout: 15000,
        usingCache: false, usingProxy: false, maxLimit: MAX_XML_BYTES, maxRedirects: 0
      }, directory.networkEpoch);
      const status: number = response.responseCode as number;
      if (status !== 207 && status !== 200) { WebDavClient.throwForStatus(status, httpHeader(response.header, 'www-authenticate')); }
      const res: string | Object | ArrayBuffer = response.result;
      const text: string = typeof res === 'string' ? res :
        (res instanceof ArrayBuffer ? UTF8_DECODER.decodeToString(new Uint8Array(res)) : (res == null ? '' : JSON.stringify(res)));
      if (text.length === 0) { throw new NetworkFailure(NetworkFailureKind.PARSE, '服务器返回了空目录响应'); }
      return WebDavClient.parseMultiStatus(text, directory.url);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) { throw err as Error; }
      const code: number = (err as BusinessError).code;
      if (code === 2300047) { WebDavClient.throwForStatus(302, ''); }
      hilog.warn(DOMAIN, TAG, 'PROPFIND failed code=%{public}d', code);
      throw new NetworkFailure(NetworkFailureKind.NETWORK, code === 2300028 ? '连接超时，请检查服务器地址' : '无法连接 WebDAV 服务器', code);
    }
  }

  private static parseMultiStatus(text: string, directoryUrl: string): RemoteEntry[] {
    assertNoDtdOrEntities(text);
    if (text.length > MAX_XML_BYTES) { throw new NetworkFailure(NetworkFailureKind.XML, '目录响应超过 10 MB，已拒绝'); }
    const rawEntries: WebDavXmlEntry[] = [];
    let current: WebDavXmlEntry | undefined = undefined;
    const stack: string[] = [];
    let nodes: number = 0;
    try {
      new xml.XmlPullParser(exactBuffer(encodeUtf8(text)), 'utf-8').parseXml({
        supportDoctype: false, ignoreNameSpace: true,
        tokenValueCallbackFunction: (ev: xml.EventType, val: xml.ParseInfo): boolean => {
          const name: string = xmlLocalName(val.getName());
          if (ev === xml.EventType.START_TAG) {
            if (++nodes > MAX_XML_NODES || stack.length >= MAX_XML_DEPTH) {
              throw new NetworkFailure(NetworkFailureKind.XML, 'WebDAV 目录 XML 深度或节点数超限');
            }
            stack.push(name);
            if (name === 'response') { current = new WebDavXmlEntry(); }
            else if (name === 'collection' && stack.indexOf('resourcetype') >= 0 && current !== undefined) { current.isDir = true; }
          } else if (ev === xml.EventType.TEXT && current !== undefined && stack.length > 0) {
            const p: string = stack[stack.length - 1];
            const chunk: string = val.getText();
            if (p === 'href') { current.href += chunk; }
            else if (p === 'displayname') { current.displayName += chunk; }
            else if (p === 'getcontenttype') { current.contentType += chunk; }
            else if (p === 'getlastmodified') { current.lastModified += chunk; }
            else if (p === 'getcontentlength') { current.contentLength += chunk; }
          } else if (ev === xml.EventType.END_TAG) {
            if (name === 'response' && current !== undefined) { rawEntries.push(current); current = undefined; }
            if (stack.length > 0 && stack[stack.length - 1] === name) { stack.pop(); }
          }
          return true;
        }
      });
    } catch (err) {
      if (err instanceof NetworkFailure) { throw err; }
      throw new NetworkFailure(NetworkFailureKind.XML, 'WebDAV 目录 XML 解析失败');
    }
    return WebDavClient.finalizeEntries(rawEntries, directoryUrl);
  }

  private static finalizeEntries(rawEntries: WebDavXmlEntry[], directoryUrl: string): RemoteEntry[] {
    let base: url.URL;
    try { base = new url.URL(directoryUrl); } catch (_err) { throw new NetworkFailure(NetworkFailureKind.PARSE, 'WebDAV 目录地址无效'); }
    const decodedRoot: string | undefined = strictDecode(base.pathname);
    if (decodedRoot === undefined) { throw new NetworkFailure(NetworkFailureKind.PARSE, 'WebDAV 目录地址无效'); }
    const rootPath: string = decodedRoot.endsWith('/') ? decodedRoot : decodedRoot + '/';
    const entries: RemoteEntry[] = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < rawEntries.length && entries.length < MAX_ENTRIES; i++) {
      const raw: WebDavXmlEntry = rawEntries[i];
      const href: string = raw.href.trim();
      if (href.length === 0) { continue; }
      let resolved: url.URL;
      try { resolved = new url.URL(href, directoryUrl); } catch (_err) { continue; }
      if (!WebDavClient.isSameOrigin(base, resolved) || resolved.username.length > 0 ||
        resolved.password.length > 0 || resolved.href.indexOf('#') >= 0) { continue; }
      const decodedPath: string | undefined = strictDecode(resolved.pathname);
      if (decodedPath === undefined || !pathTraversalSafe(decodedPath) ||
        !decodedPath.startsWith(rootPath) || decodedPath === rootPath || seen.has(resolved.href)) { continue; }
      seen.add(resolved.href);
      const isDir: boolean = raw.isDir || resolved.pathname.endsWith('/');
      let name: string = raw.displayName.trim();
      if (name.length === 0) {
        const trimmed: string = decodedPath.endsWith('/') ? decodedPath.substring(0, decodedPath.length - 1) : decodedPath;
        name = trimmed.substring(trimmed.lastIndexOf('/') + 1) || decodedPath;
      }
      const entry: RemoteEntry = new RemoteEntry();
      entry.id = resolved.href; entry.name = name; entry.url = resolved.href; entry.path = decodedPath; entry.isDir = isDir;
      const sz: number = raw.contentLength.length > 0 ? Number(raw.contentLength) : -1;
      entry.size = Number.isFinite(sz) ? sz : -1;
      const mt: number = raw.lastModified.length > 0 ? Date.parse(raw.lastModified) : -1;
      entry.mtimeMs = Number.isFinite(mt) ? mt : -1;
      entry.mime = raw.contentType.trim();
      entry.playable = !isDir && isPlayableMedia(name, entry.mime, '', '');
      if (!isDir && !entry.playable) { entry.unsupportedReason = unsupportedReason(name, entry.mime, ''); }
      entries.push(entry);
    }
    entries.sort((l: RemoteEntry, r: RemoteEntry): number => {
      if (l.isDir !== r.isDir) { return l.isDir ? -1 : 1; }
      const a: string = l.name.toLowerCase(); const b: string = r.name.toLowerCase();
      return a < b ? -1 : (a > b ? 1 : 0);
    });
    return entries;
  }

  static async probe(file: WebDavRequest, isCurrent: () => boolean): Promise<HttpRangeInfo> {
    const headers: Record<string, string> = WebDavClient.baseHeaders(file);
    headers['Accept-Encoding'] = 'identity';
    try {
      const head: WebDavProbeResponse = await WebDavClient.readProbe(file, headers, false, isCurrent);
      if (head.status === 401 || head.status === 403 || head.status === 404 || (head.status >= 300 && head.status < 400)) {
        WebDavClient.throwForStatus(head.status, httpHeader(head.headers, 'www-authenticate'));
      }
      const length: number = parseHttpLength(httpHeader(head.headers, 'content-length'));
      if (head.status === 200 && length > 0) {
        return new HttpRangeInfo(head.status, length, httpHeader(head.headers, 'accept-ranges').toLowerCase() === 'bytes',
          httpHeader(head.headers, 'content-type'));
      }
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) { throw err as Error; }
      if ((err as BusinessError).code === 2300047) { WebDavClient.throwForStatus(302, ''); }
    }
    headers['Range'] = 'bytes=0-0';
    try {
      const res: WebDavProbeResponse = await WebDavClient.readProbe(file, headers, true, isCurrent);
      if (res.status !== 200 && res.status !== 206) {
        WebDavClient.throwForStatus(res.status, httpHeader(res.headers, 'www-authenticate'));
      }
      const cl: string = httpHeader(res.headers, 'content-length');
      let length: number = parseHttpLength(cl);
      if (res.status === 206) {
        const range: HttpContentRange | undefined = parseHttpContentRange(httpHeader(res.headers, 'content-range'));
        if (range === undefined || range.start !== 0 || range.end !== 0 || (cl.length > 0 && length !== 1)) {
          throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器返回的文件范围无效，无法播放');
        }
        length = range.total;
      }
      if (length <= 0) { throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器未返回文件大小，暂不支持播放'); }
      return new HttpRangeInfo(res.status, length, res.status === 206, httpHeader(res.headers, 'content-type'));
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) { throw err as Error; }
      const code: number = (err as BusinessError).code;
      if (code === 2300047) { WebDavClient.throwForStatus(302, ''); }
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        code === 2300028 || code === 1007900028 ? '连接超时，请检查网络' : '无法读取 WebDAV 文件信息', code);
    }
  }

  private static async readProbe(file: WebDavRequest, headers: Record<string, string>,
    range: boolean, isCurrent: () => boolean): Promise<WebDavProbeResponse> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    if (!consent.isCurrent(file.networkEpoch)) { throw new NetworkConsentError(); }
    if (!isCurrent()) { throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消'); }
    if (deviceInfo.sdkApiVersion >= 23) {
      const res: http.HttpResponse = await requestWithConsent(file.url, {
        method: range ? http.RequestMethod.GET : http.RequestMethod.HEAD, header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 8000, readTimeout: 8000,
        usingCache: false, usingProxy: false, maxLimit: MAX_PROBE_BYTES, maxRedirects: 0
      }, file.networkEpoch);
      return new WebDavProbeResponse(res.responseCode as number, res.header);
    }
    let bytes: number = 0; let capped: boolean = false; let status: number = 0;
    let resHeaders: rcp.ResponseHeaders | undefined = undefined;
    const session: rcp.Session = openWebDavSession({ connectMs: 8000, transferMs: 8000 }, {
      onStatusCodeReceive: (c: number): void => { status = c; if (c < 200) { resHeaders = undefined; } },
      onHeaderReceive: (h: rcp.ResponseHeaders): void => { if (status === 0 || status >= 200) { resHeaders = h; } },
      onDataReceive: (d: ArrayBuffer): number => { bytes += d.byteLength; capped = bytes > MAX_PROBE_BYTES; return capped ? 0 : d.byteLength; }
    });
    let closed: boolean = false;
    const close = (): void => { if (!closed) { closed = true; session.close(); } };
    const unsubscribe: () => void = consent.onRevoked(close);
    try {
      const res: rcp.Response = await session.fetch(new rcp.Request(file.url, range ? 'GET' : 'HEAD', headers));
      if (!consent.isCurrent(file.networkEpoch)) { throw new NetworkConsentError(); }
      return new WebDavProbeResponse(res.statusCode, res.headers);
    } catch (err) {
      if (!consent.isCurrent(file.networkEpoch)) { throw new NetworkConsentError(); }
      if (capped && status >= 200 && resHeaders !== undefined) { return new WebDavProbeResponse(status, resHeaders); }
      throw err as Error;
    } finally { unsubscribe(); close(); }
  }
}
