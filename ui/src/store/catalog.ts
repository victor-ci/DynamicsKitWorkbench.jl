import { create } from 'zustand'
import { getAnalyses, getHealth, getSystems } from '../api/client'
import type { AnalysisSpec, ComputeCapabilities, SystemSpec } from '../api/types'
import type { AnalysisOptionDescriptor } from '../schema/types'

export type ServerStatus = 'connecting' | 'online' | 'offline'

const EMPTY_COMPUTE_CAPABILITIES: ComputeCapabilities = { availableGpuBackends: [], gpuAvailable: false }

interface CatalogState {
  status: ServerStatus
  analyses: AnalysisSpec[]
  optionSchema: AnalysisOptionDescriptor[]
  systems: SystemSpec[]
  /** Runtime GPU availability from GET /api/analyses — drives Settings status copy. */
  computeCapabilities: ComputeCapabilities
  selectedAnalysisId: string | null
  selectedSystemId: string | null
  selectAnalysis: (id: string) => void
  selectSystem: (id: string) => void
  refresh: () => Promise<void>
}

export const useCatalogStore = create<CatalogState>((set, get) => ({
  status: 'connecting',
  analyses: [],
  optionSchema: [],
  systems: [],
  computeCapabilities: EMPTY_COMPUTE_CAPABILITIES,
  selectedAnalysisId: null,
  selectedSystemId: null,
  selectAnalysis: (selectedAnalysisId) => set({ selectedAnalysisId }),
  // Switching systems reconciles the selected analysis: if the current analysis is not in the new
  // system's supported set (e.g. collocation/phase-portrait/power-spectrum are continuous-only, so
  // they don't apply to a discrete map), fall back to the system's first primary analysis rather
  // than leaving an unsupported (analysis, system) pair that only fails when Run is pressed.
  // Derived-only analyses (e.g. robust_chaos) are never preserved as the fallback.
  selectSystem: (selectedSystemId) =>
    set((s) => {
      const system = s.systems.find((x) => x.id === selectedSystemId)
      const supported = analysesForSystem(s.analyses, system)
      const primary = supported.filter((a) => a.entryPoint !== 'derived')
      const currentIsPrimary = primary.some((a) => a.id === s.selectedAnalysisId)
      if (primary.length === 0 || currentIsPrimary) {
        return { selectedSystemId }
      }
      return { selectedSystemId, selectedAnalysisId: (primary[0]?.id ?? supported[0]?.id ?? null) }
    }),
  refresh: async () => {
    if (get().status === 'offline') set({ status: 'connecting' })
    try {
      await getHealth()
      const [analyses, systems] = await Promise.all([getAnalyses(), getSystems()])
      set((s) => ({
        status: 'online',
        analyses: analyses.items ?? [],
        optionSchema: analyses.optionSchema ?? [],
        systems: systems.items ?? [],
        computeCapabilities: analyses.computeCapabilities ?? EMPTY_COMPUTE_CAPABILITIES,
        // The server lists the default analysis (atlas) first.
        selectedAnalysisId: s.selectedAnalysisId ?? analyses.items?.find((a) => a.entryPoint !== 'derived')?.id ?? null,
        selectedSystemId: s.selectedSystemId ?? systems.items?.[0]?.id ?? null,
      }))
    } catch {
      set({ status: 'offline' })
    }
  },
}))

/** Analyses the given system supports, in catalog order. Falls back to the full list when the
 *  system does not declare a `supportedAnalyses` set (so nothing is ever hidden by accident). */
export function analysesForSystem(
  analyses: AnalysisSpec[],
  system: SystemSpec | undefined,
): AnalysisSpec[] {
  const supported = system?.supportedAnalyses
  if (!supported || supported.length === 0) return analyses
  const allowed = new Set(supported)
  return analyses.filter((a) => allowed.has(a.id))
}

/** Primary (non-derived) analyses the given system supports, for the picker.
 * Derived-only analyses (entryPoint === "derived") are hidden from the picker
 * but may be appended when the current active session is a derived analysis. */
export function primaryAnalysesForSystem(
  analyses: AnalysisSpec[],
  system: SystemSpec | undefined,
): AnalysisSpec[] {
  return analysesForSystem(analyses, system).filter((a) => a.entryPoint !== 'derived')
}

export const selectedAnalysis = (s: CatalogState): AnalysisSpec | undefined =>
  s.analyses.find((a) => a.id === s.selectedAnalysisId)

/** Human-readable label for an analysis id ("phase_portrait" → "Phase
 * portrait"), preferring the catalog's label when the server is reachable. */
export function analysisLabel(analysisTypeId: string | undefined | null): string {
  if (!analysisTypeId) return ''
  const spec = useCatalogStore.getState().analyses.find((a) => a.id === analysisTypeId)
  if (spec?.label) return spec.label
  const words = analysisTypeId.replace(/_/g, ' ')
  return words.charAt(0).toUpperCase() + words.slice(1)
}
export const selectedSystem = (s: CatalogState): SystemSpec | undefined =>
  s.systems.find((sys) => sys.id === s.selectedSystemId)

/** Capabilities of an analysis id from the loaded catalog. */
export function analysisCapabilities(analysisTypeId: string | undefined | null) {
  if (!analysisTypeId) return undefined
  return useCatalogStore.getState().analyses.find((a) => a.id === analysisTypeId)?.capabilities
}
