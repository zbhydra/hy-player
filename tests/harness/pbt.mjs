// Deterministic Property-Based Testing framework with shrinking & stateful model testing.

export class Rng {
  constructor(seed = 0x12345678) {
    this.state = (seed >>> 0) || 1;
  }

  nextUint32() {
    // SplitMix32
    let z = (this.state = (this.state + 0x9e3779b9) >>> 0);
    z = Math.imul(z ^ (z >>> 16), 0x85ebca6b) >>> 0;
    z = Math.imul(z ^ (z >>> 13), 0xc2b2ae35) >>> 0;
    return (z ^ (z >>> 16)) >>> 0;
  }

  nextFloat() {
    return this.nextUint32() / 0x100000000;
  }

  int(min, max) {
    if (max <= min) return min;
    const span = max - min + 1;
    return min + Math.floor(this.nextFloat() * span);
  }

  bool(p = 0.5) {
    return this.nextFloat() < p;
  }

  pick(arr) {
    return arr[this.int(0, arr.length - 1)];
  }

  fork() {
    return new Rng(this.nextUint32());
  }
}

export class Arbitrary {
  constructor(generate, shrink = () => []) {
    this.generate = generate;
    this.shrink = shrink;
  }

  map(fn) {
    return new Arbitrary(
      (rng, size) => fn(this.generate(rng, size)),
      () => []
    );
  }

  filter(pred, maxTries = 50) {
    return new Arbitrary((rng, size) => {
      for (let i = 0; i < maxTries; i++) {
        const v = this.generate(rng, size);
        if (pred(v)) return v;
      }
      throw new Error('Arbitrary.filter exceeded maxTries');
    }, (v) => [...this.shrink(v)].filter(pred));
  }
}

export const arb = {
  constant(v) {
    return new Arbitrary(() => v, () => []);
  },

  bool(p = 0.5) {
    return new Arbitrary((rng) => rng.bool(p), (v) => (v ? [false] : []));
  },

  int(min = -1000, max = 1000) {
    return new Arbitrary(
      (rng) => {
        const edge = rng.int(0, 9);
        if (edge === 0) return min;
        if (edge === 1) return max;
        if (edge === 2 && min <= 0 && max >= 0) return 0;
        if (edge === 3 && min <= 1 && max >= 1) return 1;
        if (edge === 4 && min <= -1 && max >= -1) return -1;
        return rng.int(min, max);
      },
      (v) => {
        const out = [];
        const target = min <= 0 && max >= 0 ? 0 : min;
        if (v === target) return out;
        out.push(target);
        let step = Math.trunc((v - target) / 2);
        while (step !== 0) {
          const cand = v - step;
          if (cand >= min && cand <= max && cand !== v) out.push(cand);
          step = Math.trunc(step / 2);
        }
        return out;
      }
    );
  },

  float(min = -1000, max = 1000, includeSpecial = false) {
    return new Arbitrary(
      (rng) => {
        if (includeSpecial && rng.int(0, 12) === 0) {
          return rng.pick([NaN, Infinity, -Infinity, -0, 0, Number.MAX_SAFE_INTEGER, -Number.MAX_SAFE_INTEGER]);
        }
        const edge = rng.int(0, 8);
        if (edge === 0) return min;
        if (edge === 1) return max;
        if (edge === 2 && min <= 0 && max >= 0) return 0;
        return min + rng.nextFloat() * (max - min);
      },
      (v) => {
        if (!Number.isFinite(v)) return [0];
        if (v === 0) return [];
        return [0, v / 2];
      }
    );
  },

  oneOf(...arbs) {
    return new Arbitrary(
      (rng, size) => rng.pick(arbs).generate(rng, size),
      () => []
    );
  },

  pick(values) {
    return new Arbitrary(
      (rng) => rng.pick(values),
      (v) => (values.length > 0 && v !== values[0] ? [values[0]] : [])
    );
  },

  string(minLen = 0, maxLen = 40, alphabet = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-./:\\?&=%#"\'<>;[]()\t\n') {
    return new Arbitrary(
      (rng, size) => {
        const len = rng.int(minLen, Math.min(maxLen, Math.max(minLen, size)));
        let s = '';
        for (let i = 0; i < len; i++) {
          s += alphabet[rng.int(0, alphabet.length - 1)];
        }
        return s;
      },
      (v) => {
        if (v.length <= minLen) return [];
        const out = [];
        if (minLen === 0) out.push('');
        const half = Math.max(minLen, Math.floor(v.length / 2));
        if (half < v.length) {
          out.push(v.slice(0, half));
          out.push(v.slice(v.length - half));
        }
        if (v.length - 1 >= minLen) {
          out.push(v.slice(0, -1));
          out.push(v.slice(1));
        }
        return out;
      }
    );
  },

  unicodeString(minLen = 0, maxLen = 30) {
    const pool = [
      'a', 'Z', '0', ' ', '/', '\\', '.', '_', '-', '?', '&', '=', '%', '#', ':',
      '\u0000', '\r', '\n', '\t', '\uFEFF', '<', '>', '"', "'", '&amp;',
      '中', '文', '繁', '體', '日', '本', '語', '한', '글', '🎬', '🎵', 'é', 'ü'
    ];
    return new Arbitrary(
      (rng, size) => {
        const len = rng.int(minLen, Math.min(maxLen, Math.max(minLen, size)));
        let s = '';
        for (let i = 0; i < len; i++) s += rng.pick(pool);
        return s;
      },
      (v) => (v.length > minLen ? [v.slice(0, Math.floor(v.length / 2)), v.slice(0, -1)] : [])
    );
  },

  bytes(minLen = 0, maxLen = 256) {
    return new Arbitrary(
      (rng, size) => {
        const len = rng.int(minLen, Math.min(maxLen, Math.max(minLen, size * 4)));
        const out = new Uint8Array(len);
        for (let i = 0; i < len; i++) out[i] = rng.int(0, 255);
        return out;
      },
      (buf) => {
        if (buf.length <= minLen) return [];
        const half = Math.max(minLen, Math.floor(buf.length / 2));
        return [buf.slice(0, half), buf.slice(buf.length - half)];
      }
    );
  },

  array(elemArb, minLen = 0, maxLen = 25) {
    return new Arbitrary(
      (rng, size) => {
        const len = rng.int(minLen, Math.min(maxLen, Math.max(minLen, size)));
        const out = [];
        for (let i = 0; i < len; i++) out.push(elemArb.generate(rng, size));
        return out;
      },
      (arr) => {
        const out = [];
        if (arr.length <= minLen) return out;
        if (minLen === 0) out.push([]);
        const half = Math.max(minLen, Math.floor(arr.length / 2));
        if (half < arr.length) {
          out.push(arr.slice(0, half));
          out.push(arr.slice(arr.length - half));
        }
        for (let i = 0; i < Math.min(arr.length, 6); i++) {
          if (arr.length - 1 >= minLen) {
            out.push([...arr.slice(0, i), ...arr.slice(i + 1)]);
          }
        }
        return out;
      }
    );
  },

  record(spec) {
    const keys = Object.keys(spec);
    return new Arbitrary(
      (rng, size) => {
        const obj = {};
        for (const k of keys) obj[k] = spec[k].generate(rng, size);
        return obj;
      },
      (val) => {
        const out = [];
        for (const k of keys) {
          for (const shrunk of spec[k].shrink(val[k])) {
            out.push({ ...val, [k]: shrunk });
          }
        }
        return out;
      }
    );
  },

  tuple(...arbs) {
    return new Arbitrary(
      (rng, size) => arbs.map((a) => a.generate(rng, size)),
      (vals) => {
        const out = [];
        for (let i = 0; i < arbs.length; i++) {
          for (const s of arbs[i].shrink(vals[i])) {
            const copy = vals.slice();
            copy[i] = s;
            out.push(copy);
          }
        }
        return out;
      }
    );
  }
};

