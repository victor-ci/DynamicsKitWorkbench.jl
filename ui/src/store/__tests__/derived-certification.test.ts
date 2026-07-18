/**
 * Tests for derived certification: eligibility, interval clamping, carried
 * config, and certificate navigation provenance.
 */
import { describe, expect, it } from 'vitest'
import {
  certifyEligible,
  visibleParamInterval,
  buildCertifyRunConfig,
  buildLyapunovDrillConfig,
  buildBasinsDrillConfig,
  buildAtlasWindowDrillConfig,
  certProvenance,
} from '../cert-helpers'
import type { SessionPayload } from '../../api/types'

// ─── fixture helpers ────────────────────────────────────────────────────────

function makeSession(
  analysisType: string,
  runConfig: Record<string, unknown> = {},
  extra: Partial<SessionPayload> = {},
): SessionPayload {
  return {
    id: 'test-session',
    analysisType,
    systemKey: 'henon',
    systemLabel: 'Hénon map',
    systemOptions: {},
    runConfig,
    data: {},
    plot: null,
    analysisRuntimeMs: 0,
    cacheHit: false,
    history: [],
    currentSnapshot: null,
    previewSnapshot: null,
    savedFile: null,
    uiState: {},
    ...extra,
  } as SessionPayload
}

const BASE_RC: Record<string, unknown> = {
  analysisParams: { a: 1.0, b: 0.3 },
  bifurcationParam: 'a',
  paramMin: 0.8,
  paramMax: 1.2,
  bfSteps: 80,
  bfIterations: 200,
}

// ─── certifyEligible ────────────────────────────────────────────────────────

describe('certifyEligible', () => {
  it('returns false for null session', () => {
    expect(certifyEligible(null)).toBe(false)
  })

  it('returns true for atlas', () => {
    expect(certifyEligible(makeSession('atlas', BASE_RC))).toBe(true)
  })

  it('returns true for brute_force', () => {
    expect(certifyEligible(makeSession('brute_force', BASE_RC))).toBe(true)
  })

  it('returns true for lyapunov_diagram', () => {
    expect(certifyEligible(makeSession('lyapunov_diagram', BASE_RC))).toBe(true)
  })

  it('returns true for continuation when bifurcationParam is set', () => {
    expect(certifyEligible(makeSession('continuation', { ...BASE_RC, bifurcationParam: 'a' }))).toBe(true)
  })

  it('returns false for continuation when bifurcationParam is missing', () => {
    const rc = { ...BASE_RC }
    delete rc.bifurcationParam
    expect(certifyEligible(makeSession('continuation', rc))).toBe(false)
  })

  it('returns false for 2D heatmap analyses', () => {
    expect(certifyEligible(makeSession('basins', BASE_RC))).toBe(false)
    expect(certifyEligible(makeSession('bifurcation_map', BASE_RC))).toBe(false)
    expect(certifyEligible(makeSession('lyapunov_field', BASE_RC))).toBe(false)
  })

  it('returns false for robust_chaos itself', () => {
    expect(certifyEligible(makeSession('robust_chaos', BASE_RC))).toBe(false)
  })

  it('returns false when the visible x axis is not the parameter axis', () => {
    expect(certifyEligible(makeSession('atlas', BASE_RC), false)).toBe(false)
  })
})

// ─── visibleParamInterval ───────────────────────────────────────────────────

describe('visibleParamInterval', () => {
  const session = makeSession('atlas', BASE_RC)

  it('returns stored interval when zoom is null', () => {
    const result = visibleParamInterval(session, { x: null })
    expect(result).toEqual([0.8, 1.2])
  })

  it('returns stored interval when zoom is not finite', () => {
    const result = visibleParamInterval(session, { x: [NaN, Infinity] })
    expect(result).toEqual([0.8, 1.2])
  })

  it('returns clamped zoom interval when zoom fits inside stored interval', () => {
    const result = visibleParamInterval(session, { x: [0.9, 1.1] })
    expect(result).toEqual([0.9, 1.1])
  })

  it('clamps zoom lower bound to stored min', () => {
    const result = visibleParamInterval(session, { x: [0.5, 1.0] })
    expect(result).toEqual([0.8, 1.0])
  })

  it('clamps zoom upper bound to stored max', () => {
    const result = visibleParamInterval(session, { x: [1.0, 1.5] })
    expect(result).toEqual([1.0, 1.2])
  })

  it('falls back to stored interval when clamped zoom would be empty', () => {
    // Zoom entirely outside stored range — after clamping hi <= lo.
    const result = visibleParamInterval(session, { x: [1.3, 1.5] })
    expect(result).toEqual([0.8, 1.2])
  })

  it('returns null when stored interval is missing', () => {
    const s = makeSession('atlas', { analysisParams: { a: 1.0 } })
    expect(visibleParamInterval(s, { x: null })).toBeNull()
  })

  it('ignores a state-axis zoom when the parameter axis is not visible', () => {
    expect(visibleParamInterval(session, { x: [-2, 2] }, false)).toEqual([0.8, 1.2])
  })
})

