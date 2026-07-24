import { beforeEach, describe, expect, it, vi } from 'vitest'

const { getCertificateEvidence } = vi.hoisted(() => ({
  getCertificateEvidence: vi.fn(),
}))

vi.mock('../../api/client', () => ({ getCertificateEvidence }))

import { useCertificateEvidenceStore } from '../certificate-evidence'

describe('certificate evidence view store', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useCertificateEvidenceStore.getState().syncSession(null)
  })

  it('loads each evidence view once and reuses the cached session', async () => {
    const evidenceSession = { id: 'cert-1:evidence:lyapunov', analysisType: 'lyapunov_diagram' }
    getCertificateEvidence.mockResolvedValue({ session: evidenceSession })
    useCertificateEvidenceStore.getState().syncSession('cert-1', ['lyapunov', 'atlas', 'basins'])

    await useCertificateEvidenceStore.getState().selectView('lyapunov')
    expect(getCertificateEvidence).toHaveBeenCalledWith('cert-1', 'lyapunov')
    expect(useCertificateEvidenceStore.getState().sessions.lyapunov).toEqual(evidenceSession)

    await useCertificateEvidenceStore.getState().selectView('certificate')
    await useCertificateEvidenceStore.getState().selectView('lyapunov')
    expect(getCertificateEvidence).toHaveBeenCalledTimes(1)
    expect(useCertificateEvidenceStore.getState().activeView).toBe('lyapunov')
  })

  it('resets cached evidence when the certificate session changes', async () => {
    getCertificateEvidence.mockResolvedValue({
      session: { id: 'cert-1:evidence:atlas', analysisType: 'atlas' },
    })
    useCertificateEvidenceStore.getState().syncSession('cert-1', ['atlas'])
    await useCertificateEvidenceStore.getState().selectView('atlas')

    useCertificateEvidenceStore.getState().syncSession('cert-2', ['basins'])
    const state = useCertificateEvidenceStore.getState()
    expect(state.activeView).toBe('certificate')
    expect(state.sessions).toEqual({})
    expect(state.availableViews).toEqual(['basins'])
  })

  it('reconciles the active view and cache when evidence views shrink', async () => {
    getCertificateEvidence.mockImplementation(async (_sessionId, view) => ({
      session: { id: `cert-1:evidence:${view}`, analysisType: view },
    }))
    useCertificateEvidenceStore.getState().syncSession('cert-1', ['lyapunov', 'atlas'])
    await useCertificateEvidenceStore.getState().selectView('lyapunov')
    await useCertificateEvidenceStore.getState().selectView('atlas')

    useCertificateEvidenceStore.getState().syncSession('cert-1', ['lyapunov'])
    const state = useCertificateEvidenceStore.getState()
    expect(state.activeView).toBe('certificate')
    expect(state.availableViews).toEqual(['lyapunov'])
    expect(state.sessions.lyapunov).toBeDefined()
    expect(state.sessions.atlas).toBeUndefined()
  })

  it('surfaces lazy-load failures without fabricating a session', async () => {
    getCertificateEvidence.mockRejectedValue(new Error('Evidence unavailable'))
    useCertificateEvidenceStore.getState().syncSession('cert-1', ['basins'])

    await useCertificateEvidenceStore.getState().selectView('basins')
    const state = useCertificateEvidenceStore.getState()
    expect(state.activeView).toBe('basins')
    expect(state.loadingView).toBeNull()
    expect(state.sessions.basins).toBeUndefined()
    expect(state.error).toBe('Evidence unavailable')
  })
})
