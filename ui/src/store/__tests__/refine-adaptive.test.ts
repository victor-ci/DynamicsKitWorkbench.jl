import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let refineVisibleRegionAvailable: typeof import('../derived-actions').refineVisibleRegionAvailable
let refineVisibleRegionAdaptive: typeof import('../derived-actions').refineVisibleRegionAdaptive
let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let usePlotViewStore: typeof import('../plot-view').usePlotViewStore
let useRunStore: typeof import('../run').useRunStore
let useUiStore: typeof import('../ui').useUiStore

const system: SystemSpec = {
  id: 'logistic',
  label: 'Logistic map',
  kind: 'discrete',
  supportedAnalyses: ['bifurcation_map'],
  constructorOptions: [],
  analysisDefaults: {},
}

const baseSession: SessionPayload = {
  id: 'bmap-01',
  analysisType: 'bifurcation_map',
  systemKey: 'logistic',
  systemLabel: 'Logistic map',
  systemOptions: {},
  runConfig: {
    mapAMin: 2.0,
    mapAMax: 4.0,
    mapBMin: 0.1,
    mapBMax: 0.9,
    mapASteps: 20,
    mapBSteps: 20,
    mapSeedMode: 'fixed',
  },
  plot: { kind: 'heatmap' },
  analysisRuntimeMs: 100,
  cacheHit: false,
  history: [],
  currentSnapshot: null,
  previewSnapshot: null,
  savedFile: null,
  paramNames: ['a', 'b'],
  uiState: undefined,
}

const fullView = { x: [2.0, 4.0] as [number, number], y: [0.1, 0.9] as [number, number] }
const zoomedView = { x: [2.5, 3.5] as [number, number], y: [0.3, 0.7] as [number, number] }
const partialView = { x: [2.5, 3.5] as [number, number], y: [0.1, 0.9] as [number, number] }

beforeAll(async () => {
  vi.mock('../catalog', () => ({
    useCatalogStore: {
      getState: vi.fn(),
      subscribe: vi.fn(),
    },
    analysisLabel: (t: string) => t,
  }))
  vi.mock('../config', () => ({
    useConfigStore: {
      getState: vi.fn(),
    },
  }))
  vi.mock('../plot-view', () => ({
    usePlotViewStore: {
      getState: vi.fn(),
      subscribe: vi.fn(),
    },
  }))
  vi.mock('../run', () => ({
    useRunStore: {
      getState: vi.fn(),
      subscribe: vi.fn(),
    },
  }))
  vi.mock('../ui', () => ({
    useUiStore: {
      getState: vi.fn(),
      subscribe: vi.fn(),
    },
  }))
  vi.mock('../run-action', () => ({
    startAnalysisRun: vi.fn(),
  }))
  const m = await import('../derived-actions')
  refineVisibleRegionAvailable = m.refineVisibleRegionAvailable
  refineVisibleRegionAdaptive = m.refineVisibleRegionAdaptive
  useCatalogStore = (await import('../catalog')).useCatalogStore
  useConfigStore = (await import('../config')).useConfigStore
  usePlotViewStore = (await import('../plot-view')).usePlotViewStore
  useRunStore = (await import('../run')).useRunStore
  useUiStore = (await import('../ui')).useUiStore
})

beforeEach(() => {
  vi.clearAllMocks()
})

describe('refineVisibleRegionAvailable', () => {
  it('returns false when session is null', () => {
    expect(refineVisibleRegionAvailable(null, zoomedView)).toBe(false)
  })

  it('returns false for non-bifurcation_map analyses', () => {
    const session = { ...baseSession, analysisType: 'atlas' }
    expect(refineVisibleRegionAvailable(session, zoomedView)).toBe(false)
  })

  it('returns false when view is unzoomed (full range)', () => {
    expect(refineVisibleRegionAvailable(baseSession, fullView)).toBe(false)
  })

  it('returns false when only one axis is zoomed', () => {
    expect(refineVisibleRegionAvailable(baseSession, partialView)).toBe(false)
  })

  it('returns true when both axes are strictly zoomed', () => {
    expect(refineVisibleRegionAvailable(baseSession, zoomedView)).toBe(true)
  })

  it('returns false when no stored map bounds', () => {
    const session = { ...baseSession, runConfig: {} }
    expect(refineVisibleRegionAvailable(session, zoomedView)).toBe(false)
  })

  it('returns false for reversed x axis', () => {
    const reversedX = { x: [3.5, 2.5] as [number, number], y: [0.3, 0.7] as [number, number] }
    expect(refineVisibleRegionAvailable(baseSession, reversedX)).toBe(false)
  })

  it('returns false for reversed y axis', () => {
    const reversedY = { x: [2.5, 3.5] as [number, number], y: [0.7, 0.3] as [number, number] }
    expect(refineVisibleRegionAvailable(baseSession, reversedY)).toBe(false)
  })

  it('returns false when view x range is entirely outside stored map bounds', () => {
    const outside = { x: [5.0, 6.0] as [number, number], y: [0.3, 0.7] as [number, number] }
    expect(refineVisibleRegionAvailable(baseSession, outside)).toBe(false)
  })

  it('returns false when x has non-finite value', () => {
    const nonFinite = { x: [NaN, 3.5] as [number, number], y: [0.3, 0.7] as [number, number] }
    expect(refineVisibleRegionAvailable(baseSession, nonFinite)).toBe(false)
  })

  it('returns false when y has Infinity', () => {
    const infView = { x: [2.5, 3.5] as [number, number], y: [0.3, Infinity] as [number, number] }
    expect(refineVisibleRegionAvailable(baseSession, infView)).toBe(false)
  })

})

