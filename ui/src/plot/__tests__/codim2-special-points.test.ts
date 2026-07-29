import { describe, expect, it } from 'vitest'
import {
  codim2IsUnavailable,
  codim2LocusLabel,
  codim2MarkerStyle,
  codim2SpecialPointLabel,
  codim2StatusLabel,
  codim2TableRow,
  codim2TableRows,
  codim2TestValueLine,
  knownCodim2SpecialPointKinds,
} from '../codim2-special-points'
import type { Codim2SpecialPointSpec } from '../types'
import { codim2SpecialPointMarkerTraces } from '../build-figure'

// ─── label / style helpers ────────────────────────────────────────────────

describe('codim2SpecialPointLabel', () => {
  it('returns canonical labels for the six known kinds', () => {
    expect(codim2SpecialPointLabel('cusp')).toBe('Cusp')
    expect(codim2SpecialPointLabel('generalized_flip')).toBe('Generalized flip')
    expect(codim2SpecialPointLabel('fold_flip')).toBe('Fold–flip')
    expect(codim2SpecialPointLabel('resonance_1_1')).toBe('1:1 resonance')
    expect(codim2SpecialPointLabel('resonance_1_2')).toBe('1:2 resonance')
    expect(codim2SpecialPointLabel('bautin')).toBe('Bautin')
  })

  it('falls back gracefully for unknown / empty kinds', () => {
    expect(codim2SpecialPointLabel('')).toBe('Organising point')
    expect(codim2SpecialPointLabel(null)).toBe('Organising point')
    expect(codim2SpecialPointLabel('UNKNOWN')).toBe('UNKNOWN')
  })

  it('covers all six kinds registered in knownCodim2SpecialPointKinds', () => {
    for (const kind of knownCodim2SpecialPointKinds()) {
      const label = codim2SpecialPointLabel(kind)
      expect(label.length).toBeGreaterThan(0)
      expect(label).not.toBe('Organising point')
    }
  })
})

describe('codim2MarkerStyle', () => {
  it('returns distinct symbols for each kind', () => {
    const symbols = knownCodim2SpecialPointKinds().map(
      (k) => codim2MarkerStyle(k).symbol,
    )
    const unique = new Set(symbols)
    expect(unique.size).toBe(knownCodim2SpecialPointKinds().length)
  })

  it('returns a fallback for unknown kinds', () => {
    const fallback = codim2MarkerStyle('unknown_kind')
    expect(fallback.symbol).toBeDefined()
  })
})

describe('codim2StatusLabel', () => {
  it('maps the three wire statuses honestly', () => {
    expect(codim2StatusLabel('sampled')).toBe('Sampled')
    expect(codim2StatusLabel('interpolated')).toBe('Interpolated')
    expect(codim2StatusLabel('unavailable')).toBe('Unavailable')
  })

  it('never says "classified"', () => {
    for (const s of ['sampled', 'interpolated', 'unavailable', '']) {
      expect(codim2StatusLabel(s).toLowerCase()).not.toContain('classified')
    }
  })
})

describe('codim2LocusLabel', () => {
  it('maps the three locus kinds', () => {
    expect(codim2LocusLabel('fold')).toBe('Fold locus')
    expect(codim2LocusLabel('pd')).toBe('Flip locus')
    expect(codim2LocusLabel('ns')).toBe('NS locus')
  })
})

describe('codim2IsUnavailable', () => {
  it('returns true only for unavailable status', () => {
    expect(codim2IsUnavailable({ status: 'unavailable' })).toBe(true)
    expect(codim2IsUnavailable({ status: 'sampled' })).toBe(false)
    expect(codim2IsUnavailable({ status: 'interpolated' })).toBe(false)
    expect(codim2IsUnavailable({})).toBe(false)
  })
})

describe('codim2TestValueLine', () => {
  it('returns a formatted line for finite values', () => {
    const line = codim2TestValueLine(1.23456e-7)
    expect(line).toContain('Test value')
    expect(line).toMatch(/1\.2346e-7|1\.23456e-7/)
  })

  it('returns empty string for null or non-finite values', () => {
    expect(codim2TestValueLine(null)).toBe('')
    expect(codim2TestValueLine(undefined)).toBe('')
    expect(codim2TestValueLine(NaN)).toBe('')
    expect(codim2TestValueLine(Infinity)).toBe('')
  })
})

// ─── table row shaping ────────────────────────────────────────────────────

const makePt = (overrides: Partial<Codim2SpecialPointSpec> = {}): Codim2SpecialPointSpec => ({
  kind: 'cusp',
  locusKind: 'fold',
  primaryParam: 0.5,
  secondaryParam: 0.3,
  period: 1,
  converged: false,
  status: 'interpolated',
  testValue: 1.23e-6,
  curveIndex: 1,
  normalForm: null,
  ...overrides,
})

