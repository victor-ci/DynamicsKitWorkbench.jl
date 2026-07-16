import { describe, expect, it } from 'vitest'
import { analysesForSystem } from '../catalog'
import type { AnalysisSpec, SystemSpec } from '../../api/types'

const spec = (id: string): AnalysisSpec => ({ id, label: id }) as AnalysisSpec
const ANALYSES: AnalysisSpec[] = [
  spec('atlas'),
  spec('continuation'),
  spec('lyapunov_spectrum'),
  spec('collocation'),
  spec('phase_portrait'),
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
})
