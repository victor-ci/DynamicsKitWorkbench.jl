import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { RegimeBoundaryView } from '../../api/types'

const { getRegimeBoundary } = vi.hoisted(() => ({ getRegimeBoundary: vi.fn() }))

vi.mock('../../api/client', () => ({ getRegimeBoundary }))

import { regimeConfigKey, useRegimeBoundaryStore } from '../regime-boundary'

function view(mode: RegimeBoundaryView['mode'] = 'euclidean'): RegimeBoundaryView {
  return {
    kind: 'regimeBoundary',
    mode,
    x: [1],
    y: [1],
    paramNames: ['a', 'b'],
    z: [[0]],
    labels: [[1]],
    valid: [[true]],
    resolved: [[true]],
    boundaryMask: [[true]],
    boundaryKind: [[1]],
    edgeCensored: [[false]],
    edgePolicy: 'censored',
    statusEvidence: false,
    convention: 'cell-centre',
    summary: { nCells: 1, nValid: 1, nUnknown: 0, nBoundary: 1, nEdgeCensored: 0, minMargin: 0, medianMargin: 0 },
  }
}

describe('regime-boundary store', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    useRegimeBoundaryStore.getState().syncSession(null)
  })

  it('fetches once per config key and reuses the memoised view', async () => {
    getRegimeBoundary.mockResolvedValue({ view: view() })
    useRegimeBoundaryStore.getState().syncSession('map-1')

    await useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })
    expect(getRegimeBoundary).toHaveBeenCalledTimes(1)
    const key = regimeConfigKey({ mode: 'euclidean', edgePolicy: 'censored', aperiodicIsRegime: true, divergedIsRegime: true })
    expect(useRegimeBoundaryStore.getState().views[key]).toBeDefined()
    expect(useRegimeBoundaryStore.getState().activeConfigKey).toBe(key)
    expect(useRegimeBoundaryStore.getState().loading).toBe(false)

    await useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })
    expect(getRegimeBoundary).toHaveBeenCalledTimes(1)
  })

  it('deduplicates concurrent requests for the same session and config key', async () => {
    let resolveRequest: (value: { view: RegimeBoundaryView }) => void = () => {}
    getRegimeBoundary.mockImplementation(
      () => new Promise((resolve) => { resolveRequest = resolve }),
    )
    useRegimeBoundaryStore.getState().syncSession('map-1')

    const first = useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })
    const second = useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })
    expect(getRegimeBoundary).toHaveBeenCalledTimes(1)

    resolveRequest({ view: view() })
    await Promise.all([first, second])
    expect(useRegimeBoundaryStore.getState().loading).toBe(false)
    expect(Object.keys(useRegimeBoundaryStore.getState().views)).toHaveLength(1)
  })

  it('fetches separately for different modes', async () => {
    getRegimeBoundary.mockImplementation(async (_id, controls) => ({ view: view(controls.mode) }))
    useRegimeBoundaryStore.getState().syncSession('map-1')
    await useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })
    await useRegimeBoundaryStore.getState().loadMargins({ mode: 'a' })
    expect(getRegimeBoundary).toHaveBeenCalledTimes(2)
    expect(Object.keys(useRegimeBoundaryStore.getState().views)).toHaveLength(2)
  })

  it('resets cached views when the session id changes', async () => {
    getRegimeBoundary.mockResolvedValue({ view: view() })
    useRegimeBoundaryStore.getState().syncSession('map-1')
    await useRegimeBoundaryStore.getState().loadMargins()

    useRegimeBoundaryStore.getState().syncSession('map-2')
    const state = useRegimeBoundaryStore.getState()
    expect(state.views).toEqual({})
    expect(state.activeConfigKey).toBeNull()
    expect(state.mode).toBe('euclidean')
  })

  it('ignores late responses whose source session no longer matches', async () => {
    let resolveFirst: (value: { view: RegimeBoundaryView }) => void = () => {}
    getRegimeBoundary.mockImplementationOnce(
      () => new Promise((resolve) => { resolveFirst = resolve }),
    )
    useRegimeBoundaryStore.getState().syncSession('map-1')
    const pending = useRegimeBoundaryStore.getState().loadMargins({ mode: 'euclidean' })

    // Session changes before the first fetch resolves.
    useRegimeBoundaryStore.getState().syncSession('map-2')
    resolveFirst({ view: view() })
    await pending

    const state = useRegimeBoundaryStore.getState()
    expect(state.sessionId).toBe('map-2')
    expect(state.views).toEqual({})
  })

  it('surfaces fetch failures on the active key without fabricating a view', async () => {
    getRegimeBoundary.mockRejectedValue(new Error('margins failed'))
    useRegimeBoundaryStore.getState().syncSession('map-1')
    await useRegimeBoundaryStore.getState().loadMargins({ mode: 'b' })
    const state = useRegimeBoundaryStore.getState()
    expect(state.loading).toBe(false)
    expect(state.error).toBe('margins failed')
    expect(Object.keys(state.views)).toHaveLength(0)
  })

  it('clearActive drops the active selection', async () => {
    getRegimeBoundary.mockResolvedValue({ view: view() })
    useRegimeBoundaryStore.getState().syncSession('map-1')
    await useRegimeBoundaryStore.getState().loadMargins()
    useRegimeBoundaryStore.getState().clearActive()
    expect(useRegimeBoundaryStore.getState().activeConfigKey).toBeNull()
  })
})
