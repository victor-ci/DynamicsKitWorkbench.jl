import { create } from 'zustand'
import { getRun } from '../api/client'
import type { SessionPayload } from '../api/types'
import {
  buildSliceRunConfig,
  buildSliceSpec,
  extractSlicePeriods,
  fixedValueFromClick,
  mapSliceContext,
  sliceTargetsForSystem,
  type SliceOrientation,
  type SliceTarget,
} from '../plot/slice-utils'
import type { AdaptiveHeatmapPlotSpec, HeatmapPlotSpec, PlotSpec } from '../plot/types'
import { analysisLabel, useCatalogStore } from './catalog'
import { useConfigStore } from './config'
import { usePlotViewStore } from './plot-view'
import { useRunStore } from './run'
import { startAnalysisRun } from './run-action'
import { useUiStore } from './ui'

/** Slice a 2D map into a staged 1D analysis: pick an orientation and a fixed
 * value (click the map or type it), and the drill-down projects the map's
 * context — swept parameter, range, pinned parameters, and the periods read
 * from the sliced grid row/column — into the target analysis's run config. */

interface SliceNav {
  /** Slice-session pointer kept while viewing the source map, so the
   * drill-down can be revisited after going back. */
  forwardId: string | null
  forwardLabel: string
  /** The slice session's derivedFrom provenance, re-stamped after forward
   * navigation (it lives client-side only; server payloads don't carry it). */
  forwardDerivedFrom: Record<string, unknown> | null
}

interface SliceState extends SliceNav {
  orientation: SliceOrientation
  /** Session that owns `fixedValue`; avoids leaking a guide line across maps. */
  fixedSessionId: string | null
  fixedValue: number | null
  target: SliceTarget
  useZoom: boolean
  busyNav: boolean
  set: (patch: Partial<Pick<SliceState, 'orientation' | 'fixedValue' | 'target' | 'useZoom'>>) => void
  setFromClick: (clickX: number, clickY: number) => void
  activeFixedValue: (sessionId: string | null | undefined) => number | null
  clearFixedValue: () => void
  runSlice: (autoRun: boolean) => void
  goBackToMap: () => Promise<void>
  goForwardToSlice: () => Promise<void>
}

function currentMapSession(): SessionPayload | null {
  const session = useRunStore.getState().session
  const spec = session?.plot as PlotSpec | undefined
  if (!session || !spec || typeof spec !== 'object') return null
  if (spec.kind !== 'heatmap' && spec.kind !== 'adaptiveHeatmap') return null
  return session
}

export function sliceGridFromSession(session: SessionPayload) {
  const plot = session.plot as PlotSpec | undefined
  if (plot?.kind === 'adaptiveHeatmap') {
    const adaptive = plot as AdaptiveHeatmapPlotSpec
    const periodsByCode = new Map<number, number>()
    for (const entry of adaptive.raster?.categoryTable ?? []) {
      periodsByCode.set(Number(entry.code), Number(entry.period) || 0)
    }
    const z = (adaptive.raster?.z ?? []).map((row) =>
      (row ?? []).map((code) => (code == null ? 0 : periodsByCode.get(Number(code)) ?? 0)),
    )
    return { x: adaptive.raster?.x ?? [], y: adaptive.raster?.y ?? [], z }
  }
  if (plot?.kind !== 'heatmap') {
    return { x: [], y: [], z: [] }
  }
  const heatmap = session.plot as HeatmapPlotSpec
  return { x: heatmap.x ?? [], y: heatmap.y ?? [], z: (heatmap.z ?? []) as number[][] }
}

async function adoptFetchedSession(sessionId: string, label: string): Promise<boolean> {
  const run = useRunStore.getState()
  try {
    const data = await getRun(sessionId)
    // Sessions fetched for navigation keep their own uiState (incl. derivedFrom).
    const { adoptSession } = await import('./session-actions')
    await adoptSession(data.session, label)
    return true
  } catch (error) {
    run.addLog(error instanceof Error ? error.message : String(error), 'error')
    useUiStore.getState().toast('That session is no longer available on the server', 'warn')
    return false
  }
}

