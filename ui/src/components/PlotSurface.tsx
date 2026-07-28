import { useEffect, useMemo, useRef, useState } from 'react'
import { getRun, getRunCloud, getRunEnrichmentStatus } from '../api/client'
import type { CloudSamplePayload, SessionPayload } from '../api/types'
import { buildPlotFigure, type PlotThemeColors } from '../plot/build-figure'
import {
  cloudCountNote,
  cloudMarkerSize,
  cloudViewportSample,
  extractCloudSource,
  applyRemoteCloudSample,
  remoteCloudRequest,
  CLOUD_GREY,
  type CloudLODSource,
} from '../plot/cloud-lod'
import { canOverlayReference } from '../plot/overlay-reference'
import { nearestSamePeriodAnchor, type PeriodLabelCandidate } from '../plot/period-label-utils'
import { clickSelection, adoptPlotlySelection } from '../plot/selection-utils'
import { useBranchViewStore } from '../store/branch-view'
import { usePlotControlsStore } from '../store/plot-controls'
import { analysisCapabilities } from '../store/catalog'
import { usePlotViewStore } from '../store/plot-view'
import { useReferenceStore } from '../store/reference'
import { useSliceStore } from '../store/slice'
import { useRefineStore } from '../store/refine'
import { preserveClientDerivedFrom, useRunStore } from '../store/run'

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
    accent: styles.getPropertyValue('--accent').trim() || undefined,
    critical: styles.getPropertyValue('--crit').trim() || undefined,
    surface: styles.getPropertyValue('--surface-2').trim() || undefined,
    border: styles.getPropertyValue('--border-strong').trim() || undefined,
  }
}

interface PlotlyEventHost extends HTMLDivElement {
  on?: (event: string, handler: (payload: unknown) => void) => void
  layout?: {
    xaxis?: { range?: unknown[]; autorange?: boolean }
    yaxis?: { range?: unknown[]; autorange?: boolean }
  }
  data?: unknown[]
  _fullLayout?: unknown
}

/** Current axis window in data coordinates; a null axis means autorange. */
function readPlotView(host: PlotlyEventHost): { x: [number, number] | null; y: [number, number] | null } {
  const axisRange = (axis?: { range?: unknown[]; autorange?: boolean }): [number, number] | null => {
    if (!axis || axis.autorange || !Array.isArray(axis.range) || axis.range.length !== 2) return null
    const lo = Number(axis.range[0])
    const hi = Number(axis.range[1])
    return Number.isFinite(lo) && Number.isFinite(hi) ? [lo, hi] : null
  }
  return { x: axisRange(host.layout?.xaxis), y: axisRange(host.layout?.yaxis) }
}

