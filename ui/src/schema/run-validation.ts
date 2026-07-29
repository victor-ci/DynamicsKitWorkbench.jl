/** Pre-run validation. The per-descriptor and pairwise helpers are ported
 * unchanged from the legacy frontend's run-validation-utils.ts; the
 * `validateRunConfig` composition mirrors the legacy app's DOM-driven
 * `validateRunCrossFieldRules`, evaluated against store values instead of
 * input elements (a rule only fires when its fields are visible/applicable,
 * matching the legacy "visibleFiniteValue" behavior). */
import type { AnalysisOptionDescriptor, SystemKind } from './types'
import { formatSchemaInputValue, optionDescriptorApplies } from './schema-utils'

export const RUN_VALIDATION_OPTIONAL_TYPES = new Set([
  'optional_number',
  'optional_positive_int',
  'optional_nonnegative_int',
  'optional_positive_number',
  'vector',
  'matrix',
  'string',
])

export const RUN_VALIDATION_OPTIONAL_CSV_KEYS = new Set([
  'highPeriodSkeletons',
  'spectrumParamValues',
  'brParamSamples',
])
export const RUN_VALIDATION_POSITIVE_CSV_INT_KEYS = new Set(['periods', 'codim2Periods'])

export function parseFiniteList(rawValue: string, separators = /[,;\s]+/): number[] | null {
  const raw = rawValue.trim()
  if (!raw) return []
  const values = raw.split(separators).map((item) => item.trim()).filter(Boolean).map(Number)
  return values.every(Number.isFinite) ? values : null
}

export function validateSchemaValue(
  descriptor: AnalysisOptionDescriptor,
  rawValue: string,
  label = descriptor.label || descriptor.key,
): string | null {
  const type = descriptor.type || 'string'
  const raw = rawValue.trim()

  if (type === 'bool' || type === 'multi_select' || type === 'string') return null
  if (type === 'select') return raw ? null : `${label} must be selected.`
  if (type === 'number' || type === 'int') {
    if (raw === '') return `${label} is required.`
    const value = Number(raw)
    if (!Number.isFinite(value)) return `${label} must be a finite number.`
    if (type === 'int' && !Number.isInteger(value)) return `${label} must be an integer.`
    return null
  }
  if (type === 'optional_number' || type === 'optional_positive_number') {
    if (raw === '') return null
    const value = Number(raw)
    if (!Number.isFinite(value)) return `${label} must be a finite number.`
    if (type === 'optional_positive_number' && value <= 0) return `${label} must be greater than 0.`
    return null
  }
  if (type === 'optional_positive_int' || type === 'optional_nonnegative_int') {
    if (raw === '') return null
    const value = Number(raw)
    if (!Number.isFinite(value) || !Number.isInteger(value)) return `${label} must be an integer.`
    if (type === 'optional_positive_int' && value < 1) return `${label} must be at least 1.`
    if (type === 'optional_nonnegative_int' && value < 0) return `${label} must be at least 0.`
    return null
  }
  if (type === 'csv_int' || type === 'csv_number') {
    const values = parseFiniteList(raw, /,/)
    const required = !RUN_VALIDATION_OPTIONAL_CSV_KEYS.has(descriptor.key)
    if (values === null) return `${label} must be a comma-separated list of finite numbers.`
    if (required && values.length === 0) return `${label} must contain at least one value.`
    if (type === 'csv_int' && !values.every(Number.isInteger)) return `${label} values must be integers.`
    if (RUN_VALIDATION_POSITIVE_CSV_INT_KEYS.has(descriptor.key) && !values.every((value) => value >= 1)) {
      return `${label} values must be positive integers.`
    }
    return null
  }
  if (type === 'vector' || type === 'matrix') {
    if (raw === '') return null
    const values = parseFiniteList(raw)
    return values === null ? `${label} must contain only finite numeric entries.` : null
  }
  if (!RUN_VALIDATION_OPTIONAL_TYPES.has(type) && raw === '') return `${label} is required.`
  return null
}

export function validateIncreasingPairValues(
  minValue: number | null,
  maxValue: number | null,
  label: string,
  options: { strict?: boolean } = { strict: true },
): string | null {
  if (minValue === null || maxValue === null) return null
  const valid = options.strict === false ? minValue <= maxValue : minValue < maxValue
  return valid ? null : `${label} maximum must be greater than minimum.`
}

