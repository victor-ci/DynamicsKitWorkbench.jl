import { describe, expect, it } from 'vitest';
import {
  heatmapZoomAssignments,
  interpretHeatmapZoomRelayout,
  maskHeatmapColumnsBelowX,
  matrixMaxNumeric,
  matrixMinNumeric,
  resolveHeatmapView,
  sampleHeatmapGridForContours,
} from '../heatmap-utils';

describe('matrixMaxNumeric', () => {
  it('returns the floor when the matrix is empty', () => {
    expect(matrixMaxNumeric([], 1)).toBe(1);
    expect(matrixMaxNumeric([[]], 5)).toBe(5);
  });

  it('returns the floor when the max element is below it', () => {
    expect(matrixMaxNumeric([[0, 0], [0, 0]], 3)).toBe(3);
  });

  it('treats null / undefined / NaN as zero', () => {
    expect(matrixMaxNumeric([[null as unknown as number, undefined as unknown as number, NaN]], 0)).toBe(0);
    expect(matrixMaxNumeric([[2, null as unknown as number, 7]], 0)).toBe(7);
  });

  it('finds the max across an asymmetric matrix', () => {
    expect(matrixMaxNumeric([[1, 2, 3], [4, 5, 6, 7], [8]], 0)).toBe(8);
  });

  it('does not overflow the call stack on large grids', () => {
    // 600 × 600 = 360,000 cells — well past the JS spread-arg limit (~65k).
    // The bug we are guarding against was:
    //   Math.max(1, ...plotSpec.z.flat())
    // which threw "Maximum call stack size exceeded" on 411×411 bifurcation
    // maps in production. matrixMaxNumeric must scale linearly with no
    // positional-arg expansion.
    const n = 600;
    const matrix: number[][] = new Array(n);
    for (let i = 0; i < n; i++) {
      const row = new Array(n);
      for (let j = 0; j < n; j++) row[j] = (i * 31 + j) % 12;
      matrix[i] = row;
    }
    expect(matrixMaxNumeric(matrix, 1)).toBe(11);
  });
});

describe('matrixMinNumeric', () => {
  it('returns the ceiling when the matrix is empty', () => {
    expect(matrixMinNumeric([], 1)).toBe(1);
    expect(matrixMinNumeric([[]], 5)).toBe(5);
  });

  it('ignores non-finite values and finds the minimum finite entry', () => {
    expect(matrixMinNumeric([[NaN, undefined as unknown as number], [4, -2, 7]], 3)).toBe(-2);
    expect(matrixMinNumeric([[null as unknown as number, 8]], 2)).toBe(0);
  });
});

describe('interpretHeatmapZoomRelayout', () => {
  it('captures a zoom box from relayout range fields', () => {
    expect(interpretHeatmapZoomRelayout({
      'xaxis.range[0]': 3,
      'xaxis.range[1]': 1,
      'yaxis.range[0]': -2,
      'yaxis.range[1]': 4,
    })).toEqual({
      kind: 'set',
      zoom: { xMin: 1, xMax: 3, yMin: -2, yMax: 4 },
    });
  });

  it('clears the stored zoom on autorange reset', () => {
    expect(interpretHeatmapZoomRelayout({ 'xaxis.autorange': true })).toEqual({ kind: 'clear' });
    expect(interpretHeatmapZoomRelayout({ autosize: true })).toEqual({ kind: 'clear' });
  });
});

