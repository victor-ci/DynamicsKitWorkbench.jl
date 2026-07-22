import { describe, expect, it } from 'vitest'
import {
  applicableOptionDescriptors,
  formatSchemaInputValue,
  optionDescriptorApplies,
  optionDescriptorMatchesContext,
  parseSchemaInputValue,
  schemaDefaultRunConfig,
  schemaInputValid,
  visibleOptionFieldIds,
  visibleOptionGroups,
} from '../schema-utils'
import type { AnalysisOptionDescriptor } from '../types'

const schema: AnalysisOptionDescriptor[] = [
  { key: 'solver', type: 'select', group: 'solver', fieldId: 'solverField', appliesTo: ['atlas'], systemKinds: ['continuous'], default: 'auto' },
  { key: 'mapSeedMode', type: 'select', group: 'map', fieldId: 'mapSeedModeField', appliesTo: ['bifurcation_map'], default: 'fixed' },
  { key: 'mapNeighborTransient', type: 'optional_nonnegative_int', group: 'map', fieldId: 'mapNeighborTransientField', appliesTo: ['bifurcation_map'], dependsOn: { key: 'mapSeedMode', equals: 'neighbor_accelerated' } },
  { key: 'periods', type: 'csv_int', group: 'analysis', fieldId: 'periodsField', appliesTo: ['atlas'], default: [1, 2] },
]

