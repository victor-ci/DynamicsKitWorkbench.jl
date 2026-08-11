import { useMemo, useRef, useState } from 'react'
import { useRunStore } from '../../store/run'
import { branchIsVisible, useBranchViewStore } from '../../store/branch-view'
import { usePlotControlsStore } from '../../store/plot-controls'
import { periodColor } from '../../plot/color-utils'
import {
  censusRows,
  clampKnotIndex,
} from '../../plot/reachability-census'
import type { ReachabilityKnot, ReachabilityPlotPayload } from '../../api/types'
import {
  borderCollisionPresentation,
  normalFormPresentation,
  normalizeSpecialPointTypeKey,
  specialPointStyle,
} from '../../plot/special-points'
import {
  codim2TableRows,
  type Codim2TableRow,
} from '../../plot/codim2-special-points'
import {
  connectionEventRows,
  connectionKindLabel,
  connectionTestStatusRows,
  type ConnectionEventRow,
  type ConnectionTestStatusRow,
} from '../../plot/homoclinic-events'
import { continuationFailureSummary } from '../../schema/continuation-view'
import type { BorderScenarioPredictionSpec, HeatmapPlotSpec, OverlayPlotSpec, PlotSpec, ScatterPlotSpec, SnapshotPlotSpec, SpecialPointSpec } from '../../plot/types'
import type { BranchLike } from '../../plot/branch-visibility-utils'
import { DocDot } from '../configure/OptionField'

interface BranchRow {
  id: string
  layer: 'current' | 'preview'
  period: number
  source: string
  pointCount: number
  stableCount: number
  unstableCount: number
  generation: number
}

interface SpecialPointRow {
  id: string
  layer: BranchRow['layer']
  type: string
  label: string
  param: number
  period: number
  branchId: string
  coefficient: string
  classification: string
  status: string
}

interface BorderCollisionRow {
  id: string
  layer: BranchRow['layer']
  event: string
  period: number
  param: number
  parameterLocated: boolean
  branchId: string
  scenarioLabel: string
  statusLabel: string
  ok: boolean
  companion: boolean
  predictionLabel: string
  predictionSummary: string
  summary: string
}

function snapshotRows(snapshot: SnapshotPlotSpec | null | undefined, layer: BranchRow['layer']): BranchRow[] {
  return (snapshot?.branches ?? []).map((branch) => ({
    id: String(branch.id ?? ''),
    layer,
    period: Number(branch.period) || 0,
    source: String(branch.source ?? ''),
    pointCount: Number(branch.pointCount) || 0,
    stableCount: Number(branch.stableCount) || 0,
    unstableCount: Number(branch.unstableCount) || 0,
    generation: Number(branch.generation) || 0,
  }))
}

function stabilityLabel(row: BranchRow): { label: string; tone: 'ok' | 'bad' | 'mixed' } {
  if (row.unstableCount === 0) return { label: 'stable', tone: 'ok' }
  if (row.stableCount === 0) return { label: 'unstable', tone: 'bad' }
  return { label: 'mixed', tone: 'mixed' }
}

function specialPointRows(
  snapshot: SnapshotPlotSpec | null | undefined,
  layer: SpecialPointRow['layer'],
): SpecialPointRow[] {
  return (snapshot?.specialPoints ?? [])
    // BCB interpretation has its own bounded subsection; keep the normal-form
    // table to genuine BifurcationKit special points.
    .filter((point) => normalizeSpecialPointTypeKey(point.type) !== 'bcb')
    .map((point: SpecialPointSpec) => {
      const param = Number(point.param)
      if (!Number.isFinite(param)) return null
      const type = String(point.type ?? '')
      const normal = normalFormPresentation(point.normalForm)
      const multiplier = Array.isArray(point.criticalMultiplier)
        ? point.criticalMultiplier.join(':')
        : ''
      return {
        id: `${layer}:${point.branchId ?? ''}:${type}:${param}:${multiplier}`,
        layer,
        type,
        label: specialPointStyle(type).label,
        param,
        period: Number(point.period) || 0,
        branchId: String(point.branchId ?? ''),
        coefficient: normal?.coefficient ?? '—',
        classification:
          normal?.criticality === 'unclassified'
            ? normal.status
            : (normal?.criticality ?? '—'),
        status: normal?.status ?? 'unavailable',
      }
    })
    .filter((row): row is SpecialPointRow => row !== null)
}

