import { describe, expect, it } from 'vitest';
import {
  branchColorPalette,
  categoricalColor,
  chaoticColor,
  createPaletteRegistry,
  legendValueLabel,
  periodColor,
  periodHeatmapColor,
  periodHeatmapPalette,
  periodOverflowColor,
} from '../color-utils';

describe('color-utils', () => {
  it('assigns categorical colors with an O(1) next-index counter', () => {
    const registry = createPaletteRegistry();

    expect(categoricalColor('alpha', registry)).toBe(branchColorPalette[0]);
    expect(categoricalColor('beta', registry)).toBe(branchColorPalette[1]);
    expect(categoricalColor('alpha', registry)).toBe(branchColorPalette[0]);
    expect(registry.__nextIndex).toBe(2);
    expect(registry.values.alpha).toBe(branchColorPalette[0]);
  });

  it('wraps categorical colors deterministically across the palette', () => {
    const registry = createPaletteRegistry();
    for (let idx = 0; idx < branchColorPalette.length; idx += 1) {
      expect(categoricalColor(`key-${idx}`, registry)).toBe(branchColorPalette[idx]);
    }
    expect(categoricalColor('wrapped', registry)).toBe(branchColorPalette[0]);
  });

  it('maps periods directly to deterministic palette entries', () => {
    expect(periodColor(1)).toBe(branchColorPalette[0]);
    expect(periodColor(2)).toBe(branchColorPalette[1]);
    expect(periodColor(null, 3)).toBe(branchColorPalette[2]);
  });

  it('uses an overflow color instead of wrapping high periods', () => {
    expect(periodColor(branchColorPalette.length)).toBe(branchColorPalette[branchColorPalette.length - 1]);
    expect(periodColor(branchColorPalette.length + 1)).toBe(periodOverflowColor);
    expect(periodColor(9999)).toBe(periodOverflowColor);
  });

  it('maps heatmap periods without colliding period 0 and period N', () => {
    expect(periodHeatmapColor(0)).toBe(chaoticColor);
    expect(periodHeatmapColor(-3)).toBe(chaoticColor);
    expect(periodHeatmapColor(NaN)).toBe(chaoticColor);
    expect(periodHeatmapColor(1)).toBe(periodHeatmapPalette[0]);
    expect(periodHeatmapColor(periodHeatmapPalette.length)).toBe(periodHeatmapPalette[periodHeatmapPalette.length - 1]);
    expect(periodHeatmapColor(periodHeatmapPalette.length + 1)).toBe(periodOverflowColor);
    // The historical collision: period 0 (chaotic) and the palette length must differ.
    expect(periodHeatmapColor(0)).not.toBe(periodHeatmapColor(periodHeatmapPalette.length));
  });

  it('keeps every heatmap palette entry distinct', () => {
    expect(new Set(periodHeatmapPalette).size).toBe(periodHeatmapPalette.length);
    expect(periodHeatmapPalette.length).toBeGreaterThanOrEqual(16);
  });

  it('formats legend value labels by color mode', () => {
    expect(legendValueLabel('branchId', 'abcdef123456')).toBe('branch abcdef12');
    expect(legendValueLabel('familyId', 'family-12')).toBe('Family 12');
    expect(legendValueLabel('basinId', 'seed:0.0, 0.01, 0.0')).toBe('Seed basin 0.0, 0.01, 0.0');
    expect(legendValueLabel('generation', 2)).toBe('generation 2');
    expect(legendValueLabel('regime', 5)).toBe('regime 5');
    expect(legendValueLabel('phase', 3)).toBe('phase 3');
    expect(legendValueLabel('period', 8)).toBe('P8');
    expect(legendValueLabel('source', '')).toBe('source');
  });
});
