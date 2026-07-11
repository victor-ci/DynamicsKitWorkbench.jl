/** Build Plotly traces + layout from a session's plot payload. The trace
 * construction mirrors the legacy renderPlot's default presentation: color by
 * period, both stabilities visible, brute-force cloud on, NaN-coalesced
 * branch groups per (layer, branchId, phase, stability). The View-tab
 * controls (properties, styling, filters, small multiples) layer on in a
 * later phase. */
import type { SessionPayload } from '../api/types'
import type {
  HeatmapPlotSpec,
  OverlayPlotSpec,
  PhasePlotSpec,
  PlotSpec,
  ScatterPlotSpec,
  SnapshotPlotSpec,
  SpectrumPlotSpec,
} from './types'
import { forEachSampledIndex } from './decimation'
import { categoricalColor, createPaletteRegistry, periodColor, periodHeatmapColor } from './color-utils'
import { resolveHeatmapView } from './heatmap-utils'
import { normalizeSpecialPointTypeKey, specialPointStyle } from './special-points'
import { traceNumericArray } from './trace-data'

export interface PlotThemeColors {
  font: string
  grid: string
  muted: string
}

export interface PlotFigure {
  traces: Record<string, unknown>[]
  layout: Record<string, unknown>
  subtitle: string
}

/** Rendered-point caps (the legacy cloud target before viewport LOD kicks in). */
const CLOUD_CAP = 150_000
const SERIES_CAP = 150_000

const CLOUD_GREY = 'rgba(148, 163, 184, 0.55)'

function baseLayout(spec: PlotSpec, session: SessionPayload, theme: PlotThemeColors) {
  const layout = spec.layout ?? {}
  return {
    margin: { l: 58, r: 18, t: 28, b: 46 },
    xaxis: { title: { text: layout.xTitle ?? 'x' }, gridcolor: theme.grid, zeroline: false },
    yaxis: { title: { text: layout.yTitle ?? 'y' }, gridcolor: theme.grid, zeroline: false },
    paper_bgcolor: 'rgba(0,0,0,0)',
    plot_bgcolor: 'rgba(0,0,0,0)',
    font: { color: theme.font, size: 12 },
    hovermode: 'closest',
    legend: { orientation: 'h', x: 0, y: 1, yanchor: 'bottom', bgcolor: 'rgba(0,0,0,0)', borderwidth: 0 },
    // Preserves zoom/pan across re-renders of the same session; resets on a
    // new session id (the idiomatic replacement for the legacy plotViews map).
    uirevision: session.id,
  } as Record<string, unknown>
}

function sampleXY(x: number[], y: number[], cap: number, extra?: number[] | null) {
  const count = Math.min(x.length, y.length)
  const sx: number[] = []
  const sy: number[] = []
  const se: number[] | null = extra ? [] : null
  forEachSampledIndex(count, cap, (index) => {
    sx.push(x[index])
    sy.push(y[index])
    if (se && extra) se.push(extra[index])
  })
  return { x: sx, y: sy, extra: se, total: count }
}

function periodHeatmapColorscale(maxPeriod: number): [number, string][] {
  const upperPeriod = Math.max(1, Math.floor(Number(maxPeriod) || 1))
  const stops: [number, string][] = []
  for (let period = 0; period <= upperPeriod; period += 1) {
    const color = periodHeatmapColor(period)
    const lower = period / (upperPeriod + 1)
    const upper = (period + 1) / (upperPeriod + 1)
    stops.push([lower, color], [upper, color])
  }
  return stops
}

function periodHeatmapTicks(maxPeriod: number, zeroLabel = '0 / chaotic') {
  const upperPeriod = Math.max(1, Math.floor(Number(maxPeriod) || 1))
  const values = Array.from({ length: upperPeriod + 1 }, (_, period) => period)
  return {
    tickvals: values,
    ticktext: values.map((period) => (period === 0 ? zeroLabel : String(period))),
  }
}

