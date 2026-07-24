import { useEffect, useRef, useState } from 'react'
import { getAdaptiveView, getSessions } from '../../api/client'
import type { SessionListItem, SessionPayload } from '../../api/types'
import { canOverlayReference } from '../../plot/overlay-reference'
import { useCatalogStore } from '../../store/catalog'
import { useReferenceStore } from '../../store/reference'
import { useRunStore } from '../../store/run'
import { useUiStore } from '../../store/ui'
import {
  usePlotControlsStore,
  type HeatmapViewChoice,
  type LineStyleChoice,
  type LyapunovRangeMode,
} from '../../store/plot-controls'

const LINE_STYLES: { value: LineStyleChoice; label: string }[] = [
  { value: 'solid', label: 'Solid' },
  { value: 'dot', label: 'Dotted' },
  { value: 'dash', label: 'Dashed' },
  { value: 'longdash', label: 'Long dash' },
  { value: 'dashdot', label: 'Dash-dot' },
  { value: 'longdashdot', label: 'Long dash-dot' },
]
import { lyapunovDisplayFromControls, plotAvailableProperties } from '../../plot/build-figure'
import { resolveHeatmapView } from '../../plot/heatmap-utils'
import { TOLERANCE_LAYERS } from '../../plot/tolerance-figure'
import {
  useRegimeBoundaryStore,
  type RegimeBoundaryControls,
} from '../../store/regime-boundary'
import type { RegimeBoundaryEdgePolicy, RegimeBoundaryMode } from '../../api/types'
import { availableColorPropertiesForPlot, plotPropertyLabel } from '../../plot/plot-property-utils'
import { parseOptionalNumber } from '../../schema/form-utils'
import { DraftInput } from '../configure/DraftInput'
import { DocDot } from '../configure/OptionField'
import type { HeatmapPlotSpec, OverlayPlotSpec, PlotSpec } from '../../plot/types'

function Toggle({
  label,
  checked,
  onChange,
  doc,
}: {
  label: string
  checked: boolean
  onChange: (checked: boolean) => void
  doc?: string
}) {
  return (
    <div className="field">
      <label>
        {label}
        <DocDot doc={doc} />
      </label>
      <label className="switch">
        <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} />
        <span className="track" />
      </label>
    </div>
  )
}

function NumberControl({
  label,
  value,
  min,
  max,
  onCommit,
  doc,
}: {
  label: string
  value: number
  min: number
  max: number
  onCommit: (value: number) => void
  doc?: string
}) {
  return (
    <div className="field">
      <label>
        {label}
        <DocDot doc={doc} />
      </label>
      <DraftInput
        formatted={String(value)}
        commit={(raw) => {
          const parsed = Number(raw)
          if (!Number.isFinite(parsed) || parsed < min || parsed > max) return false
          onCommit(parsed)
          return true
        }}
      />
    </div>
  )
}

/** Reference overlay: render a compatible saved session's branches behind
 * the plot at low opacity (legacy overlay-reference feature, fed by the
 * sessions listing instead of the in-memory archive). */
function ReferenceControl() {
  const session = useRunStore((s) => s.session)
  const status = useCatalogStore((s) => s.status)
  const reference = useReferenceStore()
  const [items, setItems] = useState<SessionListItem[]>([])

  useEffect(() => {
    if (status !== 'online' || !session) return
    let cancelled = false
    void getSessions().then(
      (data) => {
        if (!cancelled) setItems(data.items ?? [])
      },
      () => undefined,
    )
    return () => {
      cancelled = true
    }
  }, [status, session])

  if (!session) return null
  const compatible = items.filter((item) =>
    canOverlayReference(session, { systemKey: item.systemKey, analysisType: item.analysisType }),
  )
  if (!compatible.length && !reference.session) return null

  return (
    <>
      <span className="micro">Reference overlay</span>
      <div className="field">
        <label htmlFor="viewReference">Saved session</label>
        <select
          id="viewReference"
          value={reference.filePath}
          disabled={reference.busy}
          onChange={(e) => {
            const filePath = e.target.value
            if (!filePath) {
              reference.clear()
              return
            }
            const item = compatible.find((entry) => entry.filePath === filePath)
            if (item) void reference.activate(item)
          }}
        >
          <option value="">Off</option>
          {compatible.map((item) => (
            <option key={item.filePath} value={item.filePath}>
              {item.name}
            </option>
          ))}
          {reference.filePath && !compatible.some((item) => item.filePath === reference.filePath) && (
            <option value={reference.filePath}>{reference.label}</option>
          )}
        </select>
      </div>
    </>
  )
}

