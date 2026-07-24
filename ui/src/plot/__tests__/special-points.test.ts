import { describe, expect, it } from 'vitest'
import {
  borderCollisionPresentation,
  knownBorderCollisionScenarios,
  knownBorderCollisionStatuses,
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

describe('borderCollisionPresentation', () => {
  const scenarioCase = (scenario: string, extra: Record<string, unknown> = {}) =>
    borderCollisionPresentation({
      type: 'bcb',
      scenario,
      status: 'ok',
      classification: { scenario, status: 'ok', inference: `${scenario} inference`, ...extra },
    })

  it('presents a filled, colored marker for a persistence scenario', () => {
    const p = scenarioCase('persistence')
    expect(p.symbol).toBe('hexagram')
    expect(p.color).toBe('#38bdf8')
    expect(p.ok).toBe(true)
    expect(p.companion).toBe(false)
    expect(p.scenarioLabel).toBe('Persistence')
    expect(p.statusLabel).toBe('ok')
    expect(p.label).toBe('BCB · Persistence')
    expect(p.summary).toBe('Persistence')
    expect(p.inference).toBe('persistence inference')
  })

  it('presents a nonsmooth-fold scenario with its own semantic color', () => {
    const p = scenarioCase('nonsmooth_fold')
    expect(p.color).toBe('#fb7185')
    expect(p.scenarioLabel).toBe('Nonsmooth fold')
    expect(p.label).toBe('BCB · Nonsmooth fold')
    expect(p.companion).toBe(false)
  })

  it('marks companion-cycle scenarios with a companion indicator', () => {
    const persistence = scenarioCase('persistence_with_companion_cycle', {
      companionExists: true,
    })
    expect(persistence.companion).toBe(true)
    expect(persistence.color).toBe('#818cf8')
    expect(persistence.scenarioLabel).toBe('Persistence + companion cycle')
    expect(persistence.summary).toBe('Persistence + companion cycle · companion cycle')

    const fold = scenarioCase('nonsmooth_fold_with_companion_cycle')
    expect(fold.companion).toBe(true)
    expect(fold.color).toBe('#f472b6')
    expect(fold.scenarioLabel).toBe('Nonsmooth fold + companion cycle')
  })

  it('detects a companion cycle from the classification flag alone', () => {
    const p = borderCollisionPresentation({
      scenario: 'persistence',
      status: 'ok',
      classification: { companionExists: true },
    })
    expect(p.companion).toBe(true)
  })

  it.each([
    ['unavailable', 'unavailable'],
    ['degenerate', 'degenerate'],
    ['noncontinuous', 'noncontinuous'],
    ['nontransversal', 'nontransversal'],
    ['multiple_border_phases', 'multiple border phases'],
  ])('opens the marker and labels non-ok status %s explicitly', (status, statusLabel) => {
    const p = borderCollisionPresentation({
      type: 'bcb',
      scenario: 'undetermined',
      status,
      classification: { scenario: 'undetermined', status },
    })
    expect(p.ok).toBe(false)
    expect(p.statusLabel).toBe(statusLabel)
    expect(p.label).toBe(`BCB · ${statusLabel}`)
    expect(p.summary).toContain(statusLabel)
    // Never fabricate a confirmed scenario for a non-ok classification.
    expect(p.label).not.toContain('Persistence')
    expect(p.label).not.toContain('Nonsmooth fold')
  })

  it('defaults a missing status to unavailable and tolerates empty input', () => {
    const p = borderCollisionPresentation({ scenario: 'persistence' })
    expect(p.statusKey).toBe('unavailable')
    expect(p.ok).toBe(false)
    const empty = borderCollisionPresentation(null)
    expect(empty.statusKey).toBe('unavailable')
    expect(empty.scenarioLabel).toBe('Border collision')
  })

  it('exposes the recognized scenario and status vocabularies', () => {
    expect(knownBorderCollisionScenarios()).toContain('persistence')
    expect(knownBorderCollisionScenarios()).toContain('nonsmooth_fold_with_companion_cycle')
    expect(knownBorderCollisionStatuses()).toContain('multiple_border_phases')
  })
})
