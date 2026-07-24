import { useEffect, useMemo, useRef, useState } from 'react'
import { getExportPlot } from '../api/client'
import type { PlotSpec } from '../plot/types'
import {
  buildExportFigure,
  buildServerExportPayload,
  downloadBlob,
  downloadDataUrl,
  downloadText,
  exportFileStem,
  figureToCsv,
  serverRenderEligible,
  type ExportOptions,
  type ExportTheme,
} from '../plot/export-figure'
import { useBranchViewStore } from '../store/branch-view'
import { analysisLabel } from '../store/catalog'
import { usePlotControlsStore } from '../store/plot-controls'
import { useRunStore } from '../store/run'
import { useUiStore } from '../store/ui'
import { DraftInput } from './configure/DraftInput'

let plotlyPromise: Promise<typeof import('plotly.js-dist-min')['default']> | null = null
const loadPlotly = () => {
  plotlyPromise ??= import('plotly.js-dist-min').then((m) => m.default)
  return plotlyPromise
}

interface PlotlyWithToImage {
  toImage: (figure: unknown, opts: Record<string, unknown>) => Promise<string>
}

const SIZE_PRESETS: { key: string; label: string; width: number; height: number }[] = [
  { key: '1280', label: '1280 × 800', width: 1280, height: 800 },
  { key: '1600', label: '1600 × 1000', width: 1600, height: 1000 },
  { key: '1920', label: '1920 × 1200', width: 1920, height: 1200 },
]

function Seg<T extends string | number>({
  value,
  options,
  onChange,
  ariaLabel,
}: {
  value: T
  options: { value: T; label: string }[]
  onChange: (value: T) => void
  ariaLabel: string
}) {
  return (
    <div className="seg" role="group" aria-label={ariaLabel}>
      {options.map((option) => (
        <button
          key={String(option.value)}
          type="button"
          className={value === option.value ? 'on' : undefined}
          aria-pressed={value === option.value}
          onClick={() => onChange(option.value)}
        >
          {option.label}
        </button>
      ))}
    </div>
  )
}

