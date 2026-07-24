import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { PreviewResponse, SessionPayload } from '../../api/types'

const mocks = vi.hoisted(() => ({
  postRefinementPreview: vi.fn(),
  postPreviewApply: vi.fn(),
  postPreviewDiscard: vi.fn(),
  postRun: vi.fn(),
  getActiveProgress: vi.fn(),
  postAbort: vi.fn(),
  getAnalyses: vi.fn(),
  getHealth: vi.fn(),
  getSystems: vi.fn(),
  toast: vi.fn(),
}))

vi.mock('../../api/client', () => ({
  postRefinementPreview: mocks.postRefinementPreview,
  postPreviewApply: mocks.postPreviewApply,
  postPreviewDiscard: mocks.postPreviewDiscard,
  postRun: mocks.postRun,
  getActiveProgress: mocks.getActiveProgress,
  postAbort: mocks.postAbort,
  getAnalyses: mocks.getAnalyses,
  getHealth: mocks.getHealth,
  getSystems: mocks.getSystems,
}))
vi.mock('../ui', () => ({
  useUiStore: { getState: () => ({ toast: mocks.toast }) },
}))

let useRunStore: typeof import('../run').useRunStore
let useRefineStore: typeof import('../refine').useRefineStore

function atlasSession(id: string): SessionPayload {
  return {
    id,
    analysisType: 'atlas',
    systemKey: 'henon',
    supportsRefinement: true,
    periods: [1],
    plot: { kind: 'overlay' },
  }
}

beforeAll(async () => {
  vi.stubGlobal('window', { matchMedia: () => ({ matches: false }) })
  vi.stubGlobal('document', { documentElement: { dataset: {} } })
  const storage = new Map<string, string>()
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
  })
  ;({ useRunStore } = await import('../run'))
  ;({ useRefineStore } = await import('../refine'))
})

describe('refinement preview lifecycle (reuses the run store)', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    mocks.getActiveProgress.mockResolvedValue({ active: false, phase: '', tail: [] })
    useRunStore.setState({
      phase: 'idle',
      session: atlasSession('atlas-1'),
      runError: null,
      progressLabel: null,
      progressTail: [],
      elapsedMs: 0,
      lastRun: null,
      log: [],
      pendingDerivedFrom: null,
    })
    useRefineStore.setState({
      mode: 'box',
      selection: { xMin: 0, xMax: 1, yMin: -1, yMax: 1 },
      periods: null,
      autoFactor: true,
      factor: null,
      discoverMissingPeriods: true,
      extendExistingOnly: false,
      newtonTol: null,
      newtonMaxIter: null,
      clickWidth: 0.02,
      busy: null,
    })
  })

  it('enters the same "running" phase a full analysis run does', () => {
    let resolvePreview: (value: PreviewResponse) => void = () => {}
    mocks.postRefinementPreview.mockImplementation(() => new Promise((resolve) => { resolvePreview = resolve }))

    const pending = useRefineStore.getState().preview()
    expect(useRunStore.getState().phase).toBe('running')
    expect(useRefineStore.getState().busy).toBe('preview')

    resolvePreview({ session: atlasSession('atlas-1') })
    return pending.then(() => {
      expect(useRunStore.getState().phase).toBe('idle')
      expect(useRefineStore.getState().busy).toBeNull()
    })
  })

  it('applies the returned session on success and clears busy/phase', async () => {
    const previewedSession = { ...atlasSession('atlas-1'), plot: { kind: 'overlay', previewSnapshot: { branches: [{}, {}] } } }
    mocks.postRefinementPreview.mockResolvedValue({ session: previewedSession })

    await useRefineStore.getState().preview()

    expect(useRunStore.getState().session).toBe(previewedSession)
    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRefineStore.getState().busy).toBeNull()
  })

  it('resolves {aborted: true} exactly like a full run and keeps the previous session', async () => {
    const previous = useRunStore.getState().session
    mocks.postRefinementPreview.mockResolvedValue({ aborted: true })

    await useRefineStore.getState().preview()

    expect(useRunStore.getState().session).toBe(previous)
    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRefineStore.getState().busy).toBeNull()
    expect(mocks.toast).toHaveBeenCalledWith('Preview stopped — previous results kept', 'warn')
  })

  it('surfaces a preview failure and still returns to idle', async () => {
    mocks.postRefinementPreview.mockRejectedValue(new Error('refinement failed'))

    await useRefineStore.getState().preview()

    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRefineStore.getState().busy).toBeNull()
    expect(mocks.toast).toHaveBeenCalledWith('Refinement preview failed — see the activity log', 'warn')
  })

  it('discards a stale response when the active session changed while the preview was in flight', async () => {
    let resolvePreview: (value: PreviewResponse) => void = () => {}
    mocks.postRefinementPreview.mockImplementation(() => new Promise((resolve) => { resolvePreview = resolve }))

    const pending = useRefineStore.getState().preview()
    // The user (or another flow) navigates to a different session before
    // this preview's response comes back.
    const otherSession = atlasSession('atlas-2')
    useRunStore.getState().setSession(otherSession)

    resolvePreview({ session: atlasSession('atlas-1') })
    await pending

    // The stale atlas-1 response must not clobber the now-active atlas-2 session.
    expect(useRunStore.getState().session).toBe(otherSession)
  })

  it('does not start a preview while a full run (or another preview) is already in flight', async () => {
    useRunStore.setState({ phase: 'running' })

    await useRefineStore.getState().preview()

    expect(mocks.postRefinementPreview).not.toHaveBeenCalled()
  })

  it('abort() during a preview requests the same server-side abort as a full run', async () => {
    let resolvePreview: (value: PreviewResponse) => void = () => {}
    mocks.postRefinementPreview.mockImplementation(() => new Promise((resolve) => { resolvePreview = resolve }))
    mocks.postAbort.mockResolvedValue({ requested: true })

    const pending = useRefineStore.getState().preview()
    expect(useRunStore.getState().phase).toBe('running')

    await useRunStore.getState().abort()
    expect(mocks.postAbort).toHaveBeenCalledTimes(1)
    expect(useRunStore.getState().phase).toBe('stopping')

    resolvePreview({ aborted: true })
    await pending
    expect(useRunStore.getState().phase).toBe('idle')
  })
})
