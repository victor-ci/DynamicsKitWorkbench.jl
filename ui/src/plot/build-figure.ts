/** Build Plotly traces + layout from a session's plot payload, shaped by the
 * View-tab controls. The trace construction mirrors the legacy renderPlot:
 * color-by modes, layer/stability toggles, property switching against the
 * payload's availableProperties, NaN-coalesced branch groups per
 * (layer, branchId, phase, stability), and the discrete period heatmap
 * colorscale with the optional Lyapunov views. */
import type { SessionPayload } from '../api/types'
import type {
  AdaptiveHeatmapPlotSpec,
  HeatmapPlotSpec,
  OverlayPlotSpec,
  PhasePlotSpec,
  PlotSpec,
  ScatterPlotSpec,
  SnapshotPlotSpec,
  SpectrumPlotSpec,
} from './types'
import type { PlotControlsState, PlotLabelOverrides } from '../store/plot-controls'
import { branchIsVisible, type BranchViewState } from '../store/branch-view'
import { atlasOverlayShapes, atlasSeedPointTrace } from './atlas-overlays'
import { buildReachabilityFigure } from './reachability-figure'
import { buildToleranceFigure, resolveToleranceLayer } from './tolerance-figure'
import { buildRegimeBoundaryFigure } from './regime-boundary-figure'
import { buildAdaptiveHeatmapFigure } from './adaptive-heatmap-figure'
import { buildModeAlignmentFigure } from './mode-alignment-figure'
import {
  CLOUD_GREY,
  CLOUD_LOD_DEFAULT_TARGET,
  cloudMarkerSize,
  cloudViewportSample,
} from './cloud-lod'
import type { SelectionBoundsLike } from './selection-utils'
import { forEachSampledIndex } from './decimation'
import {
  branchColorPalette,
  categoricalColor,
  createPaletteRegistry,
  periodColor,
  periodHeatmapColor,
  type PaletteRegistry,
} from './color-utils'
import { resolveHeatmapView, robustSymmetricLyapunovRange, sampleHeatmapGridForContours } from './heatmap-utils'
import { computeBackendTelemetryNote, humanizeLyapunovMethod, lyapunovFieldProvenanceNote } from '../schema/compute-backend'
import {
  buildPeriodLabelPlacements,
  defaultPeriodLabelOffsetAt,
  farthestSamePeriodAnchor,
  nearestSamePeriodAnchor,
  type PeriodLabelCandidate,
} from './period-label-utils'
import { plotPropertyLabel } from './plot-property-utils'
import {
  borderCollisionPresentation,
  normalFormPresentation,
  normalizeSpecialPointTypeKey,
  specialPointDisplayLabel,
  specialPointStyle,
} from './special-points'
import {
  codim2IsUnavailable,
  codim2LocusLabel,
  codim2MarkerStyle,
  codim2SpecialPointLabel,
  codim2StatusLabel,
  codim2TestValueLine,
} from './codim2-special-points'
import type { Codim2SpecialPointSpec } from './types'
import { traceNumericArray } from './trace-data'

export interface PlotThemeColors {
  font: string
  grid: string
  muted: string
  accent?: string
  critical?: string
  /** Hover-label surface/border; omitted (exports) falls back to grid tones. */
  surface?: string
  border?: string
}

/** Plotly's default face is "Open Sans, verdana" — visibly different from the
 * app. Every figure text element uses the app's stack instead. */
export const PLOT_FONT_FAMILY = "system-ui, -apple-system, 'Segoe UI', sans-serif"

export interface PlotFigure {
  traces: Record<string, unknown>[]
  layout: Record<string, unknown>
  /** Descriptive context for the plot toolbar (snapshot, view, coverage). */
  subtitle: string
  /** Point/cell counts and decimation notes for the bottom status strip. */
  telemetry: string
  /** Set when a viewport-LOD cloud rendered: sampled vs in-window counts. */
  cloudInfo?: { rendered: number; windowTotal: number } | null
  /** Per-period branch point sets backing the period-label annotations —
   * the drag handler snaps dragged anchors against these. */
  periodLabelCandidates?: PeriodLabelCandidate[] | null
}

const SERIES_CAP = 150_000

const STABLE_COLOR = '#60a5fa'

/** Fall back to a default when the chosen property isn't served by this
 * payload, so a stale View-tab choice never blanks the plot. */
function resolveProperty(requested: string, available: string[], fallback: string): string {
  if (requested && available.includes(requested)) return requested
  return fallback
}