describe('schema-utils (ported from src/frontend)', () => {
  it('builds default run configs with kind-specific visibility-independent defaults', () => {
    expect(schemaDefaultRunConfig(schema, 'continuous')).toEqual({
      solver: 'auto',
      mapSeedMode: 'fixed',
      mapNeighborTransient: undefined,
      periods: [1, 2],
    })
  })

  it('filters option visibility by analysis, system kind, and dependencies', () => {
    expect(visibleOptionFieldIds(schema, 'atlas', 'continuous', {})).toEqual(['solverField', 'periodsField'])
    expect(visibleOptionGroups(schema, 'atlas', 'continuous', {})).toEqual(['solver', 'analysis'])
    expect(visibleOptionFieldIds(schema, 'bifurcation_map', 'continuous', { mapSeedMode: 'neighbor_accelerated' }))
      .toEqual(['mapSeedModeField', 'mapNeighborTransientField'])
  })

  it('evaluates descriptor applicability directly', () => {
    expect(optionDescriptorApplies(schema[0], 'atlas', 'continuous')).toBe(true)
    expect(optionDescriptorApplies(schema[0], 'atlas', 'discrete')).toBe(false)
    expect(optionDescriptorMatchesContext(schema[0], 'atlas', undefined)).toBe(false)
    expect(optionDescriptorApplies(schema[2], 'bifurcation_map', 'continuous', { mapSeedMode: 'fixed' })).toBe(false)
    expect(optionDescriptorMatchesContext(schema[2], 'bifurcation_map', 'continuous')).toBe(true)
  })

  it('returns only descriptors that apply to the selected analysis context', () => {
    expect(applicableOptionDescriptors(schema, 'atlas', 'continuous', {}).map((item) => item.key))
      .toEqual(['solver', 'periods'])
    expect(applicableOptionDescriptors(schema, 'bifurcation_map', 'continuous', { mapSeedMode: 'fixed' }).map((item) => item.key))
      .toEqual(['mapSeedMode'])
  })

  it('formats and parses optional numeric and CSV-backed controls', () => {
    expect(formatSchemaInputValue(schema[3], [1, 2, 4])).toBe('1, 2, 4')
    expect(parseSchemaInputValue(schema[3], '1, 2, 4')).toEqual([1, 2, 4])
    expect(parseSchemaInputValue(schema[2], '0')).toBe(0)
    expect(parseSchemaInputValue(schema[2], '')).toBeUndefined()
    expect(formatSchemaInputValue({ key: 'searchMin', type: 'vector' }, [1, 2, 3])).toBe('1, 2, 3')
    expect(parseSchemaInputValue({ key: 'searchMin', type: 'vector' }, '1, 2, 3')).toBe('1, 2, 3')
    expect(formatSchemaInputValue({ key: 'mapSeeds', type: 'matrix' }, [[1, 2], [3, 4]])).toBe('1, 2; 3, 4')
    expect(parseSchemaInputValue({ key: 'mapSeeds', type: 'matrix' }, '1, 2; 3, 4')).toBe('1, 2; 3, 4')
  })

  it('validates raw text before commit', () => {
    expect(schemaInputValid({ key: 'x', type: 'number' }, '1e-3')).toBe(true)
    expect(schemaInputValid({ key: 'x', type: 'number' }, '')).toBe(false)
    expect(schemaInputValid({ key: 'x', type: 'number' }, 'abc')).toBe(false)
    expect(schemaInputValid({ key: 'x', type: 'int' }, '3.5')).toBe(false)
    expect(schemaInputValid({ key: 'x', type: 'int' }, '4')).toBe(true)
    expect(schemaInputValid({ key: 'x', type: 'optional_number' }, '')).toBe(true)
    expect(schemaInputValid({ key: 'x', type: 'optional_positive_int' }, '0')).toBe(false)
    expect(schemaInputValid({ key: 'x', type: 'optional_positive_int' }, '2')).toBe(true)
    expect(schemaInputValid({ key: 'x', type: 'csv_int' }, '1, 2, 4')).toBe(true)
    expect(schemaInputValid({ key: 'x', type: 'csv_int' }, '1, a')).toBe(false)
    expect(schemaInputValid({ key: 'x', type: 'vector' }, 'anything')).toBe(true)
  })

  it('resolves a duplicate-key descriptor pair by systemKinds, like the real computeBackend schema', () => {
    // `computeBackend` is served as two descriptors sharing one key — one unrestricted entry
    // for map/basins (GPU-capable on both system kinds) and one systemKinds=["discrete"] entry for
    // lyapunov_field (GPU-capable on DiscreteMap only). Exactly one must ever apply for a given
    // (analysisType, systemKind) context.
    const computeBackendSchema: AnalysisOptionDescriptor[] = [
      { key: 'computeBackend', type: 'select', group: 'solver', fieldId: 'computeBackendField', appliesTo: ['bifurcation_map', 'basins'], default: 'cpu', options: [{ value: 'cpu' }, { value: 'auto' }] },
      { key: 'computeBackend', type: 'select', group: 'solver', fieldId: 'computeBackendField', appliesTo: ['lyapunov_field'], systemKinds: ['discrete'], default: 'cpu', options: [{ value: 'cpu' }, { value: 'auto' }] },
    ]
    expect(applicableOptionDescriptors(computeBackendSchema, 'bifurcation_map', 'continuous', {}).map((d) => d.key)).toEqual(['computeBackend'])
    expect(applicableOptionDescriptors(computeBackendSchema, 'bifurcation_map', 'discrete', {}).map((d) => d.key)).toEqual(['computeBackend'])
    expect(applicableOptionDescriptors(computeBackendSchema, 'basins', 'continuous', {}).map((d) => d.key)).toEqual(['computeBackend'])
    expect(applicableOptionDescriptors(computeBackendSchema, 'lyapunov_field', 'discrete', {}).map((d) => d.key)).toEqual(['computeBackend'])
    // ContinuousODE lyapunov_field has no GPU-capable implementation: neither descriptor applies,
    // so the field is hidden entirely rather than offering a control that could never do anything.
    expect(applicableOptionDescriptors(computeBackendSchema, 'lyapunov_field', 'continuous', {})).toEqual([])
    // codim2_curves shares the map runner internally but is not in either appliesTo list.
    expect(applicableOptionDescriptors(computeBackendSchema, 'codim2_curves', 'discrete', {})).toEqual([])
    // A single visible field id either way — never a duplicate rendered control.
    expect(visibleOptionFieldIds(computeBackendSchema, 'bifurcation_map', 'discrete', {})).toEqual(['computeBackendField'])

    // Defaults resolve identically regardless of which of the two descriptors is iterated last.
    expect(schemaDefaultRunConfig(computeBackendSchema, 'discrete').computeBackend).toBe('cpu')
    expect(schemaDefaultRunConfig(computeBackendSchema, 'continuous').computeBackend).toBe('cpu')
  })
})