function borderCollisionRows(
  snapshot: SnapshotPlotSpec | null | undefined,
  layer: BorderCollisionRow['layer'],
): BorderCollisionRow[] {
  return (snapshot?.specialPoints ?? [])
    .filter((point) => normalizeSpecialPointTypeKey(point.type) === 'bcb')
    .map((point: SpecialPointSpec, pointIndex) => {
      const param = Number(point.param)
      if (!Number.isFinite(param)) return null
      const bcb = borderCollisionPresentation(point)
      const prediction = borderScenarioPredictionPresentation(point.scenarioPrediction)
      const event = typeof point.event === 'string' && point.event ? point.event : 'border'
      return {
        id: `${layer}:${point.branchId ?? ''}:bcb:${point.pointIndex ?? ''}:${point.guardComponent ?? ''}:${point.collidingPhase ?? ''}:${pointIndex}`,
        layer,
        event,
        period: Number(point.period) || 0,
        param,
        parameterLocated: point.parameterLocated !== false,
        branchId: String(point.branchId ?? ''),
        scenarioLabel: bcb.scenarioLabel,
        statusLabel: bcb.statusLabel,
        ok: bcb.ok,
        companion: bcb.companion,
        predictionLabel: prediction.label,
        predictionSummary: prediction.summary,
        summary: [bcb.summary, prediction.summary].filter(Boolean).join(' · '),
      }
    })
    .filter((row): row is BorderCollisionRow => row !== null)
}

function humanLabel(value: unknown): string {
  return String(value ?? '')
    .replace(/^:+/, '')
    .replace(/_/g, ' ')
    .replace(/\b\w/g, (match) => match.toUpperCase())
}

function borderScenarioPredictionPresentation(prediction: BorderScenarioPredictionSpec | null | undefined): {
  label: string
  summary: string
} {
  if (!prediction || typeof prediction !== 'object') return { label: '—', summary: '' }
  const model = String(prediction.model ?? '')
  const status = String(prediction.status ?? '')
  const verdict = String(prediction.robustChaosVerdict ?? '')
  const cascade = String(prediction.predictedCascade ?? '')
  const inference = typeof prediction.inference === 'string' ? prediction.inference : ''
  if (status === 'refused') {
    return { label: 'Refused', summary: inference || 'Prediction refused by the library.' }
  }
  if (model === 'bcnf_2d') {
    const label =
      verdict === 'glendinning_fixed_point_candidate'
        ? 'BCNF chaos candidate'
        : verdict === 'byg_trapping_candidate'
          ? 'BCNF trapping candidate'
          : verdict === 'inside_bcnf_rc_wedge'
            ? 'BCNF wedge only'
            : 'No BCNF chaos'
    return { label, summary: inference || humanLabel(verdict) }
  }
  if (model === 'scalar_pwl' || cascade === 'period_adding_order') {
    const rungs = Array.isArray(prediction.periodAddingRungs)
      ? prediction.periodAddingRungs
          .map((rung) => `${String(rung.word ?? '') || '?'}(P${Number(rung.period) || 0})`)
          .slice(0, 5)
          .join(' → ')
      : ''
    return {
      label: 'Farey order',
      summary: [rungs ? `${rungs}.` : '', inference].filter(Boolean).join(' '),
    }
  }
  return { label: humanLabel(cascade || verdict || status) || '—', summary: inference }
}

const eyePath = (
  <svg viewBox="0 0 24 24" aria-hidden="true">
    <path d="M2 12s3.5-6 10-6 10 6 10 6-3.5 6-10 6-10-6-10-6z" />
    <circle cx="12" cy="12" r="2.6" />
  </svg>
)
const eyeOffPath = (
  <svg viewBox="0 0 24 24" aria-hidden="true">
    <path d="M4 4l16 16M9.9 5.2A10.8 10.8 0 0 1 12 5c6.5 0 10 7 10 7a17 17 0 0 1-3 3.6M6 7.5A15.6 15.6 0 0 0 2 12s3.5 7 10 7a10 10 0 0 0 3.3-.6" />
  </svg>
)

