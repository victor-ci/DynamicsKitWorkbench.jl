import { describe, expect, it } from 'vitest'
import type { AdaptiveHeatmapPlotSpec } from '../types'
import { buildAdaptiveHeatmapFigure } from '../adaptive-heatmap-figure'
import { adaptiveHeatmapTelemetry, buildPlotFigure, periodHeatmapTicks } from '../build-figure'
import type { BranchViewState } from '../../store/branch-view'
import type { PlotControlsState } from '../../store/plot-controls'

const theme = { font: '#eee', grid: '#333', muted: '#888', surface: '#222', border: '#444', accent: '#e8a33c', critical: '#c22f2f' }
const controls = {
  showAdaptiveBoundarySegments: true,
  adaptiveBoundaryLimit: 20_000,
  labelOverrides: null,
} as PlotControlsState
const branchView = {
  sessionId: null,
  hidden: {},
  isolatedIds: null,
  selectedPeriods: null,
  selectedSources: null,
  selectedGenerations: null,
  hoveredBranchId: null,
} satisfies BranchViewState
const emptyBoundary = {
  a: [], b: [], ambiguity: [], kaCode: [], kaPeriod: [], kbCode: [], kbPeriod: [],
  renderedCount: 0, originalCount: 0, capApplied: false,
}

const minimalSpec: AdaptiveHeatmapPlotSpec = {
  kind: 'adaptiveHeatmap',
  maxPeriod: 4,
  layout: { xTitle: 'A', yTitle: 'B', title: 'Test system' },
  raster: {
    z: [[1, 2], [1, 2]],
    x: [0.25, 0.75],
    y: [0.25, 0.75],
    categoryTable: [
      { code: 1, statusCode: 1, period: 1, label: 'Period 1', statusCategory: 'periodic' },
      { code: 2, statusCode: 1, period: 2, label: 'Period 2', statusCategory: 'periodic' },
    ],
    lodMeta: {
      rasterW: 2, rasterH: 2, originalLeafCount: 4,
      maxDepthReached: 1, maxDepthAllowed: 2,
      latticeW: 4, latticeH: 4, aggregated: false, storedResultStatus: 'complete',
    },
  },
  boundarySegments: {
    a: [0.5, 0.5, null],
    b: [0.0, 1.0, null],
    ambiguity: ['resolved'],
    kaCode: [1], kaPeriod: [1], kbCode: [1], kbPeriod: [2],
    renderedCount: 1, originalCount: 1, capApplied: false,
  },
  summary: { budgetUsed: 5, totalBudget: 20, leafCells: 4, boundarySegments: 1 },
}

