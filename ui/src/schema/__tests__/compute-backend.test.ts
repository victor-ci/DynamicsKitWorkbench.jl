import { describe, expect, it } from 'vitest'
import {
  computeBackendTelemetryNote,
  gpuAvailabilityStatus,
  gpuEligibleAnalyses,
  gpuEligibleAnalysesCopy,
} from '../compute-backend'
import type { ComputeCapabilities } from '../../api/types'
import type { AnalysisOptionDescriptor } from '../types'

// Mirrors the real schema shape (see src/server/schema.jl and
// schema-utils.test.ts's "duplicate-key descriptor pair" case): one unrestricted descriptor for
// map/basins, one systemKinds=["discrete"] descriptor for the discrete-only Lyapunov field.
const COMPUTE_BACKEND_SCHEMA: AnalysisOptionDescriptor[] = [
  { key: 'computeBackend', type: 'select', appliesTo: ['bifurcation_map', 'basins'], default: 'cpu' },
  { key: 'computeBackend', type: 'select', appliesTo: ['lyapunov_field'], systemKinds: ['discrete'], default: 'cpu' },
]

const labelFor = (id: string) =>
  ({ bifurcation_map: 'Bifurcation map', basins: 'Basins of attraction', lyapunov_field: 'Lyapunov field' })[id] ?? id

describe('gpuEligibleAnalyses / gpuEligibleAnalysesCopy', () => {
  it('derives eligible analyses from the schema instead of a hand-written list', () => {
    const eligible = gpuEligibleAnalyses(COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(eligible.map((e) => e.id).sort()).toEqual(['basins', 'bifurcation_map', 'lyapunov_field'])
  })

  it('carries the systemKinds restriction through for the discrete-only entry', () => {
    const eligible = gpuEligibleAnalyses(COMPUTE_BACKEND_SCHEMA, labelFor)
    const field = eligible.find((e) => e.id === 'lyapunov_field')
    expect(field?.systemKinds).toEqual(['discrete'])
    const map = eligible.find((e) => e.id === 'bifurcation_map')
    expect(map?.systemKinds).toBeUndefined()
  })

  it('never lists an analysis absent from every computeBackend descriptor', () => {
    const eligible = gpuEligibleAnalyses(COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(eligible.some((e) => e.id === 'codim2_curves')).toBe(false)
    expect(eligible.some((e) => e.id === 'atlas')).toBe(false)
  })

  it('renders catalog labels with a qualifier only for the systemKinds-restricted entry', () => {
    const copy = gpuEligibleAnalysesCopy(COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(copy).toContain('Bifurcation map')
    expect(copy).toContain('Basins of attraction')
    expect(copy).toContain('Lyapunov field (discrete systems only)')
  })

  it('reflects a schema change automatically — no separate list to fall out of sync', () => {
    const shrunk = COMPUTE_BACKEND_SCHEMA.filter((d) => !d.appliesTo?.includes('basins'))
    const copy = gpuEligibleAnalysesCopy(shrunk, labelFor)
    expect(copy).not.toContain('Basins')
  })
})

describe('gpuAvailabilityStatus', () => {
  it('states no GPU is detected without disabling the preference', () => {
    const status = gpuAvailabilityStatus({ availableGpuBackends: [], gpuAvailable: false }, COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(status).toContain('No compatible GPU backend detected')
    expect(status).not.toMatch(/metal/i)
  })

  it('handles an undefined capabilities payload the same as "none detected"', () => {
    expect(gpuAvailabilityStatus(undefined, COMPUTE_BACKEND_SCHEMA, labelFor)).toContain('No compatible GPU backend detected')
  })

  it('lists detected vendors uppercased and names the eligible analyses from the schema', () => {
    const caps: ComputeCapabilities = { availableGpuBackends: ['cuda'], gpuAvailable: true }
    const status = gpuAvailabilityStatus(caps, COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(status).toContain('CUDA')
    expect(status).toContain('Bifurcation map')
    expect(status).toContain('Basins of attraction')
    expect(status).toContain('Lyapunov field (discrete systems only)')
  })

  it('never implies a speedup or claims Metal works', () => {
    const caps: ComputeCapabilities = { availableGpuBackends: ['cuda', 'amdgpu'], gpuAvailable: true }
    const status = gpuAvailabilityStatus(caps, COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(status.toLowerCase()).not.toContain('faster')
    expect(status.toLowerCase()).not.toContain('speedup')
    expect(status).toContain('CUDA, AMDGPU')
  })

  it('treats an empty vendor list as unavailable even if gpuAvailable were inconsistently true', () => {
    // Defensive: the server should never send this combination, but the copy must not crash or
    // claim a vendor when the list is empty.
    const status = gpuAvailabilityStatus({ availableGpuBackends: [], gpuAvailable: true }, COMPUTE_BACKEND_SCHEMA, labelFor)
    expect(status).toContain('No compatible GPU backend detected')
  })
})

describe('computeBackendTelemetryNote', () => {
  it('is empty for the default/unremarkable cpu backend', () => {
    expect(computeBackendTelemetryNote('cpu')).toBe('')
    expect(computeBackendTelemetryNote(undefined)).toBe('')
    expect(computeBackendTelemetryNote(null)).toBe('')
  })

  it('names the vendor uppercased for a GPU-computed result', () => {
    expect(computeBackendTelemetryNote('cuda')).toBe('GPU: CUDA')
    expect(computeBackendTelemetryNote('amdgpu')).toBe('GPU: AMDGPU')
  })
})
