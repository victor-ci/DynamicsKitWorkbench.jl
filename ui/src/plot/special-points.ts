import { formatSignificantNumber } from '../format-utils'

export interface SpecialPointStyle {
  /** Plotly marker symbol. */
  symbol: string;
  /** Human-readable bifurcation name for legends and hover text. */
  label: string;
  /** Marker fill color. */
  color: string;
}

export interface NormalFormPresentation {
  coefficient: string
  criticality: string
  status: string
  summary: string
}

// Canonical BifurcationKit special-point tags → display style. Keys are
// lower-cased so the backend can ship the raw `type` string verbatim.
const SPECIAL_POINT_STYLES: Record<string, SpecialPointStyle> = {
  hopf: { symbol: 'star', label: 'Hopf', color: '#f59e0b' },
  fold: { symbol: 'triangle-up', label: 'Fold', color: '#22d3ee' },
  bp: { symbol: 'diamond', label: 'Branch point', color: '#a855f7' },
  pd: { symbol: 'square', label: 'Period-doubling', color: '#ef4444' },
  ns: { symbol: 'x', label: 'Neimark–Sacker', color: '#10b981' },
  // Less common but still meaningful tags BifurcationKit may emit.
  bt: { symbol: 'hexagon', label: 'Bogdanov–Takens', color: '#f472b6' },
  zh: { symbol: 'hexagon2', label: 'Zero-Hopf', color: '#c084fc' },
  cusp: { symbol: 'triangle-down', label: 'Cusp', color: '#fbbf24' },
  gh: { symbol: 'star-diamond', label: 'Bautin (generalized Hopf)', color: '#34d399' },
};

const FALLBACK_STYLE: SpecialPointStyle = { symbol: 'circle-open', label: 'Special point', color: '#94a3b8' };

export function normalizeSpecialPointTypeKey(type: unknown): string {
  return String(type ?? '').trim().toLowerCase();
}

/**
 * Resolve the marker style for a BifurcationKit special-point type tag. Unknown
 * or empty tags fall back to a neutral open circle labeled with the raw tag (so
 * nothing is silently dropped from the legend).
 */
export function specialPointStyle(type: unknown): SpecialPointStyle {
  const key = normalizeSpecialPointTypeKey(type);
  const known = SPECIAL_POINT_STYLES[key];
  if (known) return known;
  if (!key) return FALLBACK_STYLE;
  return { ...FALLBACK_STYLE, label: key.toUpperCase() };
}

function humanize(value: string): string {
  return value.replaceAll('_', ' ')
}

export function normalFormPresentation(value: unknown): NormalFormPresentation | null {
  if (value == null || typeof value !== 'object' || Array.isArray(value)) return null
  const raw = value as Record<string, unknown>
  const coefficientName =
    typeof raw.coefficientName === 'string' && raw.coefficientName ? raw.coefficientName : '?'
  const coefficientValue =
    typeof raw.coefficient === 'number' && Number.isFinite(raw.coefficient)
      ? raw.coefficient
      : null
  const criticality =
    typeof raw.criticality === 'string' && raw.criticality
      ? humanize(raw.criticality)
      : 'unclassified'
  const status =
    typeof raw.status === 'string' && raw.status ? humanize(raw.status) : 'unavailable'
  const coefficient =
    coefficientValue === null
      ? `${coefficientName} = —`
      : `${coefficientName} = ${formatSignificantNumber(coefficientValue)}`
  return {
    coefficient,
    criticality,
    status,
    summary: `${coefficient} · ${criticality}${status === 'ok' ? '' : ` · ${status}`}`,
  }
}

export function specialPointDisplayLabel(type: unknown, normalForm: unknown): string {
  const base = specialPointStyle(type).label
  const normal = normalFormPresentation(normalForm)
  if (!normal) return base
  if (normal.criticality === 'supercritical' || normal.criticality === 'subcritical') {
    return `${base} — ${normal.criticality}`
  }
  if (normal.criticality === 'degenerate') return `${base} — degenerate`
  return base
}

// Border-collision (BCB) presentation. BCB is an automatic branch-attached
// interpretation for DiscreteMap systems with switching events, not an analysis
// mode. The local classifier reports one of the Feigin persistence/nonsmooth-fold
// scenarios (optionally with a companion cycle) — never chaos, robust chaos,
// period adding, or torus creation — and must surface non-ok statuses honestly.
const BCB_SYMBOL = 'hexagram'

