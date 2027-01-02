import { beforeAll, expect, it, vi } from 'vitest'
import type { SessionPayload, SystemSpec } from '../../api/types'

let adoptSession: typeof import('../session-actions').adoptSession
let buildRunRequest: typeof import('../run-action').buildRunRequest
let useCatalogStore: typeof import('../catalog').useCatalogStore

const system: SystemSpec = {
  id: 'henon',
  label: 'Hénon map',
  kind: 'discrete',
  supportedAnalyses: ['brute_force'],
  constructorOptions: [{ name: 'b', default: 0.3 }],
  analysisDefaults: {},
}

beforeAll(async () => {
  vi.stubGlobal('window', { matchMedia: () => ({ matches: false }) })
  vi.stubGlobal('document', { documentElement: { dataset: {} } })
  vi.stubGlobal('localStorage', { getItem: () => null, setItem: () => undefined })
  ;({ adoptSession } = await import('../session-actions'))
  ;({ buildRunRequest } = await import('../run-action'))
  ;({ useCatalogStore } = await import('../catalog'))
})

it('runs a loaded session again with its own system options', () => {
  useCatalogStore.setState({
    systems: [system],
    analyses: [{ id: 'brute_force', label: 'Bifurcation diagram' }],
    optionSchema: [],
  })

  adoptSession(
    {
      id: 'loaded',
      analysisType: 'brute_force',
      systemKey: 'henon',
      systemOptions: { b: 0.2 },
      runConfig: {},
    } as SessionPayload,
    'saved run',
  )

  expect(buildRunRequest()).toMatchObject({ systemKey: 'henon', systemOptions: { b: 0.2 } })
})