function baseLayout(
  spec: PlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
) {
  const layout = spec.layout ?? {}
  return {
    margin: { l: 58, r: 18, t: 28, b: 46 },
    xaxis: {
      title: { text: layout.xTitle ?? 'x' },
      gridcolor: theme.grid,
      zeroline: false,
      type: controls.logX ? 'log' : undefined,
    },
    yaxis: {
      title: { text: layout.yTitle ?? 'y' },
      gridcolor: theme.grid,
      zeroline: false,
      type: controls.logY ? 'log' : undefined,
    },
    paper_bgcolor: 'rgba(0,0,0,0)',
    plot_bgcolor: 'rgba(0,0,0,0)',
    font: { color: theme.font, size: 12, family: PLOT_FONT_FAMILY },
    hovermode: 'closest',
    // Themed hover cards instead of Plotly's trace-colored defaults, so
    // tooltips read like the app's own surfaces.
    hoverlabel: {
      bgcolor: theme.surface ?? theme.grid,
      bordercolor: theme.border ?? theme.grid,
      font: { color: theme.font, family: PLOT_FONT_FAMILY, size: 12 },
    },
    showlegend: controls.showLegend,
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

export function periodHeatmapTicks(maxPeriod: number, zeroLabel = 'Unresolved / high-period') {
  const upperPeriod = Math.max(1, Math.floor(Number(maxPeriod) || 1))
  const values = Array.from({ length: upperPeriod + 1 }, (_, period) => period)
  return {
    tickvals: values,
    ticktext: values.map((period) => (period === 0 ? zeroLabel : `Period ${period}`)),
  }
}

function escapePlotlyText(value: unknown): string {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
}

export function specialPointTraces(
  snapshot: SnapshotPlotSpec | null | undefined,
  xKey: string,
  yKey: string,
  mutedColor: string,
) {
  const points = snapshot?.specialPoints ?? []
  if (!points.length) return []
  const groups = new Map<
    string,
    {
      x: number[]
      y: number[]
      periods: number[]
      hover: string[]
      label: string
      symbol: string
      color: string
      lineColor: string
    }
  >()
  for (const sp of points) {
    const x = Number(sp[xKey])
    const y = Number(sp[yKey])
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue
    const type = String(sp.type ?? '')
    const typeKey = normalizeSpecialPointTypeKey(type)
    const period = Number(sp.period) || 0
    let label: string
    let symbol: string
    let color: string
    let lineColor: string
    let hover: string
    if (typeKey === 'bcb') {
      // BCB markers are distinct: filled hexagram + scenario color when ok,
      // open + muted when a non-ok status is reported (never a fabricated
      // scenario). Hover reports the honest classifier fields only.
      const bcb = borderCollisionPresentation(sp)
      label = escapePlotlyText(bcb.label)
      symbol = bcb.ok ? bcb.symbol : `${bcb.symbol}-open`
      color = bcb.ok ? bcb.color : mutedColor
      lineColor = bcb.ok ? '#0b1220' : mutedColor
      const event = escapePlotlyText(
        typeof sp.event === 'string' && sp.event ? sp.event : 'border',
      )
      const companion = bcb.companion ? '<br>companion cycle present' : ''
      const inference = bcb.inference ? `<br>${escapePlotlyText(bcb.inference)}` : ''
      const parameter = Number(sp.param)
      const parameterText = sp.parameterLocated === false
        ? 'parameter unavailable'
        : Number.isFinite(parameter)
        ? `parameter=${parameter.toFixed(6)}`
        : `${x.toFixed(5)}, ${y.toFixed(5)}`
      hover =
        `${escapePlotlyText(bcb.label)}<br>event ${event} · P${period}<br>${parameterText}` +
        `<br>${escapePlotlyText(bcb.scenarioLabel)} · status ${escapePlotlyText(bcb.statusLabel)}` +
        companion +
        inference
    } else {
      const style = specialPointStyle(type)
      label = specialPointDisplayLabel(type, sp.normalForm)
      symbol = style.symbol
      color = style.color
      lineColor = '#0b1220'
      const normalForm = normalFormPresentation(sp.normalForm)
      hover =
        `${escapePlotlyText(label)}<br>P${period} · ${x.toFixed(5)}, ${y.toFixed(5)}` +
        (normalForm ? `<br>${escapePlotlyText(normalForm.summary)}` : '')
    }
    const groupKey = `${typeKey}:${label}`
    let group = groups.get(groupKey)
    if (!group) {
      group = { x: [], y: [], periods: [], hover: [], label, symbol, color, lineColor }
      groups.set(groupKey, group)
    }
    group.x.push(x)
    group.y.push(y)
    group.periods.push(period)
    group.hover.push(hover)
  }
  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'markers',
    x: group.x,
    y: group.y,
    name: group.label,
    customdata: group.periods,
    text: group.hover,
    marker: {
      symbol: group.symbol,
      color: group.color,
      size: 9,
      line: { color: group.lineColor, width: 1 },
    },
    hovertemplate: '%{text}<extra></extra>',
    showlegend: true,
  }))
}

interface OverlayGroup {
  x: number[]
  y: number[]
  period: number
  stability: string
  branchId: string
  source: string
  generation: number
  layer: string
  name: string
  color: string
  opacity: number
  legendKey: string
  showLegend: boolean
}

function overlayTraceColor(
  trace: { period?: number; stability?: string; branchId?: string },
  colorBy: string,
  registry: PaletteRegistry,
  stabilityColors: { stable: string; unstable: string },
): { color: string; legendValue: string } {
  if (colorBy === 'stability') {
    const stability = trace.stability === 'unstable' ? 'unstable' : 'stable'
    return {
      color: stability === 'unstable' ? stabilityColors.unstable : stabilityColors.stable,
      legendValue: stability,
    }
  }
  if (colorBy === 'branchId') {
    const branchId = String(trace.branchId ?? 'branch')
    return {
      color: categoricalColor(branchId, registry),
      legendValue: `branch ${branchId.slice(0, 8)}`,
    }
  }
  const period = Number(trace.period) || 0
  return { color: periodColor(period), legendValue: `P${period}` }
}

/** Coalesce snapshot branch traces per (layer, branchId, phase, stability),
 * joining gap-separated segments with NaN — the legacy trace-count guard that
 * keeps refined atlas sessions responsive. */
const LAYER_SUFFIX: Record<string, string> = { current: '', preview: ' · preview', reference: ' · reference' }

