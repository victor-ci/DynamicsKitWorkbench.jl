import type { SessionPayload } from '../api/types'
import { resolvePhasePortraitSkeletonSeed } from '../plot/derived-analysis-utils'
import { heatmapZoomAssignments } from '../plot/heatmap-utils'
import { analysisLabel, useCatalogStore } from './catalog'
import {
  buildAtlasWindowDrillConfig,
  buildBasinsDrillConfig,
  buildCertifyRunConfig,
  buildLyapunovDrillConfig,
  certifyEligible,
  visibleParamInterval,
} from './cert-helpers'
import { useConfigStore } from './config'
import { usePlotControlsStore } from './plot-controls'
import { usePlotViewStore, type PlotViewState } from './plot-view'
import { useRunStore } from './run'
import { startAnalysisRun } from './run-action'
import { useUiStore } from './ui'

export {
  buildAtlasWindowDrillConfig,
  buildBasinsDrillConfig,
  buildCertifyRunConfig,
  buildLyapunovDrillConfig,
  certifyEligible,
  visibleParamInterval,
}

/** Cross-analysis staging shortcuts (legacy contextual toolbar actions):
 * re-run a heatmap at the zoomed window, promote a continuation run to an
 * atlas, and stage a periodic-orbit (skeleton) search from a phase portrait.
 * All of them re-select the session's system/analysis and stage through the
 * same config-adoption path presets and slices use. */

const HEATMAP_ZOOM_ANALYSES = new Set(['basins', 'bifurcation_map', 'lyapunov_field', 'codim2_curves'])
const DERIVED_PARAM_HALF_SPAN_FRACTION = 0.1
const DERIVED_PARAM_MIN_HALF_SPAN = 0.1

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
  const config = useConfigStore.getState()
  config.adoptRunConfig(system, carried, catalog.optionSchema)
  config.adoptSystemOptions(
    (session.systemOptions as Record<string, unknown> | undefined) ?? {},
  )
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

// ─── Certify this region ────────────────────────────────────────────────────

/**
 * Stage a robust_chaos certificate from the current session.
 * Uses the visible x zoom interval (clamped to stored paramMin/paramMax) when
 * finite, or the stored interval otherwise. Stamps pendingDerivedFrom with
 * certificate provenance so the completed run gets source navigation.
 */
export function certifyThisRegion() {
  const run = useRunStore.getState()
  const session = run.session
  const view = usePlotViewStore.getState()
  const xProperty = usePlotControlsStore.getState().xProperty
  const parameterAxisVisible = xProperty === '' || xProperty === 'param'
  if (!session || !certifyEligible(session, parameterAxisVisible) || run.phase !== 'idle') return

  const interval = visibleParamInterval(session, view, parameterAxisVisible)
  if (!interval) {
    run.addLog('Cannot stage certificate: no finite parameter interval found.', 'error')
    useUiStore.getState().toast('No finite parameter interval to certify', 'warn')
    return
  }

  const carried = buildCertifyRunConfig(session, interval)
  if (!stageIntoConfigure(session, 'robust_chaos', carried)) return

  const [lo, hi] = interval
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const storedMin = typeof rc.paramMin === 'number' ? rc.paramMin : null
  const storedMax = typeof rc.paramMax === 'number' ? rc.paramMax : null
  const isZoomed = storedMin !== null && storedMax !== null && (lo !== storedMin || hi !== storedMax)
  const intervalDesc = isZoomed ? `visible interval [${lo.toFixed(4)}, ${hi.toFixed(4)}]` : `full interval [${lo.toFixed(4)}, ${hi.toFixed(4)}]`

  run.setPendingDerivedFrom({
    kind: 'robust-chaos-certificate',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: session.analysisType,
  })

  run.addLog(
    `Certificate staged for the ${intervalDesc} from ${analysisLabel(session.analysisType)} — review evidence budgets, thresholds, and state-space grid, then Run.`,
    'success',
  )
  useUiStore
    .getState()
    .toast(
      `Certificate staged for the ${intervalDesc} — review thresholds and state-space grid, then Run`,
      'warn',
    )
}

// ─── Derived render-only analyses ────────────────────────────────────────────