// ─── buildCertifyRunConfig ──────────────────────────────────────────────────

describe('buildCertifyRunConfig', () => {
  it('carries analysisParams, bifurcationParam, and interval', () => {
    const session = makeSession('atlas', BASE_RC)
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.analysisParams).toEqual({ a: 1.0, b: 0.3 })
    expect(result.bifurcationParam).toBe('a')
    expect(result.paramMin).toBe(0.9)
    expect(result.paramMax).toBe(1.1)
  })

  it('carries bfSteps/Iterations/Transient from atlas session', () => {
    const session = makeSession('atlas', { ...BASE_RC, bfTransient: 120 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.bfSteps).toBe(80)
    expect(result.bfIterations).toBe(200)
    expect(result.bfTransient).toBe(120)
  })

  it('carries bfSteps from brute_force session', () => {
    const session = makeSession('brute_force', BASE_RC)
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.bfSteps).toBe(80)
  })

  it('does not carry bfSteps from lyapunov_diagram session', () => {
    const session = makeSession('lyapunov_diagram', { ...BASE_RC, lyapunovSteps: 120 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.bfSteps).toBeUndefined()
    expect(result.lyapunovSteps).toBe(120)
  })

  it('carries atlasMaxPeriod from atlas session', () => {
    const session = makeSession('atlas', { ...BASE_RC, atlasMaxPeriod: 6 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.atlasMaxPeriod).toBe(6)
  })

  it('does not carry atlasMaxPeriod from lyapunov_diagram session', () => {
    const session = makeSession('lyapunov_diagram', { ...BASE_RC, atlasMaxPeriod: 6 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.atlasMaxPeriod).toBeUndefined()
  })

  it('drops undefined/null values', () => {
    const session = makeSession('atlas', { analysisParams: { a: 1.0 }, bifurcationParam: 'a', paramMin: 0.0, paramMax: 1.0 })
    const result = buildCertifyRunConfig(session, [0.0, 1.0])
    // All values should be defined (no undefined)
    for (const v of Object.values(result)) {
      expect(v).not.toBeUndefined()
      expect(v).not.toBeNull()
    }
  })

  it('carries solver/tolerance settings from atlas session', () => {
    const session = makeSession('atlas', { ...BASE_RC, solver: 'Tsit5', reltol: 1e-9, abstol: 1e-9 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.solver).toBe('Tsit5')
    expect(result.reltol).toBe(1e-9)
    expect(result.abstol).toBe(1e-9)
  })

  it('carries initial-point and estimator settings', () => {
    const session = makeSession('atlas', {
      ...BASE_RC,
      initialPoint: [0.2, 0.3],
      minCrossingTime: 1e-5,
      lyapunovPerturbation: 1e-7,
      lyapunovNeutralTolerance: 2e-3,
      lyapunovDivergenceCutoff: 100,
    })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.initialPoint).toEqual([0.2, 0.3])
    expect(result.minCrossingTime).toBe(1e-5)
    expect(result.lyapunovPerturbation).toBe(1e-7)
    expect(result.lyapunovNeutralTolerance).toBe(2e-3)
    expect(result.lyapunovDivergenceCutoff).toBe(100)
  })

  it('uses the highest requested atlas/continuation period as the certificate ceiling', () => {
    const atlas = makeSession('atlas', { ...BASE_RC, periods: [1, 2, 8] })
    const continuation = makeSession('continuation', { ...BASE_RC, periods: '1, 3, 6' })
    expect(buildCertifyRunConfig(atlas, [0.9, 1.1]).atlasMaxPeriod).toBe(8)
    expect(buildCertifyRunConfig(continuation, [0.9, 1.1]).atlasMaxPeriod).toBe(6)
  })

  it('sets rcSourceSessionId for atlas source', () => {
    const session = makeSession('atlas', BASE_RC)
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.rcSourceSessionId).toBe('test-session')
  })

  it('sets rcSourceSessionId for lyapunov_diagram source', () => {
    const session = makeSession('lyapunov_diagram', { ...BASE_RC, lyapunovSteps: 120 })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.rcSourceSessionId).toBe('test-session')
  })

  it('does not set rcSourceSessionId for brute_force source', () => {
    const session = makeSession('brute_force', BASE_RC)
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.rcSourceSessionId).toBeUndefined()
  })

  it('does not set rcSourceSessionId for continuation source', () => {
    const session = makeSession('continuation', { ...BASE_RC, bifurcationParam: 'a' })
    const result = buildCertifyRunConfig(session, [0.9, 1.1])
    expect(result.rcSourceSessionId).toBeUndefined()
  })
})

