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

/** Stable list of the recognized tags (used by tests and any catalog UI). */
export function knownSpecialPointTypes(): string[] {
  return Object.keys(SPECIAL_POINT_STYLES);
}
