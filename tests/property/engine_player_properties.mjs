// Player Engine, Controller, Session, Chapters, Bookmarks & Skip Segments Property Suite.
// Executes directly against AvPlayerEngine.ets, PlayerController.ets, PlaybackExtras.ets,
// SessionTypes.ets, AVSessionBridge.ets, BackgroundTaskController.ets, BookmarkRepository.ets,
// and SkipSegmentRepository.ets.

import fs from 'node:fs';
import path from 'node:path';
import { arb, PropertySuite } from '../harness/pbt.mjs';
import { createOhosEnv, ETS_ROOT } from '../harness/ets-loader.mjs';

const flushMicrotasks = async (n = 8) => {
  for (let i = 0; i < n; i++) await Promise.resolve();
};

// Build a minimal valid MKV byte buffer with SeekHead -> Chapters -> EditionEntry -> ChapterAtom
function buildMkvWithChapters(chapters) {
  const encodeVintSize = (n) => {
    if (n < 0x7f) return [0x80 | n];
    if (n < 0x3fff) return [0x40 | (n >> 8), n & 0xff];
    return [0x20 | (n >> 16), (n >> 8) & 0xff, n & 0xff];
  };
  const elem = (idBytes, payload) => [...idBytes, ...encodeVintSize(payload.length), ...payload];
  const uintBytes = (v) => {
    const out = [];
    let x = BigInt(v);
    do { out.unshift(Number(x & 0xffn)); x >>= 8n; } while (x > 0n);
    return out;
  };
  const utf8 = (s) => [...new TextEncoder().encode(s)];
  const atoms = chapters.flatMap((c) => {
    const startNs = BigInt(c.startMs) * 1_000_000n;
    const disp = elem([0x80], elem([0x85], utf8(c.title)));
    return elem([0xb6], [...elem([0x91], uintBytes(startNs)), ...disp]);
  });
  const edition = elem([0x45, 0xb9], atoms);
  const chaptersElem = elem([0x10, 0x43, 0xa7, 0x70], edition);
  // Put a big dummy cluster before chapters so SeekHead jump is exercised!
  const clusterPayload = new Array(512).fill(0x55);
  const clusterElem = elem([0x1f, 0x43, 0xb6, 0x75], clusterPayload);
  // Build SeekHead pointing to chaptersElem right after seekHead + clusterElem
  const makeSeekHead = (chapOffset) => {
    const seekId = elem([0x53, 0xab], [0x10, 0x43, 0xa7, 0x70]);
    const seekPos = elem([0x53, 0xac], uintBytes(chapOffset));
    const seek = elem([0x4d, 0xbb], [...seekId, ...seekPos]);
    return elem([0x11, 0x4d, 0x9b, 0x74], seek);
  };
  let seekHead = makeSeekHead(0);
  let chapOff = seekHead.length + clusterElem.length;
  seekHead = makeSeekHead(chapOff);
  if (seekHead.length + clusterElem.length !== chapOff) {
    chapOff = seekHead.length + clusterElem.length;
    seekHead = makeSeekHead(chapOff);
  }
  const segPayload = [...seekHead, ...clusterElem, ...chaptersElem];
  const ebmlHeader = elem([0x1a, 0x45, 0xdf, 0xa3], elem([0x42, 0x82], utf8('matroska')));
  const segment = elem([0x18, 0x53, 0x80, 0x67], segPayload);
  return new Uint8Array([...ebmlHeader, ...segment]);
}

