import { create } from 'zustand'
import { getAnalyses, getHealth, getSystems } from '../api/client'
import type { AnalysisSpec, SystemSpec } from '../api/types'
import type { AnalysisOptionDescriptor } from '../schema/types'

export type ServerStatus = 'connecting' | 'online' | 'offline'

interface CatalogState {
  status: ServerStatus
  analyses: AnalysisSpec[]
  optionSchema: AnalysisOptionDescriptor[]
  systems: SystemSpec[]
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
  selectedAnalysisId: null,
  selectedSystemId: null,
  selectAnalysis: (selectedAnalysisId) => set({ selectedAnalysisId }),
  selectSystem: (selectedSystemId) => set({ selectedSystemId }),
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
        // The server lists the default analysis (atlas) first.
        selectedAnalysisId: s.selectedAnalysisId ?? analyses.items?.[0]?.id ?? null,
        selectedSystemId: s.selectedSystemId ?? systems.items?.[0]?.id ?? null,
      }))
    } catch {
      set({ status: 'offline' })
    }
  },
}))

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
