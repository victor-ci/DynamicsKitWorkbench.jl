// Heatmap helpers extracted from app.ts so the no-spread guarantee can be tested
// independently. Bifurcation maps can hit grids well into the hundreds-of-thousands
// of cells (e.g. 411 × 411 = 168,921), which overflows the JS call stack when fed
// to Math.max(1, ...flat) because most engines cap argument lists around 65k.

export function matrixMaxNumeric(matrix: ReadonlyArray<ReadonlyArray<number | null | undefined>>, floor: number): number {
  let result = floor;
  for (const row of matrix) {
    for (const value of row) {
      const num = Number(value) || 0;
      if (num > result) result = num;
    }
  }
  return result;
}

export function matrixMinNumeric(matrix: ReadonlyArray<ReadonlyArray<number | null | undefined>>, ceil: number): number {
  let result = ceil;
  for (const row of matrix) {
    for (const value of row) {
      const num = Number(value);
      if (Number.isFinite(num) && num < result) result = num;
    }
  }
  return result;
}

export type HeatmapViewMode = 'period' | 'lyapunov' | 'lyapunov_zero_contour';

export interface HeatmapLyapunovLayerSpec {
  z: ReadonlyArray<ReadonlyArray<number | null | undefined>>;
  neutralTolerance?: number;
  zeroContourLabel?: string;
}

export interface HeatmapLyapunovDisplaySpec {
  colorMin?: number | null;
  colorMax?: number | null;
  maskXBelow?: number | null;
}

export interface HeatmapViewInput {
  x?: ReadonlyArray<number | null | undefined>;
  z: ReadonlyArray<ReadonlyArray<number | null | undefined>>;
  maxPeriod?: number;
  lyapunovLayer?: HeatmapLyapunovLayerSpec | null;
  lyapunovDisplay?: HeatmapLyapunovDisplaySpec | null;
}

export interface ResolvedHeatmapView {
  heatmapView: HeatmapViewMode;
  isLyapunovView: boolean;
  zValues: ReadonlyArray<ReadonlyArray<number | null | undefined>>;
  maxPeriod: number;
  maxAbsLyapunov: number | null;
  lyapunovColorMin: number | null;
  lyapunovColorMax: number | null;
  hoverTemplate: string;
  tickMode: 'period' | 'lyapunov';
  showZeroContour: boolean;
}

function finiteOrNull(value: unknown): number | null {
  if (value === null || value === undefined) return null;
  if (typeof value === 'string' && value.trim() === '') return null;
  const numeric = Number(value);
  return Number.isFinite(numeric) ? numeric : null;
}

export function maskHeatmapColumnsBelowX(
  matrix: ReadonlyArray<ReadonlyArray<number | null | undefined>>,
  xValues: ReadonlyArray<number | null | undefined> | null | undefined,
  threshold: number | null | undefined,
): ReadonlyArray<ReadonlyArray<number | null | undefined>> {
  const numericThreshold = finiteOrNull(threshold);
  if (numericThreshold === null || !Array.isArray(xValues) || !xValues.length) {
    return matrix;
  }

  const maskedColumns = xValues.map((value) => {
    const numeric = finiteOrNull(value);
    return numeric !== null && numeric < numericThreshold;
  });
  if (!maskedColumns.some(Boolean)) {
    return matrix;
  }

  return matrix.map((row) => {
    let maskedRow: Array<number | null | undefined> | null = null;
    const limit = Math.min(row.length, maskedColumns.length);
    for (let index = 0; index < limit; index += 1) {
      if (!maskedColumns[index]) continue;
      if (!maskedRow) maskedRow = row.slice();
      maskedRow[index] = null;
    }
    return maskedRow ?? row;
  });
}

