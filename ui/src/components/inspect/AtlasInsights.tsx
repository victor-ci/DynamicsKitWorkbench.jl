import { formatCompactNumber } from '../../format-utils'
import type { AtlasGapSpec, AtlasOverlaySpec, AtlasWindowSpec } from '../../plot/types'
import { useRefineStore } from '../../store/refine'

/** Coverage summary plus the windows/gaps tables for atlas sessions (legacy
 * #atlasInsightsSection). "Select interval" stages the window's or gap's
 * parameter range as the refinement selection for a manual pass. */
export function AtlasInsights({ atlas }: { atlas: AtlasOverlaySpec }) {
  const setSelection = useRefineStore((s) => s.setSelection)
  const windows = atlas.windows ?? []
  const gaps = atlas.gaps ?? []
  const coverage = atlas.coverageSummary ?? {}
  const unresolvedCount = windows.filter((w) => w.status !== 'recovered').length

  const stat = (value: unknown, fallback: number) => {
    const numeric = Number(value)
    return Number.isFinite(numeric) ? numeric : fallback
  }
  const stats: [number, string][] = [
    [stat(coverage.covered, 0), 'Covered'],
    [stat(coverage.partial, 0), 'Partial'],
    [stat(coverage.unresolved, 0), 'Unresolved'],
    [stat(coverage.windowCount, windows.length), 'Windows'],
    [stat(coverage.branchCount, 0), 'Branches'],
    [gaps.length, 'Gaps'],
  ]

  const followUp = unresolvedCount
    ? gaps.length
      ? 'Use “Select interval” on a window or gap to stage it for a manual refinement pass.'
      : `${unresolvedCount} window${unresolvedCount === 1 ? '' : 's'} remain non-recovered with no retryable gaps left — use “Select interval” on a failed or partial window to continue manually.`
    : 'Atlas recovered all tracked windows. “Select interval” still works for targeted cleanup or denser continuation.'

  const selectInterval = (lo?: number, hi?: number) => {
    if (!Number.isFinite(Number(lo)) || !Number.isFinite(Number(hi))) return
    const xMin = Math.min(Number(lo), Number(hi))
    const xMax = Math.max(Number(lo), Number(hi))
    setSelection({ xMin, xMax, yMin: -Infinity, yMax: Infinity })
  }

  const range = (item: AtlasWindowSpec | AtlasGapSpec) =>
    `[${formatCompactNumber(item.paramMin)}, ${formatCompactNumber(item.paramMax)}]`

  return (
    <>
      <span className="micro">Atlas coverage &amp; gaps</span>
      <div className="atlas-stats num">
        {stats.map(([value, label]) => (
          <div className="atlas-stat" key={label}>
            <span className="atlas-stat-value">{value}</span>
            <span className="atlas-stat-label">{label}</span>
          </div>
        ))}
      </div>
      <span className="set-note" style={unresolvedCount ? { color: 'var(--accent)' } : undefined}>
        {followUp}
      </span>

      {windows.length > 0 && (
        <div className="atlas-list">
          {windows.map((window, index) => (
            <div className="atlas-item" key={index}>
              <span className="mono num">
                P{window.period ?? '?'} · {range(window)}
              </span>
              <span className="atlas-item-meta">
                <span className={'atlas-chip' + (window.status === 'recovered' ? ' good' : window.status === 'partial' ? ' warn' : '')}>
                  {window.status ?? 'unknown'}
                </span>
                <span className="atlas-chip">{window.classification || 'periodic'}</span>
                <span>
                  support {window.support ?? 0} · conf {formatCompactNumber(window.confidence, 3)}
                </span>
              </span>
              <button
                type="button"
                className="btn sm ghost"
                onClick={() => selectInterval(window.paramMin, window.paramMax)}
              >
                Select interval
              </button>
            </div>
          ))}
        </div>
      )}

      {gaps.length > 0 && (
        <div className="atlas-list">
          {gaps.map((gap, index) => (
            <div className="atlas-item" key={index}>
              <span className="mono num">
                P{gap.period ?? '?'} · {range(gap)}
              </span>
              <span className="atlas-item-meta">
                <span className="atlas-chip crit">{gap.reason ?? 'gap'}</span>
                <span className={'atlas-chip' + (gap.retryable ? ' warn' : '')}>
                  {gap.retryable ? 'retryable' : 'final'}
                </span>
                <span>
                  conf {formatCompactNumber(gap.confidence, 3)} · depth {gap.depth ?? 0}
                </span>
              </span>
              <button
                type="button"
                className="btn sm ghost"
                onClick={() => selectInterval(gap.paramMin, gap.paramMax)}
              >
                Select interval
              </button>
            </div>
          ))}
        </div>
      )}
      {windows.length === 0 && gaps.length === 0 && (
        <span className="set-note">No atlas windows or gaps were returned.</span>
      )}
    </>
  )
}
