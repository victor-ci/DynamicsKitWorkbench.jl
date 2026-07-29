/** Presentation helpers for codim-2 organising points.
 *
 * Codim-2 points are detected on defining-system loci by the DynamicsKit
 * `codim2_special_points` pass.  This module owns labels, marker styles, hover
 * copy, and table-row shaping — all pure functions, no DOM, no store reads.
 *
 * Honest status policy: statuses from the wire are 'sampled', 'interpolated',
 * or 'unavailable'.  Copy must never claim "classified" or imply full
 * MatCont-level normal-form certification. */

import type { Codim2SpecialPointSpec } from './types'

// ─── Label map ─────────────────────────────────────────────────────────────

const KIND_LABELS: Record<string, string> = {
  cusp: 'Cusp',
  generalized_flip: 'Generalized flip',
  fold_flip: 'Fold–flip',
  resonance_1_1: '1:1 resonance',
  resonance_1_2: '1:2 resonance',
  bautin: 'Bautin',
}

const STATUS_LABELS: Record<string, string> = {
  sampled: 'Sampled',
  interpolated: 'Interpolated',
  unavailable: 'Unavailable',
}

const LOCUS_LABELS: Record<string, string> = {
  fold: 'Fold locus',
  pd: 'Flip locus',
  ns: 'NS locus',
}

// ─── Marker styles ─────────────────────────────────────────────────────────

/** Plotly symbol and semantic fill color per organising-point kind.
 * Unavailable points are rendered open/muted by the figure builder. */
export interface Codim2MarkerStyle {
  /** Plotly marker symbol (filled variant; open variant = symbol + '-open'). */
  symbol: string
}

// The app has one highlight color. Kinds differ by symbol, while the builder
// supplies the current theme's accent color.
const KIND_STYLES: Record<string, Codim2MarkerStyle> = {
  cusp: { symbol: 'triangle-down' },
  generalized_flip: { symbol: 'square' },
  fold_flip: { symbol: 'diamond' },
  resonance_1_1: { symbol: 'star' },
  resonance_1_2: { symbol: 'hexagon' },
  bautin: { symbol: 'star-diamond' },
}

const FALLBACK_STYLE: Codim2MarkerStyle = { symbol: 'circle' }

// ─── Public API ─────────────────────────────────────────────────────────────

/** Human-readable label for a kind string from the wire. */
export function codim2SpecialPointLabel(kind: unknown): string {
  const k = String(kind ?? '').trim().toLowerCase()
  return KIND_LABELS[k] ?? (k ? k.toUpperCase() : 'Organising point')
}

/** Marker style for a kind string.  Unknown kinds fall back to a neutral circle. */
export function codim2MarkerStyle(kind: unknown): Codim2MarkerStyle {
  const k = String(kind ?? '').trim().toLowerCase()
  return KIND_STYLES[k] ?? FALLBACK_STYLE
}

/** Honest status label: Sampled / Interpolated / Unavailable. */
export function codim2StatusLabel(status: unknown): string {
  const s = String(status ?? '').trim().toLowerCase()
  return STATUS_LABELS[s] ?? (s ? s : 'Unknown')
}

/** Short locus description. */
export function codim2LocusLabel(locusKind: unknown): string {
  const k = String(locusKind ?? '').trim().toLowerCase()
  return LOCUS_LABELS[k] ?? (k ? k.toUpperCase() : 'Locus')
}

/** Whether a point is considered unavailable (missing required data). */
export function codim2IsUnavailable(pt: Codim2SpecialPointSpec): boolean {
  return String(pt.status ?? '').trim().toLowerCase() === 'unavailable'
}

/** Build the Plotly hovertemplate suffix line for test-value display.
 * Returns empty string when the value is null / non-finite. */
export function codim2TestValueLine(testValue: number | null | undefined): string {
  if (testValue == null || !Number.isFinite(testValue)) return ''
  return `<br>Test value: ${testValue.toPrecision(5)}`
}

/** Shape a compact object suitable for a Branches-tab table row.
 * primaryLabel / secondaryLabel are the named axis titles from the plot layout
 * (used as column headers and for hover text). */
