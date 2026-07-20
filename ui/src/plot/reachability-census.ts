/** Pure helpers for the branch-reachability census (Branches tab) and the
 * matched-fraction line plot. No DOM, no store reads — inputs arrive as
 * arguments. The heavy per-cell assignment/status matrices never reach the
 * frontend; the census works entirely off the bounded per-knot payload. */

import type {
  ReachabilityCategoryCounts,
  ReachabilityKnot,
  ReachabilityPlotPayload,
} from '../api/types'

export interface CensusCategoryRow {
  key: keyof Omit<ReachabilityCategoryCounts, 'total'>
  label: string
  count: number
  /** count / total; 0 when total is 0. */
  fraction: number
}

/** The seven seed categories in display order. `matched` is the reachable
 * fraction; the rest are the honest non-match accounting. */
export const REACHABILITY_CATEGORIES: {
  key: CensusCategoryRow['key']
  label: string
}[] = [
  { key: 'matched', label: 'Matched' },
  { key: 'unmatched', label: 'Unmatched' },
  { key: 'aperiodic', label: 'Aperiodic / high-period' },
  { key: 'diverged', label: 'Diverged' },
  { key: 'unresolved', label: 'Unresolved (ambiguous)' },
  { key: 'stabilityMismatch', label: 'Stability mismatch' },
  { key: 'outsideCoverage', label: 'Outside coverage' },
]

function safeCount(value: unknown): number {
  const n = Number(value)
  return Number.isFinite(n) ? n : 0
}

/** Build the seven-category breakdown rows for a knot's counts. Fractions are
 * recomputed from counts / total so they always reconcile with the table. */
export function censusRows(counts: ReachabilityCategoryCounts): CensusCategoryRow[] {
  const total = safeCount(counts.total)
  return REACHABILITY_CATEGORIES.map(({ key, label }) => {
    const count = safeCount(counts[key])
    return { key, label, count, fraction: total > 0 ? count / total : 0 }
  })
}

/** True when the seven category counts sum exactly to the stated total (the
 * full seed denominator). Guards the honesty invariant the copy relies on. */
export function categoriesSumToTotal(counts: ReachabilityCategoryCounts): boolean {
  const sum = REACHABILITY_CATEGORIES.reduce((acc, { key }) => acc + safeCount(counts[key]), 0)
  return sum === safeCount(counts.total)
}

/** Clamp a requested knot index into the payload's knot range (0 when empty). */
export function clampKnotIndex(payload: ReachabilityPlotPayload, requested: number): number {
  const count = payload.knots?.length ?? 0
  if (count === 0) return 0
  if (!Number.isFinite(requested)) return 0
  return Math.min(count - 1, Math.max(0, Math.floor(requested)))
}

/** The knot at the (clamped) index, or null when the payload has no knots. */
export function knotAt(payload: ReachabilityPlotPayload, index: number): ReachabilityKnot | null {
  const knots = payload.knots ?? []
  if (knots.length === 0) return null
  return knots[clampKnotIndex(payload, index)] ?? null
}

/** Aggregate category counts across every knot — the whole-run census shown in
 * the status strip when no single knot is being inspected. */
export function aggregateCounts(payload: ReachabilityPlotPayload): ReachabilityCategoryCounts {
  const acc: ReachabilityCategoryCounts = {
    matched: 0,
    unmatched: 0,
    aperiodic: 0,
    diverged: 0,
    unresolved: 0,
    stabilityMismatch: 0,
    outsideCoverage: 0,
    total: 0,
  }
  for (const knot of payload.knots ?? []) {
    const c = knot.counts
    acc.matched += safeCount(c.matched)
    acc.unmatched += safeCount(c.unmatched)
    acc.aperiodic += safeCount(c.aperiodic)
    acc.diverged += safeCount(c.diverged)
    acc.unresolved += safeCount(c.unresolved)
    acc.stabilityMismatch += safeCount(c.stabilityMismatch)
    acc.outsideCoverage += safeCount(c.outsideCoverage)
    acc.total += safeCount(c.total)
  }
  return acc
}