// Refined atlases can carry very many branches; past this count the table
// windows its rows on scroll instead of mounting them all.
const VIRTUALIZE_THRESHOLD = 120
const ROW_HEIGHT = 33
const OVERSCAN = 12

const REACH_BRANCH_WINDOW = 200

/** Branch-reachability census: knot chips + the seven-category seed breakdown
 * for the selected knot, plus a per-source-branch matched-fraction table.
 * Period is descriptive, never an identity claim. */
function ReachabilityCensus({ payload }: { payload: ReachabilityPlotPayload }) {
  const knots = payload.knots ?? []
  const [selected, setSelected] = useState(0)
  const index = clampKnotIndex(payload, selected)
  const knot: ReachabilityKnot | null = knots[index] ?? null
  const paramName = payload.paramName || 'parameter'

  if (knots.length === 0) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>This basin-reachability run produced no parameter knots.</span>
      </div>
    )
  }

  const rows = knot ? censusRows(knot.counts) : []
  const total = knot?.counts.total ?? 0
  const branches = (knot?.branches ?? []).slice(0, REACH_BRANCH_WINDOW)
  const branchOverflow = (knot?.branches?.length ?? 0) - branches.length

  return (
    <>
      <span className="micro">Parameter knot ({paramName})</span>
      <div className="chip-row" role="group" aria-label="Parameter knots">
        {knots.map((k, i) => (
          <button
            key={i}
            type="button"
            className={'ctx-chip' + (i === index ? ' active' : '')}
            aria-pressed={i === index}
            onClick={() => setSelected(i)}
          >
            {Number(k.param).toPrecision(4)}
          </button>
        ))}
      </div>
      <span className="micro">
        Seed census · {total} seeds
        <DocDot doc="Each seed's minimal-period cycle is period-gated, phase-matched by geometry, and assigned only to a stable covered source branch. The seven categories sum to the full seed denominator." />
      </span>
      <table className="data">
        <thead>
          <tr>
            <th>Category</th>
            <th className="num">Count</th>
            <th className="num">Fraction</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.key}>
              <td>{r.label}</td>
              <td className="num">{r.count}</td>
              <td className="num">{(r.fraction * 100).toFixed(1)}%</td>
            </tr>
          ))}
        </tbody>
      </table>
      <span className="micro">Source branches at this knot</span>
      <table className="data">
        <thead>
          <tr>
            <th>Branch</th>
            <th className="num">Period</th>
            <th>Stable</th>
            <th>Covered</th>
            <th className="num">Confidence</th>
            <th className="num">Matched</th>
          </tr>
        </thead>
        <tbody>
          {branches.map((b, i) => (
            <tr key={`${b.branchId}-${i}`}>
              <td title={b.branchId}>{String(b.branchId).slice(0, 8)}</td>
              <td className="num">P{b.period}</td>
              <td>{b.stable ? 'yes' : 'no'}</td>
              <td>{b.covered ? 'yes' : 'no'}</td>
              <td className="num">{Number(b.confidence).toFixed(2)}</td>
              <td className="num">{(Number(b.matchedFraction) * 100).toFixed(1)}%</td>
            </tr>
          ))}
        </tbody>
      </table>
      {branchOverflow > 0 && (
        <p className="set-note">+{branchOverflow} more source branches not shown.</p>
      )}
    </>
  )
}

// Cap for the organising-points table to keep rendering bounded; an honest overflow
// note is shown when the result set exceeds this limit.
const CODIM2_TABLE_CAP = 100

/** Bounded "Organising points" table for codim-2 heatmap sessions.
 * Renders the primary/secondary parameter coordinates, period, kind, locus, and
 * honest status (Sampled / Interpolated / Unavailable — never "classified"). */
