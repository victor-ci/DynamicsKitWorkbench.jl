import { describe, expect, it } from 'vitest'
import type { ModeAssimilationView } from '../../api/types'
import { buildModeAlignmentFigure } from '../mode-alignment-figure'

const theme = {
  font: '#111',
  grid: '#ddd',
  muted: '#777',
  accent: '#f59e0b',
  critical: '#dc2626',
  surface: '#fff',
  border: '#ccc',
}

const view: ModeAssimilationView = {
  kind: 'modeAlignment',
  systemName: 'Fixture',
  parameterName: 'a',
  fixedParameterName: 'b',
  requestedFixedValue: 0.2,
  selectedFixedValue: 0.21,
  statusEvidence: false,
  theory: {
    source: 'Computed map',
    parameterValues: [0, 0.25, 0.5, 0.75, 1],
    modes: ['P1', 'P1', 'P2', 'P2', 'P1'],
  },
  experiment: {
    source: 'Hardware',
    parameterName: 'component',
    parameterValues: [0, 25, 50, 75],
    alignedParameterValues: [0, 0.25, 0.5, 0.75],
    modes: ['P1', 'P1', 'P2', 'P1'],
    weights: [1, 1, 2, 1],
    predictedModes: ['P1', 'P1', 'P2', 'P2'],
    statuses: ['matched', 'matched', 'matched', 'mismatched'],
  },
  summary: {
    observationCount: 4,
    matchedObservations: 3,
    mismatchedObservations: 1,
    unresolvedObservations: 0,
    outsideObservations: 0,
    agreementScore: 0.8,
    coverage: 1,
    overallScore: 0.8,
    observedTransitionCount: 2,
    predictedTransitionCount: 2,
    matchedTransitionCount: 1,
    unexpectedTransitionCount: 1,
    transitionPrecision: 0.5,
    transitionRecall: 0.5,
    transitionF1: 0.5,
  },
  transitionComparisons: [
    {
      observed: { leftParameter: 0.25, rightParameter: 0.5, location: 0.375, fromMode: 'P1', toMode: 'P2' },
      predicted: { leftParameter: 0.25, rightParameter: 0.5, location: 0.375, fromMode: 'P1', toMode: 'P2' },
      status: 'matched',
      distance: 0,
    },
    {
      observed: { leftParameter: 0.5, rightParameter: 0.75, location: 0.625, fromMode: 'P2', toMode: 'P1' },
      predicted: null,
      status: 'missing',
      distance: null,
    },
  ],
  unexpectedTransitions: [
    { leftParameter: 0.75, rightParameter: 1, location: 0.875, fromMode: 'P2', toMode: 'P1' },
  ],
  config: { experimentalScale: 0.01, experimentalOffset: 0, transitionTolerance: 0.01 },
}

describe('mode alignment figure', () => {
  it('renders both routes, mismatch markers, and transition evidence', () => {
    const figure = buildModeAlignmentFigure(view, theme)
    expect(figure.traces.length).toBeGreaterThan(10)
    expect(figure.subtitle).toContain('grid 0.21000')
    expect(figure.telemetry).toContain('mode agreement 80.0%')
    expect(figure.telemetry).toContain('transition F1 50.0%')
    expect((figure.layout.yaxis as { title: { text: string } }).title.text).toBe('Source')
    expect((figure.layout.yaxis as { automargin: boolean }).automargin).toBe(true)
    expect((figure.layout.margin as { l: number }).l).toBeGreaterThanOrEqual(110)
    const names = figure.traces.map((trace) => trace.name)
    expect(names).toContain('mismatched')
    expect(names).toContain('Matched transition')
    expect(names).toContain('Unexpected computed transition')
  })

  it('keeps the final theory mode visible as a marker', () => {
    const figure = buildModeAlignmentFigure(view, theme)
    const p1Markers = figure.traces.find(
      (trace) => trace.mode === 'markers' && trace.legendgroup === 'p1' && trace.name === 'P1',
    )
    expect(p1Markers?.x).toEqual([0, 0.25, 1])
  })

  it('groups equivalent theory labels into one marker trace', () => {
    const aliases: ModeAssimilationView = {
      ...view,
      theory: {
        ...view.theory,
        parameterValues: [0, 0.5, 1],
        modes: ['P1', 'period 1', 'p1'],
      },
    }
    const figure = buildModeAlignmentFigure(aliases, theme)
    const theoryMarkers = figure.traces.filter(
      (trace) => trace.mode === 'markers' && trace.legendgroup === 'p1' && trace.marker !== undefined,
    )
    expect(theoryMarkers).toHaveLength(1)
    expect(theoryMarkers[0].x).toEqual([0, 0.5, 1])
  })
})
