/** Figure export. The model is WYSIWYG: layers, colors, properties, and
 * visibility come from the current View-tab/Branches state, and this module
 * only layers on output concerns — format, size, theme, background, base
 * font size, and an optional title. Heatmap PNGs can render server-side from
 * the stored full-resolution grid; everything else rasterizes in the browser
 * from the full export plot fetched from the server. */
import type { SessionPayload } from '../api/types'
import type { BranchViewState } from '../store/branch-view'
import type { PlotControlsState } from '../store/plot-controls'
import { buildPlotFigure, PLOT_FONT_FAMILY, type PlotThemeColors } from './build-figure'
import type { PlotSpec } from './types'

export type ExportTheme = 'app' | 'light' | 'dark'

export interface ExportOptions {
  format: 'png' | 'svg'
  width: number
  height: number
  scale: number
  theme: ExportTheme
  transparent: boolean
  fontSize: number
  showTitle: boolean
  title: string
  /** Heatmap PNGs: render server-side from the stored full-resolution grid. */
  serverRender: boolean
}

/** Vector output remains bounded so very dense clouds do not create unusable SVG files. */
export const SVG_CLOUD_CAP = 80_000
export const exportCloudCap = (format: ExportOptions['format']) =>
  format === 'svg' ? SVG_CLOUD_CAP : Number.MAX_SAFE_INTEGER

interface ExportPalette extends PlotThemeColors {
  paper: string
}

const LIGHT_PALETTE: ExportPalette = {
  font: '#52565c',
  grid: '#e1e0d9',
  muted: '#82888f',
  accent: '#8f5a00',
  critical: '#c22f2f',
  paper: '#ffffff',
}
const DARK_PALETTE: ExportPalette = {
  font: '#9aa3ad',
  grid: '#22272e',
  muted: '#626b76',
  accent: '#e8a33c',
  critical: '#e05c5c',
  paper: '#0d1013',
}

export function isAppDark(): boolean {
  const explicit = document.documentElement.dataset.theme
  if (explicit === 'dark') return true
  if (explicit === 'light') return false
  return window.matchMedia('(prefers-color-scheme: dark)').matches
}

export function resolveExportPalette(theme: ExportTheme): ExportPalette {
  if (theme === 'light') return LIGHT_PALETTE
  if (theme === 'dark') return DARK_PALETTE
  return isAppDark() ? DARK_PALETTE : LIGHT_PALETTE
}

export function serverRenderEligible(session: SessionPayload, format: string): boolean {
  const spec = session.plot as PlotSpec | undefined
  return (
    format === 'png' &&
    !!spec &&
    typeof spec === 'object' &&
    (spec.kind === 'heatmap' || spec.kind === 'adaptiveHeatmap')
  )
}

export function exportFileStem(session: SessionPayload): string {
  const stamp = new Date().toISOString().slice(0, 16).replace(/[:T]/g, '-')
  return `${session.systemKey}-${session.analysisType}-${stamp}`
}

/** Browser-export figure: the on-screen figure rebuilt with the export
 * palette and output options applied. Full-resolution export plot payload
 * (from /export-plot) should be passed as exportPlot to bypass display
 * decimation and adaptive boundary caps. */
export function buildExportFigure(
  session: SessionPayload,
  controls: PlotControlsState,
  branchView: BranchViewState,
  options: ExportOptions,
  exportPlot?: PlotSpec | null,
): { data: Record<string, unknown>[]; layout: Record<string, unknown> } | null {
  const palette = resolveExportPalette(options.theme)
  // Use the full-resolution export plot if available, else fall back to the
  // display session (for preview only — production export always passes exportPlot).
  const exportSession: SessionPayload = exportPlot
    ? { ...session, plot: exportPlot }
    : session
  const figure = buildPlotFigure(exportSession, palette, controls, branchView, {
    cloudCap: exportCloudCap(options.format),
  })
  if (!figure) return null
  const layout = { ...figure.layout }
  delete layout.uirevision
  delete layout.dragmode
  layout.font = { color: palette.font, size: options.fontSize, family: PLOT_FONT_FAMILY }
  const margin = { ...(layout.margin as Record<string, number>) }
  if (options.showTitle && options.title.trim()) {
    layout.title = {
      text: options.title.trim(),
      font: { size: options.fontSize + 6, color: palette.font },
      x: 0.02,
      xanchor: 'left',
      y: 1,
      yanchor: 'top',
      pad: { t: 10 },
    }
    margin.t = Math.max(margin.t ?? 28, Math.round((options.fontSize + 6) * 1.7 + 40))
  }
  layout.margin = margin
  const background = options.transparent ? 'rgba(0,0,0,0)' : palette.paper
  layout.paper_bgcolor = background
  layout.plot_bgcolor = background
  return { data: figure.traces, layout }
}