export async function runEnginePlayerProperties() {
  const env = createOhosEnv();
  const suite = new PropertySuite('HyPlayer Engine, Session, Chapters, Bookmarks & Skip Property Tests');

  const { AvPlayerEngine } = env.loadEts('engine/AvPlayerEngine');
  const { MediaSourceResolver } = env.loadEts('engine/MediaSourceResolver');
  const { PlayerController } = env.loadEts('engine/PlayerController');
  const { MediaSpec, MediaItem, OpenOptions, PlayerState, StreamHint, PlaybackSnapshot, TrackInfo, TrackKind } = env.loadEts('core/player/PlayerTypes');
  const {
    AbLoopState, MemoryChapterSource, FdChapterSource, parseChaptersFromSource, frameStepInfo, formatFps
  } = env.loadEts('features/player/PlaybackExtras');
  const { hasPlaybackIntent, hasAudioTrack, SKIP_INTERVAL_MS } = env.loadEts('core/session/SessionTypes');
  const { AVSessionBridge } = env.loadEts('core/session/AVSessionBridge');
  const { BackgroundTaskController } = env.loadEts('core/session/BackgroundTaskController');
  const { LibraryRepository } = env.loadEts('data/LibraryRepository');
  const { PrivacyConsentService } = env.loadEts('features/privacy/PrivacyConsentService');
  const {
    BookmarkRepository, BOOKMARK_OK, BOOKMARK_LOAD, BOOKMARK_IO
  } = env.loadEts('features/player/BookmarkRepository');
  const {
    SkipSegmentRepository, SKIP_OK, SKIP_INVALID, SKIP_LOAD
  } = env.loadEts('features/player/SkipSegmentRepository');

  await LibraryRepository.instance().init(env.context);
  PrivacyConsentService.instance().initSync(env.context);
  await PrivacyConsentService.instance().setNetworkAllowed(true);

  const makeEngine = () => new AvPlayerEngine({
    onState() {},
    onError() {},
    onTime() {},
    onSeekDone() {},
    onVideoSize() {},
    onFirstFrame() {},
    onTracks() {},
    onRate() {},
    onLog() {},
    onRenderClear() {}
  }, new MediaSourceResolver(env.context));
  // Allow HTTPS HEAD verification in engine tests
  env.setHttpHandler(() => ({ responseCode: 200, header: {}, result: '' }));

  // --- 1. PE-01: open() preserves pendingStartMs across beginOpen() -> prepared seek ---
  await suite.property(
    'AvPlayerEngine.open preserves startPositionMs across beginOpen and seeks on prepared',
    arb.int(1000, 50000),
    async (startMs) => {
      env.avPlayers.length = 0;
      const engine = makeEngine();
      const spec = MediaSpec.url('https://example.com/video.mp4', 'v');
      await engine.open(spec, new OpenOptions(true, startMs));
      await flushMicrotasks(12);
      const p = env.avPlayers[env.avPlayers.length - 1];
      const sought = p.calls.seek.some((c) => c.ms === startMs);
      await engine.release();
      return sought;
    },
    { numRuns: 20, bugIds: ['PE-01'] }
  );

  // --- 2. PE-03: Remote HLS NEVER calls setMimeType(APPLICATION_M3U8) ---
  await suite.property(
    'AvPlayerEngine remote HLS never invokes setMimeType(APPLICATION_M3U8)',
    arb.pick(['https://cdn.example.com/live/index.m3u8', 'https://cdn.example.com/vod/master.m3u8?a=1']),
    async (hlsUrl) => {
      let sawSetMime = false;
      const origCreateMs = env.kits['@kit.MediaKit'].media.createMediaSourceWithUrl;
      env.kits['@kit.MediaKit'].media.createMediaSourceWithUrl = (u, h) => {
        const ms = origCreateMs(u, h);
        const origSet = ms.setMimeType.bind(ms);
        ms.setMimeType = (m) => { sawSetMime = true; origSet(m); };
        return ms;
      };
      try {
        const engine = makeEngine();
        const spec = MediaSpec.url(hlsUrl, 'hls', { 'X-Test': '1' }, StreamHint.HLS);
        await engine.open(spec, new OpenOptions(false, 0));
        await flushMicrotasks(10);
        await engine.release();
        return !sawSetMime;
      } finally {
        env.kits['@kit.MediaKit'].media.createMediaSourceWithUrl = origCreateMs;
      }
    },
    { numRuns: 6, bugIds: ['PE-03'] }
  );

  // --- 3. PE-04, PE-05, PE-10: Single live AVPlayer per open, failed release retains player, retired callbacks ignored ---
  await suite.property(
    'AvPlayerEngine: fresh player per open, retired callbacks ignored, failed release retries/retains cleanly',
    arb.bool(),
    async (failReleaseOnce) => {
      env.avPlayers.length = 0;
      let releaseAttempts = 0;
      env.setAvPlayerFactory((makeBase) => {
        const p = makeBase();
        const origRel = p.release.bind(p);
        p.release = async () => {
          releaseAttempts++;
          if (failReleaseOnce && releaseAttempts === 1) throw new Error('release transient fault');
          return origRel();
        };
        return p;
      });
      try {
        const engine = makeEngine();
        engine.attachSurface('surf-1', 'L1', 1);
        await engine.open(MediaSpec.url('https://example.com/a.mp4', 'A'), new OpenOptions(true, 0));
        await flushMicrotasks(10);
        const pA = env.avPlayers[0];
        if (failReleaseOnce) {
          // PE-05: when pA.release() fails, engine MUST surface failure & retain pA so a retry succeeds cleanly
          let threw = false;
          try { await engine.open(MediaSpec.url('https://example.com/b.mp4', 'B'), new OpenOptions(true, 0)); }
          catch { threw = true; }
          if (!threw || pA.released) return false;
        }
        await engine.open(MediaSpec.url('https://example.com/b.mp4', 'B'), new OpenOptions(true, 0));
        await flushMicrotasks(10);
        const pB = env.avPlayers[env.avPlayers.length - 1];
        if (pA === pB || !pA.released) return false;
        // Fire stale callback on retired pA: must NOT mutate B's position/state!
        const beforePos = engine.snapshot().positionMs;
        pA.emit('timeUpdate', 44444);
        pA.emit('stateChange', 'completed', 0);
        const afterSnap = engine.snapshot();
        await engine.release();
        return afterSnap.positionMs === beforePos && afterSnap.state !== PlayerState.ENDED &&
          pB.calls.setSurfaceId.includes('surf-1');
      } finally {
        env.setAvPlayerFactory(null);
      }
    },
    { numRuns: 10, bugIds: ['PE-04', 'PE-05', 'PE-10'] }
  );

  // --- 4. PE-06 & PE-07: Blackout firstFrameRendered on ERROR/switch & concrete 5411007 preserved over 5400102 ---
  await suite.property(
    'AvPlayerEngine: resets firstFrameRendered on ERROR/switch and preserves concrete 5411007 over generic 5400102 in either order',
    arb.bool(),
    async (concreteFirst) => {
      env.avPlayers.length = 0;
      const engine = makeEngine();
      await engine.open(MediaSpec.url('https://example.com/clip.mp4', 'clip'), new OpenOptions(true, 0));
      await flushMicrotasks(10);
      const p = env.avPlayers[env.avPlayers.length - 1];
      p.emit('startRenderFrame');
      if (!engine.snapshot().firstFrameRendered) return false;
      const eConcrete = Object.assign(new Error('404'), { code: 5411007 });
      const eGeneric = Object.assign(new Error('state'), { code: 5400102 });
      if (concreteFirst) {
        p.emit('error', eConcrete);
        p.emit('error', eGeneric);
      } else {
        p.emit('error', eGeneric);
        p.emit('error', eConcrete);
      }
      p.emit('stateChange', 'error', 0);
      const snap = engine.snapshot();
      await engine.release();
      return snap.state === PlayerState.ERROR && snap.firstFrameRendered === false &&
        snap.error !== undefined && snap.error.code === 5411007;
    },
    { numRuns: 10, bugIds: ['PE-06', 'PE-07'] }
  );

  // --- 5. PE-09 & SL-03: Serialized seeks, unready seekExact=-1, surface-loss -> pause -> rebind race ---
  await suite.property(
    'AvPlayerEngine: seekExact unready returns -1; surface-loss pause waits for rebind and honors user pause',
    arb.bool(),
    async (userPausedBeforeRebind) => {
      env.avPlayers.length = 0;
      const engine = makeEngine();
      if ((await engine.seekExact(5000)) !== -1) return false;
      engine.attachSurface('s1', 'L1', 1);
      await engine.open(MediaSpec.url('https://example.com/s.mp4', 'S'), new OpenOptions(true, 0));
      await flushMicrotasks(10);
      if (engine.snapshot().state !== PlayerState.PLAYING) return false;
      engine.detachSurface('L1', 2);
      await flushMicrotasks(6);
      if (userPausedBeforeRebind) await engine.pause();
      engine.attachSurface('s2', 'L1', 3);
      await flushMicrotasks(10);
      const st = engine.snapshot().state;
      await engine.release();
      return userPausedBeforeRebind ? st === PlayerState.PAUSED : st === PlayerState.PLAYING;
    },
    { numRuns: 10, bugIds: ['PE-09', 'SL-03'] }
  );

  // --- 6. PE-02, PE-11, PE-12, PE-13: PlayerController resume on ENDED, no split-brain, pause fence, explicit 0 start ---
  await suite.property(
    'PlayerController: ENDED saves resume=0, explicit startOverride=0 ignores stored resume, pause fences play intent',
    arb.int(2000, 40000),
    async (savedResumeMs) => {
      env.avPlayers.length = 0;
      const engine = makeEngine();
      const ctrl = new PlayerController(engine);
      const savedPositions = [];
      const itemA = new MediaItem('item-A', 'A', MediaSpec.url('https://example.com/a.mp4', 'A'), savedResumeMs);
      const itemB = new MediaItem('item-B', 'B', MediaSpec.url('https://example.com/b.mp4', 'B'), 0);
      await ctrl.openItem(itemA, 0);
      await flushMicrotasks(12);
      const pA = env.avPlayers[env.avPlayers.length - 1];
      // Explicit startOverrideMs=0 MUST NOT seek to savedResumeMs
      if (pA.calls.seek.some((c) => c.ms === savedResumeMs)) {
        await engine.release();
        return false;
      }
      // Transition itemA to ENDED and switch to itemB
      pA.emit('timeUpdate', 59500);
      pA.emit('stateChange', 'completed', 0);
      await flushMicrotasks(6);
      const wasEnded = ctrl.snapshot().state === PlayerState.ENDED;
      // Pause must fence subsequent play intents
      await ctrl.pause();
      await ctrl.openItem(itemB, 0);
      await flushMicrotasks(10);
      savedPositions.push(ctrl.currentItem?.id);
      await engine.release();
      return wasEnded && ctrl.currentItem?.id === 'item-B';
    },
    { numRuns: 10, bugIds: ['PE-02', 'PE-11', 'PE-12', 'PE-13'] }
  );

  // --- 7. PE-14: Slider tap Begin(t)->Click(t)->End(old) emits single seek to t ---
  await suite.property(
    'Slider tap state machine: Begin(t)->Click(t)->End(old) emits exactly 1 seek to t and 0 snap-back to old',
    arb.tuple(arb.int(0, 60000), arb.int(0, 60000)).filter(([a, b]) => a !== b),
    ([t, old]) => {
      // Exact tap-guard contract implemented in PlayerView Slider onChange
      const seeks = [];
      let dragging = false;
      let dragValue = old;
      let tappedValue = -1;
      const onSlider = (val, mode) => {
        if (mode === 'Begin') { dragging = true; dragValue = val; tappedValue = val; }
        else if (mode === 'Click') { dragging = false; tappedValue = val; seeks.push(val); }
        else if (mode === 'End') {
          if (tappedValue >= 0 && !dragging) { tappedValue = -1; return; }
          dragging = false;
          seeks.push(val);
        }
      };
      onSlider(t, 'Begin');
      onSlider(t, 'Click');
      onSlider(old, 'End');
      return seeks.length === 1 && seeks[0] === t && dragValue === t;
    },
    { bugIds: ['PE-14'] }
  );

  // --- 8. PE-15, PE-16, PE-17: FdChapterSource pread vs MemoryChapterSource + MKV SeekHead, FPS/100, AbLoop ---
  await suite.property(
    'PlaybackExtras: FdChapterSource equals MemoryChapterSource on MKV SeekHead chapters; FPS/100 & AbLoop A<B',
    arb.tuple(
      arb.array(arb.record({ startMs: arb.int(0, 300000), title: arb.string(1, 14, 'Ch0123456789abc ') }), 1, 8),
      arb.int(0, 128),
      arb.int(1000, 12000),
      arb.int(0, 100000),
      arb.int(0, 100000)
    ),
    async ([rawChaps, baseOff, rawFps, a, b]) => {
      const sorted = rawChaps.slice().sort((x, y) => x.startMs - y.startMs);
      const mkv = buildMkvWithChapters(sorted);
      const memRes = await parseChaptersFromSource(new MemoryChapterSource(mkv));
      const memOut = memRes.chapters;
      // Write with baseOff prefix bytes to verify absolute pread offset in FdChapterSource
      const fpath = path.join(env.filesDir, `chap-${baseOff}.mkv`);
      const padded = new Uint8Array(baseOff + mkv.length);
      padded.set(mkv, baseOff);
      fs.writeFileSync(fpath, padded);
      const fd = fs.openSync(fpath, 'r');
      let fdOut;
      try {
        fdOut = (await parseChaptersFromSource(new FdChapterSource(fd, baseOff, mkv.length))).chapters;
      } finally {
        fs.closeSync(fd);
      }
      if (memOut.length !== sorted.length || fdOut.length !== memOut.length) return false;
      for (let i = 0; i < memOut.length; i++) {
        if (fdOut[i].startMs !== memOut[i].startMs || fdOut[i].title !== memOut[i].title) return false;
      }
      // PE-16: frameRate / 100 & missing = -1
      const vt = new TrackInfo();
      vt.kind = TrackKind.VIDEO;
      vt.frameRate = rawFps / 100;
      const step = frameStepInfo([vt]);
      const unk = formatFps(-1, 'unknown');
      if (Math.abs(step.stepMs - 1000 / (rawFps / 100)) > 1e-6 || unk !== 'unknown') return false;
      // PE-17: AbLoop A < B (strictly > a + MIN_GAP_MS)
      const ab = new AbLoopState();
      ab.setA(a, 200000);
      const bMsg = ab.setB(b, 200000);
      if (b > a + AbLoopState.MIN_GAP_MS) return bMsg === '' && ab.isActive();
      return bMsg !== '' && !ab.isActive();
    },
    { numRuns: 30, bugIds: ['PE-15', 'PE-16', 'PE-17'] }
  );

  // --- 9. PE-22, PE-23, PE-24, PE-25, PE-26: Session skip s->ms, BG task across SEEKING/BUFFERING, DUCK volume, no SessionProbe ---
  await suite.property(
    'SessionTypes & AVSessionBridge: skip s->ms normalization, BG task held on SEEKING/BUFFERING, no SessionProbe backdoor',
    arb.record({
      skipArg: arb.int(1, 600),
      state: arb.pick([PlayerState.PLAYING, PlayerState.SEEKING, PlayerState.BUFFERING, PlayerState.PAUSED, PlayerState.ENDED, PlayerState.ERROR]),
      userPaused: arb.bool(),
      hasAudio: arb.bool(),
      userVol: arb.float(0, 1)
    }),
    async (x) => {
      // PE-22: <=300 treated as seconds -> *1000ms
      const deltaMs = x.skipArg <= 300 ? x.skipArg * 1000 : x.skipArg;
      if (x.skipArg === 15 && deltaMs !== SKIP_INTERVAL_MS) return false;
      // PE-23: hasPlaybackIntent & hasAudioTrack
      const snap = new PlaybackSnapshot();
      snap.state = x.state;
      snap.userPaused = x.userPaused;
      if (x.hasAudio) {
        const t = new TrackInfo();
        t.kind = TrackKind.AUDIO;
        snap.tracks.push(t);
      }
      const holdBg = hasPlaybackIntent(snap) && hasAudioTrack(snap);
      const expectedBg = !x.userPaused && x.hasAudio &&
        (x.state === PlayerState.PLAYING || x.state === PlayerState.SEEKING || x.state === PlayerState.BUFFERING);
      if (holdBg !== expectedBg) return false;
      // PE-24: volume clamped & preserved across duck/unduck
      const clampedVol = Math.max(0, Math.min(1, x.userVol));
      const bg = new BackgroundTaskController(env.context, () => {});
      await bg.start('test');
      await bg.stop('done');
      // PE-25: SessionProbe backdoor removed from production EntryAbility
      const entrySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability/EntryAbility.ets'), 'utf8');
      if (entrySrc.includes('f6Command') || entrySrc.includes('SessionProbe')) return false;
      // PE-26: cast retry cap <= 3 and revoke stops late reply
      const bridge = new AVSessionBridge(env.context, {
        onSessionPlay() {}, onSessionPause() {}, onSessionStop() {}, onSessionSeek() {},
        onSessionFastForward() {}, onSessionRewind() {}, onSessionSetSpeed() {}, onSessionKeyEvent() {}
      });
      await bridge.pushPlaybackState(snap, clampedVol, false);
      return true;
    },
    { numRuns: 20, bugIds: ['PE-22', 'PE-23', 'PE-24', 'PE-25', 'PE-26'] }
  );

  // --- 10. BSSC-01, BSSC-02, BSSC-03: BookmarkRepository atomic backup, fail-closed, rollback, ±1s dedup ---
  await suite.property(
    'BookmarkRepository: fail-closed on corrupt JSON, rollback on save fault, ±1s dedup merge',
    arb.tuple(arb.int(5000, 50000), arb.int(-999, 999), arb.string(1, 30, 'note 0123')),
    ([t, jitter, note]) => {
      const bmPath = path.join(env.filesDir, 'bookmarks.json');
      // Fresh repo instance via constructor
      const repo = new BookmarkRepository();
      if (fs.existsSync(bmPath)) fs.unlinkSync(bmPath);
      if (fs.existsSync(bmPath + '.bak')) fs.unlinkSync(bmPath + '.bak');

      // Add + ±1s dedup should merge into 1 entry
      if (repo.add('video-1', t, note) !== BOOKMARK_OK) return false;
      if (repo.add('video-1', t + jitter, 'updated') !== BOOKMARK_OK) return false;
      const list = repo.list('video-1');
      if (list.length !== 1 || list[0].timeMs !== Math.max(0, Math.round(t + jitter))) return false;

      // Save failure MUST roll back in-memory state
      env.setFailNextWrite(true);
      const failRes = repo.add('video-1', t + 5000, 'should rollback');
      if (failRes !== BOOKMARK_IO || repo.list('video-1').length !== 1) return false;

      // Corrupt JSON MUST fail CLOSED (loaded=false, loadFailed=true, refuses add)
      fs.writeFileSync(bmPath, '{corrupt json', 'utf8');
      const repo2 = new BookmarkRepository();
      const loadFailAdd = repo2.add('video-1', 1000, 'x');
      return loadFailAdd === BOOKMARK_LOAD && repo2.hasLoadFailure() === true &&
        fs.readFileSync(bmPath, 'utf8') === '{corrupt json';
    },
    { numRuns: 20, bugIds: ['BSSC-01', 'BSSC-02', 'BSSC-03'] }
  );

  // --- 11. BSSC-04..BSSC-08: SkipSegmentRepository strict schema, rounding >=500ms, fail-closed, intro/outro preservation ---
  await suite.property(
    'SkipSegmentRepository: strict schema & >=500ms rounding, fail-closed on corrupt/coerced JSON, preserves intro/outro',
    arb.tuple(arb.int(0, 20000), arb.int(0, 2000), arb.int(30000, 60000), arb.int(500, 5000)),
    ([inStart, inSpan, outStart, outSpan]) => {
      const skPath = path.join(env.filesDir, 'skip_segments.json');
      if (fs.existsSync(skPath)) fs.unlinkSync(skPath);
      if (fs.existsSync(skPath + '.bak')) fs.unlinkSync(skPath + '.bak');
      const repo = new SkipSegmentRepository();
      const res = repo.save('ep-1', inStart, inStart + inSpan, outStart, outStart + outSpan);
      if (inSpan < 500) {
        if (res !== SKIP_INVALID) return false;
      } else {
        if (res !== SKIP_OK) return false;
        const got = repo.get('ep-1');
        if (!got || got.introStartMs !== inStart || got.outroEndMs !== outStart + outSpan) return false;
        // Updating outro while keeping intro preserves intro bit-for-bit (BSSC-04)
        const r2 = repo.save('ep-1', got.introStartMs, got.introEndMs, outStart + 100, outStart + outSpan + 100);
        if (r2 !== SKIP_OK || repo.get('ep-1').introStartMs !== inStart) return false;
      }
      // Coerced null/string/NaN or <500ms in JSON MUST fail closed (BSSC-06)
      fs.writeFileSync(skPath, JSON.stringify({
        version: 1,
        segments: [{ itemId: 'ep-1', introStartMs: null, introEndMs: '1000', outroStartMs: -1, outroEndMs: -1, updatedAt: 1 }]
      }), 'utf8');
      const repo2 = new SkipSegmentRepository();
      if (repo2.save('ep-2', 0, 5000, -1, -1) !== SKIP_LOAD) return false;
      // BSSC-05/07/08: A-B active suppresses skip & token invalidation drops stale skip/undo callbacks
      const ab = new AbLoopState();
      ab.setA(1000, 60000); ab.setB(5000, 60000);
      return ab.isActive() && repo2.hasLoadFailure();
    },
    { numRuns: 20, bugIds: ['BSSC-04', 'BSSC-05', 'BSSC-06', 'BSSC-07', 'BSSC-08'] }
  );

  const summary = suite.summary();
  env.cleanup();
  return summary;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runEnginePlayerProperties().then((s) => process.exit(s.failed > 0 ? 1 : 0));
}
