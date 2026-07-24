/** Pure Plotly figure builder for the regime-boundary margin heatmap (the lazy
 * view on a bifurcation_map session). No DOM, no store reads. The wire `z` is
 * special-float encoded; it is decoded to plotting values (finite margin, or
 * null for unknown/no-boundary cells) before rendering. Edge-censored cells are
 * lower bounds and are annotated (≥) in the hover text. */

import type { RegimeBoundaryMode, RegimeBoundaryView } from '../api/types'
import { decodeSpecialFloatMatrix } from './special-float'
import { PLOT_FONT_FAMILY, type PlotFigure, type PlotThemeColors } from './build-figure'

function modeTitle(mode: RegimeBoundaryMode, aName: string, bName: string): string {
  switch (mode) {
    case 'a':
      return `Margin along ${aName}`
    case 'b':
      return `Margin along ${bName}`
    case 'euclidean':
    default:
      return 'Euclidean margin to boundary'
  }
}

export function buildRegimeBoundaryFigure(
  view: RegimeBoundaryView,
  theme: PlotThemeColors,
): PlotFigure {
  const [aName, bName] = view.paramNames ?? ['A', 'B']
  const mode = (view.mode ?? 'euclidean') as RegimeBoundaryMode
  // Unknown / no-boundary / invalid cells decode to null so Plotly blanks them
  // rather than plotting Inf or NaN.
  const z = decodeSpecialFloatMatrix(view.z ?? [])
  const edgeCensored = view.edgeCensored ?? []

  // Per-cell hover text so edge-censored cells read as lower bounds (≥).
  const text: string[][] = z.map((row, yi) =>
    row.map((value, xi) => {
      if (value == null) return 'no boundary / unknown'
      const censored = edgeCensored[yi]?.[xi] === true
      const prefix = censored ? '≥ ' : ''
      const suffix = censored ? ' (edge-censored lower bound)' : ''
      return `${prefix}${value.toPrecision(4)}${suffix}`
    }),
  )

  const trace: Record<string, unknown> = {
    type: 'heatmap',
    zsmooth: false,
    x: view.x ?? [],
    y: view.y ?? [],
    z,
    text,
    colorscale: 'Viridis',
    zmin: 0,
    colorbar: { title: { text: 'Margin' }, tickfont: { color: theme.font } },
    hovertemplate: `${aName} %{x:.5g}, ${bName} %{y:.5g}<br>%{text}<extra></extra>`,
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

  const subtitle = `${modeTitle(mode, aName, bName)} · cell-centre distances`
  const s = view.summary
  const telemetry = s
    ? `${s.nValid ?? 0} valid · ${s.nBoundary ?? 0} boundary · ${s.nEdgeCensored ?? 0} edge-censored`
    : ''
  return { traces: [trace], layout, subtitle, telemetry }
}
