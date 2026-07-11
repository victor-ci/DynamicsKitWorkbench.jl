// Pure point/marker decimation helpers (extracted from app.ts).
//
// Rendering tens of thousands of markers is slow, so traces and point clouds are downsampled to a
// cap before being handed to the plotting layer. These helpers are deliberately pure — no DOM, no
// shared state — so they can be unit-tested in isolation; the DOM/render wiring stays in app.ts.

// Default cap on rendered marker points (user-adjustable caps are passed explicitly).
export const MAX_RENDERED_MARKER_POINTS = 12000;

// Uniformly stride-sample `items` down to at most `maxPoints`, always keeping the last element so a
// trace's endpoint is never dropped. Returns the (possibly unchanged) items plus decimation metadata.
export function decimateIndexedValues<T>(items: T[], maxPoints = MAX_RENDERED_MARKER_POINTS) {
  if (!Array.isArray(items) || items.length <= maxPoints) {
    return { items, decimated: false, originalCount: items.length };
  }
  const stride = Math.max(1, Math.ceil(items.length / maxPoints));
  const sampled = [] as T[];
  for (let index = 0; index < items.length; index += stride) sampled.push(items[index]);
  const last = items[items.length - 1];
  if (sampled[sampled.length - 1] !== last) sampled.push(last);
  return { items: sampled, decimated: true, originalCount: items.length };
}

export function decimatePointRows(rows: Record<string, unknown>[], maxPoints = MAX_RENDERED_MARKER_POINTS) {
  return decimateIndexedValues(rows, maxPoints);
}

// Visit a representative subset of `[0, count)` of size at most `maxPoints`, evenly spaced and always
// including the first and last index. Unlike a fixed stride this guarantees both endpoints.
export function forEachSampledIndex(count: number, maxPoints: number, visit: (index: number) => void) {
  if (count <= 0) return;
  if (!Number.isFinite(maxPoints) || count <= maxPoints) {
    for (let index = 0; index < count; index += 1) visit(index);
    return;
  }
  const step = (count - 1) / Math.max(1, maxPoints - 1);
  let lastIndex = -1;
  for (let point = 0; point < maxPoints; point += 1) {
    const index = Math.min(count - 1, Math.round(point * step));
    if (index === lastIndex) continue;
    visit(index);
    lastIndex = index;
  }
  if (lastIndex !== count - 1) visit(count - 1);
}
