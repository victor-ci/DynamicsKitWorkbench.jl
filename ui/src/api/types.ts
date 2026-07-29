/** Payload shapes served by the existing Julia API
 * (src/server/schema.jl and src/server/catalog.jl). */
import type { AnalysisOptionDescriptor } from '../schema/types'

export interface AnalysisCapabilities {
  plotKind?: string
  producesBranches?: boolean
  hasBranchInspector?: boolean
  supportsRefinement?: boolean
  supportsSlice?: boolean
  viewToggles?: string[]
  /** True for analyses with a GPU-capable implementation (bifurcation_map, basins,
   * lyapunov_field — see `computeCapabilities` for whether a GPU is actually available
   * right now, and the `computeBackend` schema field for the per-run override). */
  gpuCapable?: boolean
}

/** Runtime GPU capability published alongside the option schema. Empty on a CPU-only
 * install/session, or when no loaded vendor extension reports a usable device. */
export interface ComputeCapabilities {
  availableGpuBackends: string[]
  gpuAvailable: boolean
}

export interface AnalysisSpec {
  id: string
  label: string
  description?: string
  supportsRefinement?: boolean
  /** "derived" means this analysis is not shown in the primary picker; it is
   * only staged contextually (e.g. robust_chaos via "Certify this region"). */
  entryPoint?: string
  capabilities?: AnalysisCapabilities
  [extra: string]: unknown
}

export interface SystemParamDoc {
  [param: string]: string
}

export interface AnalysisPreset {
  id: string
  label: string
  description?: string
  analysisType?: string
  runConfig?: Record<string, unknown>
  systemOptions?: Record<string, unknown>
  [extra: string]: unknown
}

export interface ConstructorOption {
  name: string
  label?: string
  type?: string
  default?: unknown
  min?: number
  max?: number
  step?: number
  description?: string
  [extra: string]: unknown
}

export interface SystemSpec {
  id: string
  label: string
  kind?: string
  description?: string
  supportedAnalyses?: string[]
  constructorOptions?: ConstructorOption[]
  parameterDocs?: SystemParamDoc
  analysisPresets?: AnalysisPreset[]
  analysisDefaults?: Record<string, unknown>
  [extra: string]: unknown
}

export interface AnalysesResponse {
  items: AnalysisSpec[]
  optionSchema?: AnalysisOptionDescriptor[]
  computeCapabilities?: ComputeCapabilities
}

/** Body of POST /api/runs (src/server/runner.jl `_run_workbench_analysis`). */
export interface RunRequest {
  analysisType: string
  systemKey: string
  systemOptions: Record<string, unknown>
  runConfig: Record<string, unknown>
}

export interface CacheWriteStatusPayload {
  status: 'none' | 'pending' | 'complete' | 'failed'
  error?: string | null
  fileSize?: number | null
  durationMs?: number | null
}

export interface AdaptiveViewPayload {
  plot: import('../plot/types').AdaptiveHeatmapPlotSpec
}

export interface ExportPlotPayload {
  plot: import('../plot/types').PlotSpec
}

export interface CloudSamplePayload {
  revision: string
  xProperty: string
  yProperty: string
  x: number[]
  y: number[]
  pointData: Record<string, unknown>
  sampleCount: number
  windowTotal: number
  totalCount: number
}

export interface AtlasEnrichmentPayload {
  mode: 'background' | 'eager' | 'off'
  status: 'pending' | 'running' | 'complete' | 'partial' | 'failed' | 'disabled'
  revision: number
  branchCount?: number
  completedBranchCount?: number
  durationMs?: number | null
  error?: string | null
}

/** Subset of `_session_payload` (src/server/refinement.jl) the UI consumes so
 * far; the full plot payload is typed with the plot-rendering phase. */
export interface SessionPayload {
  id: string
  analysisType: string
  systemKey: string
  systemLabel?: string
  paramNames?: string[]
  analysisRuntimeMs?: number
  cacheHit?: boolean
  cacheWriteStatus?: CacheWriteStatusPayload | null
  enrichment?: AtlasEnrichmentPayload | null
  historyLength?: number
  history?: Record<string, unknown>[]
  supportsRefinement?: boolean
  runConfig?: Record<string, unknown>
  diagnostics?: Record<string, unknown>
  logFile?: string
  atlasWindowCount?: number | null
  atlasGapCount?: number | null
  plot?: unknown
  currentSnapshot?: Record<string, unknown> | null
  uiState?: Record<string, unknown>
  evidenceView?: CertificateEvidenceView
  evidenceSourceSessionId?: string
  modeAssimilationView?: ModeAssimilationView | null
  [extra: string]: unknown
}