export const useSliceStore = create<SliceState>((set, get) => ({
  orientation: 'sweepA',
  fixedSessionId: null,
  fixedValue: null,
  target: 'brute_force',
  useZoom: false,
  forwardId: null,
  forwardLabel: '',
  forwardDerivedFrom: null,
  busyNav: false,
  set: (patch) =>
    set(() => {
      if (!Object.prototype.hasOwnProperty.call(patch, 'fixedValue')) return patch
      const fixedValue = patch.fixedValue ?? null
      const session = fixedValue === null ? null : currentMapSession()
      return {
        ...patch,
        fixedValue,
        fixedSessionId: session?.id ?? null,
      }
    }),
  setFromClick: (clickX, clickY) => {
    const session = currentMapSession()
    if (!session) return
    set((s) => ({
      fixedValue: fixedValueFromClick(s.orientation, clickX, clickY),
      fixedSessionId: session.id,
    }))
  },
  activeFixedValue: (sessionId) => {
    const state = get()
    return sessionId && state.fixedSessionId === sessionId ? state.fixedValue : null
  },
  clearFixedValue: () => set({ fixedValue: null, fixedSessionId: null }),
  runSlice: (autoRun) => {
    const session = currentMapSession()
    const state = get()
    const fixedValue = session ? get().activeFixedValue(session.id) : null
    if (!session || fixedValue === null) return
    const catalog = useCatalogStore.getState()
    const system = catalog.systems.find((sys) => sys.id === session.systemKey)
    if (!system) return
    if (!sliceTargetsForSystem(system.supportedAnalyses).includes(state.target)) return

    const ctx = mapSliceContext(session.runConfig as Record<string, unknown>)
    const view = usePlotViewStore.getState()
    // "Use current zoom": the swept axis adopts the zoomed window (x for
    // sweepA, y for sweepB — the heatmap's axis orientation).
    const zoomRange =
      state.useZoom && (state.orientation === 'sweepA' ? view.x : view.y)
        ? {
            min: (state.orientation === 'sweepA' ? view.x : view.y)![0],
            max: (state.orientation === 'sweepA' ? view.x : view.y)![1],
          }
        : undefined
    const spec = buildSliceSpec(ctx, state.orientation, fixedValue, zoomRange)
    const periodInfo = extractSlicePeriods(sliceGridFromSession(session), state.orientation, fixedValue, zoomRange)

    // Target defaults = schema defaults + the system's analysisDefaults —
    // the same base the Configure panel initializes from.
    const config = useConfigStore.getState()
    config.initFromSystem(system, catalog.optionSchema)
    const targetDefaults = useConfigStore.getState().runConfig
    const runConfig = buildSliceRunConfig(ctx, spec, targetDefaults, { periodInfo, target: state.target })
    if (session.runConfig?.mapInitialPoint != null) runConfig.initialPoint = session.runConfig.mapInitialPoint

    catalog.selectSystem(system.id)
    catalog.selectAnalysis(state.target)
    config.adoptRunConfig(system, runConfig, catalog.optionSchema)
    config.adoptSystemOptions((session.systemOptions as Record<string, unknown> | undefined) ?? {})

    useRunStore.getState().setPendingDerivedFrom({
      sourceMapSessionId: session.id,
      sourceMapLabel: `${analysisLabel(session.analysisType)} — ${session.systemLabel ?? session.systemKey}`,
      sweptParam: spec.sweptParam,
      fixedParam: spec.fixedParam,
      fixedValue: spec.fixedValue,
      sweptRange: [spec.sweptMin, spec.sweptMax],
      periods: periodInfo.periods,
      maxPeriod: periodInfo.maxPeriod,
      targetAnalysis: state.target,
    })
    useRunStore
      .getState()
      .addLog(
        `Staged ${analysisLabel(state.target)} slice: sweep ${spec.sweptParam} ∈ [${spec.sweptMin.toPrecision(4)}, ${spec.sweptMax.toPrecision(4)}] at ${spec.fixedParam} = ${spec.fixedValue.toPrecision(4)}${periodInfo.periods.length ? ` (periods ${periodInfo.periods.join(', ')})` : ''}.`,
      )
    if (autoRun) {
      startAnalysisRun()
    } else {
      useUiStore
        .getState()
        .toast('Slice staged — tweak the Configure panel, then Run analysis', 'warn')
    }
  },
  goBackToMap: async () => {
    const session = useRunStore.getState().session
    const derived = (session?.uiState as { derivedFrom?: Record<string, unknown> } | undefined)?.derivedFrom
    const mapId = derived?.sourceMapSessionId
    if (!session || typeof mapId !== 'string' || get().busyNav) return
    set({ busyNav: true })
    try {
      const ok = await adoptFetchedSession(mapId, String(derived?.sourceMapLabel ?? '2D map'))
      if (ok) {
        set({
          forwardId: session.id,
          forwardLabel: `${analysisLabel(session.analysisType)} slice`,
          forwardDerivedFrom: derived ?? null,
        })
      }
    } finally {
      set({ busyNav: false })
    }
  },
  goForwardToSlice: async () => {
    const { forwardId, forwardLabel, forwardDerivedFrom, busyNav } = get()
    if (!forwardId || busyNav) return
    set({ busyNav: true })
    try {
      const ok = await adoptFetchedSession(forwardId, forwardLabel)
      if (ok) {
        // Restore the client-side provenance so the back chip survives.
        if (forwardDerivedFrom) {
          const run = useRunStore.getState()
          const current = run.session
          if (current && current.id === forwardId) {
            run.setSession({
              ...current,
              uiState: { ...((current.uiState as Record<string, unknown>) ?? {}), derivedFrom: forwardDerivedFrom },
            })
          }
        }
        set({ forwardId: null, forwardLabel: '', forwardDerivedFrom: null })
      }
    } finally {
      set({ busyNav: false })
    }
  },
}))
