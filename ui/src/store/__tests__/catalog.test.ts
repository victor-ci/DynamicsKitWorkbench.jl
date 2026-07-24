import { describe, expect, it } from 'vitest'
import { analysesForSystem, primaryAnalysesForSystem } from '../catalog'
import type { AnalysisSpec, SystemSpec } from '../../api/types'

const spec = (id: string, entryPoint?: string): AnalysisSpec =>
  ({ id, label: id, ...(entryPoint ? { entryPoint } : {}) } as AnalysisSpec)

const ANALYSES: AnalysisSpec[] = [
  spec('atlas'),
  spec('continuation'),
  spec('lyapunov_spectrum'),
  spec('collocation'),
  spec('phase_portrait'),
  spec('robust_chaos', 'derived'),
]
const sys = (supportedAnalyses?: string[]): SystemSpec =>
  ({ id: 's', label: 'S', supportedAnalyses } as SystemSpec)

describe('analysesForSystem', () => {
  it('keeps only the system-supported analyses, in catalog order', () => {
    const out = analysesForSystem(ANALYSES, sys(['continuation', 'atlas', 'lyapunov_spectrum']))
    // Continuous-only analyses are dropped; order follows the catalog, not the supported list.
    expect(out.map((a) => a.id)).toEqual(['atlas', 'continuation', 'lyapunov_spectrum'])
  })
  it('excludes continuous-only analyses from a discrete system (e.g. collocation on Hénon)', () => {
    const out = analysesForSystem(ANALYSES, sys(['atlas', 'continuation', 'lyapunov_spectrum']))
    expect(out.some((a) => a.id === 'collocation')).toBe(false)
    expect(out.some((a) => a.id === 'phase_portrait')).toBe(false)
  })

  it('falls back to the full list when the system is undefined', () => {
    expect(analysesForSystem(ANALYSES, undefined)).toBe(ANALYSES)
  })

  it('falls back to the full list when supportedAnalyses is missing or empty', () => {
    expect(analysesForSystem(ANALYSES, sys(undefined)).map((a) => a.id)).toEqual(ANALYSES.map((a) => a.id))
    expect(analysesForSystem(ANALYSES, sys([])).map((a) => a.id)).toEqual(ANALYSES.map((a) => a.id))
  })

  it('includes derived-only analyses when system declares them', () => {
    const out = analysesForSystem(ANALYSES, sys(['atlas', 'robust_chaos']))
    expect(out.some((a) => a.id === 'robust_chaos')).toBe(true)
  })
})

describe('primaryAnalysesForSystem', () => {
  it('excludes derived-only analyses from the picker list', () => {
    const out = primaryAnalysesForSystem(ANALYSES, sys(['atlas', 'continuation', 'robust_chaos']))
    expect(out.some((a) => a.id === 'robust_chaos')).toBe(false)
    expect(out.map((a) => a.id)).toEqual(['atlas', 'continuation'])
  })

  it('keeps primary analyses when no derived analyses are present', () => {
    const out = primaryAnalysesForSystem(ANALYSES, sys(['atlas', 'continuation']))
    expect(out.map((a) => a.id)).toEqual(['atlas', 'continuation'])
  })

  it('falls back to full primary list when system is undefined', () => {
    const out = primaryAnalysesForSystem(ANALYSES, undefined)
    expect(out.some((a) => a.id === 'robust_chaos')).toBe(false)
    // All non-derived analyses are present
    expect(out.map((a) => a.id)).toEqual(['atlas', 'continuation', 'lyapunov_spectrum', 'collocation', 'phase_portrait'])
  })
})
