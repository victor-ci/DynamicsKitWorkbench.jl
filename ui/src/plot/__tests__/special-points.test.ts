import { describe, expect, it } from 'vitest'
import {
  normalFormPresentation,
  specialPointDisplayLabel,
  specialPointStyle,
} from '../special-points'

describe('normalFormPresentation', () => {
  it('formats a resolved coefficient and criticality', () => {
    expect(
      normalFormPresentation({
        coefficientName: 'c',
        coefficient: 0.136159139,
        criticality: 'supercritical',
        status: 'ok',
      }),
    ).toEqual({
      coefficient: 'c = 0.136159',
      criticality: 'supercritical',
      status: 'ok',
      summary: 'c = 0.136159 · supercritical',
    })
  })

  it('makes unavailable statuses explicit and rejects malformed values', () => {
    expect(
      normalFormPresentation({
        coefficientName: 'd',
        coefficient: null,
        criticality: 'unclassified',
        status: 'strong_resonance',
      })?.summary,
    ).toBe('d = — · unclassified · strong resonance')
    expect(normalFormPresentation(null)).toBeNull()
    expect(normalFormPresentation([])).toBeNull()
  })

  it('uses consistent plain-decimal formatting across coefficient scales', () => {
    expect(
      normalFormPresentation({
        coefficientName: 'd',
        coefficient: 1.23456789e-10,
        criticality: 'supercritical',
        status: 'ok',
      })?.coefficient,
    ).toBe('d = 0.000000000123457')
    expect(
      normalFormPresentation({
        coefficientName: 'c',
        coefficient: 123456789,
        criticality: 'supercritical',
        status: 'ok',
      })?.coefficient,
    ).toBe('c = 123457000')
  })
})

describe('specialPointDisplayLabel', () => {
  it('adds criticality to flip and NS labels without changing marker identity', () => {
    const normalForm = {
      coefficientName: 'c',
      coefficient: -2,
      criticality: 'subcritical',
      status: 'ok',
    }
    expect(specialPointDisplayLabel('pd', normalForm)).toBe('Period-doubling — subcritical')
    expect(specialPointStyle('pd').symbol).toBe('square')
  })

  it('keeps fold labels compact when only nondegeneracy is reported', () => {
    expect(
      specialPointDisplayLabel('fold', {
        coefficientName: 'b',
        coefficient: -1,
        criticality: 'nondegenerate',
        status: 'ok',
      }),
    ).toBe('Fold')
  })
})
