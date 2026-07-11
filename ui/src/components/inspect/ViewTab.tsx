import { useEffect, useState } from 'react'
import { getSessions } from '../../api/client'
import type { SessionListItem } from '../../api/types'
import { canOverlayReference } from '../../plot/overlay-reference'
import { useCatalogStore } from '../../store/catalog'
import { useReferenceStore } from '../../store/reference'
import { useRunStore } from '../../store/run'
import { useUiStore } from '../../store/ui'
import { usePlotControlsStore, type HeatmapViewChoice } from '../../store/plot-controls'
import { plotAvailableProperties } from '../../plot/build-figure'
import { availableColorPropertiesForPlot, plotPropertyLabel } from '../../plot/plot-property-utils'
import { DraftInput } from '../configure/DraftInput'
import type { HeatmapPlotSpec, OverlayPlotSpec, PlotSpec } from '../../plot/types'

function Toggle({
  label,
  checked,
  onChange,
}: {
  label: string
  checked: boolean
  onChange: (checked: boolean) => void
}) {
  return (
    <div className="field">
      <label>{label}</label>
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
}: {
  label: string
  value: number
  min: number
  max: number
  onCommit: (value: number) => void
}) {
  return (
    <div className="field">
      <label>{label}</label>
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
      {reference.session && (
        <span className="set-note">
          “{reference.label}” renders behind the plot at low opacity{reference.busy ? ' (loading…)' : ''}.
        </span>
      )}
    </>
  )
}

export function ViewTab() {
  const session = useRunStore((s) => s.session)
  const controls = usePlotControlsStore()
  const setExportOpen = useUiStore((s) => s.setExportOpen)

  if (!session) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>Run an analysis to unlock plot controls.</span>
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
  const colorChoices = isOverlay
    ? availableColorPropertiesForPlot(session).filter((c) => ['period', 'stability', 'branchId'].includes(c))
    : []

  return (
    <>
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
      {kind !== 'heatmap' && (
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
          {overlay?.atlas && (
            <>
              <Toggle label="Atlas windows" checked={controls.showAtlasWindows} onChange={(v) => controls.set({ showAtlasWindows: v })} />
              <Toggle label="Atlas gaps" checked={controls.showAtlasGaps} onChange={(v) => controls.set({ showAtlasGaps: v })} />
              <Toggle label="Atlas seed points" checked={controls.showAtlasSeedPoints} onChange={(v) => controls.set({ showAtlasSeedPoints: v })} />
            </>
          )}
        </>
      )}

      {(isOverlay || session.analysisType === 'brute_force') && <ReferenceControl />}

      <span className="micro">Style</span>
      <NumberControl label="Point size" value={controls.pointSize} min={0.5} max={14} onCommit={(v) => controls.set({ pointSize: v })} />
      <NumberControl label="Line width" value={controls.lineWidth} min={0.4} max={8} onCommit={(v) => controls.set({ lineWidth: v })} />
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
