/** Analysis option schema served in `optionSchema` by GET /api/analyses
 * (src/server/schema.jl). */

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
}