export type ModeObservationStatus =
  | 'matched'
  | 'mismatched'
  | 'unresolved_prediction'
  | 'outside_coverage'

export interface ModeTransitionPayload {
  leftParameter: number
  rightParameter: number
  location: number
  fromMode: string
  toMode: string
}

export interface ModeTransitionComparisonPayload {
  observed: ModeTransitionPayload
  predicted: ModeTransitionPayload | null
  status: 'matched' | 'missing'
  distance: number | null
}

export interface ModeAssimilationSummary {
  observationCount: number
  matchedObservations: number
  mismatchedObservations: number
  unresolvedObservations: number
  outsideObservations: number
  agreementScore: number | null
  coverage: number
  overallScore: number
  observedTransitionCount: number
  predictedTransitionCount: number
  matchedTransitionCount: number
  unexpectedTransitionCount: number
  transitionPrecision: number | null
  transitionRecall: number | null
  transitionF1: number | null
}

export interface HardwareAcceptanceMismatchView {
  observationIndex: number
  measuredParameter: number
  alignedParameter: number
  measuredMode: string
  predictedMode: string | null
  observationStatus: ModeObservationStatus
  requiredShift: number | null
  margin: number | null
  marginAxis: string | null
  toleranceProbability: number | null
  marginStatus: string
  message: string
}

export interface HardwareAcceptanceView {
  verdict: 'accepted' | 'rejected' | 'inconclusive' | 'refused' | string
  certificateKind: string
  certificateVerdict: string
  acceptedCertificateVerdicts: string[]
  score: number | null
  summary: {
    mismatchCount: number
    outsideMarginCount: number
    insideMarginCount: number
    unresolvedMarginCount: number
  }
  mismatches: HardwareAcceptanceMismatchView[]
  certificateItems: CertificateItem[]
  timestamp: string
}

export interface ModeAssimilationView {
  kind: 'modeAlignment'
  layout?: { title?: string; xTitle?: string; yTitle?: string }
  systemName: string
  parameterName: string
  fixedParameterName: string
  requestedFixedValue: number
  selectedFixedValue: number
  statusEvidence: boolean
  theory: {
    source: string
    parameterValues: number[]
    modes: string[]
  }
  experiment: {
    source: string
    parameterName: string
    parameterValues: number[]
    alignedParameterValues: number[]
    modes: string[]
    weights: number[]
    predictedModes: (string | null)[]
    statuses: ModeObservationStatus[]
  }
  summary: ModeAssimilationSummary
  transitionComparisons: ModeTransitionComparisonPayload[]
  unexpectedTransitions: ModeTransitionPayload[]
  acceptance?: HardwareAcceptanceView | null
  config: {
    experimentalScale: number
    experimentalOffset: number
    transitionTolerance: number
  }
}

export interface ModeAssimilationRequest {
  csv: string
  source?: string
  varyingParameter: string
  fixedValue: number
  experimentalParameterName?: string
  parameterColumn?: string
  modeColumn?: string
  weightColumn?: string
  experimentalScale?: number
  experimentalOffset?: number
  transitionTolerance?: number
  modeAliases?: Record<string, string>
  hardwareAcceptance?: {
    enabled?: boolean
    certificateSessionId?: string
    edgePolicy?: 'ignore' | 'censored' | 'boundary'
    minOverallScore?: number
    minTransitionF1?: number | null
    marginSlack?: number
    acceptedCertificateVerdicts?: string[]
  }
}

export type RunResponse = { session: SessionPayload; aborted?: false } | { aborted: true }

/** POST /api/runs/:id/preview — the preview is registered with the same
 * abort mechanism as a full run (src/server/runner.jl `_create_preview_snapshot`),
 * so it can resolve `{aborted: true}` exactly like `RunResponse`. */
export type PreviewResponse = { session: SessionPayload; aborted?: false } | { aborted: true }

/** POST /api/suggestions/skeleton-params (src/server/skeleton_suggest.jl):
 * a coarse period scan over the run's parameter interval proposing skeleton
 * seed locations. `source` is "period-scan" when matching low-period windows
 * were found, "fallback" when the values are evenly spaced placeholders. */
export interface SkeletonSuggestion {
  values: number[]
  source: 'period-scan' | 'fallback' | string
  requestedPeriods?: number[]
  scanSteps?: number
  matches?: {
    period: number
    paramMin: number
    paramMax: number
    midpoint: number
    support: number
    width: number
  }[]
}

/** GET /api/runs/active-progress (src/server/progress.jl). */
export interface ProgressPayload {
  active: boolean
  phase: string
  tail: string[]
}

