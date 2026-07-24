import { beforeEach, describe, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({
  getRun: vi.fn(),
  adoptSession: vi.fn(),
  addLog: vi.fn(),
  toast: vi.fn(),
}))

vi.mock('../../api/client', () => {
  class ApiError extends Error {
    constructor(
      public status: number,
      message: string,
    ) {
      super(message)
      this.name = 'ApiError'
    }
  }
  return { ApiError, getRun: mocks.getRun }
})
vi.mock('../run', () => ({
  useRunStore: { getState: () => ({ addLog: mocks.addLog }) },
}))
vi.mock('../ui', () => ({
  useUiStore: { getState: () => ({ toast: mocks.toast }) },
}))
vi.mock('../session-actions', () => ({ adoptSession: mocks.adoptSession }))

import { ApiError } from '../../api/client'
import { goBackToCertSource } from '../cert-nav'

const provenance = {
  kind: 'robust-chaos-certificate' as const,
  sourceSessionId: 'source-1',
  sourceLabel: 'Branch atlas — Hénon map',
  sourceAnalysisType: 'atlas',
}

describe('goBackToCertSource', () => {
  beforeEach(() => vi.clearAllMocks())

  it('fetches and adopts the source session', async () => {
    const session = { id: 'source-1' }
    mocks.getRun.mockResolvedValue({ session })

    await goBackToCertSource(provenance)

    expect(mocks.getRun).toHaveBeenCalledWith('source-1')
    expect(mocks.adoptSession).toHaveBeenCalledWith(session, provenance.sourceLabel)
    expect(mocks.toast).not.toHaveBeenCalled()
  })

  it('reports a missing source specifically for 404 responses', async () => {
    mocks.getRun.mockRejectedValue(new ApiError(404, 'Run not found'))

    await goBackToCertSource(provenance)

    expect(mocks.addLog).toHaveBeenCalledWith(
      'Could not return to Branch atlas — Hénon map: Run not found',
      'error',
    )
    expect(mocks.toast).toHaveBeenCalledWith(
      'Source session is no longer available on the server',
      'warn',
    )
  })

  it('keeps transient failures distinct from a missing source', async () => {
    mocks.getRun.mockRejectedValue(new ApiError(0, 'Server unreachable'))

    await goBackToCertSource(provenance)

    expect(mocks.toast).toHaveBeenCalledWith(
      'Could not return to the source session: Server unreachable',
      'warn',
    )
  })
})
