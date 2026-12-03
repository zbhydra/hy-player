/**
 * WebDAV browser for API23+ (`@ohos.net.http` customMethod: PROPFIND).
 *
 * API20-22 do not expose customMethod; callers must show the "6.1+" gate and
 * keep the entry unavailable (docs/research/08-network-sources.md N-08).
 *
 * The response is parsed with XmlPullParser (ignoreNameSpace=true,
 * supportDoctype=false) after a byte-level DTD/ENTITY pre-scan. Only hrefs
 * under the configured root are accepted; parent traversal is rejected.
 */

import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { url, util, xml } from '@kit.ArkTS';
import { CredentialStore } from './CredentialStore';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import {
  assertNoDtdOrEntities,
  HttpRangeInfo,
  isHttpUrl,
  isPlayableMedia,
  NetworkFailure,
  NetworkFailureKind,
  pathTraversalSafe,
  RemoteEntry,
  safeDecode,
  unsupportedReason,
  WebDavServerRecord,
  xmlLocalName
} from './NetworkTypes';
import { HttpContentRange, httpHeader, openWebDavSession, parseHttpContentRange, parseHttpLength } from './WebDavHttp';

const DOMAIN: number = 0x0000;
const TAG: string = 'WebDavClient';
const MAX_XML_BYTES: number = 10 * 1024 * 1024;
const MAX_ENTRIES: number = 5000;
const MAX_PROBE_BYTES: number = 8192;
const PROPFIND_BODY: string =
  '<?xml version="1.0" encoding="utf-8"?>' +
  '<d:propfind xmlns:d="DAV:"><d:allprop/></d:propfind>';

class WebDavXmlEntry {
  href: string = '';
  displayName: string = '';
  contentType: string = '';
  lastModified: string = '';
  contentLength: string = '';
  isDir: boolean = false;
}

export class WebDavRequest {
  readonly url: string;
  readonly pathname: string;
  readonly headers: Record<string, string>;
  readonly networkEpoch: number;

  constructor(target: url.URL, headers: Record<string, string>, networkEpoch: number) {
    this.url = target.href;
    this.pathname = target.pathname;
    this.headers = headers;
    this.networkEpoch = networkEpoch;
  }
}

class WebDavProbeResponse {
  readonly status: number;
  readonly headers: Object | undefined;

  constructor(status: number, headers: Object | undefined) {
    this.status = status;
    this.headers = headers;
  }
}

export class WebDavClient {
  static supportsBrowse(): boolean {
    return deviceInfo.sdkApiVersion >= 23;
  }

  static apiGateMessage(): string {
    return 'WebDAV 浏览需 HarmonyOS 6.1+（API23）；当前设备为 API' + deviceInfo.sdkApiVersion;
  }

