import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { analysisCapabilities, analysisLabel, primaryAnalysesForSystem, useCatalogStore, selectedAnalysis, selectedSystem } from '../store/catalog'
import { useConfigStore } from '../store/config'
import { formatDurationMs, useRunStore } from '../store/run'
import {
  certifyEligible,
  certifyRegions,
  certifyRegionsAvailable,
  certifyThisRegion,
  continueSaddleLoop,
  continueSaddleLoopAvailable,
  continueCycleConnectionToTarget,
  cycleConnectionTargetAvailable,
  derivedProvenance,
  goBackToDerivedSource,
  heatmapZoomRerunAvailable,
  markCycleConnectionSource,
  markCycleConnectionSourceAvailable,
  measureBasinReach,
  measureBasinReachAvailable,
  promoteToAtlas,
  propagateTolerances,
  propagateTolerancesAvailable,
  refineVisibleRegionAdaptive,
  refineVisibleRegionAvailable,
  rerunHeatmapAtZoom,
  stageAtlasFromWindow,
  stageBasinsFromCert,
  stageLyapunovFromCert,
  stageOrbitsFromPhase,
} from '../store/derived-actions'
import { certProvenance, goBackToCertSource } from '../store/cert-nav'
import { useRegimeBoundaryStore } from '../store/regime-boundary'
import {
  useCertificateEvidenceStore,
  type CertificateSurfaceView,
} from '../store/certificate-evidence'
import { usePlotControlsStore } from '../store/plot-controls'
import { usePlotViewStore } from '../store/plot-view'
import { useSliceStore } from '../store/slice'
import { useUiStore } from '../store/ui'
import { SidePanel } from '../components/SidePanel'
import { ConfigureSections } from '../components/configure/ConfigureSections'
import { formatFiniteNumber, formatFinitePercent } from '../schema/certificate-view'
import {
  fallbackInspectTab,
  resolveInspectTabs,
  resolveInspectTabTransition,
  type CertificateInspectView,
  type InspectTab,
} from '../schema/inspect-tabs'
import { PlotSurface, type PlotMeta } from '../components/PlotSurface'
import { getRun } from '../api/client'
import { startCacheStatusPoll } from '../store/session-actions'
import { CertificateSurface } from '../components/CertificateSurface'
import { RegionCertificateSurface } from '../components/RegionCertificateSurface'
import { ChaosDesignSurface } from '../components/ChaosDesignSurface'
import { ModeAssimilationModal } from '../components/ModeAssimilationModal'
import { ModeAssimilationReport } from '../components/ModeAssimilationReport'
import { FilippovReport } from '../components/FilippovReport'
import { ViewTab } from '../components/inspect/ViewTab'
import { BranchesTab } from '../components/inspect/BranchesTab'
import { RefineTab } from '../components/inspect/RefineTab'
import { SliceTab } from '../components/inspect/SliceTab'
import { HistoryTab } from '../components/inspect/HistoryTab'
import { IconFullscreen, IconPanelLeft, IconPanelRight, IconPlot } from '../components/Icons'
import type {
  CertificateEvidenceView,
  CertificatePlotPayload,
  ChaosDesignPlotPayload,
  FilippovPlotPayload,
  ModeAssimilationView,
  ReachabilityPlotPayload,
  RegionCertificatePlotPayload,
  SessionPayload,
  StableWindowEvidence,
  ToleranceMapPlotPayload,
} from '../api/types'
import { aggregateCounts } from '../plot/reachability-census'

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
  const exportOpen = useUiStore((s) => s.exportOpen)
  const setExportOpen = useUiStore((s) => s.setExportOpen)

  const configSystemId = useConfigStore((s) => s.systemId)
  const initFromSystem = useConfigStore((s) => s.initFromSystem)
  const applyPreset = useConfigStore((s) => s.applyPreset)

  const runPhase = useRunStore((s) => s.phase)
  const runError = useRunStore((s) => s.runError)
  const setRunError = useRunStore((s) => s.setRunError)
  const progressLabel = useRunStore((s) => s.progressLabel)
  const elapsedMs = useRunStore((s) => s.elapsedMs)
  const session = useRunStore((s) => s.session)
  const pendingDerivedFrom = useRunStore((s) => s.pendingDerivedFrom)
  const setPendingDerivedFrom = useRunStore((s) => s.setPendingDerivedFrom)
  const titleOverride = usePlotControlsStore((s) =>
    session && s.labelOverrides?.sessionId === session.id ? s.labelOverrides.title ?? null : null,
  )
  const xProperty = usePlotControlsStore((s) => s.xProperty)
  const lastRun = useRunStore((s) => s.lastRun)

  const [tab, setTab] = useState<InspectTab>('View')
  const previousCertificateView = useRef<CertificateInspectView | null>(null)
  const certificateView = useCertificateEvidenceStore((s) => s.activeView)
  const certificateEvidenceSessions = useCertificateEvidenceStore((s) => s.sessions)
  const certificateEvidenceLoading = useCertificateEvidenceStore((s) => s.loadingView)
  const certificateEvidenceError = useCertificateEvidenceStore((s) => s.error)
  const syncCertificateEvidence = useCertificateEvidenceStore((s) => s.syncSession)
  const selectCertificateView = useCertificateEvidenceStore((s) => s.selectView)
  const sliceForwardId = useSliceStore((s) => s.forwardId)
  const sliceForwardLabel = useSliceStore((s) => s.forwardLabel)
  const sliceBusyNav = useSliceStore((s) => s.busyNav)
  const goBackToMap = useSliceStore((s) => s.goBackToMap)
  const goForwardToSlice = useSliceStore((s) => s.goForwardToSlice)
  const sessionCapabilities = analysisCapabilities(session?.analysisType)
  const sessionSupportsSlice = !!sessionCapabilities?.supportsSlice
  const viewX = usePlotViewStore((s) => s.x)
  const viewY = usePlotViewStore((s) => s.y)
  const zoomRerunReady = heatmapZoomRerunAvailable(session, { x: viewX, y: viewY })
  const refineRegionReady = refineVisibleRegionAvailable(session, { x: viewX, y: viewY })
  const derivedFrom = (session?.uiState as { derivedFrom?: { sourceMapSessionId?: string; sourceMapLabel?: string } } | undefined)?.derivedFrom

  // Certificate provenance — for the "Back to <source>" chip on a cert session.
  const certProv = certProvenance(session?.uiState)
  const [certNavBusy, setCertNavBusy] = useState(false)

  // Derived render-only provenance (basin reachability / tolerance map) back-nav.
  const derivedProv = derivedProvenance(session?.uiState)
  const [derivedNavBusy, setDerivedNavBusy] = useState(false)

  // Contextual staging availability for the two derived analyses.
  const canMeasureBasinReach = measureBasinReachAvailable(session) && runPhase === 'idle'
  const canPropagateTolerances = propagateTolerancesAvailable(session) && runPhase === 'idle'
  const canContinueSaddleLoop = continueSaddleLoopAvailable(session) && runPhase === 'idle'
  const canMarkCycleConnectionSource = markCycleConnectionSourceAvailable(session) && runPhase === 'idle'
  const canConnectCycleTarget = cycleConnectionTargetAvailable(session) && runPhase === 'idle'

  // Lazy regime-boundary margins (bifurcation_map only).
  const isBifurcationMapSession = session?.analysisType === 'bifurcation_map'
  const syncRegimeBoundary = useRegimeBoundaryStore((s) => s.syncSession)
  const regimeActiveKey = useRegimeBoundaryStore((s) => s.activeConfigKey)
  const regimeViews = useRegimeBoundaryStore((s) => s.views)
  const regimeLoading = useRegimeBoundaryStore((s) => s.loading)
  const regimeError = useRegimeBoundaryStore((s) => s.error)
  const regimeReload = useRegimeBoundaryStore((s) => s.loadMargins)
  const clearRegimeMargins = useRegimeBoundaryStore((s) => s.clearActive)
  const activeRegimeView = regimeActiveKey ? regimeViews[regimeActiveKey] ?? null : null

  useEffect(() => {
    syncRegimeBoundary(isBifurcationMapSession ? (session?.id ?? null) : null)
  }, [isBifurcationMapSession, session?.id, syncRegimeBoundary])

  // Synthetic read-only session that renders the loaded regime-boundary view
  // through the normal PlotSurface (kind "regimeBoundary" in build-figure).
  const regimeSyntheticSession = useMemo<typeof session>(() => {
    if (!session || !isBifurcationMapSession || !activeRegimeView) return null
    return {
      ...session,
      id: `${session.id}:regime:${regimeActiveKey}`,
      plot: activeRegimeView,
      uiState: {},
    }
  }, [session, isBifurcationMapSession, activeRegimeView, regimeActiveKey])
  const showRegimeMargins = isBifurcationMapSession && regimeActiveKey != null

  const [modeModalOpen, setModeModalOpen] = useState(false)
  const [modeModalSession, setModeModalSession] = useState<SessionPayload | null>(null)
  const [modeCertificateSessionId, setModeCertificateSessionId] = useState<string | null>(null)
  const [modeAcceptBusy, setModeAcceptBusy] = useState(false)
  const [modeView, setModeView] = useState<ModeAssimilationView | null>(null)
  const [showModeComparison, setShowModeComparison] = useState(false)

  useEffect(() => {
    const restored = session?.modeAssimilationView ?? null
    setModeView(restored)
    setShowModeComparison(restored != null)
    setModeModalOpen(false)
    setModeModalSession(null)
    setModeCertificateSessionId(null)
  }, [session?.id])

  const modeSyntheticSession = useMemo<typeof session>(() => {
    const base = modeModalSession ?? session
    if (!base || !modeView) return null
    return {
      ...base,
      id: `${base.id}:mode-assimilation`,
      plot: modeView,
      uiState: {},
    }
  }, [session, modeModalSession, modeView])

  const openHardwareAcceptance = useCallback(async () => {
    if (!session || session.analysisType !== 'robust_chaos_region' || !derivedProv?.sourceSessionId) return
    const requestedSessionId = session.id
    setModeAcceptBusy(true)
    try {
      const data = await getRun(derivedProv.sourceSessionId)
      // The user may have navigated to a different session while this fetch was in flight;
      // applying a stale result here would open the modal bound to the wrong certificate session.
      if (useRunStore.getState().session?.id !== requestedSessionId) return
      if (data.session.analysisType !== 'bifurcation_map') {
        toast('Hardware acceptance needs the source bifurcation map session', 'warn')
        return
      }
      setModeModalSession(data.session)
      setModeCertificateSessionId(requestedSessionId)
      setModeModalOpen(true)
    } catch (error) {
      toast(error instanceof Error ? error.message : String(error), 'warn')
    } finally {
      setModeAcceptBusy(false)
    }
  }, [derivedProv?.sourceSessionId, session, toast])

  useEffect(() => {
    if (!showModeComparison || !exportOpen) return
    setExportOpen(false)
    toast('Use the plot toolbar to download this mode-transition view as PNG.', 'info')
  }, [showModeComparison, exportOpen, setExportOpen, toast])

  // Derived-analysis telemetry for the status strip (counts/probability/entropy live
  // here, not the toolbar). Regime margins take precedence when active.
  const derivedTelemetry = useMemo<string | null>(() => {
    if (showRegimeMargins && activeRegimeView) {
      const s = activeRegimeView.summary
      const fmt = (v: number | null) => (v == null ? '—' : v.toPrecision(3))
      return `regime margins · ${s.nValid} valid · ${s.nBoundary} boundary · ${s.nEdgeCensored} edge-censored · min ${fmt(s.minMargin)} · median ${fmt(s.medianMargin)}`
    }
    const spec = session?.plot as
      | ReachabilityPlotPayload
      | ToleranceMapPlotPayload
      | RegionCertificatePlotPayload
      | FilippovPlotPayload
      | { kind?: string }
      | undefined
    if (!spec || typeof spec !== 'object' || !('kind' in spec)) return null
    if (spec.kind === 'reachability') {
      const plot = spec as ReachabilityPlotPayload
      const g = plot.seedGrid
      const agg = aggregateCounts(plot)
      const pct = agg.total > 0 ? ((agg.matched / agg.total) * 100).toFixed(1) : '0.0'
      return `seed grid ${g?.xSteps ?? '?'}×${g?.ySteps ?? '?'} · ${plot.knots?.length ?? 0} knots · matched ${agg.matched}/${agg.total} (${pct}%)`
    }
    if (spec.kind === 'toleranceHeatmap') {
      const plot = spec as ToleranceMapPlotPayload
      const meanP = plot.summary?.meanNominalProbability
      const meanPStr = typeof meanP === 'number' ? `${(meanP * 100).toFixed(1)}%` : '—'
      return `n=${plot.nSamples} (${plot.nEffective} eff) · mean P(nominal) ${meanPStr} · mean entropy ${plot.summary?.meanEntropy?.toFixed(3) ?? '—'}`
    }
    if (spec.kind === 'regionCertificate') {
      const plot = spec as RegionCertificatePlotPayload
      const certified = plot.result.regions.filter((region) => region.verdict === 'certified').length
      return `${certified}/${plot.result.regions.length} certified · budget ${plot.result.adaptiveBudgetUsed}/${plot.result.adaptiveTotalBudget} · depth ${plot.result.adaptiveMaxDepthReached}/${plot.result.adaptiveMaxDepthAllowed}`
    }
    if (spec.kind === 'filippov') {
      const plot = spec as FilippovPlotPayload
      if (plot.mode === 'locus' && plot.locus) {
        const grazing = plot.locus.statuses.filter((status) => status === 'grazing').length
        return `Filippov locus · ${grazing}/${plot.locus.statuses.length} grazing · guard ${plot.locus.eventName}`
      }
      return `Filippov grazing · ${plot.grazing?.points.length ?? 0} points · status ${plot.grazing?.status ?? 'unavailable'}`
    }
    return null
  }, [showRegimeMargins, activeRegimeView, session?.plot])

  // Cert-eligible: only when the current session is a completed 1D analysis.
  const parameterAxisVisible = xProperty === '' || xProperty === 'param'
  const certificateStaged = pendingDerivedFrom?.kind === 'robust-chaos-certificate'
  const canCertify =
    !certificateStaged &&
    certifyEligible(session, parameterAxisVisible) &&
    runPhase === 'idle'
  const regionCertificateStaged = pendingDerivedFrom?.kind === 'robust-chaos-region'
  const canCertifyRegions =
    !regionCertificateStaged &&
    certifyRegionsAvailable(session) &&
    runPhase === 'idle'

  const [presetId, setPresetId] = useState('')
  const [filter, setFilter] = useState('')
  const [confirmClear, setConfirmClear] = useState(false)
  const [plotMeta, setPlotMeta] = useState<PlotMeta>({ subtitle: '', telemetry: '' })
  const [cacheWriteStatus, setCacheWriteStatus] = useState<SessionPayload['cacheWriteStatus'] | null>(null)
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

  useEffect(() => {
    setCacheWriteStatus((session?.cacheWriteStatus as SessionPayload['cacheWriteStatus'] | null | undefined) ?? null)
  }, [session?.id, session?.cacheWriteStatus])

  useEffect(() => {
    if (!session?.id || cacheWriteStatus?.status !== 'pending') return
    return startCacheStatusPoll(session.id, (status) => {
      if (session.id !== useRunStore.getState().session?.id) return
      if (status.status === 'complete') {
        setCacheWriteStatus(null)
        return
      }
      setCacheWriteStatus(status)
    })
  }, [session?.id, cacheWriteStatus?.status])

  // (Re)initialize the run config whenever the selected system changes.
  useEffect(() => {
    if (system && system.id !== configSystemId) initFromSystem(system, optionSchema)
  }, [system, configSystemId, initFromSystem, optionSchema])

  // Presets belonging to the selected system, narrowed to the selected
  // analysis when the preset declares one. Derived-only presets are excluded.
  const presets = useMemo(() => {
    const all = system?.analysisPresets ?? []
    return all.filter((p) => !p.analysisType || p.analysisType === analysis?.id)
  }, [system, analysis])

  useEffect(() => {
    setPresetId('')
  }, [system?.id, analysis?.id])

  const online = status === 'online'

  const certPlot = session?.plot != null && (session.plot as CertificatePlotPayload).kind === 'certificate'
    ? (session.plot as CertificatePlotPayload)
    : null
  const regionCertPlot = session?.plot != null && (session.plot as RegionCertificatePlotPayload).kind === 'regionCertificate'
    ? (session.plot as RegionCertificatePlotPayload)
    : null
  const chaosDesignPlot = session?.plot != null && (session.plot as ChaosDesignPlotPayload).kind === 'chaos_design'
    ? (session.plot as ChaosDesignPlotPayload)
    : null
  const filippovPlot = session?.plot != null && (session.plot as FilippovPlotPayload).kind === 'filippov'
    ? (session.plot as FilippovPlotPayload)
    : null
  const certificateEvidenceViews = useMemo(
    () => certPlot?.evidenceViews ?? [],
    [certPlot],
  )
  const activeEvidenceSession =
    certificateView === 'certificate' ? null : certificateEvidenceSessions[certificateView] ?? null
  const evidenceViewLabel: Record<CertificateSurfaceView, string> = {
    certificate: 'Certificate',
    lyapunov: 'Lyapunov',
    atlas: 'Atlas',
    basins: 'Basins',
  }
  const evidenceInspectEmptyMessage = certificateView === 'certificate'
    ? undefined
    : certificateEvidenceLoading === certificateView
      ? `Loading stored ${evidenceViewLabel[certificateView].toLowerCase()} evidence…`
      : `Stored ${evidenceViewLabel[certificateView].toLowerCase()} evidence could not be loaded.`

  const certTelemetry = certPlot != null && certificateView === 'certificate'
    ? `verdict: ${certPlot.certificate.overallVerdict} · score: ${formatFiniteNumber(certPlot.certificate.robustnessScore, 3)} · λ+ ${formatFinitePercent(certPlot.certificate.lyapunovPositiveFraction)} · basin ${formatFinitePercent(certPlot.certificate.basinChaoticFraction)}`
    : null
  const inspectTabs = useMemo(
    () =>
      resolveInspectTabs({
        analysisType: session?.analysisType,
        capabilities: sessionCapabilities,
        supportsRefinement: session?.supportsRefinement === true,
        certificateView: certPlot == null ? null : certificateView,
      }),
    [
      session?.analysisType,
      session?.supportsRefinement,
      sessionCapabilities?.producesBranches,
      sessionCapabilities?.supportsRefinement,
      sessionCapabilities?.supportsSlice,
      certPlot,
      certificateView,
    ],
  )
  const visibleInspectTabs = useMemo<readonly InspectTab[]>(
    () => (showModeComparison ? ['View', 'History'] : inspectTabs),
    [showModeComparison, inspectTabs],
  )
  const displayTab = fallbackInspectTab(tab, visibleInspectTabs)
  const toolbarSubtitle = chaosDesignPlot != null
    ? `Bounded search · ${chaosDesignPlot.nEvaluated} candidate${chaosDesignPlot.nEvaluated === 1 ? '' : 's'}`
    : certPlot != null && certificateView === 'certificate'
    ? `Bounded evidence · [${certPlot.certificate.paramMin.toFixed(4)}, ${certPlot.certificate.paramMax.toFixed(4)}]`
    : plotMeta.subtitle

  useEffect(() => {
    previousCertificateView.current = null
  }, [session?.id])

  useEffect(() => {
    syncCertificateEvidence(certPlot ? (session?.id ?? null) : null, certificateEvidenceViews)
  }, [certPlot, session?.id, certificateEvidenceViews, syncCertificateEvidence])

  useEffect(() => {
    const activeCertificateView = certPlot == null ? null : certificateView
    const next = resolveInspectTabTransition(
      tab,
      inspectTabs,
      previousCertificateView.current,
      activeCertificateView,
    )
    previousCertificateView.current = activeCertificateView
    if (next !== tab) setTab(next)
  }, [certPlot, certificateView, inspectTabs, tab])

  // Primary picker analyses: hide derived-only. Append current derived analysis
  // when a derived session is active so the picker still shows its value.
  const pickerAnalyses = useMemo(() => {
    const primary = primaryAnalysesForSystem(analyses, system)
    const currentAnalysis = analyses.find((a) => a.id === analysis?.id)
    if (currentAnalysis?.entryPoint === 'derived' && !primary.some((a) => a.id === currentAnalysis.id)) {
      return [...primary, currentAnalysis]
    }
    return primary
  }, [analyses, system, analysis])

  // Pending derived-from note for Configure panel (shown when robust_chaos is staged).
  const pendingSourceLabel =
    typeof pendingDerivedFrom?.sourceLabel === 'string' ? pendingDerivedFrom.sourceLabel : null
  const certStagedFrom = analysis?.id === 'robust_chaos'
    ? pendingSourceLabel
    : null

  const onApplyPreset = () => {
    const preset = presets.find((p) => p.id === presetId)
    if (!system || !preset) return
    setPendingDerivedFrom(null)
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
              onChange={(e) => {
                setPendingDerivedFrom(null)
                selectAnalysis(e.target.value)
              }}
            >
              {!online && <option value="">—</option>}
              {pickerAnalyses.map((a) => (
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
              onChange={(e) => {
                setPendingDerivedFrom(null)
                selectSystem(e.target.value)
              }}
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
          <>
            {certStagedFrom && (
              <div className="derived-cert-note" role="note">
                Staged from <em>{certStagedFrom}</em>; review the interval, evidence budgets,
                thresholds, and state-space grid, then Run.
              </div>
            )}
            <ConfigureSections
              schema={optionSchema}
              analysisId={analysis.id}
              system={system}
              query={filter}
            />
          </>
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
              ? (showModeComparison
                ? `Measured modes — ${session.systemLabel ?? session.systemKey}`
                : (titleOverride ??
                  `${analysisLabel(session.analysisType)}${certPlot && certificateView !== 'certificate' ? ` · ${evidenceViewLabel[certificateView]}` : ''} — ${session.systemLabel ?? session.systemKey}`))
              : analysis && system
                ? `${analysis.label} — ${system.label}`
                : 'Workbench'}
          </span>
          {session && toolbarSubtitle ? (
            <span className="plot-sub" title={toolbarSubtitle}>
              {toolbarSubtitle}
            </span>
          ) : (
            analysis?.capabilities?.plotKind && (
              <span className="plot-sub">
                {analysis.id === 'chaos_design' ? 'bounded parameter search' : analysis.capabilities.plotKind}
              </span>
            )
          )}
          <div className="grow" />
          {certPlot && certificateEvidenceViews.length > 0 && (
            <div className="certificate-view-switch" role="group" aria-label="Certificate evidence view">
              {(
                [
                  ['certificate', 'Certificate'],
                  ...certificateEvidenceViews.map((view: CertificateEvidenceView) => [
                    view,
                    evidenceViewLabel[view],
                  ]),
                ] as [CertificateSurfaceView, string][]
              ).map(([view, label]) => (
                <button
                  type="button"
                  key={view}
                  className={'ctx-chip' + (certificateView === view ? ' active' : '')}
                  aria-pressed={certificateView === view}
                  disabled={certificateEvidenceLoading != null}
                  title={view === 'certificate' ? 'View the certificate summary' : `View retained ${label.toLowerCase()} evidence without rerunning`}
                  onClick={() => void selectCertificateView(view)}
                >
                  {label}
                </button>
              ))}
            </div>
          )}
          {zoomRerunReady && !showModeComparison && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Narrow the parameter bounds to the zoomed window and re-run"
              onClick={rerunHeatmapAtZoom}
            >
              ⌖ Re-run at zoom
            </button>
          )}
          {refineRegionReady && !showModeComparison && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage an adaptive refinement run over the zoomed region (stages only — review budget and grid, then Run)"
              onClick={refineVisibleRegionAdaptive}
              aria-label="Refine visible region"
            >
              <span aria-hidden="true">⧉</span>{' '}Refine visible region
            </button>
          )}
          {canCertify && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a robust-chaos certificate over the visible parameter interval"
              onClick={certifyThisRegion}
            >
              ✓ Certify this region
            </button>
          )}
          {canCertifyRegions && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a robust-chaos certificate over connected regions in this two-parameter map"
              onClick={certifyRegions}
            >
              ✓ Certify regions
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
          {canMeasureBasinReach && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a basin-reachability run from this session's branches"
              onClick={measureBasinReach}
            >
              ⟿ Measure basin reach
            </button>
          )}
          {canContinueSaddleLoop && (
            <button
              type="button"
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage the connecting-orbit locus (saddle-loop continuation) from the longest-period collocation orbit"
              onClick={continueSaddleLoop}
            >
              ⤴ Continue connecting orbit
            </button>
          )}
          {canMarkCycleConnectionSource && (
            <button
              type="button"
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Mark this collocation orbit as the source cycle for a cycle-to-cycle connection"
              onClick={markCycleConnectionSource}
            >
              ⊙ Mark source cycle
            </button>
          )}
          {canConnectCycleTarget && (
            <button
              type="button"
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a cycle-to-cycle connection from the marked source cycle to this target cycle"
              onClick={continueCycleConnectionToTarget}
            >
              ⟿ Connect marked cycle
            </button>
          )}
          {canPropagateTolerances && !showModeComparison && (
            <button
              type="button"
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Stage a tolerance regime-map run from this bifurcation map"
              onClick={propagateTolerances}
            >
              ⤳ Propagate tolerances
            </button>
          )}
          {isBifurcationMapSession && !showModeComparison && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle'}
              title="Upload measured mode labels and compare them with a cross-section of this map"
              onClick={() => setModeModalOpen(true)}
            >
              ⇄ Compare measured modes
            </button>
          )}
          {session?.analysisType === 'robust_chaos_region' && derivedProv?.sourceSessionId && !showModeComparison && (
            <button
              className="ctx-chip"
              disabled={runPhase !== 'idle' || modeAcceptBusy}
              title="Upload measured modes and check them against this certificate and the source map margins"
              onClick={() => void openHardwareAcceptance()}
            >
              ⇄ Accept hardware route
            </button>
          )}
          {showModeComparison && (isBifurcationMapSession || modeCertificateSessionId) && (
            <>
              <button
                className="ctx-chip"
                onClick={() => setShowModeComparison(false)}
                title={modeCertificateSessionId ? 'Return to the certificate' : 'Return to the operating map'}
              >
                ◂ {modeCertificateSessionId ? 'Certificate' : 'Operating map'}
              </button>
              <button
                className="ctx-chip"
                onClick={() => setModeModalOpen(true)}
                title={modeCertificateSessionId ? 'Replace or adjust the hardware acceptance route' : 'Replace or adjust the measured mode comparison'}
              >
                Update comparison
              </button>
            </>
          )}
          {derivedProv && (
            <button
              className="ctx-chip"
              disabled={derivedNavBusy}
              title={`Return to ${derivedProv.sourceLabel}`}
              onClick={() => {
                setDerivedNavBusy(true)
                void goBackToDerivedSource(derivedProv).finally(() => setDerivedNavBusy(false))
              }}
            >
              ◂ {derivedProv.sourceLabel}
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
          {certProv && !derivedFrom?.sourceMapSessionId && (
            <button
              className="ctx-chip"
              disabled={certNavBusy}
              title={`Return to ${certProv.sourceLabel}`}
              onClick={() => {
                setCertNavBusy(true)
                void goBackToCertSource(certProv).finally(() => setCertNavBusy(false))
              }}
            >
              ◂ {certProv.sourceLabel}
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
            title={certPlot != null || chaosDesignPlot != null ? 'Fullscreen result' : 'Fullscreen plot'}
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
            showModeComparison && modeSyntheticSession ? (
              <PlotSurface session={modeSyntheticSession} onMeta={onPlotMeta} />
            ) : regionCertPlot != null ? (
              <RegionCertificateSurface result={regionCertPlot.result} />
            ) : chaosDesignPlot != null ? (
              <ChaosDesignSurface payload={chaosDesignPlot} />
            ) : filippovPlot != null ? (
              <FilippovReport payload={filippovPlot} />
            ) : certPlot != null ? (
              certificateView === 'certificate' ? (
                <CertificateSurface
                  certificate={certPlot.certificate}
                  onViewLyapunov={certificateEvidenceViews.includes('lyapunov') ? () => void selectCertificateView('lyapunov') : undefined}
                  onViewAtlas={certificateEvidenceViews.includes('atlas') ? () => void selectCertificateView('atlas') : undefined}
                  onViewBasins={certificateEvidenceViews.includes('basins') ? () => void selectCertificateView('basins') : undefined}
                  onRerunLyapunov={stageLyapunovFromCert}
                  onRerunBasins={stageBasinsFromCert}
                  onRerunWindow={(w: StableWindowEvidence) =>
                    stageAtlasFromWindow({ paramMin: w.paramMin, paramMax: w.paramMax, period: w.period })
                  }
                />
              ) : activeEvidenceSession ? (
                <PlotSurface session={activeEvidenceSession} onMeta={onPlotMeta} />
              ) : (
                <div className="empty-state">
                  <IconPlot />
                  <span>
                    <b>
                      {certificateEvidenceLoading
                        ? `Loading stored ${evidenceViewLabel[certificateView].toLowerCase()} evidence…`
                        : `Stored ${evidenceViewLabel[certificateView].toLowerCase()} evidence could not be loaded.`}
                    </b>
                  </span>
                  {certificateEvidenceError && <span>{certificateEvidenceError}</span>}
                  {!certificateEvidenceLoading && (
                    <button
                      type="button"
                      className="btn sm"
                      onClick={() => void selectCertificateView(certificateView)}
                    >
                      Retry
                    </button>
                  )}
                </div>
              )
            ) : showRegimeMargins ? (
              regimeSyntheticSession ? (
                <PlotSurface session={regimeSyntheticSession} onMeta={onPlotMeta} />
              ) : regimeLoading ? (
                <div className="empty-state">
                  <IconPlot />
                  <span>
                    <b>Computing regime-boundary margins…</b>
                  </span>
                </div>
              ) : regimeError ? (
                <div className="empty-state">
                  <IconPlot />
                  <span>
                    <b>Could not compute regime-boundary margins.</b>
                  </span>
                  <span>{regimeError}</span>
                  <button className="btn sm" onClick={() => void regimeReload()}>
                    Retry
                  </button>
                </div>
              ) : (
                <PlotSurface session={session} onMeta={onPlotMeta} />
              )
            ) : (
              <PlotSurface session={session} onMeta={onPlotMeta} />
            )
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
              <span>{session ? (derivedTelemetry ?? certTelemetry ?? plotMeta.telemetry ?? '—') : 'No results'}</span>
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
              {cacheWriteStatus?.status === 'pending' && <span>saving cache…</span>}
              {cacheWriteStatus?.status === 'failed' && (
                <span title={cacheWriteStatus.error ?? undefined}>cache save failed</span>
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
          {visibleInspectTabs.map((t) => (
            <button
              key={t}
              role="tab"
              aria-selected={displayTab === t}
              className={'tab' + (displayTab === t ? ' active' : '')}
              onClick={() => setTab(t)}
            >
              {t}
            </button>
          ))}
        </div>
        <div className="tabpane">
          {displayTab === 'History' ? (
            <HistoryTab />
          ) : displayTab === 'View' && showModeComparison && modeView ? (
            <ModeAssimilationReport view={modeView} />
          ) : displayTab === 'View' ? (
            <ViewTab
              session={certPlot && certificateView !== 'certificate' ? activeEvidenceSession : undefined}
              emptyMessage={evidenceInspectEmptyMessage}
            />
          ) : displayTab === 'Branches' ? (
            <BranchesTab
              session={certPlot && certificateView !== 'certificate' ? activeEvidenceSession : undefined}
              emptyMessage={evidenceInspectEmptyMessage}
            />
          ) : displayTab === 'Slice' ? (
            <SliceTab />
          ) : (
            <RefineTab />
          )}
        </div>
      </SidePanel>
      <ModeAssimilationModal
        open={modeModalOpen}
        session={modeModalSession ?? (isBifurcationMapSession ? session : null)}
        certificateSessionId={modeCertificateSessionId}
        onClose={() => setModeModalOpen(false)}
        onComplete={(view) => {
          const activeSession = useRunStore.getState().session
          const sourceSession = modeModalSession ?? session
          if (activeSession && sourceSession && activeSession.id === sourceSession.id) {
            useRunStore.getState().setSession({
              ...activeSession,
              modeAssimilationView: view,
            })
          } else if (activeSession && modeCertificateSessionId && activeSession.id === modeCertificateSessionId) {
            useRunStore.getState().setSession({
              ...activeSession,
              modeAssimilationView: view,
            })
          }
          setModeView(view)
          setShowModeComparison(true)
          clearRegimeMargins()
          toast('Measured mode comparison ready', 'success')
        }}
      />
    </main>
  )
}
