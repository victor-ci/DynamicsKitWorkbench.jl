import type { ModeAssimilationView } from '../api/types'

function percent(value: number | null): string {
  return value == null ? '—' : `${(value * 100).toFixed(1)}%`
}

export function ModeAssimilationReport({ view }: { view: ModeAssimilationView }) {
  const summary = view.summary
  const rows = view.transitionComparisons.slice(0, 100)
  const extra = Math.max(0, view.transitionComparisons.length - rows.length)
  return (
    <div className="mode-report">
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
      <section>
        <h3>Measured transitions</h3>
        {rows.length === 0 ? (
          <div className="inspect-note">No measured mode changes occur in the uploaded sequence.</div>
        ) : (
          <div className="table-wrap">
            <table className="data-table">
              <thead><tr><th>Change</th><th>Measured bracket</th><th>Computed</th><th>Status</th></tr></thead>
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
