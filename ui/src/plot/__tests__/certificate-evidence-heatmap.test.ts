import { describe, expect, it } from 'vitest'
import { buildPlotFigure } from '../build-figure'
import { useBranchViewStore } from '../../store/branch-view'
import { usePlotControlsStore } from '../../store/plot-controls'

describe('certificate basin evidence heatmap', () => {
  it('renders the retained classifications as categorical cells', () => {
    const session = {
      id: 'cert-1:evidence:basins',
      analysisType: 'basins',
      systemKey: 'henon',
      plot: {
        kind: 'heatmap',
        layout: { xTitle: 'Initial x1', yTitle: 'Initial x2' },
        x: [-1, 1],
        y: [-1, 1],
        z: [[1, 3], [0, 2]],
        cellLabels: [['chaotic', 'periodic'], ['unresolved', 'non chaotic']],
        categoricalLabels: ['Unresolved', 'Chaotic', 'Non-chaotic', 'Periodic'],
        categoricalColors: ['#64748b', '#f87171', '#60a5fa', '#a78bfa'],
        colorbarTitle: 'Certificate class',
      },
    }
    const figure = buildPlotFigure(
      session,
      { font: '#fff', grid: '#333', muted: '#888' },
      usePlotControlsStore.getState(),
      useBranchViewStore.getState(),
    )

    expect(figure?.subtitle).toBe('Final per-seed certificate classifications')
    expect(figure?.telemetry).toContain('2×2 grid')
    const trace = figure?.traces[0] as {
      text: string[][]
      colorbar: { ticktext: string[] }
      hovertemplate: string
    }
    expect(trace.text[0][0]).toBe('chaotic')
    expect(trace.colorbar.ticktext).toEqual(['Unresolved', 'Chaotic', 'Non-chaotic', 'Periodic'])
    expect(trace.hovertemplate).toContain('%{text}')
  })

  it('fills missing category colors and derives hover labels from cell codes', () => {
    const session = {
      id: 'cert-1:evidence:basins',
      analysisType: 'basins',
      systemKey: 'henon',
      plot: {
        kind: 'heatmap',
        x: [-1, 1],
        y: [-1],
        z: [[0, 2]],
        categoricalLabels: ['Unresolved', 'Chaotic', 'Non-chaotic'],
        categoricalColors: ['#64748b'],
      },
    }
    const figure = buildPlotFigure(
      session,
      { font: '#fff', grid: '#333', muted: '#888' },
      usePlotControlsStore.getState(),
      useBranchViewStore.getState(),
    )
    const trace = figure?.traces[0] as {
      text: string[][]
      colorscale: [number, string][]
    }

    expect(trace.text).toEqual([['Unresolved', 'Non-chaotic']])
    expect(new Set(trace.colorscale.map(([, color]) => color)).size).toBe(3)
    expect(trace.colorscale.every(([, color]) => typeof color === 'string' && color.length > 0)).toBe(true)
  })
})
