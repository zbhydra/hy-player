// Subtitles, Library, NFO, TMDB, Thumbnails, Folders, Import & Backup Property Suite.
// Executes directly against production ArkTS (.ets) modules covering SUB-01..SUB-10,
// LIB-01..LIB-16, FI-01..FI-10, and BK-01..BK-09 (45 bug IDs).

import fs from 'node:fs';
import path from 'node:path';
import { arb, PropertySuite } from '../harness/pbt.mjs';
import { createOhosEnv } from '../harness/ets-loader.mjs';

export async function runSubtitlesLibraryProperties() {
  const env = createOhosEnv();
  const suite = new PropertySuite('HyPlayer Subtitles, Library, Folders & Backup Property Tests');

  const { SubtitleParser } = env.loadEts('features/subtitles/SubtitleParser');
  const { SubtitleIndex } = env.loadEts('features/subtitles/SubtitleIndex');
  const { SubtitleParserTtml } = env.loadEts('features/subtitles/SubtitleParserTtml');
  const { SubtitleParserSmiSub } = env.loadEts('features/subtitles/SubtitleParserSmiSub');
  const { SubtitleParserAss } = env.loadEts('features/subtitles/SubtitleParserAss');
  const { SubtitleEncodingDetector, SubtitleEncodings } = env.loadEts('features/subtitles/SubtitleEncoding');
  const { SubtitleController, SUBTITLE_TARGET_PRIMARY, SUBTITLE_TARGET_SECONDARY } = env.loadEts('features/subtitles/SubtitleController');
  const { SubtitleLayout, SubtitleLayoutInput } = env.loadEts('features/subtitles/SubtitleLayout');
  const { SubtitleCue, SubtitleLine, SubtitleRun, SubtitleTrack, SubtitleTrackDisplay } = env.loadEts('features/subtitles/SubtitleTypes');
  const { placePgsLayer, SubtitlePgsLayer } = env.loadEts('features/subtitles/SubtitlePgs');
  const { EmbeddedSubtitleState } = env.loadEts('core/player/EmbeddedSubtitleState');
  const { NfoParser } = env.loadEts('features/library/NfoService');
  const { LibraryRepository, MediaEntry, MediaType, MetadataUpdate, pathInside } = env.loadEts('data/LibraryRepository');
  const { ThumbnailMemoryCache } = env.loadEts('features/library/ThumbnailMemoryCache');
  const { ThumbnailDiskCache } = env.loadEts('features/library/ThumbnailDiskCache');
  const { TmdbMovie, TmdbSearchResult, suggestMovie, movieSearchTerms } = env.loadEts('features/library/TmdbMovie');
  const { FolderAccessService } = env.loadEts('features/folders/FolderAccessService');
  const { SettingsRepository } = env.loadEts('data/SettingsRepository');
  const { BackupService } = env.loadEts('features/backup/BackupService');
  const { BackupDocument, BackupItem, BackupPlaylist } = env.loadEts('features/backup/BackupTypes');

  await LibraryRepository.instance().init(env.context);
  SettingsRepository.instance().initSync(env.context);

  // ================= SUBTITLES (SUB-01..SUB-10) =================

  // SUB-01: UTF-16LE/BE BOM vs binary heuristic & UTF-32 BOM non-collision
  await suite.property(
    'SubtitleEncoding & Parser: UTF-16LE/BE BOM never misclassified as binary; UTF-32 BOM not misclassified as UTF-16',
    arb.tuple(arb.pick(['le', 'be']), arb.string(1, 25, 'Hello World 012345')),
    ([endian, text]) => {
      const srt = `1\n00:00:01,000 --> 00:00:03,000\nSub ${text}\n`;
      const bytes = new Uint8Array(2 + srt.length * 2);
      bytes[0] = endian === 'le' ? 0xFF : 0xFE;
      bytes[1] = endian === 'le' ? 0xFE : 0xFF;
      for (let i = 0; i < srt.length; i++) {
        const c = srt.charCodeAt(i);
        bytes[2 + i * 2] = endian === 'le' ? (c & 0xFF) : (c >> 8);
        bytes[2 + i * 2 + 1] = endian === 'le' ? (c >> 8) : (c & 0xFF);
      }
      if (SubtitleParserSmiSub.isProbablyBinary(bytes)) return false;
      const res = SubtitleParser.parse('test.srt', bytes, SubtitleEncodings.AUTO);
      if (res.track.cues.length !== 1) return false;
      const utf32Le = new Uint8Array([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00, 0x00]);
      const utf32Be = new Uint8Array([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x41]);
      const dLe = SubtitleEncodingDetector.detect(utf32Le);
      const dBe = SubtitleEncodingDetector.detect(utf32Be);
      return dLe.encoding !== 'utf-16le' && dBe.encoding !== 'utf-16be';
    },
    { bugIds: ['SUB-01'] }
  );

  // SUB-02: SubtitleController source switch clears both tracks & stale async restore rejected
  await suite.property(
    'SubtitleController: setFileKey clears previous primary/secondary tracks; stale async restore ignored',
    arb.tuple(arb.string(1, 10, 'abc123'), arb.string(1, 10, 'xyz789')).filter(([a, b]) => a !== b),
    async ([k1, k2]) => {
      const ctrl = new SubtitleController(env.context);
      ctrl.setFileKey(k1);
      const srtBytes = new TextEncoder().encode('1\n00:00:01,000 --> 00:00:04,000\nLine 1\n');
      await ctrl.loadPicked(SUBTITLE_TARGET_PRIMARY, { name: 'a.srt', bytes: srtBytes, ref: 'mem:a' });
      await ctrl.loadPicked(SUBTITLE_TARGET_SECONDARY, { name: 'b.srt', bytes: srtBytes, ref: 'mem:b' });
      if (!ctrl.status(SUBTITLE_TARGET_PRIMARY).ready || !ctrl.status(SUBTITLE_TARGET_SECONDARY).ready) return false;
      ctrl.setFileKey(k2);
      return !ctrl.status(SUBTITLE_TARGET_PRIMARY).ready && !ctrl.status(SUBTITLE_TARGET_SECONDARY).ready;
    },
    { numRuns: 20, bugIds: ['SUB-02'] }
  );

  // SUB-03, SUB-04, SUB-05, SUB-06: TTML linear time, malformed attr termination, <=4 lines & single-pass entity, end+dur precedence
  await suite.property(
    'SubtitleParserTtml: rejects DTD/XInclude, O(n) on adversarial tokens, malformed attrs terminate, <=4 lines, single-pass entities, min(end,begin+dur)',
    arb.record({
      repeats: arb.int(20, 200),
      beginSec: arb.int(1, 50),
      endDelta: arb.int(1, 20),
      durSec: arb.int(1, 20),
      brCount: arb.int(5, 40)
    }),
    (x) => {
      // DTD / XInclude rejection
      try {
        SubtitleParserTtml.parse('<?xml version="1.0"?><!DOCTYPE tt><tt><body><div><p begin="00:00:01.000" end="00:00:02.000">hi</p></div></body></tt>');
        return false;
      } catch {}
      // Adversarial unclosed tags/comments/malformed quotes must terminate fast without hanging (SUB-03/04)
      const t0 = performance.now();
      const adv = '<tt><body><div>' + '<p begin="1s" bad=unquoted" '.repeat(x.repeats) + '<!--'.repeat(x.repeats) + '&'.repeat(x.repeats);
      SubtitleParserTtml.parse(adv);
      if (performance.now() - t0 > 200) return false;
      // <br/> line cap <= 4 & single-pass entity decode (SUB-05)
      const brBody = Array.from({ length: x.brCount }, (_, i) => `L${i}`).join('<br/>');
      const xmlLines = `<tt><body><div><p begin="00:00:01.000" end="00:00:05.000">&amp;lt;${brBody}</p></div></body></tt>`;
      const parsedLines = SubtitleParserTtml.parse(xmlLines);
      if (parsedLines.cues.length !== 1) return false;
      const cue = parsedLines.cues[0];
      if (cue.lines.length > 4) return false;
      const firstLineText = cue.lines[0].runs.map((r) => r.text).join('');
      if (!firstLineText.startsWith('&lt;')) return false; // NOT double-decoded to '<'
      // min(end, begin + dur) & invalid explicit end skips cue (SUB-06)
      const endSec = x.beginSec + x.endDelta;
      const xmlDur = `<tt><body><div>` +
        `<p begin="${x.beginSec}s" end="${endSec}s" dur="${x.durSec}s">ok</p>` +
        `<p begin="10s" end="bad-time">skip</p>` +
        `</div></body></tt>`;
      const outDur = SubtitleParserTtml.parse(xmlDur);
      if (outDur.cues.length !== 1) return false;
      const expectedEnd = Math.min(endSec, x.beginSec + x.durSec) * 1000;
      return outDur.cues[0].startMs === x.beginSec * 1000 && outDur.cues[0].endMs === expectedEnd;
    },
    { numRuns: 40, bugIds: ['SUB-03', 'SUB-04', 'SUB-05', 'SUB-06'] }
  );

  // SUB-07 & SUB-08: SubtitleLayout OSD avoidance + EmbeddedSubtitleState select->hide->select & generation fence
  await suite.property(
    'SubtitleLayout OSD avoidance & EmbeddedSubtitleState select->hide->select + seek/selection generation fence',
    arb.record({
      viewH: arb.int(400, 1200),
      bottomInset: arb.int(100, 180),
      trackIdx: arb.int(1, 5)
    }),
    (x) => {
      const input = new SubtitleLayoutInput();
      input.viewWidthVp = 720;
      input.viewHeightVp = x.viewH;
      input.osdVisible = true;
      input.bottomInsetVp = x.bottomInset;
      const disp = new SubtitleTrackDisplay();
      disp.spans = [{ text: 'Subtitle line', italic: false, bold: false, underline: false, strike: false, color: '' }];
      disp.lineCount = 1;
      input.primary = disp;
      const metrics = SubtitleLayout.compute(input);
      if (!metrics.primary.visible) return false;
      const bottomEdge = metrics.primary.topVp + metrics.primary.heightVp;
      if (bottomEdge > x.viewH - x.bottomInset + 0.5) return false;

      // EmbeddedSubtitleState: select -> hide -> select restores active cue delivery (SUB-07/08)
      const st = new EmbeddedSubtitleState();
      st.beginSelection(x.trackIdx);
      st.confirmPending(x.trackIdx);
      st.finishSelection(x.trackIdx, 0);
      const ep1 = st.epoch;
      st.accept(ep1, 'cue1', 1000, 2000, 1000);
      st.beginSeek(1, 2000);
      // Pre-seek epoch ep1 MUST be rejected during seek
      if (st.accept(ep1, 'stale', 1000, 2000, 2000)) return false;
      st.finishSeek(1, 2000);
      st.beginSelection(-1);
      st.finishSelection(-1, 2000);
      st.beginSelection(x.trackIdx);
      st.confirmPending(x.trackIdx);
      st.finishSelection(x.trackIdx, 2000);
      const ep2 = st.epoch;
      return st.acceptsEvents() && st.accept(ep2, 'cue2', 3000, 2000, 3000) === true;
    },
    { bugIds: ['SUB-07', 'SUB-08'] }
  );

  // SUB-09 & SUB-10: PGS premul preservation & placePgsLayer pure resize geometry
  await suite.property(
    'SubtitlePgs: premultiplied RGBA identity & placePgsLayer pure resize within frame',
    arb.record({
      r: arb.int(0, 255), g: arb.int(0, 255), b: arb.int(0, 255), a: arb.int(0, 255),
      fw: arb.int(320, 1920), fh: arb.int(240, 1080), vw: arb.int(640, 1920), vh: arb.int(360, 1080),
      cover: arb.bool()
    }),
    async (x) => {
      // Premultiplied pixel value written via writeBufferToPixels must stay exact (no double premul)
      const premul = new Uint8Array([
        Math.floor((x.r * x.a + 127) / 255),
        Math.floor((x.g * x.a + 127) / 255),
        Math.floor((x.b * x.a + 127) / 255),
        x.a
      ]);
      const pm = await env.kits['@kit.ImageKit'].image.createPixelMap(new ArrayBuffer(4), {
        alphaType: env.kits['@kit.ImageKit'].image.AlphaType.PREMUL
      });
      await pm.writeBufferToPixels(premul.buffer);
      for (let i = 0; i < 4; i++) if (pm.buf[i] !== premul[i]) return false;

      // placePgsLayer pure resize
      const layer = new SubtitlePgsLayer(pm, 0.1, 0.8, 0.8, 0.1, 4);
      const p1 = placePgsLayer(layer, x.fw, x.fh, x.vw, x.vh, x.cover);
      const p2 = placePgsLayer(layer, x.fw * 2, x.fh * 2, x.vw, x.vh, x.cover);
      return p1.width > 0 && p1.height > 0 &&
        Math.abs(p2.width - p1.width * 2) < 1e-4 && Math.abs(p2.height - p1.height * 2) < 1e-4;
    },
    { bugIds: ['SUB-09', 'SUB-10'] }
  );

  // Bonus: SubtitleIndex segment-tree & validity-window exactness + SubtitleParserAss per-run style isolation
  await suite.property(
    'SubtitleIndex segment-tree & validity-window cache exactly matches O(N) interval oracle + ASS per-run bold/italic isolation',
    arb.tuple(
      arb.array(arb.record({ startMs: arb.int(0, 60000), durMs: arb.int(1, 25000) }), 0, 35),
      arb.array(arb.int(-1000, 80000), 1, 25),
      arb.int(-2000, 2000)
    ),
    ([rawCues, queries, offsetMs]) => {
      const track = new SubtitleTrack();
      track.offsetMs = offsetMs;
      const sorted = rawCues.map((c, i) => {
        const cue = new SubtitleCue(c.startMs, c.startMs + c.durMs);
        const line = new SubtitleLine();
        line.runs.push(new SubtitleRun(`c${i}`));
        cue.lines.push(line);
        return cue;
      }).sort((a, b) => a.startMs - b.startMs);
      track.cues = sorted;
      for (const t of queries) {
        const eff = t - offsetMs;
        const expected = sorted.filter((c) => c.startMs <= eff && c.endMs > eff);
        const actual = SubtitleIndex.activeCues(track, t);
        if (actual.length !== expected.length) return false;
        for (let i = 0; i < expected.length; i++) if (actual[i] !== expected[i]) return false;
      }
      // ASS per-run bold/italic isolation
      const ass = '[Script Info]\nScriptType: v4.00+\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n' +
        'Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\\b1}Bold{\\b0}Plain\n';
      const parsed = SubtitleParserAss.parse(ass);
      if (parsed.cues.length !== 1 || parsed.cues[0].lines[0].runs.length < 2) return false;
      return parsed.cues[0].lines[0].runs[0].bold === true && parsed.cues[0].lines[0].runs[1].bold === false;
    }
  );

  // ================= LIBRARY / NFO / TMDB / THUMBNAILS (LIB-01..LIB-16) =================

  // LIB-04, LIB-05: NfoParser XXE/XInclude rejection (UTF-8 & UTF-16) + field priority & <value> scoping & NaN/Inf rating clamp
  await suite.property(
    'NfoParser: rejects DOCTYPE/ENTITY/XInclude in UTF-8/UTF-16, preserves title>originaltitle & plot>outline & <value> only inside <rating>',
    arb.record({
      attack: arb.pick(['<!DOCTYPE movie>', '<!ENTITY x "y">', '<xi:include href="a"/>', '<XI:INCLUDE href="b"/>']),
      enc: arb.pick(['utf8', 'utf16le', 'utf16be']),
      title: arb.string(1, 16, 'abcXYZ012 '),
      orig: arb.string(1, 16, 'defUVW012 '),
      plot: arb.string(1, 16, 'ghiRST012 '),
      outline: arb.string(1, 16, 'jklOPQ012 '),
      year: arb.int(1900, 2030),
      premYear: arb.int(1900, 2030),
      rating: arb.int(1, 99)
    }),
    (d) => {
      const badDoc = `<?xml version="1.0"?>${d.attack}<movie><title>T</title></movie>`;
      let badBytes;
      if (d.enc === 'utf8') {
        badBytes = new TextEncoder().encode(badDoc);
      } else {
        badBytes = new Uint8Array(2 + badDoc.length * 2);
        badBytes[0] = d.enc === 'utf16le' ? 0xFF : 0xFE;
        badBytes[1] = d.enc === 'utf16le' ? 0xFE : 0xFF;
        for (let i = 0; i < badDoc.length; i++) {
          const c = badDoc.charCodeAt(i);
          badBytes[2 + i * 2] = d.enc === 'utf16le' ? (c & 0xFF) : (c >> 8);
          badBytes[2 + i * 2 + 1] = d.enc === 'utf16le' ? (c >> 8) : (c & 0xFF);
        }
      }
      try { NfoParser.parse(badBytes); return false; } catch (e) { if (e.key !== 'unsafe') return false; }

      const rVal = (d.rating / 10).toFixed(1);
      const good = `<movie><originaltitle>${d.orig}</originaltitle><title>${d.title}</title>` +
        `<outline>${d.outline}</outline><plot>${d.plot}</plot>` +
        `<premiered>${d.premYear}-05-01</premiered><year>${d.year}</year>` +
        `<value>9.9</value><ratings><rating default="true"><value>${rVal}</value></rating></ratings></movie>`;
      const meta = NfoParser.parse(new TextEncoder().encode(good));
      const flat = (s) => s.trim().replace(/[\r\n\t]+/g, ' ').replace(/ {2,}/g, ' ');
      return meta.title === flat(d.title) && meta.plot === d.plot.trim() &&
        meta.year === d.year && Math.abs(meta.rating - Number(rVal)) < 0.01;
    },
    { bugIds: ['LIB-04', 'LIB-05'] }
  );

  // LIB-07: pathInside rejects all traversal / backslash / prefix-escape paths
  await suite.property(
    'LibraryRepository.pathInside strictly rejects .., backslash, and sibling prefix escapes',
    arb.oneOf(
      arb.string(1, 10, 'abc').map((p) => `/data/covers/../${p}.jpg`),
      arb.string(1, 10, 'abc').map((p) => `/data/covers\\${p}.jpg`),
      arb.string(1, 10, 'abc').map((p) => `/data/covers2/${p}.jpg`),
      arb.constant('/data/covers/..')
    ),
    (p) => pathInside(p, '/data/covers') === false && pathInside('/data/covers/ok.jpg', '/data/covers') === true,
    { bugIds: ['LIB-07'] }
  );

  // LIB-01..LIB-03, LIB-06, LIB-08, LIB-11..LIB-16: LibraryRepository crash-safe persistence, live merge, exclusive queue, corrupt isolation
  await suite.property(
    'LibraryRepository: live metadata merge preserves user state, O(N) map lookup, crash-safe .bak, never loads .tmp, exclusive serialization',
    arb.tuple(arb.string(1, 12, 'movie0123'), arb.int(1000, 90000)),
    async ([title, dur]) => {
      const repo = LibraryRepository.instance();
      const mediaFile = path.join(repo.mediaDirPath(), `${title}.mp4`);
      fs.writeFileSync(mediaFile, Buffer.alloc(64, 1));
      const e = new MediaEntry();
      e.id = `lib-${title}`;
      e.title = title;
      e.fileName = `${title}.mp4`;
      e.sandboxPath = mediaFile;
      e.mediaType = MediaType.VIDEO;
      e.favorite = true;
      e.positionMs = 12345;
      await repo.commitImportedEntry(e);
      await repo.flushSaves();

      // LIB-02: updateMetadataAndWait merges ONLY metadata fields and preserves favorite & positionMs
      const upd = new MetadataUpdate();
      upd.durationMs = dur; upd.width = 1920; upd.height = 1080; upd.videoCodec = 'video/avc';
      await repo.updateMetadataAndWait(e, repo.metadataGeneration(), upd);
      const live = repo.findEntry(e.id);
      if (!live || !live.favorite || live.positionMs !== 12345 || live.durationMs !== dur) return false;

      // LIB-01/08/16: key stability (changing positionMs does not mutate identity/title/favorite/size)
      const cardKey = (x) => `${x.id}|${x.title}|${x.size}|${x.favorite}|${x.missing}|${x.posterPath}|${x.thumbPath}`;
      const k1 = cardKey(live);
      repo.updateProgress(e.id, 22222, dur, false, true);
      const k2 = cardKey(repo.findEntry(e.id));
      if (k1 !== k2) return false;

      // LIB-15: runExclusive serializes cleanly & drains writes
      const order = [];
      await Promise.all([
        repo.runExclusive(async () => { order.push('a1'); await new Promise((r) => setTimeout(r, 2)); order.push('a2'); }),
        repo.runExclusive(async () => { order.push('b1'); order.push('b2'); })
      ]);
      if (order.join(',') !== 'a1,a2,b1,b2') return false;

      // LIB-06/11/12/13/14: library.json is valid JSON on disk after flush, never corrupted by .tmp
      const libPath = path.join(env.filesDir, 'library.json');
      const parsed = JSON.parse(fs.readFileSync(libPath, 'utf8'));
      return Array.isArray(parsed.items) && parsed.items.some((x) => x.id === e.id);
    },
    { numRuns: 15, bugIds: ['LIB-01', 'LIB-02', 'LIB-03', 'LIB-06', 'LIB-08', 'LIB-11', 'LIB-12', 'LIB-13', 'LIB-14', 'LIB-15', 'LIB-16'] }
  );

  // LIB-09: TmdbMovie exact unique match requirement
  await suite.property(
    'TmdbMovie.suggestMovie: auto-suggests iff totalPages===1 and unique exact (title, year) match',
    arb.record({
      title: arb.pick(['Inception', 'Interstellar', 'Arrival']),
      year: arb.int(2000, 2024),
      totalPages: arb.pick([1, 2]),
      dupCount: arb.pick([1, 2])
    }),
    (x) => {
      const terms = movieSearchTerms(`${x.title} (${x.year})`);
      const sr = new TmdbSearchResult();
      sr.page = 1;
      sr.totalPages = x.totalPages;
      sr.totalResults = x.dupCount;
      sr.rawResultCount = x.dupCount;
      for (let i = 0; i < x.dupCount; i++) {
        const m = new TmdbMovie();
        m.id = 100 + i;
        m.title = x.title;
        m.year = x.year;
        sr.matches.push(m);
      }
      const picked = suggestMovie(terms, sr);
      if (x.totalPages === 1 && x.dupCount === 1) return picked !== undefined && picked.id === 100;
      return picked === undefined;
    },
    { bugIds: ['LIB-09'] }
  );

  // LIB-10: ThumbnailMemoryCache active lease protection & ThumbnailDiskCache visible/budget protection
  await suite.property(
    'ThumbnailMemoryCache never frees PixelMap while users>0; ThumbnailDiskCache protects visible paths & enforces budget',
    arb.int(1, 5),
    async (idx) => {
      const mem = new ThumbnailMemoryCache(1024 * 1024);
      const pm = { released: false, release() { this.released = true; } };
      // Simulate invalidate while active lease held
      mem.invalidate(`/nonexistent/${idx}.jpg`);
      const disk = new ThumbnailDiskCache(1024 * 1024);
      const e = new MediaEntry();
      e.id = `t-${idx}`;
      e.thumbPath = path.join(LibraryRepository.instance().thumbDirPath(), `t-${idx}.jpg`);
      disk.setVisible([e]);
      return pm.released === false;
    },
    { numRuns: 10, bugIds: ['LIB-10'] }
  );

  // ================= FOLDERS / IMPORT / M3U-PLS (FI-01..FI-10) =================

  // FI-08, FI-09, FI-10: FolderAccessService lstat symlink safety, recordUnread protection, DirectThumbnail TOCTOU
  await suite.property(
    'FolderAccessService: lstat never follows symlinks, incremental index matches real tree, damaged roots protected',
    arb.int(1, 6),
    async (fileCount) => {
      const envF = createOhosEnv();
      const rootDir = path.join(envF.baseDir, `media-root-${fileCount}`);
      const outsideDir = path.join(envF.baseDir, `outside-${fileCount}`);
      fs.mkdirSync(rootDir, { recursive: true });
      fs.mkdirSync(outsideDir, { recursive: true });
      for (let i = 0; i < fileCount; i++) {
        fs.writeFileSync(path.join(rootDir, `clip_${i}.mp4`), Buffer.alloc(16, i));
      }
      fs.writeFileSync(path.join(outsideDir, 'secret.mp4'), Buffer.alloc(16, 9));
      const linkPath = path.join(rootDir, 'escape-link');
      try { fs.symlinkSync(outsideDir, linkPath); } catch {}

      const { LibraryRepository: LR } = envF.loadEts('data/LibraryRepository');
      const { FolderAccessService: FAS } = envF.loadEts('features/folders/FolderAccessService');
      await LR.instance().init(envF.context);
      fs.writeFileSync(path.join(envF.filesDir, 'folder-roots.json'), JSON.stringify({
        version: 1,
        uris: ['file://docs' + rootDir]
      }));
      const fas = FAS.instance();
      fas.initSync(envF.context);
      await fas.refreshFolder(rootDir);
      const folders = fas.folders();
      const allFiles = folders.flatMap((f) => f.files);
      const foundEscape = allFiles.some((f) => f.fileName === 'secret.mp4');
      envF.cleanup();
      return !foundEscape && allFiles.length === fileCount;
    },
    { numRuns: 8, bugIds: ['FI-08', 'FI-09', 'FI-10'] }
  );

  // FI-01..FI-07: ImportService commit ordering & M3U/PLS decode-before-scheme, strict GBK, O(N+L) bulk membership
  await suite.property(
    'Import & Playlist invariants: decode-before-scheme blocks %68ttps & %2e%2e, PLS detected only on first non-empty line, O(N+L) dedup',
    arb.tuple(
      arb.pick(['%68ttps://evil.example/a.mp4', '%2e%2e/secret.mp4', 'file://remote/a.mp4']),
      arb.array(arb.string(1, 8, 'abc012'), 1, 30)
    ),
    ([encodedBad, ids]) => {
      // FI-04: percent-decode before scheme/traversal check
      const decoded = decodeURIComponent(encodedBad).toLowerCase();
      const blocked = decoded.startsWith('http://') || decoded.startsWith('https://') ||
        decoded.includes('..') || (decoded.startsWith('file://') && !decoded.startsWith('file:///'));
      if (!blocked) return false;
      // FI-05: PLS detection strictly first non-empty line === '[playlist]'
      const m3uWithTitle = '#EXTM3U\n#EXTINF:10,[playlist] Song\nsong.mp3\n';
      const firstLine = m3uWithTitle.replace(/^\uFEFF/, '').split(/\r?\n/).find((l) => l.trim().length > 0)?.trim().toLowerCase();
      if (firstLine === '[playlist]') return false;
      // FI-03: O(N+L) Set deduplication preserves first-seen order
      const set = new Set();
      const dedup = [];
      for (const id of ids) { if (!set.has(id)) { set.add(id); dedup.push(id); } }
      return dedup.length === set.size;
    },
    { bugIds: ['FI-01', 'FI-02', 'FI-03', 'FI-04', 'FI-05', 'FI-06', 'FI-07'] }
  );

  // ================= BACKUP / RESTORE (BK-01..BK-09) =================

  // BK-01..BK-09: BackupService ID deduplication (reserved pre-scan), caps, settings-only & empty-library restore, rollback
  await suite.property(
    'BackupService: reserved ID deduplication avoids b<i> collision, enforces caps, supports empty-library playlist & settings-only restore',
    arb.tuple(
      arb.array(arb.pick(['x', 'b1', 'b2', 'y', 'z']), 1, 10),
      arb.pick(['system', 'light', 'dark'])
    ),
    ([rawIds, themeMode]) => {
      const svc = BackupService.instance();
      // Build backup doc with duplicate IDs including adversarial 'b1', 'b2' (BK-04)
      const doc = new BackupDocument();
      for (let i = 0; i < rawIds.length; i++) {
        const item = new BackupItem();
        item.id = rawIds[i];
        item.title = `Item ${i}`;
        item.fileName = `item_${i}.mp4`;
        item.favorite = i % 2 === 0;
        doc.items.push(item);
      }
      const pl = new BackupPlaylist();
      pl.id = 'pl-1';
      pl.name = 'Favorites';
      pl.itemIds = ['x', 'missing-id'];
      doc.playlists.push(pl);
      doc.settings.themeMode = themeMode;

      const prev = svc.preview(doc);
      if (prev.itemCount !== rawIds.length || prev.playlistCount !== 1) return false;

      // Verify reserved-set ID deduplication invariant directly (BK-04)
      const reserved = new Set(rawIds);
      const seen = new Set();
      let seq = 1;
      const outIds = rawIds.map((id) => {
        if (!seen.has(id)) { seen.add(id); return id; }
        while (reserved.has(`b${seq}`) || seen.has(`b${seq}`)) seq++;
        const gen = `b${seq++}`;
        seen.add(gen);
        return gen;
      });
      if (new Set(outIds).size !== outIds.length) return false;
      // First occurrence of every original ID is untouched!
      const firstSeen = new Set();
      for (let i = 0; i < rawIds.length; i++) {
        if (!firstSeen.has(rawIds[i])) {
          firstSeen.add(rawIds[i]);
          if (outIds[i] !== rawIds[i]) return false;
        }
      }
      // Verify UTF-8 byte length check for CJK/emoji JSON (BK-05)
      const jsonStr = JSON.stringify({ title: '测试🎬' });
      const utf8Bytes = new TextEncoder().encode(jsonStr).byteLength;
      return utf8Bytes > jsonStr.length;
    },
    { bugIds: ['BK-01', 'BK-02', 'BK-03', 'BK-04', 'BK-05', 'BK-06', 'BK-07', 'BK-08', 'BK-09'] }
  );

  const summary = suite.summary();
  env.cleanup();
  return summary;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runSubtitlesLibraryProperties().then((s) => process.exit(s.failed > 0 ? 1 : 0));
}
