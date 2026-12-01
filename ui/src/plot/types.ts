/** Shapes of `session.plot` served by `_plot_payload` (src/server/payload.jl).
 * Typed loosely: the builder reads defensively and unknown fields pass through. */
import type {
  ReachabilityPlotPayload,
  RegimeBoundaryView,
  ToleranceMapPlotPayload,
  ModeAssimilationView,
} from '../api/types'
import type { LyapunovMethod, LyapunovNormalization } from '../schema/compute-backend'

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

export interface MapNormalFormSpec {
  kind?: string
  coefficientName?: string
  coefficient?: number | null
  criticality?: string
  status?: string
  convention?: string
  [extra: string]: unknown
}

/** Curated scalar view of a `BorderCollisionClassification`, shaped by
 * `_border_collision_classification_view` (src/server/payload.jl). Heavy
 * matrices/spectra are intentionally dropped server-side. */
export interface BorderCollisionClassificationSpec {
  scenario?: string
  status?: string
  period?: number
  generic?: boolean
  transversal?: boolean
  continuous?: boolean
  companionExists?: boolean
  companionAdmissible?: boolean
  companionStable?: boolean
  stableL?: boolean
  stableR?: boolean
  persistenceSign?: number
  companionSign?: number
  spectralRadiusL?: number
  spectralRadiusR?: number
  companionSpectralRadius?: number
  transversalityMeasure?: number
  continuityResidual?: number
  inference?: string
  convention?: string
  warnings?: string[]
  [extra: string]: unknown
}

export interface BorderScenarioPredictionSpec {
  status?: string
  model?: string
  predictedCascade?: string
  robustChaosVerdict?: string
  inference?: string
  convention?: string
  bcnfParameters?: Record<string, number>
  robustChaosConditions?: Record<string, unknown>
  periodAddingRungs?: Array<{
    word?: string
    period?: number
    rotationNumerator?: number
  }>
  warnings?: string[]
  [extra: string]: unknown
}

export interface SpecialPointSpec {
  type?: string
  param?: number
  period?: number
  branchId?: string
  pointIndex?: number
  source?: string
  converged?: boolean
  criticalMultiplier?: number[]
  normalForm?: MapNormalFormSpec | null
  /** Border-collision (BCB) fields, present only when `type === 'bcb'`. */
  event?: string
  guardComponent?: number
  collidingPhase?: number
  itinerary?: number[]
  scenario?: string
  status?: string
  parameterLocated?: boolean
  classification?: BorderCollisionClassificationSpec | null
  scenarioPrediction?: BorderScenarioPredictionSpec | null
  [extra: string]: unknown
}

export interface SnapshotPlotSpec {
  id?: string
  label?: string
  traces?: BranchTraceSpec[]
  traceColumns?: Record<string, Record<string, unknown>> | null
  specialPoints?: SpecialPointSpec[]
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
    lazy?: boolean
    revision?: string
    totalCount?: number
    [extra: string]: unknown
  }
  currentSnapshot?: SnapshotPlotSpec | null
  previewSnapshot?: SnapshotPlotSpec | null
  atlas?: AtlasOverlaySpec
  [extra: string]: unknown
}

/** Atlas insight payloads (`_atlas_window_payload` / `_atlas_gap_payload` /
 * `_atlas_seed_point_payload` in src/server/payload.jl). */
export interface AtlasWindowSpec {
  period?: number
  paramMin?: number
  paramMax?: number
  status?: string
  support?: number
  confidence?: number
  classification?: string
  [extra: string]: unknown
}

export interface AtlasGapSpec {
  period?: number
  paramMin?: number
  paramMax?: number
  reason?: string
  confidence?: number
  depth?: number
  retryable?: boolean
  [extra: string]: unknown
}

export interface AtlasSeedPointSpec {
  id?: string
  period?: number
  /** Parameter value of the branch's first point (plot x). */
  x?: number
  /** First state coordinate of the branch's first point (plot y). */
  y?: number
  param?: number
  source?: string
  confidence?: number
  [extra: string]: unknown
}

export interface AtlasOverlaySpec {
  windows?: AtlasWindowSpec[]
  gaps?: AtlasGapSpec[]
  seedPoints?: AtlasSeedPointSpec[]
  coverageSummary?: Record<string, unknown>
}

export interface ScatterSeriesSpec {
  name?: string
  x?: number[]
  y?: number[]
  mode?: string
  markerColor?: string
  markerRole?: 'accent' | 'critical'
  [extra: string]: unknown
}

export interface ScatterPlotSpec {
  kind: 'scatter'
  layout?: PlotLayoutSpec
  series?: ScatterSeriesSpec[]
  pointData?: Record<string, unknown>
  availableProperties?: string[]
  connectingOrbitSeedAvailable?: boolean
  connectionKind?: string
  specialPoints?: unknown[]
  testStatuses?: Record<string, unknown>
  /** Lyapunov estimator that produced a lyapunov_diagram ("variational" is the discrete-map
   * tangent map; continuous diagrams are always "two_trajectory"). */
  lyapunovMethod?: LyapunovMethod
  [extra: string]: unknown
}

