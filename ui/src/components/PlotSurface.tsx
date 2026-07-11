import { useEffect, useRef, useState } from 'react'
import type { SessionPayload } from '../api/types'
import { buildPlotFigure, type PlotThemeColors } from '../plot/build-figure'
import {
  cloudCountNote,
  cloudMarkerSize,
  cloudViewportSample,
  extractCloudSource,
  CLOUD_GREY,
  type CloudLODSource,
} from '../plot/cloud-lod'
import { canOverlayReference } from '../plot/overlay-reference'
import { clickSelection, rangeSelection } from '../plot/selection-utils'
import { useBranchViewStore } from '../store/branch-view'
import { usePlotControlsStore } from '../store/plot-controls'
import { useReferenceStore } from '../store/reference'
import { useRefineStore } from '../store/refine'
import { useRunStore } from '../store/run'

// Plotly is ~1 MB gzipped, so it loads as its own chunk on first use instead
// of inflating the app bundle.
let plotlyPromise: Promise<typeof import('plotly.js-dist-min')['default']> | null = null
const loadPlotly = () => {
  plotlyPromise ??= import('plotly.js-dist-min').then((m) => m.default)
  return plotlyPromise
}

function readThemeColors(el: HTMLElement): PlotThemeColors {
  const styles = getComputedStyle(el)
  return {
    font: styles.getPropertyValue('--ink-2').trim() || '#9aa3ad',
    grid: styles.getPropertyValue('--grid').trim() || '#22272e',
    muted: styles.getPropertyValue('--ink-3').trim() || '#626b76',
  }
}

type AxisRange = [number, number] | null
interface PlotView {
  x: AxisRange
  y: AxisRange
}

interface PlotlyEventHost extends HTMLDivElement {
  on?: (event: string, handler: (payload: unknown) => void) => void
  layout?: {
    xaxis?: { range?: unknown[]; autorange?: boolean }
    yaxis?: { range?: unknown[]; autorange?: boolean }
  }
  _fullLayout?: unknown
}

/** Current axis window in data coordinates; a null axis means autorange. */
function readPlotView(host: PlotlyEventHost): PlotView {
  const axisRange = (axis?: { range?: unknown[]; autorange?: boolean }): AxisRange => {
    if (!axis || axis.autorange || !Array.isArray(axis.range) || axis.range.length !== 2) return null
    const lo = Number(axis.range[0])
    const hi = Number(axis.range[1])
    return Number.isFinite(lo) && Number.isFinite(hi) ? [lo, hi] : null
  }
  return { x: axisRange(host.layout?.xaxis), y: axisRange(host.layout?.yaxis) }
}

export interface PlotMeta {
  /** Descriptive context shown next to the plot title. */
  subtitle: string
  /** Counts/LOD notes shown in the bottom status strip (wireframe home). */
  telemetry: string
}

interface PlotSurfaceProps {
  session: SessionPayload
  onMeta?: (meta: PlotMeta) => void
}