/** Editable plot title + axis labels for every plot kind. Overrides are
 * keyed to this session (stale text never leaks onto another run) and an
 * empty field falls back to the payload default. Axis titles can also be
 * edited by clicking them on the plot itself. */
function LabelControls({ session }: { session: import('../../api/types').SessionPayload }) {
  const overrides = usePlotControlsStore((s) => s.labelOverrides)
  const setLabelOverride = usePlotControlsStore((s) => s.setLabelOverride)
  const active = overrides?.sessionId === session.id ? overrides : null
  const spec = session.plot as PlotSpec | undefined
  const kind = spec && typeof spec === 'object' && 'kind' in spec ? spec.kind : null
  const layout = (spec?.layout ?? {}) as { xTitle?: string; yTitle?: string }
  const phase = kind === 'phase_portrait' ? (spec as import('../../plot/types').PhasePlotSpec) : null
  const is3d = !!phase && (phase.stateLabels?.length ?? 0) >= 3 && !!phase.trajectory?.z?.length
  const isSpectrum = kind === 'spectrum'

  const field = (
    label: string,
    key: 'title' | 'xTitle' | 'yTitle' | 'zTitle' | 'x2Title' | 'y2Title',
    placeholder: string,
  ) => (
    <div className="field" key={key}>
      <label htmlFor={`viewLabel-${key}`}>{label}</label>
      <DraftInput
        id={`viewLabel-${key}`}
        placeholder={placeholder}
        formatted={active?.[key] ?? ''}
        commit={(raw) => {
          setLabelOverride(session.id, { [key]: raw })
          return true
        }}
      />
    </div>
  )

  return (
    <>
      <span className="micro">
        Labels
        <DocDot doc="Custom title and axis text for this session — empty fields keep the defaults, and axis labels can also be edited by clicking them on the plot. The title shows in the toolbar and seeds exports." />
      </span>
      {field('Title', 'title', 'default')}
      {isSpectrum ? (
        <>
          {field('Time axis', 'xTitle', 'default')}
          {field('Signal axis', 'yTitle', 'default')}
          {field('Frequency axis', 'x2Title', 'default')}
          {field('Power axis', 'y2Title', 'default')}
        </>
      ) : (
        <>
          {field('X axis', 'xTitle', layout.xTitle || 'default')}
          {field('Y axis', 'yTitle', layout.yTitle || 'default')}
          {is3d && field('Z axis', 'zTitle', 'default')}
        </>
      )}
    </>
  )
}

/** Per-period label counts with +/− steppers: add another label of a period
 * when coexisting branch groups each deserve one; a new label lands on the
 * same-period branch farthest from the labels already placed. */
function PeriodLabelManager({ overlay }: { overlay: OverlayPlotSpec | null }) {
  const extras = usePlotControlsStore((s) => s.periodLabelExtras)
  const addLabel = usePlotControlsStore((s) => s.addPeriodLabel)
  const removeLabel = usePlotControlsStore((s) => s.removePeriodLabel)
  const periods = [
    ...new Set(
      [
        ...(overlay?.currentSnapshot?.branches ?? []),
        ...(overlay?.previewSnapshot?.branches ?? []),
      ].map((branch) => Number(branch.period) || 0),
    ),
  ]
    .filter((period) => period >= 1)
    .sort((a, b) => a - b)
  if (!periods.length) return null
  return (
    <div className="field wide">
      <label>
        Labels per period
        <DocDot doc="Add a second label of the same period when coexisting branch groups each need one — the new label starts on the same-period branch farthest from the existing labels, and can be dragged from there." />
      </label>
      <div className="label-counts" role="group" aria-label="Labels per period">
        {periods.map((period) => {
          const count = 1 + extras.filter((extra) => extra.period === period).length
          return (
            <div className="label-count" key={period}>
              <span className="mono">P{period}</span>
              <button
                type="button"
                aria-label={`Remove a P${period} label`}
                disabled={count <= 1}
                onClick={() => removeLabel(period)}
              >
                −
              </button>
              <span className="num">{count}</span>
              <button type="button" aria-label={`Add a P${period} label`} onClick={() => addLabel(period)}>
                +
              </button>
            </div>
          )
        })}
      </div>
    </div>
  )
}

