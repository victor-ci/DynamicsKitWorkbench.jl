import { create } from 'zustand'
import { postPreviewApply, postPreviewDiscard, postRefinementPreview } from '../api/client'
import type { SessionPayload } from '../api/types'
import type { SelectionBoundsLike } from '../plot/selection-utils'
import { beginRunPhase, endRunPhase, useRunStore } from './run'
import { useUiStore } from './ui'

/** Refinement workflow: stage a selection on the plot (box/range/click or a
 * manual interval), preview it server-side, then apply or discard the
 * preview snapshot. Payload keys mirror the legacy previewRefinement. */

export type SelectionMode = 'off' | 'box' | 'range' | 'click'
export type RefineBusy = 'preview' | 'apply' | 'discard' | null

interface RefineState {
  mode: SelectionMode
  selection: SelectionBoundsLike | null
  /** Periods to refine; null = all of the session's periods. */
  periods: number[] | null
  autoFactor: boolean
  factor: number | null
  discoverMissingPeriods: boolean
  extendExistingOnly: boolean
  newtonTol: number | null
  newtonMaxIter: number | null
  clickWidth: number
  busy: RefineBusy
}

interface RefineStore extends RefineState {
  set: (patch: Partial<RefineState>) => void
  setSelection: (selection: SelectionBoundsLike | null) => void
  togglePeriod: (period: number, allPeriods: number[]) => void
  preview: () => Promise<void>
  applyPreview: () => Promise<void>
  discardPreview: () => Promise<void>
}

const DEFAULTS: RefineState = {
  mode: 'off',
  selection: null,
  periods: null,
  autoFactor: true,
  factor: null,
  discoverMissingPeriods: true,
  extendExistingOnly: false,
  newtonTol: null,
  newtonMaxIter: null,
  clickWidth: 0.02,
  busy: null,
}

/** The preview response omits the (unchanged) current snapshot to keep the
 * payload small; re-attach the one we already hold when ids match. */
function rehydrateOmittedCurrentSnapshot(incoming: SessionPayload, cached: SessionPayload | null) {
  const incomingPlot = incoming.plot as
    | { currentSnapshot?: { omitted?: boolean; id?: string } | null }
    | undefined
  const omitted = incomingPlot?.currentSnapshot?.omitted
  if (!omitted) return
  const cachedSnapshot = (cached?.plot as { currentSnapshot?: { id?: string } | null } | undefined)
    ?.currentSnapshot
  if (cachedSnapshot && cachedSnapshot.id === incomingPlot!.currentSnapshot!.id) {
    incomingPlot!.currentSnapshot = cachedSnapshot as never
  }
}

function sessionPeriods(session: SessionPayload | null): number[] {
  return Array.isArray(session?.periods) ? (session!.periods as number[]) : []
}

export const useRefineStore = create<RefineStore>((set, get) => ({
  ...DEFAULTS,
  set: (patch) => set(patch),
  setSelection: (selection) => set({ selection }),
  togglePeriod: (period, allPeriods) =>
    set((s) => {
      const current = s.periods ?? allPeriods
      const next = current.includes(period)
        ? current.filter((p) => p !== period)
        : [...current, period]
      return { periods: allPeriods.every((p) => next.includes(p)) ? null : next }
    }),
  preview: async () => {
    const run = useRunStore.getState()
    const toast = useUiStore.getState().toast
    const session = run.session
    const state = get()
    if (!session?.supportsRefinement || !state.selection || state.busy) return
    // Runs and previews share one server-side and client-side single-flight guard.
    if (run.phase !== 'idle') return
    const periods = state.periods ?? sessionPeriods(session)
    const payload: Record<string, unknown> = {
      selection: state.selection,
      periods,
      autoFactor: state.autoFactor,
      discoverMissingPeriods: state.discoverMissingPeriods,
      extendExistingOnly: state.extendExistingOnly,
    }
    if (!state.autoFactor && state.factor !== null) payload.factor = state.factor
    if (state.newtonTol !== null) payload.newtonTol = state.newtonTol
    if (state.newtonMaxIter !== null) payload.newtonMaxIter = state.newtonMaxIter
    set({ busy: 'preview' })
    beginRunPhase()
    run.addLog(
      `Started refinement preview over param ∈ [${state.selection.xMin.toPrecision(6)}, ${state.selection.xMax.toPrecision(6)}].`,
    )
    try {
      const data = await postRefinementPreview(session.id, payload)
      if ('aborted' in data && data.aborted) {
        // Clean abort: the server kept the previous preview state untouched.
        run.addLog('Refinement preview stopped before completion.', 'muted')
        toast('Preview stopped — previous results kept', 'warn')
        return
      }
      if (useRunStore.getState().session?.id !== session.id) {
        // Do not let a late response replace a newer active session.
        run.addLog('Discarded a refinement preview response for a session that is no longer active.', 'muted')
        return
      }
      rehydrateOmittedCurrentSnapshot(data.session, session)
      run.setSession(data.session)
      const plot = data.session.plot as { previewSnapshot?: { branches?: unknown[] } | null } | undefined
      const branchCount = plot?.previewSnapshot?.branches?.length ?? 0
      run.addLog(
        `Refinement preview generated with ${branchCount} visible branch${branchCount === 1 ? '' : 'es'}.`,
        'success',
      )
      toast(`Preview ready — ${branchCount} branch${branchCount === 1 ? '' : 'es'}. Apply or discard.`, 'warn')
      // Keep the selection staged so the preview branches can be read against
      // the region they refine; it clears on apply/discard.
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      run.addLog(message, 'error')
      toast('Refinement preview failed — see the activity log', 'warn')
    } finally {
      set({ busy: null })
      endRunPhase()
    }
  },
  applyPreview: async () => {
    const run = useRunStore.getState()
    const session = run.session
    if (!session || get().busy) return
    set({ busy: 'apply' })
    try {
      const data = await postPreviewApply(session.id)
      run.setSession(data.session)
      set({ selection: null })
      run.addLog('Preview applied to the current snapshot.', 'success')
      useUiStore.getState().toast('Refinement applied — snapshot saved to history')
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      run.addLog(message, 'error')
    } finally {
      set({ busy: null })
    }
  },
  discardPreview: async () => {
    const run = useRunStore.getState()
    const session = run.session
    if (!session || get().busy) return
    set({ busy: 'discard' })
    try {
      const data = await postPreviewDiscard(session.id)
      run.setSession(data.session)
      set({ selection: null })
      run.addLog('Preview discarded.')
      useUiStore.getState().toast('Preview discarded', 'warn')
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      run.addLog(message, 'error')
    } finally {
      set({ busy: null })
    }
  },
}))