export function resolveHeatmapView(
  plot: HeatmapViewInput,
  requestedView: HeatmapViewMode | string | null | undefined,
): ResolvedHeatmapView {
  const heatmapView = plot.lyapunovLayer
    ? ((requestedView || 'period') as HeatmapViewMode)
    : 'period';
  const derivedMaxPeriod = matrixMaxNumeric(plot.z, 1);
  const requestedMaxPeriod = Number(plot.maxPeriod);
  const maxPeriod = Number.isFinite(requestedMaxPeriod) ? requestedMaxPeriod : derivedMaxPeriod;
  const isLyapunovView = heatmapView === 'lyapunov' || heatmapView === 'lyapunov_zero_contour';
  const zValues = isLyapunovView && plot.lyapunovLayer
    ? maskHeatmapColumnsBelowX(plot.lyapunovLayer.z, plot.x, plot.lyapunovDisplay?.maskXBelow ?? null)
    : plot.z;
  const maxAbsLyapunov = isLyapunovView
    ? Math.max(
      Math.abs(matrixMaxNumeric(zValues, 0)),
      Math.abs(matrixMinNumeric(zValues, 0)),
      plot.lyapunovLayer?.neutralTolerance || 0,
      1e-6,
    )
    : null;
  let lyapunovColorMin = isLyapunovView
    ? (finiteOrNull(plot.lyapunovDisplay?.colorMin) ?? -(maxAbsLyapunov || 1))
    : null;
  let lyapunovColorMax = isLyapunovView
    ? (finiteOrNull(plot.lyapunovDisplay?.colorMax) ?? (maxAbsLyapunov || 1))
    : null;
  if (isLyapunovView && !((lyapunovColorMin as number) < (lyapunovColorMax as number))) {
    lyapunovColorMin = -(maxAbsLyapunov || 1);
    lyapunovColorMax = maxAbsLyapunov || 1;
  }
  return {
    heatmapView,
    isLyapunovView,
    zValues,
    maxPeriod,
    maxAbsLyapunov,
    lyapunovColorMin,
    lyapunovColorMax,
    hoverTemplate: isLyapunovView
      ? '%{x:.5f}, %{y:.5f}<br>Lyapunov %{z:.5f}<extra></extra>'
      : '%{x:.5f}, %{y:.5f}<br>Period %{z}<extra></extra>',
    tickMode: isLyapunovView ? 'lyapunov' : 'period',
    showZeroContour: heatmapView === 'lyapunov_zero_contour' && !!plot.lyapunovLayer,
  };
}

// New for the rewrite: the default Lyapunov color range clamps to a high
// quantile of |λ| instead of the full ±|λ|max, so a few strongly negative
// outlier cells can't wash the interesting near-zero structure out of the
// diverging colorscale.
export function robustSymmetricLyapunovRange(
  matrix: ReadonlyArray<ReadonlyArray<number | null | undefined>>,
  quantile = 0.98,
): { colorMin: number; colorMax: number } | null {
  const magnitudes: number[] = [];
  for (const row of matrix) {
    for (const value of row) {
      if (value === null || value === undefined) continue;
      const numeric = Number(value);
      if (Number.isFinite(numeric)) magnitudes.push(Math.abs(numeric));
    }
  }
  if (!magnitudes.length) return null;
  magnitudes.sort((a, b) => a - b);
  const index = Math.min(magnitudes.length - 1, Math.max(0, Math.ceil(quantile * (magnitudes.length - 1))));
  const bound = Math.max(magnitudes[index], 1e-6);
  return { colorMin: -bound, colorMax: bound };
}

export interface HeatmapZoom {
  xMin: number;
  xMax: number;
  yMin: number;
  yMax: number;
}

export interface HeatmapZoomAssignment {
  fieldId: string;
  value: string;
}

export interface SampledHeatmapGrid {
  x: ReadonlyArray<number | null | undefined>;
  y: ReadonlyArray<number | null | undefined>;
  z: ReadonlyArray<ReadonlyArray<number | null | undefined>>;
  decimated: boolean;
  originalWidth: number;
  originalHeight: number;
}

function evenlySampledIndices(length: number, targetCount: number): number[] {
  if (length <= 0) return [];
  if (targetCount >= length) return Array.from({ length }, (_, index) => index);
  if (targetCount <= 0) return [];
  if (targetCount === 1) return [0];
  const lastIndex = length - 1;
  return Array.from({ length: targetCount }, (_, slot) => (
    Math.floor((slot * lastIndex) / (targetCount - 1))
  )).filter((value, index, all) => index === 0 || value !== all[index - 1]);
}

