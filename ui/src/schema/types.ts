/** Analysis option schema served in `optionSchema` by GET /api/analyses
 * (src/server/schema.jl). Ported from the legacy frontend's
 * analysis-option-types.ts. */

export type SystemKind = 'continuous' | 'discrete'

export interface AnalysisOptionDependency {
  key: string
  equals?: unknown
  in?: unknown[]
}

export interface AnalysisOptionDescriptor {
  key: string
  label?: string
  doc?: string
  type?: string
  group?: string
  fieldId?: string
  inputId?: string
  appliesTo?: string[]
  systemKinds?: SystemKind[]
  dependsOn?: AnalysisOptionDependency
  options?: { value: string; label?: string }[]
  default?: unknown
  defaultByKind?: Record<string, unknown>
  advanced?: boolean
  compatOnly?: boolean
}
