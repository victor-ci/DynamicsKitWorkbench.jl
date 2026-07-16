import { useCallback, useEffect, useMemo, useState } from 'react'
import { analysesForSystem, analysisCapabilities, analysisLabel, useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useConfigStore } from '../store/config'
import { formatDurationMs, useRunStore } from '../store/run'
import {
  heatmapZoomRerunAvailable,
  promoteToAtlas,
  rerunHeatmapAtZoom,
  stageOrbitsFromPhase,
} from '../store/derived-actions'
import { usePlotControlsStore } from '../store/plot-controls'
import { usePlotViewStore } from '../store/plot-view'
import { useSliceStore } from '../store/slice'
import { useUiStore } from '../store/ui'
import { SidePanel } from '../components/SidePanel'
import { ConfigureSections } from '../components/configure/ConfigureSections'
import { PlotSurface, type PlotMeta } from '../components/PlotSurface'
import { ViewTab } from '../components/inspect/ViewTab'
import { BranchesTab } from '../components/inspect/BranchesTab'
import { RefineTab } from '../components/inspect/RefineTab'
import { HistoryTab } from '../components/inspect/HistoryTab'
import { IconFullscreen, IconPanelLeft, IconPanelRight, IconPlot } from '../components/Icons'

const INSPECT_TABS = ['View', 'Branches', 'Refine', 'History'] as const
type InspectTab = (typeof INSPECT_TABS)[number]

