/**
 * Pure figure builder for `kind: "adaptiveHeatmap"` plot payloads.
 *
 * The server rasterizes leaf classifications to a bounded categorical grid and
 * sends one category-code z matrix. We render a single Plotly heatmap trace
 * (zsmooth: false) plus an optional boundary segment line trace.
 * No leaf polygons — the exact result remains in the server session.
 */

import type { AdaptiveCategoryEntry, AdaptiveHeatmapPlotSpec } from './types'
import type { PlotThemeColors } from './build-figure'
import { periodHeatmapColor } from './color-utils'
import { PLOT_FONT_FAMILY } from './build-figure'

export interface AdaptiveHeatmapControls {
  showBoundarySegments?: boolean
}

export interface AdaptiveHeatmapFigure {
  data: unknown[]
  layout: unknown
}

// Semantic color mapping keyed on statusCategory. Periodic uses the period
// palette; other categories use theme tokens so colors adapt to the current
// theme without hard-coded hex values.
function categoryColor(theme: PlotThemeColors, entry: AdaptiveCategoryEntry): string {
  const cat = entry.statusCategory ?? ''
  if (entry.statusCode === 1 && entry.period > 0) return periodHeatmapColor(entry.period)
  if (cat === 'aperiodic') return theme.accent ?? theme.font
  if (cat === 'diverged' || cat === 'integration_failed' || cat === 'invalid_state')
    return theme.critical ?? theme.font
  if (cat === 'insufficient_crossings') return theme.border ?? theme.grid
  // unknown and any unrecognised category use the muted palette neutral.
  return theme.muted
}

function validateRaster(raster: AdaptiveHeatmapPlotSpec['raster']): void {
  if (!raster || !Array.isArray(raster.z) || !Array.isArray(raster.x) || !Array.isArray(raster.y)) {
    throw new Error('adaptiveHeatmap raster payload is missing required z/x/y arrays')
  }
  const nRows = raster.z.length
  const nCols = raster.x.length
  if (nRows === 0 || nCols === 0) {
    throw new Error('adaptiveHeatmap raster z/x/y arrays must not be empty')
  }
  if (raster.y.length !== nRows) {
    throw new Error(
      `adaptiveHeatmap raster: y.length (${raster.y.length}) must equal z row count (${nRows})`,
    )
  }
  const categoryCodes = new Set<number>()
  for (const entry of raster.categoryTable ?? []) {
    if (!Number.isInteger(entry.code) || entry.code < 0 || categoryCodes.has(entry.code)) {
      throw new Error(`adaptiveHeatmap raster category code ${entry.code} is invalid or duplicated`)
    }
    categoryCodes.add(entry.code)
  }
  categoryCodes.add(0)
  for (let i = 0; i < nRows; i++) {
    const row = raster.z[i]
    if (!row || row.length !== nCols) {
      throw new Error(
        `adaptiveHeatmap raster: z[${i}].length (${row?.length ?? 0}) must equal x.length (${nCols})`,
      )
    }
    for (const code of row) {
      if (code !== null && (!Number.isInteger(code) || !categoryCodes.has(code))) {
        throw new Error(`adaptiveHeatmap raster contains unknown category code ${code}`)
      }
    }
  }
  if (!raster.lodMeta) {
    throw new Error('adaptiveHeatmap raster is missing required lodMeta')
  }
  if (raster.lodMeta.rasterW !== nCols || raster.lodMeta.rasterH !== nRows) {
    throw new Error('adaptiveHeatmap raster LOD dimensions do not match z/x/y arrays')
  }
}

function validateBoundarySegments(segments: AdaptiveHeatmapPlotSpec['boundarySegments']): void {
  if (!segments || !Array.isArray(segments.a) || !Array.isArray(segments.b)) {
    throw new Error('adaptiveHeatmap boundary payload is missing required a/b arrays')
  }
  const n = segments.renderedCount
  if (!Number.isInteger(n) || n < 0 || segments.originalCount < n) {
    throw new Error('adaptiveHeatmap boundary counts are invalid')
  }
  if (segments.a.length !== n * 3 || segments.b.length !== n * 3) {
    throw new Error('adaptiveHeatmap boundary coordinate arrays must contain start/end/null per segment')
  }
  for (const values of [
    segments.ambiguity,
    segments.kaCode,
    segments.kaPeriod,
    segments.kbCode,
    segments.kbPeriod,
  ]) {
    if (!Array.isArray(values) || values.length !== n) {
      throw new Error('adaptiveHeatmap boundary metadata lengths must match renderedCount')
    }
  }
  for (let i = 0; i < n; i++) {
    const offset = i * 3
    if (
      !Number.isFinite(segments.a[offset]) ||
      !Number.isFinite(segments.a[offset + 1]) ||
      segments.a[offset + 2] !== null ||
      !Number.isFinite(segments.b[offset]) ||
      !Number.isFinite(segments.b[offset + 1]) ||
      segments.b[offset + 2] !== null
    ) {
      throw new Error(`adaptiveHeatmap boundary segment ${i} has malformed coordinates`)
    }
  }
}

