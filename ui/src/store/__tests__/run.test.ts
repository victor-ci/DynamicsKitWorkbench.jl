import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { RunRequest, RunResponse, SessionPayload } from '../../api/types'

const mocks = vi.hoisted(() => ({
  postRun: vi.fn(),
  getActiveProgress: vi.fn(),
  postAbort: vi.fn(),
  getAnalyses: vi.fn(),
  getHealth: vi.fn(),
  getSystems: vi.fn(),
}))

vi.mock('../../api/client', () => ({
  postRun: mocks.postRun,
  getActiveProgress: mocks.getActiveProgress,
  postAbort: mocks.postAbort,
  getAnalyses: mocks.getAnalyses,
  getHealth: mocks.getHealth,
  getSystems: mocks.getSystems,
}))

let useRunStore: typeof import('../run').useRunStore
let beginRunPhase: typeof import('../run').beginRunPhase
let endRunPhase: typeof import('../run').endRunPhase
let preserveClientDerivedFrom: typeof import('../run').preserveClientDerivedFrom

const baseSession = (id: string): SessionPayload => ({
  id,
  analysisType: 'atlas',
  systemKey: 'henon',
  analysisRuntimeMs: 5,
  cacheHit: false,
  plot: null,
})

const request: RunRequest = {
  analysisType: 'atlas',
  systemKey: 'henon',
  systemOptions: {},
  runConfig: {},
}

beforeAll(async () => {
  vi.stubGlobal('window', { matchMedia: () => ({ matches: false }) })
  vi.stubGlobal('document', { documentElement: { dataset: {} } })
  const storage = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
  })
  ;({ useRunStore, beginRunPhase, endRunPhase, preserveClientDerivedFrom } = await import('../run'))
})

