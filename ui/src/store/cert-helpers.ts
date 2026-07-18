/** Pure helpers for certification eligibility and carried run config.
 * No store imports — safe to unit-test without a DOM environment. */

import type { SessionPayload } from '../api/types'
import type { PlotViewState } from './plot-view'

/** Analysis types for which "Certify this region" is offered (1D parameter sweeps). */
export const CERTIFY_ELIGIBLE_ANALYSES = new Set(['atlas', 'lyapunov_diagram', 'brute_force', 'continuation'])

/**
 * Returns true when the session is a completed 1D analysis that can be
 * contextually certified: atlas, lyapunov_diagram, brute_force, or
 * continuation (only when its sweep axis is the bifurcation parameter axis).
 */
export function certifyEligible(
  session: SessionPayload | null,
  parameterAxisVisible = true,
): boolean {
  if (!session) return false
  if (!CERTIFY_ELIGIBLE_ANALYSES.has(session.analysisType)) return false
  if (!parameterAxisVisible) return false
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  // continuation is only eligible when bifurcationParam is set (1D sweep).
  if (session.analysisType === 'continuation') {
    const bp = rc.bifurcationParam
    return typeof bp === 'string' && bp.length > 0
  }
  return true
}

/**
 * Resolve the visible parameter interval from the current x-axis zoom,
 * clamped to the session's stored [paramMin, paramMax].
 * A missing/non-finite zoom falls back to the stored interval; null means the
 * stored parameter interval itself is missing or non-finite.
 */
export function visibleParamInterval(
  session: SessionPayload,
  view: Pick<PlotViewState, 'x'>,
  parameterAxisVisible = true,
): [number, number] | null {
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const storedMin = typeof rc.paramMin === 'number' && Number.isFinite(rc.paramMin) ? rc.paramMin : null
  const storedMax = typeof rc.paramMax === 'number' && Number.isFinite(rc.paramMax) ? rc.paramMax : null
  if (storedMin === null || storedMax === null) return null

  const [viewLo, viewHi] = parameterAxisVisible ? (view.x ?? [null, null]) : [null, null]
  if (viewLo !== null && viewHi !== null && Number.isFinite(viewLo) && Number.isFinite(viewHi) && viewHi > viewLo) {
    const lo = Math.max(storedMin, Math.min(viewLo, viewHi))
    const hi = Math.min(storedMax, Math.max(viewLo, viewHi))
    if (hi > lo) return [lo, hi]
  }
  return [storedMin, storedMax]
}

/** Build the carried run config for staging a robust_chaos certificate from a
 * completed source session. Carries interval, sampling, and solver settings.
 * Sets `rcSourceSessionId` only for analysis types whose result can be directly
 * reused now (atlas and lyapunov_diagram); brute_force and continuation are
 * eligible launch points but do not claim layer reuse. */
export function buildCertifyRunConfig(
  session: SessionPayload,
  interval: [number, number],
): Record<string, unknown> {
  const rc = (session.runConfig as Record<string, unknown>) ?? {}
  const [paramMin, paramMax] = interval
  const carried: Record<string, unknown> = {
    analysisParams: rc.analysisParams,
    bifurcationParam: rc.bifurcationParam,
    linkedBifurcationParams: rc.linkedBifurcationParams,
    initialPoint: rc.initialPoint,
    paramMin,
    paramMax,
    // Solver / tolerance carry-over
    solver: rc.solver,
    reltol: rc.reltol,
    abstol: rc.abstol,
    minCrossingTime: rc.minCrossingTime,
    lyapunovPerturbation: rc.lyapunovPerturbation,
    lyapunovNeutralTolerance: rc.lyapunovNeutralTolerance,
    lyapunovDivergenceCutoff: rc.lyapunovDivergenceCutoff,
    basinsXIndex: rc.basinsXIndex,
    basinsYIndex: rc.basinsYIndex,
    basinsIcTemplate: rc.basinsIcTemplate,
    // Brute-force / atlas sampling settings carry from atlas or brute_force sessions.
    ...(session.analysisType === 'atlas' || session.analysisType === 'brute_force'
      ? { bfSteps: rc.bfSteps, bfIterations: rc.bfIterations, bfTransient: rc.bfTransient }
      : {}),
    // Atlas/continuation requested periods become the certificate's low-period ceiling.
    ...(session.analysisType === 'atlas' || session.analysisType === 'continuation'
      ? { atlasMaxPeriod: requestedMaxPeriod(rc.periods) ?? rc.atlasMaxPeriod }
      : {}),
    // Lyapunov settings carry from lyapunov_diagram sessions.
    ...(session.analysisType === 'lyapunov_diagram'
      ? {
          lyapunovSteps: rc.lyapunovSteps,
          lyapunovIterations: rc.lyapunovIterations,
          lyapunovTransient: rc.lyapunovTransient,
        }
      : {}),
    // Continuation step settings carry when staging from a continuation session.
    ...(session.analysisType === 'continuation'
      ? { ds: rc.ds, dsmax: rc.dsmax, dsmin: rc.dsmin, maxSteps: rc.maxSteps }
      : {}),
    // Source session ID for layer reuse: only atlas and lyapunov_diagram can have their
    // result reused inside the certificate right now.  Brute-force and continuation are
    // eligible launch points but cannot supply the atlas reconnaissance or Lyapunov sweep.
    ...(session.analysisType === 'atlas' || session.analysisType === 'lyapunov_diagram'
      ? { rcSourceSessionId: session.id }
      : {}),
  }
  // Drop undefined/null values so the server uses schema defaults for missing keys.
  return Object.fromEntries(Object.entries(carried).filter(([, v]) => v !== undefined && v !== null))
}

