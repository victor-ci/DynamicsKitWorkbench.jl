import { describe, expect, it } from 'vitest';
import {
  buildSliceRunConfig,
  buildSliceSpec,
  extractSlicePeriods,
  fixedParamRange,
  fixedValueFromClick,
  isFixedValueExtrapolated,
  mapSliceContext,
  SLICE_MAX_BF_STEPS,
  sliceTargetLabel,
  sliceTargetsForSystem,
} from '../slice-utils';

const mapRunConfig = {
  mapAParam: 'beta',
  mapBParam: 'V1',
  mapALinkedParams: ['C1', 'C2'],
  mapBLinkedParams: [],
  mapAMin: 100,
  mapAMax: 300,
  mapBMin: 0,
  mapBMax: 1,
  analysisParams: { beta: 200, V1: 0.5, RL: 40 },
  // unrelated noise that must not leak into the slice
  mapASteps: 60,
};

describe('mapSliceContext', () => {
  it('extracts the slice-relevant fields with sane fallbacks', () => {
    const ctx = mapSliceContext(mapRunConfig);
    expect(ctx.mapAParam).toBe('beta');
    expect(ctx.mapBParam).toBe('V1');
    expect(ctx.mapALinkedParams).toEqual(['C1', 'C2']);
    expect(ctx.analysisParams).toEqual({ beta: 200, V1: 0.5, RL: 40 });
    const empty = mapSliceContext(undefined);
    expect(empty.mapAParam).toBe('');
    expect(empty.mapAMin).toBe(0);
    expect(empty.analysisParams).toEqual({});
  });
});

describe('fixedValueFromClick / range / extrapolation', () => {
  const ctx = mapSliceContext(mapRunConfig);

  it('holds B when sweeping A and A when sweeping B', () => {
    expect(fixedValueFromClick('sweepA', 150, 0.3)).toBe(0.3); // fixed = B = y
    expect(fixedValueFromClick('sweepB', 150, 0.3)).toBe(150); // fixed = A = x
  });

  it('reports the held parameter range', () => {
    expect(fixedParamRange(ctx, 'sweepA')).toEqual([0, 1]); // B range
    expect(fixedParamRange(ctx, 'sweepB')).toEqual([100, 300]); // A range
  });

  it('flags values outside the mapped region', () => {
    expect(isFixedValueExtrapolated(ctx, 'sweepA', 0.5)).toBe(false);
    expect(isFixedValueExtrapolated(ctx, 'sweepA', 1.5)).toBe(true);
    expect(isFixedValueExtrapolated(ctx, 'sweepB', 50)).toBe(true);
  });
});

describe('buildSliceSpec', () => {
  const ctx = mapSliceContext(mapRunConfig);

  it('sweeps A, holds B, and carries A-linked params', () => {
    const spec = buildSliceSpec(ctx, 'sweepA', 0.3);
    expect(spec).toMatchObject({
      sweptParam: 'beta',
      fixedParam: 'V1',
      fixedValue: 0.3,
      sweptMin: 100,
      sweptMax: 300,
      sweptLinked: ['C1', 'C2'],
    });
  });

  it('sweeps B, holds A, and carries B-linked params', () => {
    const spec = buildSliceSpec(ctx, 'sweepB', 250);
    expect(spec).toMatchObject({
      sweptParam: 'V1',
      fixedParam: 'beta',
      fixedValue: 250,
      sweptMin: 0,
      sweptMax: 1,
      sweptLinked: [],
    });
  });

  it('adopts and normalizes a swept sub-range (zoom)', () => {
    const spec = buildSliceSpec(ctx, 'sweepA', 0.3, { min: 260, max: 180 });
    expect(spec.sweptMin).toBe(180);
    expect(spec.sweptMax).toBe(260);
  });
});

describe('buildSliceRunConfig', () => {
  const ctx = mapSliceContext(mapRunConfig);
  const targetDefaults = {
    analysisParams: { beta: 0, V1: 0, RL: 0, extra: 9 },
    periods: [1, 2, 3],
    ds: 0.01,
    bfSteps: 120,
  };

  it('projects the slice into a valid 1D run config', () => {
    const spec = buildSliceSpec(ctx, 'sweepA', 0.3);
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults) as Record<string, unknown>;
    expect(cfg.bifurcationParam).toBe('beta');
    expect(cfg.linkedBifurcationParams).toEqual(['C1', 'C2']);
    expect(cfg.paramMin).toBe(100);
    expect(cfg.paramMax).toBe(300);
    // target defaults preserved
    expect(cfg.periods).toEqual([1, 2, 3]);
    expect(cfg.ds).toBe(0.01);
  });

  it('pins the held parameter and keeps the map run context over defaults', () => {
    const spec = buildSliceSpec(ctx, 'sweepA', 0.3);
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults) as Record<string, unknown>;
    const params = cfg.analysisParams as Record<string, number>;
    expect(params.V1).toBe(0.3); // fixed value pinned
    expect(params.beta).toBe(200); // map run context wins over target default 0
    expect(params.RL).toBe(40); // map run context preserved
    expect(params.extra).toBe(9); // target-only default still present
  });
});