describe('certificate drill-down configs', () => {
  const certConfig: Record<string, unknown> = {
    ...BASE_RC,
    initialPoint: [0.2, 0.3],
    linkedBifurcationParams: ['b'],
    lyapunovSteps: 41,
    lyapunovIterations: 500,
    lyapunovTransient: 300,
    lyapunovPerturbation: 1e-7,
    lyapunovNeutralTolerance: 2e-3,
    lyapunovDivergenceCutoff: 100,
    gridXMin: -1,
    gridXMax: 1,
    gridXSteps: 12,
    gridYMin: -2,
    gridYMax: 2,
    gridYSteps: 14,
    basinsMaxPeriod: 9,
    basinsPrecision: 1e-5,
    basinsXIndex: 2,
    basinsYIndex: 3,
    basinsIcTemplate: [0, 0, 1],
    bfTransient: 120,
    ds: 0.01,
    dsmax: 0.04,
    dsmin: 1e-7,
    maxSteps: 700,
  }

  it('preserves the exact Lyapunov estimator settings', () => {
    const result = buildLyapunovDrillConfig(certConfig)
    expect(result).toMatchObject({
      paramMin: 0.8,
      paramMax: 1.2,
      initialPoint: [0.2, 0.3],
      lyapunovSteps: 41,
      lyapunovIterations: 500,
      lyapunovTransient: 300,
      lyapunovPerturbation: 1e-7,
      lyapunovNeutralTolerance: 2e-3,
      lyapunovDivergenceCutoff: 100,
    })
  })

  it('preserves basin axes, template, grid, budget, and linked representative parameters', () => {
    const result = buildBasinsDrillConfig(certConfig, 1.0)
    expect(result).toMatchObject({
      basinsBifParam: 1.0,
      gridXSteps: 12,
      gridYSteps: 14,
      basinsMaxPeriod: 9,
      basinsPrecision: 1e-5,
      basinsXIndex: 2,
      basinsYIndex: 3,
      basinsIcTemplate: [0, 0, 1],
      bfIterations: 200,
      analysisParams: { a: 1.0, b: 1.0 },
    })
  })

  it('targets only the evidence period in the atlas follow-up', () => {
    const result = buildAtlasWindowDrillConfig(certConfig, {
      paramMin: 0.9,
      paramMax: 1.0,
      period: 8,
    })
    expect(result.periods).toEqual([8])
    expect(result.atlasMaxPeriod).toBe(8)
    expect(result.paramMin).toBe(0.9)
    expect(result.paramMax).toBe(1.0)
    expect(result.dsmax).toBe(0.04)
  })

  it('pads one-sample stable evidence to a non-empty interval', () => {
    const result = buildAtlasWindowDrillConfig(certConfig, {
      paramMin: 1.1,
      paramMax: 1.1,
      period: 3,
    })
    expect(Number(result.paramMin)).toBeLessThan(1.1)
    expect(Number(result.paramMax)).toBeGreaterThan(1.1)
  })
})

// ─── certProvenance ─────────────────────────────────────────────────────────

describe('certProvenance', () => {
  it('returns null for no uiState', () => {
    expect(certProvenance(undefined)).toBeNull()
    expect(certProvenance(null)).toBeNull()
  })

  it('returns null when derivedFrom is absent', () => {
    expect(certProvenance({ foo: 'bar' })).toBeNull()
  })

  it('returns null for non-certificate derivedFrom', () => {
    expect(certProvenance({ derivedFrom: { kind: 'slice', sourceMapSessionId: 'x' } })).toBeNull()
  })

  it('extracts valid certificate provenance', () => {
    const prov = certProvenance({
      derivedFrom: {
        kind: 'robust-chaos-certificate',
        sourceSessionId: 'session-abc',
        sourceLabel: 'Atlas — Hénon map',
        sourceAnalysisType: 'atlas',
      },
    })
    expect(prov).not.toBeNull()
    expect(prov?.kind).toBe('robust-chaos-certificate')
    expect(prov?.sourceSessionId).toBe('session-abc')
    expect(prov?.sourceLabel).toBe('Atlas — Hénon map')
    expect(prov?.sourceAnalysisType).toBe('atlas')
  })

  it('returns null when required fields are missing', () => {
    expect(certProvenance({ derivedFrom: { kind: 'robust-chaos-certificate' } })).toBeNull()
  })
})
