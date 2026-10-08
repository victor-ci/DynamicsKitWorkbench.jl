"""
Compute-backend `select` options for the `computeBackend` run-config field: CPU and Auto are
always offered, followed by every GPU vendor `available_gpu_backends()` reports right now. Present-
only, never a disabled affordance — a vendor whose extension is not loaded (or, like Metal, is
loaded but never reports a usable device) simply does not appear, so an explicit choice always maps
to a real, currently-usable backend.
"""
function _workbench_compute_backend_options()
    options = Dict{String, Any}[
        Dict("value" => "cpu", "label" => "CPU"),
        Dict("value" => "auto", "label" => "Auto (GPU if available)")
    ]
    for vendor in available_gpu_backends()
        push!(options, Dict("value" => String(vendor), "label" => uppercase(String(vendor))))
    end
    return options
end

# CPU is the schema fallback (used only where the client's persisted Settings default is not in
# play, e.g. schemaDefaultRunConfig in isolation); the client always layers its own "Use GPU when
# available" preference over this the same way it does for `threaded` (see systemDefaults() in
# ui/src/store/config.ts).
_workbench_default_compute_backend() = "cpu"

"""
Runtime GPU capability, published alongside the option schema in `GET /api/analyses` so Settings can
show honest availability copy without a dedicated route. `availableGpuBackends` mirrors
`available_gpu_backends()` — empty on a CPU-only install/session, or when no loaded vendor extension
reports a usable device (e.g. Metal, which has no double-precision hardware to run this library's
FP64-validated closures on).
"""
function _workbench_compute_capabilities()
    backends = available_gpu_backends()
    Dict(
        "availableGpuBackends" => String.(backends),
        "gpuAvailable" => !isempty(backends)
    )
end

"""
Whether the `computeBackend` field is offered for `(analysis_type, system_kind)` — mirrors the
client's `optionDescriptorApplies` (ui/src/schema/schema-utils.ts) against the same option-schema
`appliesTo`/`systemKinds` metadata, server-side, so a value that could never have reached this
analysis/system-kind combination through Configure can be recognized and normalized away wherever
`run_config` is merged/hashed (see `_workbench_normalize_compute_backend`) — reading the live
schema instead of hand-listing analysis ids again keeps this in lockstep with the descriptors below
without a second, driftable list of eligible analyses.
"""
function _workbench_compute_backend_applies(analysis_type::AbstractString, system_kind::AbstractString)
    for descriptor in _workbench_analysis_option_schema()
        get(descriptor, "key", nothing) == "computeBackend" || continue
        analysis_type in get(descriptor, "appliesTo", String[]) || continue
        kinds = get(descriptor, "systemKinds", nothing)
        (isnothing(kinds) || isempty(kinds) || system_kind in kinds) && return true
    end
    return false
end

"""
Normalize `run_config["computeBackend"]` to the schema default ("cpu") when `(analysis_type,
system_kind)` has no matching `computeBackend` descriptor. A run/preset/session can legitimately
carry an explicit vendor pick from a *different*, GPU-eligible analysis on the same system (the
field is seeded once per system, not reset on every analysis switch — see `systemDefaults()` in
ui/src/store/config.ts); left unnormalized, that leftover value would otherwise reach an ineligible
analysis's merged run config and result-cache key unchanged, fragmenting the cache and reaching
`_workbench_compute_backend` for an analysis that never offers the field. Applied once where
`run_config` is merged/hashed, this replaces the analysis-specific "force cpu" workaround
`_run_codim2_analysis` used to need for exactly this leftover-value case.
"""
function _workbench_normalize_compute_backend(analysis_type::AbstractString, system_kind::AbstractString,
                                              run_config::AbstractDict{<:AbstractString, <:Any})
    haskey(run_config, "computeBackend") || return run_config
    _workbench_compute_backend_applies(analysis_type, system_kind) && return run_config
    normalized = copy(run_config)
    normalized["computeBackend"] = "cpu"
    return normalized
end

const _LYAPUNOV_METHOD_VALUES = ("auto", "variational", "two_trajectory")

function _workbench_lyapunov_method(run_config::AbstractDict{<:AbstractString, <:Any})
    raw_method = _as_string(get(run_config, "mapLyapunovMethod", "auto"), "auto")
    raw_method in _LYAPUNOV_METHOD_VALUES || error(
        "Unknown mapLyapunovMethod value $(repr(raw_method)). " *
        "Use one of: $(join(_LYAPUNOV_METHOD_VALUES, ", ")).")
    return Symbol(raw_method)
end

"""
Whether the `mapLyapunovMethod` field is offered for `(analysis_type, system_kind)` — mirrors the
client's `optionDescriptorApplies` against the schema descriptor above. Applied during run-config
merging so a leftover value from a continuous lyapunov_field run cannot reach a discrete-map or
non-lyapunov_field run's merged config or cache key unchanged.
"""
function _workbench_lyapunov_method_applies(analysis_type::AbstractString, system_kind::AbstractString)
    for descriptor in _workbench_analysis_option_schema()
        get(descriptor, "key", nothing) == "mapLyapunovMethod" || continue
        analysis_type in get(descriptor, "appliesTo", String[]) || continue
        kinds = get(descriptor, "systemKinds", nothing)
        (isnothing(kinds) || isempty(kinds) || system_kind in kinds) && return true
    end
    return false
end

"""
Normalize `run_config["mapLyapunovMethod"]` to the schema default ("auto") when
`(analysis_type, system_kind)` has no matching `mapLyapunovMethod` descriptor. Mirrors the
`_workbench_normalize_compute_backend` pattern to prevent leftover continuous-lyapunov_field
values from fragmenting cache keys or reaching ineligible analyses.
"""
function _workbench_normalize_lyapunov_method(analysis_type::AbstractString, system_kind::AbstractString,
                                              run_config::AbstractDict{<:AbstractString, <:Any})
    haskey(run_config, "mapLyapunovMethod") || return run_config
    _workbench_lyapunov_method_applies(analysis_type, system_kind) && return run_config
    normalized = copy(run_config)
    normalized["mapLyapunovMethod"] = "auto"
    return normalized
end