/** Remove Plotly's native selection state; the refine store owns the visible selection. */
async function clearNativePlotlySelection(host: PlotlyEventHost) {
  try {
    const Plotly = await loadPlotly()
    if (host.data?.length) {
      await Plotly.restyle(host, { selectedpoints: null })
    }
    await Plotly.relayout(host, { selections: [] })
  } catch {
    /* best-effort: a purged/unmounted host is not an error here */
  }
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
  const baseTelemetryRef = useRef('')
  const lodTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  // Period-label drag support: the rendered annotations (for index → period
  // key lookup) and the per-period point sets dragged anchors snap against.
  const labelAnnotationsRef = useRef<Record<string, unknown>[]>([])
  const labelCandidatesRef = useRef<PeriodLabelCandidate[]>([])
  const controls = usePlotControlsStore()
  const branchView = useBranchViewStore()
  const referenceSession = useReferenceStore((s) => s.session)
  const sliceOrientation = useSliceStore((s) => s.orientation)
  const sliceFixedValue = useSliceStore((s) =>
    s.fixedSessionId === session.id ? s.fixedValue : null,
  )
  const refineMode = useRefineStore((s) => s.mode)
  const refineSelection = useRefineStore((s) => s.selection)
  const clickWidth = useRefineStore((s) => s.clickWidth)
  const [engineReady, setEngineReady] = useState(false)
  const [remoteCloudState, setRemoteCloudState] = useState<{
    sessionId: string
    cloud: CloudSamplePayload
  } | null>(null)
  const [remoteCloudLoading, setRemoteCloudLoading] = useState(false)
  const viewX = usePlotViewStore((state) => state.x)
  const viewY = usePlotViewStore((state) => state.y)
  const cloudRequest = useMemo(
    () => remoteCloudRequest(session, controls),
    [session, controls.xProperty, controls.yProperty],
  )
  const remoteCloud = remoteCloudState?.sessionId === session.id
    ? remoteCloudState.cloud
    : null
  const displaySession = useMemo(
    () => applyRemoteCloudSample(session, remoteCloud, cloudRequest),
    [session, remoteCloud, cloudRequest],
  )
  // Bumped when the effective theme changes so the figure re-renders with the
  // right grid/font colors (the viewer toggle stamps data-theme on <html>).
  const [themeTick, setThemeTick] = useState(0)
  const enrichmentStatus = session.enrichment?.status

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
    if (enrichmentStatus !== 'pending' && enrichmentStatus !== 'running') return
    let current = true
    let polling = false
    const poll = async () => {
      if (polling) return
      polling = true
      try {
        const { enrichment } = await getRunEnrichmentStatus(session.id)
        if (!current) return
        if (enrichment.status === 'complete' || enrichment.status === 'partial') {
          const response = await getRun(session.id)
          const currentSession = useRunStore.getState().session
          if (!current || currentSession?.id !== session.id) return
          useRunStore.getState().setSession(preserveClientDerivedFrom(response.session, currentSession))
          useRunStore.getState().addLog(
            enrichment.status === 'complete'
              ? 'Atlas branch diagnostics and special points are ready.'
              : 'Atlas enrichment completed with partial diagnostics.',
            enrichment.status === 'complete' ? 'success' : 'muted',
          )
        } else if (enrichment.status === 'failed') {
          const store = useRunStore.getState()
          const currentSession = store.session
          if (currentSession?.id !== session.id) return
          store.setSession({ ...currentSession, enrichment })
          store.addLog(
            enrichment.error ?? 'Atlas enrichment failed.',
            'error',
          )
        }
      } catch {
        /* transient status failures retry while this session remains active */
      } finally {
        polling = false
      }
    }
    const timer = setInterval(() => void poll(), 2_000)
    void poll()
    return () => {
      current = false
      clearInterval(timer)
    }
  }, [session.id, enrichmentStatus])

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return
      const target = event.target as HTMLElement | null
      if (
        target?.closest?.('input, textarea, select, [contenteditable="true"]')
      ) {
        return
      }
      const runSession = useRunStore.getState().session
      if (!runSession || runSession.id !== session.id) return
      if (!analysisCapabilities(runSession.analysisType)?.supportsSlice) return
      const slice = useSliceStore.getState()
      if (slice.fixedSessionId !== runSession.id || slice.fixedValue === null) return
      slice.clearFixedValue()
      event.preventDefault()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [session.id])

  useEffect(() => {
    if (!cloudRequest) {
      setRemoteCloudState(null)
      setRemoteCloudLoading(false)
      return
    }
    setRemoteCloudState((existing) =>
      existing?.sessionId === session.id &&
      existing.cloud.revision === cloudRequest.revision &&
      existing.cloud.xProperty === cloudRequest.x &&
      existing.cloud.yProperty === cloudRequest.y
        ? existing
        : null,
    )
    const controller = new AbortController()
    let current = true
    setRemoteCloudLoading(true)
    void getRunCloud(
      session.id,
      {
        x: cloudRequest.x,
        y: cloudRequest.y,
        target: controls.cloudLodTarget,
        viewX,
        viewY,
      },
      controller.signal,
    )
      .then(({ cloud }) => {
        if (!current || cloud.revision !== cloudRequest.revision) return
        setRemoteCloudState({ sessionId: session.id, cloud })
      })
      .catch((error) => {
        if (!current || (error instanceof DOMException && error.name === 'AbortError')) return
        setRemoteCloudState(null)
      })
      .finally(() => {
        if (current) setRemoteCloudLoading(false)
      })
    return () => {
      current = false
      controller.abort()
    }
  }, [
    session.id,
    cloudRequest,
    controls.cloudLodTarget,
    viewX,
    viewY,
  ])

  useEffect(() => {
    let cancelled = false
    void (async () => {
      const Plotly = await loadPlotly()
      const host = hostRef.current
      if (cancelled || !host) return
      if (sessionIdRef.current !== session.id) {
        sessionIdRef.current = session.id
        usePlotViewStore.getState().reset()
      }
      const supportsRefinement = !!session.supportsRefinement
      const referencePlot = referenceSession?.plot as
        | { kind?: string; currentSnapshot?: unknown }
        | undefined
      const referenceSnapshot =
        referenceSession && canOverlayReference(session, referenceSession) && referencePlot?.kind === 'overlay'
          ? (referencePlot.currentSnapshot as import('../plot/types').SnapshotPlotSpec | null)
          : null
      const supportsSlice = !!analysisCapabilities(session.analysisType)?.supportsSlice
      const figure = buildPlotFigure(displaySession, readThemeColors(host), controls, branchView, {
        selection: supportsRefinement ? refineSelection : null,
        selectDrag: supportsRefinement && (refineMode === 'box' || refineMode === 'range'),
        view: { x: usePlotViewStore.getState().x, y: usePlotViewStore.getState().y },
        cloudTarget: controls.cloudLodTarget,
        referenceSnapshot,
        sliceLine:
          supportsSlice && sliceFixedValue !== null
            ? { orientation: sliceOrientation, value: sliceFixedValue }
            : null,
      })
      if (!figure) {
        onMetaRef.current?.({
          subtitle: 'This analysis returned a plot payload the renderer does not recognize yet.',
          telemetry: '',
        })
        return
      }
      cloudSourceRef.current = extractCloudSource(displaySession, controls)
      cloudIndexRef.current = figure.traces.findIndex((t) => t._bruteForceCloud === true)
      baseTelemetryRef.current = figure.telemetry
      labelAnnotationsRef.current = Array.isArray(figure.layout.annotations)
        ? (figure.layout.annotations as Record<string, unknown>[])
        : []
      labelCandidatesRef.current = figure.periodLabelCandidates ?? []
      const cloudNote =
        figure.cloudInfo && cloudSourceRef.current
          ? cloudCountNote(
              figure.cloudInfo.rendered,
              figure.cloudInfo.windowTotal,
              cloudSourceRef.current.totalCount ?? cloudSourceRef.current.xFull.length,
            )
          : ''
      onMetaRef.current?.({
        subtitle: figure.subtitle,
        telemetry: [
          figure.telemetry,
          cloudNote,
          remoteCloudLoading
            ? remoteCloud
              ? 'updating cloud detail'
              : 'loading cloud detail'
            : '',
          enrichmentStatus === 'pending' || enrichmentStatus === 'running'
            ? 'enriching branch diagnostics'
            : '',
        ].filter(Boolean).join(' · '),
      })
      const hasPeriodLabels = labelAnnotationsRef.current.some((a) => '_periodLabelKey' in a)
      await Plotly.react(host, figure.traces, figure.layout, {
        responsive: true,
        displaylogo: false,
        modeBarButtonsToRemove: ['lasso2d', 'autoScale2d'],
        // Period labels: the text (tail) drags freely and is editable in
        // place; the anchor drags too, but the relayout handler snaps it to
        // a same-period branch point. Axis titles are click-to-edit on every
        // plot; the relayout handler persists them as session-keyed overrides.
        edits: {
          annotationTail: hasPeriodLabels,
          annotationPosition: hasPeriodLabels,
          annotationText: hasPeriodLabels,
          axisTitleText: true,
        },
      })
      if (cancelled) return
      // Keep the store-backed shape as the single visible selection.
      await clearNativePlotlySelection(host)
      if (cancelled) return
      setEngineReady(true)
      if (!handlersAttached.current && host.on) {
        handlersAttached.current = true
        // Read the current mode at event time because Plotly preserves handlers across renders.
        host.on('plotly_selected', (payload) => {
          const refine = useRefineStore.getState()
          const runSession = useRunStore.getState().session
          if (!runSession?.supportsRefinement) return
          // Choosing Plotly's box-select tool is refinement intent even when Zoom or Click was armed.
          const selection = adoptPlotlySelection(payload as { range?: { x?: unknown[]; y?: unknown[] } }, refine.mode === 'range')
          if (!selection) return
          refine.setSelection(selection)
          if (refine.mode !== 'box' && refine.mode !== 'range') refine.set({ mode: 'box' })
        })
        host.on('plotly_click', (payload) => {
          const event = payload as { points?: { x?: unknown; y?: unknown }[] } | undefined
          const point = event?.points?.[0]
          if (!point) return
          const runSession = useRunStore.getState().session
          // 2D maps: a click stages the slice's fixed value.
          if (runSession && analysisCapabilities(runSession.analysisType)?.supportsSlice) {
            const x = Number(point.x)
            const y = Number(point.y)
            if (Number.isFinite(x) && Number.isFinite(y)) {
              useSliceStore.getState().setFromClick(x, y)
            }
            return
          }
          const refine = useRefineStore.getState()
          if (!runSession?.supportsRefinement || refine.mode !== 'click') return
          const selection = clickSelection(point.x, point.y, refine.clickWidth)
          if (selection) refine.setSelection(selection)
        })
        // Viewport cloud LOD: on any axis-range change, resample the full
        // cloud inside the new window (debounced) and restyle just the cloud
        // trace — the legacy applyCloudLOD path.
        host.on('plotly_relayout', (payload) => {
          const event = payload as Record<string, unknown> | undefined
          if (!event) return
          // In-place axis-title edits persist as session-keyed overrides
          // (the 2D axes and the 3D scene axes map to the same fields).
          const AXIS_TITLE_KEYS: Record<string, 'xTitle' | 'yTitle' | 'zTitle' | 'x2Title' | 'y2Title'> = {
            'xaxis.title.text': 'xTitle',
            'yaxis.title.text': 'yTitle',
            'xaxis2.title.text': 'x2Title',
            'yaxis2.title.text': 'y2Title',
            'scene.xaxis.title.text': 'xTitle',
            'scene.yaxis.title.text': 'yTitle',
            'scene.zaxis.title.text': 'zTitle',
          }
          let axisTitleEdited = false
          for (const [key, field] of Object.entries(AXIS_TITLE_KEYS)) {
            if (!(key in event)) continue
            const sessionId = useRunStore.getState().session?.id
            if (!sessionId) continue
            usePlotControlsStore.getState().setLabelOverride(sessionId, { [field]: String(event[key] ?? '') })
            axisTitleEdited = true
          }
          if (axisTitleEdited) return
          // Period-label edits: tail moves persist as offsets; anchor moves
          // snap to the nearest point of a branch with the label's period;
          // in-place text edits persist per label (empty restores "P{n}").
          const annotationUpdates = new Map<number, Record<string, number | string>>()
          for (const [key, value] of Object.entries(event)) {
            const match = /^annotations\[(\d+)\]\.(ax|ay|x|y|text)$/.exec(key)
            if (!match) continue
            const index = Number(match[1])
            if (match[2] === 'text') {
              annotationUpdates.set(index, { ...annotationUpdates.get(index), text: String(value ?? '') })
              continue
            }
            const numeric = Number(value)
            if (!Number.isFinite(numeric)) continue
            annotationUpdates.set(index, { ...annotationUpdates.get(index), [match[2]]: numeric })
          }
          if (annotationUpdates.size) {
            const controlsStore = usePlotControlsStore.getState()
            for (const [index, update] of annotationUpdates) {
              const annotation = labelAnnotationsRef.current[index]
              const periodKey = annotation && String(annotation._periodLabelKey ?? '')
              if (!periodKey) continue
              // Extra labels carry keys like "2#3"; the period is the prefix.
              const period = Number(periodKey.split('#')[0])
              if (typeof update.text === 'string') {
                controlsStore.setPeriodLabelText(periodKey, update.text)
              }
              if (typeof update.ax === 'number' || typeof update.ay === 'number') {
                controlsStore.setPeriodLabelOffset(periodKey, {
                  ax: typeof update.ax === 'number' ? update.ax : undefined,
                  ay: typeof update.ay === 'number' ? update.ay : undefined,
                })
              }
              if (typeof update.x === 'number' || typeof update.y === 'number') {
                const target = {
                  x: typeof update.x === 'number' ? update.x : Number(annotation.x),
                  y: typeof update.y === 'number' ? update.y : Number(annotation.y),
                }
                const snapped = nearestSamePeriodAnchor(labelCandidatesRef.current, period, target)
                if (snapped) controlsStore.setPeriodLabelAnchor(periodKey, snapped)
              }
            }
            return
          }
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
            if (!gd) return
            // Every plot kind reports its window (slice staging reads it);
            // the remainder is cloud-LOD-specific.
            usePlotViewStore.getState().setView(readPlotView(gd))
            const source = cloudSourceRef.current
            if (!source || cloudIndexRef.current < 0) return
            if (source.remote) return
            const target = usePlotControlsStore.getState().cloudLodTarget
            const pointSize = usePlotControlsStore.getState().pointSize
            const view = usePlotViewStore.getState()
            const sample = cloudViewportSample(source, view.x, view.y, target)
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
                cloudCountNote(sample.count, sample.windowTotal, source.totalCount ?? source.xFull.length),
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
  }, [displaySession, themeTick, controls, branchView, refineMode, refineSelection, clickWidth, referenceSession, sliceOrientation, sliceFixedValue, remoteCloudLoading, remoteCloud, enrichmentStatus])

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
