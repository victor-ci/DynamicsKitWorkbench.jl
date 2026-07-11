import { analysisCapabilities } from '../../store/catalog'
import { useRunStore } from '../../store/run'
import { useRefineStore, type SelectionMode } from '../../store/refine'
import { AtlasInsights } from './AtlasInsights'
import { SliceTab } from './SliceTab'
import { parseOptionalNumber, parseOptionalPositiveInteger, parseOptionalPositiveNumber } from '../../schema/form-utils'
import { DraftInput } from '../configure/DraftInput'
import type { OverlayPlotSpec, PlotSpec } from '../../plot/types'

const MODES: { value: SelectionMode; label: string }[] = [
  { value: 'off', label: 'Zoom' },
  { value: 'box', label: 'Box' },
  { value: 'range', label: 'Range' },
  { value: 'click', label: 'Click' },
]

function formatBound(value: number, digits = 6): string {
  if (!Number.isFinite(value)) return value > 0 ? '∞' : '−∞'
  return String(Number(value.toPrecision(digits)))
}

export function RefineTab() {
  const session = useRunStore((s) => s.session)
  const refine = useRefineStore()

  if (!session) {
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>Run an analysis to refine it.</span>
      </div>
    )
  }
  if (!session.supportsRefinement) {
    if (analysisCapabilities(session.analysisType)?.supportsSlice) {
      return <SliceTab />
    }
    return (
      <div className="empty-state" style={{ margin: '18px auto' }}>
        <span>Selection-based refinement is available for atlas sessions; bifurcation maps slice to 1D here.</span>
      </div>
    )
  }

  const spec = session.plot as PlotSpec | undefined
  const overlay = spec && typeof spec === 'object' && spec.kind === 'overlay' ? (spec as OverlayPlotSpec) : null
  const hasPreview = !!overlay?.previewSnapshot
  const allPeriods = Array.isArray(session.periods) ? (session.periods as number[]) : []
  const activePeriods = refine.periods ?? allPeriods
  const busy = refine.busy

  return (
    <>
      <span className="micro">Selection mode</span>
      <div className="seg" role="group" aria-label="Selection mode">
        {MODES.map((mode) => (
          <button
            key={mode.value}
            type="button"
            className={refine.mode === mode.value ? 'on' : undefined}
            aria-pressed={refine.mode === mode.value}
            onClick={() => refine.set({ mode: mode.value })}
          >
            {mode.label}
          </button>
        ))}
      </div>
      {refine.mode === 'click' && (
        <div className="field">
          <label htmlFor="refClickWidth">Click interval width</label>
          <DraftInput
            id="refClickWidth"
            formatted={String(refine.clickWidth)}
            commit={(raw) => {
              const parsed = parseOptionalPositiveNumber(raw)
              if (parsed === undefined) return false
              refine.set({ clickWidth: parsed })
              return true
            }}
          />
        </div>
      )}

      {refine.selection ? (
        <div className="sel-card">
          <span className="micro" style={{ color: 'var(--accent)' }}>
            Staged selection
          </span>
          <span className="mono num">
            param ∈ [{formatBound(refine.selection.xMin)}, {formatBound(refine.selection.xMax)}]
          </span>
          <span className="mono num">
            y ∈ [{formatBound(refine.selection.yMin, 3)}, {formatBound(refine.selection.yMax, 3)}]
          </span>
          <button className="btn sm ghost" onClick={() => refine.setSelection(null)}>
            Clear selection
          </button>
        </div>
      ) : (
        <div className="sel-card">
          <span style={{ color: 'var(--ink-3)', fontSize: 12 }}>
            {refine.mode === 'off'
              ? 'Pick Box, Range, or Click, then select a region on the plot — or enter an interval below.'
              : refine.mode === 'click'
                ? 'Click a branch point on the plot to stage an interval around it.'
                : 'Drag on the plot to stage a selection.'}
          </span>
        </div>
      )}

      <span className="micro">Manual interval</span>
      <div className="field">
        <label htmlFor="refManualMin">Param range</label>
        <div className="pair">
          <DraftInput
            id="refManualMin"
            placeholder="min"
            formatted={refine.selection && Number.isFinite(refine.selection.xMin) ? String(refine.selection.xMin) : ''}
            commit={(raw) => {
              const parsed = parseOptionalNumber(raw)
              if (parsed === undefined) return false
              const prev = refine.selection
              refine.setSelection({
                xMin: parsed,
                xMax: prev?.xMax ?? parsed,
                yMin: prev?.yMin ?? -Infinity,
                yMax: prev?.yMax ?? Infinity,
              })
              return true
            }}
          />
          <DraftInput
            placeholder="max"
            ariaLabel="Param range max"
            formatted={refine.selection && Number.isFinite(refine.selection.xMax) ? String(refine.selection.xMax) : ''}
            commit={(raw) => {
              const parsed = parseOptionalNumber(raw)
              if (parsed === undefined) return false
              const prev = refine.selection
              refine.setSelection({
                xMin: prev?.xMin ?? parsed,
                xMax: parsed,
                yMin: prev?.yMin ?? -Infinity,
                yMax: prev?.yMax ?? Infinity,
              })
              return true
            }}
          />
        </div>
      </div>

      {allPeriods.length > 0 && (
        <>
          <span className="micro">Periods to refine</span>
          <div className="chip-row" role="group" aria-label="Periods to refine">
            {allPeriods.map((period) => (
              <button
                key={period}
                type="button"
                className={'chip mono' + (activePeriods.includes(period) ? ' on' : '')}
                aria-pressed={activePeriods.includes(period)}
                onClick={() => refine.togglePeriod(period, allPeriods)}
              >
                P{period}
              </button>
            ))}
          </div>
        </>
      )}

      <span className="micro">Options</span>
      <div className="field">
        <label htmlFor="refDiscover">Discover missing periods</label>
        <label className="switch">
          <input
            id="refDiscover"
            type="checkbox"
            checked={refine.discoverMissingPeriods}
            onChange={(e) => refine.set({ discoverMissingPeriods: e.target.checked })}
          />
          <span className="track" />
        </label>
      </div>
      <div className="field">
        <label htmlFor="refExtend">Extend existing only</label>
        <label className="switch">
          <input
            id="refExtend"
            type="checkbox"
            checked={refine.extendExistingOnly}
            onChange={(e) => refine.set({ extendExistingOnly: e.target.checked })}
          />
          <span className="track" />
        </label>
      </div>
      <div className="field">
        <label htmlFor="refAutoFactor">Auto refinement factor</label>
        <label className="switch">
          <input
            id="refAutoFactor"
            type="checkbox"
            checked={refine.autoFactor}
            onChange={(e) => refine.set({ autoFactor: e.target.checked })}
          />
          <span className="track" />
        </label>
      </div>
      {!refine.autoFactor && (
        <div className="field">
          <label htmlFor="refFactor">Refinement factor</label>
          <DraftInput
            id="refFactor"
            placeholder="4.0"
            formatted={refine.factor === null ? '' : String(refine.factor)}
            commit={(raw) => {
              if (raw.trim() === '') {
                refine.set({ factor: null })
                return true
              }
              const parsed = parseOptionalPositiveNumber(raw)
              if (parsed === undefined || parsed < 1.5) return false
              refine.set({ factor: parsed })
              return true
            }}
          />
        </div>
      )}
      <div className="field">
        <label htmlFor="refNewtonTol">Newton tolerance</label>
        <DraftInput
          id="refNewtonTol"
          placeholder="optional"
          formatted={refine.newtonTol === null ? '' : String(refine.newtonTol)}
          commit={(raw) => {
            if (raw.trim() === '') {
              refine.set({ newtonTol: null })
              return true
            }
            const parsed = parseOptionalPositiveNumber(raw)
            if (parsed === undefined) return false
            refine.set({ newtonTol: parsed })
            return true
          }}
        />
      </div>
      <div className="field">
        <label htmlFor="refNewtonIter">Newton max iterations</label>
        <DraftInput
          id="refNewtonIter"
          placeholder="optional"
          formatted={refine.newtonMaxIter === null ? '' : String(refine.newtonMaxIter)}
          commit={(raw) => {
            if (raw.trim() === '') {
              refine.set({ newtonMaxIter: null })
              return true
            }
            const parsed = parseOptionalPositiveInteger(raw)
            if (parsed === undefined) return false
            refine.set({ newtonMaxIter: parsed })
            return true
          }}
        />
      </div>

      <button
        className="btn primary"
        disabled={!refine.selection || busy !== null}
        onClick={() => void refine.preview()}
      >
        {busy === 'preview' ? 'Previewing…' : 'Preview refinement'}
      </button>
      <div style={{ display: 'flex', gap: 6 }}>
        <button
          className="btn"
          style={{ flex: 1 }}
          disabled={!hasPreview || busy !== null}
          onClick={() => void refine.applyPreview()}
        >
          {busy === 'apply' ? 'Applying…' : 'Apply'}
        </button>
        <button
          className="btn ghost"
          style={{ flex: 1 }}
          disabled={!hasPreview || busy !== null}
          onClick={() => void refine.discardPreview()}
        >
          {busy === 'discard' ? 'Discarding…' : 'Discard'}
        </button>
      </div>
      {hasPreview && (
        <span className="set-note">
          Preview branches render at full opacity over the muted current snapshot; toggle layers in
          the View tab to compare.
        </span>
      )}

      {overlay?.atlas && <AtlasInsights atlas={overlay.atlas} />}
    </>
  )
}
