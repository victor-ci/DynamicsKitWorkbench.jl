export interface PeriodLabelOffset {
  ax: number;
  ay: number;
}

export type PeriodLabelMode = 'legend' | 'annotations' | 'off';

export interface PeriodLabelCandidate {
  period: number;
  layer: 'current' | 'preview' | 'reference';
  x: number[];
  y: number[];
  opacity?: number;
}

export interface PeriodLabelPlacement extends PeriodLabelOffset {
  period: number;
  x: number;
  y: number;
  key: string;
}

const DEFAULT_AX = 44;
const DEFAULT_AY_SEQUENCE = [-26, -8, 10, 28];
const PERIOD_LABEL_MODES = new Set<PeriodLabelMode>(['legend', 'annotations', 'off']);

export function defaultPeriodLabelOffset(): PeriodLabelOffset {
  return {
    ax: DEFAULT_AX,
    ay: DEFAULT_AY_SEQUENCE[0],
  };
}

export function normalizePeriodLabelMode(value: unknown, fallback: PeriodLabelMode = 'legend'): PeriodLabelMode {
  const mode = String(value ?? '');
  return PERIOD_LABEL_MODES.has(mode as PeriodLabelMode) ? mode as PeriodLabelMode : fallback;
}

function finitePointIndices(xs: number[], ys: number[]): number[] {
  const indices: number[] = [];
  const count = Math.min(xs.length, ys.length);
  for (let index = 0; index < count; index += 1) {
    if (Number.isFinite(xs[index]) && Number.isFinite(ys[index])) indices.push(index);
  }
  return indices;
}

function placementPriority(candidate: PeriodLabelCandidate): number {
  if (candidate.layer === 'current') return 0;
  if (candidate.layer === 'preview') return 1;
  return 2;
}

function defaultOffset(order: number): PeriodLabelOffset {
  return {
    ax: DEFAULT_AX,
    ay: DEFAULT_AY_SEQUENCE[order % DEFAULT_AY_SEQUENCE.length],
  };
}

function normalizePeriod(period: number): number | null {
  if (!Number.isFinite(period)) return null;
  return Math.max(1, Math.round(period));
}

interface PeriodLabelCandidateSummary {
  period: number;
  key: string;
  x: number[];
  y: number[];
  opacity: number;
  priority: number;
  finiteIndices: number[];
  finiteCount: number;
}

export function normalizePeriodLabelOffsets(raw: unknown): Record<string, PeriodLabelOffset> {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return {};
  const normalized: Record<string, PeriodLabelOffset> = {};
  Object.entries(raw as Record<string, unknown>).forEach(([key, value]) => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) return;
    const ax = Number((value as Record<string, unknown>).ax);
    const ay = Number((value as Record<string, unknown>).ay);
    if (!Number.isFinite(ax) || !Number.isFinite(ay)) return;
    normalized[String(key)] = { ax, ay };
  });
  return normalized;
}

export function buildPeriodLabelPlacements(
  candidates: PeriodLabelCandidate[],
  savedOffsets: Record<string, PeriodLabelOffset> = {},
): PeriodLabelPlacement[] {
  const byPeriod = new Map<number, PeriodLabelCandidateSummary>();
  candidates.forEach((candidate) => {
    const period = normalizePeriod(candidate.period);
    if (period === null) return;
    const finiteIndices = finitePointIndices(candidate.x, candidate.y);
    if (!finiteIndices.length) return;
    const summary: PeriodLabelCandidateSummary = {
      period,
      key: String(period),
      x: candidate.x,
      y: candidate.y,
      opacity: typeof candidate.opacity === 'number' && Number.isFinite(candidate.opacity) ? candidate.opacity : 0,
      priority: placementPriority(candidate),
      finiteIndices,
      finiteCount: finiteIndices.length,
    };
    const existing = byPeriod.get(period);
    if (!existing) {
      byPeriod.set(period, summary);
      return;
    }
    if (summary.priority < existing.priority) {
      byPeriod.set(period, summary);
      return;
    }
    if (summary.priority === existing.priority) {
      if (summary.finiteCount > existing.finiteCount) {
        byPeriod.set(period, summary);
        return;
      }
      if (summary.finiteCount === existing.finiteCount && summary.opacity > existing.opacity) {
        byPeriod.set(period, summary);
      }
    }
  });

  return Array.from(byPeriod.entries())
    .sort((left, right) => left[0] - right[0])
    .map(([, candidate], order) => {
      const anchorIndex = candidate.finiteIndices[Math.floor(candidate.finiteIndices.length / 2)];
      const fallback = defaultOffset(order);
      const saved = savedOffsets[candidate.key];
      return {
        period: candidate.period,
        key: candidate.key,
        x: candidate.x[anchorIndex],
        y: candidate.y[anchorIndex],
        ax: saved?.ax ?? fallback.ax,
        ay: saved?.ay ?? fallback.ay,
      };
    });
}

