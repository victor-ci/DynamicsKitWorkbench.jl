/** Pure helpers for the `computeBackend` run-config field: Settings → Compute defaults status copy
 * and the plot status-strip provenance note. Availability/eligibility text must never imply a
 * vendor works on this machine when it hasn't reported as available, and must never promise a
 * speedup — it only states what would run where. */
import type { ComputeCapabilities } from '../api/types'
import type { AnalysisOptionDescriptor, SystemKind } from './types'

export interface GpuEligibleAnalysis {
  id: string
  label: string
  systemKinds?: SystemKind[]
}

/** Derive GPU eligibility from the same option schema that renders Configure. */
export function gpuEligibleAnalyses(
  schema: AnalysisOptionDescriptor[],
  labelFor: (id: string) => string,
): GpuEligibleAnalysis[] {
  const byId = new Map<string, GpuEligibleAnalysis>()
  for (const descriptor of schema) {
    if (descriptor.key !== 'computeBackend') continue
    for (const id of descriptor.appliesTo ?? []) {
      // Preserve the narrower descriptor if duplicate entries differ by system kind.
      if (byId.has(id) && !descriptor.systemKinds?.length) continue
      byId.set(id, { id, label: labelFor(id), systemKinds: descriptor.systemKinds })
    }
  }
  return [...byId.values()]
}

function describeEligibility(entry: GpuEligibleAnalysis): string {
  if (!entry.systemKinds?.length) return entry.label
  return `${entry.label} (${entry.systemKinds.join('/')} systems only)`
}

export function gpuEligibleAnalysesCopy(
  schema: AnalysisOptionDescriptor[],
  labelFor: (id: string) => string,
): string {
  return gpuEligibleAnalyses(schema, labelFor).map(describeEligibility).join(', ')
}

/** Settings status line under "Use GPU when available". Honest about local availability without
 * disabling the toggle — the preference is still worth persisting for portability across
 * machines/sessions that do have a usable GPU. */
export function gpuAvailabilityStatus(
  capabilities: ComputeCapabilities | undefined,
  schema: AnalysisOptionDescriptor[],
  labelFor: (id: string) => string,
): string {
  const backends = capabilities?.availableGpuBackends ?? []
  if (!capabilities?.gpuAvailable || backends.length === 0) {
    return 'No compatible GPU backend detected on this session — runs use the CPU regardless of this setting.'
  }
  const vendors = backends.map((vendor) => vendor.toUpperCase()).join(', ')
  const eligible = gpuEligibleAnalysesCopy(schema, labelFor)
  return `Detected: ${vendors}. Eligible runs (${eligible}) use it automatically when this is on.`
}

/** Short status-strip note for a heatmap's actual compute backend (result provenance, not the
 * requested run-config value). Empty for "cpu" — the default, unremarkable case — so it never
 * clutters the primary plot view. */
export function computeBackendTelemetryNote(backend: string | null | undefined): string {
  if (!backend || backend === 'cpu') return ''
  return `GPU: ${backend.toUpperCase()}`
}
