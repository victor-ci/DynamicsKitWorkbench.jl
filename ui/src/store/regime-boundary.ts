/** Lazy store for regime-boundary margins — a read-only view computed on demand
 * for a bifurcation_map session (GET /api/runs/:id/regime-boundary; no new
 * session, no cache write). Mirrors certificate-evidence.ts: it resets on a new
 * session id, memoises per config key, and ignores late responses whose source
 * session no longer matches. The plot layer stays pure; this store only holds
 * fetched views. */

import { create } from 'zustand'
import { getRegimeBoundary } from '../api/client'
import type {
  RegimeBoundaryEdgePolicy,
  RegimeBoundaryMode,
  RegimeBoundaryQuery,
  RegimeBoundaryView,
} from '../api/types'

export interface RegimeBoundaryControls {
  mode: RegimeBoundaryMode
  edgePolicy: RegimeBoundaryEdgePolicy
  aperiodicIsRegime: boolean
  divergedIsRegime: boolean
}

interface RegimeBoundaryState extends RegimeBoundaryControls {
  sessionId: string | null
  views: Record<string, RegimeBoundaryView>
  activeConfigKey: string | null
  loading: boolean
  error: string | null
  syncSession: (sessionId: string | null) => void
  setControls: (patch: Partial<RegimeBoundaryControls>) => void
  loadMargins: (query?: Partial<RegimeBoundaryQuery>) => Promise<void>
  clearActive: () => void
}

const DEFAULT_CONTROLS: RegimeBoundaryControls = {
  mode: 'euclidean',
  edgePolicy: 'censored',
  aperiodicIsRegime: true,
  divergedIsRegime: true,
}

const EMPTY = {
  sessionId: null,
  views: {} as Record<string, RegimeBoundaryView>,
  activeConfigKey: null,
  loading: false,
  error: null,
  ...DEFAULT_CONTROLS,
}

const inFlight = new Map<string, Promise<void>>()

/** Stable memo key for a margin request (independent of session id). */
export function regimeConfigKey(q: RegimeBoundaryControls): string {
  return `${q.mode}|${q.edgePolicy}|${q.aperiodicIsRegime ? 1 : 0}|${q.divergedIsRegime ? 1 : 0}`
}

export const useRegimeBoundaryStore = create<RegimeBoundaryState>((set, get) => ({
  ...EMPTY,
  syncSession: (sessionId) =>
    set((state) => {
      if (state.sessionId === sessionId) return state
      // New session: drop all cached views and the active selection, reset controls.
      return { ...EMPTY, sessionId }
    }),
  setControls: (patch) => set((state) => ({ ...state, ...patch })),
  clearActive: () => set({ activeConfigKey: null, loading: false, error: null }),
  loadMargins: async (query) => {
    const state = get()
    if (!state.sessionId) return
    const controls: RegimeBoundaryControls = {
      mode: query?.mode ?? state.mode,
      edgePolicy: query?.edgePolicy ?? state.edgePolicy,
      aperiodicIsRegime: query?.aperiodicIsRegime ?? state.aperiodicIsRegime,
      divergedIsRegime: query?.divergedIsRegime ?? state.divergedIsRegime,
    }
    const key = regimeConfigKey(controls)
    // Memoised: surface the cached view immediately.
    if (state.views[key]) {
      set({ ...controls, activeConfigKey: key, loading: false, error: null })
      return
    }

    const sourceSessionId = state.sessionId
    set({ ...controls, activeConfigKey: key, loading: true, error: null })
    const requestKey = `${sourceSessionId}\0${key}`
    const pending = inFlight.get(requestKey)
    if (pending) {
      await pending
      return
    }

    const request = (async () => {
      try {
        const response = await getRegimeBoundary(sourceSessionId, controls)
        set((current) => {
          // Ignore late responses: the active session changed while awaiting.
          if (current.sessionId !== sourceSessionId) return current
          return {
            views: { ...current.views, [key]: response.view },
            loading: current.activeConfigKey === key ? false : current.loading,
            error: current.activeConfigKey === key ? null : current.error,
          }
        })
      } catch (error) {
        const detail = error instanceof Error ? error.message : String(error)
        set((current) =>
          current.sessionId === sourceSessionId && current.activeConfigKey === key
            ? { loading: false, error: detail }
            : current,
        )
      } finally {
        inFlight.delete(requestKey)
      }
    })()
    inFlight.set(requestKey, request)
    await request
  },
}))
