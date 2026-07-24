import type { ChaosDesignPlotPayload, ChaosDesignCandidatePayload } from '../api/types'

export function formatNumber(v: number | null, digits = 3): string {
  if (v == null || !Number.isFinite(v)) return '—'
  return v.toFixed(digits)
}

export function formatPercent(v: number | null): string {
  if (v == null || !Number.isFinite(v)) return '—'
  return `${(v * 100).toFixed(1)}%`
}

export function candidateKey(candidate: ChaosDesignCandidatePayload): string {
  return candidate.designValues.map((value) => value.toPrecision(17)).join('|')
}

export function omittedCandidateCount(total: number, returned: number): number {
  return Math.max(0, total - returned)
}

export function verdictLabel(verdict: string): string {
  switch (verdict) {
    case 'certified':
      return 'Certified'
    case 'fragile':
      return 'Fragile'
    case 'inconclusive':
      return 'Inconclusive'
    default:
      return verdict
  }
}

export function signalStatusLabel(status: string): string {
  switch (status) {
    case 'ok':
      return 'OK'
    case 'diverged':
      return 'Diverged'
    case 'insufficient_samples':
      return 'Insuff. samples'
    default:
      return status
  }
}

interface CandidateRowProps {
  rank: number
  c: ChaosDesignCandidatePayload
}

