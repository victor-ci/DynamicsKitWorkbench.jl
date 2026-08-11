import type { FilippovPlotPayload } from '../api/types'

function fmt(value: number | null | undefined, digits = 6): string {
  return value == null || !Number.isFinite(value) ? '—' : value.toPrecision(digits)
}

function statusLabel(status: string): string {
  return status.replace(/_/g, ' ') || '—'
}

function statusColor(status: string): string {
  if (status === 'grazing' || status === 'ok') return 'var(--good)'
  if (status === 'degenerate' || status === 'warning') return 'var(--accent)'
  if (status === 'not_found' || status === 'not_bracketed') return 'var(--ink-2)'
  return 'var(--crit)'
}

export function FilippovReport({ payload }: { payload: FilippovPlotPayload }) {
  const grazing = payload.grazing
  const locus = payload.locus
  const mode = payload.mode === 'locus' ? 'locus' : 'points'
  const title = payload.layout?.title ?? 'Filippov grazing'

  if (mode === 'locus' && locus) {
    const shown = locus.secondaryValues.slice(0, 120).map((secondary, index) => ({
      index,
      secondary,
      primary: locus.primaryValues[index],
      status: locus.statuses[index] ?? 'unknown',
      h: locus.guardValues[index],
      hdot: locus.normalVelocities[index],
      hddot: locus.normalAccelerations[index],
    }))
    const extra = Math.max(0, locus.secondaryValues.length - shown.length)
    const grazingCount = locus.statuses.filter((status) => status === 'grazing').length
    return (
      <div className="mode-report filippov-report-surface">
        <section className="certificate-card" style={{ borderColor: statusColor(grazingCount > 0 ? 'grazing' : 'not_found') }}>
          <div className="region-cert-card-head">
            <span className="region-cert-id">{title}</span>
            <span className="region-cert-badge" style={{ borderColor: statusColor(grazingCount > 0 ? 'grazing' : 'not_found'), color: statusColor(grazingCount > 0 ? 'grazing' : 'not_found') }}>
              {grazingCount}/{locus.statuses.length} grazing
            </span>
            <span>{locus.eventName}</span>
          </div>
          <div className="inspect-note">
            {locus.paramNames[0]} solved against {locus.paramNames[1]} using the selected guard-margin slice.
          </div>
        </section>
        <section>
          <h3>Grazing locus</h3>
          <div className="table-wrap">
            <table className="data">
              <thead>
                <tr>
                  <th className="num">{locus.paramNames[1]}</th>
                  <th className="num">{locus.paramNames[0]}</th>
                  <th className="num">h</th>
                  <th className="num">h dot</th>
                  <th className="num">h ddot</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {shown.map((row) => (
                  <tr key={row.index}>
                    <td className="num">{fmt(row.secondary)}</td>
                    <td className="num">{fmt(row.primary)}</td>
                    <td className="num">{fmt(row.h)}</td>
                    <td className="num">{fmt(row.hdot)}</td>
                    <td className="num">{fmt(row.hddot)}</td>
                    <td style={{ color: statusColor(row.status) }}>{statusLabel(row.status)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {extra > 0 && <div className="inspect-note">{extra} more locus samples omitted from this table.</div>}
        </section>
      </div>
    )
  }

  const points = grazing?.points ?? []
  const warnings = grazing?.warnings ?? []
  const shown = points.slice(0, 120)
  const extra = Math.max(0, points.length - shown.length)
  const status = grazing?.status ?? 'unavailable'
  return (
    <div className="mode-report filippov-report-surface">
      <section className="certificate-card" style={{ borderColor: statusColor(status) }}>
        <div className="region-cert-card-head">
          <span className="region-cert-id">{title}</span>
          <span className="region-cert-badge" style={{ borderColor: statusColor(status), color: statusColor(status) }}>
            {statusLabel(status)}
          </span>
          <span>{points.length} point{points.length === 1 ? '' : 's'}</span>
        </div>
        <div className="inspect-note">
          {grazing?.eventName ?? 'Switching guard'} over t ∈ [{fmt(grazing?.tspan?.[0])}, {fmt(grazing?.tspan?.[1])}]
        </div>
      </section>
      <section>
        <h3>Grazing points</h3>
        {shown.length === 0 ? (
          <div className="inspect-note">No accepted grazing or degenerate tangencies were found in the sampled trajectory.</div>
        ) : (
          <div className="table-wrap">
            <table className="data">
              <thead>
                <tr>
                  <th className="num">t</th>
                  <th className="num">h</th>
                  <th className="num">h dot</th>
                  <th className="num">h ddot</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {shown.map((point, index) => (
                  <tr key={`${point.time}:${index}`}>
                    <td className="num">{fmt(point.time)}</td>
                    <td className="num">{fmt(point.guardValue)}</td>
                    <td className="num">{fmt(point.normalVelocity)}</td>
                    <td className="num">{fmt(point.normalAcceleration)}</td>
                    <td style={{ color: statusColor(point.status) }}>{statusLabel(point.status)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {extra > 0 && <div className="inspect-note">{extra} more points omitted from this table.</div>}
        {warnings.length > 0 && (
          <div className="inspect-note">{warnings.length} guard-evaluation warning{warnings.length === 1 ? '' : 's'} recorded.</div>
        )}
      </section>
    </div>
  )
}