describe('heatmapZoomAssignments', () => {
  const zoom = { xMin: 1, xMax: 2, yMin: 3, yMax: 4 };

  it('maps basins zooms onto the initial-condition bounds inputs', () => {
    expect(heatmapZoomAssignments('basins', zoom)).toEqual([
      { fieldId: 'gridXMin', value: '1' },
      { fieldId: 'gridXMax', value: '2' },
      { fieldId: 'gridYMin', value: '3' },
      { fieldId: 'gridYMax', value: '4' },
    ]);
  });

  it('maps bifurcation-map zooms onto the parameter bounds inputs', () => {
    expect(heatmapZoomAssignments('bifurcation_map', zoom)).toEqual([
      { fieldId: 'mapAMin', value: '1' },
      { fieldId: 'mapAMax', value: '2' },
      { fieldId: 'mapBMin', value: '3' },
      { fieldId: 'mapBMax', value: '4' },
    ]);
  });

  it('maps direct Lyapunov-field zooms onto the same parameter bounds inputs', () => {
    expect(heatmapZoomAssignments('lyapunov_field', zoom)).toEqual([
      { fieldId: 'mapAMin', value: '1' },
      { fieldId: 'mapAMax', value: '2' },
      { fieldId: 'mapBMin', value: '3' },
      { fieldId: 'mapBMax', value: '4' },
    ]);
  });

  it('maps codim-2 zooms onto the same parameter-plane bounds as the 2D map', () => {
    expect(heatmapZoomAssignments('codim2_curves', zoom)).toEqual([
      { fieldId: 'mapAMin', value: '1' },
      { fieldId: 'mapAMax', value: '2' },
      { fieldId: 'mapBMin', value: '3' },
      { fieldId: 'mapBMax', value: '4' },
    ]);
  });

  it('returns no assignments for analyses without a zoom-rerun mapping', () => {
    expect(heatmapZoomAssignments('lyapunov_diagram', zoom)).toEqual([]);
  });
});

describe('resolveHeatmapView', () => {
  const periodZ = [[0, 1], [2, 3]];
  const lyapunovZ = [[-0.2, 0.1], [0.4, 0.0]];

  it('uses the period grid when the period view is active', () => {
    const resolved = resolveHeatmapView({
      z: periodZ,
      maxPeriod: 6,
      lyapunovLayer: { z: lyapunovZ, neutralTolerance: 1e-3 },
    }, 'period');
    expect(resolved.zValues).toBe(periodZ);
    expect(resolved.tickMode).toBe('period');
    expect(resolved.hoverTemplate).toContain('Period');
    expect(resolved.showZeroContour).toBe(false);
  });

  it('switches to the Lyapunov grid and zero-contour mode when requested', () => {
    const resolved = resolveHeatmapView({
      z: periodZ,
      lyapunovLayer: { z: lyapunovZ, neutralTolerance: 0.05 },
    }, 'lyapunov_zero_contour');
    expect(resolved.zValues).toBe(lyapunovZ);
    expect(resolved.tickMode).toBe('lyapunov');
    expect(resolved.hoverTemplate).toContain('Lyapunov');
    expect(resolved.showZeroContour).toBe(true);
    expect(resolved.maxAbsLyapunov).toBeGreaterThanOrEqual(0.4);
    expect(resolved.lyapunovColorMin).toBeLessThan(0);
    expect(resolved.lyapunovColorMax).toBeGreaterThan(0);
  });

  it('falls back to period view when no Lyapunov layer is present', () => {
    const resolved = resolveHeatmapView({ z: periodZ }, 'lyapunov');
    expect(resolved.heatmapView).toBe('period');
    expect(resolved.zValues).toBe(periodZ);
    expect(resolved.showZeroContour).toBe(false);
  });

  it('applies custom Lyapunov display clamps when provided', () => {
    const resolved = resolveHeatmapView({
      z: periodZ,
      lyapunovLayer: { z: lyapunovZ, neutralTolerance: 0.01 },
      lyapunovDisplay: { colorMin: -0.6, colorMax: 1.0 },
    }, 'lyapunov');
    expect(resolved.lyapunovColorMin).toBe(-0.6);
    expect(resolved.lyapunovColorMax).toBe(1.0);
  });

  it('preserves auto-scaling for an omitted lower clamp bound', () => {
    const resolved = resolveHeatmapView({
      z: periodZ,
      lyapunovLayer: { z: lyapunovZ, neutralTolerance: 0.01 },
      lyapunovDisplay: { colorMin: null, colorMax: 1.0 },
    }, 'lyapunov');
    expect(resolved.lyapunovColorMin).toBe(-0.4);
    expect(resolved.lyapunovColorMax).toBe(1.0);
  });

  it('preserves auto-scaling for an omitted upper clamp bound', () => {
    const resolved = resolveHeatmapView({
      z: periodZ,
      lyapunovLayer: { z: lyapunovZ, neutralTolerance: 0.01 },
      lyapunovDisplay: { colorMin: -0.6, colorMax: null },
    }, 'lyapunov');
    expect(resolved.lyapunovColorMin).toBe(-0.6);
    expect(resolved.lyapunovColorMax).toBe(0.4);
  });

  it('masks low-x Lyapunov columns before scaling', () => {
    const resolved = resolveHeatmapView({
      x: [0.005, 0.02],
      z: periodZ,
      lyapunovLayer: { z: [[9, 0.1], [9, -0.2]], neutralTolerance: 0.01 },
      lyapunovDisplay: { maskXBelow: 0.01 },
    }, 'lyapunov');
    expect(resolved.zValues).toEqual([[null, 0.1], [null, -0.2]]);
    expect(resolved.maxAbsLyapunov).toBe(0.2);
  });
});