export function ExportModal() {
  const open = useUiStore((s) => s.exportOpen)
  const setOpen = useUiStore((s) => s.setExportOpen)
  const toast = useUiStore((s) => s.toast)
  const session = useRunStore((s) => s.session)
  const addLog = useRunStore((s) => s.addLog)
  const controls = usePlotControlsStore()
  const branchView = useBranchViewStore()

  const [sizeKey, setSizeKey] = useState('1600')
  const [options, setOptions] = useState<ExportOptions>({
    format: 'png',
    width: 1600,
    height: 1000,
    scale: 2,
    theme: 'app',
    transparent: false,
    fontSize: 12,
    showTitle: true,
    title: '',
    serverRender: true,
  })
  const [previewSrc, setPreviewSrc] = useState<string | null>(null)
  const [previewError, setPreviewError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const previewTimer = useRef<ReturnType<typeof setTimeout> | null>(null)

  const patch = (partial: Partial<ExportOptions>) => setOptions((o) => ({ ...o, ...partial }))

  // Seed the title from the session's custom title (View tab Labels) when
  // one is set, else the default system/analysis line, when the modal opens.
  useEffect(() => {
    if (open && session) {
      const overrides = usePlotControlsStore.getState().labelOverrides
      const customTitle = overrides?.sessionId === session.id ? overrides.title : undefined
      setOptions((o) => ({
        ...o,
        title:
          customTitle ??
          (o.title || `${session.systemLabel ?? session.systemKey} — ${analysisLabel(session.analysisType)}`),
      }))
    }
    if (!open) {
      setPreviewSrc(null)
      setPreviewError(null)
    }
  }, [open, session])

  const serverEligible = session ? serverRenderEligible(session, options.format) : false

  // Debounced live preview: the display-LOD on-screen figure rebuilt at the
  // export aspect/theme — full-res export plot is not used for preview.
  useEffect(() => {
    if (!open || !session) return
    if (previewTimer.current) clearTimeout(previewTimer.current)
    previewTimer.current = setTimeout(() => {
      void (async () => {
        try {
          const figure = buildExportFigure(session, controls, branchView, options)
          if (!figure) {
            setPreviewError('This plot kind cannot be exported yet.')
            return
          }
          const Plotly = (await loadPlotly()) as unknown as PlotlyWithToImage
          // Faithful miniature: lay out at the real export dimensions and
          // rasterize at a fractional scale, so fonts/margins preview true.
          const scale = Math.min(1, 880 / options.width)
          const url = await Plotly.toImage(
            {
              data: figure.data,
              layout: { ...figure.layout, width: options.width, height: options.height },
            },
            { format: 'png', width: options.width, height: options.height, scale },
          )
          setPreviewSrc(url)
          setPreviewError(null)
        } catch (error) {
          setPreviewError(error instanceof Error ? error.message : String(error))
        }
      })()
    }, 350)
    return () => {
      if (previewTimer.current) clearTimeout(previewTimer.current)
    }
  }, [open, session, controls, branchView, options])

  const filename = useMemo(
    () => (session ? `${exportFileStem(session)}.${options.format}` : `figure.${options.format}`),
    [session, options.format],
  )

  if (!open || !session) return null

  const useServer = serverEligible && options.serverRender

  const doExport = async () => {
    setBusy(true)
    try {
      if (useServer) {
        addLog('Starting server-side PNG export from the stored session data…')
        const response = await fetch(`/api/runs/${session.id}/export`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(buildServerExportPayload(controls, options, session)),
        })
        const contentType = response.headers.get('Content-Type') ?? ''
        if (contentType.includes('application/json')) {
          const data = (await response.json().catch(() => ({}))) as { error?: string }
          throw new Error(data.error ?? `Export failed with ${response.status}`)
        }
        if (!response.ok) throw new Error(`Export failed with ${response.status}`)
        downloadBlob(filename, await response.blob())
      } else {
        // Ensure the full-resolution export plot is available before exporting.
        addLog('Fetching export plot data from the complete stored result…')
        const rasterWidth = options.format === 'png'
          ? Math.min(options.width * options.scale, 8000)
          : options.width
        const rasterHeight = options.format === 'png'
          ? Math.min(options.height * options.scale, 8000)
          : options.height
        const data = await getExportPlot(
          session.id, options.format, rasterWidth, rasterHeight,
        )
        const resolvedPlot = data.plot as PlotSpec
        const figure = buildExportFigure(session, controls, branchView, options, resolvedPlot)
        if (!figure) throw new Error('This plot kind cannot be exported yet.')
        const Plotly = (await loadPlotly()) as unknown as PlotlyWithToImage
        const url = await Plotly.toImage(
          { data: figure.data, layout: { ...figure.layout, width: options.width, height: options.height } },
          {
            format: options.format,
            width: options.width,
            height: options.height,
            scale: options.format === 'png' ? options.scale : 1,
          },
        )
        downloadDataUrl(filename, url)
      }
      addLog(`Exported ${filename}.`, 'success')
      toast(`Exported ${filename}`)
      setOpen(false)
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('Export failed — see the activity log', 'warn')
    } finally {
      setBusy(false)
    }
  }

  const doCsv = async () => {
    try {
      const data = await getExportPlot(session.id, 'csv', options.width, options.height)
      const resolvedPlot = data.plot as PlotSpec
      const exportSession: import('../api/types').SessionPayload = { ...session, plot: resolvedPlot }
      const figure = buildExportFigure(
        exportSession, controls, branchView, { ...options, format: 'png' }, resolvedPlot,
      )
      if (!figure) return
      downloadText(`${exportFileStem(session)}.csv`, figureToCsv(figure.data))
      addLog('Exported plot data as CSV.', 'success')
      toast('CSV exported')
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      addLog(message, 'error')
      toast('CSV export failed — see the activity log', 'warn')
    }
  }

  return (
    <div className="overlay" onMouseDown={(e) => e.target === e.currentTarget && setOpen(false)}>
      <div className="modal wide" role="dialog" aria-label="Export figure">
        <div className="modal-head">
          <h2>Export figure</h2>
          <button className="icon-btn" onClick={() => setOpen(false)} aria-label="Close">
            ✕
          </button>
        </div>
        <div className="modal-body">
          <div className="export-grid">
            <div className="export-opts">
              <span className="micro">Output</span>
              <div className="field">
                <label>Format</label>
                <Seg
                  ariaLabel="Format"
                  value={options.format}
                  options={[
                    { value: 'png', label: 'PNG' },
                    { value: 'svg', label: 'SVG' },
                  ]}
                  onChange={(format) => patch({ format })}
                />
              </div>
              <div className="field">
                <label htmlFor="expSize">Size</label>
                <select
                  id="expSize"
                  value={sizeKey}
                  onChange={(e) => {
                    const key = e.target.value
                    setSizeKey(key)
                    const preset = SIZE_PRESETS.find((p) => p.key === key)
                    if (preset) patch({ width: preset.width, height: preset.height })
                  }}
                >
                  {SIZE_PRESETS.map((preset) => (
                    <option key={preset.key} value={preset.key}>
                      {preset.label}
                    </option>
                  ))}
                  <option value="custom">Custom…</option>
                </select>
              </div>
              {sizeKey === 'custom' && (
                <div className="field">
                  <label>Width × height</label>
                  <div className="pair">
                    <DraftInput
                      ariaLabel="Export width"
                      formatted={String(options.width)}
                      commit={(raw) => {
                        const value = Number(raw)
                        if (!Number.isInteger(value) || value < 200 || value > 8000) return false
                        patch({ width: value })
                        return true
                      }}
                    />
                    <DraftInput
                      ariaLabel="Export height"
                      formatted={String(options.height)}
                      commit={(raw) => {
                        const value = Number(raw)
                        if (!Number.isInteger(value) || value < 200 || value > 8000) return false
                        patch({ height: value })
                        return true
                      }}
                    />
                  </div>
                </div>
              )}
              {options.format === 'png' && (
                <div className="field">
                  <label>Pixel density</label>
                  <Seg
                    ariaLabel="Pixel density"
                    value={options.scale}
                    options={[
                      { value: 1, label: '1×' },
                      { value: 2, label: '2×' },
                      { value: 3, label: '3×' },
                    ]}
                    onChange={(scale) => patch({ scale })}
                  />
                </div>
              )}

              <span className="micro">Appearance</span>
              <div className="field">
                <label htmlFor="expTheme">Theme</label>
                <select
                  id="expTheme"
                  value={options.theme}
                  onChange={(e) => patch({ theme: e.target.value as ExportTheme })}
                >
                  <option value="app">Match app</option>
                  <option value="light">Light</option>
                  <option value="dark">Dark</option>
                </select>
              </div>
              <div className="field">
                <label htmlFor="expTransparent">Transparent background</label>
                <label className="switch">
                  <input
                    id="expTransparent"
                    type="checkbox"
                    checked={options.transparent}
                    onChange={(e) => patch({ transparent: e.target.checked })}
                  />
                  <span className="track" />
                </label>
              </div>
              <div className="field">
                <label htmlFor="expFont">Base font size</label>
                <DraftInput
                  id="expFont"
                  formatted={String(options.fontSize)}
                  commit={(raw) => {
                    const value = Number(raw)
                    if (!Number.isFinite(value) || value < 6 || value > 32) return false
                    patch({ fontSize: value })
                    return true
                  }}
                />
              </div>
              <div className="field">
                <label htmlFor="expShowTitle">Include title</label>
                <label className="switch">
                  <input
                    id="expShowTitle"
                    type="checkbox"
                    checked={options.showTitle}
                    onChange={(e) => patch({ showTitle: e.target.checked })}
                  />
                  <span className="track" />
                </label>
              </div>
              {options.showTitle && (
                <div className="field wide">
                  <label htmlFor="expTitle">Title</label>
                  <input
                    id="expTitle"
                    value={options.title}
                    onChange={(e) => patch({ title: e.target.value })}
                  />
                </div>
              )}
              {serverEligible && (
                <>
                  <span className="micro">Rendering</span>
                  <div className="field">
                    <label htmlFor="expServer">Render on server (full grid)</label>
                    <label className="switch">
                      <input
                        id="expServer"
                        type="checkbox"
                        checked={options.serverRender}
                        onChange={(e) => patch({ serverRender: e.target.checked })}
                      />
                      <span className="track" />
                    </label>
                  </div>
                </>
              )}
            </div>
            <div className="export-preview-col">
              <div className="preview-box">
                {previewError ? (
                  <span className="preview-note">{previewError}</span>
                ) : previewSrc ? (
                  <img src={previewSrc} alt="Export preview" />
                ) : (
                  <span className="preview-note">Building preview…</span>
                )}
              </div>
              <span className="preview-note num">
                {options.width} × {options.height}
                {options.format === 'png' ? ` @ ${options.scale}×` : ' · vector'}
                {useServer ? ' · server render' : ''}
              </span>
              <span className="preview-note">
                Layers, colors, and visibility match the plot — adjust them in the View and Branches
                tabs. Preview is representative. PNG and CSV use complete stored data; SVG keeps the
                vector safety cap to avoid impractically large files.
              </span>
            </div>
          </div>
        </div>
        <div className="modal-foot">
          <button className="btn ghost" onClick={() => void doCsv()}>
            Data (CSV)
          </button>
          <div className="grow" />
          <button className="btn" onClick={() => setOpen(false)}>
            Cancel
          </button>
          <button className="btn primary" disabled={busy} onClick={() => void doExport()}>
            {busy ? 'Exporting…' : `Export ${options.format.toUpperCase()}`}
          </button>
        </div>
      </div>
    </div>
  )
}