/** GET /api/cache/stats (src/server/runner.jl `_workbench_cache_stats`). */
export interface CacheStats {
  caches: { key: string; label: string; fileCount: number; sizeBytes: number }[]
  totalFiles: number
  totalBytes: number
}

/** POST /api/cache/clear response. */
export interface CacheClearResult {
  cleared: {
    scope: string
    removedResultCount: number
    removedSkeletonCount: number
    removedGridCount: number
    removedCount: number
    [extra: string]: unknown
  }
}

/** GET /api/sessions entries (src/server/serialization.jl sidecar metadata;
 * files saved without a sidecar carry file info only). */
export interface SessionListItem {
  name: string
  filePath: string
  sizeBytes: number
  modifiedAt: string
  systemKey?: string
  systemLabel?: string
  analysisType?: string
  historyLength?: number
  savedAt?: string
  [extra: string]: unknown
}

export interface SystemsResponse {
  items: SystemSpec[]
}

/** Stable-window evidence entry from robust_chaos_certificate. */
export interface StableWindowEvidence {
  branchId: string
  windowId: string
  period: number
  paramMin: number
  paramMax: number
  stableSampleCount: number
}

/** Single ordered layer summary in the certificate audit trail. */
export interface CertificateItem {
  layer?: string
  verdict?: string
  [metric: string]: unknown
}

/** camelCase payload produced by serialize_robust_chaos_certificate. */
export interface RobustChaosCertificatePayload {
  paramMin: number
  paramMax: number
  systemName?: string
  paramIndex?: number
  lyapunovVerdict: string
  atlasVerdict: string
  basinVerdict: string
  overallVerdict: string
  lyapunovPositiveFraction: number
  lyapunovResolvedFraction: number
  lyapunovMinResolvedExponent: number | null
  lyapunovNTotal: number
  lyapunovNResolved: number
  lyapunovNPositive: number
  atlasSearchedPeriods: number[]
  atlasSearchComplete: boolean
  atlasCoverageEffort: number
  atlasNWindows: number
  atlasNCovered: number
  atlasNPartial: number
  atlasNUnresolved: number
  atlasNGaps: number
  atlasUnresolvedStabilityCount: number
  stableEvidence: StableWindowEvidence[]
  basinParam: number
  basinChaoticFraction: number
  basinResolvedFraction: number
  basinNTotal: number
  basinNResolved: number
  basinNChaotic: number
  basinClassCounts: Record<string, number>
  robustnessScore: number
  certificateItems: CertificateItem[]
  timestamp?: string
}

// --- Chaos source design payload types ---

export interface ChaosDesignCertificateSummary {
  overallVerdict: string
  /** Conservative certificate metric used as the robustness objective component. */
  robustnessScore: number | null
  paramMin: number
  paramMax: number
}

export interface ChaosDesignCandidatePayload {
  designValues: number[]
  certificate: ChaosDesignCertificateSummary
  signalStatus: string
  amplitude: number | null
  spectralFlatness: number | null
  feasible: boolean
  amplitudeScore: number
  flatnessScore: number
  objective: number
}

export interface ChaosDesignTargetPayload {
  minAmplitude: number
  maxAmplitude: number | null
  minSpectralFlatness: number
  minRobustnessScore: number
}

export interface ChaosDesignPlotPayload {
  kind: 'chaos_design'
  layout: unknown
  systemName: string
  operatingBand: [number, number]
  operatingParamName: string
  designParamName: string
  designParamBounds: [number, number]
  target: ChaosDesignTargetPayload
  nEvaluated: number
  nFeasible: number
  budgetReached: boolean
  refinementLevelsCompleted: number
  bestCandidate: ChaosDesignCandidatePayload | null
  rankedCandidates: ChaosDesignCandidatePayload[]
  totalCandidates: number
}

type UnknownString = string & {}

export interface FilippovGrazingPointPayload {
  eventName: string
  time: number
  state: number[]
  params: number[]
  guardValue: number | null
  normalVelocity: number | null
  normalAcceleration: number | null
  status: string
  converged: boolean
}

export interface FilippovGrazingResultPayload {
  format: 'filippov-grazing-result-v1' | UnknownString
  points: FilippovGrazingPointPayload[]
  systemName: string
  eventName: string
  params: number[]
  tspan: [number, number]
  status: string
  warnings: string[]
  timestamp: string
}

