/**
 * CertificateSurface — renders a RobustChaosCertificatePayload as a structured
 * evidence audit. Layout follows design homes: the toolbar carries only the
 * title/subtitle (handled by WorkbenchPage); counts/score/timing belong in the
 * status strip (also WorkbenchPage); this surface shows the body content.
 *
 * Drill-down callbacks are injected from WorkbenchPage so this component
 * remains presentational.
 *
 * Sections:
 *  1. Overall verdict card
 *  2. Three evidence-layer cards (Lyapunov, Atlas, Basins)
 *  3. Stable-window audit table (capped at MAX_STABLE_WINDOWS)
 *  4. Ordered certificate-item audit list (capped at MAX_CERT_ITEMS)
 */

import React from 'react'
import type { RobustChaosCertificatePayload, StableWindowEvidence, CertificateItem } from '../api/types'
import { certificateAuditRows, formatFiniteNumber, formatFinitePercent } from '../schema/certificate-view'

const MAX_STABLE_WINDOWS = 20
const MAX_CERT_ITEMS = 40

type Verdict = 'certified' | 'fragile' | 'inconclusive' | string

export interface CertDrillCallbacks {
  onViewLyapunov?: () => void
  onViewAtlas?: () => void
  onViewBasins?: () => void
  /** Stage a fresh Lyapunov sweep over the certificate interval. */
  onRerunLyapunov?: () => void
  /** Stage a fresh basin map at the representative basin parameter. */
  onRerunBasins?: () => void
  /** Stage a fresh atlas run narrowed to a stable-window evidence interval. */
  onRerunWindow?: (window: StableWindowEvidence) => void
}

interface Props extends CertDrillCallbacks {
  certificate: RobustChaosCertificatePayload
}

// --- helpers ---------------------------------------------------------------

function verdictColor(verdict: Verdict): string {
  switch (verdict) {
    case 'certified':
    case 'pass':
      return 'var(--good)'
    case 'fragile':
    case 'fail':
      return 'var(--crit)'
    case 'inconclusive':
      return 'var(--accent)'
    default:
      return 'var(--ink-2)'
  }
}

function verdictLabel(verdict: Verdict): string {
  switch (verdict) {
    case 'certified':    return 'Certified'
    case 'fragile':      return 'Fragile'
    case 'inconclusive': return 'Inconclusive'
    case 'pass':         return 'Pass'
    case 'fail':         return 'Fail'
    default:             return verdict ?? '—'
  }
}

function pct(fraction: number): string {
  return formatFinitePercent(fraction, true)
}

function fmt2(n: number | null | undefined): string {
  return formatFiniteNumber(n, 4)
}

// --- sub-components --------------------------------------------------------

const styles: Record<string, React.CSSProperties> = {
  surface: {
    display: 'flex',
    flexDirection: 'column',
    gap: '12px',
    padding: '16px',
    fontSize: '13px',
    color: 'var(--ink)',
    overflowY: 'auto',
    scrollbarGutter: 'stable',
  },
  card: {
    borderRadius: '6px',
    border: '1px solid var(--border)',
    padding: '12px 16px',
    background: 'var(--surface)',
  },
  cardTitle: {
    fontWeight: 600,
    fontSize: '12px',
    textTransform: 'uppercase' as const,
    letterSpacing: '0.04em',
    marginBottom: '8px',
    color: 'var(--ink-2)',
  },
  verdictBadge: {
    display: 'inline-block',
    padding: '4px 10px',
    borderRadius: '4px',
    fontWeight: 700,
    fontSize: '15px',
    letterSpacing: '0.02em',
  },
  metric: {
    display: 'flex',
    flexDirection: 'column' as const,
    gap: '2px',
  },
  metricLabel: {
    fontSize: '11px',
    color: 'var(--ink-2)',
    textTransform: 'uppercase' as const,
    letterSpacing: '0.04em',
  },
  metricValue: {
    fontSize: '14px',
    fontWeight: 500,
  },
  table: {
    width: '100%',
    borderCollapse: 'collapse' as const,
    fontSize: '12px',
  },
  th: {
    textAlign: 'left' as const,
    padding: '4px 8px',
    borderBottom: '1px solid var(--border)',
    color: 'var(--ink-2)',
    fontWeight: 600,
    fontSize: '11px',
    textTransform: 'uppercase' as const,
  },
  td: {
    padding: '4px 8px',
    borderBottom: '1px solid var(--border)',
    color: 'var(--ink)',
  },
  note: {
    fontSize: '11px',
    color: 'var(--ink-2)',
    fontStyle: 'italic',
    marginTop: '4px',
  },
}

