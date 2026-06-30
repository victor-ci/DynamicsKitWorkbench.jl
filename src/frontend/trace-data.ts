type TraceSnapshotLike = {
  traceColumns?: Record<string, Record<string, unknown>> | null;
} | null | undefined;

type TraceLike = {
  columnRef?: string | null;
  columnIndices?: number[] | null;
  x?: unknown[] | null;
  y?: unknown[] | null;
  properties?: Record<string, unknown> | null;
  period?: number;
  phase?: number;
  regime?: number;
  stability?: string;
} | null | undefined;

function traceSharedColumns(snapshot: TraceSnapshotLike, trace: TraceLike): Record<string, unknown> | null {
  const columnRef = trace?.columnRef;
  return columnRef ? snapshot?.traceColumns?.[columnRef] || null : null;
}

function validTraceColumnIndices(trace: TraceLike, valuesLength: number): number[] {
  if (!Array.isArray(trace?.columnIndices)) return [];
  return trace.columnIndices.filter((index) => Number.isInteger(index) && index >= 1 && index <= valuesLength);
}

/**
 * Return the total row count exposed by a shared trace column block.
 *
 * Shared trace columns are keyed by `trace.columnRef` and are treated as the
 * canonical backing store for columnar overlay traces. When present, the
 * `param` column is preferred as the row-count source; otherwise the first array
 * column is used.
 */
export function traceSharedColumnCount(snapshot: TraceSnapshotLike, trace: TraceLike): number {
  const columns = traceSharedColumns(snapshot, trace);
  if (!columns || typeof columns !== 'object') return 0;
  if (Array.isArray(columns.param)) return columns.param.length;
  const firstColumn = Object.values(columns).find((value) => Array.isArray(value));
  return Array.isArray(firstColumn) ? firstColumn.length : 0;
}

/**
 * Return the number of points addressable by a trace.
 *
 * For columnar traces, `columnIndices` are interpreted as 1-based references
 * into the shared `traceColumns[columnRef]` block. An empty or missing
 * `columnIndices` array means "use the full shared column length". Invalid
 * indices are ignored so derived arrays keep a consistent length.
 */
export function tracePointCount(snapshot: TraceSnapshotLike, trace: TraceLike): number {
  const sharedColumnCount = traceSharedColumnCount(snapshot, trace);
  if (Array.isArray(trace?.columnIndices)) return validTraceColumnIndices(trace, sharedColumnCount).length || sharedColumnCount;
  if (sharedColumnCount) return sharedColumnCount;
  if (Array.isArray(trace?.x)) return trace.x.length;
  const propertyArrays = Object.values(trace?.properties || {}).find((value) => Array.isArray(value));
  return Array.isArray(propertyArrays) ? propertyArrays.length : 0;
}

/**
 * Resolve one numeric property from a shared column block.
 *
 * `columnIndices` use 1-based indexing to match the Julia payload. If
 * `columnIndices` is missing or empty, the entire shared column is returned.
 * Invalid indices (non-integer, <= 0, or past the end of the column) are
 * discarded.
 */
export function traceSharedColumnArray(snapshot: TraceSnapshotLike, trace: TraceLike, property: string): number[] | null {
  const columns = traceSharedColumns(snapshot, trace);
  const values = columns?.[property];
  if (!Array.isArray(values)) return null;
  const indices = validTraceColumnIndices(trace, values.length);
  if (!indices.length) return values.map((value) => Number(value));
  return indices.map((index) => Number(values[index - 1]));
}

