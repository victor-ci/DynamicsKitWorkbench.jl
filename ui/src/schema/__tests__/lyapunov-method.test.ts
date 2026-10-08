import { describe, expect, it } from 'vitest'
import {
  humanizeLyapunovMethod,
  humanizeNormalization,
  lyapunovFieldProvenanceNote,
  type LyapunovMethod,
  type LyapunovNormalization,
} from '../compute-backend'

describe('humanizeLyapunovMethod', () => {
  it('returns a human label for each known value', () => {
    expect(humanizeLyapunovMethod('variational', 'flow_time')).toBe('Variational transverse')
    expect(humanizeLyapunovMethod('variational', 'per_iteration')).toBe('Tangent map')
    expect(humanizeLyapunovMethod('variational')).toBe('Tangent map')
    expect(humanizeLyapunovMethod('two_trajectory')).toBe('Two-trajectory screen')
    expect(humanizeLyapunovMethod('auto')).toBe('Automatic')
  })

  it('returns null for unknown or missing values', () => {
    expect(humanizeLyapunovMethod(undefined)).toBeNull()
    expect(humanizeLyapunovMethod(null)).toBeNull()
    expect(humanizeLyapunovMethod('' as LyapunovMethod)).toBeNull()
    expect(humanizeLyapunovMethod('unknown_method' as LyapunovMethod)).toBeNull()
  })
})

describe('humanizeNormalization', () => {
  it('returns a human label for each known value', () => {
    expect(humanizeNormalization('flow_time')).toBe('flow-time normalized')
    expect(humanizeNormalization('per_return')).toBe('per-return')
    expect(humanizeNormalization('per_iteration')).toBe('per-iteration')
  })

  it('returns null for unspecified, unknown, or missing', () => {
    expect(humanizeNormalization('unspecified')).toBeNull()
    expect(humanizeNormalization('unknown' as LyapunovNormalization)).toBeNull()
    expect(humanizeNormalization(undefined)).toBeNull()
    expect(humanizeNormalization(null)).toBeNull()
    expect(humanizeNormalization('' as LyapunovNormalization)).toBeNull()
  })
})

describe('lyapunovFieldProvenanceNote', () => {
  it('labels a discrete-map variational result as the tangent map', () => {
    expect(lyapunovFieldProvenanceNote('variational', 'per_iteration', 'cpu')).toBe(
      'Tangent map · per-iteration · CPU',
    )
  })

  it('shows the estimator and actual CPU backend for two-trajectory results', () => {
    expect(lyapunovFieldProvenanceNote('two_trajectory', 'per_return', 'cpu')).toBe(
      'Two-trajectory screen · per-return · CPU',
    )
    expect(lyapunovFieldProvenanceNote('two_trajectory', 'unspecified', 'cpu')).toBe(
      'Two-trajectory screen · CPU',
    )
  })

  it('returns empty string for unset method/backend', () => {
    expect(lyapunovFieldProvenanceNote(undefined, undefined, undefined)).toBe('')
  })

  it('includes method and normalization for variational on CPU', () => {
    const note = lyapunovFieldProvenanceNote('variational', 'flow_time', 'cpu')
    expect(note).toContain('Variational transverse')
    expect(note).toContain('flow-time normalized')
    expect(note).toContain('CPU')
    expect(note).not.toContain('GPU')
  })

  it('includes GPU note when a non-CPU backend is used', () => {
    const note = lyapunovFieldProvenanceNote('variational', 'flow_time', 'cuda')
    expect(note).toContain('Variational transverse')
    expect(note).toContain('flow-time normalized')
    expect(note).toContain('GPU: CUDA')
  })

  it('shows GPU note with two_trajectory when the backend is GPU (passed through)', () => {
    const note = lyapunovFieldProvenanceNote('two_trajectory', 'per_return', 'cuda')
    expect(note).toContain('Two-trajectory screen')
    expect(note).toContain('per-return')
    expect(note).toContain('GPU: CUDA')
  })

  it('includes normalization even when method humanizes to null', () => {
    const note = lyapunovFieldProvenanceNote(undefined, 'flow_time', 'cpu')
    expect(note).toContain('flow-time normalized')
  })

  it('includes GPU note alone when method is unknown', () => {
    const note = lyapunovFieldProvenanceNote(undefined, undefined, 'cuda')
    expect(note).toContain('GPU: CUDA')
  })
})
