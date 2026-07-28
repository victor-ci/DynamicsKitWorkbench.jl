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

describe('filippov_grazing cross-field validation', () => {
  const filippovSchema: AnalysisOptionDescriptor[] = [
    { key: 'filippovMode', type: 'select', label: 'Mode', appliesTo: ['filippov_grazing'] },
    { key: 'filippovTimeStart', type: 'number', label: 'Time start', appliesTo: ['filippov_grazing'] },
    { key: 'filippovTimeStop', type: 'number', label: 'Time stop', appliesTo: ['filippov_grazing'] },
    { key: 'filippovPrimaryParam', type: 'select', label: 'Primary parameter', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
    { key: 'filippovPrimaryMin', type: 'number', label: 'Primary minimum', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
    { key: 'filippovPrimaryMax', type: 'number', label: 'Primary maximum', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
    { key: 'filippovSecondaryParam', type: 'select', label: 'Secondary parameter', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
    { key: 'filippovSecondaryMin', type: 'number', label: 'Secondary minimum', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
    { key: 'filippovSecondaryMax', type: 'number', label: 'Secondary maximum', appliesTo: ['filippov_grazing'], dependsOn: { key: 'filippovMode', equals: 'locus' } },
  ]

  it('reports inverted time ranges', () => {
    const issues = validateRunConfig(filippovSchema, 'filippov_grazing', 'continuous', {
      filippovMode: 'points',
      filippovTimeStart: 10,
      filippovTimeStop: 5,
    })
    expect(issues).toContain('Filippov time range maximum must be greater than minimum.')
  })

  it('reports inverted locus parameter ranges', () => {
    const issues = validateRunConfig(filippovSchema, 'filippov_grazing', 'continuous', {
      filippovMode: 'locus',
      filippovTimeStart: 0,
      filippovTimeStop: 10,
      filippovPrimaryParam: 'a',
      filippovPrimaryMin: 2,
      filippovPrimaryMax: 1,
      filippovSecondaryParam: 'b',
      filippovSecondaryMin: 3,
      filippovSecondaryMax: 2,
    })
    expect(issues).toContain('Filippov primary range maximum must be greater than minimum.')
    expect(issues).toContain('Filippov secondary range maximum must be greater than minimum.')
  })

  it('reports duplicated locus parameters', () => {
    const issues = validateRunConfig(filippovSchema, 'filippov_grazing', 'continuous', {
      filippovMode: 'locus',
      filippovTimeStart: 0,
      filippovTimeStop: 10,
      filippovPrimaryParam: 'a',
      filippovPrimaryMin: 0,
      filippovPrimaryMax: 1,
      filippovSecondaryParam: 'a',
      filippovSecondaryMin: 0,
      filippovSecondaryMax: 1,
    })
    expect(issues).toContain('Filippov primary and secondary parameters must be different.')
  })
})

describe('chaos_design cross-field validation', () => {
  const chaosSchema: AnalysisOptionDescriptor[] = [
    { key: 'bifurcationParam', type: 'select', label: 'Bifurcation parameter', appliesTo: ['chaos_design'] },
    { key: 'paramMin', type: 'number', label: 'Parameter minimum', appliesTo: ['chaos_design'] },
    { key: 'paramMax', type: 'number', label: 'Parameter maximum', appliesTo: ['chaos_design'] },
    { key: 'cdDesignParam', type: 'select', label: 'Design parameter', appliesTo: ['chaos_design'] },
    { key: 'cdDesignMin', type: 'number', label: 'Search minimum', appliesTo: ['chaos_design'] },
    { key: 'cdDesignMax', type: 'number', label: 'Search maximum', appliesTo: ['chaos_design'] },
    { key: 'cdMinAmplitude', type: 'number', label: 'Min amplitude', appliesTo: ['chaos_design'] },
    { key: 'cdMaxAmplitude', type: 'optional_positive_number', label: 'Max amplitude', appliesTo: ['chaos_design'] },
    { key: 'cdMinSpectralFlatness', type: 'number', label: 'Min spectral flatness', appliesTo: ['chaos_design'] },
    { key: 'cdMinRobustnessScore', type: 'number', label: 'Min robustness score', appliesTo: ['chaos_design'] },
    { key: 'cdSamplesPerAxis', type: 'int', label: 'Coarse samples', appliesTo: ['chaos_design'] },
    { key: 'cdRefinementLevels', type: 'int', label: 'Refinement levels', appliesTo: ['chaos_design'] },
    { key: 'cdSurvivorsPerLevel', type: 'int', label: 'Survivors per level', appliesTo: ['chaos_design'] },
    { key: 'cdMaxEvaluations', type: 'int', label: 'Max evaluations', appliesTo: ['chaos_design'] },
    { key: 'cdStateIndex', type: 'int', label: 'Signal state index', appliesTo: ['chaos_design'] },
    { key: 'cdDiscreteTransient', type: 'int', label: 'Discrete transient', appliesTo: ['chaos_design'], systemKinds: ['discrete'] },
    { key: 'cdDiscreteSamples', type: 'int', label: 'Discrete samples', appliesTo: ['chaos_design'], systemKinds: ['discrete'] },
    { key: 'cdDiscreteSampleInterval', type: 'int', label: 'Sample interval', appliesTo: ['chaos_design'], systemKinds: ['discrete'] },
    { key: 'cdDivergenceCutoff', type: 'number', label: 'Signal divergence cutoff', appliesTo: ['chaos_design'] },
  ]

  it('passes a valid chaos_design config', () => {
    expect(
      validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
        bifurcationParam: 'a',
        paramMin: 1.0,
        paramMax: 1.4,
        cdDesignParam: 'b',
        cdDesignMin: 0.1,
        cdDesignMax: 0.5,
        cdMinAmplitude: 0,
        cdMinSpectralFlatness: 0,
        cdMinRobustnessScore: 0,
        cdSamplesPerAxis: 5,
        cdRefinementLevels: 1,
        cdSurvivorsPerLevel: 2,
        cdMaxEvaluations: 50,
        cdStateIndex: 1,
        cdDiscreteTransient: 10,
        cdDiscreteSamples: 64,
        cdDiscreteSampleInterval: 1,
        cdDivergenceCutoff: 1e6,
      }),
    ).toEqual([])
  })

  it('rejects a design parameter that is the same as the operating parameter', () => {
    const issues = validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
      bifurcationParam: 'a',
      paramMin: 1.0,
      paramMax: 1.4,
      cdDesignParam: 'a',
      cdDesignMin: 0.1,
      cdDesignMax: 0.5,
      cdMinAmplitude: 0,
      cdSamplesPerAxis: 5,
      cdMaxEvaluations: 50,
    })
    expect(issues).toContain('Design parameter must differ from the operating bifurcation parameter.')
  })

  it('rejects inverted design parameter range', () => {
    const issues = validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
      bifurcationParam: 'a',
      paramMin: 1.0,
      paramMax: 1.4,
      cdDesignParam: 'b',
      cdDesignMin: 0.5,
      cdDesignMax: 0.1,
      cdMinAmplitude: 0,
      cdSamplesPerAxis: 5,
      cdMaxEvaluations: 50,
    })
    expect(issues).toContain('Design parameter range maximum must be greater than minimum.')
  })

  it('rejects inverted operating parameter range', () => {
    const issues = validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
      bifurcationParam: 'a',
      paramMin: 1.4,
      paramMax: 1.0,
      cdDesignParam: 'b',
      cdDesignMin: 0.1,
      cdDesignMax: 0.5,
      cdMinAmplitude: 0,
      cdSamplesPerAxis: 5,
      cdMaxEvaluations: 50,
    })
    expect(issues).toContain('Parameter range maximum must be greater than minimum.')
  })

  it('rejects max amplitude <= min amplitude when both are set', () => {
    const issues = validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
      bifurcationParam: 'a',
      paramMin: 1.0,
      paramMax: 1.4,
      cdDesignParam: 'b',
      cdDesignMin: 0.1,
      cdDesignMax: 0.5,
      cdMinAmplitude: 1.0,
      cdMaxAmplitude: 0.5,
      cdSamplesPerAxis: 5,
      cdMaxEvaluations: 50,
    })
    expect(issues).toContain('Design target: max amplitude must be greater than min amplitude.')
  })

  it('rejects linked design parameters and invalid search limits', () => {
    const issues = validateRunConfig(chaosSchema, 'chaos_design', 'discrete', {
      bifurcationParam: 'a',
      linkedBifurcationParams: ['b'],
      paramMin: 1.0,
      paramMax: 1.4,
      cdDesignParam: 'b',
      cdDesignMin: 0.1,
      cdDesignMax: 0.5,
      cdMinAmplitude: -1,
      cdMinSpectralFlatness: 1.1,
      cdMinRobustnessScore: -0.1,
      cdSamplesPerAxis: 1,
      cdRefinementLevels: -1,
      cdSurvivorsPerLevel: 0,
      cdMaxEvaluations: 0,
      cdStateIndex: 0,
      cdDiscreteTransient: -1,
      cdDiscreteSamples: 3,
      cdDiscreteSampleInterval: 0,
      cdDivergenceCutoff: 0,
    })
    expect(issues).toContain('Design parameter must differ from every linked bifurcation parameter.')
    expect(issues).toContain('Design target: min amplitude must be at least 0.')
    expect(issues).toContain('Min spectral flatness must be between 0 and 1.')
    expect(issues).toContain('Min robustness score must be between 0 and 1.')
    expect(issues).toContain('Coarse samples must be at least 2.')
    expect(issues).toContain('Discrete samples must be at least 4.')
    expect(issues).toContain('Signal divergence cutoff must be greater than 0.')
  })
})
