import { describe, expect, it } from 'vitest'
import { canOverlayReference } from '../overlay-reference'

describe('canOverlayReference', () => {
  const atlas = { id: 'a', systemKey: 'henon', analysisType: 'atlas' }
  const continuation = { id: 'c', systemKey: 'henon', analysisType: 'continuation' }
  const bruteForce = { id: 'b', systemKey: 'henon', analysisType: 'brute_force' }

  it('overlays branch producers over compatible analyses of the same system', () => {
    expect(canOverlayReference(bruteForce, atlas)).toBe(true)
    expect(canOverlayReference(bruteForce, continuation)).toBe(true)
    expect(canOverlayReference(atlas, continuation)).toBe(true)
    expect(canOverlayReference(atlas, { ...atlas, id: 'other' })).toBe(true)
    expect(canOverlayReference(continuation, atlas)).toBe(true)
  })

  it('rejects mismatched systems, self-overlay, and branchless candidates', () => {
    expect(canOverlayReference(atlas, { ...continuation, systemKey: 'rossler' })).toBe(false)
    expect(canOverlayReference(atlas, atlas)).toBe(false)
    expect(canOverlayReference(atlas, bruteForce)).toBe(false)
    expect(canOverlayReference({ ...atlas, analysisType: 'basins' }, continuation)).toBe(false)
    expect(canOverlayReference(null, atlas)).toBe(false)
  })
})
