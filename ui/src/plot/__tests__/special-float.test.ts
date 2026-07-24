import { describe, expect, it } from 'vitest'
import {
  decodeSpecialFloat,
  decodeSpecialFloatMatrix,
  decodeSpecialFloatMatrixWithKind,
  decodeSpecialFloatRow,
} from '../special-float'

describe('decodeSpecialFloat', () => {
  it('passes finite numbers through', () => {
    expect(decodeSpecialFloat(0)).toEqual({ value: 0, kind: 'finite' })
    expect(decodeSpecialFloat(1.5)).toEqual({ value: 1.5, kind: 'finite' })
    expect(decodeSpecialFloat(-2.25)).toEqual({ value: -2.25, kind: 'finite' })
  })

  it('maps string tokens to their kind with a null plotting value', () => {
    expect(decodeSpecialFloat('inf')).toEqual({ value: null, kind: 'inf' })
    expect(decodeSpecialFloat('-inf')).toEqual({ value: null, kind: '-inf' })
    expect(decodeSpecialFloat('nan')).toEqual({ value: null, kind: 'nan' })
  })

  it('treats raw Infinity/NaN numbers as their non-finite kind and nulls them', () => {
    expect(decodeSpecialFloat(Infinity)).toEqual({ value: null, kind: 'inf' })
    expect(decodeSpecialFloat(-Infinity)).toEqual({ value: null, kind: '-inf' })
    expect(decodeSpecialFloat(NaN)).toEqual({ value: null, kind: 'nan' })
  })

  it('treats null/undefined/unknown tokens as invalid (nan)', () => {
    expect(decodeSpecialFloat(null)).toEqual({ value: null, kind: 'nan' })
    expect(decodeSpecialFloat(undefined)).toEqual({ value: null, kind: 'nan' })
  })
})

describe('decodeSpecialFloatRow / Matrix', () => {
  it('nulls Inf and NaN cells while keeping finite margins for plotting', () => {
    expect(decodeSpecialFloatRow([0, 'inf', 3, 'nan', '-inf'])).toEqual([0, null, 3, null, null])
  })

  it('decodes a full matrix (rows == y) to plotting values', () => {
    const z = [
      [1, 'inf'],
      ['nan', 2],
    ] as const
    expect(decodeSpecialFloatMatrix(z as never)).toEqual([
      [1, null],
      [null, 2],
    ])
  })

  it('preserves per-cell kind alongside plotting value', () => {
    const z = [[0, 'inf', 'nan']] as const
    expect(decodeSpecialFloatMatrixWithKind(z as never)).toEqual([
      [
        { value: 0, kind: 'finite' },
        { value: null, kind: 'inf' },
        { value: null, kind: 'nan' },
      ],
    ])
  })
})
