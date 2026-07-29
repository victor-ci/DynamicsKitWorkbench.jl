import { useRunStore } from '../../store/run'
import { sliceGridFromSession, useSliceStore } from '../../store/slice'
import { usePlotViewStore } from '../../store/plot-view'
import { analysisLabel, useCatalogStore } from '../../store/catalog'
import {
  extractSlicePeriods,
  isFixedValueExtrapolated,
  fixedParamRange,
  mapSliceContext,
  sliceTargetsForSystem,
  type SliceOrientation,
  type SliceTarget,
} from '../../plot/slice-utils'
import { parseOptionalNumber } from '../../schema/form-utils'
import { DraftInput } from '../configure/DraftInput'
import { DocDot } from '../configure/OptionField'

/** Drill a 2D map down to a 1D analysis: hold one axis fixed, sweep the
 * other, and hand off to brute force / continuation / atlas with the map's
 * parameters pinned and the observed periods pre-seeded. */
export function SliceTab() {
  const session = useRunStore((s) => s.session)
  const runPhase = useRunStore((s) => s.phase)
  const slice = useSliceStore()
  const view = usePlotViewStore()
  const systems = useCatalogStore((s) => s.systems)

  if (!session) return null
  const system = systems.find((sys) => sys.id === session.systemKey)
  const fixedValue = slice.activeFixedValue(session.id)
  const ctx = mapSliceContext(session.runConfig as Record<string, unknown>)
  const targets = sliceTargetsForSystem(system?.supportedAnalyses)
  const sweepALabel = `Sweep ${ctx.mapAParam || 'A'} (fix ${ctx.mapBParam || 'B'})`
  const sweepBLabel = `Sweep ${ctx.mapBParam || 'B'} (fix ${ctx.mapAParam || 'A'})`
  const fixedParam = slice.orientation === 'sweepA' ? ctx.mapBParam : ctx.mapAParam
  const sweptParam = slice.orientation === 'sweepA' ? ctx.mapAParam : ctx.mapBParam
  const [fixedLo, fixedHi] = fixedParamRange(ctx, slice.orientation)
  const extrapolated =
    fixedValue !== null && isFixedValueExtrapolated(ctx, slice.orientation, fixedValue)
  const zoomAxis = slice.orientation === 'sweepA' ? view.x : view.y
  const periodInfo =
    fixedValue !== null
      ? extractSlicePeriods(
          sliceGridFromSession(session),
          slice.orientation,
          fixedValue,
          slice.useZoom && zoomAxis ? { min: zoomAxis[0], max: zoomAxis[1] } : undefined,
        )
      : null

  return (
    <>
      <span className="micro">Slice to 1D</span>
      <div className="seg" role="group" aria-label="Slice orientation">
        {(
          [
            { value: 'sweepA', label: sweepALabel },
            { value: 'sweepB', label: sweepBLabel },
          ] as { value: SliceOrientation; label: string }[]
        ).map((option) => (
          <button
            key={option.value}
            type="button"
            className={slice.orientation === option.value ? 'on' : undefined}
            aria-pressed={slice.orientation === option.value}
            onClick={() => slice.set({ orientation: option.value })}
          >
            {option.label}
          </button>
        ))}
      </div>

      <div className="field">
        <div className="field-label">
          <label htmlFor="sliceFixed">Fix {fixedParam || 'parameter'} at</label>
          <DocDot doc="Click anywhere on the map to place the slice, or type a value. The dashed guide shows where it cuts." />
        </div>
        <DraftInput
          id="sliceFixed"
          placeholder="click the map"
          formatted={fixedValue === null ? '' : String(fixedValue)}
          commit={(raw) => {
            if (raw.trim() === '') {
              slice.clearFixedValue()
              return true
            }
            const parsed = parseOptionalNumber(raw)
            if (parsed === undefined) return false
            slice.set({ fixedValue: parsed })
            return true
          }}
        />
      </div>
      {fixedValue !== null && extrapolated ? (
        <span className="set-note" style={{ color: 'var(--accent)' }}>
          {fixedParam} = {fixedValue.toPrecision(4)} lies outside the mapped range [
          {fixedLo.toPrecision(4)}, {fixedHi.toPrecision(4)}] — the slice extrapolates.
        </span>
      ) : null}

      {zoomAxis && (
        <div className="field">
          <label htmlFor="sliceZoom">Limit sweep to current zoom</label>
          <label className="switch">
            <input
              id="sliceZoom"
              type="checkbox"
              checked={slice.useZoom}
              onChange={(e) => slice.set({ useZoom: e.target.checked })}
            />
            <span className="track" />
          </label>
        </div>
      )}

      {periodInfo && (
        <div className="sel-card">
          <span className="micro" style={{ color: 'var(--accent)' }}>
            Along this slice
          </span>
          {periodInfo.periods.length ? (
            <>
              <div className="chip-row">
                {periodInfo.periods.map((period) => (
                  <span key={period} className="chip mono on" style={{ cursor: 'default' }}>
                    P{period}
                  </span>
                ))}
              </div>
              <span style={{ color: 'var(--ink-3)', fontSize: 11 }}>
                Seeded into the run automatically (periods, atlas ceiling, sweep resolution).
              </span>
            </>
          ) : (
            <span style={{ color: 'var(--ink-3)', fontSize: 11 }}>
              No periodic cells detected along this line — the sweep runs with the system defaults.
            </span>
          )}
        </div>
      )}

      <div className="field">
        <label htmlFor="sliceTarget">Analysis</label>
        <select
          id="sliceTarget"
          value={slice.target}
          onChange={(e) => slice.set({ target: e.target.value as SliceTarget })}
        >
          {targets.map((target) => (
            <option key={target} value={target}>
              {analysisLabel(target)}
            </option>
          ))}
        </select>
      </div>

      <span className="micro">
        Run or stage
        <DocDot doc={`The map's parameter values carry over, ${fixedParam || 'the fixed parameter'} is pinned, and the finished run gets a back-to-map chip. Stage only fills Configure so options can be adjusted before running.`} />
      </span>
      <button
        className="btn primary"
        disabled={fixedValue === null || runPhase !== 'idle' || !targets.includes(slice.target)}
        onClick={() => slice.runSlice(true)}
      >
        {runPhase !== 'idle'
          ? 'Running…'
          : `Run ${analysisLabel(slice.target)} · sweep ${sweptParam || '?'}`}
      </button>
      <button
        className="btn"
        disabled={fixedValue === null || runPhase !== 'idle' || !targets.includes(slice.target)}
        title="Populate the Configure panel with the slice without running, so options can be tweaked first"
        onClick={() => slice.runSlice(false)}
      >
        Stage only
      </button>
      <button
        className="btn ghost"
        disabled={fixedValue === null}
        title="Dismiss the dashed slice guide without changing the map"
        onClick={() => slice.clearFixedValue()}
      >
        Clear slice
      </button>
    </>
  )
}
