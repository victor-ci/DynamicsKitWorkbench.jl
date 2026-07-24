export interface ContinuationFailureSummary {
  candidateCount: number
  failedPeriods: number[]
  unresolvedPeriods: number[]
  message: string
}

function periods(value: unknown): number[] {
  if (!Array.isArray(value)) return []
  return [
    ...new Set(
      value
        .map(Number)
        .filter((period) => Number.isInteger(period) && period > 0),
    ),
  ].sort((left, right) => left - right)
}

export function continuationFailureSummary(
  diagnostics: unknown,
): ContinuationFailureSummary | null {
  if (!diagnostics || typeof diagnostics !== 'object' || Array.isArray(diagnostics)) return null
  const record = diagnostics as Record<string, unknown>
  const rawFailures = Array.isArray(record.continuationFailures)
    ? record.continuationFailures
    : []
  const failures = rawFailures.filter(
    (failure): failure is Record<string, unknown> =>
      Boolean(failure) && typeof failure === 'object' && !Array.isArray(failure),
  )
  const failedPeriods = periods(failures.map((failure) => failure.period))
  const unresolvedPeriods = periods(record.unresolvedPeriods)
  if (failures.length === 0 && unresolvedPeriods.length === 0) return null

  const candidateLabel = `${failures.length} non-convergent candidate${failures.length === 1 ? '' : 's'}`
  const failedPeriodLabel = failedPeriods.map((period) => `P${period}`).join(', ')
  const message = unresolvedPeriods.length > 0
    ? [
        `Incomplete continuation: no branch was recovered for ${unresolvedPeriods.map((period) => `P${period}`).join(', ')}.`,
        failures.length > 0
          ? `Skipped ${candidateLabel}${failedPeriodLabel ? ` across ${failedPeriodLabel}` : ''}; successful periods remain available.`
          : `No viable continuation seed was found for the unresolved ${unresolvedPeriods.length === 1 ? 'period' : 'periods'}; successful periods remain available.`,
      ].join(' ')
    : `Skipped ${candidateLabel}; every requested period still has a recovered branch.`
  return {
    candidateCount: failures.length,
    failedPeriods,
    unresolvedPeriods,
    message,
  }
}
