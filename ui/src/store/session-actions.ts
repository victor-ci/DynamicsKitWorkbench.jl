import { getRunCacheStatus } from '../api/client'
import type { CacheWriteStatusPayload, SessionPayload } from '../api/types'
import { useCatalogStore } from './catalog'
import { useConfigStore } from './config'
import { usePlotControlsStore, type PlotControlsState } from './plot-controls'
import { useRunStore } from './run'
import { useUiStore } from './ui'

/** Plot-controls snapshot persisted into a saved session's uiState. */
export function plotControlsSnapshot(): Record<string, unknown> {
  const s = usePlotControlsStore.getState()
  const snapshot: PlotControlsState = {
    xProperty: s.xProperty,
    yProperty: s.yProperty,
    colorBy: s.colorBy,
    showBruteForce: s.showBruteForce,
    showCurrent: s.showCurrent,
    showPreview: s.showPreview,
    showStable: s.showStable,
    showUnstable: s.showUnstable,
    logX: s.logX,
    logY: s.logY,
    showLegend: s.showLegend,
    toleranceLayer: s.toleranceLayer,
    showSpecialPoints: s.showSpecialPoints,
    showAtlasWindows: s.showAtlasWindows,
    showAtlasGaps: s.showAtlasGaps,
    showAtlasSeedPoints: s.showAtlasSeedPoints,
    showPeriodLabels: s.showPeriodLabels,
    periodLabelOffsets: s.periodLabelOffsets,
    periodLabelAnchors: s.periodLabelAnchors,
    periodLabelTexts: s.periodLabelTexts,
    periodLabelExtras: s.periodLabelExtras,
    labelOverrides: s.labelOverrides,
    stableLineColor: s.stableLineColor,
    unstableLineColor: s.unstableLineColor,
    stableLineStyle: s.stableLineStyle,
    unstableLineStyle: s.unstableLineStyle,
    heatmapView: s.heatmapView,
    lyapunovRangeMode: s.lyapunovRangeMode,
    lyapunovColorMin: s.lyapunovColorMin,
    lyapunovColorMax: s.lyapunovColorMax,
    lyapunovMaskXBelow: s.lyapunovMaskXBelow,
    pointSize: s.pointSize,
    lineWidth: s.lineWidth,
    bruteForceOpacity: s.bruteForceOpacity,
    cloudLodTarget: s.cloudLodTarget,
    showAdaptiveBoundarySegments: s.showAdaptiveBoundarySegments,
    adaptiveBoundaryLimit: s.adaptiveBoundaryLimit,
  }
  return snapshot as unknown as Record<string, unknown>
}

function restorePlotControls(uiState: unknown) {
  const stored = (uiState as { plotControls?: Record<string, unknown> } | undefined)?.plotControls
  if (!stored || typeof stored !== 'object') return
  const defaults = plotControlsSnapshot()
  const patch: Record<string, unknown> = {}
  for (const key of Object.keys(defaults)) {
    if (!(key in stored)) continue
    // Same-type restores plus null↔number swaps (the nullable Lyapunov clamps
    // legitimately change JS type between "unset" and a number).
    const sameType = typeof stored[key] === typeof defaults[key]
    const nullableNumber =
      (stored[key] === null || typeof stored[key] === 'number') &&
      (defaults[key] === null || typeof defaults[key] === 'number')
    if (sameType || nullableNumber) {
      patch[key] = stored[key]
    }
  }
  usePlotControlsStore.getState().set(patch as Partial<PlotControlsState>)
}

/** Make a loaded session the active one: sync catalog selection, rebuild the
 * Configure panel from the session's stored run config, restore persisted
 * plot controls, and swap the run-store session (which resets branch view). */
export async function adoptSession(session: SessionPayload, sourceLabel: string) {
  const findSystem = () => useCatalogStore.getState().systems.find((s) => s.id === session.systemKey)
  // Loading a session can register its imported model on the server.
  if (!findSystem()) await useCatalogStore.getState().refresh()
  const catalog = useCatalogStore.getState()
  const system = findSystem()
  if (system) {
    catalog.selectSystem(system.id)
    if (catalog.analyses.some((a) => a.id === session.analysisType)) {
      catalog.selectAnalysis(session.analysisType)
    }
    useConfigStore
      .getState()
      .adoptRunConfig(system, (session.runConfig as Record<string, unknown>) ?? {}, catalog.optionSchema)
    useConfigStore
      .getState()
      .adoptSystemOptions((session.systemOptions as Record<string, unknown> | undefined) ?? {})
  }
  restorePlotControls(session.uiState)
  const run = useRunStore.getState()
  const pending = run.pendingDerivedFrom as
    | { kind?: unknown; sourceSessionId?: unknown; sourceSystemKey?: unknown }
    | null
  const keepCycleSource =
    pending?.kind === 'cycle-connection-source' &&
    typeof pending.sourceSessionId === 'string' &&
    typeof pending.sourceSystemKey === 'string' &&
    session.analysisType === 'collocation' &&
    session.id !== pending.sourceSessionId &&
    session.systemKey === pending.sourceSystemKey
  if (!keepCycleSource) run.setPendingDerivedFrom(null)
  run.setSession(session)
  run.addLog(`Loaded session from ${sourceLabel}.`, 'success')
  if (system) useUiStore.getState().toast(`Loaded “${sourceLabel}”`)
  else useUiStore.getState().toast(`Loaded “${sourceLabel}”, but its model is not available for new runs`, 'warn')
}


export function startCacheStatusPoll(
  sessionId: string,
  onUpdate: (status: CacheWriteStatusPayload) => void,
): () => void {
  let active = true
  let timeoutId: ReturnType<typeof setTimeout> | null = null

  async function poll() {
    if (!active) return
    try {
      const data = await getRunCacheStatus(sessionId)
      if (!active) return
      onUpdate(data)
      if (data.status === 'pending') timeoutId = setTimeout(poll, 2000)
    } catch {
      if (active) timeoutId = setTimeout(poll, 5000)
    }
  }

  void poll()
  return () => {
    active = false
    if (timeoutId !== null) clearTimeout(timeoutId)
  }
}