export function PlotSurface({ session, onMeta }: PlotSurfaceProps) {
  const hostRef = useRef<PlotlyEventHost>(null)
  // The meta callback is intentionally NOT an effect dependency: an unstable
  // (inline) callback would re-run the figure effect, whose onMeta call
  // re-renders the parent and mints another callback — an infinite rebuild
  // loop on large plots. The ref always holds the latest callback instead.
  const onMetaRef = useRef(onMeta)
  onMetaRef.current = onMeta
  const handlersAttached = useRef(false)
  const sessionIdRef = useRef<string | null>(null)
  // Viewport-LOD state: the full cloud source, the cloud's trace index in the
  // current figure, the current axis window, and the subtitle base the cloud
  // note is appended to.
  const cloudSourceRef = useRef<CloudLODSource | null>(null)
  const cloudIndexRef = useRef(-1)
  const viewRef = useRef<PlotView>({ x: null, y: null })
  const baseTelemetryRef = useRef('')
  const lodTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const controls = usePlotControlsStore()
  const branchView = useBranchViewStore()
  const referenceSession = useReferenceStore((s) => s.session)
  const refineMode = useRefineStore((s) => s.mode)
  const refineSelection = useRefineStore((s) => s.selection)
  const clickWidth = useRefineStore((s) => s.clickWidth)
  const [engineReady, setEngineReady] = useState(false)
  // Bumped when the effective theme changes so the figure re-renders with the
  // right grid/font colors (the viewer toggle stamps data-theme on <html>).
  const [themeTick, setThemeTick] = useState(0)

  useEffect(() => {
    const bump = () => setThemeTick((t) => t + 1)
    const media = window.matchMedia('(prefers-color-scheme: dark)')
    media.addEventListener('change', bump)
    const observer = new MutationObserver(bump)
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] })
    return () => {
      media.removeEventListener('change', bump)
      observer.disconnect()
    }
  }, [])

  useEffect(() => {
    let cancelled = false
    void (async () => {
      const Plotly = await loadPlotly()
      const host = hostRef.current
      if (cancelled || !host) return
      if (sessionIdRef.current !== session.id) {
        sessionIdRef.current = session.id
        viewRef.current = { x: null, y: null }
      }
      const supportsRefinement = !!session.supportsRefinement
      const referencePlot = referenceSession?.plot as
        | { kind?: string; currentSnapshot?: unknown }
        | undefined
      const referenceSnapshot =
        referenceSession && canOverlayReference(session, referenceSession) && referencePlot?.kind === 'overlay'
          ? (referencePlot.currentSnapshot as import('../plot/types').SnapshotPlotSpec | null)
          : null
      const figure = buildPlotFigure(session, readThemeColors(host), controls, branchView, {
        selection: supportsRefinement ? refineSelection : null,
        selectDrag: supportsRefinement && (refineMode === 'box' || refineMode === 'range'),
        view: viewRef.current,
        cloudTarget: controls.cloudLodTarget,
        referenceSnapshot,
      })
      if (!figure) {
        onMetaRef.current?.({
          subtitle: 'This analysis returned a plot payload the renderer does not recognize yet.',
          telemetry: '',
        })
        return
      }
      cloudSourceRef.current = extractCloudSource(session, controls)
      cloudIndexRef.current = figure.traces.findIndex((t) => t._bruteForceCloud === true)
      baseTelemetryRef.current = figure.telemetry
      const cloudNote =
        figure.cloudInfo && cloudSourceRef.current
          ? cloudCountNote(
              figure.cloudInfo.rendered,
              figure.cloudInfo.windowTotal,
              cloudSourceRef.current.xFull.length,
            )
          : ''
      onMetaRef.current?.({
        subtitle: figure.subtitle,
        telemetry: [figure.telemetry, cloudNote].filter(Boolean).join(' · '),
      })
      await Plotly.react(host, figure.traces, figure.layout, {
        responsive: true,
        displaylogo: false,
        modeBarButtonsToRemove: ['lasso2d', 'autoScale2d'],
      })
      if (cancelled) return
      setEngineReady(true)
      if (!handlersAttached.current && host.on) {
        handlersAttached.current = true
        // Selection staging: read the refine store at event time so mode
        // changes don't need handler reattachment (Plotly keeps handlers on
        // the div across react() calls).
        host.on('plotly_selected', (payload) => {
          const refine = useRefineStore.getState()
          const runSession = useRunStore.getState().session
          if (!runSession?.supportsRefinement) return
          if (refine.mode !== 'box' && refine.mode !== 'range') return
          const event = payload as { range?: { x?: unknown[]; y?: unknown[] } } | undefined
          if (!event?.range?.x) return
          const selection = rangeSelection(event.range.x, refine.mode === 'box' ? event.range.y ?? null : null)
          if (selection) refine.setSelection(selection)
        })
        host.on('plotly_click', (payload) => {
          const refine = useRefineStore.getState()
          const runSession = useRunStore.getState().session
          if (!runSession?.supportsRefinement || refine.mode !== 'click') return
          const event = payload as { points?: { x?: unknown; y?: unknown }[] } | undefined
          const point = event?.points?.[0]
          if (!point) return
          const selection = clickSelection(point.x, point.y, refine.clickWidth)
          if (selection) refine.setSelection(selection)
        })
        // Viewport cloud LOD: on any axis-range change, resample the full
        // cloud inside the new window (debounced) and restyle just the cloud
        // trace — the legacy applyCloudLOD path.
        host.on('plotly_relayout', (payload) => {
          const event = payload as Record<string, unknown> | undefined
          if (!event || !cloudSourceRef.current || cloudIndexRef.current < 0) return
          const touchesAxes =
            'xaxis.range[0]' in event ||
            'yaxis.range[0]' in event ||
            'xaxis.range' in event ||
            'yaxis.range' in event ||
            'xaxis.autorange' in event ||
            'yaxis.autorange' in event
          if (!touchesAxes) return
          if (lodTimerRef.current) clearTimeout(lodTimerRef.current)
          lodTimerRef.current = setTimeout(() => {
            lodTimerRef.current = null
            const gd = hostRef.current
            const source = cloudSourceRef.current
            if (!gd || !source || cloudIndexRef.current < 0) return
            viewRef.current = readPlotView(gd)
            const target = usePlotControlsStore.getState().cloudLodTarget
            const pointSize = usePlotControlsStore.getState().pointSize
            const sample = cloudViewportSample(source, viewRef.current.x, viewRef.current.y, target)
            void loadPlotly().then((P) =>
              P.restyle(
                gd,
                {
                  x: [sample.x],
                  y: [sample.y],
                  customdata: [source.colorByPeriod ? sample.periods : null],
                  'marker.color': [source.colorByPeriod ? sample.color : CLOUD_GREY],
                  'marker.size': cloudMarkerSize(sample.count, pointSize),
                },
                [cloudIndexRef.current],
              ),
            )
            onMetaRef.current?.({
              subtitle: '',
              telemetry: [
                baseTelemetryRef.current,
                cloudCountNote(sample.count, sample.windowTotal, source.xFull.length),
              ]
                .filter(Boolean)
                .join(' · '),
            })
          }, 120)
        })
      }
    })()
    return () => {
      cancelled = true
    }
  }, [session, themeTick, controls, branchView, refineMode, refineSelection, clickWidth, referenceSession])

  // Panel collapse and layout shifts resize the container without a window
  // resize event, so watch the host itself.
  useEffect(() => {
    const host = hostRef.current
    if (!host) return
    const observer = new ResizeObserver(() => {
      void loadPlotly().then((Plotly) => {
        if (hostRef.current && hostRef.current._fullLayout) {
          Plotly.Plots.resize(hostRef.current)
        }
      })
    })
    observer.observe(host)
    return () => observer.disconnect()
  }, [])

  useEffect(
    () => () => {
      if (lodTimerRef.current) clearTimeout(lodTimerRef.current)
      const host = hostRef.current
      if (host) void loadPlotly().then((Plotly) => Plotly.purge(host))
    },
    [],
  )

  return (
    <>
      <div ref={hostRef} className="plot-host" />
      {!engineReady && <div className="plot-loading">Loading plot engine…</div>}
    </>
  )
}