export interface FilippovGrazingLocusPayload {
  format: 'filippov-grazing-locus-result-v1' | UnknownString
  primaryValues: number[]
  secondaryValues: number[]
  states: number[][]
  guardValues: (number | null)[]
  normalVelocities: (number | null)[]
  normalAccelerations: (number | null)[]
  statuses: string[]
  systemName: string
  eventName: string
  paramNames: [string, string]
  timestamp: string
}

export interface FilippovPlotPayload {
  kind: 'filippov'
  layout?: { title?: string; xTitle?: string; yTitle?: string }
  mode: 'points' | 'locus' | UnknownString
  grazing?: FilippovGrazingResultPayload
  locus?: FilippovGrazingLocusPayload
  diagnostics?: Record<string, unknown>
}

// ─── Derived analyses: reachability, tolerance map, regime-boundary margins ──
// Wire contracts served by src/server/payload.jl. All matrices are row-arrays
// (rows == y), already transposed server-side. NaN/Inf in ordinary float
// matrices arrive as JSON null; the regime-boundary `z` field alone is
// special-float encoded (see RegimeBoundaryView).

/** Seven-category seed census at a single parameter knot (integers). The seven
 * categories sum to `total`, the full seed denominator. */
export interface ReachabilityCategoryCounts {
  matched: number
  unmatched: number
  aperiodic: number
  diverged: number
  unresolved: number
  stabilityMismatch: number
  outsideCoverage: number
  total: number
}

/** Per-category fractions at a knot (each count / total). */
export interface ReachabilityCategoryFractions {
  matched: number
  unmatched: number
  aperiodic: number
  diverged: number
  unresolved: number
  stabilityMismatch: number
  outsideCoverage: number
}

/** Per-source-branch reachability row at a knot. `period` is descriptive
 * only — never a branch identity. */
export interface ReachabilityKnotBranch {
  branchId: string
  period: number
  stable: boolean
  covered: boolean
  confidence: number
  matchedCount: number
  matchedFraction: number
}

export interface ReachabilityKnot {
  param: number
  counts: ReachabilityCategoryCounts
  fractions: ReachabilityCategoryFractions
  branches: ReachabilityKnotBranch[]
}

/** One matched-fraction curve per source branch across the parameter knots;
 * `fractions` aligns to `params`, with null where the branch is absent. */
export interface ReachabilitySeries {
  branchId: string
  period: number
  fractions: (number | null)[]
}

export interface ReachabilitySeedGrid {
  xIndex: number
  yIndex: number
  xMin: number
  xMax: number
  xSteps: number
  yMin: number
  yMax: number
  ySteps: number
  xBoundsDerived: boolean
  yBoundsDerived: boolean
  [extra: string]: unknown
}

export interface DerivedSourceReuse {
  sourceSessionId?: string
  sourceAnalysisType?: string
  sourceSystemKey?: string
  sourceSystemLabel?: string
  branchCount?: number
  branchIds?: string[]
  [extra: string]: unknown
}

/** `session.plot` when analysisType === 'branch_reachability'. */
export interface ReachabilityPlotPayload {
  kind: 'reachability'
  layout?: Record<string, unknown>
  paramName: string
  params: number[]
  branchIds: string[]
  branchPeriods: number[]
  series: ReachabilitySeries[]
  knots: ReachabilityKnot[]
  seedGrid: ReachabilitySeedGrid
  sourceReuse: DerivedSourceReuse
  [extra: string]: unknown
}

export interface ToleranceDescriptor {
  kind: 'uniform' | 'gaussian' | 'unknown'
  scale: number
}

/** The six switchable heatmap layers the UI offers (unknown and OOD stay
 * distinct — never combined). */
export type ToleranceLayerKey =
  | 'nominalProbability'
  | 'dominantRegime'
  | 'dominantProbability'
  | 'entropy'
  | 'unknownProbability'
  | 'oodProbability'

export interface ToleranceLayers {
  nominalProbability: (number | null)[][]
  nominalRegime: (number | null)[][]
  dominantRegime: (number | null)[][]
  dominantProbability: (number | null)[][]
  entropy: (number | null)[][]
  unknownProbability: (number | null)[][]
  oodProbability: (number | null)[][]
}

export interface ToleranceSummary {
  nCells: number
  nRegimes: number
  nEffective: number
  meanNominalProbability: number
  meanEntropy: number
  meanOutOfDomainProbability: number
  meanUnknownProbability: number
}

