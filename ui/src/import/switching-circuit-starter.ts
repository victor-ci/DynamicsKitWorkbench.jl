// Pure helper module for the switching-circuit starter template.
// No DOM, no store reads — all values are plain constants and functions.

export const STARTER_FILENAME = 'generated_buck.jl'
export const STARTER_MANIFEST_FILENAME = 'model.json'
export const STARTER_CONSTRUCTOR_NAME = 'GeneratedBuck'
export const STARTER_LABEL = 'Generated buck converter'
export const STARTER_DESCRIPTION =
  'Current-mode controlled buck converter — 2-mode piecewise-linear stroboscopic map. ' +
  'Sweep Iref or Ein to observe switching bifurcations.'

// Complete Julia source using only symbols available to imported modules:
// DynamicsKit (AffineModeSpec, SwitchingCircuitDescription, switching_map, SwitchingEvent)
// and StaticArrays (SA[...]).
export const STARTER_SOURCE = `\
# Current-mode controlled buck converter — 2-mode piecewise-linear stroboscopic map.
#
# State:      x = [V, I]       (capacitor voltage [V], inductor current [A])
# Parameters: Iref (peak current reference [A]), Ein (input voltage [V])
# Topology:   R, L, C, T — fixed at construction time, not swept directly.
#
# The switch time t_sw = L*(Iref - I)/(Ein - V) is algebraic and depends on
# both the current state and the parameters.
using DynamicsKit, StaticArrays

function GeneratedBuck(;
    R::Float64 = 1.6,       # load resistance [Ω]
    L::Float64 = 2.2e-6,    # inductance [H]
    C::Float64 = 39.1e-6,   # capacitance [F]
    T::Float64 = 2e-6,      # switching period [s]
)
    (R > 0 && L > 0 && C > 0 && T > 0) ||
        throw(ArgumentError("R, L, C, and T must be positive."))

    A = @SMatrix [-1/(R*C)  1/C;
                  -1/L      0.0]
    b_on = p -> @SVector [0.0, p[2] / L]
    b_off = @SVector [0.0, 0.0]

    raw_switch_time = (x, p) -> begin
        denominator = p[2] - x[1]
        iszero(denominator) ? Inf : L * (p[1] - x[2]) / denominator
    end
    enforce_threshold = (x_flow, p) -> @SVector [x_flow[1], p[1]]
    event = SwitchingEvent(
        "switch-time-period-border",
        (x, p) -> raw_switch_time(x, p) - T;
        description = "Switching time reaches the clock period.",
        tolerance = 1e-9,
        scale = T,
    )

    mode_on = AffineModeSpec(
        A,
        b_on;
        duration = raw_switch_time,
        boundary = enforce_threshold,
        events = [event],
    )
    mode_off = AffineModeSpec(A, b_off)

    desc = SwitchingCircuitDescription(
        (mode_on, mode_off),
        T;
        param_names = [:Iref, :Ein],
        name = "Generated buck converter",
    )
    return switching_map(desc)
end
`

const STARTER_PARAMETER_DOCS = {
  Iref: 'Reference current threshold that ends the switch-on mode.',
  Ein: 'Input voltage applied during the switch-on mode.',
}

const STARTER_ANALYSIS_DEFAULTS = {
  analysisParams: { Iref: 0.8, Ein: 10.0 },
  bifurcationParam: 'Iref',
  paramMin: 0.2,
  paramMax: 1.2,
  periods: [1, 2, 3],
  skeletonParam: 0.8,
  skeletonParams: [0.6, 0.8, 1.0],
  searchMin: [0.0, 0.0],
  searchMax: [20.0, 5.0],
  bfSteps: 120,
  bfIterations: 240,
  bfTransient: 180,
  mapAParam: 'Iref',
  mapBParam: 'Ein',
  mapAMin: 0.3,
  mapAMax: 1.2,
  mapASteps: 30,
  mapBMin: 8.0,
  mapBMax: 16.0,
  mapBSteps: 24,
}

function keepsStarterParameterNames(source: string): boolean {
  const match = /param_names\s*=\s*\[([\s\S]*?)\]/.exec(source)
  if (!match) return false
  const names = match[1]
    .split(',')
    .map((entry) => entry.trim())
    .filter(Boolean)
    .map((entry) => /^:([A-Za-z_]\w*)$/.exec(entry)?.[1])
  return (
    names.length === 2 &&
    names.every((name): name is string => name !== undefined) &&
    new Set(names).size === 2 &&
    names.includes('Iref') &&
    names.includes('Ein')
  )
}

/** Build the upload payload for the switching-circuit starter.
 *  Blank metadata is omitted from both the request and companion manifest. */
export function buildSwitchingCircuitUploadPayload({
  source = STARTER_SOURCE,
  constructorName = STARTER_CONSTRUCTOR_NAME,
  label = '',
  description = '',
  constructorKwargs = {} as Record<string, unknown>,
} = {}) {
  const normalizedConstructorName = constructorName.trim()
  const normalizedLabel = label.trim()
  const normalizedDescription = description.trim()
  const keepsStarterParameters = keepsStarterParameterNames(source)
  const manifest = {
    sourceFile: STARTER_FILENAME,
    ...(normalizedConstructorName ? { constructorName: normalizedConstructorName } : {}),
    ...(normalizedLabel ? { label: normalizedLabel } : {}),
    ...(normalizedDescription ? { description: normalizedDescription } : {}),
    constructorKwargs,
    supportedAnalyses: [
      'continuation',
      'atlas',
      'brute_force',
      'skeleton',
      'basins',
      'bifurcation_map',
    ],
    ...(keepsStarterParameters
      ? {
          parameterDocs: STARTER_PARAMETER_DOCS,
          analysisDefaults: STARTER_ANALYSIS_DEFAULTS,
        }
      : {}),
  }
  return {
    files: [
      { name: STARTER_FILENAME, content: source },
      { name: STARTER_MANIFEST_FILENAME, content: JSON.stringify(manifest, null, 2) },
    ],
    constructorName: normalizedConstructorName || undefined,
    label: normalizedLabel || undefined,
    description: normalizedDescription || undefined,
    constructorKwargs,
  }
}