function overlaySnapshotTraces(
  snapshot: SnapshotPlotSpec,
  layer: 'current' | 'preview' | 'reference',
  opacity: number,
  legendKeys: Set<string>,
  controls: PlotControlsState,
  xProp: string,
  yProp: string,
  registry: PaletteRegistry,
  branchView: BranchViewState,
  labelCandidates?: PeriodLabelCandidate[],
) {
  // The custom stability styling only applies while the encoding is active —
  // with any other color mode the fixed solid/longdashdot distinction stays.
  const stabilityStyled = controls.colorBy === 'stability'
  const stabilityColors = { stable: controls.stableLineColor, unstable: controls.unstableLineColor }
  // Source/generation live on the branch summaries, not the traces — the
  // filter looks them up per branch id (the legacy summary-map pattern).
  const branchAttrs = new Map<string, { source: string; generation: number }>()
  for (const branch of snapshot.branches ?? []) {
    branchAttrs.set(String(branch.id ?? ''), {
      source: String(branch.source ?? ''),
      generation: Number(branch.generation) || 0,
    })
  }
  const groups = new Map<string, OverlayGroup>()
  for (const trace of snapshot.traces ?? []) {
    const stability = trace.stability === 'unstable' ? 'unstable' : 'stable'
    if (stability === 'stable' && !controls.showStable) continue
    if (stability === 'unstable' && !controls.showUnstable) continue
    const branchId = String(trace.branchId ?? '')
    const attrs = branchAttrs.get(branchId)
    if (!branchIsVisible(branchView, branchId, Number(trace.period) || 0, attrs?.source, attrs?.generation)) continue
    const xValues = traceNumericArray(snapshot, trace, xProp)
    const yValues = traceNumericArray(snapshot, trace, yProp)
    if (!xValues.length || !yValues.length) continue
    const period = Number(trace.period) || 0
    const groupKey = `${layer}::${trace.branchId}::${trace.phase}::${stability}`
    const existing = groups.get(groupKey)
    if (existing) {
      existing.x.push(NaN)
      existing.y.push(NaN)
      existing.x.push(...xValues)
      existing.y.push(...yValues)
      continue
    }
    const { color, legendValue } = overlayTraceColor(trace, controls.colorBy, registry, stabilityColors)
    const name = `${legendValue}${controls.colorBy === 'period' && stability === 'unstable' ? ' (unstable)' : ''}${LAYER_SUFFIX[layer] ?? ''}`
    const legendKey = `${layer}:${legendValue}:${controls.colorBy === 'period' ? stability : ''}`
    const showLegend = !legendKeys.has(legendKey)
    if (showLegend) legendKeys.add(legendKey)
    groups.set(groupKey, {
      x: Array.from(xValues),
      y: Array.from(yValues),
      period,
      stability,
      branchId,
      source: attrs?.source ?? '',
      generation: attrs?.generation ?? 0,
      layer,
      name,
      color,
      opacity,
      legendKey,
      showLegend,
    })
  }
  if (labelCandidates) {
    for (const group of groups.values()) {
      labelCandidates.push({ period: group.period, layer, x: group.x, y: group.y, opacity: group.opacity })
    }
  }
  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'lines+markers',
    x: group.x,
    y: group.y,
    // Per-branch metadata riding on the trace for the CSV export's
    // property columns (legacy per-point rows fidelity).
    _period: group.period,
    _stability: group.stability,
    _branchId: group.branchId,
    _source: group.source,
    _generation: group.generation,
    _layer: group.layer,
    name: group.name,
    line: {
      color: group.color,
      width:
        controls.lineWidth +
        (group.stability === 'unstable' ? 0.4 : 0) +
        // Branch-table hover highlight (legacy bumped the hovered branch).
        (branchView.hoveredBranchId === group.branchId ? 1.4 : 0),
      // Thicker dash pattern keeps unstable branches legible across the wide
      // point spacing of smooth continuations (legacy longdashdot choice).
      dash: stabilityStyled
        ? group.stability === 'unstable'
          ? controls.unstableLineStyle
          : controls.stableLineStyle
        : group.stability === 'unstable'
          ? 'longdashdot'
          : 'solid',
    },
    marker: { color: group.color, size: controls.pointSize, opacity: group.opacity },
    opacity: group.opacity,
    legendgroup: group.legendKey,
    showlegend: group.showLegend,
    hovertemplate: `${group.name}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
  }))
}

/** Properties a payload can drive the X/Y selects with. */
export function plotAvailableProperties(session: SessionPayload): string[] {
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return []
  if (spec.kind === 'overlay') {
    const props = (spec.currentSnapshot?.availableProperties as string[] | undefined) ?? []
    return props.length ? props : ['param', 'x1']
  }
  if (spec.kind === 'scatter') {
    return ((spec as ScatterPlotSpec).availableProperties as string[] | undefined) ?? []
  }
  if (spec.kind === 'phase_portrait') {
    const labels = (spec as PhasePlotSpec).stateLabels ?? []
    return labels.length >= 3 ? [] : ['t', ...labels]
  }
  return []
}

function buildOverlay(
  spec: OverlayPlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
  branchView: BranchViewState,
  options: FigureBuildOptions,
): PlotFigure {
  const traces: Record<string, unknown>[] = []
  const notes: string[] = []
  let cloudInfo: PlotFigure['cloudInfo'] = null
  const available = plotAvailableProperties(session)
  const xProp = resolveProperty(controls.xProperty, available, 'param')
  const yProp = resolveProperty(controls.yProperty, available, 'x1')
  const registry = createPaletteRegistry()
  // P-labels only make sense when the legend is NOT already saying "P1/P2…" —
  // i.e. any color mode except period (Victor's alternate-to-legend model).
  const wantPeriodLabels = controls.showPeriodLabels && controls.colorBy !== 'period'
  const labelCandidates: PeriodLabelCandidate[] | undefined = wantPeriodLabels ? [] : undefined

  if (controls.showBruteForce) {
    const pointData = spec.bruteForce?.pointData ?? {}
    const cloudX = Array.isArray(pointData[xProp])
      ? (pointData[xProp] as number[])
      : (spec.bruteForce?.x ?? [])
    const cloudY = Array.isArray(pointData[yProp])
      ? (pointData[yProp] as number[])
      : (spec.bruteForce?.y ?? [])
    if (cloudX.length && cloudY.length) {
      const periods = Array.isArray(pointData.period) ? (pointData.period as number[]) : null
      // Color the cloud by per-point period when the branches are also
      // period-colored, so the encoding matches; chaotic points stay grey.
      const colorByPeriod = controls.colorBy === 'period' && !!periods
      let cloudTrace: Record<string, unknown>
      if (options.cloudCap !== undefined) {
        // Export mode: deterministic stride cap over the full cloud.
        const cloud = sampleXY(cloudX, cloudY, options.cloudCap, periods)
        const colors = colorByPeriod && cloud.extra
          ? cloud.extra.map((p) => (Number(p) >= 1 ? periodColor(p) : CLOUD_GREY))
          : CLOUD_GREY
        cloudTrace = {
          x: cloud.x,
          y: cloud.y,
          marker: { color: colors, size: cloudMarkerSize(cloud.x.length, controls.pointSize), opacity: controls.bruteForceOpacity },
          customdata: colorByPeriod && cloud.extra ? cloud.extra : undefined,
        }
        if (cloud.x.length < cloud.total) {
          notes.push(`cloud ${cloud.x.length.toLocaleString()}/${cloud.total.toLocaleString()} pts`)
        }
        cloudInfo = null
      } else {
        // Interactive mode: viewport LOD — sample inside the current axis
        // window so zooming reveals full detail where you look.
        const sample = cloudViewportSample(
          { xFull: cloudX, yFull: cloudY, periodFull: periods, colorByPeriod, baseOpacity: controls.bruteForceOpacity },
          options.view?.x ?? null,
          options.view?.y ?? null,
          options.cloudTarget ?? CLOUD_LOD_DEFAULT_TARGET,
        )
        cloudInfo = { rendered: sample.count, windowTotal: sample.windowTotal }
        cloudTrace = {
          x: sample.x,
          y: sample.y,
          marker: {
            color: colorByPeriod ? sample.color : CLOUD_GREY,
            size: cloudMarkerSize(sample.count, controls.pointSize),
            opacity: controls.bruteForceOpacity,
          },
          customdata: colorByPeriod ? sample.periods : undefined,
        }
      }
      traces.push({
        type: 'scattergl',
        mode: 'markers',
        name: 'Brute force',
        _bruteForceCloud: true,
        hovertemplate: colorByPeriod
          ? '%{x:.5f}, %{y:.5f}<br>P%{customdata}<extra>Brute force</extra>'
          : '%{x:.5f}, %{y:.5f}<extra>Brute force</extra>',
        showlegend: true,
        ...cloudTrace,
      })
    }
  }

  const showPreview = !!spec.previewSnapshot && controls.showPreview
  const legendKeys = new Set<string>()
  if (options.referenceSnapshot) {
    traces.push(
      ...overlaySnapshotTraces(options.referenceSnapshot, 'reference', 0.42, legendKeys, controls, xProp, yProp, registry, branchView, labelCandidates),
    )
  }
  if (spec.currentSnapshot && controls.showCurrent) {
    traces.push(
      ...overlaySnapshotTraces(
        spec.currentSnapshot,
        'current',
        showPreview ? 0.35 : 0.96,
        legendKeys,
        controls,
        xProp,
        yProp,
        registry,
        branchView,
        labelCandidates,
      ),
    )
  }
  if (spec.previewSnapshot && controls.showPreview) {
    traces.push(
      ...overlaySnapshotTraces(spec.previewSnapshot, 'preview', 0.96, legendKeys, controls, xProp, yProp, registry, branchView, labelCandidates),
    )
  }
  if (controls.showCurrent && controls.showSpecialPoints) {
    traces.push(...specialPointTraces(spec.currentSnapshot, xProp, yProp, theme.muted))
  }

  const layout = baseLayout(spec, session, theme, controls)
  // Atlas decorations are (param, x1) geometry — they only line up on the
  // default bifurcation axes (the legacy mode === 'bifurcation' gate).
  if (spec.atlas && xProp === 'param') {
    const shapes = atlasOverlayShapes(spec.atlas, controls)
    if (shapes.length) layout.shapes = shapes
    if (controls.showAtlasSeedPoints && yProp === 'x1') {
      const seedTrace = atlasSeedPointTrace(spec.atlas, controls.pointSize)
      if (seedTrace) traces.push(seedTrace)
    }
  }

  if (labelCandidates?.length) {
    // Saved anchors re-snap to the nearest same-period point at build time, so
    // a stale anchor (restored session, pruned branch) can never float off.
    const placements = buildPeriodLabelPlacements(labelCandidates, controls.periodLabelOffsets).map(
      (placement) => {
        const saved = controls.periodLabelAnchors[placement.key]
        const snapped = saved ? nearestSamePeriodAnchor(labelCandidates, placement.period, saved) : null
        return snapped ? { ...placement, x: snapped.x, y: snapped.y } : placement
      },
    )
    // Extra same-period labels (coexisting branch groups): a saved anchor
    // re-snaps like the base labels; a fresh one starts at the same-period
    // point farthest from the labels already placed for that period.
    for (const extra of controls.periodLabelExtras) {
      const key = `${extra.period}#${extra.id}`
      const saved = controls.periodLabelAnchors[key]
      const anchor = saved
        ? nearestSamePeriodAnchor(labelCandidates, extra.period, saved)
        : farthestSamePeriodAnchor(
            labelCandidates,
            extra.period,
            placements.filter((p) => p.period === extra.period).map((p) => ({ x: p.x, y: p.y })),
          )
      if (!anchor) continue
      const offset = controls.periodLabelOffsets[key] ?? defaultPeriodLabelOffsetAt(placements.length)
      placements.push({ period: extra.period, key, x: anchor.x, y: anchor.y, ax: offset.ax, ay: offset.ay })
    }
    if (placements.length) {
      layout.annotations = placements.map((placement) => ({
        _periodLabelKey: placement.key,
        x: placement.x,
        y: placement.y,
        xref: 'x',
        yref: 'y',
        text: controls.periodLabelTexts[placement.key] ?? `P${placement.period}`,
        showarrow: true,
        ax: placement.ax,
        ay: placement.ay,
        axref: 'pixel',
        ayref: 'pixel',
        arrowhead: 2,
        arrowsize: 1,
        arrowwidth: 1.4,
        arrowcolor: theme.muted,
        bgcolor: 'rgba(127, 127, 127, 0.12)',
        bordercolor: theme.muted,
        borderwidth: 1,
        borderpad: 4,
        font: { color: theme.font, size: 11 },
        captureevents: true,
      }))
    }
  }

  let subtitle = showPreview
    ? `Previewing refined snapshot: ${spec.previewSnapshot?.label ?? ''}`
    : `Current snapshot: ${spec.currentSnapshot?.label ?? 'none'}`
  if (spec.atlas) {
    const coverage = spec.atlas.coverageSummary ?? {}
    subtitle += ` · Atlas windows ${coverage.windowCount ?? spec.atlas.windows?.length ?? 0}, gaps ${spec.atlas.gaps?.length ?? 0}`
  }
  const telemetry = notes.length ? `decimated ${notes.join(', ')}` : ''

  if (xProp !== 'param') (layout.xaxis as Record<string, unknown>).title = { text: plotPropertyLabel(xProp) }
  if (yProp !== 'x1') (layout.yaxis as Record<string, unknown>).title = { text: plotPropertyLabel(yProp) }
  return { traces, layout, subtitle, telemetry, cloudInfo, periodLabelCandidates: labelCandidates ?? null }
}

