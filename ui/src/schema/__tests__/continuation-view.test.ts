import { describe, expect, it } from 'vitest'
import { continuationFailureSummary } from '../continuation-view'

describe('continuationFailureSummary', () => {
  it('reports unresolved periods without hiding successful continuation work', () => {
    expect(
      continuationFailureSummary({
        continuationFailures: [
          { period: 10, seedIndex: 1 },
          { period: 10, seedIndex: 2 },
        ],
        unresolvedPeriods: [10],
      }),
    ).toEqual({
      candidateCount: 2,
      failedPeriods: [10],
      unresolvedPeriods: [10],
      message:
        'Incomplete continuation: no branch was recovered for P10. Skipped 2 non-convergent candidates across P10; successful periods remain available.',
    })
  })

  it('distinguishes a failed candidate from a missing requested period', () => {
    expect(
      continuationFailureSummary({
        continuationFailures: [{ period: 4 }],
        unresolvedPeriods: [],
      })?.message,
    ).toBe(
      'Skipped 1 non-convergent candidate; every requested period still has a recovered branch.',
    )
  })

  it('ignores absent and malformed diagnostics', () => {
    expect(continuationFailureSummary(null)).toBeNull()
    expect(continuationFailureSummary({ continuationFailures: [null, 'bad'] })).toBeNull()
  })

  it('does not claim candidates failed when an unresolved period had no viable seed', () => {
    expect(
      continuationFailureSummary({
        continuationFailures: [],
        unresolvedPeriods: [3],
      })?.message,
    ).toBe(
      'Incomplete continuation: no branch was recovered for P3. No viable continuation seed was found for the unresolved period; successful periods remain available.',
    )
  })
})