// --- Anchor snapping ---------------------------------------------------------
//
// A period label's anchor may be dragged anywhere, but on release it must land
// on a branch of ITS period — never a wrong-period branch. The search runs in
// span-normalized coordinates so steep plots don't bias the distance.

export interface PeriodLabelAnchor {
  x: number;
  y: number;
}

/** Default offset for the nth label on a plot (staggered so stacked labels
 * don't overlap). */
export function defaultPeriodLabelOffsetAt(order: number): PeriodLabelOffset {
  return defaultOffset(order);
}

export function nearestSamePeriodAnchor(
  candidates: PeriodLabelCandidate[],
  period: number,
  target: PeriodLabelAnchor,
): PeriodLabelAnchor | null {
  const normalizedPeriod = normalizePeriod(period);
  if (normalizedPeriod === null || !Number.isFinite(target.x) || !Number.isFinite(target.y)) return null;

  const matching = candidates.filter((candidate) => normalizePeriod(candidate.period) === normalizedPeriod);
  if (!matching.length) return null;

  let xMin = Infinity;
  let xMax = -Infinity;
  let yMin = Infinity;
  let yMax = -Infinity;
  for (const candidate of matching) {
    for (const index of finitePointIndices(candidate.x, candidate.y)) {
      xMin = Math.min(xMin, candidate.x[index]);
      xMax = Math.max(xMax, candidate.x[index]);
      yMin = Math.min(yMin, candidate.y[index]);
      yMax = Math.max(yMax, candidate.y[index]);
    }
  }
  const xSpan = xMax - xMin || 1;
  const ySpan = yMax - yMin || 1;

  let best: PeriodLabelAnchor | null = null;
  let bestDistance = Infinity;
  for (const candidate of matching) {
    for (const index of finitePointIndices(candidate.x, candidate.y)) {
      const dx = (candidate.x[index] - target.x) / xSpan;
      const dy = (candidate.y[index] - target.y) / ySpan;
      const distance = dx * dx + dy * dy;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = { x: candidate.x[index], y: candidate.y[index] };
      }
    }
  }
  return best;
}

/** Initial anchor for an ADDITIONAL label of a period: the same-period point
 * farthest (span-normalized, max-min) from the labels that already exist —
 * with coexisting branch groups, that lands the new label on the other group. */
export function farthestSamePeriodAnchor(
  candidates: PeriodLabelCandidate[],
  period: number,
  existingAnchors: PeriodLabelAnchor[],
): PeriodLabelAnchor | null {
  const normalizedPeriod = normalizePeriod(period);
  if (normalizedPeriod === null) return null;
  const matching = candidates.filter((candidate) => normalizePeriod(candidate.period) === normalizedPeriod);
  if (!matching.length) return null;

  let xMin = Infinity;
  let xMax = -Infinity;
  let yMin = Infinity;
  let yMax = -Infinity;
  for (const candidate of matching) {
    for (const index of finitePointIndices(candidate.x, candidate.y)) {
      xMin = Math.min(xMin, candidate.x[index]);
      xMax = Math.max(xMax, candidate.x[index]);
      yMin = Math.min(yMin, candidate.y[index]);
      yMax = Math.max(yMax, candidate.y[index]);
    }
  }
  const xSpan = xMax - xMin || 1;
  const ySpan = yMax - yMin || 1;

  const finiteAnchors = existingAnchors.filter(
    (anchor) => Number.isFinite(anchor.x) && Number.isFinite(anchor.y),
  );

  let best: PeriodLabelAnchor | null = null;
  let bestScore = -Infinity;
  for (const candidate of matching) {
    for (const index of finitePointIndices(candidate.x, candidate.y)) {
      const x = candidate.x[index];
      const y = candidate.y[index];
      let nearest = Infinity;
      for (const anchor of finiteAnchors) {
        const dx = (x - anchor.x) / xSpan;
        const dy = (y - anchor.y) / ySpan;
        nearest = Math.min(nearest, dx * dx + dy * dy);
      }
      const score = finiteAnchors.length ? nearest : 0;
      if (score > bestScore) {
        bestScore = score;
        best = { x, y };
      }
    }
  }
  return best;
}
