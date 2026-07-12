import { create } from 'zustand'
import {
  branchFamilyIds,
  pruneBranchVisibilityState,
  type BranchLike,
} from '../plot/branch-visibility-utils'

/** Per-branch plot visibility: hide/show, isolation (a branch plus its
 * refinement descendants via parentBranchId, the legacy branchFamilyIds
 * semantics), period filtering, and hover highlighting. State survives
 * re-renders of one session and resets when a new session arrives. */

export interface BranchViewState {
  sessionId: string | null
  hidden: Record<string, true>
  /** Branch ids kept visible while isolation is active; null = no isolation. */
  isolatedIds: Record<string, true> | null
  /** Periods kept visible; null = all periods. */
  selectedPeriods: number[] | null
  /** Branch sources kept visible (atlas-initial, refinement, …); null = all. */
  selectedSources: string[] | null
  /** Refinement generations kept visible; null = all. */
  selectedGenerations: number[] | null
  hoveredBranchId: string | null
}

interface BranchViewStore extends BranchViewState {
  syncSession: (sessionId: string, branches: BranchLike[]) => void
  toggleBranch: (id: string) => void
  showAll: () => void
  hideAll: (ids: string[]) => void
  isolate: (id: string, branches: BranchLike[]) => void
  releaseIsolation: () => void
  togglePeriod: (period: number, allPeriods: number[]) => void
  clearPeriods: () => void
  toggleSource: (source: string, allSources: string[]) => void
  toggleGeneration: (generation: number, allGenerations: number[]) => void
  setHovered: (id: string | null) => void
}

const EMPTY: BranchViewState = {
  sessionId: null,
  hidden: {},
  isolatedIds: null,
  selectedPeriods: null,
  selectedSources: null,
  selectedGenerations: null,
  hoveredBranchId: null,
}

export function branchIsVisible(
  view: BranchViewState,
  id: string,
  period: number,
  source?: string,
  generation?: number,
): boolean {
  if (view.hidden[id]) return false
  if (view.isolatedIds && !view.isolatedIds[id]) return false
  if (view.selectedPeriods && !view.selectedPeriods.includes(period)) return false
  if (view.selectedSources && source !== undefined && !view.selectedSources.includes(source)) return false
  if (view.selectedGenerations && generation !== undefined && !view.selectedGenerations.includes(generation)) return false
  return true
}

/** Toggle one value in a filter list, returning null (= unfiltered) once
 * every value is selected again — the shared period/source/generation rule. */
function toggledFilter<T>(current: T[] | null, value: T, all: T[]): T[] | null {
  const base = current ?? all
  const next = base.includes(value) ? base.filter((v) => v !== value) : [...base, value]
  return all.every((v) => next.includes(v)) ? null : next
}

export const useBranchViewStore = create<BranchViewStore>((set) => ({
  ...EMPTY,
  syncSession: (sessionId, branches) =>
    set((s) => {
      if (s.sessionId !== sessionId) return { ...EMPTY, sessionId }
      // Same session (e.g. a refinement preview): keep choices, drop entries
      // for branches that no longer exist.
      return {
        hidden: pruneBranchVisibilityState(s.hidden, branches),
        isolatedIds: s.isolatedIds ? pruneBranchVisibilityState(s.isolatedIds, branches) : null,
      }
    }),
  toggleBranch: (id) =>
    set((s) => {
      const hidden = { ...s.hidden }
      if (hidden[id]) delete hidden[id]
      else hidden[id] = true
      return { hidden }
    }),
  showAll: () =>
    set({ hidden: {}, isolatedIds: null, selectedPeriods: null, selectedSources: null, selectedGenerations: null }),
  hideAll: (ids) => set({ hidden: Object.fromEntries(ids.map((id) => [id, true])) }),
  isolate: (id, branches) =>
    set({
      isolatedIds: Object.fromEntries(branchFamilyIds(id, branches).map((bid) => [bid, true])),
      hidden: {},
    }),
  releaseIsolation: () => set({ isolatedIds: null }),
  togglePeriod: (period, allPeriods) =>
    set((s) => ({ selectedPeriods: toggledFilter(s.selectedPeriods, period, allPeriods) })),
  clearPeriods: () => set({ selectedPeriods: null }),
  toggleSource: (source, allSources) =>
    set((s) => ({ selectedSources: toggledFilter(s.selectedSources, source, allSources) })),
  toggleGeneration: (generation, allGenerations) =>
    set((s) => ({ selectedGenerations: toggledFilter(s.selectedGenerations, generation, allGenerations) })),
  setHovered: (hoveredBranchId) => set({ hoveredBranchId }),
}))
