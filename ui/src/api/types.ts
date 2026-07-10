/** Payload shapes served by the existing Julia API
 * (src/server/schema.jl and src/server/catalog.jl). */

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
  [extra: string]: unknown
}

export interface SystemSpec {
  id: string
  label: string
  kind?: string
  description?: string
  supportedAnalyses?: string[]
  constructorOptions?: Record<string, unknown>[]
  parameterDocs?: SystemParamDoc
  analysisPresets?: AnalysisPreset[]
  analysisDefaults?: Record<string, unknown>
  [extra: string]: unknown
}

export interface AnalysesResponse {
  items: AnalysisSpec[]
  optionSchema?: Record<string, unknown>[]
}

export interface SystemsResponse {
  items: SystemSpec[]
}