export function WorkbenchPage() {
  const { leftCollapsed, rightCollapsed, toggleLeft, toggleRight } = useUiStore()
  const status = useCatalogStore((s) => s.status)
  const analyses = useCatalogStore((s) => s.analyses)
  const optionSchema = useCatalogStore((s) => s.optionSchema)
  const systems = useCatalogStore((s) => s.systems)
  const analysis = useCatalogStore(selectedAnalysis)
  const system = useCatalogStore(selectedSystem)
  const selectAnalysis = useCatalogStore((s) => s.selectAnalysis)
  const selectSystem = useCatalogStore((s) => s.selectSystem)
  const toast = useUiStore((s) => s.toast)

  const configSystemId = useConfigStore((s) => s.systemId)
  const initFromSystem = useConfigStore((s) => s.initFromSystem)
  const applyPreset = useConfigStore((s) => s.applyPreset)

  const runPhase = useRunStore((s) => s.phase)
  const runError = useRunStore((s) => s.runError)
  const setRunError = useRunStore((s) => s.setRunError)
  const progressLabel = useRunStore((s) => s.progressLabel)
  const elapsedMs = useRunStore((s) => s.elapsedMs)
  const session = useRunStore((s) => s.session)
  const titleOverride = usePlotControlsStore((s) =>
    session && s.labelOverrides?.sessionId === session.id ? s.labelOverrides.title ?? null : null,
  )
  const lastRun = useRunStore((s) => s.lastRun)

  const [tab, setTab] = useState<InspectTab>('View')
  const sliceForwardId = useSliceStore((s) => s.forwardId)
  const sliceForwardLabel = useSliceStore((s) => s.forwardLabel)
  const sliceBusyNav = useSliceStore((s) => s.busyNav)
  const goBackToMap = useSliceStore((s) => s.goBackToMap)
  const goForwardToSlice = useSliceStore((s) => s.goForwardToSlice)
  const sessionSupportsSlice = !!analysisCapabilities(session?.analysisType)?.supportsSlice
  const viewX = usePlotViewStore((s) => s.x)
  const viewY = usePlotViewStore((s) => s.y)
  const zoomRerunReady = heatmapZoomRerunAvailable(session, { x: viewX, y: viewY })
  const derivedFrom = (session?.uiState as { derivedFrom?: { sourceMapSessionId?: string; sourceMapLabel?: string } } | undefined)?.derivedFrom
  const [presetId, setPresetId] = useState('')
  const [filter, setFilter] = useState('')
  const [confirmClear, setConfirmClear] = useState(false)
  const [plotMeta, setPlotMeta] = useState<PlotMeta>({ subtitle: '', telemetry: '' })
  const onPlotMeta = useCallback(
    (meta: PlotMeta) =>
      setPlotMeta((prev) => {
        const next = {
          subtitle: meta.subtitle || prev.subtitle,
          telemetry: meta.telemetry,
        }
        // No-op guard: identical meta must not trigger a re-render.
        return next.subtitle === prev.subtitle && next.telemetry === prev.telemetry ? prev : next
      }),
    [],
  )

  // (Re)initialize the run config whenever the selected system changes.
  useEffect(() => {
    if (system && system.id !== configSystemId) initFromSystem(system, optionSchema)
  }, [system, configSystemId, initFromSystem, optionSchema])

  // Presets belonging to the selected system, narrowed to the selected
  // analysis when the preset declares one.
  const presets = useMemo(() => {
    const all = system?.analysisPresets ?? []
    return all.filter((p) => !p.analysisType || p.analysisType === analysis?.id)
  }, [system, analysis])

  useEffect(() => {
    setPresetId('')
  }, [system?.id, analysis?.id])

  const online = status === 'online'

  const onApplyPreset = () => {
    const preset = presets.find((p) => p.id === presetId)
    if (!system || !preset) return
    if (preset.analysisType && preset.analysisType !== analysis?.id) {
      selectAnalysis(preset.analysisType)
    }
    applyPreset(system, preset, optionSchema)
    toast(`Applied preset “${preset.label}”`)
  }

  return (
    <main className="page-workbench">
      <SidePanel
        side="left"
        title="Configure"
        collapsed={leftCollapsed}
        onToggle={toggleLeft}
        footer={
          runError && runError.length > 0 ? (
            <div className="run-error" role="alert">
              {runError.length === 1 ? (
                runError[0]
              ) : (
                <ul>
                  {runError.map((issue, i) => (
                    <li key={i}>{issue}</li>
                  ))}
                </ul>
              )}
              <button className="run-error-dismiss" onClick={() => setRunError(null)} aria-label="Dismiss">
                ✕
              </button>
            </div>
          ) : undefined
        }
      >
        <div className="cfg-top">
          <div className="cfg-row">
            <label htmlFor="cfgAnalysis">Analysis</label>
            <select
              id="cfgAnalysis"
              value={analysis?.id ?? ''}
              disabled={!online}
              onChange={(e) => selectAnalysis(e.target.value)}
            >
              {!online && <option value="">—</option>}
              {analysesForSystem(analyses, system).map((a) => (
                <option key={a.id} value={a.id}>
                  {a.label}
                </option>
              ))}
            </select>
          </div>
          <div className="cfg-row">
            <label htmlFor="cfgSystem">System</label>
            <select
              id="cfgSystem"
              value={system?.id ?? ''}
              disabled={!online}
              onChange={(e) => selectSystem(e.target.value)}
            >
              {!online && <option value="">—</option>}
              {systems.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.label}
                </option>
              ))}
            </select>
          </div>
          <div className="cfg-row">
            <label htmlFor="cfgPreset">Preset</label>
            <div className="preset-row">
              <select
                id="cfgPreset"
                value={presetId}
                disabled={!online || presets.length === 0}
                onChange={(e) => setPresetId(e.target.value)}
              >
                <option value="">{presets.length ? 'Choose a preset…' : '—'}</option>
                {presets.map((p) => (
                  <option key={p.id} value={p.id} title={p.description}>
                    {p.label}
                  </option>
                ))}
              </select>
              <button className="btn sm" disabled={!presetId} onClick={onApplyPreset}>
                Apply
              </button>
            </div>
          </div>
        </div>
        <div className="filter-wrap">
          <input
            type="search"
            placeholder="Filter settings…"
            aria-label="Filter settings"
            value={filter}
            disabled={!online}
            onChange={(e) => setFilter(e.target.value)}
          />
        </div>
        {online && analysis && system && system.id === configSystemId ? (
          <ConfigureSections
            schema={optionSchema}
            analysisId={analysis.id}
            system={system}
            query={filter}
          />
        ) : (
          <div className="empty-state" style={{ margin: '18px auto' }}>
            <span>Analysis settings render here once the server is reachable.</span>
          </div>
        )}
      </SidePanel>

      <section className="center" id="plotSection">
        <div className="plot-toolbar">
          <button className="icon-btn" onClick={toggleLeft} title="Toggle configure panel">
            <IconPanelLeft />
          </button>
          <span className="plot-title">
            {session
              ? (titleOverride ?? `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`)
              : analysis && system
                ? `${analysis.label} — ${system.label}`
                : 'Workbench'}
          </span>
          {session && plotMeta.subtitle ? (
            <span className="plot-sub" title={plotMeta.subtitle}>
              {plotMeta.subtitle}
            </span>
          ) : (
            analysis?.capabilities?.plotKind && (
              <span className="plot-sub">{analysis.capabilities.plotKind}</span>
            )
          )}
          <div className="grow" />
          {zoomRerunReady && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Narrow the parameter bounds to the zoomed window and re-run"
              onClick={rerunHeatmapAtZoom}
            >
              ⌖ Re-run at zoom
            </button>
          )}
          {session?.analysisType === 'continuation' && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage an atlas run over this continuation's interval and periods"
              onClick={promoteToAtlas}
            >
              ↑ Promote to atlas
            </button>
          )}
          {session?.analysisType === 'phase_portrait' && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a periodic-orbit (skeleton) search at this portrait's parameter point"
              onClick={stageOrbitsFromPhase}
            >
              ◎ Find periodic orbits here
            </button>
          )}
          {derivedFrom?.sourceMapSessionId && (
            <button
              className="ctx-chip"
              disabled={sliceBusyNav}
              title={`Return to ${derivedFrom.sourceMapLabel ?? 'the source bifurcation map'}`}
              onClick={() => void goBackToMap()}
            >
              ◂ {derivedFrom.sourceMapLabel ?? 'Back to map'}
            </button>
          )}
          {sessionSupportsSlice && sliceForwardId && (
            <button
              className="ctx-chip"
              disabled={sliceBusyNav}
              title="Return to the 1D slice you ran from this map"
              onClick={() => void goForwardToSlice()}
            >
              {sliceForwardLabel || 'Slice'} ▸
            </button>
          )}
          {session && (
            <button
              className={'ctx-chip' + (confirmClear ? ' danger' : '')}
              disabled={runPhase !== 'idle'}
              title="Clear the session view — the plot empties; the server keeps the session and a re-run restores it"
              onClick={() => {
                if (!confirmClear) {
                  setConfirmClear(true)
                  window.setTimeout(() => setConfirmClear(false), 4000)
                  return
                }
                setConfirmClear(false)
                useRunStore.getState().clearSession()
                useRunStore.getState().addLog('Cleared the session view (the server keeps the session).')
              }}
            >
              {confirmClear ? 'Really clear?' : '✕ Clear session'}
            </button>
          )}
          <button
            className="icon-btn"
            title="Fullscreen plot"
            onClick={() => {
              const el = document.getElementById('plotSection')
              if (document.fullscreenElement) void document.exitFullscreen()
              else void el?.requestFullscreen?.()
            }}
          >
            <IconFullscreen />
          </button>
          <button className="icon-btn" onClick={toggleRight} title="Toggle inspect panel">
            <IconPanelRight />
          </button>
        </div>
        <div className="plot-area">
          {session ? (
            <PlotSurface session={session} onMeta={onPlotMeta} />
          ) : (
            <div className="empty-state">
              <IconPlot />
              <span>
                <b>No analysis run yet.</b>
              </span>
              <span>Configure on the left and press Run — results render here.</span>
            </div>
          )}
        </div>
        <div className="status-strip num">
          {runPhase !== 'idle' ? (
            <>
              <span>{progressLabel ?? 'Running…'}</span>
              <div className="grow" />
              <span>{Math.floor(elapsedMs / 1000)}s elapsed</span>
              <div className="progress-indet" />
            </>
          ) : (
            <>
              <span>{session ? plotMeta.telemetry || '—' : 'No results'}</span>
              <div className="grow" />
              {lastRun && (
                <span>
                  {lastRun.outcome === 'complete'
                    ? `last run: ${formatDurationMs(lastRun.durationMs)}${lastRun.cacheHit ? ' · cache hit' : ''}`
                    : lastRun.outcome === 'aborted'
                      ? 'last run: stopped'
                      : 'last run: failed'}
                </span>
              )}
              <span>
                {status === 'online'
                  ? 'server connected'
                  : status === 'connecting'
                    ? 'connecting to 127.0.0.1:9384…'
                    : 'server offline — dev proxy target 127.0.0.1:9384'}
              </span>
            </>
          )}
        </div>
      </section>

      <SidePanel side="right" title="Inspect" collapsed={rightCollapsed} onToggle={toggleRight}>
        <div className="tabs" role="tablist">
          {INSPECT_TABS.map((t) => (
            <button
              key={t}
              role="tab"
              aria-selected={tab === t}
              className={'tab' + (tab === t ? ' active' : '')}
              onClick={() => setTab(t)}
            >
              {t === 'Refine' && sessionSupportsSlice ? 'Slice' : t}
            </button>
          ))}
        </div>
        <div className="tabpane">
          {tab === 'History' ? (
            <HistoryTab />
          ) : tab === 'View' ? (
            <ViewTab />
          ) : tab === 'Branches' ? (
            <BranchesTab />
          ) : (
            <RefineTab />
          )}
        </div>
      </SidePanel>
    </main>
  )
}
