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

export interface SystemsResponse {
  items: SystemSpec[]
}
