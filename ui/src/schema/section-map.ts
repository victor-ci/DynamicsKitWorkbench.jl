/** Presentation metadata for the option schema: section titles/order per
 * descriptor `group`, static options for selects whose choices live in the
 * legacy markup rather than the schema, and the keys whose options derive
 * from the selected system's parameter list. */

// Section titles name the CONCERN the fields govern, not the analysis that
// owns them (the analysis is already selected above): the sweep resolution,
// the parameter plane, the state-space grid. Field labels inside rely on
// these headings for context, so rename both together.
export const SECTION_ORDER: { group: string; title: string }[] = [
  { group: 'analysis', title: 'Analysis parameters' },
  { group: 'skeleton', title: 'Skeleton & seeding' },
  { group: 'atlas', title: 'Windows & recovery' },
  { group: 'continuation', title: 'Continuation numerics' },
  { group: 'collocation', title: 'Orbit collocation' },
  { group: 'homoclinic', title: 'Connecting-orbit locus' },
  { group: 'brute_force', title: 'Parameter sweep' },
  { group: 'lyapunov', title: 'Exponent sweep' },
  { group: 'codim2', title: 'Curve tracing' },
  { group: 'spectrum', title: 'Signal & FFT' },
  { group: 'basins', title: 'State-space grid' },
  { group: 'map', title: 'Parameter plane' },
  { group: 'branch_reachability', title: 'Seed grid & knots' },
  { group: 'tolerance_map', title: 'Tolerance & sampling' },
  { group: 'phase', title: 'Trajectory & section' },
  { group: 'chaos_design', title: 'Design target & search' },
  { group: 'robust_chaos', title: 'Certificate thresholds' },
  { group: 'solver', title: 'Solver & tolerances' },
]

export function sectionTitle(group: string): string {
  return SECTION_ORDER.find((s) => s.group === group)?.title ?? group
}

/** Options the legacy UI hard-codes in index.html instead of the schema. */
export const STATIC_SELECT_OPTIONS: Record<string, { value: string; label: string }[]> = {
  solver: [
    { value: 'auto', label: 'Auto' },
    { value: 'tsit5', label: 'Tsit5' },
    { value: 'rosenbrock23', label: 'Rosenbrock23' },
  ],
  mapSeedMode: [
    { value: 'fixed', label: 'Fixed initial condition' },
    { value: 'neighbor_full', label: 'Neighbor continuation — full transient' },
    { value: 'neighbor_accelerated', label: 'Neighbor continuation — accelerated transient' },
  ],
}

/** Schema keys that stay in run payloads but never render in Configure:
 * `threaded` is owned by Settings → Compute defaults (a per-run field would
 * duplicate it), `cacheSalt` is a scripting concern with no UI value, and
 * `rcSourceSessionId` is set programmatically when staging a certificate from
 * a compatible source session and has no user-editable representation. The
 * `br`/`tmSourceSessionId` keys are the same programmatic-provenance concern for
 * the two derived analyses (set when staging basin reachability / a tolerance
 * map from a source session). */
export const HIDDEN_OPTION_KEYS = new Set([
  'threaded',
  'cacheSalt',
  'rcSourceSessionId',
  'brSourceSessionId',
  'tmSourceSessionId',
  'homoclinicSourceSessionId',
])

/** Selects whose options are the selected system's parameter names. */
export const PARAM_SELECT_KEYS = new Set(['bifurcationParam', 'homoclinicParam', 'mapAParam', 'mapBParam', 'cdDesignParam', 'filippovPrimaryParam', 'filippovSecondaryParam'])

/** Multi-selects offering the system's parameter names minus the linked
 * primary parameter (a parameter cannot be linked to itself). */
export const PARAM_MULTI_SELECT_PRIMARY: Record<string, string> = {
  linkedBifurcationParams: 'bifurcationParam',
  mapALinkedParams: 'mapAParam',
  mapBLinkedParams: 'mapBParam',
}
