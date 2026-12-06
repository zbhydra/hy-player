// Reproducible benchmark suite targeting:
//   1) Startup speed (cold init, library hydration, thumbnail prune, lookups)
//   2) Directory scanning (cold scan, incremental rescan, filename classification, thumbnail cache hits)
//   3) Player hot paths (subtitle cue lookup & parsing, timeUpdate/progress ticks, shuffle, chapters)
//
// Runs directly against the production ArkTS (.ets) modules via tests/harness/ets-loader.mjs.

import fs from 'node:fs';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { createOhosEnv } from '../harness/ets-loader.mjs';

function fmtMs(ms) {
  return ms < 1 ? `${(ms * 1000).toFixed(1)} µs` : `${ms.toFixed(2)} ms`;
}

async function bench(name, fn, iters = 1) {
  const t0 = performance.now();
  let last;
  for (let i = 0; i < iters; i++) {
    last = await fn(i);
  }
  const elapsed = (performance.now() - t0) / iters;
  return { name, ms: elapsed, detail: last };
}

function buildSyntheticTree(rootDir, numDirs = 40, filesPerDir = 50) {
  fs.mkdirSync(rootDir, { recursive: true });
  const exts = ['.mp4', '.mkv', '.mp3', '.flac', '.srt', '.jpg', '.nfo', '.txt'];
  let totalFiles = 0;
  let mediaFiles = 0;
  for (let d = 0; d < numDirs; d++) {
    const sub = path.join(rootDir, `Season_${String(d).padStart(2, '0')}`, d % 3 === 0 ? 'Extras' : '');
    fs.mkdirSync(sub, { recursive: true });
    for (let f = 0; f < filesPerDir; f++) {
      const ext = exts[(d * 7 + f) % exts.length];
      const fp = path.join(sub, `Episode_${String(d).padStart(2, '0')}x${String(f).padStart(3, '0')}${ext}`);
      fs.writeFileSync(fp, 'x');
      totalFiles++;
      if (ext === '.mp4' || ext === '.mkv' || ext === '.mp3' || ext === '.flac') mediaFiles++;
    }
  }
  return { totalFiles, mediaFiles };
}

function buildSyntheticLibraryJson(filesDir, count = 4000) {
  const mediaDir = path.join(filesDir, 'media', '2026-12');
  fs.mkdirSync(mediaDir, { recursive: true });
  const items = [];
  for (let i = 0; i < count; i++) {
    const isDirect = i % 2 === 0;
    const id = isDirect ? `dir-${String(i).padStart(8, '0')}` : `item-${String(i).padStart(6, '0')}`;
    const sp = isDirect ? `/storage/media/vid_${i}.mp4` : path.join(mediaDir, `vid_${i}.mp4`);
    if (!isDirect && i < 200) {
      fs.writeFileSync(sp, 'v');
    }
    items.push({
      id,
      title: `Movie Title ${String((i * 7919) % count).padStart(5, '0')}`,
      fileName: `Movie_${i}.mp4`,
      sandboxPath: sp,
      sourceUri: '',
      playbackAlias: '',
      fingerprint: `fp-${i}`,
      mediaType: i % 5 === 0 ? 'audio' : 'video',
      size: 1024 * 1024 * ((i % 500) + 1),
      mtime: 1700000000 + i,
      durationMs: 3600000 + (i % 1000) * 1000,
      width: 1920,
      height: 1080,
      dateAdded: 1700000000000 + i * 1000,
      lastPlayed: i % 3 === 0 ? 1700005000000 + i : 0,
      positionMs: i % 4 === 0 ? 120000 : 0,
      completed: false,
      favorite: i % 7 === 0,
      missing: false,
      sourcePersisted: false,
      metadataState: 1,
      thumbPath: '',
      thumbnailState: 0,
      thumbnailRetryAt: 0,
      posterPath: '',
      year: 2024,
      plot: '',
      genre: 'Action',
      rating: 8.5,
      scrapeSource: '',
      uniqueId: ''
    });
  }
  const doc = { version: 5, lastRestoreId: '', items, playlists: [], collections: [], thumbnailCleanup: [] };
  fs.writeFileSync(path.join(filesDir, 'library.json'), JSON.stringify(doc));
  return items.length;
}

