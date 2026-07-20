/** Pure Plotly figure builder for the tolerance regime map: a switchable
 * heatmap over the (A, B) parameter plane. The selected layer key chooses which
 * matrix and presentation to render. No DOM, no store reads. The layer matrices
 * arrive already transposed (rows == y); axis titles come from the real
 * parameter names. Unknown-probability and out-of-domain-probability are
 * distinct layers and are never combined. */

import type { ToleranceLayerKey, ToleranceMapPlotPayload } from '../api/types'
import { periodHeatmapColor } from './color-utils'
import { PLOT_FONT_FAMILY, type PlotFigure, type PlotThemeColors } from './build-figure'

interface LayerMeta {
  label: string
  colorbarTitle: string
  /** 'probability' → 0..1 percent scale; 'entropy' → sequential ≥0; 'regime' →
   * discrete regime colorscale (integer labels). */
  scale: 'probability' | 'entropy' | 'regime'
}

export const TOLERANCE_LAYERS: { key: ToleranceLayerKey; label: string }[] = [
  { key: 'nominalProbability', label: 'Nominal-regime probability' },
  { key: 'dominantRegime', label: 'Dominant regime' },
  { key: 'dominantProbability', label: 'Dominant-regime probability' },
  { key: 'entropy', label: 'Regime entropy' },
  { key: 'unknownProbability', label: 'Unknown probability' },
  { key: 'oodProbability', label: 'Out-of-domain probability' },
]

const LAYER_META: Record<ToleranceLayerKey, LayerMeta> = {
  nominalProbability: { label: 'Nominal-regime probability', colorbarTitle: 'P(nominal)', scale: 'probability' },
  dominantRegime: { label: 'Dominant regime', colorbarTitle: 'Regime', scale: 'regime' },
  dominantProbability: { label: 'Dominant-regime probability', colorbarTitle: 'P(dominant)', scale: 'probability' },
  entropy: { label: 'Regime entropy', colorbarTitle: 'Entropy', scale: 'entropy' },
  unknownProbability: { label: 'Unknown probability', colorbarTitle: 'P(unknown)', scale: 'probability' },
  oodProbability: { label: 'Out-of-domain probability', colorbarTitle: 'P(out of domain)', scale: 'probability' },
}

/** Discrete regime colorscale reusing the period palette so the dominant-regime
 * layer reads categorically instead of as a smeared gradient. */
function regimeColorscale(maxPeriod: number): [number, string][] {
  const upper = Math.max(1, Math.floor(Number(maxPeriod) || 1))
  const stops: [number, string][] = []
  for (let regime = 0; regime <= upper; regime += 1) {
    const color = periodHeatmapColor(regime)
    stops.push([regime / (upper + 1), color], [(regime + 1) / (upper + 1), color])
  }
  return stops
}

export function resolveToleranceLayer(
  _payload: ToleranceMapPlotPayload,
  requested: string | null | undefined,
): ToleranceLayerKey {
  if (requested && requested in LAYER_META) return requested as ToleranceLayerKey
  return 'nominalProbability'
}

export function buildToleranceFigure(
  payload: ToleranceMapPlotPayload,
  selectedLayer: ToleranceLayerKey,
  theme: PlotThemeColors,
): PlotFigure {
  const meta = LAYER_META[selectedLayer]
  const z = payload.layers?.[selectedLayer] ?? []
  const [aName, bName] = payload.paramNames ?? ['A', 'B']
  const maxPeriod = Number(payload.maxPeriod) || 1

  const trace: Record<string, unknown> = {
    type: 'heatmap',
    zsmooth: false,
    x: payload.x ?? [],
    y: payload.y ?? [],
    z,
    colorbar: { title: { text: meta.colorbarTitle }, tickfont: { color: theme.font } },
  }
  if (meta.scale === 'probability') {
    trace.zmin = 0
    trace.zmax = 1
    trace.colorscale = 'Viridis'
    trace.hovertemplate = `${aName} %{x:.5g}, ${bName} %{y:.5g}<br>${meta.label} %{z:.1%}<extra></extra>`
  } else if (meta.scale === 'entropy') {
    trace.zmin = 0
    trace.colorscale = 'Cividis'
    trace.hovertemplate = `${aName} %{x:.5g}, ${bName} %{y:.5g}<br>${meta.label} %{z:.3f}<extra></extra>`
  } else {
    trace.zmin = -0.5
    trace.zmax = maxPeriod + 0.5
    trace.colorscale = regimeColorscale(maxPeriod)
    const ticks = Array.from({ length: maxPeriod + 1 }, (_, i) => i)
    ;(trace.colorbar as Record<string, unknown>).tickvals = ticks
    ;(trace.colorbar as Record<string, unknown>).ticktext = ticks.map((v) => (v === 0 ? '0 / none' : String(v)))
    trace.hovertemplate = `${aName} %{x:.5g}, ${bName} %{y:.5g}<br>regime %{z}<extra></extra>`
  }

  const layout: Record<string, unknown> = {
    margin: { l: 58, r: 18, t: 28, b: 46 },
    xaxis: { title: { text: aName }, gridcolor: theme.grid, zeroline: false },
    yaxis: { title: { text: bName }, gridcolor: theme.grid, zeroline: false },
    paper_bgcolor: 'rgba(0,0,0,0)',
    plot_bgcolor: 'rgba(0,0,0,0)',
    font: { color: theme.font, size: 12, family: PLOT_FONT_FAMILY },
    hovermode: 'closest',
    hoverlabel: {
      bgcolor: theme.surface ?? theme.grid,
      bordercolor: theme.border ?? theme.grid,
      font: { color: theme.font, family: PLOT_FONT_FAMILY, size: 12 },
    },
    showlegend: false,
  }

  const rows = z.length
  const cols = z[0]?.length ?? 0
  const subtitle = `${meta.label} · finite classified-map surrogate estimate`
  const telemetry = `${cols}×${rows} grid · ${payload.nEffective ?? payload.nSamples ?? 0} eff. samples/cell`
  return { traces: [trace], layout, subtitle, telemetry }
}