function requestedMaxPeriod(raw: unknown): number | undefined {
  const values = Array.isArray(raw)
    ? raw
    : typeof raw === 'string'
      ? raw.split(/[,\s]+/)
      : []
  const periods = values
    .map((value) => Number(value))
    .filter((value) => Number.isInteger(value) && value > 0)
  return periods.length > 0 ? Math.max(...periods) : undefined
}

const COMMON_DRILL_KEYS = [
  'analysisParams',
  'bifurcationParam',
  'linkedBifurcationParams',
  'initialPoint',
  'solver',
  'reltol',
  'abstol',
  'minCrossingTime',
] as const

function carryKeys(
  source: Record<string, unknown>,
  keys: readonly string[],
): Record<string, unknown> {
  return Object.fromEntries(
    keys
      .map((key) => [key, source[key]] as const)
      .filter(([, value]) => value !== undefined && value !== null),
  )
}

/** Carry a certificate's exact largest-exponent settings into an inspectable sweep. */
export function buildLyapunovDrillConfig(
  rc: Record<string, unknown>,
): Record<string, unknown> {
  return {
    ...carryKeys(rc, COMMON_DRILL_KEYS),
    ...carryKeys(rc, [
      'paramMin',
      'paramMax',
      'lyapunovSteps',
      'lyapunovIterations',
      'lyapunovTransient',
      'lyapunovPerturbation',
      'lyapunovNeutralTolerance',
      'lyapunovDivergenceCutoff',
    ]),
  }
}

/** Carry the certificate's exact initial-condition plane into a basin-map run. */
export function buildBasinsDrillConfig(
  rc: Record<string, unknown>,
  basinParam: number | undefined,
): Record<string, unknown> {
  const analysisParams = {
    ...((rc.analysisParams as Record<string, unknown> | undefined) ?? {}),
  }
  if (basinParam !== undefined && Number.isFinite(basinParam)) {
    const primary = typeof rc.bifurcationParam === 'string' ? rc.bifurcationParam : null
    const linked = Array.isArray(rc.linkedBifurcationParams)
      ? rc.linkedBifurcationParams.filter((value): value is string => typeof value === 'string')
      : []
    if (primary) analysisParams[primary] = basinParam
    for (const name of linked) analysisParams[name] = basinParam
  }
  return {
    ...carryKeys(rc, COMMON_DRILL_KEYS),
    analysisParams,
    ...carryKeys(rc, [
      'gridXMin',
      'gridXMax',
      'gridXSteps',
      'gridYMin',
      'gridYMax',
      'gridYSteps',
      'basinsMaxPeriod',
      'basinsPrecision',
      'basinsXIndex',
      'basinsYIndex',
      'basinsIcTemplate',
      'bfIterations',
    ]),
    ...(basinParam !== undefined && Number.isFinite(basinParam)
      ? { basinsBifParam: basinParam }
      : {}),
  }
}

export interface StableWindowDrill {
  paramMin: number
  paramMax: number
  period: number
}

function paddedWindowInterval(
  rc: Record<string, unknown>,
  window: StableWindowDrill,
): [number, number] {
  let lo = Math.min(window.paramMin, window.paramMax)
  let hi = Math.max(window.paramMin, window.paramMax)
  if (hi > lo) return [lo, hi]

  const sourceMin = typeof rc.paramMin === 'number' ? rc.paramMin : lo - 1
  const sourceMax = typeof rc.paramMax === 'number' ? rc.paramMax : hi + 1
  const sourceSpan = Math.max(sourceMax - sourceMin, 0)
  const pad = Math.max(sourceSpan * 0.01, Math.max(Math.abs(lo), 1) * 1e-6)
  lo = Math.max(sourceMin, lo - pad)
  hi = Math.min(sourceMax, hi + pad)
  if (hi <= lo) {
    lo = window.paramMin - pad
    hi = window.paramMax + pad
  }
  return [lo, hi]
}

/** Narrow an atlas follow-up to one stable-evidence period and a non-empty interval. */
export function buildAtlasWindowDrillConfig(
  rc: Record<string, unknown>,
  window: StableWindowDrill,
): Record<string, unknown> {
  const [paramMin, paramMax] = paddedWindowInterval(rc, window)
  return {
    ...carryKeys(rc, COMMON_DRILL_KEYS),
    ...carryKeys(rc, [
      'bfSteps',
      'bfIterations',
      'bfTransient',
      'ds',
      'dsmax',
      'dsmin',
      'maxSteps',
    ]),
    paramMin,
    paramMax,
    periods: [window.period],
    atlasMaxPeriod: window.period,
  }
}

/** Certificate provenance extracted from a session's uiState.derivedFrom. */
export interface CertProvenance {
  kind: 'robust-chaos-certificate'
  sourceSessionId: string
  sourceLabel: string
  sourceAnalysisType: string
}

/** Extract certificate provenance from a session's uiState if present. */
export function certProvenance(uiState: unknown): CertProvenance | null {
  const df = (uiState as { derivedFrom?: unknown } | undefined)?.derivedFrom
  if (!df || typeof df !== 'object') return null
  const d = df as Record<string, unknown>
  if (d.kind !== 'robust-chaos-certificate') return null
  if (typeof d.sourceSessionId !== 'string' || typeof d.sourceLabel !== 'string') return null
  return {
    kind: 'robust-chaos-certificate',
    sourceSessionId: d.sourceSessionId,
    sourceLabel: d.sourceLabel,
    sourceAnalysisType: typeof d.sourceAnalysisType === 'string' ? d.sourceAnalysisType : 'unknown',
  }
}