/** True when the given session's system supports the target analysis. */
function systemSupports(session: SessionPayload, targetAnalysis: string): boolean {
  const system = useCatalogStore.getState().systems.find((sys) => sys.id === session.systemKey)
  return !!system?.supportedAnalyses?.includes(targetAnalysis)
}

/** "Measure basin reach" is offered on a completed continuation/atlas session
 * whose system supports branch_reachability. */
export function measureBasinReachAvailable(session: SessionPayload | null): boolean {
  if (!session) return false
  if (session.analysisType !== 'continuation' && session.analysisType !== 'atlas') return false
  if (session.plot == null) return false
  return systemSupports(session, 'branch_reachability')
}

/** "Propagate tolerances" is offered on a completed bifurcation_map session
 * whose system supports tolerance_map. */
export function propagateTolerancesAvailable(session: SessionPayload | null): boolean {
  if (!session) return false
  if (session.analysisType !== 'bifurcation_map') return false
  if (session.plot == null) return false
  return systemSupports(session, 'tolerance_map')
}

/** "Certify regions" is offered on completed 2D bifurcation-map sessions
 * whose system supports the two-parameter region certificate. */
export function certifyRegionsAvailable(session: SessionPayload | null): boolean {
  if (!session) return false
  if (session.analysisType !== 'bifurcation_map') return false
  if (session.plot == null) return false
  return systemSupports(session, 'robust_chaos_region')
}

/** "Continue saddle loop" is offered only from a completed collocation branch
 * when the server advertised homoclinic continuation for this system. */
export function continueSaddleLoopAvailable(session: SessionPayload | null): boolean {
  if (!session || session.analysisType !== 'collocation' || session.plot == null) return false
  const plot = session.plot as {
    connectingOrbitSeedAvailable?: boolean
    pointData?: { period?: unknown }
  }
  const periods = plot.pointData?.period
  return plot.connectingOrbitSeedAvailable === true &&
    Array.isArray(periods) &&
    periods.some((value) => typeof value === 'number' && Number.isFinite(value)) &&
    systemSupports(session, 'homoclinic')
}

interface CycleConnectionSource {
  kind: 'cycle-connection-source'
  sourceSessionId: string
  sourceLabel: string
  sourceAnalysisType: 'collocation'
  sourceSystemKey: string
  sourceBifurcationParam: string
}

function pendingCycleConnectionSource(): CycleConnectionSource | null {
  const pending = useRunStore.getState().pendingDerivedFrom as Partial<CycleConnectionSource> | null
  return pending?.kind === 'cycle-connection-source' &&
    typeof pending.sourceSessionId === 'string' &&
    typeof pending.sourceLabel === 'string' &&
    pending.sourceAnalysisType === 'collocation' &&
    typeof pending.sourceSystemKey === 'string' &&
    typeof pending.sourceBifurcationParam === 'string'
    ? pending as CycleConnectionSource
    : null
}

export function markCycleConnectionSourceAvailable(session: SessionPayload | null): boolean {
  return continueSaddleLoopAvailable(session)
}

export function markCycleConnectionSource() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || run.phase !== 'idle' || !markCycleConnectionSourceAvailable(session)) return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const primary = typeof rc.bifurcationParam === 'string' ? rc.bifurcationParam : ''
  if (!primary) {
    run.addLog('Cannot mark a source cycle: the collocation parameter is missing.', 'error')
    useUiStore.getState().toast('A valid collocation parameter is required', 'warn')
    return
  }
  run.setPendingDerivedFrom({
    kind: 'cycle-connection-source',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel('collocation')} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: 'collocation',
    sourceSystemKey: session.systemKey,
    sourceBifurcationParam: primary,
  })
  run.addLog('Cycle-connection source marked. Open the target collocation run, then connect to it.', 'success')
  useUiStore.getState().toast('Source cycle marked — open the target collocation run')
}

export function cycleConnectionTargetAvailable(session: SessionPayload | null): boolean {
  const source = pendingCycleConnectionSource()
  return !!source &&
    !!session &&
    session.id !== source.sourceSessionId &&
    session.systemKey === source.sourceSystemKey &&
    continueSaddleLoopAvailable(session)
}

