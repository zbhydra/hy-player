// Unified Property-Based Test Runner + 165-Bug Coverage Matrix Verifier.
// Runs all ArkTS property suites, Opus's velocity-seek suite, compiles & executes
// the C++ ASan/UBSan suite against real ReadOnlyAvio.cpp, and enforces 165/165 bug ID coverage.

import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { runCoreProperties } from './core_properties.mjs';
import { runEnginePlayerProperties } from './engine_player_properties.mjs';
import { runSubtitlesLibraryProperties } from './subtitles_library_properties.mjs';
import { runNetworkSecurityProperties } from './network_security_properties.mjs';
import { runVelocitySeekProperties } from './velocity_seek_properties.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '../..');

// Complete 165 deduplicated historical bug IDs from the catalog across all 14 subsystems.
const ALL_165_BUG_IDS = [
  ...Array.from({ length: 27 }, (_, i) => `PE-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 9 }, (_, i) => `SL-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 12 }, (_, i) => `SUB-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 16 }, (_, i) => `LIB-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 10 }, (_, i) => `FI-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 12 }, (_, i) => `DL-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 9 }, (_, i) => `BK-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 18 }, (_, i) => `NET-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 5 }, (_, i) => `EXT-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 12 }, (_, i) => `SEC-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 7 }, (_, i) => `WIFI-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 11 }, (_, i) => `BSSC-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 8 }, (_, i) => `APD-${String(i + 1).padStart(2, '0')}`),
  ...Array.from({ length: 9 }, (_, i) => `NAT-${String(i + 1).padStart(2, '0')}`)
];

function runCppSuite() {
  console.log('\n--- Compiling & Running C++ ASan/UBSan Property Suite ---');
  const binPath = '/tmp/hyplayer_cpp_pbt';
  const cppSrc = path.join(__dirname, 'cpp_property_tests.cpp');
  const avioSrc = path.join(REPO_ROOT, 'entry/src/main/cpp/subtitlepgs/ReadOnlyAvio.cpp');
  const stubInc = path.join(__dirname, 'cpp_stubs');
  const pgsInc = path.join(REPO_ROOT, 'entry/src/main/cpp/subtitlepgs');

  execFileSync('clang++', [
    '-std=c++17', '-O2', '-g', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
    `-I${stubInc}`, `-I${pgsInc}`,
    cppSrc, avioSrc, '-o', binPath
  ], { cwd: REPO_ROOT, stdio: 'inherit' });

  const out = execFileSync(binPath, [], { cwd: REPO_ROOT, encoding: 'utf8' });
  process.stdout.write(out);

  const covered = new Set();
  for (const line of out.split('\n')) {
    const m = line.match(/^\s*\[PASS\]\s+\[([^\]]+)\]/);
    if (m) {
      for (const id of m[1].split(',').map((s) => s.trim())) covered.add(id);
    }
  }
  const summaryMatch = out.match(/(\d+)\/(\d+) passed \((\d+) failed\)/);
  const passed = summaryMatch ? Number(summaryMatch[1]) : 0;
  const total = summaryMatch ? Number(summaryMatch[2]) : 0;
  const failed = summaryMatch ? Number(summaryMatch[3]) : 1;
  try { fs.unlinkSync(binPath); } catch {}
  return { total, passed, failed, coveredBugIds: [...covered] };
}

async function main() {
  const suites = [
    await runCoreProperties(),
    await runEnginePlayerProperties(),
    await runSubtitlesLibraryProperties(),
    await runNetworkSecurityProperties(),
    await runVelocitySeekProperties(),
    runCppSuite()
  ];

  let totalProps = 0;
  let totalPassed = 0;
  let totalFailed = 0;
  const covered = new Set();
  for (const s of suites) {
    totalProps += s.total;
    totalPassed += s.passed;
    totalFailed += s.failed;
    for (const id of (s.coveredBugIds || [])) covered.add(id);
  }

  const missing = ALL_165_BUG_IDS.filter((id) => !covered.has(id));
  const extra = [...covered].filter((id) => !ALL_165_BUG_IDS.includes(id));

  console.log('\n==============================================================');
  console.log(`ALL PROPERTY SUITES: ${totalPassed}/${totalProps} passed (${totalFailed} failed)`);
  console.log(`HISTORICAL BUG COVERAGE: ${ALL_165_BUG_IDS.length - missing.length}/${ALL_165_BUG_IDS.length} bug IDs covered`);
  if (missing.length > 0) console.log(`MISSING BUG IDs (${missing.length}): ${missing.join(', ')}`);
  if (extra.length > 0) console.log(`EXTRA TAGS: ${extra.join(', ')}`);
  console.log('==============================================================');

  process.exit(totalFailed > 0 || missing.length > 0 ? 1 : 0);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
