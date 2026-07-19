import { describe, expect, it } from 'vitest'
import { specialPointTraces } from '../build-figure'
import type { SnapshotPlotSpec } from '../types'

const MUTED = '#64748b'

function snapshot(specialPoints: Record<string, unknown>[]): SnapshotPlotSpec {
  return { specialPoints } as unknown as SnapshotPlotSpec
}

describe('specialPointTraces (BCB mapping)', () => {
  it('renders an ok persistence BCB as a filled hexagram in the scenario color', () => {
    const traces = specialPointTraces(
      snapshot([
        {
          type: 'bcb',
          param: 0.01,
          x1: 0.5,
          period: 1,
          event: 'border',
          scenario: 'persistence',
          status: 'ok',
          classification: { scenario: 'persistence', status: 'ok', inference: 'generic persistence' },
        },
      ]),
      'param',
      'x1',
      MUTED,
    )
    expect(traces).toHaveLength(1)
    const trace = traces[0] as { name: string; marker: { symbol: string; color: string }; text: string[] }
    expect(trace.name).toBe('BCB · Persistence')
    expect(trace.marker.symbol).toBe('hexagram')
    expect(trace.marker.color).toBe('#38bdf8')
    expect(trace.text[0]).toContain('event border')
    expect(trace.text[0]).toContain('P1')
    expect(trace.text[0]).toContain('Persistence')
    expect(trace.text[0]).toContain('status ok')
    expect(trace.text[0]).toContain('parameter=0.010000')
    expect(trace.text[0]).toContain('generic persistence')
  })

  it('opens the marker and mutes the color for a non-ok BCB status', () => {
    const traces = specialPointTraces(
      snapshot([
        {
          type: 'bcb',
          param: 0.0,
          x1: 0.0,
          period: 1,
          event: 'guard',
          scenario: 'undetermined',
          status: 'unavailable',
          classification: { scenario: 'undetermined', status: 'unavailable' },
        },
      ]),
      'param',
      'x1',
      MUTED,
    )
    expect(traces).toHaveLength(1)
    const trace = traces[0] as { name: string; marker: { symbol: string; color: string; line: { color: string } } }
    expect(trace.name).toBe('BCB · unavailable')
    expect(trace.marker.symbol).toBe('hexagram-open')
    expect(trace.marker.color).toBe(MUTED)
    expect(trace.marker.line.color).toBe(MUTED)
  })

  it('renders an anchored non-ok BCB without presenting the anchor as its location', () => {
    const traces = specialPointTraces(
      snapshot([
        {
          type: 'bcb',
          param: -0.5,
          parameterLocated: false,
          x1: -0.8,
          period: 1,
          event: 'guard',
          scenario: 'undetermined',
          status: 'unavailable',
          classification: { scenario: 'undetermined', status: 'unavailable' },
        },
      ]),
      'param',
      'x1',
      MUTED,
    )
    expect(traces).toHaveLength(1)
    const trace = traces[0] as { text: string[] }
    expect(trace.text[0]).toContain('parameter unavailable')
    expect(trace.text[0]).not.toContain('μ=-0.500000')
  })

  it('escapes server-provided BCB hover strings', () => {
    const traces = specialPointTraces(
      snapshot([
        {
          type: 'bcb',
          param: 0.0,
          x1: 0.0,
          period: 1,
          event: '<img src=x onerror=alert(1)>',
          scenario: 'undetermined',
          status: 'unavailable',
          classification: {
            scenario: 'undetermined',
            status: 'unavailable',
            inference: '<script>alert(1)</script>',
          },
        },
      ]),
      'param',
      'x1',
      MUTED,
    )
    const trace = traces[0] as { text: string[] }
    expect(trace.text[0]).toContain('&lt;img')
    expect(trace.text[0]).toContain('&lt;script&gt;')
    expect(trace.text[0]).not.toContain('<script>')
  })

  it('keeps genuine special points on their own style and separates BCB groups', () => {
    const traces = specialPointTraces(
      snapshot([
        { type: 'pd', param: 0.2, x1: 1.0, period: 2, normalForm: { criticality: 'supercritical', status: 'ok' } },
        { type: 'bcb', param: 0.3, x1: 1.1, period: 1, scenario: 'nonsmooth_fold', status: 'ok', classification: { scenario: 'nonsmooth_fold', status: 'ok' } },
      ]),
      'param',
      'x1',
      MUTED,
    )
    const names = traces.map((t) => (t as { name: string }).name)
    expect(names).toContain('Period-doubling — supercritical')
    expect(names).toContain('BCB · Nonsmooth fold')
    const bcb = traces.find((t) => (t as { name: string }).name === 'BCB · Nonsmooth fold') as {
      marker: { color: string }
    }
    expect(bcb.marker.color).toBe('#fb7185')
  })
})