function buildScatter(
  spec: ScatterPlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
  options: FigureBuildOptions,
  branchView: BranchViewState,
): PlotFigure {
  const traces: Record<string, unknown>[] = []
  const notes: string[] = []
  const available = plotAvailableProperties(session)
  const pointData = spec.pointData ?? {}
  const layout = baseLayout(spec, session, theme, controls)

  // The plain brute-force diagram is one dense cloud: manage it under the
  // same viewport LOD as the atlas overlay (legacy single-group fast path).
  if (
    session.analysisType === 'brute_force' &&
    options.cloudCap === undefined &&
    !controls.xProperty &&
    !controls.yProperty &&
    (spec.series ?? []).length === 1
  ) {
    const series = (spec.series ?? [])[0]
    const xFull = series.x ?? []
    const yFull = series.y ?? []
    if (xFull.length && yFull.length) {
      const sample = cloudViewportSample(
        { xFull, yFull, periodFull: null, colorByPeriod: false, baseOpacity: controls.bruteForceOpacity },
        options.view?.x ?? null,
        options.view?.y ?? null,
        options.cloudTarget ?? CLOUD_LOD_DEFAULT_TARGET,
      )
      traces.push({
        type: 'scattergl',
        mode: 'markers',
        name: series.name ?? 'Brute force',
        _bruteForceCloud: true,
        x: sample.x,
        y: sample.y,
        marker: {
            color:
              series.markerColor ??
              (series.markerRole === 'accent'
                ? (theme.accent ?? theme.font)
                : series.markerRole === 'critical'
                  ? (theme.critical ?? theme.muted)
                  : STABLE_COLOR),
          size: cloudMarkerSize(sample.count, controls.pointSize),
          opacity: controls.bruteForceOpacity + 0.2,
        },
        hovertemplate: '%{x:.5f}, %{y:.5f}<extra></extra>',
        showlegend: true,
      })
      if (options.referenceSnapshot) {
        traces.push(
          ...overlaySnapshotTraces(
            options.referenceSnapshot,
            'reference',
            0.42,
            new Set<string>(),
            controls,
            'param',
            'x1',
            createPaletteRegistry(),
            branchView,
          ),
        )
      }
      return {
        traces,
        layout,
        subtitle: `${series.name ?? 'Brute force'} sweep`,
        telemetry: '',
        cloudInfo: { rendered: sample.count, windowTotal: sample.windowTotal },
      }
    }
  }

  // Property overrides rebuild from pointData (the legacy scatter path);
  // otherwise the server's pre-shaped series render as-is.
  const xOverride = resolveProperty(controls.xProperty, available, '')
  const yOverride = resolveProperty(controls.yProperty, available, '')
  if ((xOverride || yOverride) && Object.keys(pointData).length) {
    const xProp = xOverride || available[0] || 'param'
    const yProp = yOverride || available[1] || available[0] || 'param'
    const xValues = Array.isArray(pointData[xProp]) ? (pointData[xProp] as number[]) : []
    const yValues = Array.isArray(pointData[yProp]) ? (pointData[yProp] as number[]) : []
    const sampled = sampleXY(xValues, yValues, SERIES_CAP)
    const dense = sampled.total > 5_000
    traces.push({
      type: 'scattergl',
      mode: 'markers',
      x: sampled.x,
      y: sampled.y,
      name: `${plotPropertyLabel(yProp)} vs ${plotPropertyLabel(xProp)}`,
      marker: { color: dense ? CLOUD_GREY : STABLE_COLOR, size: dense ? 2.4 : controls.pointSize + 1.8, opacity: dense ? 0.55 : 0.9 },
      hovertemplate: '%{x:.5f}, %{y:.5f}<extra></extra>',
      showlegend: true,
    })
    ;(layout.xaxis as Record<string, unknown>).title = { text: plotPropertyLabel(xProp) }
    ;(layout.yaxis as Record<string, unknown>).title = { text: plotPropertyLabel(yProp) }
    const subtitle = `${plotPropertyLabel(yProp)} vs ${plotPropertyLabel(xProp)}`
    const telemetry =
      sampled.x.length < sampled.total
        ? `${sampled.total.toLocaleString()} pts · ${sampled.x.length.toLocaleString()} rendered`
        : `${sampled.total.toLocaleString()} pts`
    return { traces, layout, subtitle, telemetry }
  }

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
        color:
          series.markerColor ??
          (series.markerRole === 'accent'
            ? (theme.accent ?? theme.font)
            : series.markerRole === 'critical'
              ? (theme.critical ?? theme.muted)
              : dense
                ? CLOUD_GREY
                : periodColor(index + 1)),
        size: dense ? 2.4 : controls.pointSize + 1.8,
        opacity: dense ? 0.55 : 0.9,
      },
      hovertemplate: `${series.name ?? ''}<br>%{x:.5f}, %{y:.5f}<extra></extra>`,
      showlegend: true,
    })
  }
  const subtitle = `${(spec.series ?? []).length} series`
  let telemetry = `${totalPoints.toLocaleString()} pts`
  if (notes.length) telemetry += ` · decimated ${notes.join(', ')}`
  const methodLabel = session.analysisType === 'lyapunov_diagram' ? humanizeLyapunovMethod(spec.lyapunovMethod) : null
  if (methodLabel) telemetry += ` · ${methodLabel}`
  return { traces, layout, subtitle, telemetry }
}

