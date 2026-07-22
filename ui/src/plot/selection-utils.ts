export interface SelectionBoundsLike {
  xMin: number;
  xMax: number;
  yMin: number;
  yMax: number;
}

function finiteNumericValue(value: unknown): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value === 'string') {
    const trimmed = value.trim();
    if (!trimmed) return null;
    const numeric = Number(trimmed);
    return Number.isFinite(numeric) ? numeric : null;
  }
  return null;
}

export function numericExtent(values: unknown[], fallbackMin = -Infinity, fallbackMax = Infinity): { min: number; max: number } {
  let min = Infinity;
  let max = -Infinity;
  values.forEach((value) => {
    const numeric = finiteNumericValue(value);
    if (numeric === null) return;
    if (numeric < min) min = numeric;
    if (numeric > max) max = numeric;
  });
  if (!Number.isFinite(min) || !Number.isFinite(max)) {
    return { min: fallbackMin, max: fallbackMax };
  }
  return { min, max };
}

export function rangeSelection(xRange: unknown[], yRange?: unknown[] | null): SelectionBoundsLike | null {
  if (!Array.isArray(xRange) || xRange.length !== 2) return null;
  const x0 = finiteNumericValue(xRange[0]);
  const x1 = finiteNumericValue(xRange[1]);
  if (x0 === null || x1 === null) return null;
  const hasY = Array.isArray(yRange) && yRange.length === 2;
  const y0 = hasY ? finiteNumericValue(yRange[0]) : null;
  const y1 = hasY ? finiteNumericValue(yRange[1]) : null;
  return {
    xMin: Math.min(x0, x1),
    xMax: Math.max(x0, x1),
    yMin: y0 !== null && y1 !== null ? Math.min(y0, y1) : -Infinity,
    yMax: y0 !== null && y1 !== null ? Math.max(y0, y1) : Infinity,
  };
}

export interface PlotlySelectionEvent {
  range?: { x?: unknown[]; y?: unknown[] };
}

/** Convert a native box-select event; Range mode intentionally discards y. */
export function adoptPlotlySelection(event: PlotlySelectionEvent | undefined, xOnly: boolean): SelectionBoundsLike | null {
  if (!event?.range?.x) return null;
  return rangeSelection(event.range.x, xOnly ? null : event.range.y ?? null);
}

export function extentSelection(xs: unknown[], ys: unknown[] = []): SelectionBoundsLike {
  const xExtent = numericExtent(xs);
  const yExtent = numericExtent(ys, -Infinity, Infinity);
  return {
    xMin: xExtent.min,
    xMax: xExtent.max,
    yMin: yExtent.min,
    yMax: yExtent.max,
  };
}

export function clickSelection(x: unknown, y: unknown, width: unknown): SelectionBoundsLike | null {
  const centerX = finiteNumericValue(x);
  if (centerX === null) return null;
  const intervalWidth = finiteNumericValue(width);
  const safeWidth = intervalWidth !== null && intervalWidth > 0 ? intervalWidth : 0.02;
  const centerY = finiteNumericValue(y);
  const yHalfWidth = centerY !== null ? Math.max(1.0, Math.abs(centerY) * 0.2) : Infinity;
  return {
    xMin: centerX - safeWidth / 2,
    xMax: centerX + safeWidth / 2,
    yMin: centerY !== null ? centerY - yHalfWidth : -Infinity,
    yMax: centerY !== null ? centerY + yHalfWidth : Infinity,
  };
}