describe('maskHeatmapColumnsBelowX', () => {
  it('returns the original matrix when no columns need masking', () => {
    const matrix = [[1, 2], [3, 4]];
    expect(maskHeatmapColumnsBelowX(matrix, [0.02, 0.03], 0.01)).toBe(matrix);
  });

  it('nulls only the columns below the threshold', () => {
    expect(maskHeatmapColumnsBelowX([[1, 2, 3]], [0.005, 0.02, 0.009], 0.01)).toEqual([[null, 2, null]]);
  });

  it('does not treat nullish x values as zero for masking', () => {
    expect(maskHeatmapColumnsBelowX([[1, 2, 3, 4]], [null, undefined, 0.005, 0.02], 0.01)).toEqual([[1, 2, null, 4]]);
  });
});

describe('sampleHeatmapGridForContours', () => {
  it('returns original references when the grid is already within the limit', () => {
    const x = [0, 1, 2];
    const y = [10, 20];
    const z = [[1, 2, 3], [4, 5, 6]];
    const sampled = sampleHeatmapGridForContours(x, y, z, 4, 4);
    expect(sampled.decimated).toBe(false);
    expect(sampled.x).toBe(x);
    expect(sampled.y).toBe(y);
    expect(sampled.z).toBe(z);
  });

  it('samples large grids while preserving both endpoints', () => {
    const x = Array.from({ length: 601 }, (_, index) => index);
    const y = Array.from({ length: 401 }, (_, index) => index * 2);
    const z = y.map((row) => x.map((column) => row * 1000 + column));
    const sampled = sampleHeatmapGridForContours(x, y, z, 220, 180);
    expect(sampled.decimated).toBe(true);
    expect(sampled.x.length).toBe(220);
    expect(sampled.y.length).toBe(180);
    expect(sampled.x[0]).toBe(0);
    expect(sampled.x[sampled.x.length - 1]).toBe(600);
    expect(sampled.y[0]).toBe(0);
    expect(sampled.y[sampled.y.length - 1]).toBe(800);
    expect((sampled.z[0] || [])[0]).toBe(0);
    expect((sampled.z[sampled.z.length - 1] || [])[sampled.x.length - 1]).toBe(800600);
  });

  it('handles zero, one, and two point contour limits predictably', () => {
    const x = [10, 20, 30, 40];
    const y = [1, 2, 3];
    const z = y.map((row) => x.map((column) => row * 100 + column));

    const zeroLimited = sampleHeatmapGridForContours(x, y, z, 0, 0);
    expect(zeroLimited.x).toEqual([]);
    expect(zeroLimited.y).toEqual([]);
    expect(zeroLimited.z).toEqual([]);
    expect(zeroLimited.decimated).toBe(true);

    const singleLimited = sampleHeatmapGridForContours(x, y, z, 1, 1);
    expect(singleLimited.x).toEqual([10]);
    expect(singleLimited.y).toEqual([1]);
    expect(singleLimited.z).toEqual([[110]]);

    const doubleLimited = sampleHeatmapGridForContours(x, y, z, 2, 2);
    expect(doubleLimited.x).toEqual([10, 40]);
    expect(doubleLimited.y).toEqual([1, 3]);
    expect(doubleLimited.z).toEqual([
      [110, 140],
      [310, 340],
    ]);
  });
});