/** The Lyapunov color range under the View tab's range mode: robust — a p98
 * clamp of |λ| so outlier cells can't wash out the zero crossing (the new
 * default); full — nulls, which resolveHeatmapView turns into ±|λ|max (the
 * legacy default); custom — the user's explicit bounds. */
export function lyapunovDisplayFromControls(
  spec: Pick<HeatmapPlotSpec, 'lyapunovLayer'>,
  controls: Pick<
    PlotControlsState,
    'lyapunovRangeMode' | 'lyapunovColorMin' | 'lyapunovColorMax' | 'lyapunovMaskXBelow'
  >,
): { colorMin: number | null; colorMax: number | null; maskXBelow: number | null } {
  let colorMin: number | null = null
  let colorMax: number | null = null
  if (controls.lyapunovRangeMode === 'custom') {
    colorMin = controls.lyapunovColorMin
    colorMax = controls.lyapunovColorMax
  } else if (controls.lyapunovRangeMode === 'robust' && spec.lyapunovLayer) {
    const robust = robustSymmetricLyapunovRange(spec.lyapunovLayer.z)
    if (robust) {
      colorMin = robust.colorMin
      colorMax = robust.colorMax
    }
  }
  return { colorMin, colorMax, maskXBelow: controls.lyapunovMaskXBelow }
}

function categoricalColorscale(colors: string[]): [number, string][] {
  if (colors.length <= 1) return [[0, colors[0] ?? '#64748b'], [1, colors[0] ?? '#64748b']]
  const stops: [number, string][] = []
  for (let index = 0; index < colors.length; index += 1) {
    const lower = index / colors.length
    const upper = (index + 1) / colors.length
    stops.push([lower, colors[index]], [upper, colors[index]])
  }
  return stops
}

function completeCategoricalColors(labels: string[], colors: string[]): string[] {
  return labels.map((_, index) => {
    const configured = colors[index]?.trim()
    return configured || branchColorPalette[index % branchColorPalette.length]
  })
}

function categoricalCellLabels(
  z: (number | null)[][],
  labels: string[],
  configured?: string[][],
): string[][] {
  const shapeMatches =
    configured?.length === z.length &&
    configured.every((row, index) => row.length === z[index].length)
  if (configured && shapeMatches) return configured
  return z.map((row) =>
    row.map((value) => {
      if (typeof value === 'number' && Number.isInteger(value) && labels[value] != null) {
        return labels[value]
      }
      return value == null ? 'Unresolved' : String(value)
    }),
  )
}

/** Build Plotly marker traces for codim-2 organising points overlaid on a
 * heatmap.  Points are grouped by (kind, available/unavailable) so each group
 * gets a single legend entry.  Unavailable points render open/muted.
 * @param points      The codim2SpecialPoints array from the plot payload.
 * @param xAxisLabel  Human label for the primary-param axis (hover copy).
 * @param yAxisLabel  Human label for the secondary-param axis (hover copy).
 * @param accentColor Theme accent token for available markers.
 * @param mutedColor  Theme muted token for unavailable markers.
 * @param outlineColor Theme surface/grid token for marker outlines.
 */
