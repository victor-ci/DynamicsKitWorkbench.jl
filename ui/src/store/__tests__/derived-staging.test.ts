import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let derived: typeof import('../derived-actions')
let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let useRunStore: typeof import('../run').useRunStore
let useUiStore: typeof import('../ui').useUiStore
let adoptSession: typeof import('../session-actions').adoptSession

const system: SystemSpec = {
  id: 'henon',
  label: 'Hénon map',
  kind: 'discrete',
  supportedAnalyses: ['atlas', 'continuation', 'collocation', 'homoclinic', 'bifurcation_map', 'branch_reachability', 'tolerance_map', 'robust_chaos_region'],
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

function collocationSession(): SessionPayload {
  return {
    id: 'source-collocation',
    analysisType: 'collocation',
    systemKey: 'henon',
    systemLabel: 'Analytic saddle loop',
    paramNames: ['c', 'q', 'damping'],
    systemOptions: { gain: 20 },
    runConfig: {
      analysisParams: { c: -0.002, q: 1, damping: 0.4 },
      bifurcationParam: 'c',
      paramMin: -0.002,
      paramMax: -0.0002,
      collocationBothside: false,
    },
    plot: {
      kind: 'scatter',
      connectingOrbitSeedAvailable: true,
      pointData: { period: [6.0, 8.5, 7.0] },
    },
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
  ;({ adoptSession } = await import('../session-actions'))
})

beforeEach(() => {
  useCatalogStore.setState({
    status: 'online',
    analyses: [
      { id: 'atlas', label: 'Branch atlas' },
      { id: 'continuation', label: 'Continuation' },
      { id: 'collocation', label: 'Collocation orbits' },
      { id: 'homoclinic', label: 'Homoclinic locus', entryPoint: 'derived' },
      { id: 'bifurcation_map', label: 'Bifurcation map' },
      { id: 'branch_reachability', label: 'Basin reachability', entryPoint: 'derived' },
      { id: 'tolerance_map', label: 'Tolerance regime map', entryPoint: 'derived' },
      { id: 'robust_chaos_region', label: 'Robust-chaos regions', entryPoint: 'derived' },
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

  describe('continueSaddleLoop', () => {
    beforeEach(() => {
      useRunStore.setState({ phase: 'idle', session: collocationSession(), log: [], pendingDerivedFrom: null })
    })

    it('is available only for a completed collocation source with backend support', () => {
      expect(derived.continueSaddleLoopAvailable(collocationSession())).toBe(true)
      expect(derived.continueSaddleLoopAvailable(atlasSession())).toBe(false)
    })

    it('stages the second parameter around its source value and selects the longest-period orbit', () => {
      derived.continueSaddleLoop()
      expect(useCatalogStore.getState().selectedAnalysisId).toBe('homoclinic')
      expect(useConfigStore.getState().runConfig).toMatchObject({
        bifurcationParam: 'c',
        homoclinicParam: 'q',
        homoclinicMin: 0.9,
        homoclinicMax: 1.1,
        homoclinicSourceSessionId: 'source-collocation',
      })
      expect(useRunStore.getState().pendingDerivedFrom).toEqual({
        kind: 'homoclinic',
        sourceSessionId: 'source-collocation',
        sourceLabel: 'Collocation orbits — Analytic saddle loop',
        sourceAnalysisType: 'collocation',
      })
      expect(useRunStore.getState().phase).toBe('idle')
    })

    it('marks a cycle-connection source and stages a target collocation session', () => {
      derived.markCycleConnectionSource()
      expect(useRunStore.getState().pendingDerivedFrom).toMatchObject({
        kind: 'cycle-connection-source',
        sourceSessionId: 'source-collocation',
        sourceSystemKey: 'henon',
        sourceBifurcationParam: 'c',
      })

      const target = collocationSession()
      target.id = 'target-collocation'
      target.runConfig = {
        ...target.runConfig,
        analysisParams: { c: -0.002, q: 1.2, damping: 0.4 },
      }
      useRunStore.setState({ session: target })
      expect(derived.cycleConnectionTargetAvailable(target)).toBe(true)

      derived.continueCycleConnectionToTarget()
      expect(useCatalogStore.getState().selectedAnalysisId).toBe('homoclinic')
      expect(useConfigStore.getState().runConfig).toMatchObject({
        bifurcationParam: 'c',
        homoclinicParam: 'q',
        homoclinicConnectionKind: 'cycle_connection',
        homoclinicSourceSessionId: 'source-collocation',
        homoclinicTargetSessionId: 'target-collocation',
      })
      expect(useRunStore.getState().pendingDerivedFrom).toMatchObject({
        kind: 'cycle-connection',
        sourceSessionId: 'source-collocation',
        targetSessionId: 'target-collocation',
      })
    })

    it('keeps a marked source while loading a compatible target session', () => {
      derived.markCycleConnectionSource()
      const target = collocationSession()
      target.id = 'target-collocation'

      adoptSession(target, 'target cycle')

      expect(useRunStore.getState().session?.id).toBe('target-collocation')
      expect(useRunStore.getState().pendingDerivedFrom).toMatchObject({
        kind: 'cycle-connection-source',
        sourceSessionId: 'source-collocation',
      })
      expect(derived.cycleConnectionTargetAvailable(target)).toBe(true)
    })

    it('does not offer target staging for the marked source session itself', () => {
      derived.markCycleConnectionSource()
      expect(derived.cycleConnectionTargetAvailable(collocationSession())).toBe(false)
    })

    it('is unavailable when the collocation result has no finite orbit periods', () => {
      const empty = collocationSession()
      empty.plot = {
        kind: 'scatter',
        connectingOrbitSeedAvailable: true,
        pointData: { period: [] },
      } as SessionPayload['plot']
      expect(derived.continueSaddleLoopAvailable(empty)).toBe(false)
    })

    it('does not accept coercible non-number period values', () => {
      const malformed = collocationSession()
      malformed.plot = {
        kind: 'scatter',
        connectingOrbitSeedAvailable: true,
        pointData: { period: [true, '8.5'] },
      } as SessionPayload['plot']
      expect(derived.continueSaddleLoopAvailable(malformed)).toBe(false)
    })

    it('is unavailable for a collocation result without a stored seed', () => {
      const incomplete = collocationSession()
      delete (incomplete.plot as { connectingOrbitSeedAvailable?: boolean }).connectingOrbitSeedAvailable
      expect(derived.continueSaddleLoopAvailable(incomplete)).toBe(false)
    })

    it('reports an invalid source bifurcation parameter instead of staging', () => {
      const malformed = collocationSession()
      delete (malformed.runConfig as Record<string, unknown>).bifurcationParam
      useRunStore.setState({ session: malformed })

      derived.continueSaddleLoop()

      expect(useCatalogStore.getState().selectedAnalysisId).toBe('atlas')
      expect(useRunStore.getState().pendingDerivedFrom).toBeNull()
      expect(useRunStore.getState().log.at(-1)?.message).toContain(
        'source bifurcation parameter is missing or invalid',
      )
    })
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

describe('certifyRegions', () => {
  beforeEach(() => {
    useRunStore.setState({ phase: 'idle', session: mapSession(), log: [], pendingDerivedFrom: null })
  })

  it('is available only for completed bifurcation maps with advertised support', () => {
    expect(derived.certifyRegionsAvailable(mapSession())).toBe(true)
    expect(derived.certifyRegionsAvailable(atlasSession())).toBe(false)
    const noPlot = mapSession()
    noPlot.plot = null
    expect(derived.certifyRegionsAvailable(noPlot)).toBe(false)
    useCatalogStore.setState({
      systems: [{ ...system, supportedAnalyses: ['bifurcation_map'] }],
    })
    expect(derived.certifyRegionsAvailable(mapSession())).toBe(false)
  })

  it('stages robust_chaos_region with carried plane settings and provenance', () => {
    const s = mapSession()
    s.runConfig = {
      ...s.runConfig,
      mapAParam: 'a',
      mapBParam: 'b',
      mapMaxPeriod: 6,
      mapPrecision: 1e-5,
      mapInitialPoint: [0.1, 0.2],
      mapIterations: 320,
      mapAdaptiveTotalBudget: 512,
      rcrMaxAtlasSlices: 2,
      rcrMaxBasinKnots: 3,
      gridXSteps: 4,
      gridYSteps: 5,
      rcMinLyapunovPositiveFraction: 0.7,
    }
    useRunStore.setState({ session: s })

    derived.certifyRegions()

    expect(useCatalogStore.getState().selectedAnalysisId).toBe('robust_chaos_region')
    expect(useConfigStore.getState().runConfig).toMatchObject({
      analysisParams: { a: 1.0, b: 0.3 },
      mapAParam: 'a',
      mapBParam: 'b',
      mapAMin: 0,
      mapAMax: 1.4,
      mapASteps: 20,
      mapBMin: 0,
      mapBMax: 0.4,
      mapBSteps: 20,
      mapMaxPeriod: 6,
      mapPrecision: 1e-5,
      initialPoint: [0.1, 0.2],
      mapIterations: 320,
      mapSamplingMode: 'adaptive',
      mapAdaptiveTotalBudget: 512,
      atlasMaxPeriod: 6,
      basinsMaxPeriod: 6,
      basinsPrecision: 1e-5,
      rcrSliceAxis: 'b',
      rcrMaxAtlasSlices: 2,
      rcrMaxBasinKnots: 3,
      gridXSteps: 4,
      gridYSteps: 5,
      rcMinLyapunovPositiveFraction: 0.7,
    })
    expect(useRunStore.getState().pendingDerivedFrom).toEqual({
      kind: 'robust-chaos-region',
      sourceSessionId: 'source-map',
      sourceLabel: 'Bifurcation map — Hénon map',
      sourceAnalysisType: 'bifurcation_map',
    })
    expect(useRunStore.getState().phase).toBe('idle')
    expect(useRunStore.getState().log[0]?.message).toContain('Robust-chaos region certificate staged')
  })

  it('does not restage while a region certificate is already pending', () => {
    useRunStore.setState({
      pendingDerivedFrom: {
        kind: 'robust-chaos-region',
        sourceSessionId: 'source-map',
        sourceLabel: 'Bifurcation map — Hénon map',
        sourceAnalysisType: 'bifurcation_map',
      },
    })
    derived.certifyRegions()
    expect(useCatalogStore.getState().selectedAnalysisId).toBe('atlas')
  })
})

describe('derivedProvenance', () => {
  it('extracts supported derived kinds and ignores others', () => {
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
    expect(
      derived.derivedProvenance({
        derivedFrom: {
          kind: 'robust-chaos-region',
          sourceSessionId: 's3',
          sourceLabel: 'Bifurcation map — Hénon',
          sourceAnalysisType: 'bifurcation_map',
        },
      })?.kind,
    ).toBe('robust-chaos-region')
    expect(
      derived.derivedProvenance({
        derivedFrom: {
          kind: 'homoclinic',
          sourceSessionId: 's2',
          sourceLabel: 'Collocation — oscillator',
          sourceAnalysisType: 'collocation',
        },
      })?.kind,
    ).toBe('homoclinic')
    expect(derived.derivedProvenance({ derivedFrom: { kind: 'robust-chaos-certificate' } })).toBeNull()
    expect(derived.derivedProvenance({})).toBeNull()
  })
})