/** `session.plot` when analysisType === 'tolerance_map'. */
export interface ToleranceMapPlotPayload {
  kind: 'toleranceHeatmap'
  layout?: Record<string, unknown>
  x: number[]
  y: number[]
  paramNames: [string, string]
  regimeLabels: number[]
  maxPeriod: number
  layers: ToleranceLayers
  nominalResolved: (boolean | null)[][]
  wilson: {
    lower: (number | null)[][]
    upper: (number | null)[][]
    standardError: (number | null)[][]
  }
  nSamples: number
  nEffective: number
  seed: string
  toleranceA: ToleranceDescriptor
  toleranceB: ToleranceDescriptor
  statusEvidence: boolean
  convention: string
  summary: ToleranceSummary
  sourceReuse: DerivedSourceReuse
  [extra: string]: unknown
}

/** A single special-float-encoded cell: a finite margin, or a token —
 * "inf"/"-inf" (no boundary along that grid line) or "nan" (invalid/unknown). */
export type SpecialFloatCell = number | 'nan' | 'inf' | '-inf'

export type RegimeBoundaryMode = 'euclidean' | 'a' | 'b'
export type RegimeBoundaryEdgePolicy = 'censored' | 'boundary' | 'ignore'

/** Lazy `GET /api/runs/:id/regime-boundary` view (kind "regimeBoundary"). */
export interface RegimeBoundaryView {
  kind: 'regimeBoundary'
  layout?: Record<string, unknown>
  mode: RegimeBoundaryMode
  x: number[]
  y: number[]
  paramNames: [string, string]
  /** Special-float encoded margins (see SpecialFloatCell). Decode before plotting. */
  z: SpecialFloatCell[][]
  labels: (number | null)[][]
  valid: (boolean | null)[][]
  resolved: (boolean | null)[][]
  boundaryMask: (boolean | null)[][]
  boundaryKind: (number | null)[][]
  edgeCensored: (boolean | null)[][]
  edgePolicy: RegimeBoundaryEdgePolicy
  statusEvidence: boolean
  convention: string
  summary: {
    nCells: number
    nValid: number
    nUnknown: number
    nBoundary: number
    nEdgeCensored: number
    minMargin: number | null
    medianMargin: number | null
  }
  [extra: string]: unknown
}

/** Query parameters for GET /api/runs/:id/regime-boundary. Unset values are
 * omitted from the request so the server applies its defaults. */
export interface RegimeBoundaryQuery {
  mode?: RegimeBoundaryMode
  edgePolicy?: RegimeBoundaryEdgePolicy
  aperiodicIsRegime?: boolean
  divergedIsRegime?: boolean
}

export interface RegimeBoundaryResponse {
  view: RegimeBoundaryView
}

/** Plot payload produced by the robust_chaos payload handler. */
export type CertificateEvidenceView = 'lyapunov' | 'atlas' | 'basins'

export interface CertificatePlotPayload {
  kind: 'certificate'
  layout?: Record<string, unknown>
  certificate: RobustChaosCertificatePayload
  evidenceViews?: CertificateEvidenceView[]
}

export interface RobustChaosRegionPayload {
  id: number
  verdict: string
  robustnessScore: number | null
  bounds: { aMin: number; aMax: number; bMin: number; bMax: number }
  area: number
  leafCellCount: number
  finestDepth: number
  coarsestDepth: number
  lyapunov: {
    verdict: string
    positiveFraction: number
    resolvedFraction: number
    minResolvedExponent: number | null
    nTotal: number
    nResolved: number
    nPositive: number
  }
  atlas: {
    verdict: string
    sliceCount: number
    passedSlices: number
    coverageEffort: number
    stableEvidenceCount: number
  }
  basins: {
    verdict: string
    knotCount: number
    chaoticFraction: number
    resolvedFraction: number
    nTotal: number
    nResolved: number
    nChaotic: number
  }
  boundary: {
    margin: number | null
    edgeCensored: boolean
  }
  counterEvidence: string[]
  certificateItems: CertificateItem[]
}

export interface RobustChaosRegionResultPayload {
  format: 'robust-chaos-region-result-v1'
  systemName: string
  paramNames: [string, string]
  regions: RobustChaosRegionPayload[]
  candidateLeafCount: number
  rejectedLeafCount: number
  adaptiveBudgetUsed: number
  adaptiveTotalBudget: number
  adaptiveBudgetExhausted: boolean
  adaptiveUninspectedCellCount: number
  adaptiveMaxDepthReached: number
  adaptiveMaxDepthAllowed: number
  lyapunovMethod: string
  lyapunovNormalization: string
  boundaryEdgePolicy: string
  timestamp?: string
  certificateItems: CertificateItem[]
}

export interface RegionCertificatePlotPayload {
  kind: 'regionCertificate'
  layout?: Record<string, unknown>
  result: RobustChaosRegionResultPayload
}
