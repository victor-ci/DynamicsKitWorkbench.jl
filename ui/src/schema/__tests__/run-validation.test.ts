import { describe, expect, it } from 'vitest'
import {
  parseFiniteList,
  validateDistinctValues,
  validateIncreasingPairValues,
  validateLessThanValues,
  validateRunConfig,
  validateSchemaValue,
} from '../run-validation'
import type { AnalysisOptionDescriptor } from '../types'

describe('validateSchemaValue (ported from src/frontend)', () => {
  it('requires numbers and integers', () => {
    expect(validateSchemaValue({ key: 'steps', type: 'int', label: 'Steps' }, '')).toBe('Steps is required.')
    expect(validateSchemaValue({ key: 'steps', type: 'int', label: 'Steps' }, '2.5')).toBe('Steps must be an integer.')
    expect(validateSchemaValue({ key: 'steps', type: 'int', label: 'Steps' }, '4')).toBeNull()
    expect(validateSchemaValue({ key: 'ds', type: 'number', label: 'ds' }, 'x')).toBe('ds must be a finite number.')
  })

  it('treats optional and CSV types like the legacy rules', () => {
    expect(validateSchemaValue({ key: 'w', type: 'optional_positive_number', label: 'W' }, '')).toBeNull()
    expect(validateSchemaValue({ key: 'w', type: 'optional_positive_number', label: 'W' }, '-1')).toBe('W must be greater than 0.')
    expect(validateSchemaValue({ key: 'periods', type: 'csv_int', label: 'Periods' }, '')).toBe('Periods must contain at least one value.')
    expect(validateSchemaValue({ key: 'periods', type: 'csv_int', label: 'Periods' }, '1, 0')).toBe('Periods values must be positive integers.')
    expect(validateSchemaValue({ key: 'highPeriodSkeletons', type: 'csv_number', label: 'HPS' }, '')).toBeNull()
    expect(validateSchemaValue({ key: 'brParamSamples', type: 'csv_number', label: 'Knots' }, '')).toBeNull()
    expect(validateSchemaValue({ key: 'sel', type: 'select', label: 'Sel' }, '')).toBe('Sel must be selected.')
    expect(validateSchemaValue({ key: 'v', type: 'vector', label: 'V' }, '1, a')).toBe('V must contain only finite numeric entries.')
  })

  it('parses finite lists', () => {
    expect(parseFiniteList('1, 2; 3')).toEqual([1, 2, 3])
    expect(parseFiniteList('1, x')).toBeNull()
    expect(parseFiniteList('')).toEqual([])
  })
})

describe('pairwise helpers (ported)', () => {
  it('validates increasing pairs, less-than, and distinct values', () => {
    expect(validateIncreasingPairValues(0, 1, 'Range')).toBeNull()
    expect(validateIncreasingPairValues(1, 1, 'Range')).toBe('Range maximum must be greater than minimum.')
    expect(validateIncreasingPairValues(1, 1, 'Range', { strict: false })).toBeNull()
    expect(validateIncreasingPairValues(null, 1, 'Range')).toBeNull()
    expect(validateLessThanValues(2, 1, 'msg')).toBe('msg')
    expect(validateLessThanValues(1, 2, 'msg')).toBeNull()
    expect(validateDistinctValues('a', 'a', 'msg')).toBe('msg')
    expect(validateDistinctValues('a', 'b', 'msg')).toBeNull()
    expect(validateDistinctValues('', 'a', 'msg')).toBeNull()
  })
})

describe('validateRunConfig composition', () => {
  const schema: AnalysisOptionDescriptor[] = [
    { key: 'bifurcationParam', type: 'select', label: 'Bifurcation parameter', appliesTo: ['atlas', 'brute_force'] },
    { key: 'paramMin', type: 'number', label: 'Parameter minimum', appliesTo: ['atlas', 'brute_force'] },
    { key: 'paramMax', type: 'number', label: 'Parameter maximum', appliesTo: ['atlas', 'brute_force'] },
    { key: 'bfTransient', type: 'int', label: 'Brute-force transient', appliesTo: ['atlas', 'brute_force'] },
    { key: 'bfIterations', type: 'int', label: 'Brute-force iterations', appliesTo: ['atlas', 'brute_force'] },
    { key: 'mapAParam', type: 'select', label: 'Map A parameter', appliesTo: ['bifurcation_map'] },
    { key: 'mapBParam', type: 'select', label: 'Map B parameter', appliesTo: ['bifurcation_map'] },
  ]

  it('passes a valid atlas config', () => {
    expect(
      validateRunConfig(schema, 'atlas', 'discrete', {
        bifurcationParam: 'a',
        paramMin: 0,
        paramMax: 1.4,
        bfTransient: 200,
        bfIterations: 260,
      }),
    ).toEqual([])
  })

  it('reports required selects, inverted ranges, and transient >= iterations', () => {
    const issues = validateRunConfig(schema, 'atlas', 'discrete', {
      bifurcationParam: '',
      paramMin: 2,
      paramMax: 1,
      bfTransient: 300,
      bfIterations: 260,
    })
    expect(issues).toContain('Bifurcation parameter must be selected.')
    expect(issues).toContain('Parameter range maximum must be greater than minimum.')
    expect(issues.some((m) => m.startsWith('Brute-force transient must be less than iterations'))).toBe(true)
  })

  it('requires distinct map parameters and skips rules for other analyses', () => {
    const issues = validateRunConfig(schema, 'bifurcation_map', 'discrete', {
      mapAParam: 'a',
      mapBParam: 'a',
    })
    expect(issues).toContain('Map A and Map B must sweep different primary parameters.')
    // atlas-only fields are not applicable here, so no "required" noise:
    expect(issues.some((m) => m.includes('Parameter'))).toBe(false)
  })
})