function CandidateRow({ rank, c }: CandidateRowProps) {
  return (
    <tr
      style={{
        background: c.feasible ? 'var(--accent-soft)' : undefined,
        opacity: c.feasible ? 1 : 0.75,
      }}
    >
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}>
        {rank}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', fontVariantNumeric: 'tabular-nums' }}>
        {c.designValues.map((v) => formatNumber(v, 5)).join(', ')}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>
        {verdictLabel(c.certificate.overallVerdict)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', fontVariantNumeric: 'tabular-nums' }}>
        {formatNumber(c.certificate.robustnessScore, 3)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>
        {signalStatusLabel(c.signalStatus)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', fontVariantNumeric: 'tabular-nums' }}>
        {formatNumber(c.amplitude, 3)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', fontVariantNumeric: 'tabular-nums' }}>
        {formatPercent(c.spectralFlatness)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', fontVariantNumeric: 'tabular-nums' }}>
        {formatNumber(c.objective, 3)}
      </td>
      <td style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem', textAlign: 'center' }}>
        {c.feasible ? '✓' : ''}
      </td>
    </tr>
  )
}

interface Props {
  payload: ChaosDesignPlotPayload
}

export function ChaosDesignSurface({ payload }: Props) {
  const {
    operatingBand,
    operatingParamName,
    designParamName,
    designParamBounds,
    target,
    nEvaluated,
    nFeasible,
    budgetReached,
    bestCandidate,
    rankedCandidates,
    totalCandidates,
  } = payload

  const omittedCount = omittedCandidateCount(totalCandidates, rankedCandidates.length)

  return (
    <div
      style={{
        width: '100%',
        height: '100%',
        minWidth: 0,
        minHeight: 0,
        overflowY: 'auto',
        scrollbarGutter: 'stable',
        padding: '1rem 1.25rem',
        boxSizing: 'border-box',
        color: 'var(--ink)',
      }}
    >
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          gap: '0.5rem 1.25rem',
          marginBottom: '1rem',
          fontSize: '0.82rem',
          color: 'var(--ink-2)',
        }}
      >
        <span>
          Operating band:{' '}
          <strong style={{ color: 'var(--ink)' }}>
            {operatingParamName} ∈ [{operatingBand[0].toFixed(4)}, {operatingBand[1].toFixed(4)}]
          </strong>
        </span>
        <span>
          Design search:{' '}
          <strong style={{ color: 'var(--ink)' }}>
            {designParamName} ∈ [{designParamBounds[0].toFixed(4)}, {designParamBounds[1].toFixed(4)}]
          </strong>
        </span>
        <span>
          Evaluated: <strong style={{ color: 'var(--ink)' }}>{nEvaluated}</strong>
        </span>
        <span>
          Feasible: <strong style={{ color: 'var(--ink)' }}>{nFeasible}</strong>
        </span>
        {budgetReached && (
          <span style={{ color: 'var(--accent)' }}>Budget reached</span>
        )}
      </div>

      <div
        style={{
          marginBottom: '1rem',
          padding: '0.6rem 0.75rem',
          background: 'var(--surface-2)',
          borderRadius: '6px',
          fontSize: '0.8rem',
          display: 'flex',
          flexWrap: 'wrap',
          gap: '0.25rem 1rem',
          color: 'var(--ink-2)',
        }}
      >
        <span>
          Min amplitude: <strong style={{ color: 'var(--ink)' }}>{formatNumber(target.minAmplitude, 3)}</strong>
        </span>
        {target.maxAmplitude != null && (
          <span>
            Max amplitude:{' '}
            <strong style={{ color: 'var(--ink)' }}>{formatNumber(target.maxAmplitude, 3)}</strong>
          </span>
        )}
        <span>
          Min spectral flatness: <strong style={{ color: 'var(--ink)' }}>{formatPercent(target.minSpectralFlatness)}</strong>
        </span>
        <span>
          Min robustness score: <strong style={{ color: 'var(--ink)' }}>{formatPercent(target.minRobustnessScore)}</strong>
        </span>
      </div>

      {bestCandidate != null ? (
        <div
          style={{
            marginBottom: '1rem',
            padding: '0.75rem',
            background: 'var(--surface-2)',
            border: `1px solid ${bestCandidate.feasible ? 'var(--good)' : 'var(--border)'}`,
            borderRadius: '6px',
            fontSize: '0.82rem',
          }}
        >
          <div style={{ fontWeight: 600, marginBottom: '0.4rem', fontSize: '0.84rem' }}>
            Best candidate
            {bestCandidate.feasible ? (
              <span
                style={{
                  marginInlineStart: '0.5rem',
                  color: 'var(--good)',
                  fontWeight: 500,
                }}
              >
                Feasible
              </span>
            ) : (
              <span
                style={{
                  marginInlineStart: '0.5rem',
                  color: 'var(--ink-2)',
                  fontWeight: 400,
                }}
              >
                Not feasible
              </span>
            )}
          </div>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: '0.25rem 1rem', color: 'var(--ink-2)' }}>
            <span>
              {designParamName} ={' '}
              <strong style={{ color: 'var(--ink)' }}>
                {bestCandidate.designValues.map((v) => formatNumber(v, 5)).join(', ')}
              </strong>
            </span>
            <span>
              Verdict:{' '}
              <strong style={{ color: 'var(--ink)' }}>
                {verdictLabel(bestCandidate.certificate.overallVerdict)}
              </strong>
            </span>
            <span>
              Robustness score:{' '}
              <strong style={{ color: 'var(--ink)' }}>
                {formatNumber(bestCandidate.certificate.robustnessScore, 3)}
              </strong>
            </span>
            <span>
              Amplitude:{' '}
              <strong style={{ color: 'var(--ink)' }}>
                {formatNumber(bestCandidate.amplitude, 3)}
              </strong>
            </span>
            <span>
              Spectral flatness:{' '}
              <strong style={{ color: 'var(--ink)' }}>
                {formatPercent(bestCandidate.spectralFlatness)}
              </strong>
            </span>
            <span>
              Objective:{' '}
              <strong style={{ color: 'var(--ink)' }}>
                {formatNumber(bestCandidate.objective, 3)}
              </strong>
            </span>
          </div>
        </div>
      ) : (
        <div
          style={{
            marginBottom: '1rem',
            padding: '0.75rem',
            background: 'var(--surface-2)',
            borderRadius: '6px',
            fontSize: '0.82rem',
            color: 'var(--ink-2)',
          }}
        >
          No candidates evaluated.
        </div>
      )}

      {rankedCandidates.length > 0 && (
        <div>
          <div
            style={{
              fontWeight: 600,
              fontSize: '0.84rem',
              marginBottom: '0.4rem',
            }}
          >
            All candidates
            <span
              style={{ marginInlineStart: '0.4rem', fontWeight: 400, color: 'var(--ink-2)', fontSize: '0.8rem' }}
            >
              ({totalCandidates} total, ranked by feasibility then objective)
            </span>
          </div>
          <div style={{ overflowX: 'auto' }}>
            <table
              style={{
                width: '100%',
                borderCollapse: 'collapse',
                fontSize: '0.78rem',
                tableLayout: 'auto',
              }}
            >
              <thead>
                <tr
                  style={{
                    borderBottom: '1px solid var(--border)',
                    color: 'var(--ink-2)',
                    textAlign: 'left',
                  }}
                >
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>#</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>{designParamName}</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Verdict</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Robustness</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Signal</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Amplitude</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Flatness</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Objective</th>
                  <th style={{ paddingInline: '0.5rem', paddingBlock: '0.3rem' }}>Feasible</th>
                </tr>
              </thead>
              <tbody>
                {rankedCandidates.map((c, i) => (
                  <CandidateRow key={candidateKey(c)} rank={i + 1} c={c} />
                ))}
              </tbody>
            </table>
          </div>
          {omittedCount > 0 && (
            <p
              style={{
                marginTop: '0.5rem',
                fontSize: '0.78rem',
                color: 'var(--ink-2)',
              }}
            >
              {omittedCount} additional candidate{omittedCount === 1 ? '' : 's'} omitted from this bounded report payload.
            </p>
          )}
        </div>
      )}
    </div>
  )
}