function specialPointTraces(snapshot: SnapshotPlotSpec | null | undefined) {
  const points = snapshot?.specialPoints ?? []
  if (!points.length) return []
  const groups = new Map<
    string,
    { x: number[]; y: number[]; periods: number[]; style: ReturnType<typeof specialPointStyle> }
  >()
  for (const sp of points) {
    const x = Number(sp.param)
    const y = Number(sp.x1)
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue
    const type = String(sp.type ?? '')
    const typeKey = normalizeSpecialPointTypeKey(type)
    let group = groups.get(typeKey)
    if (!group) {
      group = { x: [], y: [], periods: [], style: specialPointStyle(type) }
      groups.set(typeKey, group)
    }
    group.x.push(x)
    group.y.push(y)
    group.periods.push(Number(sp.period) || 0)
  }
  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'markers',
    x: group.x,
    y: group.y,
    name: group.style.label,
    customdata: group.periods,
    marker: {
      symbol: group.style.symbol,
      color: group.style.color,
      size: 9,
      line: { color: '#0b1220', width: 1 },
    },
    hovertemplate: `${group.style.label}<br>P%{customdata} · %{x:.5f}, %{y:.5f}<extra></extra>`,
    showlegend: true,
  }))
}

interface OverlayGroup {
  x: number[]
  y: number[]
  period: number
  stability: string
  name: string
  color: string
  opacity: number
  legendKey: string
  showLegend: boolean
}

/** Coalesce snapshot branch traces per (layer, branchId, phase, stability),
 * joining gap-separated segments with NaN — the legacy trace-count guard that
 * keeps refined atlas sessions responsive. */