/** Lyapunov color-range + column-mask controls. The Custom fields
 * pre-fill with the range currently in effect, so tweaking starts from
 * visible numbers instead of blind guesses. */
function LyapunovDisplayControls({ heatmap, analysisType }: { heatmap: HeatmapPlotSpec; analysisType: string }) {
  const controls = usePlotControlsStore()
  const requestedView =
    controls.heatmapView === 'auto'
      ? analysisType === 'lyapunov_field'
        ? 'lyapunov'
        : 'period'
      : controls.heatmapView
  const view = resolveHeatmapView(
    {
      x: heatmap.x,
      z: heatmap.z ?? [],
      maxPeriod: heatmap.maxPeriod,
      lyapunovLayer: heatmap.lyapunovLayer ?? null,
      lyapunovDisplay: lyapunovDisplayFromControls(heatmap, controls),
    },
    requestedView,
  )
  if (!view.isLyapunovView) return null

  const setMode = (mode: LyapunovRangeMode) => {
    if (mode === 'custom' && (controls.lyapunovColorMin === null || controls.lyapunovColorMax === null)) {
      // Seed the custom bounds with whatever the plot is showing right now.
      controls.set({
        lyapunovRangeMode: mode,
        lyapunovColorMin: controls.lyapunovColorMin ?? view.lyapunovColorMin,
        lyapunovColorMax: controls.lyapunovColorMax ?? view.lyapunovColorMax,
      })
      return
    }
    controls.set({ lyapunovRangeMode: mode })
  }

  const MODES: { value: LyapunovRangeMode; label: string }[] = [
    { value: 'robust', label: 'Auto' },
    { value: 'full', label: 'Full' },
    { value: 'custom', label: 'Custom' },
  ]

  return (
    <>
      <span className="micro">Lyapunov display</span>
      <div className="field wide">
        <label>Color range</label>
        <div className="seg" role="group" aria-label="Lyapunov color range">
          {MODES.map((mode) => (
            <button
              key={mode.value}
              type="button"
              className={controls.lyapunovRangeMode === mode.value ? 'on' : undefined}
              aria-pressed={controls.lyapunovRangeMode === mode.value}
              onClick={() => setMode(mode.value)}
            >
              {mode.label}
            </button>
          ))}
        </div>
      </div>
      {controls.lyapunovRangeMode === 'custom' ? (
        <div className="field">
          <label htmlFor="viewLyapMin">Range</label>
          <div className="pair">
            <DraftInput
              id="viewLyapMin"
              placeholder="min"
              formatted={controls.lyapunovColorMin === null ? '' : String(controls.lyapunovColorMin)}
              commit={(raw) => {
                const parsed = parseOptionalNumber(raw)
                if (parsed === undefined) return false
                controls.set({ lyapunovColorMin: parsed })
                return true
              }}
            />
            <DraftInput
              placeholder="max"
              ariaLabel="Color range max"
              formatted={controls.lyapunovColorMax === null ? '' : String(controls.lyapunovColorMax)}
              commit={(raw) => {
                const parsed = parseOptionalNumber(raw)
                if (parsed === undefined) return false
                controls.set({ lyapunovColorMax: parsed })
                return true
              }}
            />
          </div>
        </div>
      ) : (
        <span className="set-note num">
          Showing λ ∈ [{view.lyapunovColorMin?.toFixed(3)}, {view.lyapunovColorMax?.toFixed(3)}]
          {controls.lyapunovRangeMode === 'robust' ? ' (robust clamp — outliers saturate)' : ' (full range)'}
        </span>
      )}
      <div className="field">
        <label htmlFor="viewLyapMask">Blank columns left of x</label>
        <DraftInput
          id="viewLyapMask"
          placeholder="off"
          formatted={controls.lyapunovMaskXBelow === null ? '' : String(controls.lyapunovMaskXBelow)}
          commit={(raw) => {
            if (raw.trim() === '') {
              controls.set({ lyapunovMaskXBelow: null })
              return true
            }
            const parsed = parseOptionalNumber(raw)
            if (parsed === undefined) return false
            controls.set({ lyapunovMaskXBelow: parsed })
            return true
          }}
        />
      </div>
    </>
  )
}

const REGIME_EDGE_POLICIES: { value: RegimeBoundaryEdgePolicy; label: string }[] = [
  { value: 'censored', label: 'Censored (edge = lower bound)' },
  { value: 'boundary', label: 'Treat edge as boundary' },
  { value: 'ignore', label: 'Ignore edge cells' },
]