export interface Codim2TableRow {
  id: string
  kind: string
  kindLabel: string
  locusKind: string
  locusLabel: string
  primaryParam: number
  secondaryParam: number
  period: number
  converged: boolean
  status: string
  statusLabel: string
  testValue: number | null
  curveIndex: number
  normalFormSummary: string | null
}

function formatScalarNormalForm(nf: Record<string, unknown>): string | null {
  const name = typeof nf.coefficientName === 'string' ? nf.coefficientName : '?'
  const val =
    typeof nf.coefficient === 'number' && Number.isFinite(nf.coefficient)
      ? nf.coefficient.toPrecision(4)
      : null
  const crit = typeof nf.criticality === 'string' && nf.criticality ? nf.criticality : null
  if (val === null) return null
  return crit ? `${name} = ${val} · ${crit}` : `${name} = ${val}`
}

function normalizeWireStatus(status: unknown): string | null {
  if (typeof status !== 'string') return null
  const normalized = status.trim().toLowerCase().replace(/^:/, '')
  return normalized || null
}

function formatCodim2NormalForm(nf: Record<string, unknown>): string | null {
  const rawNames = Array.isArray(nf.coefficientNames) ? nf.coefficientNames : []
  const rawValues = Array.isArray(nf.coefficients) ? nf.coefficients : []
  const pairs = rawValues
    .map((value, index) => {
      if (typeof value !== 'number' || !Number.isFinite(value)) return null
      const name = typeof rawNames[index] === 'string' && rawNames[index] ? rawNames[index] : `a${index + 1}`
      return `${name} = ${value.toPrecision(4)}`
    })
    .filter((value): value is string => value !== null)
  const crit = typeof nf.criticality === 'string' && nf.criticality ? nf.criticality : null
  const status = normalizeWireStatus(nf.status)
  if (pairs.length === 0) return status && status !== 'ok' ? `codim-2 ${status}` : null
  return `${pairs.join(', ')}${crit ? ` · ${crit}` : ''}${status && status !== 'ok' ? ` · ${status}` : ''}`
}

export function codim2TableRow(pt: Codim2SpecialPointSpec, index: number): Codim2TableRow | null {
  const primaryParam = Number(pt.primaryParam)
  const secondaryParam = Number(pt.secondaryParam)
  if (!Number.isFinite(primaryParam) || !Number.isFinite(secondaryParam)) return null

  const kind = String(pt.kind ?? '')
  const locusKind = String(pt.locusKind ?? '')
  const status = String(pt.status ?? 'unavailable').trim().toLowerCase()
  const period = Number(pt.period) || 1
  const converged = pt.converged === true
  const testValue =
    typeof pt.testValue === 'number' && Number.isFinite(pt.testValue) ? pt.testValue : null
  const curveIndex = Number(pt.curveIndex) || 0

  // Build a short normal-form summary when the wire carries one.
  let normalFormSummary: string | null = null
  const c2nf = pt.codim2NormalForm
  if (c2nf != null && typeof c2nf === 'object') {
    normalFormSummary = formatCodim2NormalForm(c2nf as Record<string, unknown>)
  }
  const nf = pt.normalForm
  if (normalFormSummary === null && nf != null && typeof nf === 'object') {
    normalFormSummary = formatScalarNormalForm(nf as Record<string, unknown>)
  }

  return {
    id: `c2sp:${index}:${kind}:${primaryParam}:${secondaryParam}`,
    kind,
    kindLabel: codim2SpecialPointLabel(kind),
    locusKind,
    locusLabel: codim2LocusLabel(locusKind),
    primaryParam,
    secondaryParam,
    period,
    converged,
    status,
    statusLabel: codim2StatusLabel(status),
    testValue,
    curveIndex,
    normalFormSummary,
  }
}

/** Build all valid table rows from a codim2SpecialPoints array.
 * Filters out items missing finite coordinates. */
export function codim2TableRows(points: Codim2SpecialPointSpec[] | undefined): Codim2TableRow[] {
  if (!points || points.length === 0) return []
  return points
    .map((pt, i) => codim2TableRow(pt, i))
    .filter((row): row is Codim2TableRow => row !== null)
}

/** Stable list of the six supported organising-point kinds (for tests). */
export function knownCodim2SpecialPointKinds(): string[] {
  return Object.keys(KIND_LABELS)
}