function overlaySnapshotTraces(
  snapshot: SnapshotPlotSpec,
  layer: 'current' | 'preview',
  opacity: number,
  legendKeys: Set<string>,
) {
  const groups = new Map<string, OverlayGroup>()
  for (const trace of snapshot.traces ?? []) {
    const xValues = traceNumericArray(snapshot, trace, 'param')
    const yValues = traceNumericArray(snapshot, trace, 'x1')
    if (!xValues.length || !yValues.length) continue
    const period = Number(trace.period) || 0
    const stability = trace.stability === 'unstable' ? 'unstable' : 'stable'
    const groupKey = `${layer}::${trace.branchId}::${trace.phase}::${stability}`
    const existing = groups.get(groupKey)
    if (existing) {
      existing.x.push(NaN)
      existing.y.push(NaN)
      existing.x.push(...xValues)
      existing.y.push(...yValues)
      continue
    }
    const name = `P${period}${stability === 'unstable' ? ' (unstable)' : ''}${layer === 'preview' ? ' · preview' : ''}`
    const legendKey = `${layer}:P${period}:${stability}`
    const showLegend = !legendKeys.has(legendKey)
    if (showLegend) legendKeys.add(legendKey)
    groups.set(groupKey, {
      x: Array.from(xValues),
      y: Array.from(yValues),
      period,
      stability,
      name,
      color: periodColor(period),
      opacity,
      legendKey,
      showLegend,
    })
  }
  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'lines+markers',
    x: group.x,
    y: group.y,
    name: group.name,
    line: {
      color: group.color,
      width: 2 + (group.stability === 'unstable' ? 0.4 : 0),
      // Thicker dash pattern keeps unstable branches legible across the wide
      // point spacing of smooth continuations (legacy longdashdot choice).
      dash: group.stability === 'unstable' ? 'longdashdot' : 'solid',
    },
    marker: { color: group.color, size: 3.5, opacity: group.opacity },
    opacity: group.opacity,
    legendgroup: group.legendKey,
    showlegend: group.showLegend,
    hovertemplate: `${group.name}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
  }))
}

function buildOverlay(spec: OverlayPlotSpec, session: SessionPayload, theme: PlotThemeColors): PlotFigure {
  const traces: Record<string, unknown>[] = []
  const notes: string[] = []

  const cloudX = spec.bruteForce?.x ?? []
  const cloudY = spec.bruteForce?.y ?? []
  if (cloudX.length && cloudY.length) {
    const periods = Array.isArray(spec.bruteForce?.pointData?.period)
      ? (spec.bruteForce!.pointData!.period as number[])
      : null
    const cloud = sampleXY(cloudX, cloudY, CLOUD_CAP, periods)
    // Color the cloud by per-point period so the encoding matches the branch
    // overlays (the legacy colorBy=period default); chaotic points stay grey.
    const colors = cloud.extra
      ? cloud.extra.map((p) => (Number(p) >= 1 ? periodColor(p) : CLOUD_GREY))
      : CLOUD_GREY
    traces.push({
      type: 'scattergl',
      mode: 'markers',
      x: cloud.x,
      y: cloud.y,
      name: 'Brute force',
      marker: { color: colors, size: 2.2, opacity: 0.5 },
      customdata: cloud.extra ?? undefined,
      hovertemplate: cloud.extra
        ? '%{x:.5f}, %{y:.5f}<br>P%{customdata}<extra>Brute force</extra>'
        : '%{x:.5f}, %{y:.5f}<extra>Brute force</extra>',
      showlegend: true,
    })
    if (cloud.x.length < cloud.total) {
      notes.push(`cloud ${cloud.x.length.toLocaleString()}/${cloud.total.toLocaleString()} pts`)
    }
  }

  const showPreview = !!spec.previewSnapshot
  const legendKeys = new Set<string>()
  if (spec.currentSnapshot) {
    traces.push(...overlaySnapshotTraces(spec.currentSnapshot, 'current', showPreview ? 0.35 : 0.96, legendKeys))
  }
  if (spec.previewSnapshot) {
    traces.push(...overlaySnapshotTraces(spec.previewSnapshot, 'preview', 0.96, legendKeys))
  }
  traces.push(...specialPointTraces(spec.currentSnapshot))

  let subtitle = showPreview
    ? `Previewing refined snapshot: ${spec.previewSnapshot?.label ?? ''}`
    : `Current snapshot: ${spec.currentSnapshot?.label ?? 'none'}`
  if (spec.atlas) {
    const coverage = spec.atlas.coverageSummary ?? {}
    subtitle += ` · Atlas windows ${coverage.windowCount ?? spec.atlas.windows?.length ?? 0}, gaps ${spec.atlas.gaps?.length ?? 0}`
  }
  if (notes.length) subtitle += ` · Decimated ${notes.join(', ')}`

  return { traces, layout: baseLayout(spec, session, theme), subtitle }
}

function buildScatter(spec: ScatterPlotSpec, session: SessionPayload, theme: PlotThemeColors): PlotFigure {
  const traces: Record<string, unknown>[] = []
  const notes: string[] = []
  let totalPoints = 0
  for (const [index, series] of (spec.series ?? []).entries()) {
    const sampled = sampleXY(series.x ?? [], series.y ?? [], SERIES_CAP)
    totalPoints += sampled.total
    if (sampled.x.length < sampled.total) {
      notes.push(`${series.name ?? `series ${index + 1}`} ${sampled.x.length.toLocaleString()}/${sampled.total.toLocaleString()}`)
    }
    const dense = sampled.total > 5_000
    traces.push({
      type: 'scattergl',
      mode: series.mode ?? 'markers',
      x: sampled.x,
      y: sampled.y,
      name: series.name ?? `Series ${index + 1}`,
      marker: {
        color: series.markerColor ?? (dense ? CLOUD_GREY : periodColor(index + 1)),
        size: dense ? 2.4 : 5,
        opacity: dense ? 0.55 : 0.9,
      },
      hovertemplate: `${series.name ?? ''}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
      showlegend: true,
    })
  }
  let subtitle = `${totalPoints.toLocaleString()} points across ${(spec.series ?? []).length} series.`
  if (notes.length) subtitle += ` Decimated ${notes.join(', ')}.`
  return { traces, layout: baseLayout(spec, session, theme), subtitle }
}