export function validateLessThanValues(
  leftValue: number | null,
  rightValue: number | null,
  message: string,
): string | null {
  if (leftValue === null || rightValue === null) return null
  return leftValue < rightValue ? null : message
}

export function validateDistinctValues(
  leftValue: unknown,
  rightValue: unknown,
  message: string,
): string | null {
  if (leftValue === undefined || leftValue === null || leftValue === '') return null
  if (rightValue === undefined || rightValue === null || rightValue === '') return null
  return leftValue === rightValue ? message : null
}

/** Validate the run config for the selected analysis; returns human-readable
 * issues (empty = ready to run). */
export function validateRunConfig(
  schema: AnalysisOptionDescriptor[],
  analysisType: string,
  systemKind: SystemKind | undefined,
  runConfig: Record<string, unknown>,
): string[] {
  const issues: string[] = []
  const byKey = new Map(schema.map((d) => [d.key, d]))

  const applies = (key: string): boolean => {
    const descriptor = byKey.get(key)
    return !!descriptor && optionDescriptorApplies(descriptor, analysisType, systemKind, runConfig)
  }
  const finite = (key: string): number | null => {
    if (!applies(key)) return null
    const value = runConfig[key]
    return typeof value === 'number' && Number.isFinite(value) ? value : null
  }
  const pair = (minKey: string, maxKey: string, label: string) => {
    if (!applies(minKey) || !applies(maxKey)) return
    const message = validateIncreasingPairValues(finite(minKey), finite(maxKey), label)
    if (message) issues.push(message)
  }
  const less = (leftKey: string, rightKey: string, message: string) => {
    if (!applies(leftKey) || !applies(rightKey)) return
    const result = validateLessThanValues(finite(leftKey), finite(rightKey), message)
    if (result) issues.push(result)
  }

  for (const descriptor of schema) {
    if (!optionDescriptorApplies(descriptor, analysisType, systemKind, runConfig)) continue
    const message = validateSchemaValue(
      descriptor,
      formatSchemaInputValue(descriptor, runConfig[descriptor.key]),
    )
    if (message) issues.push(message)
  }

  if (['atlas', 'continuation', 'brute_force', 'lyapunov_diagram', 'skeleton', 'robust_chaos', 'chaos_design'].includes(analysisType)) {
    pair('paramMin', 'paramMax', 'Parameter range')
  }
  if (['atlas', 'brute_force'].includes(analysisType)) {
    less(
      'bfTransient',
      'bfIterations',
      `Brute-force transient must be less than iterations; otherwise no points are recorded${
        analysisType === 'atlas' ? ' and the atlas cloud is empty' : ''
      }.`,
    )
  }
  if (analysisType === 'lyapunov_diagram') {
    less('lyapunovTransient', 'lyapunovIterations', 'Lyapunov transient must be less than Lyapunov iterations.')
  }
  if (['bifurcation_map', 'lyapunov_field', 'codim2_curves'].includes(analysisType)) {
    pair('mapAMin', 'mapAMax', 'Map A range')
    pair('mapBMin', 'mapBMax', 'Map B range')
    if (applies('mapAParam') && applies('mapBParam')) {
      const message = validateDistinctValues(
        runConfig.mapAParam,
        runConfig.mapBParam,
        'Map A and Map B must sweep different primary parameters.',
      )
      if (message) issues.push(message)
    }
  }
  if (analysisType === 'bifurcation_map' && runConfig.mapSeedMode === 'neighbor_accelerated') {
    less('mapNeighborTransient', 'mapIterations', 'Neighbour transient must be less than map iterations.')
  }
  less('mapLyapunovTransient', 'mapLyapunovIterations', 'Lyapunov transient must be less than Lyapunov iterations.')
  if (analysisType === 'basins') {
    pair('gridXMin', 'gridXMax', 'Grid X range')
    pair('gridYMin', 'gridYMax', 'Grid Y range')
    if (applies('basinsXIndex') && applies('basinsYIndex')) {
      const message = validateDistinctValues(
        finite('basinsXIndex'),
        finite('basinsYIndex'),
        'Basins X and Y state indices must be different.',
      )
      if (message) issues.push(message)
    }
  }
  if (analysisType === 'phase_portrait') {
    pair('phaseTimeStart', 'phaseTimeStop', 'Phase time range')
  }
  if (analysisType === 'filippov_grazing') {
    pair('filippovTimeStart', 'filippovTimeStop', 'Filippov time range')
    if (runConfig.filippovMode === 'locus') {
      pair('filippovPrimaryMin', 'filippovPrimaryMax', 'Filippov primary range')
      pair('filippovSecondaryMin', 'filippovSecondaryMax', 'Filippov secondary range')
      const message = validateDistinctValues(
        runConfig.filippovPrimaryParam,
        runConfig.filippovSecondaryParam,
        'Filippov primary and secondary parameters must be different.',
      )
      if (message) issues.push(message)
    }
  }
  if (analysisType === 'power_spectrum' || (analysisType === 'chaos_design' && systemKind === 'continuous')) {
    pair('spectrumTimeStart', 'spectrumTimeStop', 'Spectrum time range')
    const start = finite('spectrumTimeStart')
    const stop = finite('spectrumTimeStop')
    const dt = finite('spectrumDt')
    if (start !== null && stop !== null && dt !== null && dt >= stop - start) {
      issues.push('Spectrum sample dt must be smaller than the time span.')
    }
    const tailFraction = finite('spectrumTailFraction')
    if (tailFraction !== null && (tailFraction <= 0 || tailFraction > 1)) {
      issues.push('Spectrum tail fraction must be greater than 0 and at most 1.')
    }
  }

  if (analysisType === 'chaos_design') {
    pair('cdDesignMin', 'cdDesignMax', 'Design parameter range')
    if (applies('cdDesignParam') && applies('bifurcationParam')) {
      const message = validateDistinctValues(
        runConfig.cdDesignParam,
        runConfig.bifurcationParam,
        'Design parameter must differ from the operating bifurcation parameter.',
      )
      if (message) issues.push(message)
    }
    const linked = Array.isArray(runConfig.linkedBifurcationParams)
      ? runConfig.linkedBifurcationParams
      : []
    if (linked.includes(runConfig.cdDesignParam)) {
      issues.push('Design parameter must differ from every linked bifurcation parameter.')
    }
    if (applies('cdMinAmplitude') && applies('cdMaxAmplitude')) {
      const minAmp = finite('cdMinAmplitude')
      const maxAmp = finite('cdMaxAmplitude')
      if (minAmp !== null && maxAmp !== null && maxAmp <= minAmp) {
        issues.push('Design target: max amplitude must be greater than min amplitude.')
      }
    }
    const minAmplitude = finite('cdMinAmplitude')
    if (minAmplitude !== null && minAmplitude < 0) {
      issues.push('Design target: min amplitude must be at least 0.')
    }
    for (const [key, label] of [
      ['cdMinSpectralFlatness', 'Min spectral flatness'],
      ['cdMinRobustnessScore', 'Min robustness score'],
    ] as const) {
      const value = finite(key)
      if (value !== null && (value < 0 || value > 1)) {
        issues.push(`${label} must be between 0 and 1.`)
      }
    }
    for (const [key, minimum, label] of [
      ['cdSamplesPerAxis', 2, 'Coarse samples'],
      ['cdRefinementLevels', 0, 'Refinement levels'],
      ['cdSurvivorsPerLevel', 1, 'Survivors per level'],
      ['cdMaxEvaluations', 1, 'Max evaluations'],
      ['cdStateIndex', 1, 'Signal state index'],
      ['cdDiscreteTransient', 0, 'Discrete transient'],
      ['cdDiscreteSamples', 4, 'Discrete samples'],
      ['cdDiscreteSampleInterval', 1, 'Sample interval'],
    ] as const) {
      const value = finite(key)
      if (value !== null && value < minimum) {
        issues.push(`${label} must be at least ${minimum}.`)
      }
    }
    const divergenceCutoff = finite('cdDivergenceCutoff')
    if (divergenceCutoff !== null && divergenceCutoff <= 0) {
      issues.push('Signal divergence cutoff must be greater than 0.')
    }
  }

  return issues
}
