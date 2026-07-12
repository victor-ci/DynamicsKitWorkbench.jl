import { describe, expect, it } from 'vitest';
import {
  largestTriangleThreeBuckets,
  traceNumericArray,
  tracePointCount,
  traceSharedColumnArray,
  traceSharedColumnCount,
} from '../trace-data';

describe('trace-data helpers', () => {
  it('uses the full shared column length when columnIndices is empty', () => {
    const snapshot = {
      traceColumns: {
        'branch:1': {
          param: [0.1, 0.2, 0.3],
          x1: [1, 2, 3],
        },
      },
    };
    const trace = { columnRef: 'branch:1', columnIndices: [], period: 4, phase: 2, regime: 1, stability: 'stable' };

    expect(traceSharedColumnCount(snapshot, trace)).toBe(3);
    expect(tracePointCount(snapshot, trace)).toBe(3);
    expect(traceSharedColumnArray(snapshot, trace, 'x1')).toEqual([1, 2, 3]);
    expect(traceNumericArray(snapshot, trace, 'period')).toEqual([4, 4, 4]);
    expect(traceNumericArray(snapshot, trace, 'stabilityCode')).toEqual([1, 1, 1]);
  });

  it('maps selected shared-column indices with 1-based indexing', () => {
    const snapshot = { traceColumns: { ref: { param: [10, 20, 30, 40], x1: [1, 2, 3, 4] } } };
    const trace = { columnRef: 'ref', columnIndices: [2, 4], period: 2, phase: 1, regime: 5, stability: 'unstable' };

    expect(tracePointCount(snapshot, trace)).toBe(2);
    expect(traceSharedColumnArray(snapshot, trace, 'param')).toEqual([20, 40]);
    expect(traceNumericArray(snapshot, trace, 'x1')).toEqual([2, 4]);
    expect(traceNumericArray(snapshot, trace, 'phase')).toEqual([1, 1]);
    expect(traceNumericArray(snapshot, trace, 'stabilityCode')).toEqual([0, 0]);
  });

  it('ignores invalid shared-column indices and keeps derived array lengths consistent', () => {
    const snapshot = { traceColumns: { ref: { param: [10, 20, 30, 40], x1: [1, 2, 3, 4] } } };
    const trace = { columnRef: 'ref', columnIndices: [0, -2, 2.5, 3, 99], period: 7, phase: 4, regime: 2, stability: 'stable' };

    expect(tracePointCount(snapshot, trace)).toBe(1);
    expect(traceSharedColumnArray(snapshot, trace, 'param')).toEqual([30]);
    expect(traceNumericArray(snapshot, trace, 'x1')).toEqual([3]);
    expect(traceNumericArray(snapshot, trace, 'period')).toEqual([7]);
    expect(traceNumericArray(snapshot, trace, 'stabilityCode')).toEqual([1]);
  });

  it('falls back to the full shared column when all provided indices are invalid', () => {
    const snapshot = { traceColumns: { ref: { param: [10, 20, 30], x1: [1, 2, 3] } } };
    const trace = { columnRef: 'ref', columnIndices: [0, -1, 4], period: 5, phase: 3, regime: 9, stability: 'unstable' };

    expect(tracePointCount(snapshot, trace)).toBe(3);
    expect(traceSharedColumnArray(snapshot, trace, 'param')).toEqual([10, 20, 30]);
    expect(traceNumericArray(snapshot, trace, 'phase')).toEqual([3, 3, 3]);
    expect(traceNumericArray(snapshot, trace, 'stabilityCode')).toEqual([0, 0, 0]);
  });

  it('falls back to inline arrays when no shared columns are present', () => {
    const trace = { x: [0.1, 0.2], y: [3.1, 3.2], properties: { custom: [7, 8] }, period: 1, stability: 'stable' };

    expect(tracePointCount(null, trace)).toBe(2);
    expect(traceNumericArray(null, trace, 'param')).toEqual([0.1, 0.2]);
    expect(traceNumericArray(null, trace, 'x1')).toEqual([3.1, 3.2]);
    expect(traceNumericArray(null, trace, 'custom')).toEqual([7, 8]);
  });

  it('maps basin trace metadata to numeric arrays', () => {
    const trace = {
      x: [0.1, 0.2, 0.3],
      y: [1, 2, 3],
      basinIndex: 1,
      basinConfidence: 0.75,
      basinObserved: true,
    };

    expect(traceNumericArray(null, trace, 'basinIndex')).toEqual([1, 1, 1]);
    expect(traceNumericArray(null, trace, 'basinConfidence')).toEqual([0.75, 0.75, 0.75]);
    expect(traceNumericArray(null, trace, 'basinObserved')).toEqual([1, 1, 1]);
    const nullObservedTrace = { ...trace, basinObserved: null } as unknown as typeof trace;
    const falseObservedTrace = { ...trace, basinObserved: false } as typeof trace;
    expect(traceNumericArray(null, nullObservedTrace, 'basinObserved')).toEqual([0, 0, 0]);
    expect(traceNumericArray(null, falseObservedTrace, 'basinObserved')).toEqual([0, 0, 0]);
  });
});

describe('largestTriangleThreeBuckets', () => {
  it('returns every index when no decimation is needed', () => {
    const xs = [0, 1, 2, 3];
    const ys = [0, 1, 0, 1];
    expect(largestTriangleThreeBuckets(xs, ys, 4)).toEqual([0, 1, 2, 3]);
    expect(largestTriangleThreeBuckets(xs, ys, 10)).toEqual([0, 1, 2, 3]);
    expect(largestTriangleThreeBuckets(xs, ys, 2)).toEqual([0, 1, 2, 3]);
  });

  it('always keeps the first and last indices', () => {
    const n = 1000;
    const xs = Array.from({ length: n }, (_, i) => i);
    const ys = xs.map((x) => Math.sin(x / 10));
    const indices = largestTriangleThreeBuckets(xs, ys, 50);
    expect(indices.length).toBe(50);
    expect(indices[0]).toBe(0);
    expect(indices[indices.length - 1]).toBe(n - 1);
    // strictly increasing — never revisits a bucket
    for (let i = 1; i < indices.length; i += 1) {
      expect(indices[i]).toBeGreaterThan(indices[i - 1]);
    }
  });

  it('preserves a narrow spike that a uniform stride would skip', () => {
    const n = 600;
    const xs = Array.from({ length: n }, (_, i) => i);
    const ys = xs.map(() => 0);
    const spikeIndex = 301;
    ys[spikeIndex] = 100; // single-sample spike between two stride samples

    const stride = Math.max(1, Math.ceil(n / 50));
    const strideHitsSpike = spikeIndex % stride === 0;
    expect(strideHitsSpike).toBe(false); // uniform stride misses it

    const indices = largestTriangleThreeBuckets(xs, ys, 50);
    expect(indices).toContain(spikeIndex); // LTTB keeps the extremum
  });

  it('tolerates non-monotonic x (folded branches)', () => {
    const n = 400;
    // x folds back on itself; LTTB buckets by index, so this must not throw.
    const xs = Array.from({ length: n }, (_, i) => Math.cos(i / 20));
    const ys = Array.from({ length: n }, (_, i) => Math.sin(i / 20));
    const indices = largestTriangleThreeBuckets(xs, ys, 40);
    expect(indices.length).toBe(40);
    expect(indices[0]).toBe(0);
    expect(indices[indices.length - 1]).toBe(n - 1);
  });
});