export interface HeatmapPlotSpec {
  kind: 'heatmap'
  analysisType?: 'lyapunov_field'
  layout?: PlotLayoutSpec
  x?: number[]
  y?: number[]
  z?: (number | null)[][]
  colorbarTitle?: string
  maxPeriod?: number
  zeroLabel?: string
  /** Optional categorical mode used by certificate basin evidence. */
  categoricalLabels?: string[]
  categoricalColors?: string[]
  cellLabels?: string[][]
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
  /** Codim-2 organising points detected along defining-system loci.
   * Present (possibly empty) on newly built codim2_curves payloads. */
  codim2SpecialPoints?: Codim2SpecialPointSpec[]
  /** Actual compute backend that produced this grid ("cpu" or a GPU vendor, e.g. "cuda") —
   * provenance from the result's `computeBackend`, not the requested run-config value. Absent
   * on plot kinds without a GPU-capable implementation. */
  computeBackend?: string
  /** Lyapunov estimator used: "variational" (flow-time-normalized transverse estimator for flows,
   * per-iteration tangent map for discrete maps) or "two_trajectory" (cheap screen). Present on standalone lyapunov_field
   * payloads; absent on embedded lyapunovLayer inside bifurcation_map/codim2_curves. */
  lyapunovMethod?: LyapunovMethod
  /** Exponent normalization: "flow_time", "per_return", "per_iteration", or "unspecified". */
  normalization?: LyapunovNormalization
  [extra: string]: unknown
}

/** Normal-form wire data attached to a Codim2SpecialPoint when available. */
export interface Codim2SpecialPointNormalForm {
  kind?: string
  coefficientName?: string
  coefficient?: number | null
  criticality?: string
  status?: string
  convention?: string
  [extra: string]: unknown
}

/** Codim-2 normal-form wire data attached to an organising point when available. */
export interface Codim2NormalFormPayload {
  kind?: string
  coefficientNames?: string[]
  coefficients?: number[]
  criticality?: string
  status?: string
  convention?: string
  [extra: string]: unknown
}

/** Single codim-2 organising point as shaped by _codim2_special_point_payload.
 * Statuses are :sampled / :interpolated / :unavailable — never "classified". */
export interface Codim2SpecialPointSpec {
  kind?: string
  locusKind?: string
  primaryParam?: number
  secondaryParam?: number
  period?: number
  converged?: boolean
  /** 'sampled' | 'interpolated' | 'unavailable' */
  status?: string
  /** Scalar test-function value at the located point; null when NaN (unavailable). */
  testValue?: number | null
  /** 1-based index into the session's curveOverlays array. */
  curveIndex?: number
  /** Normal-form wire data when available (generalized_flip / bautin only). */
  normalForm?: Codim2SpecialPointNormalForm | null
  /** Codim-2 normal-form wire data when available. */
  codim2NormalForm?: Codim2NormalFormPayload | null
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

export interface AdaptiveRasterLayer {
  /** Category code z matrix (row-major: z[b_index][a_index]), 0 = unknown. */
  z: (number | null)[][]
  /** Physical a-axis coordinates at pixel centers. */
  x: number[]
  /** Physical b-axis coordinates at pixel centers. */
  y: number[]
  /** Category table: maps code → {code, statusCode, period, label}. */
  categoryTable: AdaptiveCategoryEntry[]
  /** Level-of-detail metadata. */
  lodMeta: AdaptiveLodMeta
  [extra: string]: unknown
}

export interface AdaptiveCategoryEntry {
  code: number
  statusCode: number
  period: number
  label: string
  /** Stable semantic category for color/filtering: 'periodic' | 'unknown' | 'aperiodic' |
   * 'diverged' | 'insufficient_crossings' | 'integration_failed' | 'invalid_state' */
  statusCategory?: string
}

export interface AdaptiveLodMeta {
  rasterW: number
  rasterH: number
  originalLeafCount: number
  maxDepthReached: number
  maxDepthAllowed: number
  latticeW: number
  latticeH: number
  aggregated: boolean
  storedResultStatus: string
  [extra: string]: unknown
}

export interface AdaptiveSegmentArrays {
  a: (number | null)[]
  b: (number | null)[]
  ambiguity: string[]
  kaCode: number[]
  kaPeriod: number[]
  kbCode: number[]
  kbPeriod: number[]
  renderedCount: number
  originalCount: number
  capApplied: boolean
  [extra: string]: unknown
}

export interface AdaptiveMapSummary {
  budgetUsed?: number
  totalBudget?: number
  coarseEvals?: number
  refinementEvals?: number
  budgetExhausted?: boolean
  uninspectedCells?: number
  maxDepthReached?: number
  maxDepthAllowed?: number
  leafCells?: number
  boundarySegments?: number
  [extra: string]: unknown
}

export interface AdaptiveHeatmapPlotSpec {
  kind: 'adaptiveHeatmap'
  layout?: PlotLayoutSpec
  maxPeriod?: number
  computeBackend?: string
  statusLabels?: Record<string, string>
  /** Categorical raster layer — required for this kind. */
  raster: AdaptiveRasterLayer
  boundarySegments: AdaptiveSegmentArrays
  summary?: AdaptiveMapSummary
  [extra: string]: unknown
}

export type PlotSpec =
  | OverlayPlotSpec
  | ScatterPlotSpec
  | HeatmapPlotSpec
  | AdaptiveHeatmapPlotSpec
  | PhasePlotSpec
  | SpectrumPlotSpec
  | ReachabilityPlotPayload
  | ToleranceMapPlotPayload
  | RegimeBoundaryView
  | ModeAssimilationView
