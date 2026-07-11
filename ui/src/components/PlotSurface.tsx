import { useEffect, useRef, useState } from 'react'
import type { SessionPayload } from '../api/types'
import { buildPlotFigure, type PlotThemeColors } from '../plot/build-figure'
import { useBranchViewStore } from '../store/branch-view'
import { usePlotControlsStore } from '../store/plot-controls'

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

interface PlotSurfaceProps {
  session: SessionPayload
  onSubtitle?: (subtitle: string) => void
}

export function PlotSurface({ session, onSubtitle }: PlotSurfaceProps) {
  const hostRef = useRef<HTMLDivElement>(null)
  const controls = usePlotControlsStore()
  const branchView = useBranchViewStore()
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
      const figure = buildPlotFigure(session, readThemeColors(host), controls, branchView)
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
      if (!cancelled) setEngineReady(true)
    })()
    return () => {
      cancelled = true
    }
  }, [session, themeTick, onSubtitle, controls, branchView])

  // Panel collapse and layout shifts resize the container without a window
  // resize event, so watch the host itself.
  useEffect(() => {
    const host = hostRef.current
    if (!host) return
    const observer = new ResizeObserver(() => {
      void loadPlotly().then((Plotly) => {
        if (hostRef.current && (hostRef.current as unknown as { _fullLayout?: unknown })._fullLayout) {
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