export function continueCycleConnectionToTarget() {
  const run = useRunStore.getState()
  const session = run.session
  const source = pendingCycleConnectionSource()
  if (!session || !source || run.phase !== 'idle' || !cycleConnectionTargetAvailable(session)) return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const analysisParams = (rc.analysisParams as Record<string, unknown>) ?? {}
  const names = session.paramNames?.length ? session.paramNames : Object.keys(analysisParams)
  const primary = source.sourceBifurcationParam
  if (!names.includes(primary)) {
    run.addLog('Cannot stage a cycle-to-cycle connection: the source parameter is not present on the target system.', 'error')
    useUiStore.getState().toast('Source and target cycles need the same parameter layout', 'warn')
    return
  }
  const secondary = names.find((name) => name !== primary)
  if (!secondary) {
    run.addLog('Cannot stage a cycle-to-cycle connection: the system needs a distinct second parameter.', 'error')
    useUiStore.getState().toast('A second model parameter is required', 'warn')
    return
  }
  const centerValue = Number(analysisParams[secondary])
  if (!Number.isFinite(centerValue)) {
    run.addLog(`Cannot stage a cycle-to-cycle connection: ${secondary} has no finite source value.`, 'error')
    useUiStore.getState().toast(`A finite ${secondary} value is required`, 'warn')
    return
  }
  const halfSpan = Math.max(
    Math.abs(centerValue) * DERIVED_PARAM_HALF_SPAN_FRACTION,
    DERIVED_PARAM_MIN_HALF_SPAN,
  )
  const carried: Record<string, unknown> = {
    ...rc,
    bifurcationParam: primary,
    homoclinicParam: secondary,
    homoclinicMin: centerValue - halfSpan,
    homoclinicMax: centerValue + halfSpan,
    homoclinicConnectionKind: 'cycle_connection',
    homoclinicSourceSessionId: source.sourceSessionId,
    homoclinicTargetSessionId: session.id,
  }
  if (!stageIntoConfigure(session, 'homoclinic', carried)) return
  run.setPendingDerivedFrom({
    kind: 'cycle-connection',
    sourceSessionId: source.sourceSessionId,
    sourceLabel: source.sourceLabel,
    sourceAnalysisType: 'collocation',
    targetSessionId: session.id,
    targetLabel: `${analysisLabel('collocation')} — ${session.systemLabel ?? session.systemKey}`,
    targetAnalysisType: 'collocation',
  })
  run.addLog(`Cycle-to-cycle connection staged in ${secondary}. Review automatic seed settings, then Run.`, 'success')
  useUiStore.getState().toast(`Cycle-to-cycle connection staged in ${secondary} — review seed settings, then Run`, 'warn')
}

/** Stage the two-parameter homoclinic locus from a collocation source. */
export function continueSaddleLoop() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || run.phase !== 'idle' || !continueSaddleLoopAvailable(session)) return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const analysisParams = (rc.analysisParams as Record<string, unknown>) ?? {}
  const primary = typeof rc.bifurcationParam === 'string' ? rc.bifurcationParam : ''
  const names = session.paramNames?.length ? session.paramNames : Object.keys(analysisParams)
  if (!primary || !names.includes(primary)) {
    run.addLog(
      'Cannot stage a homoclinic locus: the source bifurcation parameter is missing or invalid.',
      'error',
    )
    useUiStore.getState().toast('A valid source bifurcation parameter is required', 'warn')
    return
  }
  const secondary = names.find((name) => name !== primary)
  if (!secondary) {
    run.addLog('Cannot stage a homoclinic locus: the system needs a distinct second parameter.', 'error')
    useUiStore.getState().toast('A second model parameter is required', 'warn')
    return
  }
  const centerValue = Number(analysisParams[secondary])
  if (!Number.isFinite(centerValue)) {
    run.addLog(
      `Cannot stage a homoclinic locus: ${secondary} has no finite source value.`,
      'error',
    )
    useUiStore.getState().toast(`A finite ${secondary} value is required`, 'warn')
    return
  }
  const center = centerValue
  const halfSpan = Math.max(
    Math.abs(center) * DERIVED_PARAM_HALF_SPAN_FRACTION,
    DERIVED_PARAM_MIN_HALF_SPAN,
  )
  const carried: Record<string, unknown> = {
    ...rc,
    homoclinicParam: secondary,
    homoclinicMin: center - halfSpan,
    homoclinicMax: center + halfSpan,
    homoclinicSourceSessionId: session.id,
  }
  if (!stageIntoConfigure(session, 'homoclinic', carried)) return
  run.setPendingDerivedFrom({
    kind: 'homoclinic',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel('collocation')} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: 'collocation',
  })
  run.addLog(
    `Connecting-orbit locus staged: longest-period orbit seeds the saddle-loop in ${secondary}. Review projection distances and continuation bounds, then Run.`,
    'success',
  )
  useUiStore
    .getState()
    .toast(`Connecting-orbit locus staged in ${secondary} — review distances and bounds, then Run`, 'warn')
}