export function codim2SpecialPointMarkerTraces(
  points: Codim2SpecialPointSpec[] | undefined,
  xAxisLabel: string,
  yAxisLabel: string,
  accentColor: string,
  mutedColor: string,
  outlineColor: string,
): Record<string, unknown>[] {
  if (!points || points.length === 0) return []

  const groups = new Map<
    string,
    {
      x: number[]
      y: number[]
      hover: string[]
      label: string
      symbol: string
      color: string
      lineColor: string
    }
  >()

  for (const pt of points) {
    const x = Number(pt.primaryParam)
    const y = Number(pt.secondaryParam)
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue

    const unavailable = codim2IsUnavailable(pt)
    const kindLabel = codim2SpecialPointLabel(pt.kind)
    const locusLabel = codim2LocusLabel(pt.locusKind)
    const statusLabel = codim2StatusLabel(pt.status)
    const period = Number(pt.period) || 1
    const style = codim2MarkerStyle(pt.kind)

    // Unavailable points are open/muted; available points use the theme accent.
    const symbol = unavailable ? `${style.symbol}-open` : style.symbol
    const color = unavailable ? mutedColor : accentColor
    const lineColor = unavailable ? mutedColor : outlineColor
    const groupLabel = unavailable ? `${kindLabel} (unavailable)` : kindLabel

    const hover =
      `${escapePlotlyText(kindLabel)} · ${escapePlotlyText(locusLabel)}<br>` +
      `P${period}<br>` +
      `${escapePlotlyText(xAxisLabel)}=${x.toFixed(6)}<br>` +
      `${escapePlotlyText(yAxisLabel)}=${y.toFixed(6)}<br>` +
      `Status: ${escapePlotlyText(statusLabel)}` +
      codim2TestValueLine(pt.testValue)

    const groupKey = `${String(pt.kind ?? '')}:${unavailable ? 'unavail' : 'avail'}`
    let group = groups.get(groupKey)
    if (!group) {
      group = { x: [], y: [], hover: [], label: groupLabel, symbol, color, lineColor }
      groups.set(groupKey, group)
    }
    group.x.push(x)
    group.y.push(y)
    group.hover.push(hover)
  }

  return Array.from(groups.values()).map((group) => ({
    type: 'scattergl',
    mode: 'markers',
    x: group.x,
    y: group.y,
    name: group.label,
    text: group.hover,
    marker: {
      symbol: group.symbol,
      color: group.color,
      size: 10,
      line: { color: group.lineColor, width: 1.2 },
    },
    hovertemplate: '%{text}<extra></extra>',
    showlegend: true,
  }))
}

function buildCategoricalHeatmap(
  spec: HeatmapPlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
): PlotFigure {
  const labels = spec.categoricalLabels ?? []
  const colors = completeCategoricalColors(labels, spec.categoricalColors ?? [])
  const z = spec.z ?? []
  const cellLabels = categoricalCellLabels(z, labels, spec.cellLabels)
  const rows = spec.z?.length ?? 0
  const cols = spec.z?.[0]?.length ?? 0
  const traces: Record<string, unknown>[] = [
    {
      type: 'heatmap',
      zsmooth: false,
      x: spec.x,
      y: spec.y,
      z,
      text: cellLabels,
      zmin: -0.5,
      zmax: Math.max(0.5, labels.length - 0.5),
      colorscale: categoricalColorscale(colors),
      colorbar: {
        title: { text: spec.colorbarTitle ?? '' },
        tickvals: labels.map((_, index) => index),
        ticktext: labels,
        tickfont: { color: theme.font },
      },
      hovertemplate: '%{x:.5g}, %{y:.5g}<br>%{text}<extra></extra>',
    },
  ]
  return {
    traces,
    layout: baseLayout(spec, session, theme, controls),
    subtitle: 'Final per-seed certificate classifications',
    telemetry: `${cols}×${rows} grid · ${(cols * rows).toLocaleString()} classified seeds`,
  }
}

function buildHeatmap(
  spec: HeatmapPlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
): PlotFigure {
  if ((spec.categoricalLabels?.length ?? 0) > 0) {
    return buildCategoricalHeatmap(spec, session, theme, controls)
  }
  // The Lyapunov field's z IS the exponent grid, so 'auto' resolves to the
  // diverging Lyapunov view there; other heatmaps default to the period view.
  const requestedView =
    controls.heatmapView === 'auto'
      ? session.analysisType === 'lyapunov_field'
        ? 'lyapunov'
        : 'period'
      : controls.heatmapView
  const view = resolveHeatmapView(
    {
      x: spec.x,
      z: spec.z ?? [],
      maxPeriod: spec.maxPeriod,
      lyapunovLayer: spec.lyapunovLayer ?? null,
      lyapunovDisplay: lyapunovDisplayFromControls(spec, controls),
    },
    requestedView,
  )
  const tickConfig = view.tickMode === 'lyapunov'
    ? {}
    : periodHeatmapTicks(view.maxPeriod, spec.zeroLabel ?? 'Unresolved / high-period')
  const periodHoverText = view.isLyapunovView
    ? undefined
    : view.zValues.map((row) =>
        row.map((period) =>
          period === 0
            ? (spec.zeroLabel ?? 'Unresolved / high-period')
            : `Period ${period}`,
        ),
      )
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
      text: periodHoverText,
      colorbar: {
        title: { text: view.isLyapunovView ? (spec.lyapunovLayer?.colorbarTitle ?? spec.colorbarTitle ?? '') : (spec.colorbarTitle ?? '') },
        tickfont: { color: theme.font },
        ...tickConfig,
      },
      hovertemplate: view.isLyapunovView
        ? view.hoverTemplate
        : '%{x:.5f}, %{y:.5f}<br>%{text}<extra></extra>',
    },
  ]
  if (view.showZeroContour && spec.lyapunovLayer) {
    // Contour tracing over huge grids is slow, so the zero-exponent contour
    // uses the evenly sampled grid (the legacy sampleHeatmapGridForContours cap).
    const grid = sampleHeatmapGridForContours(spec.x ?? [], spec.y ?? [], view.zValues)
    traces.push({
      type: 'contour',
      x: grid.x,
      y: grid.y,
      z: grid.z,
      contours: { start: 0, end: 0, size: 1, coloring: 'none' },
      line: { color: '#111827', width: 2.2 },
      hoverinfo: 'skip',
      showscale: false,
      name: spec.lyapunovLayer.zeroContourLabel ?? 'Zero exponent',
      showlegend: true,
    })
  }
  for (const [index, curve] of (spec.curveOverlays ?? []).entries()) {
    traces.push({
      type: 'scattergl',
      mode: 'lines',
      x: curve.x ?? [],
      y: curve.y ?? [],
      name: curve.name ?? `Curve ${index + 1}`,
      line: {
        color: curve.lineColor ?? periodColor(curve.period ?? index + 1),
        width: controls.lineWidth,
        dash: curve.lineDash ?? 'solid',
      },
      hovertemplate: `${curve.name ?? `Curve ${index + 1}`}<br>%{x:.5f}, %{y:.5f}<extra>${curve.bifurcationKind ?? 'Codim-2 curve'}</extra>`,
      showlegend: true,
    })
  }
  // Codim-2 organising-point markers are overlaid after curve lines so they
  // sit on top in the stacking order.  Axis titles feed the hover copy.
  const xLabel = String((spec.layout?.xTitle ?? spec.layout?.['xTitle'] ?? 'a') as string)
  const yLabel = String((spec.layout?.yTitle ?? spec.layout?.['yTitle'] ?? 'b') as string)
  const c2spPoints = spec.codim2SpecialPoints ?? []
  if (c2spPoints.length > 0) {
    traces.push(
      ...codim2SpecialPointMarkerTraces(
        c2spPoints,
        xLabel,
        yLabel,
        theme.accent ?? theme.font,
        theme.muted,
        theme.surface ?? theme.grid,
      ),
    )
  }
  const rows = spec.z?.length ?? 0
  const cols = spec.z?.[0]?.length ?? 0
  const subtitle = `${view.isLyapunovView ? 'Lyapunov view' : `periods up to ${view.maxPeriod}`}${view.showZeroContour ? ' · zero contour' : ''}${(spec.curveOverlays?.length ?? 0) > 0 ? ` · ${spec.curveOverlays!.length} traced curves` : ''}`
  let telemetry = `${cols}×${rows} grid · ${(cols * rows).toLocaleString()} cells`
  if (c2spPoints.length > 0) {
    telemetry += ` · ${c2spPoints.length} organising point${c2spPoints.length === 1 ? '' : 's'}`
  }
  if (view.isLyapunovView) {
    if (controls.lyapunovRangeMode !== 'full' && view.lyapunovColorMin !== null && view.lyapunovColorMax !== null) {
      const modeLabel = controls.lyapunovRangeMode === 'robust' ? 'robust' : 'custom'
      telemetry += ` · color ${modeLabel} [${view.lyapunovColorMin.toFixed(3)}, ${view.lyapunovColorMax.toFixed(3)}]`
    }
    if (controls.lyapunovMaskXBelow !== null) {
      telemetry += ` · masking x < ${controls.lyapunovMaskXBelow.toFixed(4)}`
    }
  }
  // Standalone lyapunov_field: carry estimator + normalization + GPU provenance together.
  // Non-lyapunov_field heatmaps (bifurcation_map, codim2_curves): only the backend note.
  const provenanceNote = spec.analysisType === 'lyapunov_field' && spec.lyapunovMethod && spec.normalization
    ? lyapunovFieldProvenanceNote(spec.lyapunovMethod, spec.normalization, spec.computeBackend)
    : computeBackendTelemetryNote(spec.computeBackend)
  if (provenanceNote) telemetry += ` · ${provenanceNote}`
  return { traces, layout: baseLayout(spec, session, theme, controls), subtitle, telemetry }
}