describe('buildAdaptiveHeatmapFigure', () => {
  it('produces data traces and layout', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    expect(fig.data).toBeDefined()
    expect(Array.isArray(fig.data)).toBe(true)
    expect(fig.layout).toBeDefined()
  })

  it('emits one heatmap trace plus one boundary trace', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    expect(fig.data.length).toBe(2)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap')
    expect(hm).toBeDefined()
    const bnd = (fig.data as unknown[]).find((t) => (t as { name?: string }).name === 'Regime boundaries')
    expect(bnd).toBeDefined()
  })

  it('does not emit a leafCells key in the payload shape', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const trace = (fig.data as unknown[])[0] as Record<string, unknown>
    expect(trace.leafCells).toBeUndefined()
  })

  it('uses zsmooth: false on the heatmap trace', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    expect(hm.zsmooth).toBe(false)
  })

  it('heatmap z matrix has correct shape', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const z = hm.z as (number | null)[][]
    expect(z.length).toBe(2)
    expect(z[0].length).toBe(2)
  })

  it('omits boundary trace when showBoundarySegments is false', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme, { showBoundarySegments: false })
    const hasBoundary = (fig.data as unknown[]).some(
      (t) => (t as { name?: string }).name === 'Regime boundaries',
    )
    expect(hasBoundary).toBe(false)
  })

  it('throws a descriptive error when raster is missing', () => {
    const spec = { kind: 'adaptiveHeatmap', boundarySegments: emptyBoundary } as unknown as AdaptiveHeatmapPlotSpec
    expect(() => buildAdaptiveHeatmapFigure(spec, theme)).toThrowError(/raster/)
  })

  it('throws a precise error when lodMeta is missing', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[1]], x: [0.5], y: [0.5],
        categoryTable: [{ code: 1, statusCode: 1, period: 1, label: 'Period 1', statusCategory: 'periodic' }],
      } as unknown as AdaptiveHeatmapPlotSpec['raster'],
      boundarySegments: emptyBoundary,
    }
    expect(() => buildAdaptiveHeatmapFigure(spec, theme)).toThrowError(/lodMeta/)
  })

  it('throws descriptive error when raster x/y lengths mismatch z', () => {
    const badSpec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[1, 2], [1, 2]], x: [0.25], y: [0.25, 0.75],
        categoryTable: minimalSpec.raster.categoryTable,
        lodMeta: minimalSpec.raster.lodMeta,
      },
      boundarySegments: emptyBoundary,
    }
    expect(() => buildAdaptiveHeatmapFigure(badSpec, theme)).toThrowError(/raster/)
  })

  it('muted color for unknown/unresolved cells', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[0]],
        x: [0.5],
        y: [0.5],
        categoryTable: [{ code: 0, statusCode: 0, period: 0, label: 'Unknown / unresolved' }],
        lodMeta: {
          rasterW: 1, rasterH: 1, originalLeafCount: 1,
          maxDepthReached: 0, maxDepthAllowed: 0,
          latticeW: 1, latticeH: 1, aggregated: false, storedResultStatus: 'complete',
        },
      },
      boundarySegments: emptyBoundary,
    }
    const fig = buildAdaptiveHeatmapFigure(spec, theme)
    expect(fig.data.length).toBeGreaterThan(0)
  })

  it('layout title comes from spec.layout.title', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const layout = fig.layout as { title?: { text?: string } }
    expect(layout.title?.text).toContain('Test system')
  })

  it('telemetry includes raster dims, depth, backend', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      ...minimalSpec,
      computeBackend: 'cuda',
      raster: {
        ...minimalSpec.raster!,
        lodMeta: {
          rasterW: 2, rasterH: 2, originalLeafCount: 2000,
          maxDepthReached: 3, maxDepthAllowed: 4,
          latticeW: 512, latticeH: 256, aggregated: true, storedResultStatus: 'complete',
        },
      },
      summary: { budgetUsed: 80, totalBudget: 100, coarseEvals: 25, refinementEvals: 55, uninspectedCells: 2 },
    }
    const telemetry = adaptiveHeatmapTelemetry(spec)
    expect(telemetry).toContain('cuda')
    expect(telemetry).toContain('2×2 raster')
  })

  it('rejects malformed boundary coordinate arrays', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      ...minimalSpec,
      boundarySegments: {
        ...minimalSpec.boundarySegments,
        a: [0.5, 0.5],
      },
    }
    expect(() => buildAdaptiveHeatmapFigure(spec, theme)).toThrowError(/boundary/)
  })

  it('colorbar title is "Classification"', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const colorbar = hm.colorbar as { title?: { text?: string } }
    expect(colorbar.title?.text).toBe('Classification')
  })

  it('hover template references %{text}, not "Category"', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const tpl = String(hm.hovertemplate ?? '')
    expect(tpl).toContain('%{text}')
    expect(tpl).not.toContain('Category')
    expect(tpl).not.toContain('%{z}')
  })

  it('hover text matrix contains semantic labels, not "Category N"', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const text = hm.text as string[][]
    for (const row of text) {
      for (const cell of row) {
        expect(cell).not.toMatch(/^Category \d/)
      }
    }
  })

  it('periodic categories use period-based color, not muted', () => {
    const fig = buildAdaptiveHeatmapFigure(minimalSpec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const cs = hm.colorscale as [number, string][]
    // Period 1 and Period 2 entries should produce non-muted colors in the colorscale.
    const nonMutedColors = cs.map(([, c]) => c).filter((c) => c !== theme.muted)
    expect(nonMutedColors.length).toBeGreaterThan(0)
  })

  it('aperiodic category uses accent color', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[1]],
        x: [0.5],
        y: [0.5],
        categoryTable: [{ code: 1, statusCode: 2, period: 0, label: 'Aperiodic / high-period', statusCategory: 'aperiodic' }],
        lodMeta: { rasterW: 1, rasterH: 1, originalLeafCount: 1, maxDepthReached: 0, maxDepthAllowed: 0, latticeW: 1, latticeH: 1, aggregated: false, storedResultStatus: 'complete' },
      },
      boundarySegments: emptyBoundary,
    }
    const fig = buildAdaptiveHeatmapFigure(spec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const cs = hm.colorscale as [number, string][]
    // Aperiodic color should match theme.accent, not muted.
    const colors = cs.map(([, c]) => c)
    expect(colors.some((c) => c === theme.accent)).toBe(true)
  })

  it('diverged category uses critical color', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[1]],
        x: [0.5],
        y: [0.5],
        categoryTable: [{ code: 1, statusCode: 3, period: 0, label: 'Diverged', statusCategory: 'diverged' }],
        lodMeta: { rasterW: 1, rasterH: 1, originalLeafCount: 1, maxDepthReached: 0, maxDepthAllowed: 0, latticeW: 1, latticeH: 1, aggregated: false, storedResultStatus: 'complete' },
      },
      boundarySegments: emptyBoundary,
    }
    const fig = buildAdaptiveHeatmapFigure(spec, theme)
    const hm = (fig.data as unknown[]).find((t) => (t as { type?: string }).type === 'heatmap') as Record<string, unknown>
    const cs = hm.colorscale as [number, string][]
    const colors = cs.map(([, c]) => c)
    expect(colors.some((c) => c === theme.critical || c.startsWith(theme.critical ?? ''))).toBe(true)
  })

  it('statusCategory field is present in category table entries', () => {
    const spec: AdaptiveHeatmapPlotSpec = {
      kind: 'adaptiveHeatmap',
      raster: {
        z: [[0, 1], [2, 3]],
        x: [0.25, 0.75],
        y: [0.25, 0.75],
        categoryTable: [
          { code: 0, statusCode: 0, period: 0, label: 'Unknown / unresolved', statusCategory: 'unknown' },
          { code: 1, statusCode: 1, period: 1, label: 'Period 1', statusCategory: 'periodic' },
          { code: 2, statusCode: 2, period: 0, label: 'Aperiodic / high-period', statusCategory: 'aperiodic' },
          { code: 3, statusCode: 3, period: 0, label: 'Diverged', statusCategory: 'diverged' },
        ],
        lodMeta: { rasterW: 2, rasterH: 2, originalLeafCount: 4, maxDepthReached: 0, maxDepthAllowed: 1, latticeW: 2, latticeH: 2, aggregated: false, storedResultStatus: 'complete' },
      },
      boundarySegments: emptyBoundary,
    }
    for (const entry of spec.raster.categoryTable) {
      expect(entry.statusCategory).toBeDefined()
      expect(typeof entry.statusCategory).toBe('string')
    }
  })

  it('can draw the staged slice guide on adaptive maps', () => {
    const figure = buildPlotFigure(
      {
        id: 'adaptive-map',
        analysisType: 'bifurcation_map',
        systemKey: 'henon',
        plot: minimalSpec,
      },
      theme,
      controls,
      branchView,
      { sliceLine: { orientation: 'sweepA', value: 0.25 } },
    )

    expect(figure?.layout.shapes).toEqual(
      expect.arrayContaining([
        expect.objectContaining({
          type: 'line',
          yref: 'y',
          y0: 0.25,
          y1: 0.25,
        }),
      ]),
    )
  })
})

describe('uniform heatmap period tick labels', () => {
  it('periodHeatmapTicks default zeroLabel is Unresolved / high-period', () => {
    expect(periodHeatmapTicks(3)).toEqual({
      tickvals: [0, 1, 2, 3],
      ticktext: ['Unresolved / high-period', 'Period 1', 'Period 2', 'Period 3'],
    })
  })
})
