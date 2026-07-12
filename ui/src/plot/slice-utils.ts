// Pure helpers for the "slice a 2D map into a 1D analysis" drill-down (P2.15).
//
// A 2D bifurcation map sweeps parameter A (x-axis) against parameter B (y-axis).
// A 1D slice holds one of them fixed and sweeps the other, which maps directly
// onto a 1D analysis run config: `bifurcationParam` = the swept parameter over
// `[paramMin, paramMax]`, every other parameter pinned via `analysisParams`.

export type SliceOrientation = 'sweepA' | 'sweepB';
export type SliceTarget = 'brute_force' | 'continuation' | 'atlas';

export const SLICE_TARGETS: SliceTarget[] = ['brute_force', 'continuation', 'atlas'];

// Upper bound for period-scaled brute-force resolution, so a pathological
// maxPeriod can't produce an unusably dense sweep (30 × ~200 periods).
export const SLICE_MAX_BF_STEPS = 6000;

export interface MapSliceContext {
  mapAParam: string;
  mapBParam: string;
  mapALinkedParams: string[];
  mapBLinkedParams: string[];
  mapAMin: number;
  mapAMax: number;
  mapBMin: number;
  mapBMax: number;
  analysisParams: Record<string, number>;
}

export interface SliceSpec {
  orientation: SliceOrientation;
  sweptParam: string;
  fixedParam: string;
  fixedValue: number;
  sweptMin: number;
  sweptMax: number;
  sweptLinked: string[];
}

type Dict = Record<string, unknown>;

function asNumber(value: unknown, fallback: number): number {
  const num = Number(value);
  return Number.isFinite(num) ? num : fallback;
}

function asStringArray(value: unknown): string[] {
  return Array.isArray(value) ? value.map((item) => String(item)).filter(Boolean) : [];
}

function asNumberRecord(value: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (value && typeof value === 'object') {
    for (const [key, raw] of Object.entries(value as Dict)) {
      const num = Number(raw);
      if (Number.isFinite(num)) out[key] = num;
    }
  }
  return out;
}

/** Extract the slice-relevant fields from a 2D-map session's `runConfig`. */
export function mapSliceContext(runConfig: Dict | null | undefined): MapSliceContext {
  const cfg = (runConfig || {}) as Dict;
  return {
    mapAParam: String(cfg.mapAParam ?? ''),
    mapBParam: String(cfg.mapBParam ?? ''),
    mapALinkedParams: asStringArray(cfg.mapALinkedParams),
    mapBLinkedParams: asStringArray(cfg.mapBLinkedParams),
    mapAMin: asNumber(cfg.mapAMin, 0),
    mapAMax: asNumber(cfg.mapAMax, 1),
    mapBMin: asNumber(cfg.mapBMin, 0),
    mapBMax: asNumber(cfg.mapBMax, 1),
    analysisParams: asNumberRecord(cfg.analysisParams),
  };
}

/**
 * The fixed-parameter value implied by a click at heatmap coordinates
 * (clickX = param A, clickY = param B). Sweeping A holds B (= clickY); sweeping
 * B holds A (= clickX).
 */
export function fixedValueFromClick(orientation: SliceOrientation, clickX: number, clickY: number): number {
  return orientation === 'sweepA' ? clickY : clickX;
}

/** Inclusive range of the held parameter, used to validate the fixed value. */
export function fixedParamRange(ctx: MapSliceContext, orientation: SliceOrientation): [number, number] {
  const [lo, hi] = orientation === 'sweepA' ? [ctx.mapBMin, ctx.mapBMax] : [ctx.mapAMin, ctx.mapAMax];
  return [Math.min(lo, hi), Math.max(lo, hi)];
}

/** True when the fixed value lies outside the mapped region (extrapolation). */
export function isFixedValueExtrapolated(ctx: MapSliceContext, orientation: SliceOrientation, fixedValue: number): boolean {
  const [lo, hi] = fixedParamRange(ctx, orientation);
  return fixedValue < lo || fixedValue > hi;
}

/**
 * Build a concrete slice spec. `sweptRange` overrides the default full-axis
 * range (e.g. to adopt the current heatmap zoom). The returned min/max are
 * normalized so min <= max.
 */
export function buildSliceSpec(
  ctx: MapSliceContext,
  orientation: SliceOrientation,
  fixedValue: number,
  sweptRange?: { min: number; max: number },
): SliceSpec {
  const sweepA = orientation === 'sweepA';
  const sweptParam = sweepA ? ctx.mapAParam : ctx.mapBParam;
  const fixedParam = sweepA ? ctx.mapBParam : ctx.mapAParam;
  const sweptLinked = sweepA ? ctx.mapALinkedParams : ctx.mapBLinkedParams;
  const defaultMin = sweepA ? ctx.mapAMin : ctx.mapBMin;
  const defaultMax = sweepA ? ctx.mapAMax : ctx.mapBMax;
  const rawMin = sweptRange ? sweptRange.min : defaultMin;
  const rawMax = sweptRange ? sweptRange.max : defaultMax;
  return {
    orientation,
    sweptParam,
    fixedParam,
    fixedValue,
    sweptMin: Math.min(rawMin, rawMax),
    sweptMax: Math.max(rawMin, rawMax),
    sweptLinked,
  };
}

export interface SlicePeriodInfo {
  periods: number[];
  maxPeriod: number;
}

