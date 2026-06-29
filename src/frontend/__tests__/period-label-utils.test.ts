import { describe, expect, it } from 'vitest';
import { buildPeriodLabelPlacements, normalizePeriodLabelMode, normalizePeriodLabelOffsets } from '../period-label-utils';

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