export function sampleHeatmapGridForContours(
  xValues: ReadonlyArray<number | null | undefined>,
  yValues: ReadonlyArray<number | null | undefined>,
  matrix: ReadonlyArray<ReadonlyArray<number | null | undefined>>,
  maxXPoints = 220,
  maxYPoints = 220,
): SampledHeatmapGrid {
  const originalWidth = xValues.length;
  const originalHeight = yValues.length;
  const xIndices = evenlySampledIndices(originalWidth, maxXPoints);
  const yIndices = evenlySampledIndices(originalHeight, maxYPoints);
  const decimated = xIndices.length !== originalWidth || yIndices.length !== originalHeight;
  if (!decimated) {
    return {
      x: xValues,
      y: yValues,
      z: matrix,
      decimated: false,
      originalWidth,
      originalHeight,
    };
  }
  return {
    x: xIndices.map((index) => xValues[index]),
    y: yIndices.map((index) => yValues[index]),
    z: yIndices.map((rowIndex) => {
      const row = matrix[rowIndex] || [];
      return xIndices.map((columnIndex) => row[columnIndex]);
    }),
    decimated: true,
    originalWidth,
    originalHeight,
  };
}

export type HeatmapZoomRelayout =
  | { kind: 'set'; zoom: HeatmapZoom }
  | { kind: 'clear' }
  | { kind: 'ignore' };

function canonicalRange(bounds: unknown): [number, number] | null {
  if (!Array.isArray(bounds) || bounds.length < 2) return null;
  const first = Number(bounds[0]);
  const second = Number(bounds[1]);
  if (!Number.isFinite(first) || !Number.isFinite(second)) return null;
  return [Math.min(first, second), Math.max(first, second)];
}

function relayoutAxisRange(event: Record<string, unknown>, axis: 'xaxis' | 'yaxis'): [number, number] | null {
  const direct = canonicalRange(event[`${axis}.range`]);
  if (direct) return direct;
  const first = Number(event[`${axis}.range[0]`]);
  const second = Number(event[`${axis}.range[1]`]);
  if (!Number.isFinite(first) || !Number.isFinite(second)) return null;
  return [Math.min(first, second), Math.max(first, second)];
}

export function interpretHeatmapZoomRelayout(event: unknown): HeatmapZoomRelayout {
  if (!event || typeof event !== 'object') return { kind: 'ignore' };
  const relayout = event as Record<string, unknown>;
  if (relayout['xaxis.autorange'] || relayout['yaxis.autorange'] || relayout.autosize) {
    return { kind: 'clear' };
  }
  const xRange = relayoutAxisRange(relayout, 'xaxis');
  const yRange = relayoutAxisRange(relayout, 'yaxis');
  if (!xRange || !yRange) return { kind: 'ignore' };
  return {
    kind: 'set',
    zoom: {
      xMin: xRange[0],
      xMax: xRange[1],
      yMin: yRange[0],
      yMax: yRange[1],
    },
  };
}

export function heatmapZoomAssignments(analysisType: unknown, zoom: HeatmapZoom): HeatmapZoomAssignment[] {
  if (analysisType === 'basins') {
    return [
      { fieldId: 'gridXMin', value: String(zoom.xMin) },
      { fieldId: 'gridXMax', value: String(zoom.xMax) },
      { fieldId: 'gridYMin', value: String(zoom.yMin) },
      { fieldId: 'gridYMax', value: String(zoom.yMax) },
    ];
  }
  // The 2D map and the codim-2 overlay share the same (A, B) parameter-plane
  // axes, so a codim-2 zoom-rerun narrows the same map window (and the secondary
  // continuation sweep) and maps the box to the identical bound fields.
  if (analysisType === 'bifurcation_map' || analysisType === 'lyapunov_field' || analysisType === 'codim2_curves') {
    return [
      { fieldId: 'mapAMin', value: String(zoom.xMin) },
      { fieldId: 'mapAMax', value: String(zoom.xMax) },
      { fieldId: 'mapBMin', value: String(zoom.yMin) },
      { fieldId: 'mapBMax', value: String(zoom.yMax) },
    ];
  }
  return [];
}