interface SliceGrid {
  x: number[];
  y: number[];
  z: number[][];
}

function nearestIndex(values: number[], target: number): number {
  let best = 0;
  let bestDist = Infinity;
  for (let i = 0; i < values.length; i += 1) {
    const dist = Math.abs(Number(values[i]) - target);
    if (dist < bestDist) {
      bestDist = dist;
      best = i;
    }
  }
  return best;
}

/**
 * Read the periods present along a slice of the 2D-map periodicity grid. The
 * grid is `z[yIndex][xIndex]` with `x` = parameter A, `y` = parameter B (the
 * Plotly heatmap orientation). Sweeping A reads the row at the nearest B index;
 * sweeping B reads the column at the nearest A index. Cells are restricted to
 * `sweptRange` when given. Returns the unique periods > 0 (0 = chaotic / not
 * converged is excluded) and their maximum.
 */
export function extractSlicePeriods(
  grid: SliceGrid | null | undefined,
  orientation: SliceOrientation,
  fixedValue: number,
  sweptRange?: { min: number; max: number },
): SlicePeriodInfo {
  const x = grid?.x;
  const y = grid?.y;
  const z = grid?.z;
  if (!Array.isArray(x) || !Array.isArray(y) || !Array.isArray(z) || z.length === 0) {
    return { periods: [], maxPeriod: 0 };
  }
  const lo = sweptRange ? Math.min(sweptRange.min, sweptRange.max) : -Infinity;
  const hi = sweptRange ? Math.max(sweptRange.min, sweptRange.max) : Infinity;
  const values: number[] = [];
  if (orientation === 'sweepA') {
    const row = z[nearestIndex(y, fixedValue)] || [];
    for (let i = 0; i < row.length && i < x.length; i += 1) {
      if (x[i] >= lo && x[i] <= hi) values.push(Number(row[i]));
    }
  } else {
    const iA = nearestIndex(x, fixedValue);
    for (let j = 0; j < z.length && j < y.length; j += 1) {
      if (y[j] >= lo && y[j] <= hi) values.push(Number((z[j] || [])[iA]));
    }
  }
  const periods = [...new Set(
    values.map((value) => Math.round(value)).filter((period) => Number.isFinite(period) && period > 0),
  )].sort((a, b) => a - b);
  return { periods, maxPeriod: periods.length ? periods[periods.length - 1] : 0 };
}

/**
 * Project a slice spec into a 1D run config, layered over the target analysis's
 * defaults so periods / bf steps / ds / atlas budgets are valid without manual
 * setup. The held parameter takes its value from the map context (the actual
 * run parameters), then the fixed value is pinned on top.
 *
 * When `options.periodInfo` carries periods read from the map slice, they are
 * threaded into the run config so the drill-down needs no manual period setup:
 * `periods` (continuation seeding / skeleton seeds), `atlasMaxPeriod` (atlas
 * ceiling), and a brute-force / atlas-recon resolution bump (`bfSteps`) so
 * narrow high-period windows seen on the map aren't missed by a coarse sweep.
 */
export function buildSliceRunConfig(
  ctx: MapSliceContext,
  spec: SliceSpec,
  targetDefaults: Dict | null | undefined,
  options?: { periodInfo?: SlicePeriodInfo | null; target?: SliceTarget },
): Dict {
  const defaults = (targetDefaults || {}) as Dict;
  const defaultParams = asNumberRecord(defaults.analysisParams);
  const analysisParams: Record<string, number> = {
    ...defaultParams,
    ...ctx.analysisParams,
    [spec.fixedParam]: spec.fixedValue,
  };
  const cfg: Dict = {
    ...defaults,
    analysisParams,
    bifurcationParam: spec.sweptParam,
    linkedBifurcationParams: spec.sweptLinked,
    paramMin: spec.sweptMin,
    paramMax: spec.sweptMax,
  };

  const info = options?.periodInfo;
  if (info && info.periods.length) {
    cfg.periods = [...info.periods];
    if (options?.target === 'atlas') {
      cfg.atlasMaxPeriod = info.maxPeriod;
    }
    // Resolution scales with the highest period so narrow high-period windows
    // are resolved (mirrors the backend's atlas auto-scaling of 30×maxPeriod).
    // maxPeriod is normally bounded by the map's `mapMaxPeriod` (≈8); the cap
    // guards against an odd/corrupted grid producing an unusably dense sweep.
    if (options?.target === 'brute_force' || options?.target === 'atlas') {
      const defaultSteps = Number(defaults.bfSteps);
      const baseSteps = Number.isFinite(defaultSteps) ? defaultSteps : 160;
      const scaledSteps = Math.min(30 * info.maxPeriod, SLICE_MAX_BF_STEPS);
      cfg.bfSteps = Math.max(baseSteps, scaledSteps);
    }
  }
  return cfg;
}

/** Filter the three slice targets to those the source system actually supports. */
export function sliceTargetsForSystem(supportedAnalyses: string[] | undefined | null): SliceTarget[] {
  const supported = new Set(supportedAnalyses || []);
  return SLICE_TARGETS.filter((target) => supported.has(target));
}

const TARGET_LABELS: Record<SliceTarget, string> = {
  brute_force: 'Brute force',
  continuation: 'Continuation',
  atlas: 'Automatic atlas',
};

export function sliceTargetLabel(target: SliceTarget): string {
  return TARGET_LABELS[target] || String(target);
}
