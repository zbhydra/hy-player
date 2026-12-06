// Property tests for the velocity-adaptive horizontal swipe-seek in
// entry/src/main/ets/features/player/PlayerGestureMath.ets, executed directly
// against the production ArkTS module.

import { arb, PropertySuite } from '../harness/pbt.mjs';
import { createOhosEnv } from '../harness/ets-loader.mjs';

export async function runVelocitySeekProperties() {
  const env = createOhosEnv();
  const suite = new PropertySuite('HyPlayer Velocity Swipe-Seek Properties');
  const mod = env.loadEts('features/player/PlayerGestureMath');
  const { PlayerGestureMath: M, GestureAxis, SeekSpeedTier } = mod;
  const GAIN_MIN = mod.VSEEK_GAIN_FINE;
  const GAIN_MAX = mod.VSEEK_GAIN_MAX;

  const SPECIALS = [NaN, Infinity, -Infinity, 0, -0, 1e300, -1e300, Number.MAX_VALUE, -1];
  const special = arb.pick(SPECIALS);
  const wild = (lo, hi) => arb.oneOf(arb.float(lo, hi, true), special);

  // Replays a frame list: [{dx: incremental vp, dt: ms, v: velocityX}] -> final state.
  const run = (startMs, dur, width, frames, t0 = 1000) => {
    let s = M.beginVelocitySeek(startMs, dur, t0, 0);
    let x = 0;
    let t = t0;
    const states = [s];
    for (const f of frames) {
      x += f.dx;
      t += f.dt;
      s = M.stepVelocitySeek(s, x, t, f.v, width, dur);
      states.push(s);
    }
    return states;
  };
  const inRange = (v, lo, hi) => Number.isFinite(v) && v >= lo && v <= hi;

  // --- 1. Gain curve ---
  await suite.property(
    'velocityGain: finite, bounded [0.35, 4], monotone non-decreasing in |speed|',
    arb.tuple(wild(-5000, 5000), wild(-5000, 5000)),
    ([a, b]) => {
      const ga = M.velocityGain(a);
      const gb = M.velocityGain(b);
      if (!inRange(ga, GAIN_MIN, GAIN_MAX) || !inRange(gb, GAIN_MIN, GAIN_MAX)) return false;
      if (Number.isFinite(a) && Number.isFinite(b) && Math.abs(a) <= Math.abs(b) && ga > gb + 1e-12) return false;
      return true;
    },
    { numRuns: 400, regressionInputs: [[0, 80], [80, 220], [349, 351], [1599, 1601], [NaN, 0], [Infinity, 1e9]] }
  );

  await suite.property(
    'velocityGain: anchor points (fine 0.35x <80, normal 1.0x 220-350, fast >=4x cap at 1600) & continuity',
    arb.float(0, 3000),
    (s) => {
      if (M.velocityGain(40) !== 0.35 || M.velocityGain(80) !== 0.35) return false;
      if (M.velocityGain(220) !== 1 || M.velocityGain(300) !== 1 || M.velocityGain(350) !== 1) return false;
      if (M.velocityGain(1600) !== 4 || M.velocityGain(1e6) !== 4) return false;
      // Lipschitz-continuous: no harsh jumps anywhere on the curve.
      const eps = 0.5;
      return Math.abs(M.velocityGain(s + eps) - M.velocityGain(s)) < 0.01;
    },
    { numRuns: 600 }
  );

  await suite.property(
    'adaptiveSeekSpan: finite, within (0, 0.75*duration], non-decreasing in duration',
    arb.tuple(wild(-1e3, 2e7), wild(-1e3, 2e7)),
    ([a, b]) => {
      const sa = M.adaptiveSeekSpan(a);
      const sb = M.adaptiveSeekSpan(b);
      if (!Number.isFinite(sa) || !Number.isFinite(sb) || sa < 0 || sb < 0) return false;
      if (Number.isFinite(a) && a > 0 && (sa <= 0 || sa > a * 0.75 + 1e-9 || sa > 180000)) return false;
      if (!(Number.isFinite(a) && a > 0) && sa !== 0) return false;
      if (Number.isFinite(a) && Number.isFinite(b) && a > 0 && a <= b && sa > sb + 1e-9) return false;
      return true;
    }
  );

  // --- 2. Integrator safety ---
  const frameArb = arb.record({ dx: wild(-400, 400), dt: wild(-20, 200), v: wild(-8000, 8000) });
  await suite.property(
    'stepVelocitySeek: position always finite and within [0, duration] for arbitrary/NaN/huge inputs',
    arb.record({
      start: wild(-1e6, 2e7),
      dur: wild(-1e3, 2e7),
      width: wild(-100, 3000),
      frames: arb.array(frameArb, 0, 40)
    }),
    (x) => {
      const states = run(x.start, x.dur, x.width, x.frames);
      const hi = Number.isFinite(x.dur) && x.dur > 0 ? x.dur : 0;
      return states.every((s) => inRange(s.positionMs, 0, hi) &&
        inRange(s.smoothedSpeed, 0, mod.VSEEK_SPEED_SAMPLE_MAX) &&
        inRange(s.gain, GAIN_MIN, GAIN_MAX) && Number.isFinite(s.deltaMs()) &&
        Number.isFinite(s.lastTimeMs) && Number.isFinite(s.lastOffsetX));
    },
    {
      numRuns: 400,
      regressionInputs: [
        { start: NaN, dur: 60000, width: 360, frames: [{ dx: 10, dt: 16, v: NaN }] },
        { start: 0, dur: Infinity, width: 360, frames: [{ dx: 1e300, dt: 0, v: Infinity }] },
        { start: 5000, dur: 60000, width: 0, frames: [{ dx: 50, dt: 16, v: 900 }] },
        { start: 5000, dur: 60000, width: 360, frames: [{ dx: Infinity, dt: NaN, v: -Infinity }] }
      ]
    }
  );

  // A well-formed gesture surface used by the behavioural properties.
  const DUR = 2 * 3600 * 1000;
  const W = 800;
  const MID = DUR / 2;

  await suite.property(
    'stepVelocitySeek: displacement sign always matches deltaX (no lag on reversal, no backward snap)',
    arb.array(arb.record({ dx: arb.float(-60, 60), dt: arb.float(1, 60), v: wild(-4000, 4000) }), 1, 60),
    (frames) => {
      const st = run(MID, DUR, W, frames);
      for (let i = 1; i < st.length; i++) {
        const d = st[i].positionMs - st[i - 1].positionMs;
        const dx = frames[i - 1].dx;
        if (dx > 0 && !(d > 0)) return false;
        if (dx < 0 && !(d < 0)) return false;
        if (dx === 0 && d !== 0) return false;
      }
      return true;
    },
    { numRuns: 300 }
  );

  await suite.property(
    'stepVelocitySeek: monotone in deltaX for a fixed prior state',
    arb.record({
      warm: arb.array(arb.record({ dx: arb.float(-40, 40), dt: arb.float(2, 50), v: wild(-3000, 3000) }), 0, 12),
      a: arb.float(-300, 300),
      b: arb.float(-300, 300),
      dt: arb.float(-5, 80),
      v: wild(-3000, 3000)
    }),
    (x) => {
      const st = run(MID, DUR, W, x.warm);
      const s0 = st[st.length - 1];
      const t = s0.lastTimeMs + x.dt;
      const lo = Math.min(x.a, x.b);
      const hi = Math.max(x.a, x.b);
      const pLo = M.stepVelocitySeek(s0, s0.lastOffsetX + lo, t, x.v, W, DUR).positionMs;
      const pHi = M.stepVelocitySeek(s0, s0.lastOffsetX + hi, t, x.v, W, DUR).positionMs;
      return pLo <= pHi + 1e-6;
    },
    { numRuns: 400 }
  );

  await suite.property(
    'equal finger displacement: fast swipe travels strictly farther than slow drag',
    arb.record({
      dir: arb.pick([1, -1]),
      steps: arb.int(3, 30),
      stepVp: arb.float(2, 20),
      slowSpeed: arb.float(5, 70),
      fastSpeed: arb.float(500, 3000),
      useVelocity: arb.bool()
    }),
    (x) => {
      const mk = (speed) => Array.from({ length: x.steps }, () => ({
        dx: x.dir * x.stepVp,
        dt: Math.min(120, Math.max(4, (x.stepVp / speed) * 1000)),
        v: x.useVelocity ? x.dir * speed : NaN
      }));
      const slow = run(MID, DUR, W, mk(x.slowSpeed));
      const fast = run(MID, DUR, W, mk(x.fastSpeed));
      const dSlow = Math.abs(slow[slow.length - 1].deltaMs());
      const dFast = Math.abs(fast[fast.length - 1].deltaMs());
      return dSlow > 0 && dFast > dSlow;
    },
    { numRuns: 300 }
  );

  await suite.property(
    'slowing down after a fast swipe never moves the target backwards; gain decays toward fine',
    arb.record({
      fastFrames: arb.int(3, 20),
      slowFrames: arb.int(3, 40),
      dir: arb.pick([1, -1])
    }),
    (x) => {
      const frames = [];
      for (let i = 0; i < x.fastFrames; i++) frames.push({ dx: x.dir * 30, dt: 16, v: x.dir * 1900 });
      for (let i = 0; i < x.slowFrames; i++) frames.push({ dx: x.dir * 0.5, dt: 16, v: x.dir * 30 });
      const st = run(MID, DUR, W, frames);
      for (let i = 1; i < st.length; i++) {
        if (x.dir * (st[i].positionMs - st[i - 1].positionMs) <= 0) return false;
      }
      const peak = st[x.fastFrames].gain;
      const end = st[st.length - 1].gain;
      return peak > 2 && end < peak;
    }
  );

  await suite.property(
    'direction reversal: first reversed frame moves opposite immediately and drops fast momentum',
    arb.record({ fastFrames: arb.int(2, 15), backVp: arb.float(0.5, 10), dt: arb.float(8, 33) }),
    (x) => {
      const frames = [];
      for (let i = 0; i < x.fastFrames; i++) frames.push({ dx: 40, dt: 16, v: 2500 });
      // Platform velocity is stale (still +2500) on the reversing frame.
      frames.push({ dx: -x.backVp, dt: x.dt, v: 2500 });
      const st = run(MID, DUR, W, frames);
      const before = st[st.length - 2];
      const after = st[st.length - 1];
      return after.positionMs < before.positionMs && after.direction === -1 &&
        after.smoothedSpeed <= mod.VSEEK_SPEED_NORMAL_LO && after.gain <= 1 && before.gain > 2;
    }
  );

  await suite.property(
    'zero jitter: deltaX === 0 never moves; dt <= 0 never spikes speed',
    arb.record({
      warm: arb.array(arb.record({ dx: arb.float(-40, 40), dt: arb.float(2, 50), v: wild(-3000, 3000) }), 0, 10),
      dt: arb.float(-50, 80),
      dx: arb.float(-80, 80),
      v: wild(-9000, 9000)
    }),
    (x) => {
      const s0 = run(MID, DUR, W, x.warm)[x.warm.length];
      const still = M.stepVelocitySeek(s0, s0.lastOffsetX, s0.lastTimeMs + x.dt, x.v, W, DUR);
      if (still.positionMs !== s0.positionMs || still.smoothedSpeed > s0.smoothedSpeed) return false;
      if (still.direction !== s0.direction) return false;
      const dup = M.stepVelocitySeek(s0, s0.lastOffsetX + x.dx, s0.lastTimeMs + Math.min(0, x.dt), x.v, W, DUR);
      if (dup.smoothedSpeed > s0.smoothedSpeed) return false;
      if (dup.lastTimeMs !== s0.lastTimeMs) return false;
      return true;
    },
    { numRuns: 400 }
  );

  await suite.property(
    'boundary: pinned at 0/duration, reversing leaves the edge on the very next frame',
    arb.record({ toEnd: arb.bool(), back: arb.float(1, 20) }),
    (x) => {
      const dur = 30000;
      const dir = x.toEnd ? 1 : -1;
      const frames = [];
      for (let i = 0; i < 30; i++) frames.push({ dx: dir * 80, dt: 16, v: dir * 3000 });
      frames.push({ dx: -dir * x.back, dt: 16, v: -dir * 200 });
      const st = run(15000, dur, 400, frames);
      const pinned = st[st.length - 2].positionMs;
      const after = st[st.length - 1].positionMs;
      if (pinned !== (x.toEnd ? dur : 0)) return false;
      return x.toEnd ? after < dur : after > 0;
    }
  );

  await suite.property(
    'speedTierFor maps applied gain to fine / normal / fast',
    arb.float(0, 5000),
    (s) => {
      const g = M.velocityGain(s);
      const tier = M.speedTierFor(g);
      if (s <= 80) return tier === SeekSpeedTier.FINE;
      if (s >= 220 && s <= 350) return tier === SeekSpeedTier.NORMAL;
      if (s >= 1200) return tier === SeekSpeedTier.FAST;
      return [SeekSpeedTier.FINE, SeekSpeedTier.NORMAL, SeekSpeedTier.FAST].includes(tier);
    },
    { regressionInputs: [NaN] }
  );

  // --- 3. Hardened legacy helpers ---
  await suite.property(
    'legacy PlayerGestureMath helpers never leak NaN/Infinity and respect ranges',
    arb.record({
      a: wild(-5000, 1e7), b: wild(-2000, 2000), c: wild(-100, 2000), d: wild(-100, 1e7), m: wild(-5, 30)
    }),
    (x) => {
      const ax = M.axisFor(x.a, x.b);
      if ((!Number.isFinite(x.a) || !Number.isFinite(x.b)) && ax !== GestureAxis.NONE) return false;
      const outs = [
        [M.seekSpan(x.d), 0, Infinity],
        [M.seekTarget(x.a, x.b, x.c, x.d), 0, Number.isFinite(x.d) && x.d > 0 && Number.isFinite(x.c) && x.c > 0 ? x.d : Infinity],
        [M.brightnessFor(x.a, x.b, x.c), 0, 1],
        [M.volumeGainFor(x.a, x.b, x.c), 0, 1],
        [M.volumeLevelFor(x.m, x.b, x.c, x.m), 0, Number.isFinite(x.m) && x.m > 0 ? x.m : 0],
        [M.zoomScale(x.a, x.b), 1, 3],
        [M.maxTranslate(x.a, x.c), 0, Infinity]
      ];
      return outs.every(([v, lo, hi]) => Number.isFinite(v) && v >= lo && v <= hi);
    },
    {
      numRuns: 400,
      regressionInputs: [
        { a: NaN, b: 5, c: 100, d: 60000, m: 15 },
        { a: 20, b: 0, c: 0, d: 60000, m: 15 },
        { a: Infinity, b: Infinity, c: Infinity, d: Infinity, m: Infinity }
      ]
    }
  );

  await suite.property(
    'legacy regressions: axisFor(NaN,5)=NONE, volumeLevelFor(20,0,0,15)=15, zoomScale(1,NaN)=1',
    arb.constant(0),
    () => M.axisFor(NaN, 5) === GestureAxis.NONE &&
      M.volumeLevelFor(20, 0, 0, 15) === 15 &&
      M.zoomScale(1, NaN) === 1 &&
      M.seekTarget(NaN, 0, 100, 60000) === 0 &&
      M.brightnessFor(0.5, NaN, 100) === 0.5 &&
      M.axisFor(10, 1) === GestureAxis.HORIZONTAL &&
      M.seekSpan(600000) === 60000,
    { numRuns: 1 }
  );

  const summary = suite.summary();
  env.cleanup();
  return summary;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  runVelocitySeekProperties().then((s) => {
    process.exit(s.failed > 0 ? 1 : 0);
  });
}