/** Stage a branch-reachability (basin reachability) run from a completed
 * continuation/atlas session. Render-only — staged, never
 * auto-run. Reuses the source's swept interval and pins the source session id
 * so the backend can reuse its branch evidence. */
export function measureBasinReach() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || run.phase !== 'idle' || !measureBasinReachAvailable(session)) return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const carried: Record<string, unknown> = {
    analysisParams: rc.analysisParams,
    bifurcationParam: rc.bifurcationParam,
    linkedBifurcationParams: rc.linkedBifurcationParams,
    paramMin: rc.paramMin,
    paramMax: rc.paramMax,
    brSourceSessionId: session.id,
  }
  if (!stageIntoConfigure(session, 'branch_reachability', carried)) return
  run.setPendingDerivedFrom({
    kind: 'branch-reachability',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: session.analysisType,
  })
  run.addLog(
    'Basin reachability staged — review the seed grid and parameter knots, then Run.',
    'success',
  )
  useUiStore.getState().toast('Basin reachability staged — review the seed grid, then Run', 'warn')
}

/** Stage a tolerance regime-map run from a completed bifurcation_map session.
 * Render-only surrogate estimate — staged, never auto-run. */
export function propagateTolerances() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || run.phase !== 'idle' || !propagateTolerancesAvailable(session)) return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const quarterCell = (minValue: unknown, maxValue: unknown, stepsValue: unknown) => {
    const min = Number(minValue)
    const max = Number(maxValue)
    const steps = Number(stepsValue)
    return Number.isFinite(min) && Number.isFinite(max) && Number.isFinite(steps) && steps > 0 && max > min
      ? (max - min) / (4 * steps)
      : 0
  }
  const carried: Record<string, unknown> = {
    analysisParams: rc.analysisParams,
    tmSourceSessionId: session.id,
    tmToleranceAScale: quarterCell(rc.mapAMin, rc.mapAMax, rc.mapASteps),
    tmToleranceBScale: quarterCell(rc.mapBMin, rc.mapBMax, rc.mapBSteps),
  }
  if (!stageIntoConfigure(session, 'tolerance_map', carried)) return
  run.setPendingDerivedFrom({
    kind: 'tolerance-map',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: session.analysisType,
  })
  run.addLog(
    'Tolerance regime map staged — review tolerance kinds/scales and sampling, then Run (finite classified-map surrogate estimate).',
    'success',
  )
  useUiStore.getState().toast('Tolerance regime map staged — review tolerances, then Run', 'warn')
}