describe('extractSlicePeriods', () => {
  // x = param A, y = param B, z[yIndex][xIndex].
  const grid = {
    x: [0, 1, 2],
    y: [10, 20],
    z: [
      [1, 2, 0], // B = 10
      [4, 4, 3], // B = 20
    ],
  };

  it('reads the row when sweeping A (held B)', () => {
    expect(extractSlicePeriods(grid, 'sweepA', 10)).toEqual({ periods: [1, 2], maxPeriod: 2 });
    expect(extractSlicePeriods(grid, 'sweepA', 18)).toEqual({ periods: [3, 4], maxPeriod: 4 }); // nearest B = 20
  });

  it('reads the column when sweeping B (held A)', () => {
    expect(extractSlicePeriods(grid, 'sweepB', 2)).toEqual({ periods: [3], maxPeriod: 3 });
    expect(extractSlicePeriods(grid, 'sweepB', 0)).toEqual({ periods: [1, 4], maxPeriod: 4 });
  });

  it('restricts to the swept range', () => {
    expect(extractSlicePeriods(grid, 'sweepA', 20, { min: 0, max: 0.5 })).toEqual({ periods: [4], maxPeriod: 4 });
  });

  it('excludes chaotic (0) cells and dedupes', () => {
    expect(extractSlicePeriods(grid, 'sweepA', 10).periods).not.toContain(0);
    expect(extractSlicePeriods({ x: [0, 1], y: [0], z: [[0, 0]] }, 'sweepA', 0)).toEqual({ periods: [], maxPeriod: 0 });
  });

  it('is defensive about missing/empty grids', () => {
    expect(extractSlicePeriods(null, 'sweepA', 0)).toEqual({ periods: [], maxPeriod: 0 });
    expect(extractSlicePeriods({ x: [], y: [], z: [] }, 'sweepB', 0)).toEqual({ periods: [], maxPeriod: 0 });
  });
});

describe('buildSliceRunConfig period auto-fill', () => {
  const ctx = mapSliceContext(mapRunConfig);
  const spec = buildSliceSpec(ctx, 'sweepA', 0.3);
  const targetDefaults = { analysisParams: {}, periods: [1, 2], bfSteps: 160 };
  const periodInfo = { periods: [1, 2, 4, 8], maxPeriod: 8 };

  it('threads periods + atlasMaxPeriod + bfSteps for atlas', () => {
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo, target: 'atlas' }) as Record<string, unknown>;
    expect(cfg.periods).toEqual([1, 2, 4, 8]);
    expect(cfg.atlasMaxPeriod).toBe(8);
    expect(cfg.bfSteps).toBe(240); // max(160, 30*8)
  });

  it('bumps bfSteps for brute force but sets no atlasMaxPeriod', () => {
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo, target: 'brute_force' }) as Record<string, unknown>;
    expect(cfg.periods).toEqual([1, 2, 4, 8]);
    expect(cfg.bfSteps).toBe(240);
    expect(cfg.atlasMaxPeriod).toBeUndefined();
  });

  it('sets periods for continuation without touching bfSteps', () => {
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo, target: 'continuation' }) as Record<string, unknown>;
    expect(cfg.periods).toEqual([1, 2, 4, 8]);
    expect(cfg.bfSteps).toBe(160); // unchanged default
    expect(cfg.atlasMaxPeriod).toBeUndefined();
  });

  it('keeps target defaults when the slice is all chaotic (no periods)', () => {
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo: { periods: [], maxPeriod: 0 }, target: 'atlas' }) as Record<string, unknown>;
    expect(cfg.periods).toEqual([1, 2]); // target default preserved
    expect(cfg.atlasMaxPeriod).toBeUndefined();
    expect(cfg.bfSteps).toBe(160);
  });

  it('caps the period-scaled bfSteps for a pathological maxPeriod', () => {
    const cfg = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo: { periods: [9999], maxPeriod: 9999 }, target: 'brute_force' }) as Record<string, unknown>;
    expect(cfg.bfSteps).toBe(SLICE_MAX_BF_STEPS);
  });
});

describe('sliceTargetsForSystem', () => {
  it('filters to the system supported analyses, preserving canonical order', () => {
    expect(sliceTargetsForSystem(['brute_force', 'atlas', 'skeleton', 'basins']))
      .toEqual(['brute_force', 'atlas']);
    expect(sliceTargetsForSystem(['continuation', 'atlas', 'brute_force']))
      .toEqual(['brute_force', 'continuation', 'atlas']);
    expect(sliceTargetsForSystem([])).toEqual([]);
    expect(sliceTargetsForSystem(undefined)).toEqual([]);
  });

  it('labels targets for display', () => {
    expect(sliceTargetLabel('brute_force')).toBe('Brute force');
    expect(sliceTargetLabel('continuation')).toBe('Continuation');
    expect(sliceTargetLabel('atlas')).toBe('Automatic atlas');
  });
});
