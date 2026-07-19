import { create } from 'zustand'
import { getCertificateEvidence } from '../api/client'
import type { CertificateEvidenceView, SessionPayload } from '../api/types'

export type CertificateSurfaceView = 'certificate' | CertificateEvidenceView

interface CertificateEvidenceState {
  sessionId: string | null
  availableViews: CertificateEvidenceView[]
  activeView: CertificateSurfaceView
  sessions: Partial<Record<CertificateEvidenceView, SessionPayload>>
  loadingView: CertificateEvidenceView | null
  error: string | null
  syncSession: (sessionId: string | null, availableViews?: CertificateEvidenceView[]) => void
  selectView: (view: CertificateSurfaceView) => Promise<void>
}

const EMPTY = {
  sessionId: null,
  availableViews: [] as CertificateEvidenceView[],
  activeView: 'certificate' as CertificateSurfaceView,
  sessions: {} as Partial<Record<CertificateEvidenceView, SessionPayload>>,
  loadingView: null,
  error: null,
}

export const useCertificateEvidenceStore = create<CertificateEvidenceState>((set, get) => ({
  ...EMPTY,
  syncSession: (sessionId, availableViews = []) =>
    set((state) => {
      if (state.sessionId === sessionId) {
        const activeViewAvailable =
          state.activeView === 'certificate' || availableViews.includes(state.activeView)
        const loadingViewAvailable =
          state.loadingView === null || availableViews.includes(state.loadingView)
        const sessions = Object.fromEntries(
          Object.entries(state.sessions).filter(([view]) =>
            availableViews.includes(view as CertificateEvidenceView),
          ),
        ) as Partial<Record<CertificateEvidenceView, SessionPayload>>
        return {
          availableViews: [...availableViews],
          activeView: activeViewAvailable ? state.activeView : 'certificate',
          sessions,
          loadingView: loadingViewAvailable ? state.loadingView : null,
          error: activeViewAvailable && loadingViewAvailable ? state.error : null,
        }
      }
      return {
        ...EMPTY,
        sessionId,
        availableViews: [...availableViews],
      }
    }),
  selectView: async (view) => {
    if (view === 'certificate') {
      set({ activeView: view, loadingView: null, error: null })
      return
    }

    const state = get()
    if (!state.sessionId || !state.availableViews.includes(view)) return
    if (state.sessions[view]) {
      set({ activeView: view, loadingView: null, error: null })
      return
    }

    const sourceSessionId = state.sessionId
    set({ activeView: view, loadingView: view, error: null })
    try {
      const response = await getCertificateEvidence(sourceSessionId, view)
      set((current) => {
        if (
          current.sessionId !== sourceSessionId ||
          !current.availableViews.includes(view)
        ) return current
        return {
          sessions: { ...current.sessions, [view]: response.session },
          loadingView: current.loadingView === view ? null : current.loadingView,
          error: null,
        }
      })
    } catch (error) {
      const detail = error instanceof Error ? error.message : String(error)
      set((current) =>
        current.sessionId === sourceSessionId && current.availableViews.includes(view)
          ? { loadingView: null, error: detail }
          : current,
      )
    }
  },
}))