/** Stage a two-parameter robust-chaos region certificate from a completed 2D map. */
export function certifyRegions() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || run.phase !== 'idle' || !certifyRegionsAvailable(session)) return
  if (run.pendingDerivedFrom?.kind === 'robust-chaos-region') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const carried: Record<string, unknown> = {
    analysisParams: rc.analysisParams,
    mapAParam: rc.mapAParam,
    mapBParam: rc.mapBParam,
    mapALinkedParams: rc.mapALinkedParams,
    mapBLinkedParams: rc.mapBLinkedParams,
    mapAMin: rc.mapAMin,
    mapAMax: rc.mapAMax,
    mapASteps: rc.mapASteps,
    mapBMin: rc.mapBMin,
    mapBMax: rc.mapBMax,
    mapBSteps: rc.mapBSteps,
    mapMaxPeriod: rc.mapMaxPeriod,
    mapPrecision: rc.mapPrecision,
    mapIterations: rc.mapIterations,
    mapDivergenceBailout: rc.mapDivergenceBailout,
    mapAmplitudeCutoff: rc.mapAmplitudeCutoff,
    mapInitialPoint: rc.mapInitialPoint,
    mapLyapunovIterations: rc.mapLyapunovIterations,
    mapLyapunovTransient: rc.mapLyapunovTransient,
    mapLyapunovPerturbation: rc.mapLyapunovPerturbation,
    mapLyapunovNeutralTolerance: rc.mapLyapunovNeutralTolerance,
    mapSamplingMode: 'adaptive',
    mapAdaptiveTotalBudget: rc.mapAdaptiveTotalBudget,
    mapAdaptiveMaxDepth: rc.mapAdaptiveMaxDepth,
    mapAdaptiveMinConfidence: rc.mapAdaptiveMinConfidence,
    mapAdaptiveConfidenceDelta: rc.mapAdaptiveConfidenceDelta,
    bfSteps: rc.bfSteps,
    bfIterations: rc.bfIterations,
    bfTransient: rc.bfTransient,
    atlasMaxPeriod: rc.atlasMaxPeriod ?? rc.mapMaxPeriod,
    basinsXIndex: rc.basinsXIndex,
    basinsYIndex: rc.basinsYIndex,
    basinsIcTemplate: rc.basinsIcTemplate,
    gridXMin: rc.gridXMin,
    gridXMax: rc.gridXMax,
    gridXSteps: rc.gridXSteps,
    gridYMin: rc.gridYMin,
    gridYMax: rc.gridYMax,
    gridYSteps: rc.gridYSteps,
    basinsMaxPeriod: rc.basinsMaxPeriod ?? rc.mapMaxPeriod,
    basinsPrecision: rc.basinsPrecision ?? rc.mapPrecision,
    rcMinLyapunovPositiveFraction: rc.rcMinLyapunovPositiveFraction,
    rcMinLyapunovResolvedFraction: rc.rcMinLyapunovResolvedFraction,
    rcMinChaoticBasinFraction: rc.rcMinChaoticBasinFraction,
    rcMinBasinResolvedFraction: rc.rcMinBasinResolvedFraction,
    rcrSliceAxis: 'b',
    rcrMaxAtlasSlices: rc.rcrMaxAtlasSlices,
    rcrMaxBasinKnots: rc.rcrMaxBasinKnots,
    rcrMinRegionArea: rc.rcrMinRegionArea,
  }
  const clean = Object.fromEntries(Object.entries(carried).filter(([, value]) => value !== undefined && value !== null))
  if (!stageIntoConfigure(session, 'robust_chaos_region', clean)) return
  run.setPendingDerivedFrom({
    kind: 'robust-chaos-region',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: session.analysisType,
  })
  run.addLog(
    'Robust-chaos region certificate staged — review adaptive budget, evidence thresholds, atlas slices, and basin knots, then Run.',
    'success',
  )
  useUiStore.getState().toast('Region certificate staged — review budgets and thresholds, then Run', 'warn')
}

/** Provenance for the two derived render-only analyses (source back-nav). */
export interface DerivedProvenance {
  kind: 'branch-reachability' | 'tolerance-map' | 'homoclinic' | 'adaptive-map-refinement' | 'robust-chaos-region'
  sourceSessionId: string
  sourceLabel: string
  sourceAnalysisType: string
}

const DERIVED_PROVENANCE_KINDS = new Set([
  'branch-reachability',
  'tolerance-map',
  'homoclinic',
  'adaptive-map-refinement',
  'robust-chaos-region',
])

