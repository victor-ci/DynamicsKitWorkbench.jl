import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let certifyThisRegion: typeof import('../derived-actions').certifyThisRegion
let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let usePlotControlsStore: typeof import('../plot-controls').usePlotControlsStore
let usePlotViewStore: typeof import('../plot-view').usePlotViewStore
let useRunStore: typeof import('../run').useRunStore
let useUiStore: typeof import('../ui').useUiStore

const system: SystemSpec = {
  id: 'henon',
  label: 'Hénon map',
  kind: 'discrete',
  supportedAnalyses: ['atlas', 'robust_chaos'],
  constructorOptions: [{ name: 'gain', default: 10 }],
  analysisDefaults: { threaded: true },
}

const session = {
  id: 'source-atlas',
  analysisType: 'atlas',
  systemKey: 'henon',
  systemLabel: 'Hénon map',
  systemOptions: { gain: 20 },
  runConfig: {
    analysisParams: { a: 1.0, b: 0.3 },
    bifurcationParam: 'a',
    paramMin: 0.8,
    paramMax: 1.2,
    periods: [1, 2],
  },
  plot: null,
  analysisRuntimeMs: 0,
  cacheHit: false,
  history: [],
  currentSnapshot: null,
  previewSnapshot: null,
  savedFile: null,
  uiState: {},
} as SessionPayload

beforeAll(async () => {
  const storage = new Map<string, string>()
  vi.stubGlobal('window', {
    matchMedia: () => ({ matches: false }),
  })
  vi.stubGlobal('document', {
    documentElement: { dataset: {} },
  })
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
  })
  ;({ certifyThisRegion } = await import('../derived-actions'))
  ;({ useCatalogStore } = await import('../catalog'))
  ;({ useConfigStore } = await import('../config'))
  ;({ usePlotControlsStore } = await import('../plot-controls'))
  ;({ usePlotViewStore } = await import('../plot-view'))
  ;({ useRunStore } = await import('../run'))
  ;({ useUiStore } = await import('../ui'))
})

beforeEach(() => {
  useCatalogStore.setState({
    status: 'online',
    analyses: [
      { id: 'atlas', label: 'Branch atlas' },
      { id: 'robust_chaos', label: 'Robust-chaos certificate', entryPoint: 'derived' },
    ],
    optionSchema: [],
    systems: [system],
    selectedAnalysisId: 'atlas',
    selectedSystemId: 'henon',
  })
  useConfigStore.setState({
    systemId: 'other',
    runConfig: {},
    systemOptions: { stale: true },
    fieldErrors: {},
  })
  usePlotControlsStore.setState({ xProperty: '' })
  usePlotViewStore.setState({ x: null, y: null })
  useRunStore.setState({
    phase: 'idle',
    session,
    log: [],
    pendingDerivedFrom: null,
  })
  useUiStore.setState({ toasts: [] })
})

describe('certifyThisRegion store staging', () => {
  it('adopts source settings, records provenance, and reports the staged action', () => {
    certifyThisRegion()

    expect(useCatalogStore.getState().selectedAnalysisId).toBe('robust_chaos')
    expect(useConfigStore.getState().runConfig).toMatchObject({
      bifurcationParam: 'a',
      paramMin: 0.8,
      paramMax: 1.2,
      atlasMaxPeriod: 2,
      rcSourceSessionId: 'source-atlas',
    })
    expect(useConfigStore.getState().systemOptions).toEqual({ gain: 20 })
    expect(useRunStore.getState().pendingDerivedFrom).toEqual({
      kind: 'robust-chaos-certificate',
      sourceSessionId: 'source-atlas',
      sourceLabel: 'Branch atlas — Hénon map',
      sourceAnalysisType: 'atlas',
    })
    expect(useRunStore.getState().log[0]?.message).toContain('Certificate staged for the full interval')
    expect(useUiStore.getState().toasts.at(-1)?.message).toContain('Certificate staged')
  })
})