export function buildAdaptiveHeatmapFigure(
  spec: AdaptiveHeatmapPlotSpec,
  theme: PlotThemeColors,
  controls: AdaptiveHeatmapControls = {},
): AdaptiveHeatmapFigure {
  const showBoundarySegments = controls.showBoundarySegments !== false
  const layout = spec.layout ?? {}
  const raster = spec.raster

  validateRaster(raster)
  validateBoundarySegments(spec.boundarySegments)

  const categoryTable = raster.categoryTable ?? []
  const maxCategoryCode = categoryTable.reduce((m, e) => Math.max(m, e.code), 0)

  const colorscale: [number, string][] = []
  if (maxCategoryCode === 0) {
    colorscale.push([0, theme.muted], [1, theme.muted])
  } else {
    const codeMap = new Map<number, string>()
    codeMap.set(0, theme.muted)
    for (const entry of categoryTable) codeMap.set(entry.code, categoryColor(theme, entry))
    for (let code = 0; code <= maxCategoryCode; code++) {
      const color = codeMap.get(code) ?? theme.muted
      if (code === 0) {
        colorscale.push([0, color])
        colorscale.push([Math.max(1 / (maxCategoryCode + 1), 1e-9), color])
      } else {
        const fracLow = (code - 0.5) / maxCategoryCode
        const fracHigh = (code + 0.5) / maxCategoryCode
        colorscale.push([Math.max(fracLow, colorscale[colorscale.length - 1][0] + 1e-9), color])
        if (code < maxCategoryCode) colorscale.push([Math.min(fracHigh, 1 - 1e-9), color])
        else colorscale.push([1, color])
      }
    }
    const seen = new Set<number>()
    const deduped: [number, string][] = []
    for (const [fraction, color] of colorscale) {
      const key = Math.round(fraction * 1e9)
      if (!seen.has(key)) {
        seen.add(key)
        deduped.push([fraction, color])
      }
    }
    colorscale.length = 0
    colorscale.push(...deduped.sort((a, b) => a[0] - b[0]))
    if (colorscale[0][0] !== 0) colorscale.unshift([0, theme.muted])
    if (colorscale[colorscale.length - 1][0] !== 1) colorscale.push([1, theme.muted])
  }

  // Build a hover label matrix matching the z shape.
  const codeToLabel = new Map<number, string>([[0, 'Unknown / unresolved']])
  for (const entry of categoryTable) codeToLabel.set(entry.code, entry.label)
  const hoverText: string[][] = raster.z.map((row) =>
    row.map((code) => codeToLabel.get(code ?? 0) ?? 'Unknown / unresolved'),
  )

  const heatmapTrace = {
    type: 'heatmap',
    x: raster.x,
    y: raster.y,
    z: raster.z,
    text: hoverText,
    zmin: 0,
    zmax: Math.max(maxCategoryCode, 1),
    colorscale,
    zsmooth: false,
    showscale: true,
    colorbar: {
      title: { text: 'Classification', font: { color: theme.font } },
      tickvals: categoryTable.map((e) => e.code),
      ticktext: categoryTable.map((e) => e.label),
      tickfont: { color: theme.font, size: 10 },
      outlinecolor: theme.border,
    },
    hovertemplate: '%{x:.4f}, %{y:.4f}<br>%{text}<extra></extra>',
    name: 'Classification',
  }

  const data: unknown[] = [heatmapTrace]

  if (showBoundarySegments) {
    const bs = spec.boundarySegments
    if (bs.a.length > 0) {
      data.push({
        type: 'scatter',
        mode: 'lines',
        x: bs.a,
        y: bs.b,
        line: { color: theme.border, width: 1 },
        name: 'Regime boundaries',
        hoverinfo: 'skip',
        showlegend: true,
      })
    }
  }

  const xTitle = (layout as Record<string, unknown>).xTitle ?? ''
  const yTitle = (layout as Record<string, unknown>).yTitle ?? ''
  const title = (layout as Record<string, unknown>).title ?? ''

  return {
    data,
    layout: {
      font: { family: PLOT_FONT_FAMILY, color: theme.font },
      paper_bgcolor: 'transparent',
      plot_bgcolor: 'transparent',
      title: title ? { text: String(title), font: { color: theme.font, size: 13 } } : undefined,
      xaxis: { title: { text: String(xTitle) }, color: theme.font, gridcolor: theme.grid },
      yaxis: { title: { text: String(yTitle) }, color: theme.font, gridcolor: theme.grid },
      margin: { l: 60, r: 80, t: title ? 40 : 20, b: 50 },
      legend: { font: { color: theme.font }, bgcolor: 'transparent' },
    },
  }
}
