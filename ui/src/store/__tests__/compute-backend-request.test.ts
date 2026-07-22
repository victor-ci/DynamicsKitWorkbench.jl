// Feedback under test: `computeBackend` must reach a run/cache-clear request only for analysis +
// system-kind combinations the schema actually offers it for, regardless of what value happens to
// be sitting in the Configure store's `runConfig` (seeded once per system, not reset on every
// analysis switch — see `systemDefaults()` in ../config.ts).
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import type { AnalysisSpec, SystemSpec } from '../../api/types'
import type { AnalysisOptionDescriptor } from '../../schema/types'

let useCatalogStore: typeof import('../catalog').useCatalogStore
let useConfigStore: typeof import('../config').useConfigStore
let useUiStore: typeof import('../ui').useUiStore
let buildRunRequest: typeof import('../run-action').buildRunRequest

// Mirrors the real schema: computeBackend is offered for bifurcation_map/basins on either system
// kind, and for lyapunov_field on discrete systems only; atlas never offers it.
const OPTION_SCHEMA: AnalysisOptionDescriptor[] = [
  { key: 'computeBackend', type: 'select', appliesTo: ['bifurcation_map', 'basins'], default: 'cpu' },
  { key: 'computeBackend', type: 'select', appliesTo: ['lyapunov_field'], systemKinds: ['discrete'], default: 'cpu' },
  { key: 'mapAMin', type: 'number', appliesTo: ['bifurcation_map', 'basins', 'lyapunov_field'], default: 0 },
  { key: 'atlasMaxPeriod', type: 'int', appliesTo: ['atlas'], default: 8 },
]

const discreteSystem: SystemSpec = { id: 'henon', label: 'Hénon map', kind: 'discrete' } as SystemSpec
const continuousSystem: SystemSpec = { id: 'vilnius', label: 'Vilnius oscillator', kind: 'continuous' } as SystemSpec

const analyses: AnalysisSpec[] = [
  { id: 'atlas', label: 'Branch atlas' } as AnalysisSpec,
  { id: 'bifurcation_map', label: 'Bifurcation map' } as AnalysisSpec,
  { id: 'lyapunov_field', label: 'Lyapunov field' } as AnalysisSpec,
]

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
  ;({ useUiStore } = await import('../ui'))
  ;({ buildRunRequest } = await import('../run-action'))
})

beforeEach(() => {
  useCatalogStore.setState({
    status: 'online',
    analyses,
    optionSchema: OPTION_SCHEMA,
    systems: [discreteSystem, continuousSystem],
    selectedAnalysisId: 'atlas',
    selectedSystemId: 'henon',
  })
})

describe('buildRunRequest strips inapplicable computeBackend', () => {
  it('omits a leftover computeBackend when the selected analysis never offers it', () => {
    useCatalogStore.setState({ selectedAnalysisId: 'atlas', selectedSystemId: 'henon' })
    useConfigStore.setState({
      systemId: 'henon',
      runConfig: { computeBackend: 'cuda', atlasMaxPeriod: 4 },
      systemOptions: {},
      fieldErrors: {},
    })
    const request = buildRunRequest()
    expect(request).not.toBeNull()
    expect(request?.runConfig).not.toHaveProperty('computeBackend')
    expect(request?.runConfig.atlasMaxPeriod).toBe(4)
  })

  it('keeps an explicit computeBackend for an eligible analysis on an eligible system kind', () => {
    useCatalogStore.setState({ selectedAnalysisId: 'bifurcation_map', selectedSystemId: 'henon' })
    useConfigStore.setState({
      systemId: 'henon',
      runConfig: { computeBackend: 'cuda', mapAMin: 0.1 },
      systemOptions: {},
      fieldErrors: {},
    })
    const request = buildRunRequest()
    expect(request?.runConfig.computeBackend).toBe('cuda')
  })

  it('omits computeBackend for lyapunov_field on a continuous system (discrete-only descriptor)', () => {
    useCatalogStore.setState({ selectedAnalysisId: 'lyapunov_field', selectedSystemId: 'vilnius' })
    useConfigStore.setState({
      systemId: 'vilnius',
      runConfig: { computeBackend: 'cuda', mapAMin: 0.1 },
      systemOptions: {},
      fieldErrors: {},
    })
    const request = buildRunRequest()
    expect(request?.runConfig).not.toHaveProperty('computeBackend')
  })

  it('keeps computeBackend for lyapunov_field on a discrete system', () => {
    useCatalogStore.setState({ selectedAnalysisId: 'lyapunov_field', selectedSystemId: 'henon' })
    useConfigStore.setState({
      systemId: 'henon',
      runConfig: { computeBackend: 'auto', mapAMin: 0.1 },
      systemOptions: {},
      fieldErrors: {},
    })
    const request = buildRunRequest()
    expect(request?.runConfig.computeBackend).toBe('auto')
  })

  it('re-excludes computeBackend after switching back from an eligible to an ineligible analysis', () => {
    // Same runConfig object throughout — the store never resets it on an analysis switch (see
    // systemDefaults() in ../config.ts) — only the selected analysis changes.
    useConfigStore.setState({
      systemId: 'henon',
      runConfig: { computeBackend: 'cuda', mapAMin: 0.1, atlasMaxPeriod: 4 },
      systemOptions: {},
      fieldErrors: {},
    })
    useCatalogStore.setState({ selectedAnalysisId: 'bifurcation_map', selectedSystemId: 'henon' })
    expect(buildRunRequest()?.runConfig.computeBackend).toBe('cuda')

    useCatalogStore.setState({ selectedAnalysisId: 'atlas' })
    expect(buildRunRequest()?.runConfig).not.toHaveProperty('computeBackend')

    useCatalogStore.setState({ selectedAnalysisId: 'bifurcation_map' })
    expect(buildRunRequest()?.runConfig.computeBackend).toBe('cuda')
  })
})

describe('systemDefaults seeds computeBackend from the persisted Settings default', () => {
  it('seeds "auto" when the global GPU preference is on, "cpu" otherwise', () => {
    useUiStore.setState({ gpuDefault: true })
    useConfigStore.getState().initFromSystem(discreteSystem, OPTION_SCHEMA)
    expect(useConfigStore.getState().runConfig.computeBackend).toBe('auto')

    useUiStore.setState({ gpuDefault: false })
    useConfigStore.getState().initFromSystem(continuousSystem, OPTION_SCHEMA)
    expect(useConfigStore.getState().runConfig.computeBackend).toBe('cpu')
  })
})