function Codim2OrganisingPointsTable({ spec }: { spec: HeatmapPlotSpec }) {
  const allRows = useMemo(
    () => codim2TableRows(spec.codim2SpecialPoints),
    [spec.codim2SpecialPoints],
  )
  const rows = allRows.slice(0, CODIM2_TABLE_CAP)
  const overflow = allRows.length - rows.length

  const xLabel = typeof spec.layout?.xTitle === 'string' ? spec.layout.xTitle : 'Primary'
  const yLabel = typeof spec.layout?.yTitle === 'string' ? spec.layout.yTitle : 'Secondary'

  if (allRows.length === 0) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>
          No organising points were detected on the traced loci. Run with{' '}
          <code>engine=defining_system</code> and sufficient locus length for the
          test-function pass to locate codim-2 points.
        </span>
      </div>
    )
  }

  return (
    <>
      <span className="micro">Organising points · {allRows.length} detected</span>
      <div className="table-scroll">
        <table className="data">
          <thead>
            <tr>
              <th>Type</th>
              <th>Locus</th>
              <th className="num">{xLabel}</th>
              <th className="num">{yLabel}</th>
              <th className="num">Period</th>
              <th>Normal form</th>
              <th>Status</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row: Codim2TableRow) => (
              <tr key={row.id} title={row.normalFormSummary ?? undefined}>
                <td>{row.kindLabel}</td>
                <td>{row.locusLabel}</td>
                <td className="num">{row.primaryParam.toFixed(6)}</td>
                <td className="num">{row.secondaryParam.toFixed(6)}</td>
                <td className="num">P{row.period}</td>
                <td>{row.normalFormSummary ?? '—'}</td>
                <td>
                  <span
                    className={`stab ${row.status === 'unavailable' ? 'bad' : 'ok'}`}
                    title={row.testValue !== null ? `test value: ${row.testValue.toPrecision(5)}` : undefined}
                  >
                    <span className="dot" />
                    {row.statusLabel}
                  </span>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {overflow > 0 && (
        <p className="set-note">+{overflow} more organising points not shown (table capped at {CODIM2_TABLE_CAP}).</p>
      )}
    </>
  )
}

const CONNECTION_EVENT_TABLE_CAP = 100

