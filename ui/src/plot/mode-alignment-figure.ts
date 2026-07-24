import type {
  ModeAssimilationView,
  ModeObservationStatus,
  ModeTransitionPayload,
} from '../api/types'
import { periodColor } from './color-utils'
import { PLOT_FONT_FAMILY, type PlotFigure, type PlotThemeColors } from './build-figure'

function modeKey(mode: string): string {
  const compact = mode.trim().toLowerCase().replace(/[\s_-]+/g, '')
  const period = compact.match(/^(?:p|period)(\d+)/)
  if (period) return `p${Number(period[1])}`
  if (/^\d+$/.test(compact)) return `p${Number(compact)}`
  if (['ch', 'chaos', 'chaotic', 'aperiodic', 'highperiod'].includes(compact) || compact.startsWith('upi')) {
    return 'aperiodic'
  }
  return compact
}

function modeColor(mode: string, theme: PlotThemeColors): string {
  const key = modeKey(mode)
  const period = key.match(/^p(\d+)$/)
  if (period) return periodColor(Number(period[1]))
  if (key === 'aperiodic') return theme.critical ?? theme.muted
  if (key === 'diverged') return theme.muted
  return theme.accent ?? theme.font
}

function transitionLabel(transition: ModeTransitionPayload): string {
  return `${transition.fromMode} → ${transition.toMode}`
}

function addRouteSegments(
  traces: Record<string, unknown>[],
  values: number[],
  modes: string[],
  y: number,
  source: string,
  theme: PlotThemeColors,
  shown: Set<string>,
) {
  for (let index = 0; index < Math.min(values.length, modes.length) - 1; index += 1) {
    const key = modeKey(modes[index])
    const showlegend = !shown.has(key)
    shown.add(key)
    traces.push({
      type: 'scatter',
      mode: 'lines',
      x: [values[index], values[index + 1]],
      y: [y, y],
      name: modes[index],
      legendgroup: key,
      showlegend,
      line: { color: modeColor(modes[index], theme), width: y === 2 ? 4 : 3 },
      hovertemplate: `${source}<br>${modes[index]}<br>%{x:.6g}<extra></extra>`,
    })
  }
}

const STATUS_SYMBOL: Record<ModeObservationStatus, string> = {
  matched: 'circle',
  mismatched: 'x',
  unresolved_prediction: 'diamond-open',
  outside_coverage: 'triangle-up-open',
}