/** Lazy regime-boundary margin loader for a bifurcation_map session (View tab).
 * Drives the regime-boundary store; the plot area renders the loaded view. */
function RegimeMarginControls({ session }: { session: SessionPayload }) {
  const mode = useRegimeBoundaryStore((s) => s.mode)
  const edgePolicy = useRegimeBoundaryStore((s) => s.edgePolicy)
  const aperiodicIsRegime = useRegimeBoundaryStore((s) => s.aperiodicIsRegime)
  const divergedIsRegime = useRegimeBoundaryStore((s) => s.divergedIsRegime)
  const activeConfigKey = useRegimeBoundaryStore((s) => s.activeConfigKey)
  const loading = useRegimeBoundaryStore((s) => s.loading)
  const error = useRegimeBoundaryStore((s) => s.error)
  const loadMargins = useRegimeBoundaryStore((s) => s.loadMargins)
  const clearActive = useRegimeBoundaryStore((s) => s.clearActive)
  const [aName, bName] = session.paramNames && session.paramNames.length >= 2
    ? [session.paramNames[0], session.paramNames[1]]
    : ['A', 'B']

  const current: RegimeBoundaryControls = {
    mode,
    edgePolicy,
    aperiodicIsRegime,
    divergedIsRegime,
  }
  const showingMargins = activeConfigKey != null

  const modes: { value: RegimeBoundaryMode; label: string }[] = [
    { value: 'euclidean', label: 'Euclidean' },
    { value: 'a', label: `${aName} axis` },
    { value: 'b', label: `${bName} axis` },
  ]

  const load = (patch: Partial<RegimeBoundaryControls>) => {
    void loadMargins({ ...current, ...patch })
  }

  return (
    <>
      <span className="micro">
        Regime-boundary margins
        <DocDot doc="Cell-centre distance to the nearest classified-regime boundary. Computed on demand from this map with no new run or cache entry. Unknown cells are blank; ∞ means no boundary along that line; edge-censored cells are lower bounds (≥)." />
      </span>
      <div className="field">
        <label>Mode</label>
        <div className="chip-row">
          {modes.map((m) => (
            <button
              key={m.value}
              type="button"
              className={'ctx-chip' + (showingMargins && current.mode === m.value ? ' active' : '')}
              aria-pressed={showingMargins && current.mode === m.value}
              disabled={loading}
              onClick={() => load({ mode: m.value })}
            >
              {m.label}
            </button>
          ))}
        </div>
      </div>
      <div className="field">
        <label htmlFor="regimeEdgePolicy">Edge policy</label>
        <select
          id="regimeEdgePolicy"
          value={current.edgePolicy}
          disabled={loading}
          onChange={(e) => {
            const policy = REGIME_EDGE_POLICIES.find((candidate) => candidate.value === e.target.value)
            if (policy) load({ edgePolicy: policy.value })
          }}
        >
          {REGIME_EDGE_POLICIES.map((p) => (
            <option key={p.value} value={p.value}>
              {p.label}
            </option>
          ))}
        </select>
      </div>
      <Toggle
        label="Aperiodic is a regime"
        checked={current.aperiodicIsRegime}
        onChange={(v) => load({ aperiodicIsRegime: v })}
      />
      <Toggle
        label="Diverged is a regime"
        checked={current.divergedIsRegime}
        onChange={(v) => load({ divergedIsRegime: v })}
      />
      {loading && <p className="set-note">Computing margins…</p>}
      {error && !loading && (
        <p className="set-note" role="alert">
          Could not compute margins: {error}
        </p>
      )}
      {showingMargins && !loading && !error && (
        <p className="set-note">
          Showing {modes.find((m) => m.value === current.mode)?.label} margins.
        </p>
      )}
      <button
        className="btn ghost"
        disabled={!showingMargins}
        onClick={clearActive}
      >
        Show base map
      </button>
    </>
  )
}

