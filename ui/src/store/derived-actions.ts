import type { SessionPayload } from '../api/types'
import { resolvePhasePortraitSkeletonSeed } from '../plot/derived-analysis-utils'
import { heatmapZoomAssignments } from '../plot/heatmap-utils'
import { analysisLabel, useCatalogStore } from './catalog'
import { useConfigStore } from './config'
import { usePlotViewStore, type PlotViewState } from './plot-view'
import { useRunStore } from './run'
import { startAnalysisRun } from './run-action'
import { useUiStore } from './ui'

/** Cross-analysis staging shortcuts (legacy contextual toolbar actions):
 * re-run a heatmap at the zoomed window, promote a continuation run to an
 * atlas, and stage a periodic-orbit (skeleton) search from a phase portrait.
 * All of them re-select the session's system/analysis and stage through the
 * same config-adoption path presets and slices use. */

const HEATMAP_ZOOM_ANALYSES = new Set(['basins', 'bifurcation_map', 'lyapunov_field', 'codim2_curves'])

export function heatmapZoomRerunAvailable(
  session: SessionPayload | null,
  view: Pick<PlotViewState, 'x' | 'y'>,
): boolean {
  return !!session && HEATMAP_ZOOM_ANALYSES.has(session.analysisType) && !!view.x && !!view.y
}

/** Re-select the session's system + the target analysis and rebuild the
 * Configure panel from `carried` layered over defaults. Returns false when
 * the system is missing or doesn't support the target. */
function stageIntoConfigure(
  session: SessionPayload,
  targetAnalysis: string,
  carried: Record<string, unknown>,
): boolean {
  const catalog = useCatalogStore.getState()
  const system = catalog.systems.find((sys) => sys.id === session.systemKey)
  if (!system) return false
  if (targetAnalysis !== session.analysisType && !system.supportedAnalyses?.includes(targetAnalysis)) {
    useUiStore
      .getState()
      .toast(`${system.label} does not support ${analysisLabel(targetAnalysis)}`, 'warn')
    return false
  }
  catalog.selectSystem(system.id)
  catalog.selectAnalysis(targetAnalysis)
  useConfigStore.getState().adoptRunConfig(system, carried, catalog.optionSchema)
  return true
}

/** Narrow the map/basins bounds to the current zoom window and re-run. */
export function rerunHeatmapAtZoom() {
  const run = useRunStore.getState()
  const session = run.session
  const view = usePlotViewStore.getState()
  if (!session || !view.x || !view.y || run.phase !== 'idle') return
  const assignments = heatmapZoomAssignments(session.analysisType, {
    xMin: view.x[0],
    xMax: view.x[1],
    yMin: view.y[0],
    yMax: view.y[1],
  })
  if (!assignments.length) return
  if (!stageIntoConfigure(session, session.analysisType, (session.runConfig as Record<string, unknown>) ?? {}))
    return
  const config = useConfigStore.getState()
  for (const { fieldId, value } of assignments) {
    config.setOption(fieldId, Number(value))
  }
  usePlotViewStore.getState().reset()
  run.addLog('Re-running over the zoomed parameter region…')
  startAnalysisRun()
}

/** Carry a continuation session's swept interval + periods into an atlas run
 * (staged, not run — atlas budgets usually deserve a look first). */
export function promoteToAtlas() {
  const run = useRunStore.getState()
  const session = run.session
  if (session?.analysisType !== 'continuation') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const carried: Record<string, unknown> = {
    analysisParams: rc.analysisParams,
    bifurcationParam: rc.bifurcationParam,
    linkedBifurcationParams: rc.linkedBifurcationParams,
    paramMin: rc.paramMin,
    paramMax: rc.paramMax,
    periods: rc.periods,
  }
  if (!stageIntoConfigure(session, 'atlas', carried)) return
  run.addLog('Promoted continuation settings to an atlas run — adjust atlas options, then Run.', 'success')
  useUiStore.getState().toast('Atlas staged from this continuation — review, then Run', 'warn')
}

/** From a phase portrait, stage a skeleton search at the same parameter
 * point (the bifurcation parameter held at its portrait value). */
export function stageOrbitsFromPhase() {
  const run = useRunStore.getState()
  const session = run.session
  if (session?.analysisType !== 'phase_portrait') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const params = (rc.analysisParams as Record<string, unknown>) ?? {}
  const system = useCatalogStore.getState().systems.find((sys) => sys.id === session.systemKey)
  const preferred = (system?.analysisDefaults as Record<string, unknown> | undefined)?.bifurcationParam
  const seed = resolvePhasePortraitSkeletonSeed(preferred, params)
  if (!seed) {
    run.addLog(
      'Cannot stage a skeleton search from this phase portrait: no finite pinned parameter value.',
      'error',
    )
    useUiStore.getState().toast('No finite parameter value to seed the orbit search', 'warn')
    return
  }
  const carried: Record<string, unknown> = {
    analysisParams: params,
    bifurcationParam: seed.bifurcationParam,
    skeletonParam: seed.fixedValue,
    periods: [1],
  }
  if (!stageIntoConfigure(session, 'skeleton', carried)) return
  run.addLog(
    `Skeleton search staged at ${seed.bifurcationParam} = ${seed.fixedValue.toPrecision(4)} — adjust periods and tolerances, then Run.`,
    'success',
  )
  useUiStore
    .getState()
    .toast(`Orbit search staged at ${seed.bifurcationParam} = ${seed.fixedValue.toPrecision(4)} — review, then Run`, 'warn')
}
