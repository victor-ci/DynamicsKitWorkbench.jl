import { describe, expect, it } from 'vitest'
import type { ToleranceMapPlotPayload } from '../../api/types'
import { buildToleranceFigure, resolveToleranceLayer, TOLERANCE_LAYERS } from '../tolerance-figure'

const theme = { font: '#eee', grid: '#333', muted: '#888' }

const payload: ToleranceMapPlotPayload = {
  kind: 'toleranceHeatmap',
  x: [1.0, 1.1],
  y: [0.3, 0.4],
  paramNames: ['a', 'b'],
  regimeLabels: [0, 1, 2],
  maxPeriod: 3,
  layers: {
    nominalProbability: [[0.9, 0.8], [0.7, 0.6]],
    nominalRegime: [[1, 1], [2, 2]],
    dominantRegime: [[1, 2], [2, 3]],
    dominantProbability: [[0.95, 0.85], [0.75, 0.65]],
    entropy: [[0.1, 0.2], [0.3, 0.4]],
    unknownProbability: [[0.01, 0.02], [0.03, 0.04]],
    oodProbability: [[0.5, 0.6], [0.7, 0.8]],
  },
  nominalResolved: [[true, true], [true, true]],
  wilson: { lower: [[0.8, 0.7], [0.6, 0.5]], upper: [[0.95, 0.9], [0.8, 0.7]], standardError: [[0.01, 0.01], [0.01, 0.01]] },
  nSamples: 500,
  nEffective: 480,
  seed: 'abc',
  toleranceA: { kind: 'uniform', scale: 0.01 },
  toleranceB: { kind: 'gaussian', scale: 0.02 },
  statusEvidence: false,
  convention: 'nearest-cell',
  summary: {
    nCells: 4,
    nRegimes: 3,
    nEffective: 480,
    meanNominalProbability: 0.75,
    meanEntropy: 0.25,
    meanOutOfDomainProbability: 0.65,
    meanUnknownProbability: 0.025,
  },
  sourceReuse: {},
}

describe('buildToleranceFigure', () => {
  it('selects the z matrix for the requested layer', () => {
    const fig = buildToleranceFigure(payload, 'entropy', theme)
    expect(fig.traces[0].z).toEqual([[0.1, 0.2], [0.3, 0.4]])
  })

  it('titles axes with the real parameter names', () => {
    const fig = buildToleranceFigure(payload, 'nominalProbability', theme)
    expect((fig.layout.xaxis as { title: { text: string } }).title.text).toBe('a')
    expect((fig.layout.yaxis as { title: { text: string } }).title.text).toBe('b')
  })

  it('keeps unknown-probability and out-of-domain distinct layers', () => {
    const unknown = buildToleranceFigure(payload, 'unknownProbability', theme)
    const ood = buildToleranceFigure(payload, 'oodProbability', theme)
    expect(unknown.traces[0].z).toEqual([[0.01, 0.02], [0.03, 0.04]])
    expect(ood.traces[0].z).toEqual([[0.5, 0.6], [0.7, 0.8]])
    expect(unknown.traces[0].z).not.toEqual(ood.traces[0].z)
  })

  it('uses a 0..1 range for probability layers', () => {
    const fig = buildToleranceFigure(payload, 'nominalProbability', theme)
    expect(fig.traces[0].zmin).toBe(0)
    expect(fig.traces[0].zmax).toBe(1)
  })

  it('exposes all six switchable views', () => {
    expect(TOLERANCE_LAYERS.map((l) => l.key)).toEqual([
      'nominalProbability',
      'dominantRegime',
      'dominantProbability',
      'entropy',
      'unknownProbability',
      'oodProbability',
    ])
  })
})

describe('resolveToleranceLayer', () => {
  it('defaults to nominalProbability for unknown/empty requests', () => {
    expect(resolveToleranceLayer(payload, null)).toBe('nominalProbability')
    expect(resolveToleranceLayer(payload, 'bogus')).toBe('nominalProbability')
  })
  it('passes through a valid layer key', () => {
    expect(resolveToleranceLayer(payload, 'entropy')).toBe('entropy')
  })
})
