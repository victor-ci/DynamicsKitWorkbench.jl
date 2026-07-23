import { describe, expect, it } from 'vitest'
import {
  fallbackInspectTab,
  resolveInspectTabs,
  resolveInspectTabTransition,
  type InspectorCapabilities,
} from '../inspect-tabs'

const branches: InspectorCapabilities = { producesBranches: true }
const refinement: InspectorCapabilities = {
  producesBranches: true,
  supportsRefinement: true,
}
const slice: InspectorCapabilities = { supportsSlice: true }
const renderOnly: InspectorCapabilities = {}
const branchInspector: InspectorCapabilities = { hasBranchInspector: true }

describe('resolveInspectTabs', () => {
  it.each([
    ['atlas', refinement, ['View', 'Branches', 'Refine', 'History']],
    ['continuation', branches, ['View', 'Branches', 'History']],
    ['brute_force', renderOnly, ['View', 'History']],
    ['lyapunov_diagram', renderOnly, ['View', 'History']],
    ['lyapunov_spectrum', renderOnly, ['View', 'History']],
    ['lyapunov_field', renderOnly, ['View', 'History']],
    ['phase_portrait', renderOnly, ['View', 'History']],
    ['power_spectrum', renderOnly, ['View', 'History']],
    ['collocation', renderOnly, ['View', 'History']],
    ['homoclinic', branchInspector, ['View', 'Branches', 'History']],
    ['skeleton', renderOnly, ['View', 'History']],
    ['basins', renderOnly, ['View', 'History']],
    ['bifurcation_map', slice, ['View', 'Slice', 'History']],
    ['codim2_curves', branchInspector, ['View', 'Branches', 'History']],
    ['branch_reachability', branchInspector, ['View', 'Branches', 'History']],
    ['tolerance_map', renderOnly, ['View', 'History']],
    ['robust_chaos', renderOnly, ['History']],
    ['chaos_design', renderOnly, ['History']],
  ])('%s exposes only meaningful tabs', (analysisType, capabilities, expected) => {
    expect(resolveInspectTabs({ analysisType, capabilities })).toEqual(expected)
  })

  it('honors the session refinement flag when catalog capabilities are absent', () => {
    expect(
      resolveInspectTabs({
        analysisType: 'imported_analysis',
        supportsRefinement: true,
      }),
    ).toEqual(['View', 'Refine', 'History'])
  })

  it('orders all capability-driven tabs consistently when every capability is enabled', () => {
    expect(
      resolveInspectTabs({
        analysisType: 'combined_analysis',
        capabilities: {
          producesBranches: true,
          supportsRefinement: true,
          supportsSlice: true,
        },
      }),
    ).toEqual(['View', 'Branches', 'Refine', 'Slice', 'History'])
  })

  it('shows Slice without Branches or Refine when slicing is the only capability', () => {
    expect(
      resolveInspectTabs({
        analysisType: 'slice_only_analysis',
        capabilities: { supportsSlice: true },
      }),
    ).toEqual(['View', 'Slice', 'History'])
  })

  it('uses conservative tabs for unknown and empty states', () => {
    expect(resolveInspectTabs({ analysisType: 'future_analysis' })).toEqual([
      'View',
      'History',
    ])
    expect(resolveInspectTabs({})).toEqual(['View', 'History'])
  })

  it.each([
    ['certificate', ['History']],
    ['lyapunov', ['View', 'History']],
    ['atlas', ['View', 'Branches', 'History']],
    ['basins', ['View', 'History']],
  ] as const)('maps %s evidence to read-only capabilities', (certificateView, expected) => {
    expect(
      resolveInspectTabs({
        analysisType: 'robust_chaos',
        certificateView,
      }),
    ).toEqual(expected)
  })
})

describe('fallbackInspectTab', () => {
  it('preserves an available active tab', () => {
    expect(fallbackInspectTab('Branches', ['View', 'Branches', 'History'])).toBe(
      'Branches',
    )
  })

  it('falls back to View when possible', () => {
    expect(fallbackInspectTab('Refine', ['View', 'History'])).toBe('View')
  })

  it('uses the first tab when View is unavailable', () => {
    expect(fallbackInspectTab('View', ['History'])).toBe('History')
  })

  it('uses View for an empty capability list', () => {
    expect(fallbackInspectTab('Branches', [])).toBe('View')
  })
})

describe('resolveInspectTabTransition', () => {
  it('opens View when entering an evidence view from the certificate report', () => {
    expect(
      resolveInspectTabTransition(
        'History',
        ['View', 'Branches', 'History'],
        'certificate',
        'atlas',
      ),
    ).toBe('View')
  })

  it('opens View when moving between evidence views', () => {
    expect(
      resolveInspectTabTransition(
        'History',
        ['View', 'History'],
        'atlas',
        'lyapunov',
      ),
    ).toBe('View')
  })

  it('preserves History after the evidence view has already been entered', () => {
    expect(
      resolveInspectTabTransition(
        'History',
        ['View', 'Branches', 'History'],
        'atlas',
        'atlas',
      ),
    ).toBe('History')
  })

  it('uses normal fallback when an evidence view has no View tab', () => {
    expect(
      resolveInspectTabTransition(
        'View',
        ['History'],
        'certificate',
        'atlas',
      ),
    ).toBe('History')
  })
})
