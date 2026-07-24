/** Pure Plotly figure builder for the branch-reachability line plot: one
 * matched-fraction curve per source branch across the parameter knots. No DOM,
 * no store reads. Theme colors and the palette arrive as arguments; every text
 * element uses PLOT_FONT_FAMILY. Null gaps in a series are preserved so a
 * branch absent at a knot leaves a visible break. */

import type { ReachabilityPlotPayload } from '../api/types'
import { branchColorPalette } from './color-utils'
import { PLOT_FONT_FAMILY, type PlotFigure, type PlotThemeColors } from './build-figure'

export function buildReachabilityFigure(
  payload: ReachabilityPlotPayload,
  theme: PlotThemeColors,
): PlotFigure {
  const params = payload.params ?? []
  const series = payload.series ?? []
  const paramName = payload.paramName || 'parameter'

  const traces: Record<string, unknown>[] = series.map((s, index) => {
    const color = branchColorPalette[index % branchColorPalette.length]
    const shortId = String(s.branchId ?? '').slice(0, 8)
    return {
      type: 'scatter',
      mode: 'lines+markers',
      x: params,
      // Null entries stay null so Plotly breaks the line where the branch is
      // absent instead of interpolating across the gap.
      y: s.fractions ?? [],
      name: `${shortId} · P${s.period ?? '?'}`,
      line: { color, width: 2 },
      marker: { color, size: 5 },
      connectgaps: false,
      _branchId: s.branchId,
      hovertemplate: `${paramName} %{x:.5f}<br>matched %{y:.1%}<extra>${shortId} · P${s.period ?? '?'}</extra>`,
    }
  })

  const layout: Record<string, unknown> = {
    margin: { l: 58, r: 18, t: 28, b: 46 },
    xaxis: { title: { text: paramName }, gridcolor: theme.grid, zeroline: false },
    yaxis: {
      title: { text: 'Matched seed fraction' },
      gridcolor: theme.grid,
      zeroline: false,
      rangemode: 'tozero',
      tickformat: '.0%',
    },
    paper_bgcolor: 'rgba(0,0,0,0)',
    plot_bgcolor: 'rgba(0,0,0,0)',
    font: { color: theme.font, size: 12, family: PLOT_FONT_FAMILY },
    hovermode: 'closest',
    hoverlabel: {
      bgcolor: theme.surface ?? theme.grid,
      bordercolor: theme.border ?? theme.grid,
      font: { color: theme.font, family: PLOT_FONT_FAMILY, size: 12 },
    },
    showlegend: true,
    legend: { orientation: 'h', x: 0, y: 1, yanchor: 'bottom', bgcolor: 'rgba(0,0,0,0)', borderwidth: 0 },
  }

  const subtitle = `${series.length} source ${series.length === 1 ? 'branch' : 'branches'} · ${params.length} knots`
  const telemetry = `${series.length} branches × ${params.length} knots`
  return { traces, layout, subtitle, telemetry }
}