function buildPhasePortrait(
  spec: PhasePlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
): PlotFigure {
  const trajectory = spec.trajectory ?? {}
  const labels = spec.stateLabels ?? []
  const is3d = !!trajectory.z && trajectory.z.length > 0 && labels.length >= 3
  const traces: Record<string, unknown>[] = []
  const layout = baseLayout(spec, session, theme, controls)

  if (is3d) {
    const x = trajectory.x ?? []
    const y = trajectory.y ?? []
    const z = trajectory.z ?? []
    const t = trajectory.t ?? null
    const timeColorable = !!t && t.length === x.length && x.length > 1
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
        : { color: STABLE_COLOR, size: 2 },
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
      subtitle: `3D phase portrait over ${labels.slice(0, 3).join(', ')}`,
      telemetry: `${x.length.toLocaleString()} samples`,
    }
  }

  const pointData = spec.pointData ?? {}
  const available = plotAvailableProperties(session)
  const xKey = resolveProperty(controls.xProperty, available, labels[0] ?? 'x1')
  const yKey = resolveProperty(controls.yProperty, available, labels[1] ?? labels[0] ?? 'x1')
  const x = Array.isArray(pointData[xKey]) ? (pointData[xKey] as number[]) : (trajectory.x ?? [])
  const y = Array.isArray(pointData[yKey]) ? (pointData[yKey] as number[]) : (trajectory.y ?? [])
  const t = trajectory.t ?? null
  const timeColorable = !!t && t.length === x.length && x.length > 1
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
            size: controls.pointSize,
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
          line: { color: STABLE_COLOR, width: controls.lineWidth },
          hovertemplate: '%{x:.5f}, %{y:.5f}<extra>Trajectory</extra>',
          showlegend: true,
        },
  )
  // The Poincaré overlay only lines up with the default state-pair axes.
  const canShowPoincare = xKey === (labels[0] ?? 'x1') && yKey === (labels[1] ?? 'x2')
  const px = spec.poincare?.x ?? []
  const py = spec.poincare?.y ?? []
  if (canShowPoincare && px.length && py.length) {
    traces.push({
      type: 'scattergl',
      mode: 'markers',
      x: px,
      y: py,
      name: 'Poincaré crossings',
      marker: { color: '#ef4444', size: Math.max(5, controls.pointSize + 1.8) },
      hovertemplate: '%{x:.5f}, %{y:.5f}<extra>Poincaré</extra>',
      showlegend: true,
    })
  }
  ;(layout.xaxis as Record<string, unknown>).title = { text: plotPropertyLabel(xKey) }
  ;(layout.yaxis as Record<string, unknown>).title = { text: plotPropertyLabel(yKey) }
  return {
    traces,
    layout,
    subtitle: `Trajectory tail with ${canShowPoincare ? px.length : 0} Poincaré crossing${px.length === 1 ? '' : 's'}`,
    telemetry: `${x.length.toLocaleString()} samples`,
  }
}

function buildSpectrum(
  spec: SpectrumPlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
): PlotFigure {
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
  const layout = baseLayout(spec, session, theme, controls)
  // Log toggles apply to the FFT pane, where they matter (power spans decades).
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
    type: controls.logX ? 'log' : undefined,
  }
  layout.yaxis2 = {
    title: { text: spec.powerTitle ?? 'Power' },
    gridcolor: theme.grid,
    zeroline: false,
    anchor: 'x2',
    type: controls.logY ? 'log' : undefined,
  }
  return {
    traces,
    layout,
    subtitle: `${runs.length} spectrum run${runs.length === 1 ? '' : 's'} · paired time-tail and FFT views`,
    telemetry: '',
  }
}

export interface FigureBuildOptions {
  /** Staged refinement selection to draw as a dashed region. */
  selection?: SelectionBoundsLike | null
  /** Switch the drag interaction to box select while staging. */
  selectDrag?: boolean
  /** Export mode: stride-cap the cloud instead of viewport sampling
   * (SVG thins to 80k; raster exports keep every point). */
  cloudCap?: number
  /** Current axis window for viewport-LOD cloud sampling (null axes = full extent). */
  view?: { x: [number, number] | null; y: [number, number] | null }
  /** Detail target for the viewport-LOD cloud. */
  cloudTarget?: number
  /** Saved-session snapshot rendered behind the plot at low opacity. */
  referenceSnapshot?: SnapshotPlotSpec | null
  /** Staged 2D-map slice drawn as a dashed guide line on heatmaps. */
  sliceLine?: { orientation: 'sweepA' | 'sweepB'; value: number } | null
}

/** Apply the session's title/axis-label text onto a built layout. Overrides
 * written for a different session are ignored (stale text can never leak
 * onto another run). The on-plot title is not drawn interactively — the
 * toolbar and export modal consume `overrides.title` — so only axis text
 * lands here. Mutates the freshly built layout in place. */