"""Supported analysis presets shown in the UI. Atlas is first so the UI
defaults to it on initial load."""
function _workbench_analysis_specs()
    specs = [
        Dict(
            "id" => "atlas",
            "label" => "Branch atlas",
            "description" => "Uses a brute-force reconnaissance sweep to discover likely periodic windows, recover local periodic seeds, continue distinct branches, and adaptively refine unresolved gaps. Default analysis.",
            "supportsRefinement" => true,
            "capabilities" => Dict(
                "plotKind" => "overlay",
                "producesBranches" => true,
                "supportsRefinement" => true,
                "supportsSlice" => false,
                "viewToggles" => ["atlasWindows", "atlasGaps", "atlasSeedPoints"]
            )
        ),
        Dict(
            "id" => "continuation",
            "label" => "Continuation",
            "description" => "Runs continuation from periodic skeleton seeds without recomputing a fresh brute-force diagram.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "overlay",
                "producesBranches" => true,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "brute_force",
            "label" => "Bifurcation diagram",
            "description" => "Sweeps one bifurcation parameter and records the observed attractor points.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "lyapunov_diagram",
            "label" => "Lyapunov diagram",
            "description" => "Sweeps one bifurcation parameter and estimates the largest Lyapunov exponent at each sample.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "lyapunov_spectrum",
            "label" => "Lyapunov spectrum",
            "description" => "Estimates the full Lyapunov spectrum (Benettin/QR, tangent-space) at the fixed analysis-parameter point and shows each exponent's finite-time convergence toward its reported value.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "lyapunov_field",
            "label" => "Lyapunov field",
            "description" => "Sweeps two parameters directly and estimates the largest Lyapunov exponent at each grid cell without first running period classification.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "hasBranchInspector" => true,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[],
                "gpuCapable" => true
            )
        ),
        Dict(
            "id" => "codim2_curves",
            "label" => "Codim-2 curves",
            "description" => "Overlays traced codimension-2 bifurcation curves on a 2D parameter heatmap base.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "phase_portrait",
            "label" => "Phase portrait",
            "description" => "Integrates a fixed-parameter continuous system and plots the trajectory tail with Poincaré section crossings.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "phase_portrait",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "power_spectrum",
            "label" => "Power spectrum",
            "description" => "Integrates a continuous system at one or more parameter values and plots the retained time tail beside its one-sided FFT power spectrum.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "spectrum",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "filippov_grazing",
            "label" => "Filippov grazing",
            "description" => "Detects flow-side tangencies to a declared switching guard, and can trace a two-parameter grazing locus by slicing the guard margin. Degenerate tangencies are reported explicitly.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "filippov",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "collocation",
            "label" => "Collocation orbits",
            "description" => "Continues the full time-parameterized periodic orbit and its period as an orthogonal-collocation boundary-value problem (an alternative to return-map shooting), plotting orbit amplitude against the continuation parameter with return-map stability.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "skeleton",
            "label" => "Periodic skeleton",
            "description" => "Finds periodic orbits at a fixed parameter value using Newton iteration from a seed grid.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "basins",
            "label" => "Basins of attraction",
            "description" => "Builds an initial-condition grid and colors each point by the detected periodicity of the resulting attractor.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[],
                "gpuCapable" => true
            )
        ),
        Dict(
            "id" => "bifurcation_map",
            "label" => "Bifurcation map",
            "description" => "Sweeps two parameters simultaneously and records the detected periodicity across the parameter plane.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => true,
                "viewToggles" => String[],
                "gpuCapable" => true
            )
        ),
        Dict(
            "id" => "robust_chaos",
            "label" => "Robust-chaos certificate",
            "description" => "Runs Lyapunov sampling, branch-atlas search, and basin classification over a parameter interval, then issues a bounded certificate: :certified (all three evidence layers passed), :fragile (contrary evidence), or :inconclusive (insufficient coverage). Bounded to the configured sampling depths — not a mathematical proof.",
            "supportsRefinement" => false,
            "entryPoint" => "derived",
            "capabilities" => Dict(
                "plotKind" => "certificate",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "robust_chaos_region",
            "label" => "Robust-chaos regions",
            "description" => "Staged from a completed 2D map: certifies connected operating-plane regions by composing adaptive map discovery, Lyapunov-field coverage, atlas slices, basin knots, and boundary-margin evidence. Bounded to the configured grid, budgets, and searched periods.",
            "supportsRefinement" => false,
            "entryPoint" => "derived",
            "capabilities" => Dict(
                "plotKind" => "regionCertificate",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "branch_reachability",
            "label" => "Basin reachability",
            "description" => "Staged from a completed continuation or branch-atlas run: at each parameter knot it seeds a grid of initial conditions and reports, per source branch, the fraction of seeds that converge to that branch (its basin reachability), alongside a full seven-category census (matched / unmatched / aperiodic / diverged / unresolved / stability-mismatch / outside-coverage). Render-only; a multistability-aware view of the source branches, not a new continuation.",
            "supportsRefinement" => false,
            "entryPoint" => "derived",
            "capabilities" => Dict(
                "plotKind" => "reachability",
                "producesBranches" => false,
                "hasBranchInspector" => true,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "tolerance_map",
            "label" => "Tolerance regime map",
            "description" => "Staged from a completed 2D bifurcation map: propagates independent component tolerances on the two plane parameters through the fixed classified-map surrogate (Monte-Carlo, nearest physical-cell lookup — never model reruns). Reports nominal-regime probability, dominant regime and its probability, entropy, and unknown / out-of-domain mass as switchable heatmap views. A finite surrogate estimate, not a closed-form tolerance proof.",
            "supportsRefinement" => false,
            "entryPoint" => "derived",
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        )
    ]
    push!(specs, Dict(
        "id" => "homoclinic",
        "label" => "Homoclinic locus",
        "description" => "Staged from a completed collocation run: reuses its stored longest-return-time orbit and continues the saddle-loop connection in a second parameter with projection boundary conditions.",
        "supportsRefinement" => false,
        "entryPoint" => "derived",
        "capabilities" => Dict(
            "plotKind" => "scatter",
            "producesBranches" => false,
            "hasBranchInspector" => true,
            "supportsRefinement" => false,
            "supportsSlice" => false,
            "viewToggles" => String[]
        )
    ))
    push!(specs, Dict(
        "id" => "chaos_design",
        "label" => "Chaos source design",
        "description" => "Searches one design parameter for values that satisfy a target operating-band robust-chaos specification with prescribed signal amplitude and spectral flatness. Runs a bounded deterministic coarse-to-fine grid, evaluating each candidate with a full certificate and representative signal before refining around the best survivors.",
        "supportsRefinement" => false,
        "capabilities" => Dict(
            "plotKind" => "chaos_design",
            "producesBranches" => false,
            "supportsRefinement" => false,
            "supportsSlice" => false,
            "viewToggles" => String[]
        )
    ))
    return specs
end

function _workbench_analysis_option_docs()
    Dict{String, String}(
        "bifurcationParam" => "Model parameter swept along the horizontal axis for 1D analyses and used as the continuation parameter in overlay runs.",
        "linkedBifurcationParams" => "Additional parameters that should be swept together with the primary bifurcation parameter over the same value range. Use this for linked sweeps such as V1=V2 or C1=C2. Hold Command/Ctrl to select multiple linked sweep parameters.",
        "paramMin" => "Lower bound of the selected bifurcation-parameter interval.",
        "paramMax" => "Upper bound of the selected bifurcation-parameter interval.",
        "periods" => "Comma-separated list of orbit periods to seed and continue. Overlay and skeleton runs attempt each listed period.",
        "skeletonParams" => "Comma-separated parameter values where periodic skeleton seeds are searched before continuation starts.",
        "highPeriodSplitAt" => "Periods above this threshold can be processed in a separate batch with stricter limits to keep high-period searches manageable.",
        "highPeriodSkeletons" => "Optional skeleton-parameter values used only for periods above the split threshold.",
        "skeletonParam" => "Single parameter value used for the standalone skeleton analysis.",
        "bfSteps" => "Number of parameter samples used in the one-dimensional brute-force sweep.",
        "bfIterations" => "Number of post-transient iterations or section crossings recorded per parameter sample.",
        "bfTransient" => "Initial iterations or crossings discarded before measurements are recorded.",
        "bruteForceGridCache" => "Reuse exact previously computed one-dimensional brute-force parameter-sample blocks when every classification-affecting setting matches. No interpolation or orbit resampling is used.",
        "codim2Periods" => "Comma-separated orbit periods whose codimension-2 curves should be traced and overlaid on the current 2D parameter-plane heatmap.",
        "codim2Engine" => "How the codimension-2 locus is traced. Slice tracking stitches a family of independent one-dimensional continuation slices; the defining-system engine locates one point of the locus and then continues the bifurcation condition itself in the secondary parameter, giving a smoother, Newton-accurate curve.",
        "codim2Kind" => "Select which bifurcation family to trace across the secondary-parameter sweep.",
        "codim2TrackingMode" => "Choose how multiple slice-local codim-2 candidates are promoted to the returned curve: track the nearest continuous family, or select the minimum/maximum candidate independently on each slice.",
        "codim2EndpointMargin" => "Ignore slice candidates that lie too close to the primary continuation endpoints, which often removes edge artefacts from the stitched curve.",
        "spectrumParamValues" => "Optional comma-separated values of the selected bifurcation parameter. Leave blank to analyze only the current fixed parameter point from Analysis parameters.",
        "spectrumTimeStart" => "Integration start time for the uniformly sampled power-spectrum solve.",
        "spectrumTimeStop" => "Integration stop time for the uniformly sampled power-spectrum solve.",
        "spectrumDt" => "Uniform sample interval used before the FFT is computed.",
        "spectrumTailFraction" => "Fraction of the saved signal retained from the tail before detrending, windowing, and FFT estimation.",
        "spectrumStateIndex" => "State coordinate whose retained time tail and power spectrum are plotted.",
        "spectrumWindow" => "Spectral window applied before the FFT. Hann reduces leakage; None keeps the raw detrended tail.",
        "solver" => "ODE integrator used for continuous systems. Auto switches to a stiff-aware choice when the ε parameter is small.",
        "computeBackend" => "CPU is the always-available default. Auto uses a detected GPU for this run when one is available and the configuration is eligible, otherwise it runs on the CPU with no error. Explicitly picking a listed GPU vendor requires that vendor to be available right now; an ineligible configuration (e.g. neighbor-seeded traversal, switching events, or multistability) fails the run with a specific reason instead of silently falling back. Results are numerically equivalent regardless of backend — this only changes what computes them.",
        "nInitial" => "Number of initial guesses used when searching for periodic-orbit seeds with Newton iteration.",
        "maxBranchesPerPeriod" => "Upper limit on how many distinct continuation branches are kept for each requested period.",
        "ds" => "Initial pseudo-arclength continuation step size.",
        "dsmax" => "Largest continuation step size allowed once the branch is progressing smoothly.",
        "dsmin" => "Smallest continuation step size permitted before continuation gives up.",
        "maxSteps" => "Maximum number of continuation predictor-corrector steps per branch.",
        "palcAggressiveness" => "PALC step-adaptation aggressiveness factor (BifurcationKit default 0.5). Higher values let PALC grow the step faster on flat branch regions when accuracy allows.",
        "reseedEnabled" => "When a continuation direction dies in the parameter interior, extrapolate the trailing trajectory and resume from a fresh skeleton seed.",
        "reseedMaxAttempts" => "Maximum re-seed attempts per continuation direction before giving up.",
        "reseedSkeletonInitial" => "Initial conditions handed to the targeted skeleton search for each re-seed attempt.",
        "newtonTol" => "Newton correction tolerance used by continuation.",
        "newtonMaxIter" => "Maximum Newton iterations allowed for each continuation step.",
        "tol" => "Newton tolerance used while locating periodic skeleton seeds.",
        "maxIter" => "Maximum Newton iterations allowed when solving for skeleton seeds.",
        "fdStep" => "Finite-difference step size used when estimating Jacobians for continuous-system skeleton searches.",
        "signatureParamTol" => "Tolerance used when deciding whether two branches overlap in parameter space.",
        "signatureStateTol" => "Tolerance used when deciding whether two branches represent the same state-space solution family.",
        "atlasMaxPeriod" => "Largest period that atlas reconnaissance should consider when the explicit period list is empty or broader coverage is desired.",
        "atlasReconSteps" => "Number of coarse reconnaissance samples taken across the current parameter interval before local recovery begins.",
        "atlasReconPrecision" => "Tolerance used while classifying local orbit closure errors during atlas reconnaissance.",
        "atlasReconCalibration" => "How the atlas chooses its closure threshold. Fixed uses the entered reconnaissance precision. Auto estimates the threshold from periodic noise and aperiodic recurrence evidence, and refuses the atlas layer if the scales do not separate.",
        "atlasReconCalibrationMinSeparation" => "Minimum recurrence/noise scale separation required before an auto-calibrated threshold is accepted.",
        "atlasReconCalibrationMaxPeriodicAnchors" => "Maximum Newton-verified periodic reconnaissance samples used to estimate the closure-noise floor.",
        "atlasReconCalibrationMaxAperiodicAnchors" => "Maximum samples rechecked with extra transient to estimate the aperiodic recurrence scale.",
        "atlasReconCalibrationTransientMultiplier" => "Extra-transient multiplier used when confirming aperiodic recurrence samples.",
        "atlasReconCalibrationNewtonTol" => "Newton tolerance used only for verifying candidate periodic anchors during atlas reconnaissance calibration.",
        "atlasWindowMinSupport" => "Minimum number of reconnaissance hits required before a candidate periodic window is kept for recovery.",
        "atlasWindowMergeGap" => "How many uncertain samples atlas may bridge when merging nearby windows with the same detected period.",
        "atlasSeedPointsPerWindow" => "Maximum number of brute-force-derived seed points retained for each candidate window.",
        "atlasSeedBoxPadding" => "Padding applied around local orbit clouds when constructing search boxes for skeleton recovery.",
        "atlasSkeletonRetryBudget" => "How many representative reconnaissance samples atlas may retry per candidate window when skeleton recovery is difficult.",
        "atlasContinuationRetryBudget" => "How many localized continuation retries atlas may attempt for each recovered seed.",
        "atlasMaxRefinementDepth" => "Maximum recursion depth for unresolved atlas gaps. Higher values increase adaptivity and cost.",
        "atlasCoverageThreshold" => "Minimum fraction of a detected window that must be covered before atlas marks it as recovered.",
        "atlasBranchSwitching" => "Enable limited branch-switching / child-period probe heuristics when the atlas backend supports them.",
        "atlasTimeBudget" => "Optional wall-clock budget in seconds for the atlas backend. Leave empty for no explicit time cap.",
        "atlasMaxRecoveryAttempts" => "Optional cap on window-recovery searches, taken in a fixed order so a capped run is reproducible. Prefer it to the time budget when results will be cited. Leave empty for no cap.",
        "atlasEnrichmentMode" => "Choose when branch diagnostics, map special points, and normal forms are computed. Background displays the recovered atlas first and adds exact enrichment when ready; eager waits before display; off skips enrichment.",
        "threaded" => "When enabled, the workbench asks the Julia backend to use threaded implementations where available. This only speeds things up when the server was launched with more than one Julia thread.",
        "reuseNeighborSeeds" => "For continuous systems, reuse converged seeds from nearby parameter values to accelerate further branch discovery.",
        "trimToMinimalPeriod" => "Trim each period-N continuation branch to the points whose minimal period is exactly N, dropping lower-period alias segments.",
        "detectMapSpecialPoints" => "Locate fold, period-doubling, and Neimark-Sacker points directly from return-map multipliers and overlay them as markers with normal-form classifications. This catches map flips hidden from the standard equilibrium-convention detector.",
        "basinsBifParam" => "Fixed bifurcation-parameter value used while computing a basins-of-attraction grid.",
        "gridXMin" => "Lower x bound of the initial-condition grid used for basins analyses.",
        "gridXMax" => "Upper x bound of the initial-condition grid used for basins analyses.",
        "gridXSteps" => "Number of x samples in the initial-condition grid.",
        "gridYMin" => "Lower y bound of the initial-condition grid used for basins analyses.",
        "gridYMax" => "Upper y bound of the initial-condition grid used for basins analyses.",
        "gridYSteps" => "Number of y samples in the initial-condition grid.",
        "basinsMaxPeriod" => "Largest period that the basins detector will attempt to classify.",
        "basinsPrecision" => "Orbit-matching tolerance used when detecting the final attractor period in a basins computation.",
        "basinsGridCache" => "Reuse exact previously computed basins grid cells when every classification-affecting setting matches. No interpolation is used.",
        "mapAParam" => "First parameter axis used for the 2D bifurcation map.",
        "mapBParam" => "Second parameter axis used for the 2D bifurcation map.",
        "mapALinkedParams" => "Additional parameters set to the Map A value at every grid point. Use this for grouped axes such as C1=C2 against β. Hold Command/Ctrl to select multiple linked parameters.",
        "mapBLinkedParams" => "Additional parameters set to the Map B value at every grid point. Hold Command/Ctrl to select multiple linked parameters.",
        "mapAMin" => "Lower bound of parameter A in the 2D bifurcation map.",
        "mapAMax" => "Upper bound of parameter A in the 2D bifurcation map.",
        "mapASteps" => "Number of samples taken along parameter A.",
        "mapBMin" => "Lower bound of parameter B in the 2D bifurcation map.",
        "mapBMax" => "Upper bound of parameter B in the 2D bifurcation map.",
        "mapBSteps" => "Number of samples taken along parameter B.",
        "mapMaxPeriod" => "Largest period that the 2D bifurcation-map detector will attempt to classify at each parameter-grid point.",
        "mapAmplitudeCutoff" => "Strictly positive state-amplitude cutoff used when divergent-cell bailout is enabled.",
        "mapDivergenceBailout" => "When enabled, stop classifying a 2D map grid cell as soon as its state exceeds the positive amplitude cutoff.",
        "mapGridCache" => "Reuse exact previously computed 2D parameter-plane grid cells when every classification-affecting setting matches. Lyapunov-field-only runs cache exponent cells directly without interpolating them.",
        "mapSamplingMode" => "Sampling strategy for the 2D parameter-plane map. Uniform evaluates every grid point at constant resolution. Adaptive uses the A/B steps as an initial coarse grid, then recursively refines cells at regime boundaries up to the total-budget and max-depth limits.",
        "mapAdaptiveTotalBudget" => "Total number of evaluations the adaptive map may use, including the initial coarse grid. Must be at least (A steps + 1) × (B steps + 1). Use a larger value to allow deeper boundary refinement.",
        "mapAdaptiveMaxDepth" => "Maximum quadtree subdivision depth for adaptive boundary refinement. Each depth level halves the cell size on both axes; depth 4 resolves boundaries to 1/16 of a coarse cell width.",
        "mapAdaptiveMinConfidence" => "Optional closure-confidence floor (0–1) for triggering cell refinement. Cells with any corner confidence below this value are subdivided. 0 disables this trigger.",
        "mapAdaptiveConfidenceDelta" => "Optional confidence-range trigger (0–1) for adaptive refinement. Cells whose corner confidence span exceeds this value are subdivided. 0 disables this trigger.",
        "mapSeedMode" => "Choose whether each 2D map cell starts from the fixed initial condition, follows neighbouring cells with the full transient budget, or uses accelerated neighbour continuation with a reduced transient.",
        "mapNeighborTransient" => "Reduced transient crossings or iterations used after the first neighbour-seeded cell in accelerated neighbour continuation.",
        "mapNeighborTileSizeA" => "Optional tile height in parameter-A rows for deterministic tiled neighbour continuation in either neighbour mode.",
        "mapNeighborTileSizeB" => "Optional tile width in parameter-B columns for deterministic tiled neighbour continuation in either neighbour mode.",
        "phaseTimeStart" => "Start time for the fixed-parameter phase-portrait integration.",
        "phaseTimeStop" => "Stop time for the fixed-parameter phase-portrait integration.",
        "phaseTailFraction" => "Fraction of the final trajectory retained in the rendered phase portrait after transients.",
        "phasePoincareCrossings" => "Maximum number of Poincaré section crossings highlighted on the phase portrait.",
        "phaseMaxSavedPoints" => "Maximum number of trajectory samples retained from the ODE solve; set to 0 to keep every saved solver step.",
        # Lyapunov diagram
        "lyapunovSteps" => "Number of parameter samples across the swept interval; the largest Lyapunov exponent is estimated at each one.",
        "lyapunovIterations" => "Renormalized iterations (or Poincaré returns) averaged for each finite-time Lyapunov estimate.",
        "lyapunovTransient" => "Initial iterations or returns discarded before the Lyapunov average begins.",
        "lyapunovPerturbation" => "Initial separation between the two trajectories of the two-trajectory screen. The discrete-map tangent map uses it only as a finite-difference fallback step.",
        "lyapunovNeutralTolerance" => "Exponents within this absolute band of zero are treated as neutral/periodic rather than chaotic.",
        "lyapunovDivergenceCutoff" => "Optional state-amplitude limit that aborts a sample if the orbit blows up; leave blank to disable.",
        # Lyapunov spectrum
        "lyapSpectrumK" => "How many exponents to track, from the largest down. Leave at 0 to compute the full spectrum (one exponent per state dimension).",
        "lyapSpectrumTransient" => "Reorthonormalization intervals discarded before the exponent averages begin, so the tangent frame settles onto the leading directions first. One interval is a map iteration or a flow renormalization window.",
        "lyapSpectrumSteps" => "Reorthonormalization intervals accumulated into the estimate. More intervals tighten the exponents and lengthen the convergence curves.",
        "lyapSpectrumRenormDt" => "Flow-only integration time between successive QR reorthonormalizations. Ignored for discrete maps, which use one iteration per interval.",
        "lyapSpectrumDivergenceCutoff" => "Optional state-amplitude limit that aborts the estimate if the trajectory blows up; leave blank to disable.",
        # Power spectrum
        "spectrumMaxIters" => "Maximum ODE solver steps allowed for the uniformly sampled power-spectrum integration.",
        # Codim-2 (advanced)
        "codim2TrackingTolerance" => "Largest jump in the primary parameter allowed when stitching neighbouring slice candidates into one curve; blank picks a value from the sweep range.",
        "codim2AnchorSecond" => "Secondary-parameter value used to seed curve stitching; blank starts from the middle of the secondary range.",
        "codim2AnchorCandidateIndex" => "Which detected bifurcation point to start from on the anchor slice when several are present (1 = first).",
        "codim2DiagnosticsMaxPoints" => "Maximum branch points sampled per slice when the period-doubling fallback inspects Floquet stability.",
        "codim2FallbackToStabilityFlips" => "If no explicit period-doubling point is detected on a slice, fall back to locating where branch stability flips.",
        "codim2CurveDiagnostics" => "Defining-system engine only: record the per-point fixed-point residual norm and return-map multipliers along the traced locus.",
        # Collocation orbits
        "collocationPeriod" => "Period multiple of the seed orbit: 1 continues the fundamental cycle, higher values target a subharmonic (period-N) orbit.",
        "collocationStateIndex" => "Which state coordinate the plotted peak-to-peak orbit amplitude is measured on.",
        "collocationNtst" => "Number of mesh intervals in the collocation discretization. More intervals resolve sharper orbits at higher cost.",
        "collocationDegree" => "Polynomial degree per mesh interval (Gauss collocation points), between 2 and 7.",
        "collocationSettleTime" => "Flow time integrated from the initial condition to settle onto the attractor before the seed orbit is extracted.",
        "collocationSeedSpan" => "The seed orbit is integrated over this many estimated periods to give the collocation initial guess a full cycle with margin.",
        "collocationMeshAdapt" => "Let BifurcationKit adapt the collocation mesh during continuation.",
        "collocationNewtonMaxIter" => "Newton iteration budget for the collocation orbit corrector (heavier than a return-map solve, so it defaults higher).",
        "collocationOptimalPeriod" => "Let BifurcationKit refine the seed period around the detected estimate before continuation.",
        "collocationBothside" => "Continue in both parameter directions from the seed so a mid-range seed covers the whole continuation interval.",
        # Homoclinic continuation
        "homoclinicParam" => "Second model parameter varied along the homoclinic locus. It must differ from the collocation source parameter.",
        "homoclinicMin" => "Lower bound of the second parameter along the homoclinic locus.",
        "homoclinicMax" => "Upper bound of the second parameter along the homoclinic locus.",
        "homoclinicEpsilonStart" => "Projection-boundary distance from the saddle at the start of the truncated connection.",
        "homoclinicEpsilonEnd" => "Projection-boundary distance from the saddle at the end of the truncated connection.",
        "homoclinicMaxReturnTime" => "Maximum retained return time for the truncated connection.",
        "homoclinicDs" => "Initial pseudo-arclength step along the two-parameter homoclinic locus.",
        "homoclinicDsmax" => "Largest pseudo-arclength step along the homoclinic locus.",
        "homoclinicDsmin" => "Smallest pseudo-arclength step before continuation stops.",
        "homoclinicMaxSteps" => "Maximum continuation steps along the homoclinic locus.",
        "homoclinicNewtonTol" => "Newton residual tolerance for the projection-boundary corrector.",
        "homoclinicNewtonMaxIter" => "Newton iteration budget for each homoclinic corrector step.",
        "homoclinicDetectEvents" => "Evaluate standard HomCont saddle and orbit-flip test functions along the locus.",
        "homoclinicTestOrbitFlip" => "Enable the stable/unstable orbit-flip tests.",
        "homoclinicTestInclinationFlip" => "Enable the inclination-flip test functions. Only available when the relevant manifold has at least two stable or two unstable eigenvalues; otherwise reported with an unavailable status.",
        "homoclinicProjectorRefresh" => "Recompute the frozen stable/unstable projectors every N Newton iterations during correction. 1 refreshes every iteration (most robust); higher values freeze projectors for more iterations.",
        "homoclinicOrbitStride" => "Retain one normalized trajectory every N locus samples, plus endpoints and detected special points.",
        "homoclinicMaxSavedOrbits" => "Maximum retained normalized trajectories. Endpoints are always kept; detected special-point orbits take priority when the cap permits. The full parameter locus is always kept.",
        "homoclinicBothside" => "Continue in both directions from the corrected saddle-loop seed.",
        "homoclinicConnectionKind" => "Connection type: a single-source saddle loop, or an automatically seeded source-cycle to target-cycle connection staged from two collocation runs.",
        "homoclinicTargetSessionId" => "Target collocation session used only for cycle-to-cycle connections.",
        "cycleSeedSourcePhases" => "Number of source-cycle phases sampled when launching automatic seed trajectories.",
        "cycleSeedTargetPhases" => "Number of target-cycle phases used when scoring automatic seed trajectories.",
        "cycleSeedPerturbation" => "Initial distance from the source cycle along an unstable Floquet direction.",
        "cycleSeedMaxTime" => "Maximum forward integration time for each automatic seed launch.",
        "cycleSeedMinTime" => "Ignore automatic seed approaches before this elapsed time.",
        "cycleSeedSamples" => "Saved time samples per automatic seed launch.",
        "cycleSeedDistanceTolerance" => "Required approach distance to the target cycle before an automatic seed is accepted.",
        "cycleSeedMaxDirections" => "Maximum number of unstable Floquet basis directions sampled at each source phase.",
        "cycleSeedPrimaryTolerance" => "Allowed difference between the source and target collocation parameter values before the workbench refuses two-source staging.",
        # Solver / continuation (advanced)
        "reltol" => "Relative error tolerance for the ODE integrator on continuous systems.",
        "abstol" => "Absolute error tolerance for the ODE integrator on continuous systems.",
        "minCrossingTime" => "Minimum time between accepted Poincaré section crossings, used to reject grazing or duplicate hits.",
        "odeJacobianMethod" => "How continuation builds the Jacobian for continuous systems: finite differences (robust) or variational equations (more accurate).",
        "detectBifurcation" => "Detect and label fold and branch points along continuation branches.",
        "searchMin" => "Lower corner of the state-space box searched for periodic-orbit seeds; blank uses the system default.",
        "searchMax" => "Upper corner of the state-space box searched for periodic-orbit seeds; blank uses the system default.",
        "highPeriodMaxBranchesPerPeriod" => "Branch cap applied only to periods above the high-period split threshold; blank reuses the standard cap.",
        "suggestionSteps" => "Number of coarse samples used by the period scan that proposes continuation seed locations.",
        "suggestionPrecision" => "Orbit-matching tolerance for the period-scan seed suggestion.",
        "branchDiagnosticMaxPoints" => "Maximum branch points evaluated when computing residuals and Floquet multipliers; blank uses every point.",
        "initialPoint" => "Comma-separated full initial state overriding the system default for brute-force, continuation, atlas, and robust-chaos certificate runs. Blank uses the system default.",
        "phaseMaxIters" => "Maximum ODE solver steps for the phase-portrait integration; blank uses the solver default.",
        "filippovMode" => "Detect isolated grazing points along one trajectory, or trace a two-parameter grazing locus by solving the selected guard margin on repeated slices.",
        "filippovEventName" => "SwitchingEvent guard name. Leave blank to use the first guard declared by the system.",
        "filippovTimeStart" => "Start time for the flow integration used by grazing detection.",
        "filippovTimeStop" => "Stop time for the flow integration used by grazing detection.",
        "filippovSampleCount" => "Number of time samples used to bracket candidate grazing points before refinement.",
        "filippovGuardTolerance" => "Absolute guard-value tolerance for accepting h(x,p)=0.",
        "filippovVelocityTolerance" => "Absolute normal-velocity tolerance for accepting ∇h·f=0.",
        "filippovAccelerationTolerance" => "Minimum absolute second normal derivative required for a generic grazing point. Smaller values are reported as degenerate.",
        "filippovDerivativeStep" => "Finite-difference scale used for the second normal derivative along the flow.",
        "filippovPrimaryParam" => "Primary parameter solved while tracing a grazing locus.",
        "filippovPrimaryMin" => "Lower bound of the primary parameter during grazing-locus root finding.",
        "filippovPrimaryMax" => "Upper bound of the primary parameter during grazing-locus root finding.",
        "filippovSecondaryParam" => "Secondary parameter swept when tracing a grazing locus.",
        "filippovSecondaryMin" => "Lower bound of the secondary parameter on the grazing locus.",
        "filippovSecondaryMax" => "Upper bound of the secondary parameter on the grazing locus.",
        "filippovSecondarySteps" => "Number of secondary-parameter intervals used for the grazing locus.",
        "filippovMargin" => "Which signed orbit guard margin is solved on each locus slice: minimum for lower contacts, maximum for upper contacts.",
        # Caching
        "fileCache" => "Reuse a cached result when the configuration is identical instead of recomputing; disable to force a fresh run.",
        "cacheSalt" => "Optional text mixed into the result-cache key to force a distinct cache entry without changing any other setting.",
        # Robust-chaos certificate thresholds
        "rcBasinsBifParam" => "Representative parameter value inside the certificate interval at which the basin-of-attraction grid is evaluated. Defaults to the interval midpoint when omitted.",
        "rcMinLyapunovPositiveFraction" => "Minimum fraction of successfully resolved Lyapunov samples that must show a strictly positive exponent to pass the Lyapunov evidence layer. Default 0.9.",
        "rcMinLyapunovResolvedFraction" => "Minimum fraction of Lyapunov parameter samples that must resolve to a finite exponent rather than an estimator failure or divergence. Default 0.9.",
        "rcMinChaoticBasinFraction" => "Minimum fraction of classified initial conditions converging to a chaotic attractor (period 0 with Lyapunov re-estimation) required to pass the basin evidence layer. Default 0.8.",
        "rcMinBasinResolvedFraction" => "Minimum fraction of basin-grid initial conditions that must resolve as periodic/non-chaotic or have a finite positive Lyapunov estimate. Default 0.8.",
        "rcSourceSessionId" => "Internal: session ID of the source atlas or Lyapunov-diagram analysis whose result will be reused inside the certificate. Set automatically when staging a certificate from a completed atlas or Lyapunov-diagram session; do not set manually. Participates in result identity — a different source session produces a different cache entry.",
        "rcrSliceAxis" => "Primary direction used for atlas slices through each candidate region: Parameter A or Parameter B. Staging from a 2D map defaults to Parameter B.",
        "rcrMaxAtlasSlices" => "Maximum deterministic atlas slices checked per candidate region. Higher values improve coverage and cost more continuation work.",
        "rcrMaxBasinKnots" => "Maximum deterministic basin-census knots checked per candidate region. Higher values improve basin evidence and cost more seed-grid evaluations.",
        "rcrMinRegionArea" => "Ignore candidate components smaller than this area in the two plotted parameter units. Zero keeps every candidate component.",
        # Basins (advanced)
        "basinsXIndex" => "State coordinate varied along the basins grid's horizontal axis.",
        "basinsYIndex" => "State coordinate varied along the basins grid's vertical axis.",
        "basinsIcTemplate" => "Comma-separated full initial state; the two grid axes overwrite their coordinates and the rest stay fixed. Blank uses the system default.",
        # 2D map (advanced)
        "mapPrecision" => "Orbit-matching tolerance used when detecting each cell's period in the 2D map.",
        "mapIterations" => "Post-transient iterations or section crossings recorded per 2D-map grid cell.",
        "mapInitialPoint" => "Comma-separated full initial state overriding the system default for fixed-seed 2D maps. Blank uses the system default.",
        "mapMultiSeedInitialPoints" => "Extra initial conditions tried per cell in addition to the base map seed to expose coexisting attractors; one state vector per line.",
        "mapLyapunovEnabled" => "Also estimate the largest Lyapunov exponent at every cell during a 2D bifurcation map, enabling the period-map ↔ Lyapunov-field view toggle after the run. Discrete maps use the tangent map where the map allows it; continuous systems use the two-trajectory screen.",
        "mapLyapunovIterations" => "Renormalized iterations averaged for each cell's Lyapunov estimate. The dedicated Lyapunov-field analysis uses the same setting directly, without first running period classification.",
        "mapLyapunovTransient" => "Initial iterations discarded before each cell's Lyapunov average. The dedicated Lyapunov-field analysis uses the same transient directly from the fixed initial condition.",
        "mapLyapunovPerturbation" => "Initial trajectory separation for the per-cell two-trajectory screen. The discrete-map tangent map uses it only as a finite-difference fallback step.",
        "mapLyapunovNeutralTolerance" => "Exponents within this band of zero are shown as neutral rather than chaotic in the Lyapunov field.",
        "mapLyapunovMethod" => "Estimator for the standalone Lyapunov field. On continuous systems, \"Accurate transverse (automatic)\" and \"Variational transverse\" integrate the first variational equation and apply a flow-time normalization at each Poincaré return, yielding exponents directly comparable to the Lyapunov spectrum and eligible for GPU acceleration on built-in systems. On discrete maps, \"Tangent map\" propagates a tangent vector through the map's Jacobian; the automatic choice falls back to the two-trajectory screen when the map cannot be differentiated or the two estimates disagree. \"Two-trajectory screen\" follows two nearby trajectories — a cheaper screen that is CPU-only on continuous systems and reproduces results from before the tangent-map default.",
        # Atlas (advanced)
        "atlasAdaptiveRecon" => "Refine the reconnaissance sweep adaptively, adding samples where orbit closure is uncertain.",
        "atlasAdaptiveReconMaxDepth" => "Maximum recursive depth for adaptive reconnaissance refinement.",
        "atlasAdaptiveReconMaxSamples" => "Upper limit on the extra samples adaptive reconnaissance may add.",
        "atlasAdaptiveReconConfidenceThreshold" => "Reconnaissance samples below this closure confidence trigger adaptive refinement nearby.",
        "atlasAdaptiveReconClosureGradientFactor" => "Sensitivity to closure-error gradients when deciding where to add adaptive reconnaissance samples.",
        "atlasMaxTotalWindows" => "Hard cap on how many candidate periodic windows the atlas will track.",
        "atlasMaxTotalBranches" => "Hard cap on how many continuation branches the atlas will keep in total.",
        "atlasNeighborSeedMaxEntries" => "Maximum number of neighbouring solved windows kept as seed sources.",
        "atlasNeighborSeedMaxPoints" => "Maximum seed points drawn from each neighbouring window.",
        "atlasNeighborSeedMaxDistanceFraction" => "How far away (as a fraction of the parameter span) a neighbour may be and still seed a new window.",
        "atlasBranchSwitchingWindowFraction" => "Parameter window around a detected special point that is searched when probing for child branches.",
        "atlasBranchSwitchingPerturbationScale" => "Size of the state perturbation used to step onto a switched branch.",
        "atlasBranchSwitchingMaxSpecialPoints" => "Maximum detected special points per branch that trigger branch-switching probes.",
        "atlasBranchSwitchingMaxSteps" => "Continuation step cap for each branch-switching probe.",
        "atlasBranchSwitchingMaxSeedCandidates" => "Maximum candidate seeds evaluated per branch-switching probe.",
        "atlasBranchSwitchingMaxBranches" => "Maximum new branches the atlas may add through branch switching.",
        # Basin reachability (derived from continuation/atlas)
        "brSourceSessionId" => "Internal: session ID of the completed continuation or atlas source whose branches are measured. Set automatically when staging basin reachability from that session; do not set manually. Participates in result identity together with the source branch content.",
        "brParamSamples" => "Comma-separated parameter knots at which the seed-basin census is taken. Blank derives evenly spaced knots across the source parameter interval.",
        "brParamKnots" => "Number of evenly spaced parameter knots derived across the source interval when explicit parameter knots are blank.",
        "brXIndex" => "State coordinate varied along the seed grid's horizontal axis.",
        "brYIndex" => "State coordinate varied along the seed grid's vertical axis.",
        "brXMin" => "Lower bound of the seed grid's horizontal axis. Blank derives a padded bound that encloses the source branch cycles.",
        "brXMax" => "Upper bound of the seed grid's horizontal axis. Blank derives a padded bound that encloses the source branch cycles.",
        "brYMin" => "Lower bound of the seed grid's vertical axis. Blank derives a padded bound that encloses the source branch cycles.",
        "brYMax" => "Upper bound of the seed grid's vertical axis. Blank derives a padded bound that encloses the source branch cycles.",
        "brXSteps" => "Number of seed-grid intervals along the horizontal axis (grid has steps + 1 points).",
        "brYSteps" => "Number of seed-grid intervals along the vertical axis (grid has steps + 1 points).",
        "brMaxPeriod" => "Maximum orbit period a seed may settle to before it is classed aperiodic/high-period.",
        "brPrecision" => "Orbit-matching tolerance used when detecting each seed's settled period.",
        "brIterations" => "Iterations (or section crossings) per seed; must exceed the maximum period so a full cycle can close.",
        "brMatchTolerance" => "Distance below which a settled seed cycle is counted as reaching a source branch cycle.",
        "brAmbiguityRatio" => "Guard ratio in (0, 1): a seed is only assigned to the nearest branch when the next-nearest branch is at least this much farther, otherwise it stays unresolved.",
        "brStabilityTol" => "Multiplier tolerance separating stable from unstable settled cycles when the census checks stability agreement.",
        # Tolerance regime map (derived from bifurcation_map)
        "tmSourceSessionId" => "Internal: session ID of the completed 2D bifurcation map whose classified regimes are perturbed. Set automatically when staging a tolerance map from that session; do not set manually. Participates in result identity together with the source map content.",
        "tmToleranceAKind" => "Tolerance distribution applied to the first (horizontal) plane parameter: uniform (± half-width) or Gaussian (standard deviation). Zero means the parameter is treated as exact.",
        "tmToleranceAScale" => "Tolerance magnitude for the first plane parameter: uniform half-width or Gaussian standard deviation in that parameter's own units. Zero is accepted (exact axis).",
        "tmToleranceBKind" => "Tolerance distribution applied to the second (vertical) plane parameter: uniform (± half-width) or Gaussian (standard deviation). Zero means the parameter is treated as exact.",
        "tmToleranceBScale" => "Tolerance magnitude for the second plane parameter: uniform half-width or Gaussian standard deviation in that parameter's own units. Zero is accepted (exact axis).",
        "tmSamples" => "Monte-Carlo perturbed operating points drawn per grid cell. Larger values tighten the probability estimates (and their Wilson intervals).",
        "tmSeed" => "Random seed for the deterministic per-cell Monte-Carlo stream; the same seed reproduces the field bitwise regardless of thread count.",
        "tmAperiodicIsRegime" => "Count aperiodic/high-period cells as their own resolved regime (rather than unknown) when tallying probabilities.",
        "tmDivergedIsRegime" => "Count diverged cells as their own resolved regime (rather than unknown) when tallying probabilities.",
        # Chaos-source inverse design
        "cdDesignParam" => "System parameter searched for values that satisfy the target robust-chaos band. Must differ from the operating bifurcation parameter and all linked parameters.",
        "cdDesignMin" => "Lower bound of the design parameter search space.",
        "cdDesignMax" => "Upper bound of the design parameter search space. Must be strictly greater than the lower bound.",
        "cdSamplesPerAxis" => "Number of evenly spaced samples on the coarse grid (minimum 2). The grid is repeated at each refinement level centred on surviving candidates.",
        "cdRefinementLevels" => "Number of zoom-in passes after the coarse grid. Each level halves the local grid spacing around surviving candidates.",
        "cdSurvivorsPerLevel" => "Candidates carried forward to each refinement level; the search focuses on the top-ranked ones.",
        "cdMaxEvaluations" => "Hard cap on the total number of candidate evaluations. Each evaluation runs one full robust-chaos certificate plus a representative signal measurement.",
        "cdMinAmplitude" => "Minimum required peak-to-peak signal amplitude. 0 disables this requirement.",
        "cdMaxAmplitude" => "Maximum allowed peak-to-peak signal amplitude. Leave blank to set no upper limit.",
        "cdMinSpectralFlatness" => "Minimum required Wiener spectral flatness of the representative signal (0–1). 0 disables this requirement.",
        "cdMinRobustnessScore" => "Minimum required robust-chaos certificate robustness score (0–1). 0 accepts any certified operating point.",
        "cdStateIndex" => "State coordinate measured for peak-to-peak amplitude and spectral-flatness checks.",
        "cdDiscreteTransient" => "Discrete-map iterations discarded before the representative orbit is recorded.",
        "cdDiscreteSamples" => "Number of points retained from the representative discrete-map orbit for spectral estimation (minimum 4).",
        "cdDiscreteSampleInterval" => "Subsample interval applied to the recorded orbit before the FFT. 1 means every iteration; N means every N-th.",
        "cdDiscreteWindow" => "Spectral window applied before the FFT of the discrete-map signal. Hann reduces leakage; None keeps the raw detrended signal.",
        "cdDivergenceCutoff" => "Finite state-amplitude limit for the representative signal. A candidate that reaches this magnitude is reported as diverged and cannot be feasible.",
    )
end

function _attach_workbench_analysis_option_docs!(schema::Vector{<:AbstractDict{<:AbstractString, <:Any}})
    docs = _workbench_analysis_option_docs()
    for descriptor in schema
        key = _as_string(get(descriptor, "key", ""), "")
        label = _as_string(get(descriptor, "label", key), key)
        doc = get(docs, key, "")
        descriptor["doc"] = isempty(doc) ? "Configure $(lowercase(label)) for the active analysis." : doc
    end
    return schema
end

function _workbench_analysis_option_schema()
    schema = [
        Dict("key" => "bifurcationParam", "label" => "Bifurcation parameter", "type" => "select", "group" => "analysis", "fieldId" => "bifurcationParamField", "inputId" => "bifurcationParam", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton", "basins", "robust_chaos", "chaos_design"], "default" => ""),
        Dict("key" => "linkedBifurcationParams", "label" => "Linked bifurcation parameters", "type" => "multi_select", "group" => "analysis", "fieldId" => "linkedBifurcationParamsField", "inputId" => "linkedBifurcationParams", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton", "robust_chaos", "chaos_design"], "default" => String[]),
        Dict("key" => "paramMin", "label" => "Parameter minimum", "type" => "number", "group" => "analysis", "fieldId" => "paramMinField", "inputId" => "paramMin", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "brute_force", "lyapunov_diagram", "skeleton", "robust_chaos", "chaos_design"], "default" => 0.0),
        Dict("key" => "paramMax", "label" => "Parameter maximum", "type" => "number", "group" => "analysis", "fieldId" => "paramMaxField", "inputId" => "paramMax", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "brute_force", "lyapunov_diagram", "skeleton", "robust_chaos", "chaos_design"], "default" => 1.0),
        Dict("key" => "periods", "label" => "Periods", "type" => "csv_int", "group" => "analysis", "fieldId" => "periodsField", "inputId" => "periodsInput", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => [1, 2]),
        Dict("key" => "skeletonParams", "label" => "Skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "skeletonParamsField", "inputId" => "skeletonParamsInput", "appliesTo" => ["continuation"], "default" => [0.5]),
        Dict("key" => "highPeriodSplitAt", "label" => "High-period split", "type" => "optional_nonnegative_int", "group" => "analysis", "fieldId" => "highPeriodSplitAtField", "inputId" => "highPeriodSplitAt", "appliesTo" => ["continuation"], "default" => 0),
        Dict("key" => "highPeriodSkeletons", "label" => "High-period skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "highPeriodSkeletonsField", "inputId" => "highPeriodSkeletons", "appliesTo" => ["continuation"], "default" => Float64[]),
        Dict("key" => "skeletonParam", "label" => "Skeleton parameter", "type" => "optional_number", "group" => "analysis", "fieldId" => "skeletonParamField", "inputId" => "skeletonParamInput", "appliesTo" => ["skeleton"], "default" => nothing),
        Dict("key" => "bfSteps", "label" => "Steps", "type" => "int", "group" => "brute_force", "fieldId" => "bfStepsField", "inputId" => "bfSteps", "appliesTo" => ["atlas", "brute_force", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 120),
        Dict("key" => "bfIterations", "label" => "Iterations", "type" => "int", "group" => "brute_force", "fieldId" => "bfIterationsField", "inputId" => "bfIterations", "appliesTo" => ["atlas", "brute_force", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 240),
        Dict("key" => "bfTransient", "label" => "Transient", "type" => "int", "group" => "brute_force", "fieldId" => "bfTransientField", "inputId" => "bfTransient", "appliesTo" => ["atlas", "brute_force", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 180),
        Dict("key" => "bruteForceGridCache", "label" => "Reuse cached sweep grid", "type" => "bool", "group" => "brute_force", "fieldId" => "bruteForceGridCacheField", "inputId" => "bruteForceGridCache", "appliesTo" => ["brute_force"], "default" => true),
        Dict("key" => "lyapunovSteps", "label" => "Steps", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovStepsField", "inputId" => "lyapunovSteps", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 160),
        Dict("key" => "lyapunovIterations", "label" => "Iterations", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovIterationsField", "inputId" => "lyapunovIterations", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 240),
        Dict("key" => "lyapunovTransient", "label" => "Transient", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovTransientField", "inputId" => "lyapunovTransient", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 180),
        Dict("key" => "lyapSpectrumK", "label" => "Exponents", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapSpectrumKField", "inputId" => "lyapSpectrumK", "appliesTo" => ["lyapunov_spectrum"], "default" => 0),
        Dict("key" => "lyapSpectrumSteps", "label" => "Steps", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapSpectrumStepsField", "inputId" => "lyapSpectrumSteps", "appliesTo" => ["lyapunov_spectrum"], "default" => 2000),
        Dict("key" => "lyapSpectrumTransient", "label" => "Transient", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapSpectrumTransientField", "inputId" => "lyapSpectrumTransient", "appliesTo" => ["lyapunov_spectrum"], "default" => 200),
        Dict("key" => "lyapSpectrumRenormDt", "label" => "Renormalization dt", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapSpectrumRenormDtField", "inputId" => "lyapSpectrumRenormDt", "appliesTo" => ["lyapunov_spectrum"], "systemKinds" => ["continuous"], "default" => 0.5),
        Dict("key" => "lyapSpectrumDivergenceCutoff", "label" => "Divergence cutoff", "type" => "optional_positive_number", "group" => "lyapunov", "fieldId" => "lyapSpectrumDivergenceCutoffField", "inputId" => "lyapSpectrumDivergenceCutoff", "appliesTo" => ["lyapunov_spectrum"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2Periods", "label" => "Periods", "type" => "csv_int", "group" => "codim2", "fieldId" => "codim2PeriodsField", "inputId" => "codim2PeriodsInput", "appliesTo" => ["codim2_curves"], "default" => [1]),
        Dict("key" => "codim2Engine", "label" => "Engine", "type" => "select", "group" => "codim2", "fieldId" => "codim2EngineField", "inputId" => "codim2Engine", "appliesTo" => ["codim2_curves"], "default" => "slice_tracking", "options" => [Dict("value" => "slice_tracking", "label" => "Slice tracking"), Dict("value" => "defining_system", "label" => "Defining system")]),
        Dict("key" => "codim2Kind", "label" => "Bifurcation kind", "type" => "select", "group" => "codim2", "fieldId" => "codim2KindField", "inputId" => "codim2Kind", "appliesTo" => ["codim2_curves"], "default" => "pd", "options" => [Dict("value" => "pd", "label" => "Period-doubling"), Dict("value" => "fold", "label" => "Fold"), Dict("value" => "ns", "label" => "Neimark-Sacker / Hopf")]),
        Dict("key" => "codim2EndpointMargin", "label" => "Endpoint margin", "type" => "number", "group" => "codim2", "fieldId" => "codim2EndpointMarginField", "inputId" => "codim2EndpointMargin", "appliesTo" => ["codim2_curves"], "default" => 0.0),
        Dict("key" => "codim2TrackingMode", "label" => "Tracking mode", "type" => "select", "group" => "codim2", "fieldId" => "codim2TrackingModeField", "inputId" => "codim2TrackingMode", "appliesTo" => ["codim2_curves"], "default" => "nearest", "options" => [Dict("value" => "nearest", "label" => "Track nearest family"), Dict("value" => "minimum", "label" => "Minimum candidate per slice"), Dict("value" => "maximum", "label" => "Maximum candidate per slice")], "dependsOn" => Dict("key" => "codim2Engine", "equals" => "slice_tracking"), "advanced" => true),
        Dict("key" => "codim2CurveDiagnostics", "label" => "Record curve diagnostics", "type" => "bool", "group" => "codim2", "fieldId" => "codim2CurveDiagnosticsField", "inputId" => "codim2CurveDiagnostics", "appliesTo" => ["codim2_curves"], "default" => true, "dependsOn" => Dict("key" => "codim2Engine", "equals" => "defining_system"), "advanced" => true),
        Dict("key" => "spectrumParamValues", "label" => "Parameter values", "type" => "csv_number", "group" => "spectrum", "fieldId" => "spectrumParamValuesField", "inputId" => "spectrumParamValues", "appliesTo" => ["power_spectrum"], "default" => Float64[]),
        Dict("key" => "spectrumTimeStart", "label" => "Time start", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStartField", "inputId" => "spectrumTimeStart", "appliesTo" => ["power_spectrum", "chaos_design"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "spectrumTimeStop", "label" => "Time stop", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStopField", "inputId" => "spectrumTimeStop", "appliesTo" => ["power_spectrum", "chaos_design"], "systemKinds" => ["continuous"], "default" => 20.0),
        Dict("key" => "spectrumDt", "label" => "Sample dt", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumDtField", "inputId" => "spectrumDt", "appliesTo" => ["power_spectrum", "chaos_design"], "systemKinds" => ["continuous"], "default" => 0.01),
        Dict("key" => "spectrumTailFraction", "label" => "Tail fraction", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTailFractionField", "inputId" => "spectrumTailFraction", "appliesTo" => ["power_spectrum", "chaos_design"], "systemKinds" => ["continuous"], "default" => 0.6),
        Dict("key" => "spectrumStateIndex", "label" => "State index", "type" => "int", "group" => "spectrum", "fieldId" => "spectrumStateIndexField", "inputId" => "spectrumStateIndex", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 1),
        Dict("key" => "spectrumWindow", "label" => "Window", "type" => "select", "group" => "spectrum", "fieldId" => "spectrumWindowField", "inputId" => "spectrumWindow", "appliesTo" => ["power_spectrum", "chaos_design"], "systemKinds" => ["continuous"], "default" => "hann", "options" => [Dict("value" => "hann", "label" => "Hann"), Dict("value" => "none", "label" => "None")]),
        Dict("key" => "filippovMode", "label" => "Mode", "type" => "select", "group" => "analysis", "fieldId" => "filippovModeField", "inputId" => "filippovMode", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => "points", "options" => [Dict("value" => "points", "label" => "Grazing points"), Dict("value" => "locus", "label" => "Two-parameter locus")]),
        Dict("key" => "filippovEventName", "label" => "Guard name", "type" => "string", "group" => "analysis", "fieldId" => "filippovEventNameField", "inputId" => "filippovEventName", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => ""),
        Dict("key" => "filippovTimeStart", "label" => "Time start", "type" => "number", "group" => "analysis", "fieldId" => "filippovTimeStartField", "inputId" => "filippovTimeStart", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "filippovTimeStop", "label" => "Time stop", "type" => "number", "group" => "analysis", "fieldId" => "filippovTimeStopField", "inputId" => "filippovTimeStop", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 100.0),
        Dict("key" => "filippovSampleCount", "label" => "Samples", "type" => "int", "group" => "analysis", "fieldId" => "filippovSampleCountField", "inputId" => "filippovSampleCount", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 800),
        Dict("key" => "filippovGuardTolerance", "label" => "Guard tolerance", "type" => "number", "group" => "solver", "fieldId" => "filippovGuardToleranceField", "inputId" => "filippovGuardTolerance", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "filippovVelocityTolerance", "label" => "Velocity tolerance", "type" => "number", "group" => "solver", "fieldId" => "filippovVelocityToleranceField", "inputId" => "filippovVelocityTolerance", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "filippovAccelerationTolerance", "label" => "Acceleration tolerance", "type" => "number", "group" => "solver", "fieldId" => "filippovAccelerationToleranceField", "inputId" => "filippovAccelerationTolerance", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "filippovDerivativeStep", "label" => "Derivative step", "type" => "number", "group" => "solver", "fieldId" => "filippovDerivativeStepField", "inputId" => "filippovDerivativeStep", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1e-5, "advanced" => true),
        Dict("key" => "filippovPrimaryParam", "label" => "Primary parameter", "type" => "select", "group" => "map", "fieldId" => "filippovPrimaryParamField", "inputId" => "filippovPrimaryParam", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => "", "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovPrimaryMin", "label" => "Primary minimum", "type" => "number", "group" => "map", "fieldId" => "filippovPrimaryMinField", "inputId" => "filippovPrimaryMin", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 0.0, "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovPrimaryMax", "label" => "Primary maximum", "type" => "number", "group" => "map", "fieldId" => "filippovPrimaryMaxField", "inputId" => "filippovPrimaryMax", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1.0, "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovSecondaryParam", "label" => "Secondary parameter", "type" => "select", "group" => "map", "fieldId" => "filippovSecondaryParamField", "inputId" => "filippovSecondaryParam", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => "", "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovSecondaryMin", "label" => "Secondary minimum", "type" => "number", "group" => "map", "fieldId" => "filippovSecondaryMinField", "inputId" => "filippovSecondaryMin", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 0.0, "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovSecondaryMax", "label" => "Secondary maximum", "type" => "number", "group" => "map", "fieldId" => "filippovSecondaryMaxField", "inputId" => "filippovSecondaryMax", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 1.0, "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovSecondarySteps", "label" => "Secondary steps", "type" => "int", "group" => "map", "fieldId" => "filippovSecondaryStepsField", "inputId" => "filippovSecondarySteps", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => 20, "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "filippovMargin", "label" => "Slice margin", "type" => "select", "group" => "map", "fieldId" => "filippovMarginField", "inputId" => "filippovMargin", "appliesTo" => ["filippov_grazing"], "systemKinds" => ["continuous"], "default" => "minimum", "options" => [Dict("value" => "minimum", "label" => "Minimum guard margin"), Dict("value" => "maximum", "label" => "Maximum guard margin")], "dependsOn" => Dict("key" => "filippovMode", "equals" => "locus")),
        Dict("key" => "collocationPeriod", "label" => "Period", "type" => "int", "group" => "collocation", "fieldId" => "collocationPeriodField", "inputId" => "collocationPeriod", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 1),
        Dict("key" => "collocationStateIndex", "label" => "Amplitude state index", "type" => "int", "group" => "collocation", "fieldId" => "collocationStateIndexField", "inputId" => "collocationStateIndex", "appliesTo" => ["collocation"], "systemKinds" => ["continuous"], "default" => 1),
        Dict("key" => "collocationNtst", "label" => "Mesh intervals", "type" => "int", "group" => "collocation", "fieldId" => "collocationNtstField", "inputId" => "collocationNtst", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 40),
        Dict("key" => "collocationDegree", "label" => "Polynomial degree", "type" => "int", "group" => "collocation", "fieldId" => "collocationDegreeField", "inputId" => "collocationDegree", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 4),
        Dict("key" => "collocationSettleTime", "label" => "Settle time", "type" => "number", "group" => "collocation", "fieldId" => "collocationSettleTimeField", "inputId" => "collocationSettleTime", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 200.0),
        Dict("key" => "collocationSeedSpan", "label" => "Seed span (periods)", "type" => "number", "group" => "collocation", "fieldId" => "collocationSeedSpanField", "inputId" => "collocationSeedSpan", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 1.3, "advanced" => true),
        Dict("key" => "collocationNewtonMaxIter", "label" => "Newton iterations", "type" => "int", "group" => "collocation", "fieldId" => "collocationNewtonMaxIterField", "inputId" => "collocationNewtonMaxIter", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => 30, "advanced" => true),
        Dict("key" => "collocationMeshAdapt", "label" => "Adaptive source mesh", "type" => "bool", "group" => "collocation", "fieldId" => "collocationMeshAdaptField", "inputId" => "collocationMeshAdapt", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => false, "advanced" => true),
        Dict("key" => "collocationOptimalPeriod", "label" => "Refine seed period", "type" => "bool", "group" => "collocation", "fieldId" => "collocationOptimalPeriodField", "inputId" => "collocationOptimalPeriod", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => true, "advanced" => true),
        Dict("key" => "collocationBothside", "label" => "Continue source both directions", "type" => "bool", "group" => "collocation", "fieldId" => "collocationBothsideField", "inputId" => "collocationBothside", "appliesTo" => ["collocation", "homoclinic"], "systemKinds" => ["continuous"], "default" => true, "advanced" => true),
        Dict("key" => "homoclinicParam", "label" => "Second parameter", "type" => "select", "group" => "homoclinic", "fieldId" => "homoclinicParamField", "inputId" => "homoclinicParam", "appliesTo" => ["homoclinic"], "systemKinds" => ["continuous"], "default" => ""),
        Dict("key" => "homoclinicMin", "label" => "Minimum", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicMinField", "inputId" => "homoclinicMin", "appliesTo" => ["homoclinic"], "default" => 0.0),
        Dict("key" => "homoclinicMax", "label" => "Maximum", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicMaxField", "inputId" => "homoclinicMax", "appliesTo" => ["homoclinic"], "default" => 1.0),
        Dict("key" => "homoclinicEpsilonStart", "label" => "Start distance", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "homoclinicEpsilonStartField", "inputId" => "homoclinicEpsilonStart", "appliesTo" => ["homoclinic"], "default" => nothing),
        Dict("key" => "homoclinicEpsilonEnd", "label" => "End distance", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "homoclinicEpsilonEndField", "inputId" => "homoclinicEpsilonEnd", "appliesTo" => ["homoclinic"], "default" => nothing),
        Dict("key" => "homoclinicMaxReturnTime", "label" => "Max return time", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicMaxReturnTimeField", "inputId" => "homoclinicMaxReturnTime", "appliesTo" => ["homoclinic"], "default" => 100.0),
        Dict("key" => "homoclinicDs", "label" => "Initial step", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicDsField", "inputId" => "homoclinicDs", "appliesTo" => ["homoclinic"], "default" => 0.005),
        Dict("key" => "homoclinicDsmax", "label" => "Max step", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicDsmaxField", "inputId" => "homoclinicDsmax", "appliesTo" => ["homoclinic"], "default" => 0.02),
        Dict("key" => "homoclinicDsmin", "label" => "Min step", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicDsminField", "inputId" => "homoclinicDsmin", "appliesTo" => ["homoclinic"], "default" => 1e-7, "advanced" => true),
        Dict("key" => "homoclinicMaxSteps", "label" => "Max steps", "type" => "int", "group" => "homoclinic", "fieldId" => "homoclinicMaxStepsField", "inputId" => "homoclinicMaxSteps", "appliesTo" => ["homoclinic"], "default" => 100),
        Dict("key" => "homoclinicNewtonTol", "label" => "Newton tolerance", "type" => "number", "group" => "homoclinic", "fieldId" => "homoclinicNewtonTolField", "inputId" => "homoclinicNewtonTol", "appliesTo" => ["homoclinic"], "default" => 1e-9, "advanced" => true),
        Dict("key" => "homoclinicNewtonMaxIter", "label" => "Newton iterations", "type" => "int", "group" => "homoclinic", "fieldId" => "homoclinicNewtonMaxIterField", "inputId" => "homoclinicNewtonMaxIter", "appliesTo" => ["homoclinic"], "default" => 30, "advanced" => true),
        Dict("key" => "homoclinicDetectEvents", "label" => "Detect saddle events", "type" => "bool", "group" => "homoclinic", "fieldId" => "homoclinicDetectEventsField", "inputId" => "homoclinicDetectEvents", "appliesTo" => ["homoclinic"], "default" => true, "advanced" => true),
        Dict("key" => "homoclinicTestOrbitFlip", "label" => "Test orbit flips", "type" => "bool", "group" => "homoclinic", "fieldId" => "homoclinicTestOrbitFlipField", "inputId" => "homoclinicTestOrbitFlip", "appliesTo" => ["homoclinic"], "default" => true, "advanced" => true),
        Dict("key" => "homoclinicTestInclinationFlip", "label" => "Test inclination flips", "type" => "bool", "group" => "homoclinic", "fieldId" => "homoclinicTestInclinationFlipField", "inputId" => "homoclinicTestInclinationFlip", "appliesTo" => ["homoclinic"], "default" => true, "advanced" => true),
        Dict("key" => "homoclinicProjectorRefresh", "label" => "Projector refresh cadence", "type" => "int", "group" => "homoclinic", "fieldId" => "homoclinicProjectorRefreshField", "inputId" => "homoclinicProjectorRefresh", "appliesTo" => ["homoclinic"], "default" => 1, "advanced" => true),
        Dict("key" => "homoclinicOrbitStride", "label" => "Saved-orbit stride", "type" => "int", "group" => "homoclinic", "fieldId" => "homoclinicOrbitStrideField", "inputId" => "homoclinicOrbitStride", "appliesTo" => ["homoclinic"], "default" => 10, "advanced" => true),
        Dict("key" => "homoclinicMaxSavedOrbits", "label" => "Max saved orbits", "type" => "int", "group" => "homoclinic", "fieldId" => "homoclinicMaxSavedOrbitsField", "inputId" => "homoclinicMaxSavedOrbits", "appliesTo" => ["homoclinic"], "default" => 25, "advanced" => true),
        Dict("key" => "homoclinicBothside", "label" => "Continue both directions", "type" => "bool", "group" => "homoclinic", "fieldId" => "homoclinicBothsideField", "inputId" => "homoclinicBothside", "appliesTo" => ["homoclinic"], "default" => true, "advanced" => true),
        Dict("key" => "homoclinicConnectionKind", "label" => "Connection type", "type" => "select", "group" => "homoclinic", "fieldId" => "homoclinicConnectionKindField", "inputId" => "homoclinicConnectionKind", "appliesTo" => ["homoclinic"], "default" => "homoclinic", "options" => [Dict("value" => "homoclinic", "label" => "Saddle loop"), Dict("value" => "cycle_connection", "label" => "Cycle-to-cycle")], "advanced" => true),
        Dict("key" => "homoclinicSourceSessionId", "label" => "Source session", "type" => "string", "group" => "homoclinic", "fieldId" => "homoclinicSourceSessionIdField", "inputId" => "homoclinicSourceSessionId", "appliesTo" => ["homoclinic"], "default" => ""),
        Dict("key" => "homoclinicTargetSessionId", "label" => "Target session", "type" => "string", "group" => "homoclinic", "fieldId" => "homoclinicTargetSessionIdField", "inputId" => "homoclinicTargetSessionId", "appliesTo" => ["homoclinic"], "default" => "", "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection")),
        Dict("key" => "cycleSeedSourcePhases", "label" => "Source phases", "type" => "int", "group" => "homoclinic", "fieldId" => "cycleSeedSourcePhasesField", "inputId" => "cycleSeedSourcePhases", "appliesTo" => ["homoclinic"], "default" => 24, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedTargetPhases", "label" => "Target phases", "type" => "int", "group" => "homoclinic", "fieldId" => "cycleSeedTargetPhasesField", "inputId" => "cycleSeedTargetPhases", "appliesTo" => ["homoclinic"], "default" => 24, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedPerturbation", "label" => "Seed perturbation", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "cycleSeedPerturbationField", "inputId" => "cycleSeedPerturbation", "appliesTo" => ["homoclinic"], "default" => 1e-3, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedMaxTime", "label" => "Seed max time", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "cycleSeedMaxTimeField", "inputId" => "cycleSeedMaxTime", "appliesTo" => ["homoclinic"], "default" => 100.0, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedMinTime", "label" => "Seed min time", "type" => "optional_number", "group" => "homoclinic", "fieldId" => "cycleSeedMinTimeField", "inputId" => "cycleSeedMinTime", "appliesTo" => ["homoclinic"], "default" => 1e-3, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedSamples", "label" => "Seed samples", "type" => "int", "group" => "homoclinic", "fieldId" => "cycleSeedSamplesField", "inputId" => "cycleSeedSamples", "appliesTo" => ["homoclinic"], "default" => 1200, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedDistanceTolerance", "label" => "Seed distance tolerance", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "cycleSeedDistanceToleranceField", "inputId" => "cycleSeedDistanceTolerance", "appliesTo" => ["homoclinic"], "default" => 5e-2, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedMaxDirections", "label" => "Seed directions", "type" => "int", "group" => "homoclinic", "fieldId" => "cycleSeedMaxDirectionsField", "inputId" => "cycleSeedMaxDirections", "appliesTo" => ["homoclinic"], "default" => 4, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "cycleSeedPrimaryTolerance", "label" => "Source-target parameter tolerance", "type" => "optional_positive_number", "group" => "homoclinic", "fieldId" => "cycleSeedPrimaryToleranceField", "inputId" => "cycleSeedPrimaryTolerance", "appliesTo" => ["homoclinic"], "default" => 1e-4, "dependsOn" => Dict("key" => "homoclinicConnectionKind", "equals" => "cycle_connection"), "advanced" => true),
        Dict("key" => "solver", "label" => "Solver", "type" => "select", "group" => "solver", "fieldId" => "solverField", "inputId" => "solverSelect", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_spectrum", "power_spectrum", "filippov_grazing", "collocation", "homoclinic", "skeleton", "robust_chaos", "robust_chaos_region", "chaos_design"], "systemKinds" => ["continuous"], "default" => "auto"),
        Dict("key" => "nInitial", "label" => "Initial seeds", "type" => "int", "group" => "solver", "fieldId" => "nInitialField", "inputId" => "nInitial", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 8),
        Dict("key" => "maxBranchesPerPeriod", "label" => "Max branches per period", "type" => "int", "group" => "continuation", "fieldId" => "maxBranchesPerPeriodField", "inputId" => "maxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => 3),
        Dict("key" => "ds", "label" => "Initial step size", "type" => "number", "group" => "continuation", "fieldId" => "dsField", "inputId" => "ds", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.01),
        Dict("key" => "dsmax", "label" => "Max step size", "type" => "number", "group" => "continuation", "fieldId" => "dsmaxField", "inputId" => "dsmax", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.05),
        Dict("key" => "dsmin", "label" => "Min step size", "type" => "number", "group" => "continuation", "fieldId" => "dsminField", "inputId" => "dsmin", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1e-6),
        Dict("key" => "maxSteps", "label" => "Max continuation steps", "type" => "int", "group" => "continuation", "fieldId" => "maxStepsField", "inputId" => "maxSteps", "appliesTo" => ["atlas", "continuation", "collocation", "homoclinic", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 600),
        Dict("key" => "palcAggressiveness", "label" => "PALC aggressiveness", "type" => "number", "group" => "continuation", "fieldId" => "palcAggressivenessField", "inputId" => "palcAggressiveness", "appliesTo" => ["atlas", "continuation", "collocation", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.5),
        Dict("key" => "reseedEnabled", "label" => "Enable reseeding", "type" => "bool", "group" => "continuation", "fieldId" => "reseedEnabledField", "inputId" => "reseedEnabled", "appliesTo" => ["atlas", "continuation"], "default" => true),
        Dict("key" => "reseedMaxAttempts", "label" => "Reseed attempts", "type" => "int", "group" => "continuation", "fieldId" => "reseedMaxAttemptsField", "inputId" => "reseedMaxAttempts", "appliesTo" => ["atlas", "continuation"], "default" => 3),
        Dict("key" => "reseedSkeletonInitial", "label" => "Reseed skeleton initials", "type" => "int", "group" => "continuation", "fieldId" => "reseedSkeletonInitialField", "inputId" => "reseedSkeletonInitial", "appliesTo" => ["atlas", "continuation"], "default" => 10),
        Dict("key" => "newtonTol", "label" => "Newton tolerance", "type" => "number", "group" => "continuation", "fieldId" => "newtonTolField", "inputId" => "newtonTol", "appliesTo" => ["atlas", "continuation", "collocation", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1e-8),
        Dict("key" => "newtonMaxIter", "label" => "Newton max iterations", "type" => "int", "group" => "continuation", "fieldId" => "newtonMaxIterField", "inputId" => "newtonMaxIter", "appliesTo" => ["atlas", "continuation", "collocation", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 30),
        Dict("key" => "tol", "label" => "Skeleton Newton tolerance", "type" => "number", "group" => "solver", "fieldId" => "tolField", "inputId" => "tol", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 1e-8),
        Dict("key" => "maxIter", "label" => "Skeleton Newton max iterations", "type" => "int", "group" => "solver", "fieldId" => "maxIterField", "inputId" => "maxIter", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 40),
        Dict("key" => "fdStep", "label" => "Finite-difference step", "type" => "number", "group" => "solver", "fieldId" => "fdStepField", "inputId" => "fdStep", "appliesTo" => ["atlas", "continuation", "skeleton"], "systemKinds" => ["continuous"], "default" => 1e-6),
        Dict("key" => "signatureParamTol", "label" => "Signature parameter tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureParamTolField", "inputId" => "signatureParamTol", "appliesTo" => ["continuation"], "default" => 1e-2),
        Dict("key" => "signatureStateTol", "label" => "Signature state tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureStateTolField", "inputId" => "signatureStateTol", "appliesTo" => ["continuation"], "default" => 0.5),
        Dict("key" => "atlasMaxPeriod", "label" => "Max period", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasMaxPeriodField", "inputId" => "atlasMaxPeriod", "appliesTo" => ["atlas", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 4),
        Dict("key" => "atlasReconSteps", "label" => "Reconnaissance steps", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasReconStepsField", "inputId" => "atlasReconSteps", "appliesTo" => ["atlas"], "default" => 60),
        Dict("key" => "atlasReconPrecision", "label" => "Reconnaissance precision", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasReconPrecisionField", "inputId" => "atlasReconPrecision", "appliesTo" => ["atlas"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4)),
        Dict("key" => "atlasReconCalibration", "label" => "Precision mode", "type" => "select", "group" => "atlas", "fieldId" => "atlasReconCalibrationField", "inputId" => "atlasReconCalibration", "appliesTo" => ["atlas"], "default" => "fixed", "options" => [Dict("value" => "fixed", "label" => "Fixed"), Dict("value" => "auto", "label" => "Auto-calibrated")]),
        Dict("key" => "atlasReconCalibrationMinSeparation", "label" => "Calibration separation", "type" => "number", "group" => "atlas", "fieldId" => "atlasReconCalibrationMinSeparationField", "inputId" => "atlasReconCalibrationMinSeparation", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasReconCalibration", "equals" => "auto"), "default" => 3.0, "advanced" => true),
        Dict("key" => "atlasReconCalibrationMaxPeriodicAnchors", "label" => "Periodic anchors", "type" => "int", "group" => "atlas", "fieldId" => "atlasReconCalibrationMaxPeriodicAnchorsField", "inputId" => "atlasReconCalibrationMaxPeriodicAnchors", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasReconCalibration", "equals" => "auto"), "default" => 6, "advanced" => true),
        Dict("key" => "atlasReconCalibrationMaxAperiodicAnchors", "label" => "Aperiodic anchors", "type" => "int", "group" => "atlas", "fieldId" => "atlasReconCalibrationMaxAperiodicAnchorsField", "inputId" => "atlasReconCalibrationMaxAperiodicAnchors", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasReconCalibration", "equals" => "auto"), "default" => 8, "advanced" => true),
        Dict("key" => "atlasReconCalibrationTransientMultiplier", "label" => "Aperiodic transient ×", "type" => "int", "group" => "atlas", "fieldId" => "atlasReconCalibrationTransientMultiplierField", "inputId" => "atlasReconCalibrationTransientMultiplier", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasReconCalibration", "equals" => "auto"), "default" => 4, "advanced" => true),
        Dict("key" => "atlasReconCalibrationNewtonTol", "label" => "Calibration Newton tol", "type" => "number", "group" => "atlas", "fieldId" => "atlasReconCalibrationNewtonTolField", "inputId" => "atlasReconCalibrationNewtonTol", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasReconCalibration", "equals" => "auto"), "default" => 1e-8, "advanced" => true),
        Dict("key" => "atlasWindowMinSupport", "label" => "Window min support", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasWindowMinSupportField", "inputId" => "atlasWindowMinSupport", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasWindowMergeGap", "label" => "Window merge gap", "type" => "optional_nonnegative_int", "group" => "atlas", "fieldId" => "atlasWindowMergeGapField", "inputId" => "atlasWindowMergeGap", "appliesTo" => ["atlas"], "default" => 1),
        Dict("key" => "atlasSeedPointsPerWindow", "label" => "Seed points per window", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSeedPointsPerWindowField", "inputId" => "atlasSeedPointsPerWindow", "appliesTo" => ["atlas"], "default" => 4),
        Dict("key" => "atlasSeedBoxPadding", "label" => "Seed box padding", "type" => "optional_number", "group" => "atlas", "fieldId" => "atlasSeedBoxPaddingField", "inputId" => "atlasSeedBoxPadding", "appliesTo" => ["atlas"], "default" => 0.15),
        Dict("key" => "atlasSkeletonRetryBudget", "label" => "Skeleton retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSkeletonRetryBudgetField", "inputId" => "atlasSkeletonRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasContinuationRetryBudget", "label" => "Continuation retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasContinuationRetryBudgetField", "inputId" => "atlasContinuationRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasMaxRefinementDepth", "label" => "Max refinement depth", "type" => "optional_nonnegative_int", "group" => "atlas", "fieldId" => "atlasMaxRefinementDepthField", "inputId" => "atlasMaxRefinementDepth", "appliesTo" => ["atlas"], "default" => 2),
        Dict("key" => "atlasCoverageThreshold", "label" => "Coverage threshold", "type" => "optional_number", "group" => "atlas", "fieldId" => "atlasCoverageThresholdField", "inputId" => "atlasCoverageThreshold", "appliesTo" => ["atlas"], "default" => 0.75),
        Dict("key" => "atlasBranchSwitching", "label" => "Branch switching", "type" => "bool", "group" => "atlas", "fieldId" => "atlasBranchSwitchingField", "inputId" => "atlasBranchSwitching", "appliesTo" => ["atlas"], "default" => true),
        Dict("key" => "atlasTimeBudget", "label" => "Time budget (s)", "type" => "optional_number", "group" => "atlas", "fieldId" => "atlasTimeBudgetField", "inputId" => "atlasTimeBudget", "appliesTo" => ["atlas"], "default" => nothing),
        Dict("key" => "atlasMaxRecoveryAttempts", "label" => "Max recovery searches", "type" => "optional_nonnegative_int", "group" => "atlas", "fieldId" => "atlasMaxRecoveryAttemptsField", "inputId" => "atlasMaxRecoveryAttempts", "appliesTo" => ["atlas"], "default" => nothing),
        # Machine-level concern: the default lives in the client's Settings →
        # Compute defaults; this per-run override sits behind Advanced.
        Dict("key" => "threaded", "label" => "Threaded", "type" => "bool", "group" => "solver", "fieldId" => "threadedToggleField", "inputId" => "threadedToggle", "appliesTo" => ["atlas", "continuation", "skeleton", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => Threads.nthreads() > 1, "advanced" => true),
        # Compute backend: unlike `threaded` above, this per-run Advanced override is not
        # redundant with the Settings default — Settings picks CPU vs Auto globally, while a specific
        # run can still pin an explicit detected vendor (or force CPU) regardless of that default.
        # Offered only for analyses with a GPU-capable implementation.
        Dict("key" => "computeBackend", "label" => "Compute backend", "type" => "select", "group" => "solver", "fieldId" => "computeBackendField", "inputId" => "computeBackend", "appliesTo" => ["bifurcation_map", "basins"], "default" => _workbench_default_compute_backend(), "options" => _workbench_compute_backend_options(), "advanced" => true),
        Dict("key" => "computeBackend", "label" => "Compute backend", "type" => "select", "group" => "solver", "fieldId" => "computeBackendField", "inputId" => "computeBackend", "appliesTo" => ["lyapunov_field"], "systemKinds" => ["continuous", "discrete"], "default" => _workbench_default_compute_backend(), "options" => _workbench_compute_backend_options(), "advanced" => true),
        Dict("key" => "reuseNeighborSeeds", "label" => "Reuse neighbor seeds", "type" => "bool", "group" => "continuation", "fieldId" => "reuseNeighborSeedsField", "inputId" => "reuseNeighborSeeds", "appliesTo" => ["atlas", "continuation"], "systemKinds" => ["continuous"], "default" => false),
        Dict("key" => "trimToMinimalPeriod", "label" => "Trim to minimal period", "type" => "bool", "group" => "continuation", "fieldId" => "trimToMinimalPeriodField", "inputId" => "trimToMinimalPeriod", "appliesTo" => ["continuation"], "default" => false),
        Dict("key" => "detectMapSpecialPoints", "label" => "Map special points", "type" => "bool", "group" => "continuation", "fieldId" => "detectMapSpecialPointsField", "inputId" => "detectMapSpecialPoints", "appliesTo" => ["continuation"], "default" => true, "advanced" => true),
        Dict("key" => "atlasEnrichmentMode", "label" => "Result enrichment", "type" => "select", "group" => "continuation", "fieldId" => "atlasEnrichmentModeField", "inputId" => "atlasEnrichmentMode", "appliesTo" => ["atlas"], "default" => "background", "options" => [Dict("value" => "background", "label" => "Background"), Dict("value" => "eager", "label" => "Before display"), Dict("value" => "off", "label" => "Off")], "advanced" => true),
        Dict("key" => "basinsBifParam", "label" => "Parameter value", "type" => "optional_number", "group" => "basins", "fieldId" => "basinsBifParamField", "inputId" => "basinsBifParam", "appliesTo" => ["basins"], "default" => nothing),
        Dict("key" => "gridXMin", "label" => "Grid x minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMinField", "inputId" => "gridXMin", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => -2.0),
        Dict("key" => "gridXMax", "label" => "Grid x maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMaxField", "inputId" => "gridXMax", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 2.0),
        Dict("key" => "gridXSteps", "label" => "Grid x steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridXStepsField", "inputId" => "gridXSteps", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 40),
        Dict("key" => "gridYMin", "label" => "Grid y minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMinField", "inputId" => "gridYMin", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => -2.0),
        Dict("key" => "gridYMax", "label" => "Grid y maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMaxField", "inputId" => "gridYMax", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 2.0),
        Dict("key" => "gridYSteps", "label" => "Grid y steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridYStepsField", "inputId" => "gridYSteps", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 40),
        Dict("key" => "basinsMaxPeriod", "label" => "Max period", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "basinsMaxPeriodField", "inputId" => "basinsMaxPeriod", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 8),
        Dict("key" => "basinsPrecision", "label" => "Precision", "type" => "optional_positive_number", "group" => "basins", "fieldId" => "basinsPrecisionField", "inputId" => "basinsPrecision", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1e-4),
        Dict("key" => "basinsGridCache", "label" => "Reuse cached grid", "type" => "bool", "group" => "basins", "fieldId" => "basinsGridCacheField", "inputId" => "basinsGridCache", "appliesTo" => ["basins"], "default" => true),
        Dict("key" => "mapAParam", "label" => "Parameter A", "type" => "select", "group" => "map", "fieldId" => "mapAParamField", "inputId" => "mapAParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => ""),
        Dict("key" => "mapBParam", "label" => "Parameter B", "type" => "select", "group" => "map", "fieldId" => "mapBParamField", "inputId" => "mapBParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => ""),
        Dict("key" => "mapALinkedParams", "label" => "Linked parameters A", "type" => "multi_select", "group" => "map", "fieldId" => "mapALinkedParamsField", "inputId" => "mapALinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => String[]),
        Dict("key" => "mapBLinkedParams", "label" => "Linked parameters B", "type" => "multi_select", "group" => "map", "fieldId" => "mapBLinkedParamsField", "inputId" => "mapBLinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => String[]),
        Dict("key" => "mapAMin", "label" => "A minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMinField", "inputId" => "mapAMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 0.0),
        Dict("key" => "mapAMax", "label" => "A maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMaxField", "inputId" => "mapAMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 1.0),
        Dict("key" => "mapASteps", "label" => "A steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapAStepsField", "inputId" => "mapASteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 30),
        Dict("key" => "mapBMin", "label" => "B minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMinField", "inputId" => "mapBMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 0.0),
        Dict("key" => "mapBMax", "label" => "B maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMaxField", "inputId" => "mapBMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 1.0),
        Dict("key" => "mapBSteps", "label" => "B steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapBStepsField", "inputId" => "mapBSteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => 30),
        Dict("key" => "mapMaxPeriod", "label" => "Max period", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapMaxPeriodField", "inputId" => "mapMaxPeriod", "appliesTo" => ["bifurcation_map", "codim2_curves", "robust_chaos_region"], "default" => 8),
        Dict("key" => "mapDivergenceBailout", "label" => "Divergence bailout", "type" => "bool", "group" => "map", "fieldId" => "mapDivergenceBailoutField", "inputId" => "mapDivergenceBailout", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => false),
        Dict("key" => "mapAmplitudeCutoff", "label" => "Amplitude cutoff", "type" => "optional_positive_number", "group" => "map", "fieldId" => "mapAmplitudeCutoffField", "inputId" => "mapAmplitudeCutoff", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapDivergenceBailout", "equals" => true), "default" => 500.0),
        Dict("key" => "mapGridCache", "label" => "Reuse cached grid", "type" => "bool", "group" => "map", "fieldId" => "mapGridCacheField", "inputId" => "mapGridCache", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "default" => true),
        Dict("key" => "mapSamplingMode", "label" => "Sampling mode", "type" => "select", "group" => "map", "fieldId" => "mapSamplingModeField", "inputId" => "mapSamplingMode", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "default" => "uniform", "options" => [Dict("value" => "uniform", "label" => "Uniform"), Dict("value" => "adaptive", "label" => "Adaptive")]),
        Dict("key" => "mapAdaptiveTotalBudget", "label" => "Total budget", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapAdaptiveTotalBudgetField", "inputId" => "mapAdaptiveTotalBudget", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSamplingMode", "equals" => "adaptive"), "default" => nothing),
        Dict("key" => "mapAdaptiveMaxDepth", "label" => "Max depth", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapAdaptiveMaxDepthField", "inputId" => "mapAdaptiveMaxDepth", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSamplingMode", "equals" => "adaptive"), "default" => 4),
        Dict("key" => "mapAdaptiveMinConfidence", "label" => "Min confidence", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveMinConfidenceField", "inputId" => "mapAdaptiveMinConfidence", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSamplingMode", "equals" => "adaptive"), "default" => nothing),
        Dict("key" => "mapAdaptiveConfidenceDelta", "label" => "Confidence delta", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveConfidenceDeltaField", "inputId" => "mapAdaptiveConfidenceDelta", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSamplingMode", "equals" => "adaptive"), "default" => nothing),
        Dict("key" => "mapSeedMode", "label" => "Seed mode", "type" => "select", "group" => "map", "fieldId" => "mapSeedModeField", "inputId" => "mapSeedMode", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "default" => "fixed"),
        Dict("key" => "mapNeighborTransient", "label" => "Neighbor transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTransientField", "inputId" => "mapNeighborTransient", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSeedMode", "equals" => "neighbor_accelerated"), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeA", "label" => "Neighbor tile size A", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeAField", "inputId" => "mapNeighborTileSizeA", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeB", "label" => "Neighbor tile size B", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeBField", "inputId" => "mapNeighborTileSizeB", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "phaseTimeStart", "label" => "Time start", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStartField", "inputId" => "phaseTimeStart", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "phaseTimeStop", "label" => "Time stop", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStopField", "inputId" => "phaseTimeStop", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 1.0),
        Dict("key" => "phaseTailFraction", "label" => "Tail fraction", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTailFractionField", "inputId" => "phaseTailFraction", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.35),
        Dict("key" => "phasePoincareCrossings", "label" => "Poincaré crossings", "type" => "optional_nonnegative_int", "group" => "phase", "fieldId" => "phasePoincareCrossingsField", "inputId" => "phasePoincareCrossings", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 50),
        Dict("key" => "phaseMaxSavedPoints", "label" => "Max saved points", "type" => "optional_nonnegative_int", "group" => "phase", "fieldId" => "phaseMaxSavedPointsField", "inputId" => "phaseMaxSavedPoints", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 5000),
        Dict("key" => "fileCache", "label" => "File cache", "type" => "bool", "group" => "analysis", "fieldId" => "fileCacheField", "inputId" => "fileCache", "appliesTo" => ["atlas", "continuation", "collocation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_spectrum", "lyapunov_field", "phase_portrait", "power_spectrum", "filippov_grazing", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => true, "advanced" => true),
        Dict("key" => "cacheSalt", "label" => "Cache salt", "type" => "string", "group" => "analysis", "fieldId" => "cacheSaltField", "inputId" => "cacheSalt", "appliesTo" => ["atlas", "continuation", "collocation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_spectrum", "lyapunov_field", "phase_portrait", "power_spectrum", "filippov_grazing", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => "", "advanced" => true),
        Dict("key" => "reltol", "label" => "ODE relative tolerance", "type" => "number", "group" => "solver", "fieldId" => "reltolField", "inputId" => "reltol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_spectrum", "collocation", "homoclinic", "lyapunov_field", "phase_portrait", "power_spectrum", "filippov_grazing", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region", "chaos_design"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "abstol", "label" => "ODE absolute tolerance", "type" => "number", "group" => "solver", "fieldId" => "abstolField", "inputId" => "abstol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_spectrum", "collocation", "homoclinic", "lyapunov_field", "phase_portrait", "power_spectrum", "filippov_grazing", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region", "chaos_design"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "minCrossingTime", "label" => "Minimum crossing time", "type" => "number", "group" => "solver", "fieldId" => "minCrossingTimeField", "inputId" => "minCrossingTime", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "collocation", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region", "chaos_design"], "systemKinds" => ["continuous"], "default" => 1e-6, "advanced" => true),
        Dict("key" => "odeJacobianMethod", "label" => "ODE Jacobian method", "type" => "select", "group" => "continuation", "fieldId" => "odeJacobianMethodField", "inputId" => "odeJacobianMethod", "appliesTo" => ["atlas", "continuation", "collocation", "codim2_curves", "robust_chaos", "robust_chaos_region", "chaos_design"], "systemKinds" => ["continuous"], "default" => "finite_difference", "options" => [Dict("value" => "finite_difference", "label" => "Finite difference"), Dict("value" => "variational", "label" => "Variational")], "advanced" => true),
        Dict("key" => "detectBifurcation", "label" => "Detect bifurcation points", "type" => "bool", "group" => "continuation", "fieldId" => "detectBifurcationField", "inputId" => "detectBifurcation", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "searchMin", "label" => "Search minimum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMinField", "inputId" => "searchMin", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "searchMax", "label" => "Search maximum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMaxField", "inputId" => "searchMax", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "highPeriodMaxBranchesPerPeriod", "label" => "High-period max branches", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "highPeriodMaxBranchesPerPeriodField", "inputId" => "highPeriodMaxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionSteps", "label" => "Suggestion steps", "type" => "optional_nonnegative_int", "group" => "skeleton", "fieldId" => "suggestionStepsField", "inputId" => "suggestionSteps", "appliesTo" => ["continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionPrecision", "label" => "Suggestion precision", "type" => "optional_positive_number", "group" => "skeleton", "fieldId" => "suggestionPrecisionField", "inputId" => "suggestionPrecision", "appliesTo" => ["continuation", "skeleton"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4), "advanced" => true),
        Dict("key" => "branchDiagnosticMaxPoints", "label" => "Branch diagnostic max points", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "branchDiagnosticMaxPointsField", "inputId" => "branchDiagnosticMaxPoints", "appliesTo" => ["atlas", "continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "initialPoint", "label" => "Initial-point override", "type" => "vector", "group" => "analysis", "fieldId" => "initialPointField", "inputId" => "initialPoint", "appliesTo" => ["atlas", "continuation", "brute_force", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => nothing, "advanced" => true),
        Dict("key" => "phaseMaxIters", "label" => "Max iterations", "type" => "optional_positive_int", "group" => "phase", "fieldId" => "phaseMaxItersField", "inputId" => "phaseMaxIters", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => nothing, "advanced" => true),
        Dict("key" => "basinsXIndex", "label" => "X state index", "type" => "int", "group" => "basins", "fieldId" => "basinsXIndexField", "inputId" => "basinsXIndex", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1, "advanced" => true),
        Dict("key" => "basinsYIndex", "label" => "Y state index", "type" => "int", "group" => "basins", "fieldId" => "basinsYIndexField", "inputId" => "basinsYIndex", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 2, "advanced" => true),
        Dict("key" => "basinsIcTemplate", "label" => "Initial-condition template", "type" => "vector", "group" => "basins", "fieldId" => "basinsIcTemplateField", "inputId" => "basinsIcTemplate", "appliesTo" => ["basins", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapPrecision", "label" => "Precision", "type" => "number", "group" => "map", "fieldId" => "mapPrecisionField", "inputId" => "mapPrecision", "appliesTo" => ["bifurcation_map", "codim2_curves", "robust_chaos_region"], "default" => 1e-4, "advanced" => true),
        Dict("key" => "mapIterations", "label" => "Iterations", "type" => "int", "group" => "map", "fieldId" => "mapIterationsField", "inputId" => "mapIterations", "appliesTo" => ["bifurcation_map", "codim2_curves", "robust_chaos_region"], "default" => 240, "advanced" => true),
        Dict("key" => "mapInitialPoint", "label" => "Initial-point override", "type" => "vector", "group" => "map", "fieldId" => "mapInitialPointField", "inputId" => "mapInitialPoint", "appliesTo" => ["bifurcation_map", "lyapunov_field"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapMultiSeedInitialPoints", "label" => "Multi-seed initial points", "type" => "matrix", "group" => "map", "fieldId" => "mapMultiSeedInitialPointsField", "inputId" => "mapMultiSeedInitialPoints", "appliesTo" => ["bifurcation_map", "robust_chaos_region"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovEnabled", "label" => "Lyapunov overlay", "type" => "bool", "group" => "map", "fieldId" => "mapLyapunovEnabledField", "inputId" => "mapLyapunovEnabled", "appliesTo" => ["bifurcation_map", "codim2_curves", "robust_chaos_region"], "default" => false, "advanced" => true),
        Dict("key" => "mapLyapunovIterations", "label" => "Lyapunov iterations", "type" => "int", "group" => "map", "fieldId" => "mapLyapunovIterationsField", "inputId" => "mapLyapunovIterations", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 0, "advanced" => true),
        Dict("key" => "mapLyapunovTransient", "label" => "Lyapunov transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapLyapunovTransientField", "inputId" => "mapLyapunovTransient", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovPerturbation", "label" => "Lyapunov perturbation", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovPerturbationField", "inputId" => "mapLyapunovPerturbation", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-8, "advanced" => true),
        Dict("key" => "mapLyapunovNeutralTolerance", "label" => "Lyapunov neutral tolerance", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovNeutralToleranceField", "inputId" => "mapLyapunovNeutralTolerance", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves", "robust_chaos_region"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovPerturbation", "label" => "Perturbation", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovPerturbationField", "inputId" => "lyapunovPerturbation", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "lyapunovNeutralTolerance", "label" => "Neutral tolerance", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovNeutralToleranceField", "inputId" => "lyapunovNeutralTolerance", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovDivergenceCutoff", "label" => "Divergence cutoff", "type" => "optional_positive_number", "group" => "lyapunov", "fieldId" => "lyapunovDivergenceCutoffField", "inputId" => "lyapunovDivergenceCutoff", "appliesTo" => ["lyapunov_diagram", "robust_chaos", "robust_chaos_region", "chaos_design"], "default" => nothing, "advanced" => true),
        # Estimator for the standalone lyapunov_field. Continuous: :auto resolves to :variational
        # (flow-time-normalized, GPU-eligible); :two_trajectory is the CPU-only per-return screen.
        # Discrete: :auto takes the tangent map when the map accepts dual numbers, else two-trajectory.
        Dict("key" => "mapLyapunovMethod", "label" => "Estimator", "type" => "select", "group" => "map", "fieldId" => "mapLyapunovMethodField", "inputId" => "mapLyapunovMethod", "appliesTo" => ["lyapunov_field"], "systemKinds" => ["continuous"], "default" => "auto", "options" => [Dict("value" => "auto", "label" => "Accurate transverse (automatic)"), Dict("value" => "variational", "label" => "Variational transverse"), Dict("value" => "two_trajectory", "label" => "Two-trajectory screen")], "advanced" => true),
        Dict("key" => "mapLyapunovMethod", "label" => "Estimator", "type" => "select", "group" => "map", "fieldId" => "mapLyapunovMethodField", "inputId" => "mapLyapunovMethod", "appliesTo" => ["lyapunov_field"], "systemKinds" => ["discrete"], "default" => "auto", "options" => [Dict("value" => "auto", "label" => "Automatic (tangent map when possible)"), Dict("value" => "variational", "label" => "Tangent map"), Dict("value" => "two_trajectory", "label" => "Two-trajectory screen")], "advanced" => true),
        Dict("key" => "codim2TrackingTolerance", "label" => "Tracking tolerance", "type" => "optional_positive_number", "group" => "codim2", "fieldId" => "codim2TrackingToleranceField", "inputId" => "codim2TrackingTolerance", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorSecond", "label" => "Anchor second value", "type" => "optional_number", "group" => "codim2", "fieldId" => "codim2AnchorSecondField", "inputId" => "codim2AnchorSecond", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorCandidateIndex", "label" => "Anchor candidate index", "type" => "int", "group" => "codim2", "fieldId" => "codim2AnchorCandidateIndexField", "inputId" => "codim2AnchorCandidateIndex", "appliesTo" => ["codim2_curves"], "default" => 1, "advanced" => true),
        Dict("key" => "codim2DiagnosticsMaxPoints", "label" => "Diagnostics max points", "type" => "optional_nonnegative_int", "group" => "codim2", "fieldId" => "codim2DiagnosticsMaxPointsField", "inputId" => "codim2DiagnosticsMaxPoints", "appliesTo" => ["codim2_curves"], "default" => 200, "advanced" => true),
        Dict("key" => "codim2FallbackToStabilityFlips", "label" => "Fallback to stability flips", "type" => "bool", "group" => "codim2", "fieldId" => "codim2FallbackToStabilityFlipsField", "inputId" => "codim2FallbackToStabilityFlips", "appliesTo" => ["codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "spectrumMaxIters", "label" => "Max iterations", "type" => "optional_positive_int", "group" => "spectrum", "fieldId" => "spectrumMaxItersField", "inputId" => "spectrumMaxIters", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 10_000_000, "advanced" => true),
        Dict("key" => "atlasAdaptiveRecon", "label" => "Adaptive reconnaissance", "type" => "bool", "group" => "atlas", "fieldId" => "atlasAdaptiveReconField", "inputId" => "atlasAdaptiveRecon", "appliesTo" => ["atlas"], "default" => false, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxDepth", "label" => "Adaptive recon max depth", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxDepthField", "inputId" => "atlasAdaptiveReconMaxDepth", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 1, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxSamples", "label" => "Adaptive recon max samples", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxSamplesField", "inputId" => "atlasAdaptiveReconMaxSamples", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 24, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconConfidenceThreshold", "label" => "Adaptive recon confidence", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconConfidenceThresholdField", "inputId" => "atlasAdaptiveReconConfidenceThreshold", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.35, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconClosureGradientFactor", "label" => "Adaptive recon closure gradient", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconClosureGradientFactorField", "inputId" => "atlasAdaptiveReconClosureGradientFactor", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.75, "advanced" => true),
        Dict("key" => "atlasMaxTotalWindows", "label" => "Max total windows", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalWindowsField", "inputId" => "atlasMaxTotalWindows", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasMaxTotalBranches", "label" => "Max total branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalBranchesField", "inputId" => "atlasMaxTotalBranches", "appliesTo" => ["atlas"], "default" => 128, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxEntries", "label" => "Neighbor-seed max entries", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxEntriesField", "inputId" => "atlasNeighborSeedMaxEntries", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxPoints", "label" => "Neighbor-seed max points", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxPointsField", "inputId" => "atlasNeighborSeedMaxPoints", "appliesTo" => ["atlas"], "default" => 8, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxDistanceFraction", "label" => "Neighbor-seed max distance", "type" => "number", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxDistanceFractionField", "inputId" => "atlasNeighborSeedMaxDistanceFraction", "appliesTo" => ["atlas"], "default" => 0.15, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingWindowFraction", "label" => "Branch-switching window fraction", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingWindowFractionField", "inputId" => "atlasBranchSwitchingWindowFraction", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 0.08, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingPerturbationScale", "label" => "Branch-switching perturbation", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingPerturbationScaleField", "inputId" => "atlasBranchSwitchingPerturbationScale", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSpecialPoints", "label" => "Branch-switching max special points", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSpecialPointsField", "inputId" => "atlasBranchSwitchingMaxSpecialPoints", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSteps", "label" => "Branch-switching max steps", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxStepsField", "inputId" => "atlasBranchSwitchingMaxSteps", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 120, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSeedCandidates", "label" => "Branch-switching max seeds", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSeedCandidatesField", "inputId" => "atlasBranchSwitchingMaxSeedCandidates", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 6, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxBranches", "label" => "Branch-switching max branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxBranchesField", "inputId" => "atlasBranchSwitchingMaxBranches", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
        # Robust-chaos certificate — thresholds and basin evaluation parameter
        Dict("key" => "rcBasinsBifParam", "label" => "Basin evaluation parameter", "type" => "optional_number", "group" => "robust_chaos", "fieldId" => "rcBasinsBifParamField", "inputId" => "rcBasinsBifParam", "appliesTo" => ["robust_chaos", "robust_chaos_region", "chaos_design"], "default" => nothing),
        Dict("key" => "rcMinLyapunovPositiveFraction", "label" => "Min Lyapunov positive fraction", "type" => "number", "group" => "robust_chaos", "fieldId" => "rcMinLyapunovPositiveFractionField", "inputId" => "rcMinLyapunovPositiveFraction", "appliesTo" => ["robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.9),
        Dict("key" => "rcMinLyapunovResolvedFraction", "label" => "Min Lyapunov resolved fraction", "type" => "number", "group" => "robust_chaos", "fieldId" => "rcMinLyapunovResolvedFractionField", "inputId" => "rcMinLyapunovResolvedFraction", "appliesTo" => ["robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.9),
        Dict("key" => "rcMinChaoticBasinFraction", "label" => "Min chaotic basin fraction", "type" => "number", "group" => "robust_chaos", "fieldId" => "rcMinChaoticBasinFractionField", "inputId" => "rcMinChaoticBasinFraction", "appliesTo" => ["robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.8),
        Dict("key" => "rcMinBasinResolvedFraction", "label" => "Min basin resolved fraction", "type" => "number", "group" => "robust_chaos", "fieldId" => "rcMinBasinResolvedFractionField", "inputId" => "rcMinBasinResolvedFraction", "appliesTo" => ["robust_chaos", "robust_chaos_region", "chaos_design"], "default" => 0.8),
        Dict("key" => "rcrSliceAxis", "label" => "Slice axis", "type" => "select", "group" => "robust_chaos", "fieldId" => "rcrSliceAxisField", "inputId" => "rcrSliceAxis", "appliesTo" => ["robust_chaos_region"], "default" => "b", "options" => [Dict("value" => "a", "label" => "Parameter A"), Dict("value" => "b", "label" => "Parameter B")]),
        Dict("key" => "rcrMaxAtlasSlices", "label" => "Max atlas slices", "type" => "int", "group" => "robust_chaos", "fieldId" => "rcrMaxAtlasSlicesField", "inputId" => "rcrMaxAtlasSlices", "appliesTo" => ["robust_chaos_region"], "default" => 3, "advanced" => true),
        Dict("key" => "rcrMaxBasinKnots", "label" => "Max basin knots", "type" => "int", "group" => "robust_chaos", "fieldId" => "rcrMaxBasinKnotsField", "inputId" => "rcrMaxBasinKnots", "appliesTo" => ["robust_chaos_region"], "default" => 3, "advanced" => true),
        Dict("key" => "rcrMinRegionArea", "label" => "Min region area", "type" => "number", "group" => "robust_chaos", "fieldId" => "rcrMinRegionAreaField", "inputId" => "rcrMinRegionArea", "appliesTo" => ["robust_chaos_region"], "default" => 0.0, "advanced" => true),
        Dict("key" => "rcSourceSessionId", "label" => "Source session ID", "type" => "string", "group" => "robust_chaos", "fieldId" => "rcSourceSessionIdField", "inputId" => "rcSourceSessionId", "appliesTo" => ["robust_chaos"], "default" => nothing, "advanced" => true),
        # Basin reachability (derived from a completed continuation/atlas source)
        Dict("key" => "brSourceSessionId", "label" => "Source session ID", "type" => "string", "group" => "branch_reachability", "fieldId" => "brSourceSessionIdField", "inputId" => "brSourceSessionId", "appliesTo" => ["branch_reachability"], "default" => nothing, "advanced" => true),
        Dict("key" => "brParamSamples", "label" => "Parameter knots", "type" => "csv_number", "group" => "branch_reachability", "fieldId" => "brParamSamplesField", "inputId" => "brParamSamples", "appliesTo" => ["branch_reachability"], "default" => Float64[]),
        Dict("key" => "brParamKnots", "label" => "Derived knot count", "type" => "optional_positive_int", "group" => "branch_reachability", "fieldId" => "brParamKnotsField", "inputId" => "brParamKnots", "appliesTo" => ["branch_reachability"], "default" => 5),
        Dict("key" => "brXIndex", "label" => "Seed grid x state index", "type" => "int", "group" => "branch_reachability", "fieldId" => "brXIndexField", "inputId" => "brXIndex", "appliesTo" => ["branch_reachability"], "default" => 1),
        Dict("key" => "brYIndex", "label" => "Seed grid y state index", "type" => "int", "group" => "branch_reachability", "fieldId" => "brYIndexField", "inputId" => "brYIndex", "appliesTo" => ["branch_reachability"], "default" => 2),
        Dict("key" => "brXMin", "label" => "Seed grid x minimum", "type" => "optional_number", "group" => "branch_reachability", "fieldId" => "brXMinField", "inputId" => "brXMin", "appliesTo" => ["branch_reachability"], "default" => nothing),
        Dict("key" => "brXMax", "label" => "Seed grid x maximum", "type" => "optional_number", "group" => "branch_reachability", "fieldId" => "brXMaxField", "inputId" => "brXMax", "appliesTo" => ["branch_reachability"], "default" => nothing),
        Dict("key" => "brYMin", "label" => "Seed grid y minimum", "type" => "optional_number", "group" => "branch_reachability", "fieldId" => "brYMinField", "inputId" => "brYMin", "appliesTo" => ["branch_reachability"], "default" => nothing),
        Dict("key" => "brYMax", "label" => "Seed grid y maximum", "type" => "optional_number", "group" => "branch_reachability", "fieldId" => "brYMaxField", "inputId" => "brYMax", "appliesTo" => ["branch_reachability"], "default" => nothing),
        Dict("key" => "brXSteps", "label" => "Seed grid x steps", "type" => "int", "group" => "branch_reachability", "fieldId" => "brXStepsField", "inputId" => "brXSteps", "appliesTo" => ["branch_reachability"], "default" => 40),
        Dict("key" => "brYSteps", "label" => "Seed grid y steps", "type" => "int", "group" => "branch_reachability", "fieldId" => "brYStepsField", "inputId" => "brYSteps", "appliesTo" => ["branch_reachability"], "default" => 40),
        Dict("key" => "brMaxPeriod", "label" => "Max period", "type" => "int", "group" => "branch_reachability", "fieldId" => "brMaxPeriodField", "inputId" => "brMaxPeriod", "appliesTo" => ["branch_reachability"], "default" => 10),
        Dict("key" => "brPrecision", "label" => "Precision", "type" => "number", "group" => "branch_reachability", "fieldId" => "brPrecisionField", "inputId" => "brPrecision", "appliesTo" => ["branch_reachability"], "default" => 1e-4, "advanced" => true),
        Dict("key" => "brIterations", "label" => "Iterations", "type" => "int", "group" => "branch_reachability", "fieldId" => "brIterationsField", "inputId" => "brIterations", "appliesTo" => ["branch_reachability"], "default" => 1000, "advanced" => true),
        Dict("key" => "brMatchTolerance", "label" => "Match tolerance", "type" => "number", "group" => "branch_reachability", "fieldId" => "brMatchToleranceField", "inputId" => "brMatchTolerance", "appliesTo" => ["branch_reachability"], "default" => 1e-3, "advanced" => true),
        Dict("key" => "brAmbiguityRatio", "label" => "Ambiguity ratio", "type" => "number", "group" => "branch_reachability", "fieldId" => "brAmbiguityRatioField", "inputId" => "brAmbiguityRatio", "appliesTo" => ["branch_reachability"], "default" => 0.5, "advanced" => true),
        Dict("key" => "brStabilityTol", "label" => "Stability tolerance", "type" => "number", "group" => "branch_reachability", "fieldId" => "brStabilityTolField", "inputId" => "brStabilityTol", "appliesTo" => ["branch_reachability"], "default" => 1e-7, "advanced" => true),
        # Tolerance regime map (derived from a completed 2D bifurcation map)
        Dict("key" => "tmSourceSessionId", "label" => "Source session ID", "type" => "string", "group" => "tolerance_map", "fieldId" => "tmSourceSessionIdField", "inputId" => "tmSourceSessionId", "appliesTo" => ["tolerance_map"], "default" => nothing, "advanced" => true),
        Dict("key" => "tmToleranceAKind", "label" => "A-axis tolerance", "type" => "select", "group" => "tolerance_map", "fieldId" => "tmToleranceAKindField", "inputId" => "tmToleranceAKind", "appliesTo" => ["tolerance_map"], "default" => "uniform", "options" => [Dict("value" => "uniform", "label" => "Uniform (± half-width)"), Dict("value" => "gaussian", "label" => "Gaussian (std)")]),
        Dict("key" => "tmToleranceAScale", "label" => "A-axis tolerance scale", "type" => "number", "group" => "tolerance_map", "fieldId" => "tmToleranceAScaleField", "inputId" => "tmToleranceAScale", "appliesTo" => ["tolerance_map"], "default" => 0.0),
        Dict("key" => "tmToleranceBKind", "label" => "B-axis tolerance", "type" => "select", "group" => "tolerance_map", "fieldId" => "tmToleranceBKindField", "inputId" => "tmToleranceBKind", "appliesTo" => ["tolerance_map"], "default" => "uniform", "options" => [Dict("value" => "uniform", "label" => "Uniform (± half-width)"), Dict("value" => "gaussian", "label" => "Gaussian (std)")]),
        Dict("key" => "tmToleranceBScale", "label" => "B-axis tolerance scale", "type" => "number", "group" => "tolerance_map", "fieldId" => "tmToleranceBScaleField", "inputId" => "tmToleranceBScale", "appliesTo" => ["tolerance_map"], "default" => 0.0),
        Dict("key" => "tmSamples", "label" => "Samples per cell", "type" => "int", "group" => "tolerance_map", "fieldId" => "tmSamplesField", "inputId" => "tmSamples", "appliesTo" => ["tolerance_map"], "default" => 2000),
        Dict("key" => "tmSeed", "label" => "Random seed", "type" => "string", "group" => "tolerance_map", "fieldId" => "tmSeedField", "inputId" => "tmSeed", "appliesTo" => ["tolerance_map"], "default" => "4483551", "advanced" => true),
        Dict("key" => "tmAperiodicIsRegime", "label" => "Aperiodic is a regime", "type" => "bool", "group" => "tolerance_map", "fieldId" => "tmAperiodicIsRegimeField", "inputId" => "tmAperiodicIsRegime", "appliesTo" => ["tolerance_map"], "default" => true, "advanced" => true),
        Dict("key" => "tmDivergedIsRegime", "label" => "Diverged is a regime", "type" => "bool", "group" => "tolerance_map", "fieldId" => "tmDivergedIsRegimeField", "inputId" => "tmDivergedIsRegime", "appliesTo" => ["tolerance_map"], "default" => true, "advanced" => true),
        # Chaos-source inverse design: operating band reuses bifurcationParam/paramMin/paramMax and
        # the robust_chaos/atlas/lyapunov/basins/continuation fields.  New keys cover the design
        # search axis, signal measurement, and target requirements.
        Dict("key" => "cdDesignParam", "label" => "Design parameter", "type" => "select", "group" => "chaos_design", "fieldId" => "cdDesignParamField", "inputId" => "cdDesignParam", "appliesTo" => ["chaos_design"], "default" => ""),
        Dict("key" => "cdDesignMin", "label" => "Search minimum", "type" => "number", "group" => "chaos_design", "fieldId" => "cdDesignMinField", "inputId" => "cdDesignMin", "appliesTo" => ["chaos_design"], "default" => 0.0),
        Dict("key" => "cdDesignMax", "label" => "Search maximum", "type" => "number", "group" => "chaos_design", "fieldId" => "cdDesignMaxField", "inputId" => "cdDesignMax", "appliesTo" => ["chaos_design"], "default" => 1.0),
        Dict("key" => "cdSamplesPerAxis", "label" => "Coarse samples", "type" => "int", "group" => "chaos_design", "fieldId" => "cdSamplesPerAxisField", "inputId" => "cdSamplesPerAxis", "appliesTo" => ["chaos_design"], "default" => 5),
        Dict("key" => "cdRefinementLevels", "label" => "Refinement levels", "type" => "int", "group" => "chaos_design", "fieldId" => "cdRefinementLevelsField", "inputId" => "cdRefinementLevels", "appliesTo" => ["chaos_design"], "default" => 2),
        Dict("key" => "cdSurvivorsPerLevel", "label" => "Survivors per level", "type" => "int", "group" => "chaos_design", "fieldId" => "cdSurvivorsPerLevelField", "inputId" => "cdSurvivorsPerLevel", "appliesTo" => ["chaos_design"], "default" => 5),
        Dict("key" => "cdMaxEvaluations", "label" => "Max evaluations", "type" => "int", "group" => "chaos_design", "fieldId" => "cdMaxEvaluationsField", "inputId" => "cdMaxEvaluations", "appliesTo" => ["chaos_design"], "default" => 200),
        Dict("key" => "cdMinAmplitude", "label" => "Min amplitude", "type" => "number", "group" => "chaos_design", "fieldId" => "cdMinAmplitudeField", "inputId" => "cdMinAmplitude", "appliesTo" => ["chaos_design"], "default" => 0.0),
        Dict("key" => "cdMaxAmplitude", "label" => "Max amplitude", "type" => "optional_positive_number", "group" => "chaos_design", "fieldId" => "cdMaxAmplitudeField", "inputId" => "cdMaxAmplitude", "appliesTo" => ["chaos_design"], "default" => nothing),
        Dict("key" => "cdMinSpectralFlatness", "label" => "Min spectral flatness", "type" => "number", "group" => "chaos_design", "fieldId" => "cdMinSpectralFlatnessField", "inputId" => "cdMinSpectralFlatness", "appliesTo" => ["chaos_design"], "default" => 0.0),
        Dict("key" => "cdMinRobustnessScore", "label" => "Min robustness score", "type" => "number", "group" => "chaos_design", "fieldId" => "cdMinRobustnessScoreField", "inputId" => "cdMinRobustnessScore", "appliesTo" => ["chaos_design"], "default" => 0.0),
        Dict("key" => "cdStateIndex", "label" => "Signal state index", "type" => "int", "group" => "chaos_design", "fieldId" => "cdStateIndexField", "inputId" => "cdStateIndex", "appliesTo" => ["chaos_design"], "default" => 1),
        Dict("key" => "cdDiscreteTransient", "label" => "Discrete transient", "type" => "int", "group" => "chaos_design", "fieldId" => "cdDiscreteTransientField", "inputId" => "cdDiscreteTransient", "appliesTo" => ["chaos_design"], "systemKinds" => ["discrete"], "default" => 500),
        Dict("key" => "cdDiscreteSamples", "label" => "Discrete samples", "type" => "int", "group" => "chaos_design", "fieldId" => "cdDiscreteSamplesField", "inputId" => "cdDiscreteSamples", "appliesTo" => ["chaos_design"], "systemKinds" => ["discrete"], "default" => 2048),
        Dict("key" => "cdDiscreteSampleInterval", "label" => "Sample interval", "type" => "int", "group" => "chaos_design", "fieldId" => "cdDiscreteSampleIntervalField", "inputId" => "cdDiscreteSampleInterval", "appliesTo" => ["chaos_design"], "systemKinds" => ["discrete"], "default" => 1),
        Dict("key" => "cdDiscreteWindow", "label" => "Spectral window", "type" => "select", "group" => "chaos_design", "fieldId" => "cdDiscreteWindowField", "inputId" => "cdDiscreteWindow", "appliesTo" => ["chaos_design"], "systemKinds" => ["discrete"], "default" => "hann", "options" => [Dict("value" => "hann", "label" => "Hann"), Dict("value" => "none", "label" => "None (rectangular)")]),
        Dict("key" => "cdDivergenceCutoff", "label" => "Signal divergence cutoff", "type" => "number", "group" => "chaos_design", "fieldId" => "cdDivergenceCutoffField", "inputId" => "cdDivergenceCutoff", "appliesTo" => ["chaos_design"], "default" => 1e6, "advanced" => true),
    ]
    return _attach_workbench_analysis_option_docs!(schema)
end

function _workbench_schema_default_run_config(kind::AbstractString)
    defaults = Dict{String, Any}()
    for descriptor in _workbench_analysis_option_schema()
        key = get(descriptor, "key", nothing)
        isnothing(key) && continue
        haskey(descriptor, "default") || haskey(descriptor, "defaultByKind") || continue
        value = if haskey(descriptor, "defaultByKind")
            defaults_by_kind = get(descriptor, "defaultByKind", Dict{String, Any}())
            deepcopy(get(defaults_by_kind, kind, get(descriptor, "default", nothing)))
        else
            deepcopy(get(descriptor, "default", nothing))
        end
        defaults[String(key)] = value
    end
    return defaults
end

# The extended-analysis presets below are curated per system: each `runConfig` is populated from
# that system's own `analysisDefaults` (its studied sweep window, operating point, and parameter
# plane), so the preset lands on the regime the system was set up for rather than a blank
# "use whatever is on screen" run. Descriptions name the actual window/point. These builders run
# after `analysisDefaults` is finalized in `_apply_workbench_extended_analysis_support!`.

# Compact "a = 1.0, b = 0.3" summary of a parameter operating point for preset descriptions.
function _preset_point_summary(params::AbstractDict)
    isempty(params) && return ""
    return join(["$(k) = $(params[k])" for k in sort(collect(keys(params)); by=String)], ", ")
end

# Copy the studied fixed-parameter operating point into a preset runConfig (if the system declares one).
function _preset_operating_point!(run_config::AbstractDict, defaults::AbstractDict)
    point = _jsonish_dict(get(defaults, "analysisParams", Dict{String, Any}()))
    isempty(point) || (run_config["analysisParams"] = deepcopy(point))
    return point
end

# Copy the studied 1D bifurcation sweep (parameter + interval + linked parameters) into a preset.
function _preset_sweep_window!(run_config::AbstractDict, defaults::AbstractDict)
    param = _as_string(get(defaults, "bifurcationParam", ""), "")
    isempty(param) || (run_config["bifurcationParam"] = param)
    haskey(defaults, "paramMin") && (run_config["paramMin"] = defaults["paramMin"])
    haskey(defaults, "paramMax") && (run_config["paramMax"] = defaults["paramMax"])
    linked = get(defaults, "linkedBifurcationParams", nothing)
    if linked isa AbstractVector && !isempty(linked)
        run_config["linkedBifurcationParams"] = collect(linked)
    end
    return (param, get(defaults, "paramMin", nothing), get(defaults, "paramMax", nothing))
end

# Copy the studied 2D parameter plane (axes + bounds + linked parameters) into a preset.
function _preset_map_plane!(run_config::AbstractDict, defaults::AbstractDict)
    for key in ("mapAParam", "mapBParam", "mapAMin", "mapAMax", "mapASteps",
                "mapBMin", "mapBMax", "mapBSteps", "mapALinkedParams", "mapBLinkedParams")
        if haskey(defaults, key)
            value = defaults[key]
            run_config[key] = value isa AbstractVector ? collect(value) : value
        end
    end
    return (_as_string(get(defaults, "mapAParam", ""), ""), _as_string(get(defaults, "mapBParam", ""), ""),
            get(defaults, "mapAMin", nothing), get(defaults, "mapAMax", nothing),
            get(defaults, "mapBMin", nothing), get(defaults, "mapBMax", nothing))
end

function _preset_interval_note(param, pmin, pmax)
    (isempty(param) || isnothing(pmin) || isnothing(pmax)) && return ""
    return " across $(param) ∈ [$(pmin), $(pmax)]"
end

function _preset_plane_note(a_param, b_param, amin, amax, bmin, bmax)
    (isempty(a_param) || isempty(b_param)) && return "the parameter plane"
    (isnothing(amin) || isnothing(amax) || isnothing(bmin) || isnothing(bmax)) &&
        return "the $(a_param)–$(b_param) plane"
    return "the $(a_param) ∈ [$(amin), $(amax)] × $(b_param) ∈ [$(bmin), $(bmax)] plane"
end

function _default_lyapunov_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}()
    param, pmin, pmax = _preset_sweep_window!(run_config, defaults)
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-default",
        "label" => "Lyapunov diagram: largest-exponent sweep",
        "description" => "Largest Lyapunov exponent for the $(label)$(_preset_interval_note(param, pmin, pmax)), over the system's studied bifurcation sweep.",
        "analysisType" => "lyapunov_diagram",
        "runConfig" => run_config
    )
end

function _default_lyapunov_field_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}()
    a_param, b_param, amin, amax, bmin, bmax = _preset_map_plane!(run_config, defaults)
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-field-default",
        "label" => "Lyapunov field: parameter-plane exponents",
        "description" => "Largest Lyapunov exponent for the $(label) sampled directly over $(_preset_plane_note(a_param, b_param, amin, amax, bmin, bmax)), without first computing a period map.",
        "analysisType" => "lyapunov_field",
        "runConfig" => run_config
    )
end

function _default_codim2_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}(
        "codim2Kind" => _as_string(get(defaults, "codim2Kind", "pd"), "pd"),
        "codim2Periods" => _as_int_vector(get(defaults, "codim2Periods", [1]), [1]),
        "codim2Engine" => "slice_tracking"
    )
    a_param, b_param, amin, amax, bmin, bmax = _preset_map_plane!(run_config, defaults)
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-codim2-default",
        "label" => "Codim-2: period-doubling locus",
        "description" => "Trace the period-doubling codimension-2 locus for the $(label) over $(_preset_plane_note(a_param, b_param, amin, amax, bmin, bmax)), overlaid on the periodicity heatmap.",
        "analysisType" => "codim2_curves",
        "runConfig" => run_config
    )
end

function _default_power_spectrum_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}()
    point = _preset_operating_point!(run_config, defaults)
    summary = _preset_point_summary(point)
    point_note = isempty(summary) ? "the system's operating point" : "$(summary)"
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-power-spectrum-default",
        "label" => "Power spectrum: time tail + FFT",
        "description" => "Time-tail waveform and one-sided FFT power spectrum for the $(label) at $(point_note).",
        "analysisType" => "power_spectrum",
        "runConfig" => run_config
    )
end

function _default_lyapunov_spectrum_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}("lyapSpectrumK" => 0)
    point = _preset_operating_point!(run_config, defaults)
    summary = _preset_point_summary(point)
    point_note = isempty(summary) ? "the system's operating point" : "$(summary)"
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-spectrum-default",
        "label" => "Lyapunov spectrum: full exponents",
        "description" => "Full Lyapunov spectrum for the $(label) at $(point_note), with each exponent's finite-time convergence.",
        "analysisType" => "lyapunov_spectrum",
        "runConfig" => run_config
    )
end

function _default_collocation_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    run_config = Dict{String, Any}("collocationPeriod" => 1)
    param, pmin, pmax = _preset_sweep_window!(run_config, defaults)
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-collocation-default",
        "label" => "Collocation: period-1 orbit branch",
        "description" => "Continue the period-1 limit cycle of the $(label) by orthogonal collocation$(_preset_interval_note(param, pmin, pmax)), plotting orbit amplitude with return-map stability.",
        "analysisType" => "collocation",
        "runConfig" => run_config
    )
end

function _default_chaos_design_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    label = _as_string(get(spec, "label", "system"), "system")
    sys_id = _as_string(get(spec, "id", "system"), "system")
    run_config = Dict{String, Any}()
    _preset_sweep_window!(run_config, defaults)
    design_param = _as_string(get(defaults, "cdDesignParam", ""), "")
    isempty(design_param) || (run_config["cdDesignParam"] = design_param)
    for key in ("cdDesignMin", "cdDesignMax", "cdSamplesPerAxis", "cdMaxEvaluations",
                "cdMinAmplitude", "cdMinSpectralFlatness", "cdMinRobustnessScore")
        haskey(defaults, key) && (run_config[key] = defaults[key])
    end
    bif_note = _preset_interval_note(
        _as_string(get(defaults, "bifurcationParam", ""), ""),
        get(defaults, "paramMin", nothing), get(defaults, "paramMax", nothing)
    )
    design_note = isempty(design_param) ? "" : " with $(design_param) as the design variable"
    return Dict(
        "id" => "$(sys_id)-chaos-design-default",
        "label" => "Chaos source design: parameter search",
        "description" => "Search for $(label) parameters that meet amplitude and spectral-flatness targets while remaining robustly chaotic$(bif_note)$(design_note).",
        "analysisType" => "chaos_design",
        "runConfig" => run_config
    )
end

function _apply_workbench_extended_analysis_support!(specs::Vector{<:AbstractDict{<:AbstractString, <:Any}})
    for spec in specs
        supported = unique!(filter(!isempty, [lowercase(strip(_as_string(item, ""))) for item in get(spec, "supportedAnalyses", String[])]))
        if "lyapunov_diagram" ∉ supported
            push!(supported, "lyapunov_diagram")
        end
        if "lyapunov_spectrum" ∉ supported
            push!(supported, "lyapunov_spectrum")
        end
        defaults = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(get(spec, "analysisDefaults", Dict{String, Any}())))
        param_defaults = _jsonish_dict(get(defaults, "analysisParams", Dict{String, Any}()))
        has_two_params = length(param_defaults) >= 2
        if has_two_params && "lyapunov_field" ∉ supported
            push!(supported, "lyapunov_field")
        end
        if has_two_params && "continuation" in supported && "bifurcation_map" in supported && "codim2_curves" ∉ supported
            push!(supported, "codim2_curves")
        end
        if _as_string(get(spec, "kind", "discrete"), "discrete") == "continuous" && "power_spectrum" ∉ supported
            push!(supported, "power_spectrum")
        end
        if _as_string(get(spec, "kind", "discrete"), "discrete") == "continuous" && "collocation" ∉ supported
            push!(supported, "collocation")
        end
        # Discrete maps (and those that already support basins explicitly) get robust_chaos auto-added.
        if "basins" in supported && "lyapunov_diagram" in supported && "robust_chaos" ∉ supported
            push!(supported, "robust_chaos")
        end
        # chaos_design is available for systems that already support robust_chaos and have >= 2 params.
        if "robust_chaos" in supported && has_two_params && "chaos_design" ∉ supported
            push!(supported, "chaos_design")
        end
        # Basin reachability is derived from a completed continuation/atlas run, so a system is eligible
        # only when it can produce branches. Staged contextually; hidden from the cold picker.
        if ("atlas" in supported || "continuation" in supported) && "branch_reachability" ∉ supported
            push!(supported, "branch_reachability")
        end
        # Tolerance regime map is derived from a completed 2D bifurcation map, so eligibility follows
        # bifurcation_map support. Staged contextually; hidden from the cold picker.
        if "bifurcation_map" in supported && "tolerance_map" ∉ supported
            push!(supported, "tolerance_map")
        end
        if "bifurcation_map" in supported && "robust_chaos_region" ∉ supported
            push!(supported, "robust_chaos_region")
        end
        if "collocation" in supported && "homoclinic" ∉ supported
            push!(supported, "homoclinic")
        end
        unique!(supported)
        spec["supportedAnalyses"] = supported

        defaults["lyapunovSteps"] = get(defaults, "lyapunovSteps", _as_int(get(defaults, "bfSteps", 160), 160))
        defaults["lyapunovIterations"] = get(defaults, "lyapunovIterations", _as_int(get(defaults, "bfIterations", 240), 240))
        defaults["lyapunovTransient"] = get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180))
        defaults["mapLyapunovIterations"] = get(defaults, "mapLyapunovIterations", get(defaults, "lyapunovIterations", _as_int(get(defaults, "mapIterations", 240), 240)))
        defaults["mapLyapunovTransient"] = get(defaults, "mapLyapunovTransient", get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180)))
        defaults["lyapSpectrumK"] = get(defaults, "lyapSpectrumK", 0)
        defaults["lyapSpectrumSteps"] = get(defaults, "lyapSpectrumSteps", 2000)
        defaults["lyapSpectrumTransient"] = get(defaults, "lyapSpectrumTransient", 200)
        defaults["lyapSpectrumRenormDt"] = get(defaults, "lyapSpectrumRenormDt", 0.5)
        defaults["codim2Periods"] = get(defaults, "codim2Periods", [max(1, first(_as_int_vector(get(defaults, "periods", [1]), [1])))])
        defaults["codim2Kind"] = get(defaults, "codim2Kind", "pd")
        defaults["codim2EndpointMargin"] = get(defaults, "codim2EndpointMargin", 0.0)
        defaults["codim2TrackingMode"] = get(defaults, "codim2TrackingMode", "nearest")
        defaults["codim2AnchorCandidateIndex"] = get(defaults, "codim2AnchorCandidateIndex", 1)
        defaults["codim2DiagnosticsMaxPoints"] = get(defaults, "codim2DiagnosticsMaxPoints", 200)
        defaults["codim2FallbackToStabilityFlips"] = get(defaults, "codim2FallbackToStabilityFlips", true)
        defaults["spectrumParamValues"] = get(defaults, "spectrumParamValues", Float64[])
        defaults["spectrumTimeStart"] = get(defaults, "spectrumTimeStart", 0.0)
        defaults["spectrumTimeStop"] = get(defaults, "spectrumTimeStop", get(defaults, "phaseTimeStop", 20.0))
        defaults["spectrumDt"] = get(defaults, "spectrumDt", 0.01)
        defaults["spectrumTailFraction"] = get(defaults, "spectrumTailFraction", 0.6)
        defaults["spectrumStateIndex"] = get(defaults, "spectrumStateIndex", 1)
        defaults["spectrumWindow"] = get(defaults, "spectrumWindow", "hann")
        defaults["spectrumMaxIters"] = get(defaults, "spectrumMaxIters", 10_000_000)
        defaults["filippovMode"] = get(defaults, "filippovMode", "points")
        defaults["filippovEventName"] = get(defaults, "filippovEventName", "")
        defaults["filippovTimeStart"] = get(defaults, "filippovTimeStart", 0.0)
        defaults["filippovTimeStop"] = get(defaults, "filippovTimeStop", get(defaults, "phaseTimeStop", 20.0))
        defaults["filippovSampleCount"] = get(defaults, "filippovSampleCount", 800)
        defaults["filippovGuardTolerance"] = get(defaults, "filippovGuardTolerance", 1e-8)
        defaults["filippovVelocityTolerance"] = get(defaults, "filippovVelocityTolerance", 1e-8)
        defaults["filippovAccelerationTolerance"] = get(defaults, "filippovAccelerationTolerance", 1e-8)
        defaults["filippovDerivativeStep"] = get(defaults, "filippovDerivativeStep", 1e-5)
        defaults["filippovPrimaryParam"] = get(defaults, "filippovPrimaryParam", get(defaults, "mapAParam", get(defaults, "bifurcationParam", "")))
        defaults["filippovPrimaryMin"] = get(defaults, "filippovPrimaryMin", get(defaults, "mapAMin", get(defaults, "paramMin", 0.0)))
        defaults["filippovPrimaryMax"] = get(defaults, "filippovPrimaryMax", get(defaults, "mapAMax", get(defaults, "paramMax", 1.0)))
        defaults["filippovSecondaryParam"] = get(defaults, "filippovSecondaryParam", get(defaults, "mapBParam", ""))
        defaults["filippovSecondaryMin"] = get(defaults, "filippovSecondaryMin", get(defaults, "mapBMin", 0.0))
        defaults["filippovSecondaryMax"] = get(defaults, "filippovSecondaryMax", get(defaults, "mapBMax", 1.0))
        defaults["filippovSecondarySteps"] = get(defaults, "filippovSecondarySteps", 20)
        defaults["filippovMargin"] = get(defaults, "filippovMargin", "minimum")
        defaults["collocationPeriod"] = get(defaults, "collocationPeriod", 1)
        defaults["collocationNtst"] = get(defaults, "collocationNtst", 40)
        defaults["collocationDegree"] = get(defaults, "collocationDegree", 4)
        defaults["collocationStateIndex"] = get(defaults, "collocationStateIndex", 1)
        defaults["collocationSettleTime"] = get(defaults, "collocationSettleTime", get(defaults, "phaseTimeStop", 200.0))
        defaults["collocationSeedSpan"] = get(defaults, "collocationSeedSpan", 1.3)
        defaults["collocationMeshAdapt"] = get(defaults, "collocationMeshAdapt", false)
        defaults["collocationNewtonMaxIter"] = get(defaults, "collocationNewtonMaxIter", 30)
        defaults["collocationOptimalPeriod"] = get(defaults, "collocationOptimalPeriod", true)
        defaults["collocationBothside"] = get(defaults, "collocationBothside", true)
        defaults["homoclinicParam"] = get(defaults, "homoclinicParam", "")
        defaults["homoclinicMin"] = get(defaults, "homoclinicMin", 0.0)
        defaults["homoclinicMax"] = get(defaults, "homoclinicMax", 1.0)
        defaults["homoclinicMaxReturnTime"] = get(defaults, "homoclinicMaxReturnTime", 100.0)
        defaults["homoclinicConnectionKind"] = get(defaults, "homoclinicConnectionKind", "homoclinic")
        defaults["homoclinicTargetSessionId"] = get(defaults, "homoclinicTargetSessionId", "")
        defaults["cycleSeedSourcePhases"] = get(defaults, "cycleSeedSourcePhases", 24)
        defaults["cycleSeedTargetPhases"] = get(defaults, "cycleSeedTargetPhases", 24)
        defaults["cycleSeedPerturbation"] = get(defaults, "cycleSeedPerturbation", 1e-3)
        defaults["cycleSeedMaxTime"] = get(defaults, "cycleSeedMaxTime", defaults["homoclinicMaxReturnTime"])
        defaults["cycleSeedMinTime"] = get(defaults, "cycleSeedMinTime", 1e-3)
        defaults["cycleSeedSamples"] = get(defaults, "cycleSeedSamples", 1200)
        defaults["cycleSeedDistanceTolerance"] = get(defaults, "cycleSeedDistanceTolerance", 5e-2)
        defaults["cycleSeedMaxDirections"] = get(defaults, "cycleSeedMaxDirections", 4)
        defaults["cycleSeedPrimaryTolerance"] = get(defaults, "cycleSeedPrimaryTolerance", 1e-4)
        defaults["rcMinLyapunovPositiveFraction"] = get(defaults, "rcMinLyapunovPositiveFraction", 0.9)
        defaults["rcMinLyapunovResolvedFraction"] = get(defaults, "rcMinLyapunovResolvedFraction", 0.9)
        defaults["rcMinChaoticBasinFraction"] = get(defaults, "rcMinChaoticBasinFraction", 0.8)
        defaults["rcMinBasinResolvedFraction"] = get(defaults, "rcMinBasinResolvedFraction", 0.8)
        bif_param_name = _as_string(get(defaults, "bifurcationParam", ""), "")
        second_param_name = let names = sort(collect(keys(param_defaults)); by=String)
            alt = filter(n -> n != bif_param_name, names)
            isempty(alt) ? "" : String(first(alt))
        end
        design_nominal = get(param_defaults, second_param_name, nothing)
        default_design_bounds = if design_nominal isa Real && isfinite(design_nominal)
            nominal = Float64(design_nominal)
            radius = iszero(nominal) ? 1.0 : abs(nominal) * 0.25
            (nominal - radius, nominal + radius)
        else
            (0.0, 1.0)
        end
        defaults["cdDesignParam"] = get(defaults, "cdDesignParam", second_param_name)
        defaults["cdDesignMin"] = get(defaults, "cdDesignMin", default_design_bounds[1])
        defaults["cdDesignMax"] = get(defaults, "cdDesignMax", default_design_bounds[2])
        defaults["cdSamplesPerAxis"] = get(defaults, "cdSamplesPerAxis", 5)
        defaults["cdRefinementLevels"] = get(defaults, "cdRefinementLevels", 2)
        defaults["cdSurvivorsPerLevel"] = get(defaults, "cdSurvivorsPerLevel", 5)
        defaults["cdMaxEvaluations"] = get(defaults, "cdMaxEvaluations", 50)
        defaults["cdMinAmplitude"] = get(defaults, "cdMinAmplitude", 0.0)
        defaults["cdMaxAmplitude"] = get(defaults, "cdMaxAmplitude", nothing)
        defaults["cdMinSpectralFlatness"] = get(defaults, "cdMinSpectralFlatness", 0.0)
        defaults["cdMinRobustnessScore"] = get(defaults, "cdMinRobustnessScore", 0.0)
        defaults["cdStateIndex"] = get(defaults, "cdStateIndex", 1)
        defaults["cdDiscreteTransient"] = get(defaults, "cdDiscreteTransient", 500)
        defaults["cdDiscreteSamples"] = get(defaults, "cdDiscreteSamples", 2048)
        defaults["cdDiscreteSampleInterval"] = get(defaults, "cdDiscreteSampleInterval", 1)
        defaults["cdDiscreteWindow"] = get(defaults, "cdDiscreteWindow", "hann")
        defaults["cdDivergenceCutoff"] = get(defaults, "cdDivergenceCutoff", 1e6)
        spec["analysisDefaults"] = defaults

        presets = Dict{String, Any}[Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(item)) for item in get(spec, "analysisPresets", Any[])]
        if !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_diagram" for item in presets)
            push!(presets, _default_lyapunov_preset(spec))
        end
        if "lyapunov_spectrum" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_spectrum" for item in presets)
            push!(presets, _default_lyapunov_spectrum_preset(spec))
        end
        if "collocation" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "collocation" for item in presets)
            push!(presets, _default_collocation_preset(spec))
        end
        if has_two_params && "lyapunov_field" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_field" for item in presets)
            push!(presets, _default_lyapunov_field_preset(spec))
        end
        if has_two_params && "codim2_curves" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "codim2_curves" for item in presets)
            push!(presets, _default_codim2_preset(spec))
        end
        if "power_spectrum" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "power_spectrum" for item in presets)
            push!(presets, _default_power_spectrum_preset(spec))
        end
        if "chaos_design" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "chaos_design" for item in presets)
            push!(presets, _default_chaos_design_preset(spec))
        end
        # robust_chaos is derived-only and staged contextually; no auto-generated preset.
        spec["analysisPresets"] = presets
    end
    return specs
end

function _merge_workbench_run_config(base::AbstractDict{<:AbstractString, <:Any},
                                     overrides::AbstractDict{<:AbstractString, <:Any})
    merged = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(base))
    for (k, v) in pairs(overrides)
        merged[String(k)] = deepcopy(v)
    end
    base_params = get(base, "analysisParams", Dict{String, Any}())
    override_params = get(overrides, "analysisParams", Dict{String, Any}())
    if !isempty(base_params) || !isempty(override_params)
        params = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(base_params))
        for (k, v) in pairs(override_params)
            params[String(k)] = deepcopy(v)
        end
        merged["analysisParams"] = params
    end
    return merged
end

function _normalize_workbench_system_spec(spec::AbstractDict{<:AbstractString, <:Any})
    normalized = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(spec))
    kind = _as_string(get(normalized, "kind", "discrete"), "discrete")
    schema_defaults = _workbench_schema_default_run_config(kind)
    explicit_defaults = _plain(get(normalized, "analysisDefaults", Dict{String, Any}()))
    normalized["analysisDefaults"] = _merge_workbench_run_config(schema_defaults, explicit_defaults)
    return normalized
end

function _allowed_workbench_run_config_keys(spec::AbstractDict{<:AbstractString, <:Any})
    allowed = Set{String}(["analysisParams"])
    for descriptor in _workbench_analysis_option_schema()
        key = get(descriptor, "key", nothing)
        isnothing(key) || push!(allowed, String(key))
    end
    for key in keys(get(spec, "analysisDefaults", Dict{String, Any}()))
        push!(allowed, String(key))
    end
    return allowed
end

function _sanitize_workbench_run_config(spec::AbstractDict{<:AbstractString, <:Any},
                                        run_config::AbstractDict{<:AbstractString, <:Any})
    allowed = _allowed_workbench_run_config_keys(spec)
    sanitized = Dict{String, Any}()
    for (k, v) in pairs(run_config)
        key = String(k)
        if key == "analysisParams"
            sanitized[key] = _plain(v)
        elseif key in allowed
            sanitized[key] = _plain(v)
        end
    end
    return sanitized
end