function buildLargeSrt(numCues = 3000) {
  const parts = [];
  // Include 1 long sign/banner cue spanning 2 hours (realistic worst case for SubtitleIndex!)
  parts.push('1\n00:00:00,000 --> 02:00:00,000\n[Series Title Banner]\n');
  for (let i = 1; i < numCues; i++) {
    const s = i * 2000;
    const e = s + 1800;
    const fmt = (ms) => {
      const h = String(Math.floor(ms / 3600000)).padStart(2, '0');
      const m = String(Math.floor(ms / 60000) % 60).padStart(2, '0');
      const sec = String(Math.floor(ms / 1000) % 60).padStart(2, '0');
      const rem = String(ms % 1000).padStart(3, '0');
      return `${h}:${m}:${sec},${rem}`;
    };
    parts.push(`${i + 1}\n${fmt(s)} --> ${fmt(e)}\nLine one of cue ${i}\n<i>Line two italic ${i}</i>\n`);
  }
  return parts.join('\n');
}

function buildLargeAss(numCues = 3000) {
  const lines = [
    '[Script Info]',
    'ScriptType: v4.00+',
    'PlayResX: 1920',
    'PlayResY: 1080',
    '[V4+ Styles]',
    'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    'Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,2,2,10,10,10,1',
    '[Events]',
    'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
    'Dialogue: 0,0:00:00.00,2:00:00.00,Default,,0,0,0,,{\\an8\\b1}Persistent Banner'
  ];
  for (let i = 1; i < numCues; i++) {
    const s = i * 200; // centiseconds
    const e = s + 180;
    const fmt = (cs) => {
      const h = Math.floor(cs / 360000);
      const m = String(Math.floor(cs / 6000) % 60).padStart(2, '0');
      const sec = String(Math.floor(cs / 100) % 60).padStart(2, '0');
      const rem = String(cs % 100).padStart(2, '0');
      return `${h}:${m}:${sec}.${rem}`;
    };
    lines.push(`Dialogue: 0,${fmt(s)},${fmt(e)},Default,,0,0,0,,{\\i1\\c&H00FF00&}Dialogue line ${i}\\NSecond line ${i}`);
  }
  return lines.join('\n');
}

