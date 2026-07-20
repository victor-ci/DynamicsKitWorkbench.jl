import { describe, expect, it } from 'vitest'
import type { RegimeBoundaryView } from '../../api/types'
import { buildRegimeBoundaryFigure } from '../regime-boundary-figure'

const theme = { font: '#eee', grid: '#333', muted: '#888' }

function makeView(over: Partial<RegimeBoundaryView> = {}): RegimeBoundaryView {
  return {
    kind: 'regimeBoundary',
    mode: 'euclidean',
    x: [1.0, 1.1],
    y: [0.3, 0.4],
    paramNames: ['a', 'b'],
    z: [
      [0, 'inf'],
      ['nan', 2.5],
    ],
    labels: [[1, 1], [2, 2]],
    valid: [[true, true], [false, true]],
    resolved: [[true, true], [false, true]],
    boundaryMask: [[true, false], [false, false]],
    boundaryKind: [[1, 0], [0, 0]],
    edgeCensored: [[false, false], [false, true]],
    edgePolicy: 'censored',
    statusEvidence: false,
    convention: 'cell-centre',
    summary: { nCells: 4, nValid: 3, nUnknown: 1, nBoundary: 1, nEdgeCensored: 1, minMargin: 0, medianMargin: 2.5 },
    ...over,
  }
}

describe('buildRegimeBoundaryFigure', () => {
  it('blanks special-float (inf/nan) cells while keeping finite margins', () => {
    const fig = buildRegimeBoundaryFigure(makeView(), theme)
    expect(fig.traces[0].z).toEqual([
      [0, null],
      [null, 2.5],
    ])
  })

  it('titles the subtitle per mode', () => {
    expect(buildRegimeBoundaryFigure(makeView({ mode: 'euclidean' }), theme).subtitle).toContain('Euclidean')
    expect(buildRegimeBoundaryFigure(makeView({ mode: 'a' }), theme).subtitle).toContain('along a')
    expect(buildRegimeBoundaryFigure(makeView({ mode: 'b' }), theme).subtitle).toContain('along b')
  })

  it('annotates edge-censored cells as lower bounds', () => {
    const fig = buildRegimeBoundaryFigure(makeView(), theme)
    const text = fig.traces[0].text as string[][]
    expect(text[1][1]).toContain('≥')
    expect(text[1][1]).toContain('edge-censored')
    expect(text[0][0]).not.toContain('≥')
  })

  it('reports valid/boundary/edge-censored counts in telemetry', () => {
    const fig = buildRegimeBoundaryFigure(makeView(), theme)
    expect(fig.telemetry).toContain('3 valid')
    expect(fig.telemetry).toContain('1 boundary')
    expect(fig.telemetry).toContain('1 edge-censored')
  })
})
