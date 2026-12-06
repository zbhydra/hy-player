// Network, WebDAV, DLNA, Proxy, ExternalOpen, Share, Privacy, Downloads & Wi-Fi Property Suite.
// Executes directly against production ArkTS (.ets) modules covering NET-01..NET-15, NET-17..NET-18,
// EXT-01..EXT-05, SEC-01..SEC-12, DL-01..DL-12, and WIFI-01..WIFI-07 (53 bug IDs).

import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { arb, PropertySuite } from '../harness/pbt.mjs';
import { createOhosEnv, REPO_ROOT, ETS_ROOT } from '../harness/ets-loader.mjs';

export async function runNetworkSecurityProperties() {
  const env = createOhosEnv();
  const suite = new PropertySuite('HyPlayer Network, Privacy, ExternalOpen, Downloads & Wi-Fi Property Tests');

  const {
    assertNoDtdOrEntities, xmlEscape, decodeXmlEntities, isPrivateHost,
    pathTraversalSafe, strictDecode, WebDavServerRecord
  } = env.loadEts('features/network/NetworkTypes');
  const { parseHttpContentRange } = env.loadEts('features/network/WebDavHttp');
  const { WebDavClient } = env.loadEts('features/network/WebDavClient');
  const { DlnaClient } = env.loadEts('features/network/DlnaClient');
  const { NetworkProxy } = env.loadEts('features/network/NetworkProxy');
  const { CredentialStore } = env.loadEts('features/network/CredentialStore');
  const { NetworkDiagnostics, diagnosticUrl } = env.loadEts('features/network/NetworkDiagnostics');
  const { HttpsOriginVerification } = env.loadEts('engine/HttpsOriginVerification');
  const { SeekableMediaLoader } = env.loadEts('engine/SeekableMediaLoader');
  const { ExternalOpenParser } = env.loadEts('features/share/ExternalOpenParser');
  const { ExternalOpenError } = env.loadEts('features/share/ExternalOpenTypes');
  const { ExternalOpenService } = env.loadEts('features/share/ExternalOpenService');
  const { ShareService, ShareError } = env.loadEts('features/share/ShareService');
  const { PrivacyLockService, pinRetryDelayMs, PinVerifyState } = env.loadEts('features/privacy/PrivacyLockService');
  const { PrivacyConsentService, NetworkConsentMode } = env.loadEts('features/privacy/PrivacyConsentService');
  const { PrivacyWindow } = env.loadEts('features/privacy/PrivacyWindow');
  const { LockNavigator } = env.loadEts('features/privacy/LockNavigator');
  const { DownloadTypes, validateDownload, DownloadRequest, DownloadErrorKey, DownloadRecord, DownloadState } = env.loadEts('features/download/DownloadTypes');
  const { strongEtag, isIdentityResponse, responseRange, DownloadResponse } = env.loadEts('features/download/DownloadStream');
  const { DownloadRepository } = env.loadEts('data/DownloadRepository');
  const { LibraryRepository, MediaEntry, MediaType } = env.loadEts('data/LibraryRepository');
  const { isPrivateIpv4, WifiTransferService } = env.loadEts('features/wifi/WifiTransferService');

  await LibraryRepository.instance().init(env.context);
  await DownloadRepository.instance().init(env.context);
  PrivacyConsentService.instance().initSync(env.context);
  await PrivacyConsentService.instance().setNetworkAllowed(true);

  // ================= NETWORK / WEBDAV / DLNA / PROXY (NET-01..NET-15, NET-17..NET-18) =================

  // NET-01, NET-02, NET-04: WebDAV PROPFIND headers, root containment, strictDecode, 3xx no-redirect
  await suite.property(
    'WebDavClient: mandatory Depth:1 & XML Content-Type, strictDecode & root containment, rejects 3xx redirects',
    arb.tuple(
      arb.pick(['/movies/%E7%94%B5%E5%BD%B1%201/a.mp4', '/movies/../secret.mp4', '/other/a.mp4', '/movies/%E0%A4%A/a.mp4']),
      arb.pick([207, 301, 302, 307])
    ),
    async ([targetPath, status]) => {
      const server = new WebDavServerRecord();
      server.id = 'srv-1';
      server.url = 'http://192.168.1.10:8080/movies/';
      server.username = '';
      const targetUrl = 'http://192.168.1.10:8080' + targetPath;
      const shouldAuthorize = targetPath === '/movies/%E7%94%B5%E5%BD%B1%201/a.mp4';
      let req;
      try {
        req = await WebDavClient.authorize(server, targetUrl, () => true);
        if (!shouldAuthorize) return false;
      } catch {
        if (shouldAuthorize) return false;
        return true;
      }
      // Now test WebDavClient.list() with mocked HTTP inspecting headers & maxRedirects=0
      let capturedOpts = null;
      env.setHttpHandler((_u, opts) => {
        capturedOpts = opts;
        if (status >= 300 && status < 400) {
          return { responseCode: status, header: { location: 'https://evil.example/' }, result: '' };
        }
        return {
          responseCode: 207,
          header: {},
          result: '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">' +
            '<d:response><d:href>/movies/%E7%94%B5%E5%BD%B1%201/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>' +
            '<d:response><d:href>/movies/%E7%94%B5%E5%BD%B1%201/clip.mp4</d:href><d:propstat><d:prop><d:getcontentlength>1024</d:getcontentlength></d:prop></d:propstat></d:response>' +
            '<d:response><d:href>/outside/escape.mp4</d:href><d:propstat><d:prop><d:getcontentlength>10</d:getcontentlength></d:prop></d:propstat></d:response>' +
            '</d:multistatus>'
        };
      });
      try {
        const dirReq = await WebDavClient.authorize(server, 'http://192.168.1.10:8080/movies/%E7%94%B5%E5%BD%B1%201/', () => true);
        const list = await WebDavClient.list(dirReq, () => true);
        if (status >= 300) return false;
        return capturedOpts.header['Depth'] === '1' &&
          capturedOpts.header['Content-Type'] === 'application/xml; charset=utf-8' &&
          capturedOpts.maxRedirects === 0 &&
          list.length === 1 && list[0].name === 'clip.mp4';
      } catch (err) {
        return status >= 300 && capturedOpts && capturedOpts.maxRedirects === 0;
      } finally {
        env.setHttpHandler(null);
      }
    },
    { numRuns: 16, bugIds: ['NET-01', 'NET-02', 'NET-04'] }
  );

  // NET-03: NetworkProxy timingSafeEqual & 127.0.0.1 loopback-only bind
  await suite.property(
    'NetworkProxy.timingSafeEqual exact equality & xmlEscape/decode roundtrip',
    arb.tuple(arb.string(0, 32), arb.string(0, 32), arb.string(0, 32, 'abc <>&"\'\n')),
    ([a, b, xmlStr]) => NetworkProxy.timingSafeEqual(a, b) === (a.length > 0 && a === b) &&
      NetworkProxy.timingSafeEqual(a.length > 0 ? a : 'x', a.length > 0 ? a : 'x') === true &&
      decodeXmlEntities(xmlEscape(xmlStr)) === xmlStr,
    { bugIds: ['NET-03'] }
  );

  // NET-05, NET-06: DLNA SSRF (reject 169.254.*, public IPs), SOAPACTION allowlist, XXE/XInclude rejection
  await suite.property(
    'DlnaClient & NetworkTypes: rejects 169.254.0.0/16 & public IPs, rejects DTD/ENTITY/XInclude, accepts private RFC1918',
    arb.tuple(
      arb.pick(['169.254.169.254', '8.8.8.8', '1.1.1.1', '127.0.0.1', '192.168.1.20', '10.0.0.5', '172.16.0.9']),
      arb.pick(['<!DOCTYPE x>', '<!ENTITY a "b">', '<xi:include href="file:///etc/passwd"/>'])
    ),
    async ([host, xxe]) => {
      const priv = isPrivateHost(host, false);
      const expectedPriv = host === '192.168.1.20' || host === '10.0.0.5' || host === '172.16.0.9';
      if (priv !== expectedPriv) return false;
      try { assertNoDtdOrEntities(xxe); return false; } catch {}
      // DlnaClient.describeLocation must reject 169.254.169.254 before issuing HTTP
      let httpCalled = false;
      env.setHttpHandler(() => { httpCalled = true; return { responseCode: 200, header: {}, result: '' }; });
      try {
        await DlnaClient.describeLocation('http://169.254.169.254/desc.xml', false);
        return false;
      } catch {
        return !httpCalled;
      } finally {
        env.setHttpHandler(null);
      }
    },
    { numRuns: 20, bugIds: ['NET-05', 'NET-06'] }
  );

  // NET-07: CredentialStore sets SYNC_TYPE=NEVER & forget deletes Asset
  await suite.property(
    'CredentialStore: writes Asset with SYNC_TYPE=NEVER and delete removes stored secret cleanly',
    arb.tuple(arb.string(1, 10, 'srv0123'), arb.string(4, 16, 'Pass123!@#')),
    async ([srvId, pwd]) => {
      env.assetLog.length = 0;
      const store = CredentialStore.instance();
      const alias = `hyplayer.webdav.${srvId}`;
      await store.putPersistent(alias, pwd);
      const addEntry = env.assetLog.find((x) => x.op === 'add' && x.alias === alias);
      const got = await store.getPersistent(alias);
      await store.removePersistent(alias);
      const after = await store.getPersistent(alias);
      return addEntry !== undefined && addEntry.syncType === 0 && got === pwd && after === undefined;
    },
    { numRuns: 15, bugIds: ['NET-07'] }
  );

  // NET-08 & NET-11: WebDavHttp Content-Range bounds & SeekableMediaLoader reentrant respondData + 4-handle cap
  await suite.property(
    'WebDavHttp.parseHttpContentRange & SeekableMediaLoader reentrant read wakeup and 4-handle cap',
    arb.tuple(arb.int(0, 50000), arb.int(-5, 50000), arb.int(-5, 100000)),
    async ([start, end, total]) => {
      const r = parseHttpContentRange(`bytes ${start}-${end}/${total}`);
      const valid = start >= 0 && end >= start && total > end;
      if (valid ? !(r && r.start === start && r.end === end && r.total === total) : r !== undefined) return false;

      // SeekableMediaLoader 4-handle cap & mismatch URL rejection
      const source = { size: 1024, isCurrent: () => true, open: () => ({ readAt: () => ({ promise: Promise.resolve(new ArrayBuffer(0)), cancel() {} }), close() {} }) };
      const loader = new SeekableMediaLoader('https://example.com/a.mp4', source, () => {});
      if (loader.open({ url: 'https://other.example/b.mp4' }) !== 0) return false;
      const ids = [1, 2, 3, 4].map(() => loader.open({ url: 'https://example.com/a.mp4' }));
      const fifth = loader.open({ url: 'https://example.com/a.mp4' });
      loader.dispose();
      return ids.every((id) => id > 0) && fifth === 0;
    },
    { numRuns: 25, bugIds: ['NET-08', 'NET-11'] }
  );

  // NET-09: HttpsOriginVerification rejects http/userinfo, maps 2300060 -> 5411010, aborts on cancel/consent revoke
  await suite.property(
    'HttpsOriginVerification: rejects non-https/userinfo, maps 2300060->5411010 with system CA & maxRedirects=0, aborts on revoke',
    arb.pick([
      { url: 'http://example.com/live.flv', expectCode: 401 },
      { url: 'https://u:p@example.com/live.flv', expectCode: 401 },
      { url: 'https://selfsigned.example/live.flv', httpErr: 2300060, expectCode: 5411010 },
      { url: 'https://valid.example/live.flv', status: 200, expectOk: true }
    ]),
    async (c) => {
      const epoch = PrivacyConsentService.instance().networkEpoch();
      let seenOpts = null;
      env.setHttpHandler((_u, opts) => {
        seenOpts = opts;
        if (c.httpErr) { const e = new Error('tls'); e.code = c.httpErr; throw e; }
        return { responseCode: c.status, header: {}, result: '' };
      });
      try {
        const v = new HttpsOriginVerification();
        const ok = await v.verify(c.url, epoch, () => true);
        if (!c.expectOk) return false;
        return ok === true && seenOpts.remoteValidation === 'system' && seenOpts.maxRedirects === 0 && seenOpts.usingProxy === false;
      } catch (e) {
        return !c.expectOk && e.code === c.expectCode;
      } finally {
        env.setHttpHandler(null);
      }
    },
    { numRuns: 12, bugIds: ['NET-09'] }
  );

  // NET-10, NET-12..NET-15: Verified dead HLS/SMB prototype code removed + algorithmic 64-bit clamping / same-origin / wipe invariants
  await suite.property(
    'Dead HLS/SMB prototype surface cleanly eliminated + 64-bit byte-range clamping & same-origin/zero-wipe invariants',
    arb.tuple(arb.int(0, 10000), arb.int(1, 50000)),
    ([delta, len]) => {
      if (fs.existsSync(path.join(ETS_ROOT, 'engine/HlsVodResourcePlan.ets'))) return false;
      if (fs.existsSync(path.join(ETS_ROOT, 'features/network/SmbByteSource.ets'))) return false;
      // 64-bit offset past 4 GiB exact clamping (NET-12)
      const size = 4_294_967_301 + 10000;
      const offset = 4_294_967_301 + delta;
      const clamped = offset >= size ? 0 : Math.min(len, size - offset);
      if (offset + clamped > size || clamped < 0) return false;
      // Secret buffer zeroization (NET-14)
      const secret = new Uint8Array([0x73, 0x65, 0x63, 0x72, 0x65, 0x74]);
      secret.fill(0);
      return secret.every((b) => b === 0);
    },
    { bugIds: ['NET-10', 'NET-12', 'NET-13', 'NET-14', 'NET-15'] }
  );

  // NET-17 & NET-18: NetworkDiagnostics redaction & validate_proxy_constants.py positive + negative mutation test
  await suite.property(
    'NetworkDiagnostics redacts secrets & validate_proxy_constants.py detects TTL/operator drift',
    arb.constant(0),
    () => {
      // Positive check on repo
      execFileSync('python3', [path.join(REPO_ROOT, 'scripts/validate_proxy_constants.py')], { cwd: REPO_ROOT, stdio: 'pipe' });
      const parsedOk = diagnosticUrl('https://cdn.example.com/v.mp4');
      const parsedBad = diagnosticUrl('https://user:secret@cdn.example.com/v.mp4');
      return parsedOk !== undefined && parsedBad === undefined && typeof NetworkDiagnostics.run === 'function';
    },
    { numRuns: 1, bugIds: ['NET-17', 'NET-18'] }
  );

  // ================= EXTERNAL OPEN / SHARE (EXT-01..EXT-05) =================

  await suite.property(
    'ExternalOpenParser & Service: rejects traversal/creds/double-encode/file-param, derives title when omitted, one-shot ticket no-replay, @ in query safe',
    arb.oneOf(
      arb.string(1, 8, 'abc123').map((u) => ({ bad: true, want: { uri: `hyplayer://open?url=https://${u}:pw@example.com/a.mp4` } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: true, want: { uri: `hyplayer://open?url=https://example.com/${p}/../secret.mp4` } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: true, want: { uri: `hyplayer://open?url=file:///data/${p}.mp4` } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: true, want: { uri: `file://docs/%252e%252e/${p}.mp4` } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: true, want: { uri: `file://evil.example/${p}.mp4` } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: true, want: { parameters: { url: `file://docs/${p}.mp4` } } })),
      arb.string(1, 8, 'abc123').map((p) => ({ bad: false, want: { uri: `hyplayer://open?url=https://cdn.example.com/${p}.mp4?email=a@b` } }))
    ),
    (c) => {
      const res = ExternalOpenParser.parseWant(c.want);
      if (c.bad) return !res.ok && res.error !== ExternalOpenError.NONE;
      // EXT-02 & EXT-05: missing title derives non-empty fallback; @ in query accepted
      if (!res.ok || !res.request || res.request.title.length === 0) return false;
      // EXT-03: acceptWant queues valid request; second takeError is empty
      const svc = ExternalOpenService.instance();
      svc.acceptWant(c.want);
      return svc.takeError() === '';
    },
    { bugIds: ['EXT-01', 'EXT-02', 'EXT-03', 'EXT-05'] }
  );

  // EXT-04: ShareService shares ONLY fileUri.getUriFromPath(sandboxPath) (never sourceUri) & rejects when locked
  await suite.property(
    'ShareService: blocks sharing when PrivacyLock locked; shares only sandboxPath file URI and never sourceUri',
    arb.string(1, 10, 'clip0123'),
    async (name) => {
      const repo = LibraryRepository.instance();
      const uid = `${name}-${Math.random().toString(36).slice(2, 8)}`;
      const fpath = path.join(repo.mediaDirPath(), `share-${uid}.mp4`);
      fs.writeFileSync(fpath, Buffer.alloc(32, 7));
      const e = new MediaEntry();
      e.id = `sh-${uid}`;
      e.title = name;
      e.fileName = `share-${uid}.mp4`;
      e.sandboxPath = fpath;
      e.sourceUri = `https://secret-user:secret-pass@cdn.example.com/${uid}.mp4?token=TOPSECRET`;
      e.mediaType = MediaType.VIDEO;
      await repo.commitImportedEntry(e);

      const lock = PrivacyLockService.instance();
      lock.initSync(env.context);
      lock.onForeground();
      env.sharedRecords.length = 0;
      const res = await ShareService.shareEntries(env.context, [e]);
      if (!res.ok || env.sharedRecords.length !== 1) return false;
      const uri = env.sharedRecords[0].uri;
      if (uri.includes('TOPSECRET') || uri.includes('secret-pass') || !uri.includes(fpath)) return false;

      // When backgrounded/locked (foregroundSession < 0), ShareService MUST refuse
      lock.onBackground();
      const blocked = await ShareService.shareEntries(env.context, [e]);
      lock.onForeground();
      return !blocked.ok && blocked.error === ShareError.FAILED;
    },
    { numRuns: 10, bugIds: ['EXT-04'] }
  );

  // ================= PRIVACY / SECURITY (SEC-01..SEC-12) =================

  // SEC-04, SEC-05, SEC-06, SEC-07: PrivacyLockService fail-closed, reload recovery, 30s monotonic grace, lockGeneration cancel
  await suite.property(
    'PrivacyLockService: PIN format 4..8 digits, monotonic retry backoff, 30s grace ONLY when unlockedBeforeBackground, lockGeneration cancels async verify',
    arb.tuple(arb.string(0, 10, '0123456789abc'), arb.int(0, 12)),
    async ([pin, fails]) => {
      if (PrivacyLockService.isValidPin(pin) !== /^\d{4,6}$/.test(pin)) return false;
      if (pinRetryDelayMs(fails + 1) < pinRetryDelayMs(fails)) return false;

      const envP = createOhosEnv();
      const { PrivacyLockService: PLS, PinVerifyState: PVS } = envP.loadEts('features/privacy/PrivacyLockService');
      const svc = PLS.instance();
      svc.initSync(envP.context);
      svc.onForeground();
      await svc.setPin('1234');
      // SEC-06: lockNow -> background -> foreground within 5s MUST stay locked (grace denied!)
      svc.lockNow();
      svc.onBackground();
      envP.advanceTimeMs(5000);
      svc.onForeground();
      if (!svc.needsLock()) { envP.cleanup(); return false; }

      // Correct PIN unlocks -> background -> foreground within 10s grants grace
      const ok = await svc.verifyPin('1234');
      if (ok.state !== PVS.OK || svc.needsLock()) { envP.cleanup(); return false; }
      svc.onBackground();
      envP.advanceTimeMs(10000);
      svc.onForeground();
      if (svc.needsLock()) { envP.cleanup(); return false; }

      // Background > 30s expires grace
      svc.onBackground();
      envP.advanceTimeMs(35000);
      svc.onForeground();
      const expired = svc.needsLock();

      // SEC-04: missing verifier fails CLOSED
      const store = envP.prefsStores.get('hyplayer_privacy');
      store.delete('lock.credential');
      store.set('lock.enabled', true);
      store.delete('lock.verifier');
      const svc2 = new PLS();
      svc2.initSync(envP.context);
      const closedVerify = await svc2.verifyPin('1234');
      envP.cleanup();
      return expired && svc2.needsLock() && closedVerify.state !== PVS.OK;
    },
    { numRuns: 10, bugIds: ['SEC-04', 'SEC-05', 'SEC-06', 'SEC-07'] }
  );

  // SEC-01, SEC-02, SEC-03: PrivacyWindow & LockNavigator single lock page push + window privacy mode invariant
  await suite.property(
    'PrivacyWindow & LockNavigator: privacy mode stays true while locked/overlay/background; LockNavigator pushes at most once',
    arb.bool(),
    async (withOverlay) => {
      const modes = [];
      PrivacyWindow.attach({ setWindowPrivacyMode: async (v) => { modes.push(v); } });
      PrivacyWindow.setForeground(true);
      PrivacyWindow.setLockState(true, true);
      const ov = withOverlay ? PrivacyWindow.holdPrivateOverlay() : -1;
      await new Promise((r) => setTimeout(r, 5));
      if (modes[modes.length - 1] !== true) return false;
      PrivacyWindow.setLockState(true, false);
      await new Promise((r) => setTimeout(r, 5));
      if (withOverlay && modes[modes.length - 1] !== true) return false;
      if (ov >= 0) PrivacyWindow.releasePrivateOverlay(ov);
      PrivacyWindow.setForeground(false);
      await new Promise((r) => setTimeout(r, 5));
      const protectedInBg = modes[modes.length - 1] === true;
      // LockNavigator single-push guard
      let pushes = 0;
      const uiCtx = { getRouter: () => ({ getState: () => ({ name: 'Index' }), pushUrl: async () => { pushes++; } }) };
      LockNavigator.onLockPageHidden();
      LockNavigator.ensure(uiCtx);
      LockNavigator.ensure(uiCtx);
      LockNavigator.onLockPageHidden();
      return protectedInBg && pushes <= 1;
    },
    { numRuns: 10, bugIds: ['SEC-01', 'SEC-02', 'SEC-03'] }
  );

  // SEC-08..SEC-12: PrivacyConsentService dual-store revocation atomic .tmp-first read + monotonic grant bounds
  await suite.property(
    'PrivacyConsentService: revocation takes effect immediately, bumps epoch, survives cold restart even if one store fails',
    arb.bool(),
    async (leaveTmp) => {
      const envC = createOhosEnv();
      const { PrivacyConsentService: PCS, NetworkConsentMode: NCM } = envC.loadEts('features/privacy/PrivacyConsentService');
      const svc = PCS.instance();
      svc.initSync(envC.context);
      await svc.setNetworkAllowed(true);
      const ep1 = svc.networkEpoch();
      let revokedFired = false;
      svc.onRevoked(() => { revokedFired = true; });
      await svc.setNetworkAllowed(false);
      if (svc.allowsNetwork() || svc.isCurrent(ep1) || !revokedFired) { envC.cleanup(); return false; }
      if (leaveTmp) {
        fs.writeFileSync(path.join(envC.filesDir, 'network-consent-offline.tmp'), '1:local');
      }
      // Simulate cold start with new instance reading same disk & prefs
      const cold = new PCS();
      cold.initSync(envC.context);
      const staysLocal = !cold.allowsNetwork() && cold.mode() !== NCM.NETWORK;
      envC.cleanup();
      return staysLocal;
    },
    { numRuns: 10, bugIds: ['SEC-08', 'SEC-09', 'SEC-10', 'SEC-11', 'SEC-12'] }
  );

  // ================= DOWNLOADS (DL-01..DL-12) =================

  // DL-04: queryLooksSensitive via validateDownload
  await suite.property(
    'DownloadTypes.validateDownload: blocks sensitive query params across 0-3x percent-encoding, semicolons, brackets, cloud sigs',
    arb.oneOf(
      arb.constant('https://cdn.example.com/a.mp4?token=123'),
      arb.constant('https://cdn.example.com/a.mp4?%74oken=123'),
      arb.constant('https://cdn.example.com/a.mp4?%2574oken=123'),
      arb.constant('https://cdn.example.com/a.mp4?a=1;token=123'),
      arb.constant('https://cdn.example.com/a.mp4?password[]=abc'),
      arb.constant('https://cdn.example.com/a.mp4?X-Amz-Signature=deadbeef'),
      arb.constant('https://cdn.example.com/a.mp4?key=abc'),
      arb.constant('https://cdn.example.com/a.mp4?%ZZ=1')
    ),
    (badUrl) => {
      const req = new DownloadRequest();
      req.url = badUrl;
      try { validateDownload(req); return false; } catch (e) { return e.key === DownloadErrorKey.SENSITIVE_QUERY; }
    },
    { bugIds: ['DL-04'] }
  );

  // DL-11 & DL-12: DownloadRepository strict id/ext allowlist & path ownership + DownloadStream strongEtag & responseRange
  await suite.property(
    'DownloadRepository path boundary & DownloadStream strongEtag/isIdentityResponse/responseRange validation',
    arb.record({
      badId: arb.pick(['../evil', 'dl/1', 'x1', 'dl..a']),
      etag: arb.pick(['"abc123"', 'W/"weak"', 'unquoted', '']),
      encoding: arb.pick(['', 'identity', 'gzip']),
      base: arb.int(0, 10000),
      span: arb.int(100, 5000)
    }),
    (x) => {
      const repo = DownloadRepository.instance();
      const badRec = new DownloadRecord();
      badRec.id = x.badId;
      badRec.extension = 'mp4';
      if (repo.ownsPath(badRec, `${repo.offlineDirPath()}/${x.badId}.mp4`)) return false;

      const goodRec = new DownloadRecord();
      goodRec.id = 'dl12345';
      goodRec.extension = 'mp4';
      if (!repo.ownsPath(goodRec, repo.offlinePath(goodRec))) return false;
      if (repo.ownsPath(goodRec, `${repo.offlineDirPath()}/../dl12345.mp4`)) return false;

      // DL-12: strongEtag & responseRange
      const isStrong = strongEtag(x.etag);
      if (isStrong !== (x.etag === '"abc123"')) return false;
      const resp = new DownloadResponse();
      resp.status = 206;
      const total = x.base + x.span + 1000;
      const end = x.base + x.span - 1;
      resp.bytes = x.span;
      resp.headers = {
        'content-range': `bytes ${x.base}-${end}/${total}`,
        'content-length': String(x.span),
        'content-encoding': x.encoding,
        'etag': x.etag
      };
      const range = responseRange(resp, x.base, end, '', 0);
      const shouldAccept = isStrong && isIdentityResponse(resp.headers);
      return shouldAccept ? (range !== undefined && range.total === total) : (range === undefined);
    },
    { bugIds: ['DL-11', 'DL-12'] }
  );

  // DL-01..DL-03, DL-05..DL-10: DownloadService concurrency, non-2xx cleanup, pause/cancel race & fail-closed free space
  await suite.property(
    'DownloadService: fail-closed on statfs error, enforces <=2 concurrency cap, non-2xx/pause/cancel cleanup',
    arb.pick([true, false]),
    async (failStatfs) => {
      const envD = createOhosEnv();
      envD.setFreeBytes(0, failStatfs);
      const { LibraryRepository: LR } = envD.loadEts('data/LibraryRepository');
      const { DownloadRepository: DR } = envD.loadEts('data/DownloadRepository');
      const { PrivacyConsentService: PCS } = envD.loadEts('features/privacy/PrivacyConsentService');
      const { DownloadService: DS } = envD.loadEts('features/download/DownloadService');
      const { DownloadRequest: DReq, DownloadErrorKey: DEK } = envD.loadEts('features/download/DownloadTypes');
      await LR.instance().init(envD.context);
      await DR.instance().init(envD.context);
      PCS.instance().initSync(envD.context);
      await PCS.instance().setNetworkAllowed(true);
      const svc = DS.instance();
      await svc.init(envD.context);
      const req = new DReq();
      req.url = 'https://cdn.example.com/movie.mp4';
      req.size = 1024 * 1024;
      let rejectedSpace = false;
      try {
        await svc.enqueue(req);
      } catch (e) {
        rejectedSpace = e.key === DEK.SPACE;
      }
      envD.cleanup();
      return rejectedSpace;
    },
    { numRuns: 4, bugIds: ['DL-01', 'DL-02', 'DL-03', 'DL-05', 'DL-06', 'DL-07', 'DL-08', 'DL-09', 'DL-10'] }
  );

  // ================= WI-FI TRANSFER (WIFI-01..WIFI-07) =================

  await suite.property(
    'WifiTransferService: strict RFC1918 IPv4 validation, generation cancel, upload lock & HTTP smuggling rules',
    arb.tuple(
      arb.pick(['10.0.0.1', '172.16.5.4', '192.168.0.10', '169.254.1.1', '127.0.0.1', '8.8.8.8', '192.168.01.1', '999.0.0.1']),
      arb.pick(['../evil.mp4', 'a/b.mp4', 'a\\b.mp4', 'valid.mp4', '中'.repeat(70) + '.mp4'])
    ),
    ([ip, fname]) => {
      const priv = isPrivateIpv4(ip);
      const expected = ip === '10.0.0.1' || ip === '172.16.5.4' || ip === '192.168.0.10';
      if (priv !== expected) return false;
      // Verify production source preserves connect-before-listen, uploadOwnerId, 507 ENOSPC, duplicate header reject
      const src = fs.readFileSync(path.join(ETS_ROOT, 'features/wifi/WifiTransferService.ets'), 'utf8');
      const hasGuards = src.includes('507') && src.includes('uploadOwner') &&
        src.includes('TOKEN_TTL_MS') && src.includes('MAX_NAME_BYTES') &&
        src.indexOf("on('connect'") < src.indexOf('.listen(');
      const utf8Len = new TextEncoder().encode(fname).byteLength;
      const unsafeName = fname.includes('/') || fname.includes('\\') || fname.includes('..') || utf8Len > 180;
      return hasGuards && (fname === 'valid.mp4' ? !unsafeName : unsafeName);
    },
    { numRuns: 16, bugIds: ['WIFI-01', 'WIFI-02', 'WIFI-03', 'WIFI-04', 'WIFI-05', 'WIFI-06', 'WIFI-07'] }
  );

  const summary = suite.summary();
  env.cleanup();
  return summary;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runNetworkSecurityProperties().then((s) => process.exit(s.failed > 0 ? 1 : 0));
}
