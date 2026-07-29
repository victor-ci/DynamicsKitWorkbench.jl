import { describe, expect, it } from 'vitest'
import {
  connectionEventRows,
  connectionKindLabel,
  connectionTestStatusRows,
  type ConnectionEventRow,
} from '../homoclinic-events'

describe('connectionEventRows', () => {
  it('returns empty for missing/null/non-array input', () => {
    expect(connectionEventRows(undefined)).toEqual([])
    expect(connectionEventRows(null)).toEqual([])
    expect(connectionEventRows({})).toEqual([])
    expect(connectionEventRows([])).toEqual([])
  })

  it('extracts a well-formed available event', () => {
    const rows = connectionEventRows([
      {
        kind: 'nns',
        label: 'Neutral saddle',
        branchIndex: 2,
        primaryParam: -0.0015,
        secondaryParam: 1.0,
        testValue: 0.001,
        status: 'available',
        quality: 0.9,
      },
    ])
    expect(rows).toHaveLength(1)
    expect(rows[0].kind).toBe('nns')
    expect(rows[0].label).toBe('Neutral saddle')
    expect(rows[0].status).toBe('available')
    expect(rows[0].quality).toBeCloseTo(0.9)
  })

  it('accepts unavailable and degenerate statuses', () => {
    const rows = connectionEventRows([
      { kind: 'ofu', label: 'Unstable orbit flip', branchIndex: 1, primaryParam: -0.001, secondaryParam: 0.95, testValue: -0.002, status: 'unavailable', quality: 0.5 },
      { kind: 'ifs', label: 'Stable inclination flip', branchIndex: 2, primaryParam: -0.002, secondaryParam: 1.05, testValue: 0.0, status: 'degenerate', quality: 0.0 },
    ])
    expect(rows.find((row) => row.kind === 'ofu')?.status).toBe('unavailable')
    expect(rows.find((row) => row.kind === 'ifs')?.status).toBe('degenerate')
  })

  it('skips entries with non-finite primary or secondary param', () => {
    const rows = connectionEventRows([
      { kind: 'nns', label: 'X', branchIndex: 1, primaryParam: NaN, secondaryParam: 1.0, testValue: 0.0, status: 'available', quality: 1.0 },
      { kind: 'nns', label: 'Y', branchIndex: 2, primaryParam: -0.001, secondaryParam: Infinity, testValue: 0.0, status: 'available', quality: 1.0 },
      { kind: 'nns', label: 'Z', branchIndex: 3, primaryParam: -0.002, secondaryParam: 1.0, testValue: 0.0, status: 'available', quality: 1.0 },
    ])
    expect(rows).toHaveLength(1)
    expect(rows[0].label).toBe('Z')
  })

  it('sorts by primaryParam ascending', () => {
    const rows = connectionEventRows([
      { kind: 'sh', label: 'Shilnikov', branchIndex: 2, primaryParam: -0.002, secondaryParam: 1.0, testValue: 0.0, status: 'available', quality: 1.0 },
      { kind: 'nns', label: 'Neutral saddle', branchIndex: 1, primaryParam: -0.001, secondaryParam: 0.95, testValue: 0.0, status: 'available', quality: 1.0 },
    ])
    expect(rows[0].primaryParam).toBeLessThan(rows[1].primaryParam)
  })

  it('assigns distinct ids to events sharing a primary coordinate', () => {
    const rows = connectionEventRows([
      { kind: 'nns', label: 'A', branchIndex: 1, primaryParam: -0.001, secondaryParam: 0.9, testValue: 0.0, status: 'available', quality: 1.0 },
      { kind: 'nns', label: 'B', branchIndex: 1, primaryParam: -0.001, secondaryParam: 1.1, testValue: 0.0, status: 'available', quality: 1.0 },
    ])
    expect(rows[0].id).not.toBe(rows[1].id)
  })

  it('clamps quality to [0, 1]', () => {
    const rows = connectionEventRows([
      { kind: 'nns', label: 'X', branchIndex: 1, primaryParam: -0.001, secondaryParam: 1.0, testValue: 0.0, status: 'available', quality: 1.5 },
    ])
    expect(rows[0].quality).toBeLessThanOrEqual(1)
  })

  it('treats unknown status and quality as unavailable evidence', () => {
    const rows = connectionEventRows([
      { kind: 'nns', label: 'X', branchIndex: 1, primaryParam: -0.001, secondaryParam: 1.0, testValue: 0.0, status: 'unknown_status' },
    ])
    expect(rows[0].status).toBe('unavailable')
    expect(rows[0].quality).toBe(0)
  })

  it('matches the exported row type', () => {
    const rows: ConnectionEventRow[] = connectionEventRows([])
    expect(rows).toEqual([])
  })
})

describe('connectionTestStatusRows', () => {
  it('summarizes per-sample availability with stable labels', () => {
    const rows = connectionTestStatusRows({
      ifs: ['unavailable', 'unavailable', 'degenerate'],
      nns: ['available', 'available', 'available'],
    })
    expect(rows).toEqual([
      {
        kind: 'nns',
        label: 'Neutral saddle',
        available: 3,
        unavailable: 0,
        degenerate: 0,
      },
      {
        kind: 'ifs',
        label: 'Stable inclination flip',
        available: 0,
        unavailable: 2,
        degenerate: 1,
      },
    ])
  })

  it('ignores malformed and empty status columns', () => {
    expect(connectionTestStatusRows(undefined)).toEqual([])
    expect(connectionTestStatusRows([])).toEqual([])
    expect(connectionTestStatusRows({ nns: [], ifs: 'unavailable' })).toEqual([])
  })
})

describe('connectionKindLabel', () => {
  it('labels all connection kinds', () => {
    expect(connectionKindLabel('homoclinic')).toBe('Homoclinic')
    expect(connectionKindLabel('heteroclinic')).toBe('Heteroclinic')
    expect(connectionKindLabel('saddle_cycle')).toBe('Saddle-cycle homoclinic')
    expect(connectionKindLabel('cycle_connection')).toBe('Cycle-to-cycle connection')
    expect(connectionKindLabel('unknown')).toBe('Connecting orbit')
  })
})