function computeTraceNumericArray(snapshot: TraceSnapshotLike, trace: TraceLike, property: string): number[] {
  const count = tracePointCount(snapshot, trace);
  if (property === 'period') return Array.from({ length: count }, () => Number(trace?.period));
  if (property === 'phase') return Array.from({ length: count }, () => Number(trace?.phase ?? 0));
  if (property === 'regime') return Array.from({ length: count }, () => Number(trace?.regime ?? 0));
  if (property === 'familyIndex') return Array.from({ length: count }, () => Number((trace as Record<string, unknown> | null | undefined)?.familyIndex ?? 0));
  if (property === 'familyConfidence') return Array.from({ length: count }, () => Number((trace as Record<string, unknown> | null | undefined)?.familyConfidence ?? NaN));
  if (property === 'basinIndex') return Array.from({ length: count }, () => Number((trace as Record<string, unknown> | null | undefined)?.basinIndex ?? 0));
  if (property === 'basinConfidence') return Array.from({ length: count }, () => Number((trace as Record<string, unknown> | null | undefined)?.basinConfidence ?? NaN));
  if (property === 'basinObserved') return Array.from({ length: count }, () => (trace as Record<string, unknown> | null | undefined)?.basinObserved === true ? 1 : 0);
  if (property === 'stabilityCode') {
    return Array.from({ length: count }, () => trace?.stability === 'stable' ? 1 : 0);
  }
  const sharedValues = traceSharedColumnArray(snapshot, trace, property);
  if (Array.isArray(sharedValues)) return sharedValues;
  const values = trace?.properties?.[property];
  if (Array.isArray(values)) return values.map((value) => Number(value));
  const directValues = trace ? (trace as Record<string, unknown>)[property] : undefined;
  if (Array.isArray(directValues)) return directValues.map((value) => Number(value));
  if (property === 'param') return Array.isArray(trace?.x) ? trace.x.map((value) => Number(value)) : [];
  if (property === 'x1') return Array.isArray(trace?.y) ? trace.y.map((value) => Number(value)) : [];
  return [];
}

const traceNumericArrayCache = new WeakMap<object, Map<string, number[]>>();

export function traceNumericArray(snapshot: TraceSnapshotLike, trace: TraceLike, property: string): number[] {
  if (!trace || typeof trace !== 'object') return computeTraceNumericArray(snapshot, trace, property);
  let cache = traceNumericArrayCache.get(trace as object);
  if (!cache) {
    cache = new Map<string, number[]>();
    traceNumericArrayCache.set(trace as object, cache);
  }
  const existing = cache.get(property);
  if (existing) return existing;
  const computed = computeTraceNumericArray(snapshot, trace, property);
  cache.set(property, computed);
  return computed;
}

/**
 * Largest-Triangle-Three-Buckets downsampling.
 *
 * Returns the indices of `threshold` points selected from the x/y series so the
 * decimated curve preserves visually significant features (local peaks/troughs,
 * narrow periodic windows) that a uniform stride would skip. Buckets are formed
 * by index position, so the algorithm tolerates non-monotonic x (e.g. folded
 * continuation branches): within each bucket the point that forms the largest
 * triangle with the previously kept point and the next bucket's centroid wins.
 *
 * First and last indices are always kept. When `threshold >= n` or
 * `threshold < 3`, every index is returned (no decimation possible/meaningful).
 */
export function largestTriangleThreeBuckets(xs: number[], ys: number[], threshold: number): number[] {
  const n = Math.min(xs.length, ys.length);
  if (!Number.isFinite(threshold) || threshold >= n || threshold < 3) {
    return Array.from({ length: n }, (_, index) => index);
  }

  const sampled: number[] = [0];
  const bucketSize = (n - 2) / (threshold - 2);
  let a = 0;

  for (let i = 0; i < threshold - 2; i += 1) {
    const avgRangeStart = Math.floor((i + 1) * bucketSize) + 1;
    let avgRangeEnd = Math.floor((i + 2) * bucketSize) + 1;
    avgRangeEnd = avgRangeEnd < n ? avgRangeEnd : n;
    const avgRangeLength = avgRangeEnd - avgRangeStart;

    let avgX = 0;
    let avgY = 0;
    if (avgRangeLength > 0) {
      for (let j = avgRangeStart; j < avgRangeEnd; j += 1) {
        avgX += xs[j];
        avgY += ys[j];
      }
      avgX /= avgRangeLength;
      avgY /= avgRangeLength;
    } else {
      // Final bucket can collapse to zero width; anchor to the last point.
      avgX = xs[n - 1];
      avgY = ys[n - 1];
    }

    const rangeStart = Math.floor(i * bucketSize) + 1;
    const rangeEnd = Math.floor((i + 1) * bucketSize) + 1;
    const pointAX = xs[a];
    const pointAY = ys[a];

    let maxArea = -1;
    let nextA = rangeStart;
    for (let j = rangeStart; j < rangeEnd && j < n; j += 1) {
      const area = Math.abs(
        (pointAX - avgX) * (ys[j] - pointAY) - (pointAX - xs[j]) * (avgY - pointAY),
      ) * 0.5;
      if (area > maxArea) {
        maxArea = area;
        nextA = j;
      }
    }

    sampled.push(nextA);
    a = nextA;
  }

  sampled.push(n - 1);
  return sampled;
}
