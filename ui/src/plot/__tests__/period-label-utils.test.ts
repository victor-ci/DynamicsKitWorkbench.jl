import { describe, expect, it } from 'vitest';
import {
  buildPeriodLabelPlacements,
  farthestSamePeriodAnchor,
  nearestSamePeriodAnchor,
  normalizePeriodLabelMode,
  normalizePeriodLabelOffsets,
} from '../period-label-utils';

describe('farthestSamePeriodAnchor', () => {
  // Two coexisting P2 groups: one near x≈0, one near x≈10.
  const candidates = [
    { period: 2, layer: 'current' as const, x: [0, 0.5, 1], y: [1, 1.1, 1.2] },
    { period: 2, layer: 'current' as const, x: [9, 9.5, 10], y: [5, 5.1, 5.2] },
    { period: 1, layer: 'current' as const, x: [100], y: [100] },
  ];

  it('lands the new label on the coexisting group away from existing labels', () => {
    const anchor = farthestSamePeriodAnchor(candidates, 2, [{ x: 0.5, y: 1.1 }]);
    expect(anchor).not.toBeNull();
    expect(anchor!.x).toBeGreaterThanOrEqual(9);
  });

  it('only considers points of the requested period', () => {
    const anchor = farthestSamePeriodAnchor(candidates, 2, [{ x: 100, y: 100 }]);
    expect(anchor!.x).toBeLessThanOrEqual(10);
  });

  it('falls back to any same-period point without existing labels, null without candidates', () => {
    expect(farthestSamePeriodAnchor(candidates, 2, [])).not.toBeNull();
    expect(farthestSamePeriodAnchor(candidates, 7, [])).toBeNull();
  });
});

describe('nearestSamePeriodAnchor', () => {
  const candidates = [
    { period: 1, layer: 'current' as const, x: [0, 1, 2], y: [0, 0, 0] },
    { period: 2, layer: 'current' as const, x: [0, 1, 2], y: [10, 10, 10] },
    { period: 2, layer: 'preview' as const, x: [5, NaN], y: [10.5, NaN] },
  ];

  it('snaps to the nearest point of the same period only', () => {
    // Target sits right on the P1 branch, but a P2 label must land on P2.
    expect(nearestSamePeriodAnchor(candidates, 2, { x: 1.1, y: 0 })).toEqual({ x: 1, y: 10 });
    expect(nearestSamePeriodAnchor(candidates, 1, { x: 1.9, y: 9 })).toEqual({ x: 2, y: 0 });
  });

  it('considers every same-period candidate and skips non-finite points', () => {
    expect(nearestSamePeriodAnchor(candidates, 2, { x: 4.8, y: 10.4 })).toEqual({ x: 5, y: 10.5 });
  });

  it('returns null without matching-period candidates or a finite target', () => {
    expect(nearestSamePeriodAnchor(candidates, 7, { x: 0, y: 0 })).toBeNull();
    expect(nearestSamePeriodAnchor(candidates, 1, { x: NaN, y: 0 })).toBeNull();
    expect(nearestSamePeriodAnchor([], 1, { x: 0, y: 0 })).toBeNull();
  });
});

describe('period-label-utils', () => {
  it('normalizes only finite annotation offsets', () => {
    expect(normalizePeriodLabelOffsets({
      1: { ax: 12, ay: -8 },
      2: { ax: '30', ay: '14' },
      3: { ax: NaN, ay: 10 },
      4: { ax: 10 },
      5: 'bad',
    })).toEqual({
      1: { ax: 12, ay: -8 },
      2: { ax: 30, ay: 14 },
    });
  });

  it('normalizes period label display modes', () => {
    expect(normalizePeriodLabelMode('legend')).toBe('legend');
    expect(normalizePeriodLabelMode('annotations')).toBe('annotations');
    expect(normalizePeriodLabelMode('off')).toBe('off');
    expect(normalizePeriodLabelMode('both')).toBe('legend');
    expect(normalizePeriodLabelMode(null, 'annotations')).toBe('annotations');
  });

  it('prefers current-layer candidates and reuses saved offsets', () => {
    expect(buildPeriodLabelPlacements([
      { period: 2.2, layer: 'reference', x: [0.1, 0.2], y: [1.1, 1.2], opacity: 0.4 },
      { period: 2, layer: 'current', x: [0.3, 0.4, 0.5], y: [1.3, 1.4, 1.5], opacity: 0.9 },
      { period: 1, layer: 'preview', x: [NaN, 0.6, 0.7], y: [NaN, 2.1, 2.2], opacity: 0.8 },
      { period: -3, layer: 'reference', x: [0.9], y: [3.2], opacity: 0.2 },
      { period: 4, layer: 'current', x: [NaN], y: [NaN], opacity: 1 },
    ], {
      1: { ax: 52, ay: -8 },
      2: { ax: 88, ay: -12 },
    })).toEqual([
      { period: 1, key: '1', x: 0.7, y: 2.2, ax: 52, ay: -8 },
      { period: 2, key: '2', x: 0.4, y: 1.4, ax: 88, ay: -12 },
    ]);
  });
});