export function applyLabelOverrides(
  layout: Record<string, unknown>,
  overrides: PlotLabelOverrides | null,
  sessionId: string,
): void {
  if (!overrides || overrides.sessionId !== sessionId) return
  const setTitle = (axis: unknown, text: string | undefined) => {
    if (!text || !axis || typeof axis !== 'object') return
    ;(axis as Record<string, unknown>).title = { text }
  }
  const scene = layout.scene as Record<string, unknown> | undefined
  if (scene) {
    setTitle(scene.xaxis, overrides.xTitle)
    setTitle(scene.yaxis, overrides.yTitle)
    setTitle(scene.zaxis, overrides.zTitle)
  } else {
    setTitle(layout.xaxis, overrides.xTitle)
    setTitle(layout.yaxis, overrides.yTitle)
  }
  setTitle(layout.xaxis2, overrides.x2Title)
  setTitle(layout.yaxis2, overrides.y2Title)
}

/** Dashed rectangle marking the staged refinement selection. Unbounded y
 * (range mode) pins the rectangle to the full plot height via paper refs. */
function selectionShape(selection: SelectionBoundsLike) {
  const boundedY = Number.isFinite(selection.yMin) && Number.isFinite(selection.yMax)
  return {
    type: 'rect',
    xref: 'x',
    x0: selection.xMin,
    x1: selection.xMax,
    yref: boundedY ? 'y' : 'paper',
    y0: boundedY ? selection.yMin : 0,
    y1: boundedY ? selection.yMax : 1,
    line: { color: '#e8a33c', width: 1.4, dash: 'dot' },
    fillcolor: 'rgba(232, 163, 60, 0.07)',
  }
}

function sliceLineShape(sliceLine: { orientation: 'sweepA' | 'sweepB'; value: number }) {
  // sweepA holds B fixed -> horizontal guide at y = value; sweepB -> vertical.
  const horizontal = sliceLine.orientation === 'sweepA'
  return {
    type: 'line',
    xref: horizontal ? 'paper' : 'x',
    yref: horizontal ? 'y' : 'paper',
    x0: horizontal ? 0 : sliceLine.value,
    x1: horizontal ? 1 : sliceLine.value,
    y0: horizontal ? sliceLine.value : 0,
    y1: horizontal ? sliceLine.value : 1,
    line: { color: '#e8a33c', width: 1.8, dash: 'dash' },
  }
}

function _adaptiveHeatmapSubtitle(spec: AdaptiveHeatmapPlotSpec): string {
  const sysName = spec.layout?.title ?? ''
  return sysName ? `Adaptive operating map — ${sysName}` : 'Adaptive operating map'
}

export function adaptiveHeatmapTelemetry(spec: AdaptiveHeatmapPlotSpec): string {
  const s = spec.summary
  const lod = spec.raster?.lodMeta
  if (!s && !lod) return ''
  const parts: string[] = []
  if (s?.budgetUsed != null && s.totalBudget != null) parts.push(`${s.budgetUsed}/${s.totalBudget} evals`)
  if (s?.coarseEvals != null) parts.push(`${s.coarseEvals} coarse`)
  if (s?.refinementEvals != null) parts.push(`${s.refinementEvals} refined`)
  if (lod?.rasterW != null && lod.rasterH != null) parts.push(`${lod.rasterW}×${lod.rasterH} raster`)
  if (lod?.originalLeafCount != null) parts.push(`${lod.originalLeafCount} leaves`)
  if (s?.boundarySegments != null) parts.push(`${s.boundarySegments} boundaries`)
  const depthReached = s?.maxDepthReached ?? lod?.maxDepthReached
  const depthAllowed = s?.maxDepthAllowed ?? lod?.maxDepthAllowed
  if (depthReached != null) parts.push(`depth ${depthReached}${depthAllowed != null ? `/${depthAllowed}` : ''}`)
  if (spec.computeBackend && spec.computeBackend !== 'cpu') parts.push(spec.computeBackend)
  if (s?.budgetExhausted) parts.push('⚠ budget exhausted')
  if ((s?.uninspectedCells ?? 0) > 0) parts.push(`${s?.uninspectedCells} uninspected`)
  if (lod?.aggregated) parts.push('aggregated')
  return parts.join('  ·  ')
}

export function buildPlotFigure(
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
  branchView: BranchViewState,
  options?: FigureBuildOptions,
): PlotFigure | null {
  const spec = session.plot as PlotSpec | undefined
  if (!spec || typeof spec !== 'object' || !('kind' in spec)) return null
  const figure = buildFigureForKind(spec, session, theme, controls, branchView, options ?? {})
  if (!figure) return null
  applyLabelOverrides(figure.layout, controls.labelOverrides, session.id)
  if (spec.kind === 'overlay' && options?.selection) {
    const existing = Array.isArray(figure.layout.shapes) ? figure.layout.shapes : []
    figure.layout.shapes = [...existing, selectionShape(options.selection)]
  }
  if (spec.kind === 'overlay' && options?.selectDrag) {
    figure.layout.dragmode = 'select'
  }
  if ((spec.kind === 'heatmap' || spec.kind === 'adaptiveHeatmap') && options?.sliceLine) {
    const existing = Array.isArray(figure.layout.shapes) ? figure.layout.shapes : []
    figure.layout.shapes = [...existing, sliceLineShape(options.sliceLine)]
  }
  return figure
}

function buildFigureForKind(
  spec: PlotSpec,
  session: SessionPayload,
  theme: PlotThemeColors,
  controls: PlotControlsState,
  branchView: BranchViewState,
  options: FigureBuildOptions,
): PlotFigure | null {
  switch (spec.kind) {
    case 'overlay':
      return buildOverlay(spec, session, theme, controls, branchView, options)
    case 'scatter':
      return buildScatter(spec, session, theme, controls, options, branchView)
    case 'heatmap':
      return buildHeatmap(spec, session, theme, controls)
    case 'adaptiveHeatmap': {
      const fig = buildAdaptiveHeatmapFigure(spec as AdaptiveHeatmapPlotSpec, theme, {
        showBoundarySegments: controls.showAdaptiveBoundarySegments !== false,
      })
      return {
        traces: fig.data as Record<string, unknown>[],
        layout: { ...(fig.layout as Record<string, unknown>), uirevision: session.id },
        subtitle: _adaptiveHeatmapSubtitle(spec as AdaptiveHeatmapPlotSpec),
        telemetry: adaptiveHeatmapTelemetry(spec as AdaptiveHeatmapPlotSpec),
      }
    }
    case 'phase_portrait':
      return buildPhasePortrait(spec, session, theme, controls)
    case 'spectrum':
      return buildSpectrum(spec, session, theme, controls)
    case 'reachability':
      return buildReachabilityFigure(spec, theme)
    case 'toleranceHeatmap':
      return buildToleranceFigure(spec, resolveToleranceLayer(spec, controls.toleranceLayer), theme)
    case 'regimeBoundary':
      return buildRegimeBoundaryFigure(spec, theme)
    case 'modeAlignment':
      return buildModeAlignmentFigure(spec, theme)
    default:
      return null
  }
}
