import { useEffect, useMemo, useState } from 'react'
import { useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useConfigStore } from '../store/config'
import { useUiStore } from '../store/ui'
import { SidePanel } from '../components/SidePanel'
import { ConfigureSections } from '../components/configure/ConfigureSections'
import { IconPanelLeft, IconPanelRight, IconPlot } from '../components/Icons'

const INSPECT_TABS = ['View', 'Branches', 'Refine', 'History'] as const
type InspectTab = (typeof INSPECT_TABS)[number]

const TAB_PLACEHOLDER: Record<InspectTab, string> = {
  View: 'Plot mode, axis properties, styling, and export controls render here once plot rendering ports.',
  Branches: 'The branch table (visibility, stability, filters) ports with the analysis phase.',
  Refine: 'Selection-based refinement (stage → preview → apply) ports with the analysis phase.',
  History: 'Snapshots and the activity log port with the session phase.',
}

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

  const [tab, setTab] = useState<InspectTab>('View')
  const [presetId, setPresetId] = useState('')
  const [filter, setFilter] = useState('')

  // (Re)initialize the run config whenever the selected system changes.
  useEffect(() => {
    if (system && system.id !== configSystemId) initFromSystem(system)
  }, [system, configSystemId, initFromSystem])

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
    applyPreset(system, preset)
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
          <>
            <div className="run-hint">
              <span className={'dot' + (online ? ' ok' : '')} />
              {online ? 'Config ready — runner ports next' : 'Start the Julia server for live data'}
            </div>
            <button
              className="btn primary"
              onClick={() => toast('The analysis runner ports in the next phase', 'warn')}
            >
              Run analysis
            </button>
          </>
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
              {analyses.map((a) => (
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

      <section className="center">
        <div className="plot-toolbar">
          <button className="icon-btn" onClick={toggleLeft} title="Toggle configure panel">
            <IconPanelLeft />
          </button>
          <span className="plot-title">
            {analysis && system ? `${analysis.label} — ${system.label}` : 'Workbench'}
          </span>
          {analysis?.capabilities?.plotKind && (
            <span className="plot-sub">{analysis.capabilities.plotKind}</span>
          )}
          <div className="grow" />
          <button className="icon-btn" onClick={toggleRight} title="Toggle inspect panel">
            <IconPanelRight />
          </button>
        </div>
        <div className="plot-area">
          <div className="empty-state">
            <IconPlot />
            <span>
              <b>No analysis run yet.</b>
            </span>
            <span>
              Plot rendering ports in the analysis phase. This surface hosts Plotly with the same
              decimated/LOD trace pipeline as the legacy app.
            </span>
          </div>
        </div>
        <div className="status-strip num">
          <span>No results</span>
          <div className="grow" />
          <span>
            {status === 'online'
              ? 'server connected'
              : status === 'connecting'
                ? 'connecting to 127.0.0.1:9384…'
                : 'server offline — dev proxy target 127.0.0.1:9384'}
          </span>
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
              {t}
            </button>
          ))}
        </div>
        <div className="tabpane">
          <div className="empty-state" style={{ margin: '18px auto' }}>
            <span>{TAB_PLACEHOLDER[tab]}</span>
          </div>
        </div>
      </SidePanel>
    </main>
  )
}