export function ViewTab({
  session: sessionOverride,
  emptyMessage = 'Run an analysis to unlock plot controls.',
}: {
  session?: SessionPayload | null
  emptyMessage?: string
} = {}) {
  const storeSession = useRunStore((s) => s.session)
  const session = sessionOverride === undefined ? storeSession : sessionOverride
  const setSession = useRunStore((s) => s.setSession)
  const controls = usePlotControlsStore()
  const setExportOpen = useUiStore((s) => s.setExportOpen)
  const toast = useUiStore((s) => s.toast)

  // Race-safe adaptive boundary refetch: only fetch when the limit changes
  // and the session holds an adaptive result. Uses a ref keyed to session+limit
  // so a stale response never overwrites a newer state.
  const adaptiveFetchRef = useRef<{ sessionId: string; limit: number } | null>(null)
  useEffect(() => {
    if (!session) return
    const spec = session.plot as { kind?: string; boundarySegments?: { originalCount?: number } } | undefined
    if (spec?.kind !== 'adaptiveHeatmap') return
    const originalCount = spec.boundarySegments?.originalCount ?? 0
    if (originalCount < 1) return
    if (controls.adaptiveBoundaryLimit > originalCount) {
      controls.set({ adaptiveBoundaryLimit: originalCount })
      return
    }
    const limit = Math.max(1, controls.adaptiveBoundaryLimit)
    const key = { sessionId: session.id, limit }
    // Skip if we already fetched this exact combination.
    if (
      adaptiveFetchRef.current?.sessionId === key.sessionId &&
      adaptiveFetchRef.current?.limit === key.limit
    )
      return
    // Skip if the current plot already has the right boundary count.
    const renderedCount = spec.boundarySegments?.originalCount != null
      ? Math.min(limit, originalCount)
      : limit
    const currentRendered = (spec.boundarySegments as { renderedCount?: number } | undefined)?.renderedCount
    if (currentRendered === renderedCount) return
    adaptiveFetchRef.current = key
    void getAdaptiveView(session.id, limit).then((data) => {
      // Discard stale responses: only apply if session and limit still match.
      const currentSession = useRunStore.getState().session
      if (!currentSession || currentSession.id !== key.sessionId) return
      if (
        adaptiveFetchRef.current?.sessionId !== key.sessionId ||
        adaptiveFetchRef.current?.limit !== key.limit
      )
        return
      setSession({ ...currentSession, plot: data.plot })
    }).catch((error) => {
      if (
        adaptiveFetchRef.current?.sessionId !== key.sessionId ||
        adaptiveFetchRef.current?.limit !== key.limit
      )
        return
      adaptiveFetchRef.current = null
      if (useRunStore.getState().session?.id !== key.sessionId) return
      toast(`Could not update boundary detail: ${error instanceof Error ? error.message : String(error)}`, 'warn')
    })
  }, [session?.id, session?.plot, controls.adaptiveBoundaryLimit, controls.set, setSession, toast])

  if (!session) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>{emptyMessage}</span>
      </div>
    )
  }

  const spec = session.plot as PlotSpec | undefined
  const kind = spec && typeof spec === 'object' && 'kind' in spec ? spec.kind : null
  const available = plotAvailableProperties(session)
  const hasProperties = available.length > 0
  const isOverlay = kind === 'overlay'
  const overlay = isOverlay ? (spec as OverlayPlotSpec) : null
  const heatmap = kind === 'heatmap' ? (spec as HeatmapPlotSpec) : null
  const isToleranceMap = kind === 'toleranceHeatmap'
  const isAdaptiveHeatmap = kind === 'adaptiveHeatmap'
  const isBifurcationMap = session.analysisType === 'bifurcation_map'
  const colorChoices = isOverlay
    ? availableColorPropertiesForPlot(session).filter((c) => ['period', 'stability', 'branchId'].includes(c))
    : []

  return (
    <>
      {isToleranceMap && (
        <>
          <span className="micro">
            Tolerance layer
            <DocDot doc="Finite classified-map surrogate estimate using Monte-Carlo nearest-cell lookup, not model reruns. Unknown and out-of-domain remain distinct layers." />
          </span>
          <div className="field">
            <label htmlFor="toleranceLayer">Layer</label>
            <select
              id="toleranceLayer"
              value={controls.toleranceLayer}
              onChange={(e) => {
                const layer = TOLERANCE_LAYERS.find((candidate) => candidate.key === e.target.value)
                if (layer) controls.set({ toleranceLayer: layer.key })
              }}
            >
              {TOLERANCE_LAYERS.map((layer) => (
                <option key={layer.key} value={layer.key}>
                  {layer.label}
                </option>
              ))}
            </select>
          </div>
        </>
      )}
      {isBifurcationMap && <RegimeMarginControls session={session} />}
      {isAdaptiveHeatmap && (
        <>
          <span className="micro">Adaptive map overlays</span>
          <Toggle
            label="Regime boundaries"
            checked={controls.showAdaptiveBoundarySegments}
            onChange={(v) => controls.set({ showAdaptiveBoundarySegments: v })}
            doc="Boundary segments between neighboring raster categories with differing period or status classifications."
          />
          {controls.showAdaptiveBoundarySegments && (() => {
            const bs = (spec as { boundarySegments?: { renderedCount?: number; originalCount?: number } } | undefined)?.boundarySegments
            const rendered = bs?.renderedCount ?? 0
            const original = bs?.originalCount ?? 0
            return (
              <NumberControl
                label="Boundary segments"
                value={controls.adaptiveBoundaryLimit}
                min={1}
                max={Number.MAX_SAFE_INTEGER}
                onCommit={(v) => controls.set({
                  adaptiveBoundaryLimit: Math.min(Math.max(1, Math.round(v)), Math.max(original, 1)),
                })}
                doc={`Rendered boundary segments (${rendered.toLocaleString()} of ${original.toLocaleString()} total). Set to ${original.toLocaleString()} or higher to render all.`}
              />
            )
          })()}
        </>
      )}
      {hasProperties && (
        <>
          <span className="micro">Axes &amp; data</span>
          <div className="field">
            <label htmlFor="viewXProp">X property</label>
            <select
              id="viewXProp"
              value={available.includes(controls.xProperty) ? controls.xProperty : ''}
              onChange={(e) => controls.set({ xProperty: e.target.value })}
            >
              <option value="">Default</option>
              {available.map((prop) => (
                <option key={prop} value={prop}>
                  {plotPropertyLabel(prop)}
                </option>
              ))}
            </select>
          </div>
          <div className="field">
            <label htmlFor="viewYProp">Y property</label>
            <select
              id="viewYProp"
              value={available.includes(controls.yProperty) ? controls.yProperty : ''}
              onChange={(e) => controls.set({ yProperty: e.target.value })}
            >
              <option value="">Default</option>
              {available.map((prop) => (
                <option key={prop} value={prop}>
                  {plotPropertyLabel(prop)}
                </option>
              ))}
            </select>
          </div>
        </>
      )}
      {colorChoices.length > 0 && (
        <div className="field">
          <label htmlFor="viewColorBy">Color by</label>
          <select
            id="viewColorBy"
            value={controls.colorBy}
            onChange={(e) => controls.set({ colorBy: e.target.value })}
          >
            {colorChoices.map((choice) => (
              <option key={choice} value={choice}>
                {choice === 'branchId' ? 'Branch' : choice[0].toUpperCase() + choice.slice(1)}
              </option>
            ))}
          </select>
        </div>
      )}
      {kind !== 'heatmap' && kind !== 'adaptiveHeatmap' && (
        <>
          <Toggle label={kind === 'spectrum' ? 'Log frequency' : 'Log X'} checked={controls.logX} onChange={(v) => controls.set({ logX: v })} />
          <Toggle label={kind === 'spectrum' ? 'Log power' : 'Log Y'} checked={controls.logY} onChange={(v) => controls.set({ logY: v })} />
        </>
      )}

      {heatmap?.lyapunovLayer && (
        <>
          <span className="micro">Heatmap view</span>
          <div className="field">
            <label htmlFor="viewHeatmap">View</label>
            <select
              id="viewHeatmap"
              value={controls.heatmapView}
              onChange={(e) => controls.set({ heatmapView: e.target.value as HeatmapViewChoice })}
            >
              <option value="auto">Auto</option>
              <option value="period">Period</option>
              <option value="lyapunov">Lyapunov</option>
              <option value="lyapunov_zero_contour">Lyapunov + zero contour</option>
            </select>
          </div>
          <LyapunovDisplayControls heatmap={heatmap} analysisType={session.analysisType} />
        </>
      )}

      {isOverlay && (
        <>
          <span className="micro">Layers</span>
          <Toggle label="Brute-force cloud" checked={controls.showBruteForce} onChange={(v) => controls.set({ showBruteForce: v })} />
          <Toggle label="Current branches" checked={controls.showCurrent} onChange={(v) => controls.set({ showCurrent: v })} />
          {overlay?.previewSnapshot && (
            <Toggle label="Preview snapshot" checked={controls.showPreview} onChange={(v) => controls.set({ showPreview: v })} />
          )}
          <Toggle label="Stable branches" checked={controls.showStable} onChange={(v) => controls.set({ showStable: v })} />
          <Toggle label="Unstable branches" checked={controls.showUnstable} onChange={(v) => controls.set({ showUnstable: v })} />
          <Toggle
            label="Bifurcation points"
            checked={controls.showSpecialPoints}
            onChange={(v) => controls.set({ showSpecialPoints: v })}
            doc="Fold, period-doubling, Neimark–Sacker/Hopf, and border-collision markers on the current branches, with their legend entries."
          />
          {overlay?.atlas && (
            <>
              <Toggle label="Atlas windows" checked={controls.showAtlasWindows} onChange={(v) => controls.set({ showAtlasWindows: v })} />
              <Toggle label="Atlas gaps" checked={controls.showAtlasGaps} onChange={(v) => controls.set({ showAtlasGaps: v })} />
              <Toggle label="Atlas seed points" checked={controls.showAtlasSeedPoints} onChange={(v) => controls.set({ showAtlasSeedPoints: v })} />
            </>
          )}
          {controls.colorBy !== 'period' && (
            <>
              <Toggle
                label="Period labels"
                checked={controls.showPeriodLabels}
                onChange={(v) => controls.set({ showPeriodLabels: v })}
                doc="One P-label per period, anchored to its branch. Drag the text to reposition it; drag the anchor and it snaps to the nearest branch of that period. Click a label to edit its text — clearing it restores the default."
              />
              {controls.showPeriodLabels && <PeriodLabelManager overlay={overlay} />}
            </>
          )}
        </>
      )}

      {(isOverlay || session.analysisType === 'brute_force') && <ReferenceControl />}

      <LabelControls session={session} />

      <span className="micro">Style</span>
      <NumberControl label="Point size" value={controls.pointSize} min={0.5} max={14} onCommit={(v) => controls.set({ pointSize: v })} />
      <NumberControl label="Line width" value={controls.lineWidth} min={0.4} max={8} onCommit={(v) => controls.set({ lineWidth: v })} />
      {isOverlay && controls.colorBy === 'stability' && (
        <>
          <div className="field">
            <label htmlFor="viewStableColor">Stable line color</label>
            <input
              id="viewStableColor"
              type="color"
              value={controls.stableLineColor}
              onChange={(e) => controls.set({ stableLineColor: e.target.value })}
            />
          </div>
          <div className="field">
            <label htmlFor="viewStableStyle">Stable line style</label>
            <select
              id="viewStableStyle"
              value={controls.stableLineStyle}
              onChange={(e) => controls.set({ stableLineStyle: e.target.value as LineStyleChoice })}
            >
              {LINE_STYLES.map((style) => (
                <option key={style.value} value={style.value}>
                  {style.label}
                </option>
              ))}
            </select>
          </div>
          <div className="field">
            <label htmlFor="viewUnstableColor">Unstable line color</label>
            <input
              id="viewUnstableColor"
              type="color"
              value={controls.unstableLineColor}
              onChange={(e) => controls.set({ unstableLineColor: e.target.value })}
            />
          </div>
          <div className="field">
            <label htmlFor="viewUnstableStyle">Unstable line style</label>
            <select
              id="viewUnstableStyle"
              value={controls.unstableLineStyle}
              onChange={(e) => controls.set({ unstableLineStyle: e.target.value as LineStyleChoice })}
            >
              {LINE_STYLES.map((style) => (
                <option key={style.value} value={style.value}>
                  {style.label}
                </option>
              ))}
            </select>
          </div>
        </>
      )}
      {(isOverlay || session.analysisType === 'brute_force') && (
        <>
          <NumberControl
            label="Cloud opacity"
            value={controls.bruteForceOpacity}
            min={0.02}
            max={1}
            onCommit={(v) => controls.set({ bruteForceOpacity: v })}
          />
          <NumberControl
            label="Cloud detail (points)"
            value={controls.cloudLodTarget}
            min={1000}
            max={600000}
            onCommit={(v) => controls.set({ cloudLodTarget: Math.round(v) })}
          />
        </>
      )}
      <Toggle label="Legend" checked={controls.showLegend} onChange={(v) => controls.set({ showLegend: v })} />
      <button className="btn primary" onClick={() => setExportOpen(true)}>
        Export figure…
      </button>
      <button className="btn ghost" onClick={() => controls.reset()}>
        Reset plot controls
      </button>
    </>
  )
}