describe('run store lifecycle', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    mocks.getActiveProgress.mockResolvedValue({ active: false, phase: '', tail: [] })
    useRunStore.setState({
      phase: 'idle',
      session: null,
      runError: null,
      progressLabel: null,
      progressTail: [],
      elapsedMs: 0,
      lastRun: null,
      log: [],
      pendingDerivedFrom: null,
    })
  })
  afterEach(() => vi.useRealTimers())

  it('enters running immediately and returns to idle on success', async () => {
    let resolveRun: (value: RunResponse) => void = () => {}
    mocks.postRun.mockImplementation(() => new Promise((resolve) => { resolveRun = resolve }))

    const pending = useRunStore.getState().run(request)
    // The phase flips synchronously before the request settles — this is
    // what lets the top-bar Run button become Stop immediately.
    expect(useRunStore.getState().phase).toBe('running')

    resolveRun({ session: baseSession('s1') })
    await pending

    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().session?.id).toBe('s1')
    expect(useRunStore.getState().lastRun?.outcome).toBe('complete')
    expect(useRunStore.getState().progressLabel).toBeNull()
  })

  it('preserves client-only slice provenance on same-session refreshes', () => {
    const current = {
      ...baseSession('s1'),
      uiState: {
        derivedFrom: {
          sourceMapSessionId: 'map-1',
          sourceMapLabel: 'Bifurcation map — Hénon map',
        },
      },
    }
    const incoming = { ...baseSession('s1'), uiState: {} }
    const merged = preserveClientDerivedFrom(incoming, current)

    expect((merged.uiState as { derivedFrom?: unknown }).derivedFrom).toEqual(
      (current.uiState as { derivedFrom?: unknown }).derivedFrom,
    )
  })

  it('does not preserve client provenance across different sessions or over server provenance', () => {
    const current = {
      ...baseSession('s1'),
      uiState: { derivedFrom: { sourceMapSessionId: 'map-1' } },
    }
    expect(preserveClientDerivedFrom(baseSession('s2'), current).uiState).toBeUndefined()
    const incoming = {
      ...baseSession('s1'),
      uiState: { derivedFrom: { sourceMapSessionId: 'server-map' } },
    }
    expect(preserveClientDerivedFrom(incoming, current).uiState).toEqual(incoming.uiState)
  })

  it('counts an elapsed timer while running', async () => {
    vi.useFakeTimers()
    let resolveRun: (value: RunResponse) => void = () => {}
    mocks.postRun.mockImplementation(() => new Promise((resolve) => { resolveRun = resolve }))

    const pending = useRunStore.getState().run(request)
    await vi.advanceTimersByTimeAsync(3000)
    expect(useRunStore.getState().elapsedMs).toBeGreaterThanOrEqual(3000)

    resolveRun({ session: baseSession('s1') })
    await pending
    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().elapsedMs).toBe(0)
  })

  it('replaces existing lifecycle timers and clears transient progress on end', async () => {
    vi.useFakeTimers()
    beginRunPhase()
    expect(vi.getTimerCount()).toBe(2)

    beginRunPhase()
    expect(vi.getTimerCount()).toBe(2)
    useRunStore.setState({
      progressLabel: 'Computing atlas',
      progressTail: ['active'],
      elapsedMs: 2500,
    })

    endRunPhase()
    expect(vi.getTimerCount()).toBe(0)
    expect(useRunStore.getState()).toMatchObject({
      phase: 'idle',
      progressLabel: null,
      progressTail: [],
      elapsedMs: 0,
    })
  })

  it('polls active-progress while running and stops polling once idle', async () => {
    vi.useFakeTimers()
    mocks.getActiveProgress.mockResolvedValue({ active: true, phase: 'Computing atlas', tail: ['a line'] })
    let resolveRun: (value: RunResponse) => void = () => {}
    mocks.postRun.mockImplementation(() => new Promise((resolve) => { resolveRun = resolve }))

    const pending = useRunStore.getState().run(request)
    await vi.advanceTimersByTimeAsync(0)
    expect(useRunStore.getState().progressLabel).toBe('Computing atlas')

    resolveRun({ session: baseSession('s1') })
    await pending
    mocks.getActiveProgress.mockClear()
    await vi.advanceTimersByTimeAsync(10_000)
    expect(mocks.getActiveProgress).not.toHaveBeenCalled()
  })

  it('leaves the previous session untouched on a clean abort', async () => {
    useRunStore.setState({ session: baseSession('previous') })
    mocks.postRun.mockResolvedValue({ aborted: true })

    await useRunStore.getState().run(request)

    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().session?.id).toBe('previous')
    expect(useRunStore.getState().lastRun?.outcome).toBe('aborted')
  })

  it('surfaces a run failure and returns to idle', async () => {
    mocks.postRun.mockRejectedValue(new Error('boom'))

    await useRunStore.getState().run(request)

    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().runError).toEqual(['boom'])
    expect(useRunStore.getState().lastRun?.outcome).toBe('error')
  })

  it('requests an abort only while running, and reverts phase if the request fails', async () => {
    // No active run: abort() is a no-op.
    await useRunStore.getState().abort()
    expect(mocks.postAbort).not.toHaveBeenCalled()

    let resolveRun: (value: RunResponse) => void = () => {}
    mocks.postRun.mockImplementation(() => new Promise((resolve) => { resolveRun = resolve }))
    const pending = useRunStore.getState().run(request)

    mocks.postAbort.mockRejectedValueOnce(new Error('network down'))
    await useRunStore.getState().abort()
    expect(useRunStore.getState().phase).toBe('running')

    mocks.postAbort.mockResolvedValueOnce({ requested: true })
    await useRunStore.getState().abort()
    expect(useRunStore.getState().phase).toBe('stopping')

    resolveRun({ aborted: true })
    await pending
    expect(useRunStore.getState().phase).toBe('idle')
  })

  it('ignores a second run() call while one is already in flight', async () => {
    let resolveRun: (value: RunResponse) => void = () => {}
    mocks.postRun.mockImplementation(() => new Promise((resolve) => { resolveRun = resolve }))

    const first = useRunStore.getState().run(request)
    const second = useRunStore.getState().run(request)
    expect(mocks.postRun).toHaveBeenCalledTimes(1)

    resolveRun({ session: baseSession('s1') })
    await Promise.all([first, second])
  })
})
