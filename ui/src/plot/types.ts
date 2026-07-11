/** Shapes of `session.plot` served by `_plot_payload` (src/server/payload.jl).
 * Typed loosely: the builder reads defensively and unknown fields pass through. */

export interface PlotLayoutSpec {
  xTitle?: string
  yTitle?: string
  title?: string
  [extra: string]: unknown
}

export interface BranchTraceSpec {
  branchId?: string
  period?: number
  phase?: number
  regime?: number
  stability?: string
  columnRef?: string | null
  columnIndices?: number[] | null
  x?: number[] | null
  y?: number[] | null
  properties?: Record<string, unknown> | null
  decimated?: boolean
  pointCount?: number
  originalPointCount?: number
  [extra: string]: unknown
}

export interface SnapshotPlotSpec {
  id?: string
  label?: string
  traces?: BranchTraceSpec[]
  traceColumns?: Record<string, Record<string, unknown>> | null
  specialPoints?: Record<string, unknown>[]
  branches?: Record<string, unknown>[]
  [extra: string]: unknown
}

export interface OverlayPlotSpec {
  kind: 'overlay'
  layout?: PlotLayoutSpec
  bruteForce?: {
    x?: number[]
    y?: number[]
    pointData?: Record<string, unknown>
    [extra: string]: unknown
  }
  currentSnapshot?: SnapshotPlotSpec | null
  previewSnapshot?: SnapshotPlotSpec | null
  atlas?: {
    windows?: unknown[]
    gaps?: unknown[]
    seedPoints?: unknown[]
    coverageSummary?: Record<string, unknown>
  }
  [extra: string]: unknown
}

export interface ScatterSeriesSpec {
  name?: string
  x?: number[]
  y?: number[]
  mode?: string
  markerColor?: string
  [extra: string]: unknown
}

export interface ScatterPlotSpec {
  kind: 'scatter'
  layout?: PlotLayoutSpec
  series?: ScatterSeriesSpec[]
  pointData?: Record<string, unknown>
  [extra: string]: unknown
}

export interface HeatmapPlotSpec {
  kind: 'heatmap'
  layout?: PlotLayoutSpec
  x?: number[]
  y?: number[]
  z?: (number | null)[][]
  colorbarTitle?: string
  maxPeriod?: number
  zeroLabel?: string
  lyapunovLayer?: {
    z: (number | null)[][]
    neutralTolerance?: number
    colorbarTitle?: string
    zeroContourLabel?: string
  } | null
  curveOverlays?: {
    name?: string
    x?: number[]
    y?: number[]
    period?: number
    lineColor?: string
    lineDash?: string
    bifurcationKind?: string
  }[]
  [extra: string]: unknown
}

export interface PhasePlotSpec {
  kind: 'phase_portrait'
  layout?: PlotLayoutSpec
  trajectory?: { x?: number[]; y?: number[]; z?: number[]; t?: number[] }
  poincare?: { x?: number[]; y?: number[]; z?: number[] }
  stateLabels?: string[]
  pointData?: Record<string, unknown>
  [extra: string]: unknown
}

export interface SpectrumRunSpec {
  name?: string
  paramValue?: number | null
  t?: number[]
  signal?: number[]
  frequency?: number[]
  power?: number[]
  [extra: string]: unknown
}

export interface SpectrumPlotSpec {
  kind: 'spectrum'
  layout?: PlotLayoutSpec
  timeTitle?: string
  signalTitle?: string
  spectrumTitle?: string
  powerTitle?: string
  runs?: SpectrumRunSpec[]
  [extra: string]: unknown
}

export type PlotSpec =
  | OverlayPlotSpec
  | ScatterPlotSpec
  | HeatmapPlotSpec
  | PhasePlotSpec
  | SpectrumPlotSpec