export async function checkProperty(name, arbitrary, predicate, options = {}) {
  const numRuns = options.numRuns ?? 150;
  const seed = options.seed ?? 0xC0FFEE01;
  const regressionSeeds = options.regressionInputs ?? [];
  const rng = new Rng(seed);

  const bugIds = options.bugIds ?? [];

  const testOne = async (input) => {
    try {
      const ok = await predicate(input);
      if (ok === false) return { ok: false, error: new Error('Property returned false') };
      return { ok: true };
    } catch (err) {
      return { ok: false, error: err };
    }
  };

  for (let i = 0; i < regressionSeeds.length; i++) {
    const res = await testOne(regressionSeeds[i]);
    if (!res.ok) {
      return {
        name,
        bugIds,
        passed: false,
        runs: i + 1,
        seed,
        counterexample: regressionSeeds[i],
        error: res.error?.message ?? String(res.error)
      };
    }
  }

  for (let run = 0; run < numRuns; run++) {
    const size = 4 + Math.floor((run / numRuns) * 40);
    const input = arbitrary.generate(rng, size);
    const res = await testOne(input);
    if (!res.ok) {
      // Shrink loop (up to 60 steps)
      let minimal = input;
      let minError = res.error;
      for (let step = 0; step < 60; step++) {
        let shrunk = false;
        const candidates = arbitrary.shrink(minimal);
        for (const cand of candidates) {
          const r2 = await testOne(cand);
          if (!r2.ok) {
            minimal = cand;
            minError = r2.error;
            shrunk = true;
            break;
          }
        }
        if (!shrunk) break;
      }
      return {
        name,
        bugIds,
        passed: false,
        runs: run + 1,
        seed,
        counterexample: minimal,
        error: minError?.message ?? String(minError)
      };
    }
  }

  return { name, bugIds, passed: true, runs: numRuns + regressionSeeds.length, seed };
}

export class PropertySuite {
  constructor(title) {
    this.title = title;
    this.results = [];
  }

  async property(name, arbitrary, predicate, options = {}) {
    const res = await checkProperty(name, arbitrary, predicate, options);
    this.results.push(res);
    const tag = res.passed ? 'PASS' : 'FAIL';
    const idsLabel = res.bugIds && res.bugIds.length > 0 ? ` [${res.bugIds.join(', ')}]` : '';
    const extra = res.passed
      ? `(${res.runs} cases)`
      : `\n    Error: ${res.error}\n    Minimal counterexample: ${JSON.stringify(res.counterexample)}`;
    console.log(`  [${tag}]${idsLabel} ${name} ${extra}`);
    return res;
  }

  summary() {
    const passed = this.results.filter((r) => r.passed).length;
    const failed = this.results.length - passed;
    const coveredBugIds = new Set();
    for (const r of this.results) {
      if (r.passed && r.bugIds) {
        for (const id of r.bugIds) coveredBugIds.add(id);
      }
    }
    console.log(`\n=== ${this.title}: ${passed}/${this.results.length} passed (${failed} failed, ${coveredBugIds.size} bug IDs covered) ===`);
    return { total: this.results.length, passed, failed, coveredBugIds: [...coveredBugIds], results: this.results };
  }
}
