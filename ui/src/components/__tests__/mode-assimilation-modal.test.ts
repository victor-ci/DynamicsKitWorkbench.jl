import { describe, expect, it } from 'vitest'
import type { SessionPayload } from '../../api/types'
import { mapAxesFromSession, modeSourceLabelFromFilename } from '../ModeAssimilationModal'

describe('mode assimilation map axes', () => {
  it('reads physical map axes and labels from the retained plot', () => {
    const session = {
      id: 'map-1',
      analysisType: 'bifurcation_map',
      systemKey: 'henon',
      plot: {
        kind: 'heatmap',
        x: [0.1, 0.2, 0.3],
        y: [0.4, 0.5],
        layout: { xTitle: 'a', yTitle: 'b' },
      },
    } satisfies SessionPayload
    expect(mapAxesFromSession(session)).toEqual([
      { name: 'a', values: [0.1, 0.2, 0.3] },
      { name: 'b', values: [0.4, 0.5] },
    ])
  })

  it('rejects sessions without two numeric map axes', () => {
    const session = {
      id: 'scatter-1',
      analysisType: 'continuation',
      systemKey: 'henon',
      plot: { kind: 'scatter', x: [0.1] },
    } satisfies SessionPayload
    expect(mapAxesFromSession(session)).toBeNull()
  })

  it('turns uploaded filenames into sentence-case source labels', () => {
    expect(modeSourceLabelFromFilename('hardware_modes.csv')).toBe('Hardware modes')
    expect(modeSourceLabelFromFilename('bench-capture-03.CSV')).toBe('Bench capture 03')
  })
})
