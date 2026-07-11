import { describe, expect, it } from 'vitest';
import { resolveHeatmapView, robustSymmetricLyapunovRange } from '../heatmap-utils';
import { lyapunovDisplayFromControls } from '../build-figure';

describe('robustSymmetricLyapunovRange', () => {
  it('clamps symmetrically at the quantile of |λ| so outliers saturate', () => {
    // 100 well-behaved cells plus one -50 outlier: the p98 bound must stay
    // near the bulk, not blow out to 50.
    const bulk = Array.from({ length: 100 }, (_, i) => (i / 100) * 0.5 - 0.25);
    const range = robustSymmetricLyapunovRange([bulk, [-50]], 0.98);
    expect(range).not.toBeNull();
    expect(range!.colorMax).toBeLessThan(1);
    expect(range!.colorMin).toBe(-range!.colorMax);
  });

  it('ignores non-finite cells and returns null for empty grids', () => {
    expect(robustSymmetricLyapunovRange([[null, undefined, NaN]])).toBeNull();
    expect(robustSymmetricLyapunovRange([])).toBeNull();
    const range = robustSymmetricLyapunovRange([[0.2, null, -0.4]]);
    expect(range).toEqual({ colorMin: -0.4, colorMax: 0.4 });
  });
});

describe('lyapunovDisplayFromControls', () => {
  const spec = { lyapunovLayer: { z: [[-2, -0.1, 0.1, 0.3]] } };

  it('robust mode computes a quantile clamp; full mode leaves nulls for ±|λ|max', () => {
    const robust = lyapunovDisplayFromControls(spec, {
      lyapunovRangeMode: 'robust',
      lyapunovColorMin: null,
      lyapunovColorMax: null,
      lyapunovMaskXBelow: null,
    });
    expect(robust.colorMax).toBeGreaterThan(0);
    expect(robust.colorMin).toBe(-robust.colorMax!);

    const full = lyapunovDisplayFromControls(spec, {
      lyapunovRangeMode: 'full',
      lyapunovColorMin: 0.1,
      lyapunovColorMax: 0.2,
      lyapunovMaskXBelow: null,
    });
    expect(full).toEqual({ colorMin: null, colorMax: null, maskXBelow: null });
  });

  it('custom mode passes the user bounds and the mask through', () => {
    expect(
      lyapunovDisplayFromControls(spec, {
        lyapunovRangeMode: 'custom',
        lyapunovColorMin: -0.2,
        lyapunovColorMax: 0.4,
        lyapunovMaskXBelow: 0.05,
      }),
    ).toEqual({ colorMin: -0.2, colorMax: 0.4, maskXBelow: 0.05 });
  });

  it('threads into resolveHeatmapView as the effective color range', () => {
    const view = resolveHeatmapView(
      {
        x: [0, 1, 2, 3],
        z: [[1, 1, 2, 2]],
        lyapunovLayer: { z: [[-2, -0.1, 0.1, 0.3]] },
        lyapunovDisplay: { colorMin: -0.3, colorMax: 0.3, maskXBelow: 1 },
      },
      'lyapunov',
    );
    expect(view.lyapunovColorMin).toBe(-0.3);
    expect(view.lyapunovColorMax).toBe(0.3);
    // Column x=0 sits left of the mask threshold and blanks out.
    expect(view.zValues[0][0]).toBeNull();
    expect(view.zValues[0][1]).toBe(-0.1);
  });
});
