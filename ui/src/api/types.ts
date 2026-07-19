/** Payload shapes served by the existing Julia API
 * (src/server/schema.jl and src/server/catalog.jl). */
import type { AnalysisOptionDescriptor } from '../schema/types'

export interface AnalysisCapabilities {
  plotKind?: string
  producesBranches?: boolean
  supportsRefinement?: boolean
  supportsSlice?: boolean
  viewToggles?: string[]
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
}

/** Body of POST /api/runs (src/server/runner.jl `_run_workbench_analysis`). */
export interface RunRequest {
  analysisType: string
  systemKey: string
  systemOptions: Record<string, unknown>
  runConfig: Record<string, unknown>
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
  [extra: string]: unknown
}

export type RunResponse = { session: SessionPayload; aborted?: false } | { aborted: true }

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

/** Plot payload produced by the robust_chaos payload handler. */
export type CertificateEvidenceView = 'lyapunov' | 'atlas' | 'basins'

export interface CertificatePlotPayload {
  kind: 'certificate'
  layout?: Record<string, unknown>
  certificate: RobustChaosCertificatePayload
  evidenceViews?: CertificateEvidenceView[]
}