describe('refineVisibleRegionAdaptive', () => {
  function setupMocks(session: SessionPayload, view = zoomedView) {
    const addLog = vi.fn()
    const toast = vi.fn()
    const adoptRunConfig = vi.fn()
    const adoptSystemOptions = vi.fn()
    const setOption = vi.fn()
    const reset = vi.fn()
    const selectSystem = vi.fn()
    const selectAnalysis = vi.fn()
    ;(useRunStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      session,
      phase: 'idle',
      addLog,
      setPendingDerivedFrom: vi.fn(),
    })
    ;(usePlotViewStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      x: view.x,
      y: view.y,
      reset,
    })
    ;(useCatalogStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      systems: [system],
      selectSystem,
      selectAnalysis,
      optionSchema: [],
    })
    ;(useConfigStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      adoptRunConfig,
      adoptSystemOptions,
      setOption,
    })
    ;(useUiStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({ toast })
    const setPendingDerivedFrom = vi.fn()
    ;(useRunStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      session,
      phase: 'idle',
      addLog,
      setPendingDerivedFrom,
    })
    return { addLog, toast, adoptRunConfig, setOption, reset, setPendingDerivedFrom }
  }

  it('stages bifurcation_map with adaptive mode and zoomed bounds', () => {
    const { adoptRunConfig, setPendingDerivedFrom } = setupMocks(baseSession)
    refineVisibleRegionAdaptive()
    expect(adoptRunConfig).toHaveBeenCalledOnce()
    const carried = adoptRunConfig.mock.calls[0][1] as Record<string, unknown>
    expect(carried.mapSamplingMode).toBe('adaptive')
    expect(carried.mapAMin).toBeCloseTo(2.5)
    expect(carried.mapAMax).toBeCloseTo(3.5)
    expect(carried.mapBMin).toBeCloseTo(0.3)
    expect(carried.mapBMax).toBeCloseTo(0.7)
    expect(carried.mapSeedMode).toBe('fixed')
    expect(typeof carried.mapAdaptiveTotalBudget).toBe('number')
    expect(carried.mapAdaptiveTotalBudget as number).toBeGreaterThanOrEqual(1024)
    expect(setPendingDerivedFrom).toHaveBeenCalledWith(expect.objectContaining({
      kind: 'adaptive-map-refinement',
      sourceSessionId: baseSession.id,
    }))
  })

  it('never stages a budget below a very large coarse grid', () => {
    const session = {
      ...baseSession,
      runConfig: { ...baseSession.runConfig, mapASteps: 200, mapBSteps: 200 },
    }
    const { adoptRunConfig } = setupMocks(session)
    refineVisibleRegionAdaptive()
    const carried = adoptRunConfig.mock.calls[0][1] as Record<string, unknown>
    expect(carried.mapAdaptiveTotalBudget).toBe(40_401)
  })

  it('does nothing when run phase is not idle', () => {
    const addLog = vi.fn()
    ;(useRunStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({
      session: baseSession,
      phase: 'running',
      addLog,
    })
    ;(usePlotViewStore.getState as ReturnType<typeof vi.fn>).mockReturnValue({ x: zoomedView.x, y: zoomedView.y })
    refineVisibleRegionAdaptive()
    expect(addLog).not.toHaveBeenCalled()
  })

  it('does nothing when not both axes are zoomed', () => {
    const { addLog } = setupMocks(baseSession, fullView)
    refineVisibleRegionAdaptive()
    expect(addLog).not.toHaveBeenCalled()
  })
})