function HomoclinicEventsTable({ spec }: { spec: ScatterPlotSpec }) {
  const connectionKind = String(spec.connectionKind ?? 'homoclinic')
  const allRows = useMemo(
    () => connectionEventRows(spec.specialPoints ?? []),
    [spec.specialPoints],
  )
  const rows = allRows.slice(0, CONNECTION_EVENT_TABLE_CAP)
  const overflow = allRows.length - rows.length
  const statusRows = useMemo(
    () => connectionTestStatusRows(spec.testStatuses),
    [spec.testStatuses],
  )
  const kindLabel = connectionKindLabel(connectionKind)
  if (allRows.length === 0 && statusRows.length === 0) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>No connecting-orbit test data is available for this locus.</span>
      </div>
    )
  }
  return (
    <>
      {allRows.length > 0 ? (
        <>
          <span className="micro">{kindLabel} events · {allRows.length} detected</span>
          <div className="table-scroll">
            <table className="data">
              <thead>
                <tr>
                  <th>Event</th>
                  <th className="num">Primary</th>
                  <th className="num">Secondary</th>
                  <th className="num">Test value</th>
                  <th>Status</th>
                  <th className="num">Quality</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row: ConnectionEventRow) => (
                  <tr key={row.id}>
                    <td title={row.kind}>{row.label}</td>
                    <td className="num">{row.primaryParam.toExponential(4)}</td>
                    <td className="num">{row.secondaryParam.toFixed(4)}</td>
                    <td className="num">{Number.isFinite(row.testValue) ? row.testValue.toExponential(3) : '—'}</td>
                    <td>{row.status}</td>
                    <td className="num">{(row.quality * 100).toFixed(0)}%</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {overflow > 0 && (
            <p className="set-note">
              +{overflow} more events not shown (table capped at {CONNECTION_EVENT_TABLE_CAP}).
            </p>
          )}
        </>
      ) : (
        <p className="set-note">No zero crossings were detected along this locus.</p>
      )}
      {statusRows.length > 0 && (
        <>
          <span className="micro">Test availability by locus sample</span>
          <div className="table-scroll">
            <table className="data">
              <thead>
                <tr>
                  <th>Test</th>
                  <th className="num">Available</th>
                  <th className="num">Unavailable</th>
                  <th className="num">Degenerate</th>
                </tr>
              </thead>
              <tbody>
                {statusRows.map((row: ConnectionTestStatusRow) => (
                  <tr key={row.kind}>
                    <td title={row.kind}>{row.label}</td>
                    <td className="num">{row.available}</td>
                    <td className="num">{row.unavailable}</td>
                    <td className="num">{row.degenerate}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
    </>
  )
}

export function BranchesTab({
  session: sessionOverride,
  emptyMessage = 'Run an analysis to see its branches.',
}: {
  session?: import('../../api/types').SessionPayload | null
  emptyMessage?: string
} = {}) {
  const storeSession = useRunStore((s) => s.session)
  const session = sessionOverride === undefined ? storeSession : sessionOverride
  const view = useBranchViewStore()
  const colorBy = usePlotControlsStore((s) => s.colorBy)
  const scrollRef = useRef<HTMLDivElement>(null)
  const [scrollTop, setScrollTop] = useState(0)

  const spec = session?.plot as PlotSpec | undefined
  const overlay = spec && typeof spec === 'object' && spec.kind === 'overlay' ? (spec as OverlayPlotSpec) : null

  const rows = useMemo(() => {
    if (!overlay) return []
    return [
      ...snapshotRows(overlay.currentSnapshot, 'current'),
      ...snapshotRows(overlay.previewSnapshot, 'preview'),
    ]
  }, [overlay])

  const branchLikes: BranchLike[] = useMemo(
    () => [
      ...((overlay?.currentSnapshot?.branches ?? []) as BranchLike[]),
      ...((overlay?.previewSnapshot?.branches ?? []) as BranchLike[]),
    ],
    [overlay],
  )
  const specialRows = useMemo(
    () =>
      [
        ...specialPointRows(overlay?.currentSnapshot, 'current'),
        ...specialPointRows(overlay?.previewSnapshot, 'preview'),
      ].sort((left, right) => left.param - right.param),
    [overlay],
  )
  const borderCollisions = useMemo(
    () =>
      [
        ...borderCollisionRows(overlay?.currentSnapshot, 'current'),
        ...borderCollisionRows(overlay?.previewSnapshot, 'preview'),
      ].sort((left, right) => left.param - right.param),
    [overlay],
  )
  const failureSummary = useMemo(
    () => continuationFailureSummary(session?.diagnostics),
    [session?.diagnostics],
  )

  const allPeriods = useMemo(
    () => [...new Set(rows.map((row) => row.period))].sort((a, b) => a - b),
    [rows],
  )
  const allSources = useMemo(
    () => [...new Set(rows.map((row) => row.source).filter(Boolean))].sort(),
    [rows],
  )
  const allGenerations = useMemo(
    () => [...new Set(rows.map((row) => row.generation))].sort((a, b) => a - b),
    [rows],
  )

  if (!session) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>{emptyMessage}</span>
      </div>
    )
  }
  if (spec && typeof spec === 'object' && spec.kind === 'reachability') {
    return <ReachabilityCensus payload={spec as ReachabilityPlotPayload} />
  }
  // Codim-2 heatmap sessions use Branches for their organising-point table.
  if (spec && typeof spec === 'object' && spec.kind === 'heatmap' &&
      session?.analysisType === 'codim2_curves') {
    return <Codim2OrganisingPointsTable spec={spec as HeatmapPlotSpec} />
  }
  if (spec && typeof spec === 'object' && spec.kind === 'scatter' &&
      session?.analysisType === 'homoclinic') {
    return <HomoclinicEventsTable spec={spec as ScatterPlotSpec} />
  }
  if (!overlay || rows.length === 0) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>
          {overlay
            ? 'This run produced no branches.'
            : 'Branches appear for analyses that produce them (atlas, continuation).'}
        </span>
      </div>
    )
  }

  const hasPreview = rows.some((row) => row.layer === 'preview')

  // Row windowing for very large tables: render only the scrolled-to slice
  // between two spacer rows sized to the hidden row counts.
  const virtualize = rows.length > VIRTUALIZE_THRESHOLD
  const viewportHeight = scrollRef.current?.clientHeight ?? 480
  const windowStart = virtualize
    ? Math.max(0, Math.floor(scrollTop / ROW_HEIGHT) - OVERSCAN)
    : 0
  const windowEnd = virtualize
    ? Math.min(rows.length, Math.ceil((scrollTop + viewportHeight) / ROW_HEIGHT) + OVERSCAN)
    : rows.length
  const visibleRows = rows.slice(windowStart, windowEnd)

  return (
    <>
      {failureSummary && (
        <div className="continuation-warning" role="status">
          {failureSummary.message}
        </div>
      )}
      <div style={{ display: 'flex', gap: 6 }}>
        <button className="btn sm" onClick={() => view.showAll()}>
          Show all
        </button>
        <button className="btn sm" onClick={() => view.hideAll(rows.map((row) => row.id))}>
          Hide all
        </button>
        <button className="btn sm ghost" disabled={!view.isolatedIds} onClick={() => view.releaseIsolation()}>
          Release isolation
        </button>
      </div>
      {allPeriods.length > 1 && (
        <>
          <span className="micro">Periods</span>
          <div className="chip-row" role="group" aria-label="Period filter">
            {allPeriods.map((period) => {
              const active = !view.selectedPeriods || view.selectedPeriods.includes(period)
              return (
                <button
                  key={period}
                  type="button"
                  className={'chip mono' + (active ? ' on' : '')}
                  aria-pressed={active}
                  onClick={() => view.togglePeriod(period, allPeriods)}
                >
                  P{period}
                </button>
              )
            })}
          </div>
        </>
      )}
      {allSources.length > 1 && (
        <>
          <span className="micro">Sources</span>
          <div className="chip-row" role="group" aria-label="Source filter">
            {allSources.map((source) => {
              const active = !view.selectedSources || view.selectedSources.includes(source)
              return (
                <button
                  key={source}
                  type="button"
                  className={'chip mono' + (active ? ' on' : '')}
                  aria-pressed={active}
                  onClick={() => view.toggleSource(source, allSources)}
                >
                  {source}
                </button>
              )
            })}
          </div>
        </>
      )}
      {allGenerations.length > 1 && (
        <>
          <span className="micro">Generations</span>
          <div className="chip-row" role="group" aria-label="Generation filter">
            {allGenerations.map((generation) => {
              const active = !view.selectedGenerations || view.selectedGenerations.includes(generation)
              return (
                <button
                  key={generation}
                  type="button"
                  className={'chip mono' + (active ? ' on' : '')}
                  aria-pressed={active}
                  onClick={() => view.toggleGeneration(generation, allGenerations)}
                >
                  g{generation}
                </button>
              )
            })}
          </div>
        </>
      )}
      <div
        className="table-scroll"
        ref={scrollRef}
        onScroll={(e) => {
          if (rows.length > VIRTUALIZE_THRESHOLD) setScrollTop(e.currentTarget.scrollTop)
        }}
      >
        <table className="data">
          <thead>
            <tr>
              <th></th>
              <th>Branch</th>
              <th>Stability</th>
              <th className="num">Pts</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            {windowStart > 0 && (
              <tr aria-hidden="true">
                <td colSpan={5} style={{ height: windowStart * ROW_HEIGHT, padding: 0, border: 0 }} />
              </tr>
            )}
            {visibleRows.map((row) => {
              const visible = branchIsVisible(view, row.id, row.period, row.source, row.generation)
              const stability = stabilityLabel(row)
              return (
                <tr
                  key={`${row.layer}:${row.id}`}
                  className={visible ? undefined : 'branch-hidden'}
                  onMouseEnter={() => view.setHovered(row.id)}
                  onMouseLeave={() => view.setHovered(null)}
                >
                  <td>
                    <span
                      className="swatch"
                      style={{ background: colorBy === 'stability' ? (stability.tone === 'bad' ? '#f87171' : '#60a5fa') : periodColor(row.period) }}
                    />
                  </td>
                  <td>
                    <div className="branch-name" title={`${row.source} · ${row.id}`}>
                      P{row.period}
                      {row.generation > 0 && <span className="gen-chip num">g{row.generation}</span>}
                      {hasPreview && row.layer === 'preview' && <span className="gen-chip">preview</span>}
                    </div>
                  </td>
                  <td>
                    <span className={`stab ${stability.tone}`}>
                      <span className="dot" />
                      {stability.label}
                    </span>
                  </td>
                  <td className="num">{row.pointCount.toLocaleString()}</td>
                  <td>
                    <div className="branch-actions">
                      <button
                        className="btn sm ghost"
                        title="Isolate this branch and its refinement descendants"
                        onClick={() => view.isolate(row.id, branchLikes)}
                      >
                        ⊙
                      </button>
                      <button
                        className={'eye' + (visible ? '' : ' off')}
                        title={visible ? 'Hide branch' : 'Show branch'}
                        aria-pressed={!visible}
                        onClick={() => view.toggleBranch(row.id)}
                      >
                        {visible ? eyePath : eyeOffPath}
                      </button>
                    </div>
                  </td>
                </tr>
              )
            })}
            {windowEnd < rows.length && (
              <tr aria-hidden="true">
                <td
                  colSpan={5}
                  style={{ height: (rows.length - windowEnd) * ROW_HEIGHT, padding: 0, border: 0 }}
                />
              </tr>
            )}
          </tbody>
        </table>
      </div>
      <span className="set-note num">
        {rows.length} branch{rows.length === 1 ? '' : 'es'}
        {view.isolatedIds ? ' · isolation active' : ''}
        {view.selectedPeriods ? ` · ${view.selectedPeriods.length}/${allPeriods.length} periods shown` : ''}
        {view.selectedSources ? ` · ${view.selectedSources.length}/${allSources.length} sources shown` : ''}
        {view.selectedGenerations
          ? ` · ${view.selectedGenerations.length}/${allGenerations.length} generations shown`
          : ''}
      </span>
      {specialRows.length > 0 && (
        <>
          <span className="micro">Special points</span>
          <div className="table-scroll" style={{ maxHeight: 240 }}>
            <table className="data">
              <thead>
                <tr>
                  <th>Kind</th>
                  <th className="num">Parameter</th>
                  <th>Normal form</th>
                </tr>
              </thead>
              <tbody>
                {specialRows.slice(0, 80).map((point) => (
                  <tr
                    key={point.id}
                    onMouseEnter={() => point.branchId && view.setHovered(point.branchId)}
                    onMouseLeave={() => view.setHovered(null)}
                  >
                    <td title={`${point.type} · P${point.period}`}>
                      {point.label}
                      {hasPreview && point.layer === 'preview' && (
                        <span className="gen-chip">preview</span>
                      )}
                    </td>
                    <td className="num">{point.param.toPrecision(7)}</td>
                    <td title={`Normal-form status: ${point.status}`}>
                      <div>{point.classification}</div>
                      <div className="num" style={{ whiteSpace: 'nowrap' }}>{point.coefficient}</div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <span className="set-note num">
            {specialRows.length} point{specialRows.length === 1 ? '' : 's'}
            {specialRows.length > 80 ? ' · showing first 80 by parameter' : ''}
          </span>
        </>
      )}
      {borderCollisions.length > 0 && (
        <>
          <span className="micro">Border collisions</span>
          <div className="table-scroll" style={{ maxHeight: 240 }}>
            <table className="data">
              <thead>
                <tr>
                  <th>Event</th>
                  <th className="num">P</th>
                  <th className="num">Parameter</th>
                  <th>Scenario / status</th>
                  <th>Prediction</th>
                </tr>
              </thead>
              <tbody>
                {borderCollisions.slice(0, 80).map((point) => (
                  <tr
                    key={point.id}
                    title={point.summary}
                    onMouseEnter={() => point.branchId && view.setHovered(point.branchId)}
                    onMouseLeave={() => view.setHovered(null)}
                  >
                    <td>
                      {point.event}
                      {point.companion && <span className="gen-chip">companion</span>}
                      {hasPreview && point.layer === 'preview' && (
                        <span className="gen-chip">preview</span>
                      )}
                    </td>
                    <td className="num">{point.period}</td>
                    <td className="num">
                      {point.parameterLocated ? point.param.toPrecision(7) : '—'}
                    </td>
                    <td>
                      <div>{point.scenarioLabel}</div>
                      <span className={`stab ${point.ok ? 'ok' : 'mixed'}`}>
                        <span className="dot" />
                        {point.statusLabel}
                      </span>
                    </td>
                    <td title={point.predictionSummary || undefined}>{point.predictionLabel}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <span className="set-note num">
            {borderCollisions.length} border collision{borderCollisions.length === 1 ? '' : 's'}
            {borderCollisions.length > 80 ? ' · showing first 80 by parameter' : ''}
          </span>
        </>
      )}
    </>
  )
}