/** Extract derived provenance from a session's uiState.derivedFrom if present. */
export function derivedProvenance(uiState: unknown): DerivedProvenance | null {
  const df = (uiState as { derivedFrom?: unknown } | undefined)?.derivedFrom
  if (!df || typeof df !== 'object') return null
  const d = df as Record<string, unknown>
  if (typeof d.kind !== 'string' || !DERIVED_PROVENANCE_KINDS.has(d.kind)) return null
  if (typeof d.sourceSessionId !== 'string' || typeof d.sourceLabel !== 'string') return null
  return {
    kind: d.kind as DerivedProvenance['kind'],
    sourceSessionId: d.sourceSessionId,
    sourceLabel: d.sourceLabel,
    sourceAnalysisType: typeof d.sourceAnalysisType === 'string' ? d.sourceAnalysisType : 'unknown',
  }
}

/** Navigate back to a derived analysis's source session (fetched from server). */
export async function goBackToDerivedSource(provenance: DerivedProvenance): Promise<void> {
  const run = useRunStore.getState()
  try {
    const { getRun } = await import('../api/client')
    const data = await getRun(provenance.sourceSessionId)
    const { adoptSession } = await import('./session-actions')
    adoptSession(data.session, provenance.sourceLabel)
  } catch (error) {
    const detail = error instanceof Error ? error.message : String(error)
    run.addLog(`Could not return to ${provenance.sourceLabel}: ${detail}`, 'error')
    useUiStore.getState().toast(`Could not return to the source session: ${detail}`, 'warn')
  }
}

/** Stage a lyapunov_diagram run over the certificate interval. */
export function stageLyapunovFromCert() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || session.analysisType !== 'robust_chaos') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const carried = buildLyapunovDrillConfig(rc)
  if (!stageIntoConfigure(session, 'lyapunov_diagram', carried)) return
  run.setPendingDerivedFrom({
    kind: 'cert-drill-lyapunov',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel('robust_chaos')} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: 'robust_chaos',
  })
  run.addLog('Lyapunov sweep staged from certificate — review settings, then Run.', 'success')
  useUiStore.getState().toast('Lyapunov sweep staged from certificate — review, then Run', 'warn')
}

/** Stage a basins run at the certificate's representative basin parameter. */
export function stageBasinsFromCert() {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || session.analysisType !== 'robust_chaos') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const certPlot = (session.plot as { certificate?: Record<string, unknown> } | undefined)?.certificate
  const basinParam = typeof certPlot?.basinParam === 'number' ? certPlot.basinParam
    : (typeof rc.paramMin === 'number' && typeof rc.paramMax === 'number'
      ? (rc.paramMin + rc.paramMax) / 2
      : undefined)
  const carried = buildBasinsDrillConfig(rc, basinParam)
  if (!stageIntoConfigure(session, 'basins', carried)) return
  run.setPendingDerivedFrom({
    kind: 'cert-drill-basins',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel('robust_chaos')} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: 'robust_chaos',
  })
  const paramDesc = basinParam !== undefined ? ` at p = ${basinParam.toFixed(4)}` : ''
  run.addLog(`Basin map staged from certificate${paramDesc} — review grid, then Run.`, 'success')
  useUiStore.getState().toast(`Basin map staged${paramDesc} — review grid, then Run`, 'warn')
}

/** Stage an atlas run narrowed to a stable-window evidence interval and period. */
export function stageAtlasFromWindow(opts: {
  paramMin: number
  paramMax: number
  period: number
}) {
  const run = useRunStore.getState()
  const session = run.session
  if (!session || session.analysisType !== 'robust_chaos') return
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const carried = buildAtlasWindowDrillConfig(rc, opts)
  if (!stageIntoConfigure(session, 'atlas', carried)) return
  run.setPendingDerivedFrom({
    kind: 'cert-drill-atlas-window',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel('robust_chaos')} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: 'robust_chaos',
  })
  run.addLog(
    `Atlas staged for stable window [${Number(carried.paramMin).toFixed(5)}, ${Number(carried.paramMax).toFixed(5)}] period ${opts.period} — review, then Run.`,
    'success',
  )
  useUiStore
    .getState()
    .toast(
      `Atlas staged for window [${Number(carried.paramMin).toFixed(4)}, ${Number(carried.paramMax).toFixed(4)}] p${opts.period} — review, then Run`,
      'warn',
    )
}


// ─── Refine visible region (adaptive) ────────────────────────────────────────

/** Available on a completed bifurcation_map session (uniform or adaptive) when
 * the view has finite, ordered ranges that form a proper sub-range of the stored
 * map bounds on BOTH axes. Reversed axes and ranges entirely outside map bounds
 * both return false. */
