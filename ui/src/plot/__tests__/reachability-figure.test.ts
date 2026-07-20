import { describe, expect, it } from 'vitest'
import type { ReachabilityPlotPayload } from '../../api/types'
import { buildReachabilityFigure } from '../reachability-figure'
import {
  aggregateCounts,
  categoriesSumToTotal,
  censusRows,
  clampKnotIndex,
  knotAt,
} from '../reachability-census'

const theme = { font: '#eee', grid: '#333', muted: '#888' }

function counts(over: Partial<ReachabilityPlotPayload['knots'][0]['counts']> = {}) {
  return {
    matched: 6,
    unmatched: 1,
    aperiodic: 1,
    diverged: 1,
    unresolved: 0,
    stabilityMismatch: 0,
    outsideCoverage: 1,
    total: 10,
    ...over,
  }
}

const payload: ReachabilityPlotPayload = {
  kind: 'reachability',
  paramName: 'a',
  params: [1.0, 1.1, 1.2],
  branchIds: ['b1', 'b2'],
  branchPeriods: [1, 2],
  series: [
    { branchId: 'b1', period: 1, fractions: [0.6, null, 0.5] },
    { branchId: 'b2', period: 2, fractions: [0.1, 0.2, 0.3] },
  ],
  knots: [
    { param: 1.0, counts: counts(), fractions: {} as never, branches: [] },
    { param: 1.1, counts: counts({ matched: 4, total: 8 }), fractions: {} as never, branches: [] },
    { param: 1.2, counts: counts(), fractions: {} as never, branches: [] },
  ],
  seedGrid: {} as never,
  sourceReuse: {},
}

describe('buildReachabilityFigure', () => {
  it('produces one trace per series with x/y wiring and null gaps preserved', () => {
    const fig = buildReachabilityFigure(payload, theme)
    expect(fig.traces).toHaveLength(2)
    expect(fig.traces[0].x).toEqual([1.0, 1.1, 1.2])
    expect(fig.traces[0].y).toEqual([0.6, null, 0.5])
    expect(fig.traces[0].connectgaps).toBe(false)
    expect(fig.traces[0]._branchId).toBe('b1')
  })

  it('titles the x axis with the real parameter name', () => {
    const fig = buildReachabilityFigure(payload, theme)
    expect((fig.layout.xaxis as { title: { text: string } }).title.text).toBe('a')
  })
})

describe('reachability census helpers', () => {
  it('census rows sum exactly to the stated total', () => {
    const rows = censusRows(counts())
    const sum = rows.reduce((acc, r) => acc + r.count, 0)
    expect(sum).toBe(10)
    expect(categoriesSumToTotal(counts())).toBe(true)
  })

  it('rejects a census whose categories do not reconcile with total', () => {
    expect(categoriesSumToTotal(counts({ total: 99 }))).toBe(false)
  })

  it('computes fractions as count / total', () => {
    const rows = censusRows(counts())
    expect(rows.find((r) => r.key === 'matched')?.fraction).toBeCloseTo(0.6)
  })

  it('clamps knot selection and reads the selected knot', () => {
    expect(clampKnotIndex(payload, -3)).toBe(0)
    expect(clampKnotIndex(payload, 99)).toBe(2)
    expect(knotAt(payload, 1)?.param).toBe(1.1)
  })

  it('aggregates counts across knots for the whole-run census', () => {
    const agg = aggregateCounts(payload)
    expect(agg.total).toBe(28)
    expect(agg.matched).toBe(16)
    expect(categoriesSumToTotal(agg)).toBe(true)
  })
})