function VerdictCard({ cert }: { cert: RobustChaosCertificatePayload }) {
  const v = cert.overallVerdict as Verdict
  return (
    <section className="certificate-card" style={{ ...styles.card, background: 'var(--surface-2)', borderColor: verdictColor(v) }}>
      <div style={styles.cardTitle}>Overall verdict</div>
      <div style={{ display: 'flex', alignItems: 'baseline', gap: '16px', flexWrap: 'wrap' }}>
        <span
          style={{
            ...styles.verdictBadge,
            background: 'var(--surface)',
            border: `1px solid ${verdictColor(v)}`,
            color: verdictColor(v),
          }}
        >
          {verdictLabel(v)}
        </span>
        <span style={{ fontSize: '12px', color: 'var(--ink-2)' }}>
          Interval: [{cert.paramMin.toFixed(4)}, {cert.paramMax.toFixed(4)}]
        </span>
      </div>
      <p style={styles.note}>
        Verdict is bounded to the configured sampling/search periods and grid; it is not a
        mathematical proof of chaos.{' '}
        <em>:certified</em> = all three layers passed.{' '}
        <em>:fragile</em> = contrary evidence.{' '}
        <em>:inconclusive</em> = insufficient coverage.
      </p>
    </section>
  )
}

function LyapunovCard({
  cert,
  onViewLyapunov,
  onRerunLyapunov,
}: {
  cert: RobustChaosCertificatePayload
  onViewLyapunov?: () => void
  onRerunLyapunov?: () => void
}) {
  const v = cert.lyapunovVerdict as Verdict
  return (
    <div className="certificate-card certificate-evidence-card" style={styles.card}>
      <div style={styles.cardTitle}>
        Lyapunov layer{' '}
        <span style={{ color: verdictColor(v), fontWeight: 700, textTransform: 'none' }}>
          — {verdictLabel(v)}
        </span>
      </div>
      <div className="certificate-metrics">
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Positive fraction</span>
          <span style={styles.metricValue}>{pct(cert.lyapunovPositiveFraction)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Resolved fraction</span>
          <span style={styles.metricValue}>{pct(cert.lyapunovResolvedFraction)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Min resolved λ</span>
          <span style={styles.metricValue}>{fmt2(cert.lyapunovMinResolvedExponent)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Total samples</span>
          <span style={styles.metricValue}>{cert.lyapunovNTotal}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Resolved</span>
          <span style={styles.metricValue}>{cert.lyapunovNResolved}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Positive</span>
          <span style={styles.metricValue}>{cert.lyapunovNPositive}</span>
        </div>
      </div>
      {(onViewLyapunov || onRerunLyapunov) && (
        <div className="certificate-actions">
          {onViewLyapunov && (
            <button className="btn sm" onClick={onViewLyapunov} title="View the exact Lyapunov sweep retained by this certificate">
              View stored sweep
            </button>
          )}
          {onRerunLyapunov && (
            <button className="btn sm" onClick={onRerunLyapunov} title="Stage a fresh Lyapunov sweep with editable settings">
              Rerun with adjustments
            </button>
          )}
        </div>
      )}
    </div>
  )
}

function AtlasCard({
  cert,
  onViewAtlas,
}: {
  cert: RobustChaosCertificatePayload
  onViewAtlas?: () => void
}) {
  const v = cert.atlasVerdict as Verdict
  const searchedPeriods = cert.atlasSearchedPeriods.join(', ') || '—'
  return (
    <div className="certificate-card certificate-evidence-card" style={styles.card}>
      <div style={styles.cardTitle}>
        Atlas layer{' '}
        <span style={{ color: verdictColor(v), fontWeight: 700, textTransform: 'none' }}>
          — {verdictLabel(v)}
        </span>
      </div>
      <div className="certificate-metrics">
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Searched periods</span>
          <span style={{ ...styles.metricValue, fontSize: '12px' }}>{searchedPeriods}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Search complete</span>
          <span style={styles.metricValue}>{cert.atlasSearchComplete ? 'Yes' : 'No'}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Coverage effort</span>
          <span style={styles.metricValue}>{pct(cert.atlasCoverageEffort)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Windows</span>
          <span style={styles.metricValue}>{cert.atlasNWindows}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Covered</span>
          <span style={styles.metricValue}>{cert.atlasNCovered}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Unresolved</span>
          <span style={styles.metricValue}>{cert.atlasNUnresolved}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Gaps</span>
          <span style={styles.metricValue}>{cert.atlasNGaps}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Stable windows</span>
          <span style={styles.metricValue}>{cert.stableEvidence.length}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Unresolved stability</span>
          <span style={styles.metricValue}>{cert.atlasUnresolvedStabilityCount}</span>
        </div>
      </div>
      {onViewAtlas && (
        <div className="certificate-actions">
          <button className="btn sm" onClick={onViewAtlas} title="View the exact continuation atlas retained by this certificate">
            View stored atlas
          </button>
        </div>
      )}
    </div>
  )
}

function BasinsCard({
  cert,
  onViewBasins,
  onRerunBasins,
}: {
  cert: RobustChaosCertificatePayload
  onViewBasins?: () => void
  onRerunBasins?: () => void
}) {
  const v = cert.basinVerdict as Verdict
  return (
    <div className="certificate-card certificate-evidence-card" style={styles.card}>
      <div style={styles.cardTitle}>
        Basins layer{' '}
        <span style={{ color: verdictColor(v), fontWeight: 700, textTransform: 'none' }}>
          — {verdictLabel(v)}
        </span>
      </div>
      <div className="certificate-metrics">
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Eval parameter</span>
          <span style={styles.metricValue}>{cert.basinParam.toFixed(4)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Chaotic fraction</span>
          <span style={styles.metricValue}>{pct(cert.basinChaoticFraction)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Resolved fraction</span>
          <span style={styles.metricValue}>{pct(cert.basinResolvedFraction)}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Total ICs</span>
          <span style={styles.metricValue}>{cert.basinNTotal}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Resolved</span>
          <span style={styles.metricValue}>{cert.basinNResolved}</span>
        </div>
        <div style={styles.metric}>
          <span style={styles.metricLabel}>Chaotic</span>
          <span style={styles.metricValue}>{cert.basinNChaotic}</span>
        </div>
      </div>
      {Object.keys(cert.basinClassCounts).length > 0 && (
        <div style={{ marginTop: '8px', fontSize: '11px', color: 'var(--ink-2)' }}>
          Class counts:{' '}
          {Object.entries(cert.basinClassCounts)
            .map(([k, n]) => `${k}: ${n}`)
            .join(' · ')}
        </div>
      )}
      {(onViewBasins || onRerunBasins) && (
        <div className="certificate-actions">
          {onViewBasins && (
            <button className="btn sm" onClick={onViewBasins} title="View the final per-seed classifications retained by this certificate">
              View stored classifications
            </button>
          )}
          {onRerunBasins && (
            <button className="btn sm" onClick={onRerunBasins} title="Stage a fresh basin map with editable settings">
              Rerun with adjustments
            </button>
          )}
        </div>
      )}
    </div>
  )
}

function StableWindowsTable({
  windows,
  onRerunWindow,
}: {
  windows: StableWindowEvidence[]
  onRerunWindow?: (window: StableWindowEvidence) => void
}) {
  const shown = windows.slice(0, MAX_STABLE_WINDOWS)
  const omitted = windows.length - shown.length
  return (
    <div className="certificate-card" style={styles.card}>
      <div style={styles.cardTitle}>
        Stable windows detected ({windows.length}
        {omitted > 0 ? `, showing first ${MAX_STABLE_WINDOWS}` : ''})
      </div>
      {shown.length === 0 ? (
        <div style={styles.note}>No stable windows detected in the searched intervals.</div>
      ) : (
        <>
          <div className="certificate-table-scroll">
            <table style={styles.table}>
              <thead>
                <tr>
                  <th scope="col" style={styles.th}>Branch</th>
                  <th scope="col" style={styles.th}>Window</th>
                  <th scope="col" style={styles.th}>Period</th>
                  <th scope="col" style={styles.th}>Param min</th>
                  <th scope="col" style={styles.th}>Param max</th>
                  <th scope="col" style={styles.th}>Stable samples</th>
                  {onRerunWindow && <th scope="col" style={styles.th}>Action</th>}
                </tr>
              </thead>
              <tbody>
                {shown.map((w) => (
                  <tr key={`${w.branchId}-${w.windowId}`}>
                    <td style={styles.td}>{w.branchId}</td>
                    <td style={styles.td}>{w.windowId}</td>
                    <td style={styles.td}>{w.period}</td>
                    <td style={styles.td}>{w.paramMin.toFixed(5)}</td>
                    <td style={styles.td}>{w.paramMax.toFixed(5)}</td>
                    <td style={styles.td}>{w.stableSampleCount}</td>
                    {onRerunWindow && (
                      <td style={{ ...styles.td, textAlign: 'right' }}>
                        <button
                          className="btn sm"
                          onClick={() => onRerunWindow(w)}
                          title={`Stage a fresh atlas run over [${w.paramMin.toFixed(5)}, ${w.paramMax.toFixed(5)}] period ${w.period}`}
                        >
                          Rerun window
                        </button>
                      </td>
                    )}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {omitted > 0 && (
            <div style={styles.note}>
              {omitted} additional window{omitted !== 1 ? 's' : ''} omitted from display.
            </div>
          )}
          <p style={{ ...styles.note, marginTop: '6px' }}>
            Stable evidence is sampled and bounded to the searched periods; rows represent detected
            windows, not a complete enumeration.
          </p>
        </>
      )}
    </div>
  )
}

function CertificateItemsList({ items }: { items: CertificateItem[] }) {
  const rows = certificateAuditRows(items)
  const shown = rows.slice(0, MAX_CERT_ITEMS)
  const omitted = rows.length - shown.length
  return (
    <div className="certificate-card" style={styles.card}>
      <div style={styles.cardTitle}>
        Certificate audit trail ({items.length} item{items.length !== 1 ? 's' : ''}
        {omitted > 0 ? `, showing first ${MAX_CERT_ITEMS}` : ''})
      </div>
      {shown.length === 0 ? (
        <div style={styles.note}>No certificate items.</div>
      ) : (
        <>
          <div className="certificate-table-scroll">
            <table className="certificate-audit-table" style={styles.table}>
              <thead>
                <tr>
                  <th scope="col" style={styles.th}>Verdict</th>
                  <th scope="col" style={styles.th}>Layer</th>
                  <th scope="col" style={styles.th}>Metrics</th>
                </tr>
              </thead>
              <tbody>
                {shown.map((item) => (
                  <tr key={item.layer}>
                    <td style={{ ...styles.td, color: verdictColor(item.verdict), fontWeight: 700 }}>
                      {verdictLabel(item.verdict)}
                    </td>
                    <td style={styles.td}>{item.layer}</td>
                    <td style={{ ...styles.td, color: 'var(--ink-2)' }}>
                      {item.detail}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {omitted > 0 && (
            <div style={styles.note}>
              {omitted} additional item{omitted !== 1 ? 's' : ''} omitted from display.
            </div>
          )}
        </>
      )}
    </div>
  )
}

// --- main export -----------------------------------------------------------

export function CertificateSurface({
  certificate,
  onViewLyapunov,
  onViewAtlas,
  onViewBasins,
  onRerunLyapunov,
  onRerunBasins,
  onRerunWindow,
}: Props) {
  return (
    <div className="certificate-surface mono num" style={styles.surface}>
      <VerdictCard cert={certificate} />
      <div className="certificate-layer-grid">
        <LyapunovCard
          cert={certificate}
          onViewLyapunov={onViewLyapunov}
          onRerunLyapunov={onRerunLyapunov}
        />
        <AtlasCard cert={certificate} onViewAtlas={onViewAtlas} />
        <BasinsCard
          cert={certificate}
          onViewBasins={onViewBasins}
          onRerunBasins={onRerunBasins}
        />
      </div>
      <StableWindowsTable windows={certificate.stableEvidence} onRerunWindow={onRerunWindow} />
      <CertificateItemsList items={certificate.certificateItems} />
    </div>
  )
}