export function refineVisibleRegionAvailable(
  session: SessionPayload | null,
  view: Pick<PlotViewState, 'x' | 'y'>,
): boolean {
  if (!session || session.analysisType !== 'bifurcation_map') return false
  if (!view.x || !view.y) return false
  const [vx0, vx1] = view.x
  const [vy0, vy1] = view.y
  if (!isFinite(vx0) || !isFinite(vx1) || vx0 >= vx1) return false
  if (!isFinite(vy0) || !isFinite(vy1) || vy0 >= vy1) return false
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const aMin = typeof rc.mapAMin === 'number' ? rc.mapAMin : null
  const aMax = typeof rc.mapAMax === 'number' ? rc.mapAMax : null
  const bMin = typeof rc.mapBMin === 'number' ? rc.mapBMin : null
  const bMax = typeof rc.mapBMax === 'number' ? rc.mapBMax : null
  if (aMin === null || aMax === null || bMin === null || bMax === null) return false
  if (!isFinite(aMin) || !isFinite(aMax) || !isFinite(bMin) || !isFinite(bMax)) return false
  const cx0 = Math.max(vx0, aMin)
  const cx1 = Math.min(vx1, aMax)
  const cy0 = Math.max(vy0, bMin)
  const cy1 = Math.min(vy1, bMax)
  if (cx0 >= cx1 || cy0 >= cy1) return false
  const xZoomed = cx0 > aMin + 1e-12 || cx1 < aMax - 1e-12
  const yZoomed = cy0 > bMin + 1e-12 || cy1 < bMax - 1e-12
  return xZoomed && yZoomed
}

export function refineVisibleRegionAdaptive() {
  const run = useRunStore.getState()
  const session = run.session
  const view = usePlotViewStore.getState()
  if (!session || run.phase !== 'idle' || !refineVisibleRegionAvailable(session, view)) return
  if (!view.x || !view.y) return

  const [vx0, vx1] = view.x
  const [vy0, vy1] = view.y
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const aMin = typeof rc.mapAMin === 'number' ? rc.mapAMin : vx0
  const aMax = typeof rc.mapAMax === 'number' ? rc.mapAMax : vx1
  const bMin = typeof rc.mapBMin === 'number' ? rc.mapBMin : vy0
  const bMax = typeof rc.mapBMax === 'number' ? rc.mapBMax : vy1

  const finalX0 = Math.max(vx0, aMin)
  const finalX1 = Math.min(vx1, aMax)
  const finalY0 = Math.max(vy0, bMin)
  const finalY1 = Math.min(vy1, bMax)

  const aSteps = typeof rc.mapASteps === 'number' ? rc.mapASteps : 20
  const bSteps = typeof rc.mapBSteps === 'number' ? rc.mapBSteps : 20
  const coarseCount = (aSteps + 1) * (bSteps + 1)
  const budget = Math.max(coarseCount, Math.min(Math.max(4 * coarseCount, 1024), 25000))

  const carried: Record<string, unknown> = {
    ...rc,
    mapAMin: finalX0,
    mapAMax: finalX1,
    mapBMin: finalY0,
    mapBMax: finalY1,
    mapSamplingMode: 'adaptive',
    mapAdaptiveTotalBudget: budget,
    mapSeedMode: 'fixed',
  }

  if (!stageIntoConfigure(session, 'bifurcation_map', carried)) return

  run.setPendingDerivedFrom({
    kind: 'adaptive-map-refinement',
    sourceSessionId: session.id,
    sourceLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
    sourceAnalysisType: session.analysisType,
  })
  usePlotViewStore.getState().reset()
  run.addLog(
    `Adaptive refinement staged for A ∈ [${finalX0.toPrecision(5)}, ${finalX1.toPrecision(5)}], ` +
      `B ∈ [${finalY0.toPrecision(5)}, ${finalY1.toPrecision(5)}], budget ${budget} — review, then Run.`,
    'success',
  )
  useUiStore
    .getState()
    .toast(`Adaptive refinement staged — review budget and grid, then Run`, 'warn')
}
