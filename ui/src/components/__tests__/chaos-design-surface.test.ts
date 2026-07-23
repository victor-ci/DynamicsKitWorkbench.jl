import { describe, expect, it } from 'vitest'
import {
  candidateKey,
  formatNumber,
  formatPercent,
  omittedCandidateCount,
  signalStatusLabel,
  verdictLabel,
} from '../ChaosDesignSurface'

describe('chaos design report formatting', () => {
  it('humanizes certificate verdicts and signal statuses', () => {
    expect(verdictLabel('certified')).toBe('Certified')
    expect(verdictLabel('fragile')).toBe('Fragile')
    expect(verdictLabel('inconclusive')).toBe('Inconclusive')
    expect(signalStatusLabel('insufficient_samples')).toBe('Insuff. samples')
  })

  it('formats finite metrics and preserves unavailable values', () => {
    expect(formatNumber(0.12345, 3)).toBe('0.123')
    expect(formatPercent(0.875)).toBe('87.5%')
    expect(formatNumber(null)).toBe('—')
    expect(formatPercent(Number.NaN)).toBe('—')
  })

  it('builds stable keys from exact design values', () => {
    const candidate = {
      designValues: [0.1, 0.2],
      certificate: { overallVerdict: 'certified', robustnessScore: 1, paramMin: 0, paramMax: 1 },
      signalStatus: 'ok',
      amplitude: 1,
      spectralFlatness: 0.5,
      feasible: true,
      amplitudeScore: 1,
      flatnessScore: 1,
      objective: 1,
    }
    expect(candidateKey(candidate)).toBe(candidateKey({ ...candidate }))
    expect(candidateKey(candidate)).not.toBe(
      candidateKey({ ...candidate, designValues: [0.1, 0.3] }),
    )
  })

  it('never reports a negative omitted count', () => {
    expect(omittedCandidateCount(120, 100)).toBe(20)
    expect(omittedCandidateCount(2, 3)).toBe(0)
  })
})
