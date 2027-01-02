import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let useRunStore: typeof import('../run').useRunStore
let useSliceStore: typeof import('../slice').useSliceStore
let sliceGridFromSession: typeof import('../slice').sliceGridFromSession

const system: SystemSpec = {
  id: 'henon',
  label: 'Hénon map',
  kind: 'discrete',
  supportedAnalyses: ['bifurcation_map', 'brute_force', 'continuation', 'atlas'],
  constructorOptions: [],
  analysisDefaults: {
    analysisParams: { a: 1, b: 0.3 },
    bfSteps: 120,
    periods: [1],
  },
} as SystemSpec

function heatmapSession(id = 'map-1'): SessionPayload {
  return {
    id,
    analysisType: 'bifurcation_map',
    systemKey: 'henon',
    systemLabel: 'Hénon map',
    runConfig: {
      analysisParams: { a: 1, b: 0.3 },
      mapAParam: 'a',
      mapBParam: 'b',
      mapAMin: 0,
      mapAMax: 1,
      mapBMin: 0,
      mapBMax: 0.4,
    },
    plot: {
      kind: 'heatmap',
      x: [0, 0.5, 1],
      y: [0, 0.2, 0.4],
      z: [
        [1, 1, 0],
        [2, 2, 0],
        [4, 4, 0],
      ],
    },
    uiState: {},
  } as SessionPayload
}

function adaptiveSession(id = 'adaptive-map'): SessionPayload {
  return {
    ...heatmapSession(id),
    plot: {
      kind: 'adaptiveHeatmap',
      raster: {
        x: [0, 0.5, 1],
        y: [0, 0.2, 0.4],
        z: [
          [1, 1, 0],
          [2, 2, 0],
          [3, 3, 0],
        ],
        categoryTable: [
          { code: 0, statusCode: 0, period: 0, label: 'Unknown', statusCategory: 'unknown' },
          { code: 1, statusCode: 1, period: 1, label: 'Period 1', statusCategory: 'periodic' },
          { code: 2, statusCode: 1, period: 2, label: 'Period 2', statusCategory: 'periodic' },
          { code: 3, statusCode: 1, period: 4, label: 'Period 4', statusCategory: 'periodic' },
        ],
        lodMeta: {
          rasterW: 3,
          rasterH: 3,
          originalLeafCount: 9,
          maxDepthReached: 1,
          maxDepthAllowed: 2,
          latticeW: 3,
          latticeH: 3,
          aggregated: false,
          storedResultStatus: 'complete',
        },
      },
      boundarySegments: {
        a: [],
        b: [],
        ambiguity: [],
        kaCode: [],
        kaPeriod: [],
        kbCode: [],
        kbPeriod: [],
        renderedCount: 0,
        originalCount: 0,
        capApplied: false,
      },
    },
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
  ;({ useCatalogStore } = await import('../catalog'))
  ;({ useConfigStore } = await import('../config'))
  ;({ useRunStore } = await import('../run'))
  ;({ useSliceStore, sliceGridFromSession } = await import('../slice'))
})

beforeEach(() => {
  useCatalogStore.setState({
    status: 'online',
    analyses: [
      { id: 'bifurcation_map', label: 'Bifurcation map', capabilities: { supportsSlice: true } },
      { id: 'brute_force', label: 'Bifurcation diagram' },
      { id: 'continuation', label: 'Continuation' },
      { id: 'atlas', label: 'Branch atlas' },
    ],
    optionSchema: [],
    systems: [system],
    selectedAnalysisId: 'bifurcation_map',
    selectedSystemId: 'henon',
  })
  useConfigStore.setState({ systemId: 'henon', runConfig: {}, systemOptions: {}, fieldErrors: {} })
  useRunStore.setState({ phase: 'idle', session: heatmapSession(), log: [], pendingDerivedFrom: null })
  useSliceStore.setState({
    orientation: 'sweepA',
    fixedSessionId: null,
    fixedValue: null,
    target: 'brute_force',
    useZoom: false,
    forwardId: null,
    forwardLabel: '',
    forwardDerivedFrom: null,
    busyNav: false,
  })
})

describe('slice store', () => {
  it('scopes a clicked slice line to the map session that created it', () => {
    useSliceStore.getState().setFromClick(0.5, 0.2)
    expect(useSliceStore.getState().activeFixedValue('map-1')).toBe(0.2)

    useRunStore.setState({ session: heatmapSession('map-2') })
    expect(useSliceStore.getState().activeFixedValue('map-2')).toBeNull()

    useSliceStore.getState().runSlice(false)
    expect(useCatalogStore.getState().selectedAnalysisId).toBe('bifurcation_map')
    expect(useRunStore.getState().pendingDerivedFrom).toBeNull()
  })

  it('clears the active fixed value explicitly', () => {
    useSliceStore.getState().setFromClick(0.5, 0.2)
    useSliceStore.getState().clearFixedValue()

    expect(useSliceStore.getState().activeFixedValue('map-1')).toBeNull()
    expect(useSliceStore.getState().fixedSessionId).toBeNull()
  })

  it('extracts periods from adaptive heatmap category codes', () => {
    expect(sliceGridFromSession(adaptiveSession()).z).toEqual([
      [1, 1, 0],
      [2, 2, 0],
      [4, 4, 0],
    ])
  })

  it('returns an empty grid for unsupported plot kinds', () => {
    expect(sliceGridFromSession({
      ...heatmapSession(),
      plot: { kind: 'scatter' },
    } as SessionPayload)).toEqual({ x: [], y: [], z: [] })
  })

  it('keeps the system, its options and the initial point of the map', () => {
    const withOption = { ...system, constructorOptions: [{ name: 'b', default: 0.3 }] } as SystemSpec
    useCatalogStore.setState({ systems: [withOption] })
    useRunStore.setState({ session: { ...heatmapSession(), systemOptions: { b: 0.2 } } as SessionPayload })
    useRunStore.getState().session!.runConfig!.mapInitialPoint = [0.3, 0.4]
    useCatalogStore.setState({ selectedSystemId: 'another' })
    useSliceStore.getState().setFromClick(0.5, 0.2)

    useSliceStore.getState().runSlice(false)

    expect(useCatalogStore.getState().selectedSystemId).toBe(system.id)
    expect(useConfigStore.getState().systemOptions).toEqual({ b: 0.2 })
    expect(useConfigStore.getState().runConfig.initialPoint).toEqual([0.3, 0.4])
  })

  it('stages an atlas slice from adaptive-map raster data', () => {
    useRunStore.setState({ session: adaptiveSession() })
    useSliceStore.setState({ target: 'atlas' })
    useSliceStore.getState().setFromClick(0.5, 0.2)

    useSliceStore.getState().runSlice(false)

    expect(useCatalogStore.getState().selectedAnalysisId).toBe('atlas')
    expect(useConfigStore.getState().runConfig).toMatchObject({
      bifurcationParam: 'a',
      paramMin: 0,
      paramMax: 1,
      analysisParams: { a: 1, b: 0.2 },
      periods: [2],
      atlasMaxPeriod: 2,
    })
    expect(useRunStore.getState().pendingDerivedFrom).toMatchObject({
      sourceMapSessionId: 'adaptive-map',
      targetAnalysis: 'atlas',
    })
  })
})