function buildHeatmap(spec: HeatmapPlotSpec, session: SessionPayload, theme: PlotThemeColors): PlotFigure {
  // The Lyapunov field's z IS the exponent grid, so it defaults to the
  // diverging Lyapunov view; other heatmaps default to the period view.
  const requestedView = session.analysisType === 'lyapunov_field' ? 'lyapunov' : 'period'
  const view = resolveHeatmapView(
    { x: spec.x, z: spec.z ?? [], maxPeriod: spec.maxPeriod, lyapunovLayer: spec.lyapunovLayer ?? null },
    requestedView,
  )
  const tickConfig = view.tickMode === 'lyapunov'
    ? {}
    : periodHeatmapTicks(view.maxPeriod, spec.zeroLabel ?? '0 / chaotic')
  const traces: Record<string, unknown>[] = [
    {
      type: 'heatmap',
      // Crisp per-cell rendering: periodicity is categorical and the Lyapunov
      // field should read as honest samples, not a blurred surface.
      zsmooth: false,
      x: spec.x,
      y: spec.y,
      z: view.zValues,
      zmin: view.isLyapunovView ? view.lyapunovColorMin : -0.5,
      zmax: view.isLyapunovView ? view.lyapunovColorMax : view.maxPeriod + 0.5,
      zmid: view.isLyapunovView ? 0 : undefined,
      colorscale: view.isLyapunovView ? 'RdBu' : periodHeatmapColorscale(view.maxPeriod),
      colorbar: {
        title: { text: spec.colorbarTitle ?? '' },
        tickfont: { color: theme.font },
        ...tickConfig,
      },
      hovertemplate: view.hoverTemplate,
    },
  ]
  for (const [index, curve] of (spec.curveOverlays ?? []).entries()) {
    traces.push({
      type: 'scattergl',
      mode: 'lines',
      x: curve.x ?? [],
      y: curve.y ?? [],
      name: curve.name ?? `Curve ${index + 1}`,
      line: {
        color: curve.lineColor ?? periodColor(curve.period ?? index + 1),
        width: 1.9,
        dash: curve.lineDash ?? 'solid',
      },
      hovertemplate: `${curve.name ?? `Curve ${index + 1}`}<br>%{x:.5f}, %{y:.5f}<extra>${curve.bifurcationKind ?? 'Codim-2 curve'}</extra>`,
      showlegend: true,
    })
  }
  const rows = spec.z?.length ?? 0
  const cols = spec.z?.[0]?.length ?? 0
  const subtitle = `${cols}×${rows} grid · ${view.isLyapunovView ? 'Lyapunov view' : `periods up to ${view.maxPeriod}`}${(spec.curveOverlays?.length ?? 0) > 0 ? ` · ${spec.curveOverlays!.length} traced curves` : ''}`
  return { traces, layout: baseLayout(spec, session, theme), subtitle }
}

function buildPhasePortrait(spec: PhasePlotSpec, session: SessionPayload, theme: PlotThemeColors): PlotFigure {
  const trajectory = spec.trajectory ?? {}
  const x = trajectory.x ?? []
  const y = trajectory.y ?? []
  const z = trajectory.z ?? null
  const t = trajectory.t ?? null
  const timeColorable = !!t && t.length === x.length && x.length > 1
  const labels = spec.stateLabels ?? []
  const is3d = !!z && z.length > 0 && labels.length >= 3
  const traces: Record<string, unknown>[] = []
  const layout = baseLayout(spec, session, theme)

  if (is3d) {
    traces.push({
      type: 'scatter3d',
      mode: 'lines+markers',
      x,
      y,
      z,
      name: 'Trajectory tail',
      line: { color: 'rgba(148, 163, 184, 0.4)', width: 1.5 },
      marker: timeColorable
        ? { color: t, colorscale: 'Viridis', size: 2, showscale: true, colorbar: { title: { text: 'Time' }, thickness: 12, len: 0.6 } }
        : { color: '#60a5fa', size: 2 },
      hovertemplate: `${labels[0]}=%{x:.4g}<br>${labels[1]}=%{y:.4g}<br>${labels[2]}=%{z:.4g}<extra>Trajectory</extra>`,
      showlegend: true,
    })
    const px = spec.poincare?.x ?? []
    const py = spec.poincare?.y ?? []
    const pz = spec.poincare?.z ?? []
    if (px.length && py.length && pz.length) {
      traces.push({
        type: 'scatter3d',
        mode: 'markers',
        x: px,
        y: py,
        z: pz,
        name: 'Poincaré crossings',
        marker: { color: '#ef4444', size: 3.5 },
        hovertemplate: `${labels[0]}=%{x:.4g}<br>${labels[1]}=%{y:.4g}<br>${labels[2]}=%{z:.4g}<extra>Poincaré</extra>`,
        showlegend: true,
      })
    }
    layout.scene = {
      xaxis: { title: { text: labels[0] ?? 'x' }, gridcolor: theme.grid },
      yaxis: { title: { text: labels[1] ?? 'y' }, gridcolor: theme.grid },
      zaxis: { title: { text: labels[2] ?? 'z' }, gridcolor: theme.grid },
    }
    return {
      traces,
      layout,
      subtitle: `3D phase portrait over ${labels.slice(0, 3).join(', ')} · ${x.length.toLocaleString()} samples.`,
    }
  }

  traces.push(
    timeColorable
      ? {
          type: 'scattergl',
          mode: 'lines+markers',
          x,
          y,
          name: 'Trajectory tail',
          line: { color: 'rgba(148, 163, 184, 0.35)', width: 1.2 },
          marker: {
            color: t,
            colorscale: 'Viridis',
            size: 3,
            showscale: true,
            colorbar: { title: { text: 'Time' }, thickness: 12, len: 0.6 },
          },
          customdata: t,
          hovertemplate: '%{x:.5f}, %{y:.5f}<br>t=%{customdata:.4g}<extra>Trajectory</extra>',
          showlegend: true,
        }
      : {
          type: 'scattergl',
          mode: 'lines',
          x,
          y,
          name: 'Trajectory tail',
          line: { color: '#60a5fa', width: 1.6 },
          hovertemplate: '%{x:.5f}, %{y:.5f}<extra>Trajectory</extra>',
          showlegend: true,
        },
  )
  const px = spec.poincare?.x ?? []
  const py = spec.poincare?.y ?? []
  if (px.length && py.length) {
    traces.push({
      type: 'scattergl',
      mode: 'markers',
      x: px,
      y: py,
      name: 'Poincaré crossings',
      marker: { color: '#ef4444', size: 6 },
      hovertemplate: '%{x:.5f}, %{y:.5f}<extra>Poincaré</extra>',
      showlegend: true,
    })
  }
  return {
    traces,
    layout,
    subtitle: `Trajectory tail with ${px.length} Poincaré crossing${px.length === 1 ? '' : 's'}.`,
  }
}