const BCB_SCENARIO_LABELS: Record<string, string> = {
  persistence: 'Persistence',
  nonsmooth_fold: 'Nonsmooth fold',
  persistence_with_companion_cycle: 'Persistence + companion cycle',
  nonsmooth_fold_with_companion_cycle: 'Nonsmooth fold + companion cycle',
  undetermined: 'Undetermined',
}

// Plot-domain semantic palette (the established hardcoded-color exception in
// this module, mirroring SPECIAL_POINT_STYLES). Non-ok markers are recolored to
// the theme muted token by the figure builder.
const BCB_SCENARIO_COLORS: Record<string, string> = {
  persistence: '#38bdf8',
  persistence_with_companion_cycle: '#818cf8',
  nonsmooth_fold: '#fb7185',
  nonsmooth_fold_with_companion_cycle: '#f472b6',
  undetermined: '#94a3b8',
}

const BCB_STATUS_LABELS: Record<string, string> = {
  ok: 'ok',
  unavailable: 'unavailable',
  degenerate: 'degenerate',
  noncontinuous: 'noncontinuous',
  nontransversal: 'nontransversal',
  multiple_border_phases: 'multiple border phases',
  invalid: 'invalid',
}

export interface BorderCollisionPresentation {
  /** Base Plotly symbol; the figure builder opens it (`-open`) for non-ok. */
  symbol: string
  /** Semantic scenario color; the figure builder mutes it for non-ok. */
  color: string
  /** Legend/group label — explicit status when the point is not ok. */
  label: string
  scenarioKey: string
  scenarioLabel: string
  statusKey: string
  statusLabel: string
  ok: boolean
  companion: boolean
  inference: string
  summary: string
}

function asRecord(value: unknown): Record<string, unknown> {
  return value != null && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : {}
}

/**
 * Resolve BCB marker/label presentation from a special-point payload item (or a
 * bare classification). Scenario and status drive a distinct hexagram marker and
 * concise, honest copy: filled + semantic color when `ok`, open + muted when a
 * non-ok status is reported. Never infers chaos/robust-chaos/period-adding/torus.
 */
export function borderCollisionPresentation(point: unknown): BorderCollisionPresentation {
  const raw = asRecord(point)
  const classification = asRecord(raw.classification)
  const scenarioKey = normalizeSpecialPointTypeKey(raw.scenario ?? classification.scenario)
  const statusKey =
    normalizeSpecialPointTypeKey(raw.status ?? classification.status) || 'unavailable'
  const ok = statusKey === 'ok'
  const scenarioLabel =
    BCB_SCENARIO_LABELS[scenarioKey] ?? (scenarioKey ? humanize(scenarioKey) : 'Border collision')
  const statusLabel = BCB_STATUS_LABELS[statusKey] ?? humanize(statusKey)
  const companion = classification.companionExists === true || scenarioKey.includes('companion')
  const inference =
    typeof classification.inference === 'string' && classification.inference
      ? classification.inference
      : ''
  const color = BCB_SCENARIO_COLORS[scenarioKey] ?? FALLBACK_STYLE.color
  const companionNote = companion ? ' · companion cycle' : ''
  const label = ok ? `BCB · ${scenarioLabel}` : `BCB · ${statusLabel}`
  const summary = ok
    ? `${scenarioLabel}${companionNote}`
    : `${scenarioLabel} · ${statusLabel}${companionNote}`
  return {
    symbol: BCB_SYMBOL,
    color,
    label,
    scenarioKey,
    scenarioLabel,
    statusKey,
    statusLabel,
    ok,
    companion,
    inference,
    summary,
  }
}

/** Stable list of the recognized BCB scenarios (used by tests and any catalog UI). */
export function knownBorderCollisionScenarios(): string[] {
  return Object.keys(BCB_SCENARIO_LABELS)
}

/** Stable list of the recognized BCB statuses (used by tests and any catalog UI). */
export function knownBorderCollisionStatuses(): string[] {
  return Object.keys(BCB_STATUS_LABELS)
}

/** Stable list of the recognized tags (used by tests and any catalog UI). */
export function knownSpecialPointTypes(): string[] {
  return Object.keys(SPECIAL_POINT_STYLES);
}
