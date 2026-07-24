import { describe, expect, it } from 'vitest'
import { certificateAuditRows, formatFiniteNumber, formatFinitePercent } from '../certificate-view'

describe('certificateAuditRows', () => {
  it('formats the library layer dictionaries without inventing pass flags', () => {
    expect(
      certificateAuditRows([
        {
          layer: 'lyapunov',
          verdict: 'pass',
          n_total: 81,
          resolved_fraction: 0.777777,
          searched_periods: [1, 2, 4],
          search_complete: true,
        },
      ]),
    ).toEqual([
      {
        layer: 'lyapunov',
        verdict: 'pass',
        detail:
          'N Total: 81 · Resolved Fraction: 0.7778 · Searched Periods: 1, 2, 4 · Search Complete: yes',
      },
    ])
  })

  describe('formatFiniteNumber', () => {
    it('formats finite numbers and rejects nullish/non-finite schema drift', () => {
      expect(formatFiniteNumber(0.77777, 3)).toBe('0.778')
      expect(formatFiniteNumber(null, 3)).toBe('—')
      expect(formatFiniteNumber(undefined, 3)).toBe('—')
      expect(formatFiniteNumber(Infinity, 3)).toBe('—')
      expect(formatFinitePercent(0.5)).toBe('50.0%')
      expect(formatFinitePercent(NaN)).toBe('—')
    })
  })

  it('marks missing identity fields as unknown and inconclusive', () => {
    expect(certificateAuditRows([{ robustness_score: 0 }])).toEqual([
      {
        layer: 'unknown',
        verdict: 'inconclusive',
        detail: 'Robustness Score: 0',
      },
    ])
  })

  it('renders non-finite metrics as unavailable', () => {
    expect(
      certificateAuditRows([
        { layer: 'lyapunov', verdict: 'inconclusive', min_resolved_exponent: Infinity },
      ])[0]?.detail,
    ).toBe('Min Resolved Exponent: —')
  })

  it('formats nested array values without object coercion artifacts', () => {
    expect(
      certificateAuditRows([
        {
          layer: 'atlas',
          verdict: 'inconclusive',
          diagnostics: [{ period: 2 }, [1, 3]],
        },
      ])[0]?.detail,
    ).toBe('Diagnostics: {"period":2}, 1, 3')
  })
})
