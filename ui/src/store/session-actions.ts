import type { SessionPayload } from '../api/types'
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
    showAtlasWindows: s.showAtlasWindows,
    showAtlasGaps: s.showAtlasGaps,
    showAtlasSeedPoints: s.showAtlasSeedPoints,
    heatmapView: s.heatmapView,
    pointSize: s.pointSize,
    lineWidth: s.lineWidth,
    bruteForceOpacity: s.bruteForceOpacity,
    cloudLodTarget: s.cloudLodTarget,
  }
  return snapshot as unknown as Record<string, unknown>
}

function restorePlotControls(uiState: unknown) {
  const stored = (uiState as { plotControls?: Record<string, unknown> } | undefined)?.plotControls
  if (!stored || typeof stored !== 'object') return
  const defaults = plotControlsSnapshot()
  const patch: Record<string, unknown> = {}
  for (const key of Object.keys(defaults)) {
    if (key in stored && typeof stored[key] === typeof defaults[key]) {
      patch[key] = stored[key]
    }
  }
  usePlotControlsStore.getState().set(patch as Partial<PlotControlsState>)
}

/** Make a loaded session the active one: sync catalog selection, rebuild the
 * Configure panel from the session's stored run config, restore persisted
 * plot controls, and swap the run-store session (which resets branch view). */
export function adoptSession(session: SessionPayload, sourceLabel: string) {
  const catalog = useCatalogStore.getState()
  const system = catalog.systems.find((s) => s.id === session.systemKey)
  if (system) {
    catalog.selectSystem(system.id)
    if (catalog.analyses.some((a) => a.id === session.analysisType)) {
      catalog.selectAnalysis(session.analysisType)
    }
    useConfigStore
      .getState()
      .adoptRunConfig(system, (session.runConfig as Record<string, unknown>) ?? {}, catalog.optionSchema)
  }
  restorePlotControls(session.uiState)
  const run = useRunStore.getState()
  run.setSession(session)
  run.addLog(`Loaded session from ${sourceLabel}.`, 'success')
  useUiStore.getState().toast(`Loaded “${sourceLabel}”`)
}