  static async authorize(server: WebDavServerRecord, targetUrl: string, isCurrent: () => boolean):
    Promise<WebDavRequest> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const requireCurrent = (): void => {
      if (!consent.isCurrent(epoch)) {
        throw new NetworkConsentError();
      }
      if (!isCurrent()) {
        throw new NetworkFailure(NetworkFailureKind.CANCELLED, 'WebDAV 请求已取消');
      }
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
    } catch (err) {
      if (err instanceof NetworkFailure) {
        throw err;
      }
      throw new NetworkFailure(NetworkFailureKind.PARSE, 'WebDAV 地址无效');
    }
    const headers: Record<string, string> = {};
    if (server.username.length > 0) {
      let password: string | undefined;
      try {
        password = await CredentialStore.instance().getWebDav(server.id, isCurrent);
      } catch (err) {
        requireCurrent();
        throw new NetworkFailure(NetworkFailureKind.CREDENTIAL, '凭据不可用，请重新输入密码');
      }
      requireCurrent();
      if (password === undefined) {
        throw new NetworkFailure(NetworkFailureKind.CREDENTIAL, '凭据不可用，请重新输入密码');
      }
      const encoder: util.TextEncoder = new util.TextEncoder();
      const bytes: Uint8Array = encoder.encodeInto(server.username + ':' + password);
      headers['Authorization'] = 'Basic ' + new util.Base64Helper().encodeToStringSync(bytes);
    }
    return new WebDavRequest(target, headers, epoch);
  }

  private static isSameOrigin(origin: url.URL, target: url.URL): boolean {
    return origin.protocol === target.protocol && origin.hostname.length > 0 &&
      origin.hostname.toLowerCase() === target.hostname.toLowerCase() &&
      WebDavClient.effectivePort(origin) === WebDavClient.effectivePort(target);
  }

  private static effectivePort(target: url.URL): number {
    return target.port.length > 0 ? Number(target.port) : (target.protocol === 'https:' ? 443 : 80);
  }

  private static baseHeaders(source: WebDavRequest): Record<string, string> {
    const headers: Record<string, string> = {};
    const authorization: string | undefined = source.headers['Authorization'];
    if (authorization !== undefined) {
      headers['Authorization'] = authorization;
    }
    headers['Accept'] = 'application/xml, text/xml, */*';
    headers['User-Agent'] = 'HyPlayer/1.0 WebDAV';
    return headers;
  }

  private static resultText(response: http.HttpResponse): string {
    const result: string | Object | ArrayBuffer = response.result;
    if (typeof result === 'string') {
      return result;
    }
    if (result instanceof ArrayBuffer) {
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: false, ignoreBOM: true });
      return decoder.decodeToString(new Uint8Array(result));
    }
    if (result === undefined || result === null) {
      return '';
    }
    return JSON.stringify(result);
  }

  private static hasUnsupportedAuthChallenge(value: string): boolean {
    // Quoted values can contain commas. After excluding them, ignore comma-separated auth parameters.
    const parts: string[] = value.replace(/"(?:[^"\\]|\\.)*"/g, '""').split(',');
    const schemePattern: RegExp = /^([\w!#$%&'*+.^\x60|~-]+)(?=[ \t]|$)(?![ \t]*=)/;
    let hasChallenge: boolean = false;
    for (let i = 0; i < parts.length; i++) {
      const match: RegExpMatchArray | null = parts[i].trim().match(schemePattern);
      if (match !== null) {
        if (match[1].toLowerCase() === 'basic') {
          return false;
        }
        hasChallenge = true;
      }
    }
    return hasChallenge;
  }

  private static throwForStatus(status: number, wwwAuthenticate: string): void {
    if (status === 401) {
      if (WebDavClient.hasUnsupportedAuthChallenge(wwwAuthenticate)) {
        throw new NetworkFailure(NetworkFailureKind.AUTH_UNSUPPORTED,
          '请使用已启用 Basic 认证的 WebDAV 配置', status);
      }
      throw new NetworkFailure(NetworkFailureKind.AUTH, '认证失败，请检查用户名与密码', status);
    }
    if (status === 403) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '没有访问权限（403）', status);
    }
    if (status === 404) {
      throw new NetworkFailure(NetworkFailureKind.NOT_FOUND, '路径不存在（404）', status);
    }
    if (status === 405) {
      throw new NetworkFailure(NetworkFailureKind.NOT_WEBDAV, '服务器不支持 PROPFIND，可能不是标准 WebDAV', status);
    }
    if (status === 423) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '资源被锁定（423）', status);
    }
    if (status === 507) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '服务器存储空间不足（507）', status);
    }
    if (status >= 300 && status < 400) {
      throw new NetworkFailure(NetworkFailureKind.FORBIDDEN, '服务器返回重定向，已拒绝（Basic 不跨源）', status);
    }
    throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器返回 HTTP ' + status, status);
  }

  static async list(directory: WebDavRequest, isCurrent: () => boolean): Promise<RemoteEntry[]> {
    if (!WebDavClient.supportsBrowse()) {
      throw new NetworkFailure(NetworkFailureKind.API_UNSUPPORTED, WebDavClient.apiGateMessage());
    }
    try {
      const headers: Record<string, string> = WebDavClient.baseHeaders(directory);
      headers['Depth'] = '1';
      headers['Content-Type'] = 'application/xml; charset=utf-8';
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        customMethod: 'PROPFIND',
        header: headers,
        extraData: PROPFIND_BODY,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 15000,
        usingCache: false,
        usingProxy: false,
        maxLimit: MAX_XML_BYTES,
        maxRedirects: 0
      };
      if (!isCurrent()) {
        throw new NetworkFailure(NetworkFailureKind.CANCELLED, 'WebDAV 请求已取消');
      }
      const response: http.HttpResponse = await requestWithConsent(directory.url, options, directory.networkEpoch);
      const status: number = response.responseCode as number;
      if (status !== 207 && status !== 200) {
        WebDavClient.throwForStatus(status, httpHeader(response.header, 'www-authenticate'));
      }
      const text: string = WebDavClient.resultText(response);
      if (text.length === 0) {
        throw new NetworkFailure(NetworkFailureKind.PARSE, '服务器返回了空目录响应');
      }
      return WebDavClient.parseMultiStatus(text, directory.url);
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) {
        throw err as Error;
      }
      const e: BusinessError = err as BusinessError;
      if (e.code === 2300047) {
        WebDavClient.throwForStatus(302, '');
      }
      hilog.warn(DOMAIN, TAG, 'PROPFIND failed code=%{public}d', e.code);
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        e.code === 2300028 ? '连接超时，请检查服务器地址' : '无法连接 WebDAV 服务器', e.code);
    }
  }

  private static parseMultiStatus(text: string, directoryUrl: string): RemoteEntry[] {
    assertNoDtdOrEntities(text);
    if (text.length > MAX_XML_BYTES) {
      throw new NetworkFailure(NetworkFailureKind.XML, '目录响应超过 10 MB，已拒绝');
    }
    const rawEntries: WebDavXmlEntry[] = [];
    let current: WebDavXmlEntry | undefined = undefined;
    const stack: string[] = [];
    const encoder: util.TextEncoder = new util.TextEncoder();
    const bytes: Uint8Array = encoder.encodeInto(text);
    const parser: xml.XmlPullParser = new xml.XmlPullParser(bytes.buffer as ArrayBuffer, 'utf-8');
    const options: xml.ParseOptions = {
      supportDoctype: false,
      ignoreNameSpace: true,
      tokenValueCallbackFunction: (eventType: xml.EventType, value: xml.ParseInfo): boolean => {
        const name: string = xmlLocalName(value.getName());
        if (eventType === xml.EventType.START_TAG) {
          stack.push(name);
          if (name === 'response') {
            current = new WebDavXmlEntry();
          } else if (name === 'collection' && stack.indexOf('resourcetype') >= 0 &&
            current !== undefined) {
            current.isDir = true;
          }
        } else if (eventType === xml.EventType.TEXT) {
          if (current !== undefined && stack.length > 0) {
            const parent: string = stack[stack.length - 1];
            const chunk: string = value.getText();
            if (parent === 'href') {
              current.href += chunk;
            } else if (parent === 'displayname') {
              current.displayName += chunk;
            } else if (parent === 'getcontenttype') {
              current.contentType += chunk;
            } else if (parent === 'getlastmodified') {
              current.lastModified += chunk;
            } else if (parent === 'getcontentlength') {
              current.contentLength += chunk;
            }
          }
        } else if (eventType === xml.EventType.END_TAG) {
          if (name === 'response' && current !== undefined) {
            rawEntries.push(current);
            current = undefined;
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
      throw new NetworkFailure(NetworkFailureKind.XML, 'WebDAV 目录 XML 解析失败');
    }
    return WebDavClient.finalizeEntries(rawEntries, directoryUrl);
  }

  private static finalizeEntries(rawEntries: WebDavXmlEntry[], directoryUrl: string): RemoteEntry[] {
    let base: url.URL;
    try {
      base = new url.URL(directoryUrl);
    } catch (err) {
      throw new NetworkFailure(NetworkFailureKind.PARSE, 'WebDAV 目录地址无效');
    }
    let rootPath: string = safeDecode(base.pathname);
    if (!rootPath.endsWith('/')) {
      rootPath += '/';
    }
    const entries: RemoteEntry[] = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    for (let i = 0; i < rawEntries.length && entries.length < MAX_ENTRIES; i++) {
      const raw: WebDavXmlEntry = rawEntries[i];
      const href: string = raw.href.trim();
      if (href.length === 0) {
        continue;
      }
      let resolved: url.URL;
      try {
        resolved = new url.URL(href, directoryUrl);
      } catch (err) {
        continue;
      }
      if (!WebDavClient.isSameOrigin(base, resolved)) {
        hilog.warn(DOMAIN, TAG, 'href origin mismatch, dropped');
        continue;
      }
      if (resolved.username.length > 0 || resolved.password.length > 0) {
        hilog.warn(DOMAIN, TAG, 'href contains userinfo, dropped');
        continue;
      }
      if (resolved.href.indexOf('#') >= 0) {
        continue;
      }
      const encodedPath: string = resolved.pathname;
      const decodedPath: string = safeDecode(encodedPath);
      if (!pathTraversalSafe(decodedPath)) {
        hilog.warn(DOMAIN, TAG, 'href traversal, dropped');
        continue;
      }
      if (!decodedPath.startsWith(rootPath)) {
        hilog.warn(DOMAIN, TAG, 'href escaped root, dropped');
        continue;
      }
      if (decodedPath === rootPath) {
        // Depth:1 always includes the requested collection itself.
        continue;
      }
      const isDir: boolean = raw.isDir || encodedPath.endsWith('/');
      let name: string = raw.displayName.trim();
      if (name.length === 0) {
        let trimmed: string = decodedPath;
        if (trimmed.endsWith('/')) {
          trimmed = trimmed.substring(0, trimmed.length - 1);
        }
        const slash: number = trimmed.lastIndexOf('/');
        name = slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
      }
      if (name.length === 0) {
        name = decodedPath;
      }
      const entry: RemoteEntry = new RemoteEntry();
      entry.id = resolved.href;
      entry.name = name;
      entry.url = resolved.href;
      entry.path = decodedPath;
      entry.isDir = isDir;
      entry.size = raw.contentLength.length > 0 ? Number(raw.contentLength) : -1;
      if (!Number.isFinite(entry.size)) {
        entry.size = -1;
      }
      entry.mtimeMs = raw.lastModified.length > 0 ? Date.parse(raw.lastModified) : -1;
      if (!Number.isFinite(entry.mtimeMs)) {
        entry.mtimeMs = -1;
      }
      entry.mime = raw.contentType.trim();
      entry.playable = !isDir && isPlayableMedia(name, entry.mime, '', '');
      if (!isDir && !entry.playable) {
        entry.unsupportedReason = unsupportedReason(name, entry.mime, '');
      }
      if (seen.get(entry.url) === true) {
        continue;
      }
      seen.set(entry.url, true);
      entries.push(entry);
    }
    entries.sort((left: RemoteEntry, right: RemoteEntry): number => {
      if (left.isDir !== right.isDir) {
        return left.isDir ? -1 : 1;
      }
      const a: string = left.name.toLowerCase();
      const b: string = right.name.toLowerCase();
      if (a < b) {
        return -1;
      }
      if (a > b) {
        return 1;
      }
      return 0;
    });
    return entries;
  }

  /**
   * HEAD probe; falls back to GET Range: bytes=0-0. Never downloads the whole
   * file. Used to detect auth failures and Range support before playback.
   */
  static async probe(file: WebDavRequest, isCurrent: () => boolean): Promise<HttpRangeInfo> {
    const headers: Record<string, string> = WebDavClient.baseHeaders(file);
    headers['Accept-Encoding'] = 'identity';
    try {
      const head: WebDavProbeResponse = await WebDavClient.readProbe(file, headers, false, isCurrent);
      if (head.status === 401 || head.status === 403 || head.status === 404 ||
        (head.status >= 300 && head.status < 400)) {
        WebDavClient.throwForStatus(head.status, httpHeader(head.headers, 'www-authenticate'));
      }
      const length: number = parseHttpLength(httpHeader(head.headers, 'content-length'));
      if (head.status === 200 && length > 0) {
        return new HttpRangeInfo(head.status, length,
          httpHeader(head.headers, 'accept-ranges').toLowerCase() === 'bytes',
          httpHeader(head.headers, 'content-type'));
      }
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) {
        throw err as Error;
      }
      const e: BusinessError = err as BusinessError;
      if (e.code === 2300047) {
        WebDavClient.throwForStatus(302, '');
      }
      hilog.warn(DOMAIN, TAG, 'HEAD probe failed, trying Range GET');
    }

    headers['Range'] = 'bytes=0-0';
    try {
      const response: WebDavProbeResponse = await WebDavClient.readProbe(file, headers, true, isCurrent);
      const status: number = response.status;
      if (status !== 200 && status !== 206) {
        WebDavClient.throwForStatus(status, httpHeader(response.headers, 'www-authenticate'));
      }
      const contentLength: string = httpHeader(response.headers, 'content-length');
      let length: number = parseHttpLength(contentLength);
      if (status === 206) {
        const range: HttpContentRange | undefined =
          parseHttpContentRange(httpHeader(response.headers, 'content-range'));
        if (range === undefined || range.start !== 0 || range.end !== 0 ||
          (contentLength.length > 0 && length !== 1)) {
          throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器返回的文件范围无效，无法播放');
        }
        length = range.total;
      }
      if (length <= 0) {
        throw new NetworkFailure(NetworkFailureKind.NETWORK, '服务器未返回文件大小，暂不支持播放');
      }
      return new HttpRangeInfo(status, length, status === 206, httpHeader(response.headers, 'content-type'));
    } catch (err) {
      if (err instanceof NetworkFailure || err instanceof NetworkConsentError) {
        throw err as Error;
      }
      const e: BusinessError = err as BusinessError;
      if (e.code === 2300047) {
        WebDavClient.throwForStatus(302, '');
      }
      throw new NetworkFailure(NetworkFailureKind.NETWORK,
        e.code === 2300028 || e.code === 1007900028 ? '连接超时，请检查网络' : '无法读取 WebDAV 文件信息', e.code);
    }
  }

  private static async readProbe(file: WebDavRequest, headers: Record<string, string>,
    range: boolean, isCurrent: () => boolean): Promise<WebDavProbeResponse> {
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    if (!consent.isCurrent(file.networkEpoch)) {
      throw new NetworkConsentError();
    }
    if (!isCurrent()) {
      throw new NetworkFailure(NetworkFailureKind.CANCELLED, '播放请求已取消');
    }
    if (deviceInfo.sdkApiVersion >= 23) {
      const response: http.HttpResponse = await requestWithConsent(file.url, {
        method: range ? http.RequestMethod.GET : http.RequestMethod.HEAD,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 8000,
        readTimeout: 8000,
        usingCache: false,
        usingProxy: false,
        maxLimit: MAX_PROBE_BYTES,
        maxRedirects: 0
      }, file.networkEpoch);
      return new WebDavProbeResponse(response.responseCode as number, response.header);
    }

    // NetStack cannot disable redirects before API 23.
    let bytes: number = 0;
    let capped: boolean = false;
    let status: number = 0;
    let responseHeaders: rcp.ResponseHeaders | undefined = undefined;
    const events: rcp.HttpEventsHandler = {
      onStatusCodeReceive: (code: number): void => {
        status = code;
        if (code < 200) {
          responseHeaders = undefined;
        }
      },
      onHeaderReceive: (received: rcp.ResponseHeaders): void => {
        if (status === 0 || status >= 200) {
          responseHeaders = received;
        }
      },
      onDataReceive: (data: ArrayBuffer): number => {
        bytes += data.byteLength;
        capped = bytes > MAX_PROBE_BYTES;
        return capped ? 0 : data.byteLength;
      }
    };
    const session: rcp.Session = openWebDavSession({ connectMs: 8000, transferMs: 8000 }, events);
    let closed: boolean = false;
    const close = (): void => {
      if (!closed) {
        closed = true;
        session.close();
      }
    };
    const unsubscribe: () => void = consent.onRevoked(close);
    try {
      const response: rcp.Response = await session.fetch(new rcp.Request(file.url, range ? 'GET' : 'HEAD', headers));
      if (!consent.isCurrent(file.networkEpoch)) {
        throw new NetworkConsentError();
      }
      return new WebDavProbeResponse(response.statusCode, response.headers);
    } catch (err) {
      if (!consent.isCurrent(file.networkEpoch)) {
        throw new NetworkConsentError();
      }
      if (capped && status >= 200 && responseHeaders !== undefined) {
        return new WebDavProbeResponse(status, responseHeaders);
      }
      throw err as Error;
    } finally {
      unsubscribe();
      close();
    }
  }
}
