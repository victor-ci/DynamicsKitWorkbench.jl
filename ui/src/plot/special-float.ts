/** Decode the special-float wire encoding used by the regime-boundary `z`
 * field. Distances/margins carry meaning in their non-finite values, so the
 * server ships each cell as either a finite number or one of the string tokens
 * "inf" / "-inf" / "nan" (see `_encode_special_cell` in src/server/payload.jl).
 * Pure — no DOM, no store reads. */

import type { SpecialFloatCell } from '../api/types'

export type SpecialFloatKind = 'finite' | 'inf' | '-inf' | 'nan'

export interface DecodedSpecialFloat {
  /** Finite margin as a number; null for any non-finite cell (Inf/-Inf/NaN),
   * so Plotly blanks it instead of rendering a spurious value. */
  value: number | null
  kind: SpecialFloatKind
}

/** Decode one wire cell. Numbers pass through as finite (or null when a raw
 * Infinity/NaN slips through); the string tokens map to their kind with a
 * null plotting value. */
export function decodeSpecialFloat(cell: SpecialFloatCell | null | undefined): DecodedSpecialFloat {
  if (typeof cell === 'number') {
    if (Number.isFinite(cell)) return { value: cell, kind: 'finite' }
    if (Number.isNaN(cell)) return { value: null, kind: 'nan' }
    return { value: null, kind: cell > 0 ? 'inf' : '-inf' }
  }
  if (cell === 'inf') return { value: null, kind: 'inf' }
  if (cell === '-inf') return { value: null, kind: '-inf' }
  // Every other token (including "nan", null, undefined, or an unexpected
  // string) is treated as an invalid/unknown cell.
  return { value: null, kind: 'nan' }
}

/** Decode a row of special-float cells to plotting values (Inf/NaN → null). */
export function decodeSpecialFloatRow(
  row: ReadonlyArray<SpecialFloatCell | null | undefined>,
): (number | null)[] {
  return row.map((cell) => decodeSpecialFloat(cell).value)
}

/** Decode a full matrix of special-float cells to plotting values. */
export function decodeSpecialFloatMatrix(
  matrix: ReadonlyArray<ReadonlyArray<SpecialFloatCell | null | undefined>>,
): (number | null)[][] {
  return matrix.map((row) => decodeSpecialFloatRow(row))
}

/** Decode a matrix preserving the per-cell kind alongside the plotting value —
 * lets a builder blank Inf lines, annotate edge-censored bounds, etc. */
export function decodeSpecialFloatMatrixWithKind(
  matrix: ReadonlyArray<ReadonlyArray<SpecialFloatCell | null | undefined>>,
): DecodedSpecialFloat[][] {
  return matrix.map((row) => row.map((cell) => decodeSpecialFloat(cell)))
}