/** Server-export request body. The backend defaults anything omitted; the
 * single base font size maps onto its per-element font controls. */
export function buildServerExportPayload(
  controls: PlotControlsState,
  options: ExportOptions,
  session: SessionPayload,
): Record<string, unknown> {
  const heatmapView =
    controls.heatmapView === 'auto'
      ? session.analysisType === 'lyapunov_field'
        ? 'lyapunov'
        : 'period'
      : controls.heatmapView
  return {
    format: 'png',
    theme: options.theme === 'app' ? (isAppDark() ? 'dark' : 'light') : options.theme,
    width: options.width,
    height: options.height,
    scale: options.scale,
    heatmapView,
    showLegend: controls.showLegend,
    logX: controls.logX,
    logY: controls.logY,
    lineWidth: controls.lineWidth,
    tickFontSize: options.fontSize,
    axisTitleFontSize: options.fontSize + 2,
    titleFontSize: options.fontSize + 6,
    colorbarFontSize: options.fontSize,
  }
}

/** CSV of the on-screen figure: per-trace x/y rows (x, y, z for heatmaps). */
export function figureToCsv(traces: Record<string, unknown>[]): string {
  const escape = (value: unknown) => {
    const text = String(value ?? '')
    return /[",\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text
  }
  const lines: string[] = []
  const heatmap = traces.find((t) => t.type === 'heatmap')
  if (heatmap) {
    lines.push('x,y,z')
    const xs = (heatmap.x as number[]) ?? []
    const ys = (heatmap.y as number[]) ?? []
    const zs = (heatmap.z as (number | null)[][]) ?? []
    for (let row = 0; row < zs.length; row += 1) {
      for (let col = 0; col < (zs[row]?.length ?? 0); col += 1) {
        lines.push(`${xs[col] ?? col},${ys[row] ?? row},${zs[row][col] ?? ''}`)
      }
    }
    return lines.join('\n')
  }
  // Branch traces carry per-branch metadata; when any is present the CSV
  // gains the legacy property columns (constant per branch trace).
  const withProperties = traces.some((t) => '_branchId' in t)
  lines.push(withProperties ? 'trace,x,y,period,stability,branch,generation,source,layer' : 'trace,x,y')
  for (const trace of traces) {
    const xs = trace.x as unknown[] | undefined
    const ys = trace.y as unknown[] | undefined
    if (!Array.isArray(xs) || !Array.isArray(ys)) continue
    const name = escape(trace.name ?? 'trace')
    const properties = withProperties
      ? `,${trace._period ?? ''},${escape(trace._stability ?? '')},${escape(trace._branchId ?? '')},${trace._generation ?? ''},${escape(trace._source ?? '')},${escape(trace._layer ?? '')}`
      : ''
    const count = Math.min(xs.length, ys.length)
    for (let index = 0; index < count; index += 1) {
      const x = xs[index]
      const y = ys[index]
      // NaN pairs are the coalesced-segment separators, not data.
      if (typeof x === 'number' && Number.isNaN(x)) continue
      lines.push(`${name},${x},${y}${properties}`)
    }
  }
  return lines.join('\n')
}

export function downloadDataUrl(filename: string, dataUrl: string) {
  const anchor = document.createElement('a')
  anchor.href = dataUrl
  anchor.download = filename
  anchor.click()
}

export function downloadBlob(filename: string, blob: Blob) {
  const url = URL.createObjectURL(blob)
  downloadDataUrl(filename, url)
  setTimeout(() => URL.revokeObjectURL(url), 10_000)
}

export function downloadText(filename: string, text: string, mime = 'text/csv') {
  downloadBlob(filename, new Blob([text], { type: mime }))
}