export async function runAllBenchmarks() {
  const results = [];

  // --- 1. STARTUP BENCHMARKS ---
  {
    const env = createOhosEnv();
    buildSyntheticLibraryJson(env.filesDir, 4000);
    // Create 1200 dummy cached direct-thumbnails to exercise DirectThumbnailService.initSync prune
    const thumbDir = path.join(env.cacheDir, 'direct-thumbs');
    fs.mkdirSync(thumbDir, { recursive: true });
    for (let i = 0; i < 1200; i++) {
      fs.writeFileSync(path.join(thumbDir, `thumb_${String(i).padStart(4, '0')}.webp`), 'w');
    }

    const { SettingsRepository } = env.loadEts('data/SettingsRepository');
    const { LibraryRepository } = env.loadEts('data/LibraryRepository');
    const { DirectThumbnailService } = env.loadEts('features/folders/DirectThumbnailService');
    const { sortEntries, filterByMode, matchesQuery } = env.loadEts('features/library/Formatters');

    results.push(await bench('Startup: Settings initSync', () => {
      SettingsRepository.instance().initSync(env.context);
    }));

    results.push(await bench('Startup: DirectThumbnailService.initSync (1200 cached files)', () => {
      DirectThumbnailService.instance().initSync(env.cacheDir);
    }));

    const repo = LibraryRepository.instance();
    results.push(await bench('Startup: LibraryRepository.init (4000 items)', async () => {
      await repo.init(env.context);
      return `${repo.rawItems().length} items`;
    }));

    results.push(await bench('Startup: LibraryRepository.validateSandboxFiles (4000 items)', async () => {
      env.resetFsCounts();
      const changed = await repo.validateSandboxFiles();
      return `changed=${changed}, access=${env.fsCallCounts.access}`;
    }));

    const items = repo.rawItems();
    const lookupIds = [];
    for (let i = 0; i < 4000; i++) lookupIds.push(items[(i * 37) % items.length].id);
    results.push(await bench('Startup/Library: 4000x LibraryRepository.findEntry(id)', () => {
      let hits = 0;
      for (const id of lookupIds) {
        if (repo.findEntry(id) !== undefined) hits++;
      }
      return `hits=${hits}`;
    }));

    results.push(await bench('Startup/Library: sortEntries(4000 items, NAME)', () => {
      const sorted = sortEntries(items, 'name');
      return `n=${sorted.length}`;
    }));

    results.push(await bench('Startup/Library: filter+search(4000 items)', () => {
      const filtered = filterByMode(items, 0).filter((e) => matchesQuery(e, 'Title 01'));
      return `matched=${filtered.length}`;
    }));

    env.cleanup();
  }

  // --- 2. DIRECTORY SCANNING BENCHMARKS ---
  {
    const env = createOhosEnv();
    const scanRoot = path.join(env.baseDir, 'media_root');
    const { totalFiles, mediaFiles } = buildSyntheticTree(scanRoot, 30, 50); // 1500 files, 30 dirs
    // Pre-write folder-roots.json with this root
    fs.writeFileSync(
      path.join(env.filesDir, 'folder-roots.json'),
      JSON.stringify({ version: 1, uris: ['file://docs' + scanRoot] })
    );

    const { LibraryRepository } = env.loadEts('data/LibraryRepository');
    const { FolderAccessService } = env.loadEts('features/folders/FolderAccessService');
    const { mediaTypeFromName } = env.loadEts('features/library/Formatters');

    await LibraryRepository.instance().init(env.context);
    const svc = FolderAccessService.instance();
    svc.initSync(env.context);

    // Measure with realistic 0.15ms per async FS IPC call (HarmonyOS NAPI -> sandbox FS)
    env.setIoDelayMs(0.15);

    const waitScan = () => new Promise((resolve) => {
      if (!svc.scanning) return resolve();
      const cb = () => {
        if (!svc.scanning) {
          svc.removeListener(cb);
          resolve();
        }
      };
      svc.addListener(cb);
    });

    results.push(await bench(`DirScan: Cold full scan (${totalFiles} files, 30 dirs, 0.15ms FS IPC)`, async () => {
      env.resetFsCounts();
      svc.refresh();
      await waitScan();
      return `folders=${svc.folders().length}, lstat=${env.fsCallCounts.lstat}, list=${env.fsCallCounts.listFile}`;
    }));

    results.push(await bench(`DirScan: Warm unchanged rescan (${totalFiles} files, 0.15ms FS IPC)`, async () => {
      env.resetFsCounts();
      svc.refresh();
      await waitScan();
      return `folders=${svc.folders().length}, lstat=${env.fsCallCounts.lstat}, list=${env.fsCallCounts.listFile}`;
    }));

    const firstFolder = svc.folders()[0]?.path || scanRoot;
    results.push(await bench('DirScan: Single folder refreshFolder (50 files, 0.15ms FS IPC)', async () => {
      env.resetFsCounts();
      await svc.refreshFolder(firstFolder);
      return `lstat=${env.fsCallCounts.lstat}, list=${env.fsCallCounts.listFile}`;
    }));

    env.setIoDelayMs(0);

    // Classification microbenchmark (200k files = MAX_ENTRIES)
    const sampleNames = ['movie.mp4', 'clip.MKV', 'song.flac', 'notes.txt', 'poster.jpg', 'sub.ass', 'README', 'video.webm'];
    results.push(await bench('DirScan: mediaTypeFromName x 200,000 filenames', () => {
      let c = 0;
      for (let i = 0; i < 200000; i++) {
        if (mediaTypeFromName(sampleNames[i & 7]) !== 'other') c++;
      }
      return `media=${c}`;
    }));

    // Startup cold hydration from persisted cache (new env instance pointing to SAME baseDir!)
    {
      const env2 = createOhosEnv({ baseDir: env.baseDir });
      const { FolderAccessService: FAS2 } = env2.loadEts('features/folders/FolderAccessService');
      const svc2 = FAS2.instance();
      results.push(await bench('DirScan/Startup: Cold restart folder hydration (initSync)', () => {
        svc2.initSync(env2.context);
        return `hydratedFolders=${svc2.folders().length}`;
      }));
    }

    env.cleanup();
  }

  // --- 3. PLAYER HOT PATH BENCHMARKS ---
  {
    const env = createOhosEnv();
    buildSyntheticLibraryJson(env.filesDir, 4000);
    const { LibraryRepository } = env.loadEts('data/LibraryRepository');
    const { SubtitleParser } = env.loadEts('features/subtitles/SubtitleParser');
    const { SubtitleIndex } = env.loadEts('features/subtitles/SubtitleIndex');
    const { SubtitleStyleConfig } = env.loadEts('features/subtitles/SubtitleTypes');
    const { ChapterMatcher, MemoryChapterSource, parseChaptersFromSource } = env.loadEts('features/player/PlaybackExtras');

    const repo = LibraryRepository.instance();
    await repo.init(env.context);

    const srtBytes = new TextEncoder().encode(buildLargeSrt(3000));
    const assBytes = new TextEncoder().encode(buildLargeAss(3000));
    let srtTrack;

    results.push(await bench('Player: SubtitleParser.parse SRT (3000 cues)', () => {
      const res = SubtitleParser.parse('movie.srt', srtBytes);
      srtTrack = res.track;
      return `cues=${srtTrack.cues.length}`;
    }));

    results.push(await bench('Player: SubtitleParser.parse ASS (3000 cues)', () => {
      const res = SubtitleParser.parse('movie.ass', assBytes);
      return `cues=${res.track.cues.length}`;
    }));

    const style = new SubtitleStyleConfig();
    results.push(await bench('Player: SubtitleIndex.buildDisplay x 10,000 ticks (with 2h banner cue)', () => {
      let spanTotal = 0;
      for (let t = 0; t < 10000; t++) {
        const d = SubtitleIndex.buildDisplay(srtTrack, t * 250, style);
        spanTotal += d.spans.length;
      }
      return `spans=${spanTotal}`;
    }));

    // Progress persistence hot path: 50 progress updates on 4000-item library
    const targetId = repo.rawItems()[100].id;
    results.push(await bench('Player: 50x LibraryRepository.updateProgress (4000 items)', async () => {
      env.resetFsCounts();
      for (let i = 0; i < 50; i++) {
        repo.updateProgress(targetId, i * 1000, 3600000, false);
      }
      await repo.flushSaves();
      return `writes=${env.fsCallCounts.write}`;
    }));

    // Chapter lookup across 5000 ticks if ChapterMatcher exists
    if (ChapterMatcher) {
      const chapters = Array.from({ length: 200 }, (_, i) => ({ index: i, title: `Ch ${i}`, startMs: i * 30000, endMs: (i + 1) * 30000 }));
      results.push(await bench('Player: Chapter lookup x 10,000 ticks (200 chapters)', () => {
        let sum = 0;
        for (let t = 0; t < 10000; t++) {
          const idx = ChapterMatcher.activeIndex ? ChapterMatcher.activeIndex(chapters, t * 250) : 0;
          sum += idx;
        }
        return `sum=${sum}`;
      }));
    }

    // MKV SeekHead O(1) chapter jump on 16 MiB MKV (Chapters after 16 MiB of Clusters)
    {
      const encVint = (n) => {
        if (n < 0x7f) return [0x80 | n];
        if (n < 0x3fff) return [0x40 | (n >> 8), n & 0xff];
        if (n < 0x1fffff) return [0x20 | (n >> 16), (n >> 8) & 0xff, n & 0xff];
        return [0x10 | (n >> 24), (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff];
      };
      const elem = (id, pl) => [...id, ...encVint(pl.length), ...pl];
      const uBytes = (v) => { const o = []; let x = BigInt(v); do { o.unshift(Number(x & 0xffn)); x >>= 8n; } while (x > 0n); return o; };
      const atoms = Array.from({ length: 20 }, (_, i) =>
        elem([0xb6], [...elem([0x91], uBytes(BigInt(i * 60000) * 1_000_000n)), ...elem([0x80], elem([0x85], [...new TextEncoder().encode(`Chapter ${i + 1}`)]))])
      ).flat();
      const chapEl = new Uint8Array(elem([0x10, 0x43, 0xa7, 0x70], elem([0x45, 0xb9], atoms)));
      // 16 x 1 MiB Clusters (~16 MiB)
      const clusterSize = 1024 * 1024;
      const singleClusterHeader = new Uint8Array([0x1f, 0x43, 0xb6, 0x75, ...encVint(clusterSize)]);
      const totalClusterBytes = 16 * (singleClusterHeader.length + clusterSize);
      const mkSeekHead = (off) => new Uint8Array(elem([0x11, 0x4d, 0x9b, 0x74], elem([0x4d, 0xbb], [...elem([0x53, 0xab], [0x10, 0x43, 0xa7, 0x70]), ...elem([0x53, 0xac], uBytes(off))])));
      let sh = mkSeekHead(0);
      let chapOff = sh.length + totalClusterBytes;
      sh = mkSeekHead(chapOff);
      if (sh.length + totalClusterBytes !== chapOff) { chapOff = sh.length + totalClusterBytes; sh = mkSeekHead(chapOff); }
      const ebmlHdr = new Uint8Array(elem([0x1a, 0x45, 0xdf, 0xa3], elem([0x42, 0x82], [...new TextEncoder().encode('matroska')])));
      const segPayloadLen = sh.length + totalClusterBytes + chapEl.length;
      const segHdr = new Uint8Array([0x18, 0x53, 0x80, 0x67, ...encVint(segPayloadLen)]);
      const mkvBuf = new Uint8Array(ebmlHdr.length + segHdr.length + segPayloadLen);
      let off = 0;
      mkvBuf.set(ebmlHdr, off); off += ebmlHdr.length;
      mkvBuf.set(segHdr, off); off += segHdr.length;
      mkvBuf.set(sh, off); off += sh.length;
      for (let c = 0; c < 16; c++) { mkvBuf.set(singleClusterHeader, off); off += singleClusterHeader.length + clusterSize; }
      mkvBuf.set(chapEl, off);
      let bytesRead = 0;
      const countingSrc = {
        size: () => mkvBuf.length,
        read: async (start, len) => {
          const end = Math.min(mkvBuf.length, start + len);
          bytesRead += (end - start);
          return mkvBuf.subarray(start, end);
        }
      };
      results.push(await bench('Player: MKV SeekHead chapter parse (16 MiB file, Chapters at tail)', async () => {
        bytesRead = 0;
        const r = await parseChaptersFromSource(countingSrc);
        return `chapters=${r.chapters.length}, read=${bytesRead} B (vs ${mkvBuf.length} B linear)`;
      }, 20));
    }

    // Compare SubtitleIndex validity-window vs naive O(N) scan over 10,000 playback ticks
    results.push(await bench('Player (Baseline ref): Naive O(N) cue scan x 10,000 ticks (3000 cues)', () => {
      let total = 0;
      const cues = srtTrack.cues;
      for (let t = 0; t < 10000; t++) {
        const ms = t * 250;
        for (let i = 0; i < cues.length; i++) {
          if (cues[i].startMs <= ms && cues[i].endMs > ms) total++;
        }
      }
      return `hits=${total}`;
    }));

    env.cleanup();
  }

  console.log('\n================ HYPLAYER BENCHMARK RESULTS ================');
  for (const r of results) {
    console.log(`  ${r.name.padEnd(66)} ${fmtMs(r.ms).padStart(12)}  (${r.detail ?? ''})`);
  }
  return results;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runAllBenchmarks().then((res) => {
    const outPath = process.argv[2];
    if (outPath) {
      fs.writeFileSync(outPath, JSON.stringify(res, null, 2));
    }
  });
}
