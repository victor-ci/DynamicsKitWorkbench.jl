import type { ModeAssimilationView } from '../api/types'

function percent(value: number | null): string {
  return value == null ? '—' : `${(value * 100).toFixed(1)}%`
}

function numberOrDash(value: number | null): string {
  return value == null || !Number.isFinite(value) ? '—' : value.toPrecision(5)
}

function verdictLabel(verdict: string): string {
  if (verdict === 'accepted') return 'Accepted'
  if (verdict === 'rejected') return 'Rejected'
  if (verdict === 'inconclusive') return 'Inconclusive'
  if (verdict === 'refused') return 'Refused'
  if (verdict === 'certified') return 'Certified'
  if (verdict === 'fragile') return 'Fragile'
  return verdict || '—'
}

function verdictColor(verdict: string): string {
  if (verdict === 'accepted' || verdict === 'certified') return 'var(--good)'
  if (verdict === 'rejected' || verdict === 'fragile' || verdict === 'refused') return 'var(--crit)'
  if (verdict === 'inconclusive') return 'var(--accent)'
  return 'var(--ink-2)'
}

export function ModeAssimilationReport({ view }: { view: ModeAssimilationView }) {
  const summary = view.summary
  const rows = view.transitionComparisons.slice(0, 100)
  const extra = Math.max(0, view.transitionComparisons.length - rows.length)
  const acceptance = view.acceptance
  const acceptanceColor = acceptance ? verdictColor(acceptance.verdict) : undefined
  const acceptanceRows = acceptance?.mismatches.slice(0, 80) ?? []
  const acceptanceExtra = Math.max(0, (acceptance?.mismatches.length ?? 0) - acceptanceRows.length)
  return (
    <div className="mode-report">
      {acceptance && acceptanceColor && (
        <section className="certificate-card" style={{ borderColor: acceptanceColor }}>
          <div className="region-cert-card-head">
            <span className="region-cert-id">Hardware acceptance</span>
            <span
              className="region-cert-badge"
              style={{
                borderColor: acceptanceColor,
                color: acceptanceColor,
              }}
            >
              {verdictLabel(acceptance.verdict)}
            </span>
            <span>{acceptance.summary.mismatchCount} mismatches</span>
          </div>
          <div className="inspect-note">
            Certificate {verdictLabel(acceptance.certificateVerdict).toLowerCase()} ·{' '}
            {acceptance.summary.outsideMarginCount} beyond margin ·{' '}
            {acceptance.summary.insideMarginCount} within margin ·{' '}
            {acceptance.summary.unresolvedMarginCount} unresolved margins
          </div>
        </section>
      )}
      <section className="mode-score-grid" aria-label="Mode agreement summary">
        <div><span>Mode agreement</span><b className="num">{percent(summary.agreementScore)}</b></div>
        <div><span>Coverage</span><b className="num">{percent(summary.coverage)}</b></div>
        <div><span>Overall</span><b className="num">{percent(summary.overallScore)}</b></div>
        <div><span>Transition F1</span><b className="num">{percent(summary.transitionF1)}</b></div>
      </section>
      <div className="inspect-note">
        {summary.matchedObservations}/{summary.observationCount} observations match ·{' '}
        {summary.matchedTransitionCount}/{summary.observedTransitionCount} measured transitions match ·{' '}
        {summary.unexpectedTransitionCount} additional computed
      </div>
      <section>
        <h3>Cross-section</h3>
        <dl className="mode-facts">
          <div><dt>Sweep</dt><dd className="mono">{view.parameterName}</dd></div>
          <div><dt>Fixed</dt><dd className="mono">{view.fixedParameterName} = {view.selectedFixedValue.toPrecision(5)}</dd></div>
          <div><dt>Measured axis</dt><dd className="mono">{view.experiment.parameterName}</dd></div>
          <div><dt>Transform</dt><dd className="mono">× {view.config.experimentalScale} + {view.config.experimentalOffset}</dd></div>
        </dl>
      </section>
      {view.acceptance && (
        <section>
          <h3>Acceptance mismatches</h3>
          {acceptanceRows.length === 0 ? (
            <div className="inspect-note">No measured observations contradict the certificate and route.</div>
          ) : (
            <div className="table-wrap">
              <table className="data">
                <thead>
                  <tr>
                    <th className="num">#</th>
                    <th>Measured</th>
                    <th>Computed</th>
                    <th className="num">Shift</th>
                    <th className="num">Margin</th>
                    <th>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {acceptanceRows.map((mismatch) => (
                    <tr key={`${mismatch.observationIndex}:${mismatch.alignedParameter}`}>
                      <td className="num">{mismatch.observationIndex}</td>
                      <td>{mismatch.measuredMode} @ <span className="num">{mismatch.alignedParameter.toPrecision(5)}</span></td>
                      <td>{mismatch.predictedMode ?? '—'}</td>
                      <td className="num">{numberOrDash(mismatch.requiredShift)}</td>
                      <td className="num">{numberOrDash(mismatch.margin)}</td>
                      <td>{mismatch.marginStatus.replace(/_/g, ' ')}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {acceptanceExtra > 0 && <div className="inspect-note">{acceptanceExtra} more mismatches omitted from this table.</div>}
        </section>
      )}
      <section>
        <h3>Measured transitions</h3>
        {rows.length === 0 ? (
          <div className="inspect-note">No measured mode changes occur in the uploaded sequence.</div>
        ) : (
          <div className="table-wrap">
            <table className="data">
              <thead>
                <tr>
                  <th>Change</th>
                  <th className="num">Measured bracket</th>
                  <th className="num">Computed</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((comparison, index) => (
                  <tr key={`${comparison.observed.location}:${index}`}>
                    <td>{comparison.observed.fromMode} → {comparison.observed.toMode}</td>
                    <td className="num">{comparison.observed.leftParameter.toPrecision(4)}–{comparison.observed.rightParameter.toPrecision(4)}</td>
                    <td className="num">{comparison.predicted ? comparison.predicted.location.toPrecision(5) : '—'}</td>
                    <td>{comparison.status === 'matched' ? 'Matched' : 'Missing'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {extra > 0 && <div className="inspect-note">{extra} more transitions omitted from this table.</div>}
      </section>
      {!view.statusEvidence && (
        <div className="inspect-note">
          The retained map has periodicity-only evidence. Period-zero cells are unresolved, not asserted chaotic.
        </div>
      )}
    </div>
  )
}
