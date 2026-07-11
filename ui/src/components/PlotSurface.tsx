import { useEffect, useRef, useState } from 'react'
import type { SessionPayload } from '../api/types'
import { buildPlotFigure, type PlotThemeColors } from '../plot/build-figure'
import { clickSelection, rangeSelection } from '../plot/selection-utils'
import { useBranchViewStore } from '../store/branch-view'
import { usePlotControlsStore } from '../store/plot-controls'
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

interface PlotlyEventHost extends HTMLDivElement {
  on?: (event: string, handler: (payload: unknown) => void) => void
  _fullLayout?: unknown
}

interface PlotSurfaceProps {
  session: SessionPayload
  onSubtitle?: (subtitle: string) => void
}

export function PlotSurface({ session, onSubtitle }: PlotSurfaceProps) {
  const hostRef = useRef<PlotlyEventHost>(null)
  const handlersAttached = useRef(false)
  const controls = usePlotControlsStore()
  const branchView = useBranchViewStore()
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
      const supportsRefinement = !!session.supportsRefinement
      const figure = buildPlotFigure(session, readThemeColors(host), controls, branchView, {
        selection: supportsRefinement ? refineSelection : null,
        selectDrag: supportsRefinement && (refineMode === 'box' || refineMode === 'range'),
      })
      if (!figure) {
        onSubtitle?.('This analysis returned a plot payload the renderer does not recognize yet.')
        return
      }
      onSubtitle?.(figure.subtitle)
      await Plotly.react(host, figure.traces, figure.layout, {
        responsive: true,
        displaylogo: false,
        modeBarButtonsToRemove: ['lasso2d', 'autoScale2d'],
      })
      if (cancelled) return
      setEngineReady(true)
      // Selection staging: read the refine store at event time so mode
      // changes don't need handler reattachment (Plotly keeps handlers on
      // the div across react() calls).
      if (!handlersAttached.current && host.on) {
        handlersAttached.current = true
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
      }
    })()
    return () => {
      cancelled = true
    }
  }, [session, themeTick, onSubtitle, controls, branchView, refineMode, refineSelection, clickWidth])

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
