import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let derived: typeof import('../derived-actions')
let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let useRunStore: typeof import('../run').useRunStore
let useUiStore: typeof import('../ui').useUiStore

const system: SystemSpec = {
  id: 'henon',
  label: 'Hénon map',
  kind: 'discrete',
  supportedAnalyses: ['atlas', 'continuation', 'bifurcation_map', 'branch_reachability', 'tolerance_map'],
  constructorOptions: [{ name: 'gain', default: 10 }],
  analysisDefaults: {},
} as SystemSpec

function atlasSession(): SessionPayload {
  return {
    id: 'source-atlas',
    analysisType: 'atlas',
    systemKey: 'henon',
    systemLabel: 'Hénon map',
    systemOptions: { gain: 20 },
    runConfig: {
      analysisParams: { a: 1.0, b: 0.3 },
      bifurcationParam: 'a',
      linkedBifurcationParams: ['b'],
      paramMin: 0.8,
      paramMax: 1.2,
      periods: [1, 2],
    },
    plot: { kind: 'overlay' },
    uiState: {},
  } as SessionPayload
}

function mapSession(): SessionPayload {
  return {
    id: 'source-map',
    analysisType: 'bifurcation_map',
    systemKey: 'henon',
    systemLabel: 'Hénon map',
    systemOptions: { gain: 20 },
    runConfig: {
      analysisParams: { a: 1.0, b: 0.3 },
      mapAMin: 0,
      mapAMax: 1.4,
      mapASteps: 20,
      mapBMin: 0,
      mapBMax: 0.4,
      mapBSteps: 20,
    },
    plot: { kind: 'heatmap' },
    uiState: {},
  } as SessionPayload
}

beforeAll(async () => {
  const storage = new Map<string, string>()
  vi.stubGlobal('window', { matchMedia: () => ({ matches: false }) })
  vi.stubGlobal('document', { documentElement: { dataset: {} } })
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
  })
  derived = await import('../derived-actions')
  ;({ useCatalogStore } = await import('../catalog'))
  ;({ useConfigStore } = await import('../config'))
  ;({ useRunStore } = await import('../run'))
  ;({ useUiStore } = await import('../ui'))
})

beforeEach(() => {
  useCatalogStore.setState({
    status: 'online',
    analyses: [
      { id: 'atlas', label: 'Branch atlas' },
      { id: 'continuation', label: 'Continuation' },
      { id: 'bifurcation_map', label: 'Bifurcation map' },
      { id: 'branch_reachability', label: 'Basin reachability', entryPoint: 'derived' },
      { id: 'tolerance_map', label: 'Tolerance regime map', entryPoint: 'derived' },
    ],
    optionSchema: [],
    systems: [system],
    selectedAnalysisId: 'atlas',
    selectedSystemId: 'henon',
  })
  useConfigStore.setState({ systemId: 'other', runConfig: {}, systemOptions: { stale: true }, fieldErrors: {} })
  useRunStore.setState({ phase: 'idle', session: atlasSession(), log: [], pendingDerivedFrom: null })
  useUiStore.setState({ toasts: [] })
})

describe('measureBasinReach', () => {
  it('is available for a completed atlas whose system supports branch_reachability', () => {
    expect(derived.measureBasinReachAvailable(atlasSession())).toBe(true)
  })

  it('is unavailable for an unsupported analysis type', () => {
    const s = atlasSession()
    s.analysisType = 'phase_portrait'
    expect(derived.measureBasinReachAvailable(s)).toBe(false)
  })

  it('is unavailable before the source run completes (no plot)', () => {
    const s = atlasSession()
    s.plot = null
    expect(derived.measureBasinReachAvailable(s)).toBe(false)
  })

  it('stages branch_reachability with carried config and provenance, without running', () => {
    derived.measureBasinReach()
    expect(useCatalogStore.getState().selectedAnalysisId).toBe('branch_reachability')
    expect(useConfigStore.getState().runConfig).toMatchObject({
      bifurcationParam: 'a',
      paramMin: 0.8,
      paramMax: 1.2,
      brSourceSessionId: 'source-atlas',
    })
    expect(useConfigStore.getState().systemOptions).toEqual({ gain: 20 })
    expect(useRunStore.getState().pendingDerivedFrom).toEqual({
      kind: 'branch-reachability',
      sourceSessionId: 'source-atlas',
      sourceLabel: 'Branch atlas — Hénon map',
      sourceAnalysisType: 'atlas',
    })
    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().log[0]?.message).toContain('Basin reachability staged')
  })

  it('does not stage while a run is in flight', () => {
    useRunStore.setState({ phase: 'running' })
    derived.measureBasinReach()
    expect(useCatalogStore.getState().selectedAnalysisId).toBe('atlas')
    expect(useRunStore.getState().pendingDerivedFrom).toBeNull()
  })
})

describe('propagateTolerances', () => {
  beforeEach(() => {
    useRunStore.setState({ phase: 'idle', session: mapSession(), log: [], pendingDerivedFrom: null })
  })

  it('is available only for a completed bifurcation_map', () => {
    expect(derived.propagateTolerancesAvailable(mapSession())).toBe(true)
    expect(derived.propagateTolerancesAvailable(atlasSession())).toBe(false)
  })

  it('stages tolerance_map carrying analysisParams and source id', () => {
    derived.propagateTolerances()
    expect(useCatalogStore.getState().selectedAnalysisId).toBe('tolerance_map')
    expect(useConfigStore.getState().runConfig).toMatchObject({
      analysisParams: { a: 1.0, b: 0.3 },
      tmSourceSessionId: 'source-map',
    })
    expect(Number(useConfigStore.getState().runConfig.tmToleranceAScale)).toBeCloseTo(0.0175)
    expect(Number(useConfigStore.getState().runConfig.tmToleranceBScale)).toBeCloseTo(0.005)
    expect(useRunStore.getState().pendingDerivedFrom).toEqual({
      kind: 'tolerance-map',
      sourceSessionId: 'source-map',
      sourceLabel: 'Bifurcation map — Hénon map',
      sourceAnalysisType: 'bifurcation_map',
    })
    expect(useRunStore.getState().phase).toBe('idle')
  })
})

describe('derivedProvenance', () => {
  it('extracts the two derived kinds and ignores others', () => {
    expect(
      derived.derivedProvenance({
        derivedFrom: {
          kind: 'branch-reachability',
          sourceSessionId: 's1',
          sourceLabel: 'Atlas — Hénon',
          sourceAnalysisType: 'atlas',
        },
      })?.kind,
    ).toBe('branch-reachability')
    expect(derived.derivedProvenance({ derivedFrom: { kind: 'robust-chaos-certificate' } })).toBeNull()
    expect(derived.derivedProvenance({})).toBeNull()
  })
})