export function buildModeAlignmentFigure(
  view: ModeAssimilationView,
  theme: PlotThemeColors,
): PlotFigure {
  const traces: Record<string, unknown>[] = []
  const shown = new Set<string>()
  addRouteSegments(
    traces,
    view.theory.parameterValues,
    view.theory.modes,
    2,
    view.theory.source,
    theme,
    shown,
  )
  addRouteSegments(
    traces,
    view.experiment.alignedParameterValues,
    view.experiment.modes,
    1,
    view.experiment.source,
    theme,
    shown,
  )

  const theoryModeGroups = new Map<string, { label: string; indices: number[] }>()
  view.theory.modes.forEach((mode, index) => {
    const key = modeKey(mode)
    const group = theoryModeGroups.get(key)
    if (group) group.indices.push(index)
    else theoryModeGroups.set(key, { label: mode, indices: [index] })
  })
  for (const [key, { label, indices }] of theoryModeGroups) {
    traces.push({
      type: 'scatter',
      mode: 'markers',
      x: indices.map((index) => view.theory.parameterValues[index]),
      y: indices.map(() => 2),
      name: label,
      legendgroup: key,
      showlegend: !shown.has(key),
      marker: { color: modeColor(label, theme), symbol: 'square', size: 7 },
      hovertemplate: `${view.theory.source}<br>${label}<br>%{x:.6g}<extra></extra>`,
    })
    shown.add(key)
  }

  const statuses = view.experiment.statuses
  for (const status of [...new Set(statuses)]) {
    const indices = statuses
      .map((candidate, index) => (candidate === status ? index : -1))
      .filter((index) => index >= 0)
    traces.push({
      type: 'scatter',
      mode: 'markers',
      x: indices.map((index) => view.experiment.alignedParameterValues[index]),
      y: indices.map(() => 1),
      name: status.replaceAll('_', ' '),
      legendgroup: `status:${status}`,
      marker: {
        color: indices.map((index) => modeColor(view.experiment.modes[index], theme)),
        symbol: STATUS_SYMBOL[status],
        size: status === 'matched' ? 8 : 10,
        line: { color: theme.font, width: status === 'matched' ? 0.5 : 1.5 },
      },
      customdata: indices.map((index) => [
        view.experiment.modes[index],
        view.experiment.predictedModes[index] ?? 'not comparable',
        view.experiment.weights[index],
        status.replaceAll('_', ' '),
      ]),
      hovertemplate:
        `${view.experiment.source}<br>Measured %{customdata[0]}` +
        '<br>Computed %{customdata[1]}<br>Weight %{customdata[2]:.4g}' +
        '<br>Status %{customdata[3]}<br>%{x:.6g}<extra></extra>',
    })
  }

  for (const comparison of view.transitionComparisons) {
    const transition = comparison.predicted ?? comparison.observed
    traces.push({
      type: 'scatter',
      mode: 'markers',
      x: [transition.location],
      y: [comparison.status === 'matched' ? 1.5 : 0.78],
      name: comparison.status === 'matched' ? 'Matched transition' : 'Missing transition',
      showlegend: false,
      marker: {
        symbol: comparison.status === 'matched' ? 'diamond' : 'x',
        size: 9,
        color: comparison.status === 'matched' ? (theme.accent ?? theme.font) : (theme.critical ?? theme.font),
      },
      hovertemplate:
        `${comparison.status === 'matched' ? 'Matched' : 'Missing'} ${transitionLabel(comparison.observed)}` +
        `<br>Observed bracket [${comparison.observed.leftParameter.toPrecision(5)}, ${comparison.observed.rightParameter.toPrecision(5)}]` +
        (comparison.predicted ? `<br>Computed ${comparison.predicted.location.toPrecision(5)}` : '') +
        '<extra></extra>',
    })
  }

  for (const transition of view.unexpectedTransitions) {
    traces.push({
      type: 'scatter',
      mode: 'markers',
      x: [transition.location],
      y: [2.22],
      name: 'Unexpected computed transition',
      showlegend: false,
      marker: { symbol: 'triangle-down', size: 8, color: theme.muted },
      hovertemplate: `Additional computed transition<br>${transitionLabel(transition)}<br>%{x:.6g}<extra></extra>`,
    })
  }

  const summary = view.summary
  const percent = (value: number | null) => (value == null ? '—' : `${(value * 100).toFixed(1)}%`)
  const sourceLabelLength = Math.max(view.theory.source.length, view.experiment.source.length)
  const leftMargin = Math.min(240, Math.max(110, 54 + sourceLabelLength * 7))
  return {
    traces,
    layout: {
      margin: { l: leftMargin, r: 24, t: 28, b: 48 },
      xaxis: {
        title: { text: view.parameterName },
        gridcolor: theme.grid,
        zeroline: false,
      },
      yaxis: {
        title: { text: 'Source' },
        tickvals: [1, 2],
        ticktext: [view.experiment.source, view.theory.source],
        range: [0.6, 2.4],
        gridcolor: theme.grid,
        zeroline: false,
        automargin: true,
      },
      paper_bgcolor: 'rgba(0,0,0,0)',
      plot_bgcolor: 'rgba(0,0,0,0)',
      font: { color: theme.font, size: 12, family: PLOT_FONT_FAMILY },
      hovermode: 'closest',
      legend: { orientation: 'h', x: 0, y: 1.12 },
      hoverlabel: {
        bgcolor: theme.surface ?? theme.grid,
        bordercolor: theme.border ?? theme.grid,
        font: { color: theme.font, family: PLOT_FONT_FAMILY, size: 12 },
      },
    },
    subtitle:
      `${view.fixedParameterName} requested ${view.requestedFixedValue.toPrecision(5)}` +
      ` · grid ${view.selectedFixedValue.toPrecision(5)}`,
    telemetry:
      `mode agreement ${percent(summary.agreementScore)} · coverage ${percent(summary.coverage)}` +
      ` · transition F1 ${percent(summary.transitionF1)}`,
  }
}