function buildSpectrum(spec: SpectrumPlotSpec, session: SessionPayload, theme: PlotThemeColors): PlotFigure {
  const runs = spec.runs ?? []
  const registry = createPaletteRegistry()
  const traces: Record<string, unknown>[] = []
  for (const [index, run] of runs.entries()) {
    const color = categoricalColor(run.paramValue ?? run.name ?? index, registry)
    const label = run.name ?? `Run ${index + 1}`
    traces.push(
      {
        type: 'scattergl',
        mode: 'lines',
        x: run.t ?? [],
        y: run.signal ?? [],
        name: label,
        line: { color, width: 1.4 },
        hovertemplate: `${label}<br>${spec.timeTitle ?? 't'}=%{x:.5g}<br>${spec.signalTitle ?? 'Signal'}=%{y:.5g}<extra>Time tail</extra>`,
        showlegend: true,
      },
      {
        type: 'scattergl',
        mode: 'lines',
        x: run.frequency ?? [],
        y: run.power ?? [],
        name: label,
        line: { color, width: 1.4, dash: 'dot' },
        hovertemplate: `${label}<br>${spec.spectrumTitle ?? 'Frequency'}=%{x:.5g}<br>${spec.powerTitle ?? 'Power'}=%{y:.5g}<extra>Spectrum</extra>`,
        showlegend: false,
        xaxis: 'x2',
        yaxis: 'y2',
      },
    )
  }
  const layout = baseLayout(spec, session, theme)
  layout.xaxis = {
    title: { text: spec.timeTitle ?? 'Time' },
    gridcolor: theme.grid,
    zeroline: false,
    domain: [0, 0.46],
  }
  layout.yaxis = {
    title: { text: spec.signalTitle ?? 'Signal' },
    gridcolor: theme.grid,
    zeroline: false,
  }
  layout.xaxis2 = {
    title: { text: spec.spectrumTitle ?? 'Frequency' },
    gridcolor: theme.grid,
    zeroline: false,
    domain: [0.54, 1],
  }
  layout.yaxis2 = {
    title: { text: spec.powerTitle ?? 'Power' },
    gridcolor: theme.grid,
    zeroline: false,
    anchor: 'x2',
  }
  return {
    traces,
    layout,
    subtitle: `${runs.length} spectrum run${runs.length === 1 ? '' : 's'} with paired time-tail and FFT views.`,
  }
}

export function buildPlotFigure(session: SessionPayload, theme: PlotThemeColors): PlotFigure | null {
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return null
  switch (spec.kind) {
    case 'overlay':
      return buildOverlay(spec, session, theme)
    case 'scatter':
      return buildScatter(spec, session, theme)
    case 'heatmap':
      return buildHeatmap(spec, session, theme)
    case 'phase_portrait':
      return buildPhasePortrait(spec, session, theme)
    case 'spectrum':
      return buildSpectrum(spec, session, theme)
    default:
      return null
  }
}