describe('codim2TableRow', () => {
  it('shapes a valid row from a complete point', () => {
    const row = codim2TableRow(makePt(), 0)
    expect(row).not.toBeNull()
    expect(row!.kindLabel).toBe('Cusp')
    expect(row!.locusLabel).toBe('Fold locus')
    expect(row!.primaryParam).toBe(0.5)
    expect(row!.secondaryParam).toBe(0.3)
    expect(row!.statusLabel).toBe('Interpolated')
    expect(row!.testValue).toBe(1.23e-6)
    expect(row!.curveIndex).toBe(1)
    expect(row!.normalFormSummary).toBeNull()
  })

  it('returns null when primary or secondary param is non-finite', () => {
    expect(codim2TableRow(makePt({ primaryParam: NaN }), 0)).toBeNull()
    expect(codim2TableRow(makePt({ secondaryParam: Infinity }), 0)).toBeNull()
  })

  it('converts null testValue to null', () => {
    const row = codim2TableRow(makePt({ testValue: null }), 0)
    expect(row!.testValue).toBeNull()
  })

  it('builds a normalFormSummary when a valid normal form is present', () => {
    const row = codim2TableRow(
      makePt({
        kind: 'generalized_flip',
        normalForm: {
          kind: 'generalized_flip',
          coefficientName: 'c',
          coefficient: 0.1234,
          criticality: 'supercritical',
          status: 'ok',
          convention: 'default',
        },
      }),
      0,
    )
    expect(row!.normalFormSummary).not.toBeNull()
    expect(row!.normalFormSummary).toContain('c =')
    expect(row!.normalFormSummary).toContain('supercritical')
  })

  it('prefers codim-2 normal-form summaries when present', () => {
    const row = codim2TableRow(
      makePt({
        kind: 'cusp',
        normalForm: {
          kind: 'fold',
          coefficientName: 'b',
          coefficient: 0,
          criticality: 'degenerate',
          status: 'degenerate',
          convention: 'default',
        },
        codim2NormalForm: {
          kind: 'cusp',
          coefficientNames: ['cusp_cubic'],
          coefficients: [1.25],
          criticality: 'positive',
          status: 'ok',
          convention: 'default',
        },
      }),
      0,
    )
    expect(row!.normalFormSummary).toContain('cusp_cubic =')
    expect(row!.normalFormSummary).toContain('positive')
    expect(row!.normalFormSummary).not.toContain('b =')
  })

  it('omits normalized ok status from codim-2 summaries', () => {
    const row = codim2TableRow(
      makePt({
        codim2NormalForm: {
          kind: 'fold_flip',
          coefficientNames: ['fold_gap'],
          coefficients: [1e-8],
          criticality: 'nondegenerate',
          status: ':OK ',
          convention: 'default',
        },
      }),
      0,
    )
    expect(row!.normalFormSummary).toContain('fold_gap =')
    expect(row!.normalFormSummary).not.toContain('OK')
    expect(row!.normalFormSummary).not.toContain('ok')
  })

  it('reports non-ok codim-2 status when coefficients are invalid', () => {
    const row = codim2TableRow(
      makePt({
        codim2NormalForm: {
          kind: 'bautin',
          coefficientNames: ['second_lyapunov'],
          coefficients: [Number.POSITIVE_INFINITY, Number.NaN],
          criticality: 'unclassified',
          status: ' reduction_unavailable ',
          convention: 'default',
        },
      }),
      0,
    )
    expect(row!.normalFormSummary).toBe('codim-2 reduction_unavailable')
  })

  it('produces a stable unique id per row', () => {
    const row1 = codim2TableRow(makePt(), 0)
    const row2 = codim2TableRow(makePt({ primaryParam: 0.7 }), 1)
    expect(row1!.id).not.toBe(row2!.id)
  })
})

describe('codim2TableRows', () => {
  it('returns an empty array for undefined or empty input', () => {
    expect(codim2TableRows(undefined)).toEqual([])
    expect(codim2TableRows([])).toEqual([])
  })

  it('filters out points with non-finite coordinates', () => {
    const rows = codim2TableRows([
      makePt({ primaryParam: 0.5 }),
      makePt({ primaryParam: NaN }),
      makePt({ secondaryParam: Infinity }),
    ])
    expect(rows).toHaveLength(1)
  })

  it('preserves order of valid points', () => {
    const rows = codim2TableRows([
      makePt({ primaryParam: 0.9 }),
      makePt({ primaryParam: 0.1 }),
      makePt({ primaryParam: 0.5 }),
    ])
    expect(rows.map((r) => r.primaryParam)).toEqual([0.9, 0.1, 0.5])
  })
})

describe('codim2SpecialPointMarkerTraces', () => {
  it('groups markers, styles unavailable points, and skips invalid coordinates', () => {
    const traces = codim2SpecialPointMarkerTraces(
      [
        makePt({ kind: 'cusp', status: 'sampled' }),
        makePt({
          kind: 'cusp',
          status: 'unavailable',
          primaryParam: 0.6,
          secondaryParam: 0.4,
        }),
        makePt({
          kind: 'fold_flip',
          status: 'interpolated',
          primaryParam: 0.7,
          secondaryParam: 0.5,
        }),
        makePt({ kind: 'bautin', primaryParam: NaN }),
      ],
      'Iref',
      'R',
      'var(--accent)',
      'var(--muted)',
      'var(--outline)',
    )

    expect(traces).toHaveLength(3)
    const unavailable = traces.find((trace) => trace.name === 'Cusp (unavailable)')
    expect(unavailable).toBeDefined()
    expect((unavailable!.marker as Record<string, unknown>).symbol).toBe('triangle-down-open')
    expect((unavailable!.marker as Record<string, unknown>).color).toBe('var(--muted)')

    const available = traces.find((trace) => trace.name === 'Cusp')
    expect((available!.marker as Record<string, unknown>).symbol).toBe('triangle-down')
    expect((available!.marker as Record<string, unknown>).color).toBe('var(--accent)')
    const hover = (available!.text as string[])[0]
    expect(hover).toContain('Iref=0.500000')
    expect(hover).toContain('R=0.300000')
    expect(hover).toContain('Status: Sampled')

    for (const trace of traces) {
      expect((trace.x as number[]).every(Number.isFinite)).toBe(true)
      expect((trace.y as number[]).every(Number.isFinite)).toBe(true)
    }
  })
})
