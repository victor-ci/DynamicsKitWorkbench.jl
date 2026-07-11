import { describe, expect, it } from 'vitest';
import {
  MAX_RENDERED_MARKER_POINTS,
  decimateIndexedValues,
  decimatePointRows,
  forEachSampledIndex,
} from '../decimation';

describe('decimateIndexedValues', () => {
  it('returns the input untouched when at or below the cap', () => {
    const items = [1, 2, 3];
    const out = decimateIndexedValues(items, 10);
    expect(out.decimated).toBe(false);
    expect(out.items).toBe(items);
    expect(out.originalCount).toBe(3);
  });

  it('downsamples to roughly the cap and always keeps the last element', () => {
    const items = Array.from({ length: 1000 }, (_, i) => i);
    const out = decimateIndexedValues(items, 100);
    expect(out.decimated).toBe(true);
    expect(out.originalCount).toBe(1000);
    expect(out.items.length).toBeLessThanOrEqual(101); // cap + appended last
    expect(out.items[0]).toBe(0);
    expect(out.items[out.items.length - 1]).toBe(999);
  });

  it('does not duplicate the last element when the stride already lands on it', () => {
    const items = [0, 1, 2, 3]; // cap 2 -> stride 2 -> [0,2] then append 3
    const out = decimateIndexedValues(items, 2);
    expect(out.items).toEqual([0, 2, 3]);
  });

  it('passes an empty array through untouched', () => {
    const out = decimateIndexedValues([] as number[], 5);
    expect(out.decimated).toBe(false);
    expect(out.items).toEqual([]);
    expect(out.originalCount).toBe(0);
  });

  it('defaults to MAX_RENDERED_MARKER_POINTS', () => {
    const items = Array.from({ length: MAX_RENDERED_MARKER_POINTS + 50 }, (_, i) => i);
    expect(decimateIndexedValues(items).decimated).toBe(true);
    expect(decimateIndexedValues(items.slice(0, 10)).decimated).toBe(false);
  });
});

describe('decimatePointRows', () => {
  it('delegates to decimateIndexedValues over dictionary rows', () => {
    const rows = Array.from({ length: 500 }, (_, i) => ({ x: i }));
    const out = decimatePointRows(rows, 50);
    expect(out.decimated).toBe(true);
    expect(out.items[out.items.length - 1]).toBe(rows[rows.length - 1]);
  });
});

describe('forEachSampledIndex', () => {
  it('visits every index when count is within the cap', () => {
    const seen: number[] = [];
    forEachSampledIndex(4, 10, (i) => seen.push(i));
    expect(seen).toEqual([0, 1, 2, 3]);
  });

  it('visits at most maxPoints indices and always includes first and last', () => {
    const seen: number[] = [];
    forEachSampledIndex(1000, 100, (i) => seen.push(i));
    expect(seen.length).toBeLessThanOrEqual(100);
    expect(seen[0]).toBe(0);
    expect(seen[seen.length - 1]).toBe(999);
    // strictly increasing, no repeats
    for (let k = 1; k < seen.length; k += 1) expect(seen[k]).toBeGreaterThan(seen[k - 1]);
  });

  it('does nothing for a non-positive count', () => {
    const seen: number[] = [];
    forEachSampledIndex(0, 10, (i) => seen.push(i));
    expect(seen).toEqual([]);
  });

  it('visits all indices when maxPoints is not finite', () => {
    const seen: number[] = [];
    forEachSampledIndex(5, Infinity, (i) => seen.push(i));
    expect(seen).toEqual([0, 1, 2, 3, 4]);
  });
});
